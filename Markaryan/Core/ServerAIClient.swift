import Foundation
import UIKit
import SwiftUI
import StoreKit

/// Common interface of the AI the app talks to: the app's AI server (release) or Claude directly (owner's debug builds).
protocol AIEngine {
    func stream(system: String, turns: [ClaudeTurn], maxTokens: Int) -> AsyncThrowingStream<String, Error>
    func complete(system: String, turns: [ClaudeTurn], maxTokens: Int) async throws -> String
    func structured(system: String, turns: [ClaudeTurn], toolName: String, toolDescription: String, schema: [String: Any], maxTokens: Int) async throws -> Data
    /// The same as `structured`, plus the model that really answered when the engine knows it (it may be a fallback).
    func structuredAnswer(system: String, turns: [ClaudeTurn], toolName: String, toolDescription: String, schema: [String: Any], maxTokens: Int) async throws -> (data: Data, model: String?)
}

extension AIEngine {
    func structuredAnswer(system: String, turns: [ClaudeTurn], toolName: String, toolDescription: String, schema: [String: Any], maxTokens: Int) async throws -> (data: Data, model: String?) {
        (try await structured(system: system, turns: turns, toolName: toolName, toolDescription: toolDescription, schema: schema, maxTokens: maxTokens), nil)
    }
    func stream(system: String, turns: [ClaudeTurn]) -> AsyncThrowingStream<String, Error> { stream(system: system, turns: turns, maxTokens: 2000) }
    func complete(system: String, turns: [ClaudeTurn]) async throws -> String { try await complete(system: system, turns: turns, maxTokens: 1500) }
    func structured(system: String, turns: [ClaudeTurn], toolName: String, toolDescription: String, schema: [String: Any]) async throws -> Data {
        try await structured(system: system, turns: turns, toolName: toolName, toolDescription: toolDescription, schema: schema, maxTokens: 4000)
    }
}

extension ClaudeClient: AIEngine {}

/// Address of the AI server and the optional app token — from AIServer.plist. No AI keys in the app.
enum AIServerConfig {
    /// Файл в сборке не меняется: читаем один раз за запуск.
    nonisolated(unsafe) private static let plist: [String: Any] = {
        guard let url = Bundle.main.url(forResource: "AIServer", withExtension: "plist"), let data = try? Data(contentsOf: url),
              let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [:] }
        return value
    }()
    static let baseURL: URL? = {
        guard let raw = (plist["AI_SERVER_URL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.lowercased().hasPrefix("https://"), !raw.contains("example") else { return nil }
        return URL(string: raw.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }()
    /// Server of market prices and partner contractors (may differ from the AI server). Falls back to the AI server.
    static let marketURL: URL? = {
        guard let raw = (plist["MARKET_SERVER_URL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.lowercased().hasPrefix("https://"), !raw.contains("example") else { return baseURL }
        return URL(string: raw.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }()
    static let appToken = (plist["APP_TOKEN"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    /// The OpenRouter key built into the app (OPENROUTER_API_KEY in AIServer.plist, which is not in git):
    /// chat, design and pictures work without a server and without asking the user for a key.
    static var openRouterKey: String? {
        // В релизной сборке ключа ИИ в приложении быть не может: его достанут из файла приложения (аудит 2.8).
        #if !DEBUG
        return nil
        #endif
        guard let raw = (plist["OPENROUTER_API_KEY"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.hasPrefix("sk-or-"), raw.count > 20 else { return nil }
        return raw
    }

    /// Random id of this installation (kept in the Keychain): the server keeps credits, plan and estimates by it.
    /// Stored as «portable», so it moves to a new iPhone with an encrypted backup or Quick Start.
    static var installID: String {
        lock.lock(); defer { lock.unlock() }
        if let known { return known }
        known = storedID()
        // iPhone включили и ещё не разблокировали: номер есть, но не читается. Временный не сохраняем — он стёр бы настоящий.
        return known ?? UUID().uuidString
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: String?

    private static func storedID() -> String? {
        if let saved = KeychainStore.read("ai-install-id"), saved.count >= 16 {
            // Older builds saved it as «this device only» — re-save once so a device change keeps the account.
            let migrated = "install-id-portable"
            if !UserDefaults.standard.bool(forKey: migrated) {
                if KeychainStore.save(saved, account: "ai-install-id", portable: true) {
                    UserDefaults.standard.set(true, forKey: migrated)
                } else {
                    KeychainStore.save(saved, account: "ai-install-id")
                }
            }
            if InstallIDBackup.read() != saved { InstallIDBackup.write(saved) }
            return saved
        }
        // Связка ключей привязана к команде разработчика: после переноса приложения в другую команду она пуста,
        // а копия в файле приложения осталась — тот же номер, тот же баланс и покупки на сервере.
        if let copy = InstallIDBackup.read() {
            KeychainStore.save(copy, account: "ai-install-id", portable: true)
            UserDefaults.standard.set(true, forKey: "install-id-portable")
            return copy
        }
        if InstallIDBackup.isClosed { return nil }
        let id = UUID().uuidString
        KeychainStore.save(id, account: "ai-install-id", portable: true)
        UserDefaults.standard.set(true, forKey: "install-id-portable")
        InstallIDBackup.write(id)
        return id
    }


    /// Запрос к серверу приложения: одинаковые для всех экранов заголовки — установка, язык ответа, токен приложения.
    static func request(_ base: URL, _ path: String, method: String = "GET", timeout: TimeInterval = 60,
                        contentType: String? = "application/json", accept: String? = nil) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue(installID, forHTTPHeaderField: "X-Install-ID")
        request.setValue(AppLanguage.code, forHTTPHeaderField: "X-App-Language")
        // О каком объекте ссылка: по этому номеру она видна и закрывается в «Кто видит объект».
        if path.hasPrefix("v1/share") || path == "v1/tenders", let object = ObjectSync.currentObject { request.setValue(object, forHTTPHeaderField: "X-Object-ID") }
        // Это приложение показывает цену по размеру задачи заранее — сервер считает по ней при любом номере сборки
        // (старые сборки без заголовка платят прежнюю цену, которую и показывают).
        request.setValue("2", forHTTPHeaderField: "X-App-Pricing")
        // Расстановка экранов новая: ответы сервера называют разделы по‑новому — «Кредиты», «Написать нам».
        request.setValue("1", forHTTPHeaderField: "X-App-Places")
        if !appToken.isEmpty { request.setValue(appToken, forHTTPHeaderField: "X-App-Token") }
        // Подлинность приложения (App Attest): сессия от сервера после подтверждения Apple.
        if let session = AppIntegrity.session { request.setValue(session, forHTTPHeaderField: "X-App-Session") }
        // Откуда сборка (Xcode, TestFlight, App Store) — для журнала сервера; подарок тестировщикам — по X-App-Transaction.
        request.setValue(AppChannel.current, forHTTPHeaderField: "X-App-Channel")
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        return request
    }
}

/// Откуда установлена сборка: xcode — из Xcode, testflight — TestFlight, appstore — App Store. Уходит заголовком
/// X-App-Channel с каждым запросом к серверу приложения. Сразу — по признакам сборки (без ожидания), после
/// `resolve()` — точно по StoreKit 2 (AppTransaction, один раз за запуск).
enum AppChannel {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var resolved: String?
    nonisolated(unsafe) private static var sandboxJWS: String?

    static var current: String {
        lock.lock(); defer { lock.unlock() }
        return resolved ?? fallback
    }

    /// Подписанная Apple AppTransaction сборки TestFlight (среда Sandbox): сервер сам проверяет подпись и среду —
    /// это и есть доказательство для подарка тестировщикам (заголовок X-App-Transaction в запросе баланса).
    static var testflightTransaction: String? {
        lock.lock(); defer { lock.unlock() }
        return sandboxJWS
    }

    /// По признакам сборки: отладочная — из Xcode; квитанция песочницы — TestFlight; иначе App Store.
    private static let fallback: String = {
        #if DEBUG
        return "xcode"
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" ? "testflight" : "appstore"
        #endif
    }()

    /// Уточнить по AppTransaction (среда App Store). Не вышло — остаётся ответ по признакам сборки.
    static func resolve() async {
        let done = lock.withLock { resolved != nil }
        guard !done, let result = try? await AppTransaction.shared else { return }
        let value: String
        switch result.unsafePayloadValue.environment {
        case .xcode: value = "xcode"
        case .sandbox: value = "testflight"
        case .production: value = "appstore"
        default: return
        }
        let jws = value == "testflight" ? result.jwsRepresentation : nil
        lock.withLock { resolved = value; if let jws { sandboxJWS = jws } }
    }
}

/// A picture engine on the server (Nano Banana Pro, GPT Image, FLUX…).
struct ImageEngine: Decodable, Hashable, Identifiable {
    let id: String
    let title: String
}

/// A text model the server offers for the design (Claude Opus 5.5…).
struct AIModelInfo: Decodable, Hashable, Identifiable {
    let id: String
    let title: String
}

/// A photoreal picture and the engine that made it.
struct RenderedImage {
    let image: UIImage
    let engine: String
    let title: String
    /// Фактически списано этим запросом (после сверки по факту); 0 — бесплатно, из кэша или из пакета; nil — старый сервер.
    var chargedCredits: Int? = nil
    /// Остаток кредитов после запроса; nil — оплата выключена или старый сервер.
    var balance: Int? = nil

    /// Чек из ответа сервера; остаток сразу показывается в «Тарифах и балансе» без отдельного запроса.
    static func receipt(_ json: [String: Any]) -> (charged: Int?, balance: Int?) {
        let charged = (json["chargedCredits"] as? NSNumber)?.intValue
        let balance = (json["balance"] as? NSNumber)?.intValue
        Task { @MainActor in
            let billing = BillingCenter.shared
            if let balance { billing.setBalance(balance) }
            // Картинка из пакета: сколько в нём осталось, чек не говорит.
            if charged == 0, billing.me?.packLeft("imageEdit") ?? 0 > 0 { await billing.refreshBalance() }
        }
        return (charged, balance)
    }
}

/// What the server can do right now (and how much of today's limit is left).
struct AICapabilities: Decodable {
    var chat = false
    var vision = false
    var imageGenerate = false
    /// Old engine names ("flux", "gpt") that app versions up to 1.2 understand.
    var imageEdit: [String] = []
    /// Picture engines in the server's order: the first answers when no engine is chosen.
    var imageEngines: [ImageEngine] = []
    var providers: [String] = []
    /// Models the user may pick on the «Дизайн» step (empty — an older server or no OpenRouter: it chooses itself).
    var designModels: [AIModelInfo] = []
    var renderModels: [ImageEngine] = []
    /// Версия рецептов рендера на сервере (0 — сервер не знает рецептов: просьба уходит готовым текстом).
    var recipe = 0
    /// Аварийный выключатель сервера: вид функции → включена ли (нет вида — включена).
    var features: [String: Bool] = [:]
    /// Предел сервера «запросов в минуту с установки» (старый сервер не присылает — `RenderSpeed.serverPerMinute`).
    var rate = Rate()
    /// Метки голоса помощника (female, male): под ними телефон хранит готовые фразы. Старый сервер не присылает.
    var voice: [String: String] = [:]

    struct Rate: Decodable {
        var perMinute: Int?
        var perMinutePaid: Int?
    }

    init() {}
    private enum CodingKeys: String, CodingKey { case chat, vision, imageGenerate, imageEdit, imageEngines, providers, designModels, renderModels, recipe, features, rate, voice }
    /// Lenient: an older server without some fields still works.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chat = (try? c.decode(Bool.self, forKey: .chat)) ?? false
        vision = (try? c.decode(Bool.self, forKey: .vision)) ?? false
        imageGenerate = (try? c.decode(Bool.self, forKey: .imageGenerate)) ?? false
        imageEdit = (try? c.decode([String].self, forKey: .imageEdit)) ?? []
        imageEngines = (try? c.decode([ImageEngine].self, forKey: .imageEngines)) ?? []
        providers = (try? c.decode([String].self, forKey: .providers)) ?? []
        designModels = (try? c.decode([AIModelInfo].self, forKey: .designModels)) ?? []
        renderModels = (try? c.decode([ImageEngine].self, forKey: .renderModels)) ?? []
        recipe = (try? c.decodeIfPresent(Int.self, forKey: .recipe)) ?? 0
        features = (try? c.decodeIfPresent([String: Bool].self, forKey: .features)) ?? [:]
        rate = (try? c.decodeIfPresent(Rate.self, forKey: .rate)) ?? Rate()
        voice = (try? c.decodeIfPresent([String: String].self, forKey: .voice)) ?? [:]
    }
}

/// Какие ИИ-функции сервер сейчас выключил (аварийный выключатель). Виды — как на сервере: chat, design,
/// priceEstimate, assistant, tts, scanDetails, material, roof, imageEdit, image, smeta, houseScan.
/// Обновляется из /v1/ai/capabilities и сразу — по ответу 503 с полем `disabled`.
/// Кнопке: `.aiFeature("imageEdit")` — пока функция выключена, кнопки нет.
@MainActor final class AIFeatures: ObservableObject {
    static let shared = AIFeatures()
    @Published private(set) var off: Set<String> = []

    func isEnabled(_ kind: String) -> Bool { !off.contains(kind) && !off.contains("all") }

    func update(_ features: [String: Bool]) {
        let now = Set(features.filter { !$0.value }.map(\.key))
        if now != off { off = now }
    }

    /// Сервер ответил «временно выключена» — прячем сразу, не дожидаясь следующей проверки возможностей.
    func markOff(_ kind: String) {
        guard !off.contains(kind) else { return }
        off.insert(kind)
    }
}

private struct AIFeatureGate: ViewModifier {
    let kind: String
    @ObservedObject private var features = AIFeatures.shared
    func body(content: Content) -> some View {
        if features.isEnabled(kind) { content }
    }
}

extension View {
    /// Прячет кнопку или раздел, пока сервер держит эту ИИ-функцию выключенной.
    func aiFeature(_ kind: String) -> some View { modifier(AIFeatureGate(kind: kind)) }
}

/// Client of the app's AI server (GigaChat / YandexGPT behind it, keys only on the server).
struct ServerAIClient: AIEngine {
    let base: URL
    /// The model the user picked for the design (OpenRouter id): the server tries it first. Nil — the server's order.
    var designModel: String? = nil
    /// Свой ключ платного разбора (`structured`) или дизайна: повтор с ним — и после закрытия приложения — сервер отдаёт без
    /// второй оплаты. nil — новый на каждый вызов.
    var requestKey: String? = nil
    /// "helper": the server answers with its cheap, fast model (the in-app helper).
    var tier: String? = nil
    /// Вопросы помощнику (`tier`): что делать, когда бесплатные кончились, — спросить согласие на кредит или обойтись.
    var pay: NikaPayMode = .ask
    /// Служебная просьба помощнику, а не вопрос человека: "prompt" — перевод пожеланий к картинке, часть рендера. Новый сервер в
    /// вопросы дня её не считает.
    var purpose: String? = nil
    /// Дизайн: ключ оплаченного запроса, за которым идёт второй заход (в первом не вышло ни одного предмета), — он за счёт
    /// сервера или никакой. Свой ключ у второго захода — `requestKey`.
    var redoOf: String? = nil
    /// Ключ вопроса помощнику: поток оборвался — тихий повтор тем же ключом отдаёт тот же ответ, а не второй вопрос.
    private let questionKey = UUID().uuidString

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 330 // each request sets its own wait; a render answers within 4–5 minutes
        // Whole request incl. upload of the sketch and download of a 4K panorama over a mobile network: 300 s cut renders
        // that the server finished in time (the request waits up to 330 s for the answer itself).
        configuration.timeoutIntervalForResource = 900
        return URLSession(configuration: configuration)
    }()

    private func request(_ path: String, body: [String: Any]?, accept: String = "application/json", timeout: TimeInterval = 200) throws -> URLRequest {
        var request = AIServerConfig.request(base, path, method: body == nil ? "GET" : "POST", timeout: timeout, contentType: nil, accept: accept)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    /// Задание к нынешнему запуску, готовое для подсказки; nil — задания нет.
    private static var instruction: String? {
        guard let wish = AILaunch.current?.wish, !wish.isEmpty else { return nil }
        return NikaSight.instruction(wish)
    }

    private static func messages(_ turns: [ClaudeTurn]) -> [[String: Any]] {
        turns.map { turn in
            var item: [String: Any] = ["role": turn.role.rawValue, "text": turn.text]
            if let image = turn.image, let jpeg = ClaudeClient.jpeg(image) { item["image"] = jpeg.base64EncodedString() }
            return item
        }
    }

    /// «Сравнить магазины»: цены разных магазинов города на каждую позицию. Прежний сервер признака `shops` не знает и отвечает
    /// обычным поиском цен — его источники тоже подходят (`ShopSearchAnswer`). `prefer` — сайты, где цены этого списка уже есть.
    func shopPrices(city: String, items: [[String: Any]], prefer: [String], requestKey: String) async throws -> Data {
        // `name` серверу не нужно: по нему приложение узнаёт этот поиск, когда ответ пришёл без экрана, — «Цены в магазинах: готово».
        let body: [String: Any] = ["name": "shop_prices", "city": city, "items": items, "shops": true, "prefer": prefer, "requestKey": requestKey]
        return try JSONSerialization.data(withJSONObject: try await post("v1/ai/price-estimate", body, timeout: 280))
    }

    /// «Найти похожие»: карточки товаров с ценой и размером. Прежний сервер признака `similar` не знает и отвечает обычным
    /// поиском цены — его источники тоже подходят, только без размеров (`SimilarGoods.read`).
    func similarGoods(name: String, size: String, city: String, again: Bool = false, requestKey: String) async throws -> Data {
        var body = SimilarGoods.request(name: name, size: size, city: city, again: again)
        body["requestKey"] = requestKey
        return try JSONSerialization.data(withJSONObject: try await post("v1/ai/price-estimate", body, timeout: 280))
    }

    /// Market prices with sources for every material and work of a design project (the server searches the web).
    func priceEstimate(city: String, items: [MarketEstimateRequestItem], requestKey: String? = nil) async throws -> MarketEstimate {
        // Ключ есть всегда: связь оборвалась или приложение закрылось — тот же запрос отдадут без второй оплаты (PaidAnswers).
        // «Ищи подешевле», «только из наличия» — подсказкой к каждой строке; у сверки чужой сметы задание — о чтении, а не о поиске.
        let launch = AILaunch.current
        let hint = launch?.work == .materialPrices ? launch?.wish ?? "" : ""
        let list = items.map { item -> [String: Any] in
            var line = item.dictionary
            if !hint.isEmpty { line["hint"] = String(hint.prefix(300)) }
            return line
        }
        let key = requestKey.map { hint.isEmpty ? $0 : $0 + "-" + AILaunch.mark([hint]) } ?? UUID().uuidString
        let body: [String: Any] = ["city": city, "items": list, "requestKey": key]
        let json = try await post("v1/ai/price-estimate", body, timeout: 280)
        return try JSONDecoder().decode(MarketEstimate.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// Чья это работа (комната, объект): ответ, который пришёл, когда приложение закрыто, ляжет туда (PaidDelivery).
    var owner: PaidOwner? = nil
    func owned(_ owner: PaidOwner) -> ServerAIClient {
        var client = self
        client.owner = owner
        return client
    }

    /// Забрать ответ на запрос, который ушёл раньше (приложение закрывали): тело и ключ прежние — сервер отдаёт готовое.
    func again(_ path: String, _ body: [String: Any]) async throws -> [String: Any] { try await post(path, body, timeout: 280) }

    /// Name of a long job for the «готово» notification; nil — a quick request that does not need the background session.
    private static func backgroundTitle(_ path: String, shops: Bool = false, similar: Bool = false) -> String? {
        switch path {
        // Кадры рендера — обычной сессией: фоновая сессия iOS отправляет их по одному (4 кадра ≈ 4 минуты вместо одной).
        // Свернули приложение — кадр в пути iOS даёт доделать; готовый кадр сервер помнит по ключу задачи (повтор бесплатно).
        case "v1/ai/json": return "Дизайн‑проект"
        case "v1/ai/price-estimate": return shops ? "Цены в магазинах" : (similar ? "Похожие вещи" : "Цена этого дизайна")
        default: return nil
        }
    }

    /// Запрос в пути, а приложение свернули: iOS даёт ещё немного времени дослать его и получить ответ.
    /// Номер фоновой задачи общий для обработчика истечения и `endBackground`: задача завершается ровно один раз.
    @MainActor final class BackgroundTicket {
        var id = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }

    @MainActor static func beginBackground() -> BackgroundTicket {
        let ticket = BackgroundTicket()
        ticket.id = UIApplication.shared.beginBackgroundTask(withName: "smetapro-ai") { ticket.end() }
        return ticket
    }

    private static func endBackground(_ ticket: BackgroundTicket) {
        Task { @MainActor in ticket.end() }
    }

    private static func failure(_ data: Data, status: Int) -> Error {
        ClaudeError.from(data, status: status)
    }

    /// 429, после которого стоит подождать и повторить: «слишком много запросов подряд» (`code: busy`; старый сервер —
    /// по тексту) или движки заняты (`retryable`). Дневной лимит (429 без этих признаков) — не повторяется.
    static func isBusy(_ data: Data, status: Int) -> Bool {
        guard status == 429 else { return false }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if json?["code"] as? String == "busy" || json?["retryable"] as? Bool == true { return true }
        return (json?["error"] as? String)?.hasPrefix("Слишком много запросов подряд") == true
    }

    /// 401 с `attest: true` — сессия подлинности кончилась или сервер её не знает: продлить и повторить один раз.
    private static func needsAttest(_ data: Data, status: Int) -> Bool {
        status == 401 && ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["attest"] as? Bool == true
    }

    /// Вопрос помощнику одного содержания — один ключ (переписка выросла или снимок другой — ключ другой).
    private func questionKey(_ messages: [[String: Any]]) -> String { questionKey + "-" + AILaunch.mark(Self.content(messages)) }

    private static func content(_ messages: [[String: Any]]) -> [String] {
        messages.flatMap { m in ["role", "text", "image"].map { m[$0] as? String ?? "" } }
    }

    private func post(_ path: String, _ sent: [String: Any], timeout: TimeInterval = 200, renewed: Bool = false, pinnedEngine: Bool = false) async throws -> [String: Any] {
        guard await AIConsent.require(forPath: path, body: sent) else { throw AIConsentDeclined() }
        // Просьба к помощнику внутри запуска (перевод пожеланий к картинке) — не сама работа: своя цена и своя строка в истории.
        let launch = sent["tier"] as? String == "helper" ? nil : AILaunch.current
        let body = launch?.signed(sent) ?? sent
        let frameKey = path == "v1/ai/image-edit" ? body["requestKey"] as? String : nil
        // Кадр дорисовался, пока приложение было свёрнуто: ответ уже на диске и оплачен.
        if let frameKey, let ready = FrameCourier.shared.take(frameKey),
           let json = (try? JSONSerialization.jsonObject(with: ready)) as? [String: Any], json["image"] is String { return json }
        let data: Data
        let status: Int
        if let title = Self.backgroundTitle(path, shops: body["shops"] != nil, similar: body["similar"] != nil) {
            // Long jobs survive minimising the app; a notification tells when they are done.
            let (received, response) = try await BackgroundAI.shared.send(try request(path, body: body, timeout: timeout), title: title,
                                                                          owner: owner ?? launch?.place.map { PaidOwner(object: $0.objectID, plan: $0.planID) })
            data = received; status = response.statusCode
        } else {
            let background = await Self.beginBackground()
            defer { Self.endBackground(background) }
            let (received, response) = try await Self.session.data(for: try request(path, body: body, timeout: timeout))
            data = received; status = (response as? HTTPURLResponse)?.statusCode ?? 0
        }
        if !renewed, Self.needsAttest(data, status: status), await AppIntegrity.renew() {
            return try await post(path, body, timeout: timeout, renewed: true, pinnedEngine: pinnedEngine)
        }
        guard (200...299).contains(status) else {
            if let need = AIPayNeeded(data, status: status) {
                // Пакет кончился или цена другая: на кнопке должна стоять нынешняя.
                if sent["tier"] as? String != "helper" { Task { await BillingCenter.shared.refreshBalance() } }
                throw need
            }
            // Закреплённый движок не подошёл (сервер его не знает, выключил или отверг запрос) — конвейер рендера
            // снимет закрепление и повторит ту же попытку движками сервера по порядку.
            if pinnedEngine, Self.engineRejected(data, status: status) {
                throw RenderEngineRejected(message: AIErrorText.server(data, status: status), transient: status == 408 || status >= 500)
            }
            if status == 404, body["shops"] != nil { throw ShopPricesNotFound(message: AIErrorText.server(data, status: status)) }
            // Сервер просит подождать (запросов в минуту больше предела, движки заняты): кадр повторится тем же ключом
            // после паузы (`RenderRetry`), а не станет точным 3D.
            if path == "v1/ai/image-edit", Self.isBusy(data, status: status) {
                throw RenderBusy(message: AIErrorText.server(data, status: status))
            }
            throw Self.failure(data, status: status)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ClaudeError.badResponse }
        if let frameKey { FrameCourier.shared.done(frameKey) }
        return json
    }

    func stream(system: String, turns: [ClaudeTurn], maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let messages = Self.messages(turns)
                    var body: [String: Any] = ["system": system, "messages": messages, "maxTokens": maxTokens, "stream": true]
                    if let tier { body["tier"] = tier }
                    // Вид содержимого — по телу: с фото в разговоре окно скажет «ваши фото», а не «текст вашего запроса».
                    guard await AIConsent.require(forPath: "v1/ai/chat", body: body) else { throw AIConsentDeclined() }
                    let bytes: URLSession.AsyncBytes
                    if tier == "helper" {
                        body["requestKey"] = questionKey(messages)
                        let question = body
                        bytes = try await NikaPayGate.question(pay, photo: turns.contains { $0.image != nil }) { maxCredits in
                            var agreed = question
                            agreed["maxCredits"] = maxCredits
                            return try await openStream(agreed)
                        }
                    } else {
                        bytes = try await openStream(body)
                    }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
                        if let delta = event["delta"] as? String { continuation.yield(delta) }
                        if let error = event["error"] as? String { throw ClaudeError.api(AIErrorText.make(error, status: 503, refunded: event["refunded"] as? Bool == true)) }
                        if event["done"] as? Bool == true {
                            if tier == "helper" { await NikaPayGate.answered(Data(payload.utf8)) }
                            break
                        }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Поток ответа; отказ сервера — ошибкой, до первого слова.
    private func openStream(_ body: [String: Any]) async throws -> URLSession.AsyncBytes {
        let (bytes, response) = try await Self.session.bytes(for: try request("v1/ai/chat", body: body, accept: "text/event-stream"))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            if let need = AIPayNeeded(data, status: status) { throw need }
            throw Self.failure(data, status: status)
        }
        return bytes
    }

    func complete(system: String, turns: [ClaudeTurn], maxTokens: Int) async throws -> String {
        let messages = Self.messages(turns)
        var body: [String: Any] = ["system": system, "messages": messages, "maxTokens": maxTokens]
        if let tier { body["tier"] = tier }
        if let purpose { body["purpose"] = purpose }
        body["requestKey"] = tier == "helper" ? questionKey(messages) : UUID().uuidString
        // Новый сервер служебную просьбу вопросом не считает — спрашивать о кредите не о чем.
        let known = await BillingCenter.shared.me?.question != nil
        let asks = tier == "helper" && !(purpose != nil && known)
        func answer(_ body: [String: Any]) async throws -> [String: Any] {
            do {
                return try await post("v1/ai/chat", body)
            } catch let error as URLError where [.networkConnectionLost, .timedOut].contains(error.code) {
                return try await post("v1/ai/chat", body) // тот же ключ — сервер не спишет второй раз
            }
        }
        let json: [String: Any]
        if asks {
            let question = body
            json = try await NikaPayGate.question(pay, photo: turns.contains { $0.image != nil }) { maxCredits in
                var agreed = question
                agreed["maxCredits"] = maxCredits
                return try await answer(agreed)
            }
            if let data = try? JSONSerialization.data(withJSONObject: ["question": json["question"] ?? NSNull()]) { await NikaPayGate.answered(data) }
        } else {
            json = try await answer(body)
        }
        guard let text = json["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ClaudeError.emptyAnswer }
        return text
    }

    func structured(system: String, turns: [ClaudeTurn], toolName: String, toolDescription: String, schema: [String: Any], maxTokens: Int) async throws -> Data {
        try await structuredAnswer(system: system, turns: turns, toolName: toolName, toolDescription: toolDescription, schema: schema, maxTokens: maxTokens).data
    }

    /// The server says which model answered (the picked one or its fallback); an older server says nothing.
    func structuredAnswer(system: String, turns: [ClaudeTurn], toolName: String, toolDescription: String, schema: [String: Any], maxTokens: Int) async throws -> (data: Data, model: String?) {
        var messages = Self.messages(turns)
        // Задание человека — в конце его сообщения. Стоит до ключа запроса: с другим заданием это другая работа, а не повтор.
        if let wish = Self.instruction, let last = messages.lastIndex(where: { $0["role"] as? String == "user" }) {
            messages[last]["text"] = (messages[last]["text"] as? String ?? "") + wish
        }
        var body: [String: Any] = ["system": system, "messages": messages, "name": toolName, "description": toolDescription, "schema": schema, "maxTokens": maxTokens]
        if let designModel { body["model"] = designModel }
        // Ключ запроса: если связь оборвалась после списания, повтор вернёт тот же ответ без второго списания. Внутри запуска
        // (`AILaunch`) ключ — от него и от содержания: «Повторить» на экране — тоже повтор, а не новая покупка.
        let content: [String] = [toolName, designModel ?? "", system] + Self.content(messages)
        body["requestKey"] = AILaunch.current?.requestKey(content) ?? UUID().uuidString
        if let redoOf {
            body["parentKey"] = redoOf
            body["maxCredits"] = 0
        }
        func answer(_ json: [String: Any]) throws -> (data: Data, model: String?) {
            guard let result = json["json"] else { throw ClaudeError.badResponse }
            return (try JSONSerialization.data(withJSONObject: result), json["model"] as? String)
        }
        if let requestKey { body["requestKey"] = requestKey }
        do {
            return try answer(try await post("v1/ai/json", body))
        } catch let error as URLError where [.networkConnectionLost, .timedOut].contains(error.code) {
            return try answer(try await post("v1/ai/json", body)) // one retry on a dropped mobile connection
        }
    }

    // MARK: Images

    func capabilities() async throws -> AICapabilities {
        let (data, response) = try await Self.session.data(for: try request("v1/ai/capabilities", body: nil))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else { throw Self.failure(data, status: status) }
        return try JSONDecoder().decode(AICapabilities.self, from: data)
    }

    /// Photoreal edit of an image (the exact 3D render or a photo) on the server.
    /// `engine`: "auto" — the server's engines in order, the next one when one fails; an engine id — only that engine.
    /// `prefer`: with "auto", the engine the user picked goes first (an older server ignores it).
    func editImage(_ image: UIImage, prompt: String, engine: String = "auto", prefer: String? = nil, references: [MaterialReference] = [],
                   requestKey: String? = nil) async throws -> RenderedImage {
        // 2048 px: ИИ видит мелкие детали эскиза (ручки, рамы, швы плитки) — рендер выходит чётче.
        // Размер считается в пикселях картинки (`jpeg`), а не в точках: снимок экрана с масштабом 2–3× раньше ушёл бы
        // вдвое-втрое меньше (683 px вместо 2048) — и рендер вышел бы мыльным.
        // 0,85: эскиз 3D — ровные заливки, на глаз без разницы с 0,92, а файл заметно меньше (быстрее по мобильной сети).
        guard let jpeg = Self.jpeg(image, maxSide: 2048, quality: 0.85) else { throw ClaudeError.api("Не удалось подготовить изображение.") }
        let shape = Self.shape(of: image)
        var body: [String: Any] = ["image": jpeg.base64EncodedString(), "prompt": prompt + MaterialReference.prompt(references), "engine": engine, "size": shape.size, "aspectRatio": shape.ratio]
        // The client's own materials and products go as extra reference pictures after the scene (≤ 1024 px, quality 0.8).
        let samples = references.filter(\.ready).compactMap { Self.jpeg($0.image, maxSide: 1024, quality: 0.8)?.base64EncodedString() }
        if !samples.isEmpty { body["references"] = samples }
        if let prefer { body["prefer"] = prefer }
        // Ключ задачи (кадр прогулки, ракурс дома): ответ потерялся — повтор сервер отдаёт готовым и бесплатно.
        if let requestKey { body["requestKey"] = requestKey }
        // Сервер укладывает кадр со всеми запасными движками в 4 минуты — ждём чуть дольше, чтобы его ответ дошёл.
        let json = try await post("v1/ai/image-edit", body, timeout: RenderPolicy.requestTimeout)
        guard let base64 = json["image"] as? String, let data = Data(base64Encoded: base64), let result = UIImage(data: data) else { throw ClaudeError.badResponse }
        let id = json["engine"] as? String ?? engine
        let receipt = RenderedImage.receipt(json)
        return RenderedImage(image: result, engine: id, title: json["title"] as? String ?? id,
                             chargedCredits: receipt.charged, balance: receipt.balance)
    }

    /// 360°‑панорама по эскизу 21:9 («Живой рендер 360°»): эскиз уходит целиком (3072 px), ответ — 21:9 в 4K.
    func editPanorama(_ image: UIImage, prompt: String, references: [MaterialReference] = [], requestKey: String? = nil) async throws -> RenderedImage {
        let maxSide: CGFloat = 3072
        let scale = min(1, maxSide / max(image.size.width * image.scale, image.size.height * image.scale))
        let size = CGSize(width: max(1, (image.size.width * image.scale * scale).rounded()), height: max(1, (image.size.height * image.scale * scale).rounded()))
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        // Панорама 21:9 остаётся 3072 px по ширине (это 1317 px по высоте — меньше нельзя без потери деталей), качество 0,85.
        guard let jpeg = resized.jpegData(compressionQuality: 0.85) else { throw ClaudeError.api("Не удалось подготовить изображение.") }
        var body: [String: Any] = ["image": jpeg.base64EncodedString(), "prompt": prompt + MaterialReference.prompt(references), "engine": "auto",
                                   "size": "3072x1317", "aspectRatio": "21:9", "resolution": "4K"]
        let samples = references.filter(\.ready).compactMap { Self.jpeg($0.image, maxSide: 1024, quality: 0.8)?.base64EncodedString() }
        if !samples.isEmpty { body["references"] = samples }
        if let requestKey { body["requestKey"] = requestKey }
        let json = try await post("v1/ai/image-edit", body, timeout: RenderPolicy.requestTimeout)
        guard let base64 = json["image"] as? String, let data = Data(base64Encoded: base64), let result = UIImage(data: data) else { throw ClaudeError.badResponse }
        let id = json["engine"] as? String ?? "auto"
        let receipt = RenderedImage.receipt(json)
        return RenderedImage(image: result, engine: id, title: json["title"] as? String ?? id,
                             chargedCredits: receipt.charged, balance: receipt.balance)
    }

    /// Ответ сервера об ошибке закреплённого движка: HTTP 400, текст ошибки про движок (engine/model) или сбой
    /// самого движка — 408 и 5xx (недоступен, не вернул картинку, не успел за срок): с «auto» сервер подстраховал бы
    /// другим движком. Оплата (402), вход (401) и очередь (429) — не про движок.
    private static func engineRejected(_ data: Data, status: Int) -> Bool {
        if status == 400 { return true }
        guard status != 402, status != 401, status != 429 else { return false }
        if status == 408 || status >= 500 { return true }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let text = ((json?["error"] as? String) ?? "").lowercased()
        return text.contains("engine") || text.contains("model") || text.contains("движ")
    }

    /// Рендер по рецепту (конвейер `GeometryLockedRender`): точный эскиз + картинки‑образцы с ролями, правила
    /// собирает сервер по рецепту; без рецептов на сервере работает `prompt` — те же правила готовым текстом.
    /// `engine`: "auto" — движки сервера по порядку; id — только этот движок (закреплённый для дома, без подстраховки).
    /// `seed` уходит моделям, которые его понимают, — кадры одного дома выходят в одной манере.
    func editRecipe(_ image: UIImage, recipe: RenderRecipe, facts: String, references: [(role: RenderRole, image: UIImage)],
                    products: [MaterialReference], engine: String, prefer: String? = nil, seed: Int?, requestKey: String?) async throws -> RenderedImage {
        let body = try await recipeBody(image, recipe: recipe, facts: facts, references: references, products: products, engine: engine,
                                        prefer: prefer, seed: seed, requestKey: requestKey)
        let json = try await post("v1/ai/image-edit", body, timeout: RenderPolicy.requestTimeout, pinnedEngine: engine != "auto")
        guard let base64 = json["image"] as? String, let data = Data(base64Encoded: base64), let result = UIImage(data: data) else { throw ClaudeError.badResponse }
        let id = json["engine"] as? String ?? engine
        let receipt = RenderedImage.receipt(json)
        return RenderedImage(image: result, engine: id, title: json["title"] as? String ?? id,
                             chargedCredits: receipt.charged, balance: receipt.balance)
    }

    /// Тело запроса кадра. Отдельно от отправки: виды прогулки снимаются заранее и ждут на диске (`FrameCourier`).
    func recipeBody(_ image: UIImage, recipe: RenderRecipe, facts: String, references: [(role: RenderRole, image: UIImage)],
                    products: [MaterialReference], engine: String, prefer: String? = nil, seed: Int?, requestKey: String?) async throws -> [String: Any] {
        let low = recipe.resolution.uppercased() == "1K"
        // Сжатие картинок — не на главном потоке (2048 px эскиз и до 8 образцов). Перерисовка того же кадра
        // (попытки 2–3) берёт уже сжатые эскиз и образцы (`RecipeImageCache`), а не сжимает их заново.
        let goods = products.filter(\.ready).map { (id: $0.id, image: $0.image) }
        let cacheKey = RecipeImageCache.Key(sketch: image, low: low, references: references.map { $0.image }, products: goods.map { $0.id })
        let prepared: RecipeImages
        if let cached = RecipeImageCache.shared.get(cacheKey) {
            prepared = cached
        } else {
            let fresh = await Task.detached(priority: .userInitiated) {
                Self.recipeImages(image, low: low, references: references, products: goods)
            }.value
            guard let fresh else { throw ClaudeError.api("Не удалось подготовить изображение.") }
            RecipeImageCache.shared.put(cacheKey, fresh)
            prepared = fresh
        }
        let usedRoles = prepared.roles
        let usedProducts: [(item: MaterialReference, data: Data)] = prepared.products.compactMap { pair in
            guard let item = products.first(where: { $0.id == pair.id }) else { return nil }
            return (item: item, data: pair.data)
        }
        var sent = recipe
        sent.roles = usedRoles.map { $0.role } + usedProducts.map { _ in RenderRole.product }
        // Товары клиента — обязательный блок: идёт перед фактами сцены (сервер обрезает факты до 6000 знаков, а обрезать
        // надо описание сцены, не товары). Номера картинок совпадают с серверными: пустые образцы, которые сервер
        // выбросил бы, отброшены ещё здесь (`recipeImages`).
        let productText = Self.productPrompt(usedProducts.map { $0.item }, firstImage: usedRoles.count + 2)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Запас 100 знаков: сервер считает длину в UTF‑16 и чистит пробелы.
        let room = max(0, Self.maxFacts - 100 - productText.utf16.count)
        let sceneFacts = facts.count > room ? String(facts.prefix(room)) : facts
        let combinedFacts = productText.isEmpty ? sceneFacts : productText + "\n\n" + sceneFacts
        var body: [String: Any] = [
            "image": prepared.sketch.base64EncodedString(),
            "prompt": sent.fallbackPrompt(facts: combinedFacts),
            "facts": combinedFacts,
            "recipe": sent.json,
            "engine": engine,
            "size": Self.recipeSize(aspect: recipe.aspect, low: low),
            "aspectRatio": recipe.aspect,
            "resolution": recipe.resolution,
        ]
        let samples = usedRoles.map { $0.data.base64EncodedString() } + usedProducts.map { $0.data.base64EncodedString() }
        if !samples.isEmpty { body["references"] = samples }
        if let seed { body["seed"] = max(0, min(2_147_483_647, seed)) }
        if let requestKey { body["requestKey"] = requestKey }
        // «auto»: движок, который сервер поставит первым (быстрый; медленный — по «Максимуму качества»), остальные — запасные.
        if engine == "auto", let prefer { body["prefer"] = prefer }
        return body
    }

    typealias RecipeImages = (sketch: Data, roles: [(role: RenderRole, data: Data)], products: [(id: UUID, data: Data)])

    /// Предел фактов сцены на сервере (`MAX_FACTS` в render-rules.js).
    static let maxFacts = 6_000
    /// Запрос с картинками целиком (base64) — не больше ~12 МБ: nginx сервера принимает до 40 МБ, но по мобильной сети
    /// большой запрос долго уходит и чаще рвётся.
    static let maxRequestBytes = 12_000_000
    /// Сервер выбрасывает образец короче 1000 знаков base64 (пустой или битый).
    static let minSampleBase64 = 1_000

    /// Картинки запроса по рецепту: картинка 1 (эскиз) — до 2048 px (1K — до 1024) с качеством 0,85, образцы
    /// с ролями и товары — до 1536 px с качеством 0,8. Не больше 8 образцов: роли по порядку, потом товары.
    /// Не влезает в `maxRequestBytes` — образцы сжимаются сильнее (1024 px, 0,7), потом лишние с конца отбрасываются.
    static func recipeImages(_ image: UIImage, low: Bool, references: [(role: RenderRole, image: UIImage)],
                             products: [(id: UUID, image: UIImage)]) -> RecipeImages? {
        guard let sketch = jpeg(image, maxSide: low ? 1024 : 2048, quality: 0.85) else { return nil }
        func encode(maxSide: CGFloat, quality: CGFloat) -> (roles: [(role: RenderRole, data: Data)], products: [(id: UUID, data: Data)]) {
            func usable(_ data: Data?) -> Data? {
                guard let data, (data.count + 2) / 3 * 4 > minSampleBase64 else { return nil }
                return data
            }
            let roles = Array(references.compactMap { item in usable(jpeg(item.image, maxSide: maxSide, quality: quality)).map { (role: item.role, data: $0) } }.prefix(8))
            let goods = Array(products.compactMap { item in usable(jpeg(item.image, maxSide: min(maxSide, 1024), quality: quality)).map { (id: item.id, data: $0) } }
                .prefix(max(0, 8 - roles.count)))
            return (roles, goods)
        }
        func size(_ roles: [(role: RenderRole, data: Data)], _ goods: [(id: UUID, data: Data)]) -> Int {
            // base64 — 4/3 размера, плюс запас на текст правил, рецепт и JSON.
            ((sketch.count + roles.reduce(0) { $0 + $1.data.count } + goods.reduce(0) { $0 + $1.data.count }) + 2) / 3 * 4 + 60_000
        }
        var (roles, goods) = encode(maxSide: 1536, quality: 0.8)
        if size(roles, goods) > maxRequestBytes {
            let smaller = encode(maxSide: 1024, quality: 0.7)
            roles = smaller.roles
            goods = smaller.products
        }
        while size(roles, goods) > maxRequestBytes, !goods.isEmpty || !roles.isEmpty {
            if !goods.isEmpty { goods.removeLast() } else { roles.removeLast() }
        }
        return (sketch, roles, goods)
    }

    /// Товары и материалы клиента — как `MaterialReference.prompt`, но с номерами картинок после образцов с ролями
    /// (картинка 1 — эскиз, дальше линии, вид снаружи, якорь, потом товары).
    static func productPrompt(_ list: [MaterialReference], firstImage: Int) -> String {
        guard !list.isEmpty else { return "" }
        let lines = list.enumerated().map { index, item in
            var line = "Image \(firstImage + index) shows a real product/material chosen by the client: \(item.english.isEmpty ? item.title : item.english). Use exactly this item for: \(item.placement?.en ?? "the most suitable place")."
            if let method = item.method { line += " Installation / layout: \(method.en)." }
            if !item.noteEnglish.isEmpty { line += " Client's note: \(item.noteEnglish)." }
            return line
        }
        return "\n\nCLIENT'S OWN MATERIALS — mandatory. Product images are only samples of materials and products: never copy their background or framing. "
            + lines.joined(separator: " ")
            + " Reproduce each sample's exact colour, pattern, texture, finish and design at a realistic scale; keep the geometry, walls, windows and camera exactly as in image 1."
    }

    /// Размер ответа по соотношению сторон рецепта (2K; для 1K — вдвое меньше).
    static func recipeSize(aspect: String, low: Bool = false) -> String {
        let size: (Int, Int)
        switch aspect {
        case "16:9": size = (2048, 1152)
        case "9:16": size = (1152, 2048)
        case "4:3": size = (2048, 1536)
        case "3:4": size = (1536, 2048)
        case "3:2": size = (2048, 1365)
        case "2:3": size = (1365, 2048)
        default: size = (2048, 2048)
        }
        return low ? "\(size.0 / 2)x\(size.1 / 2)" : "\(size.0)x\(size.1)"
    }

    /// JPEG с длинной стороной не больше `maxSide` (по пикселям картинки).
    static func jpeg(_ image: UIImage, maxSide: CGFloat, quality: CGFloat) -> Data? {
        let pixelW = image.size.width * image.scale, pixelH = image.size.height * image.scale
        let scale = min(1, maxSide / max(pixelW, pixelH, 1))
        let size = CGSize(width: max(1, (pixelW * scale).rounded()), height: max(1, (pixelH * scale).rounded()))
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: quality)
    }

    /// Nearest standard aspect ratio of the picture and the matching output size (multiples of 16).
    static func shape(of image: UIImage) -> (ratio: String, size: String) {
        let ratio = Double(image.size.width / max(1, image.size.height))
        let options: [(Double, String, String)] = [(1, "1:1", "1024x1024"), (4.0 / 3, "4:3", "1536x1152"), (3.0 / 4, "3:4", "1152x1536"),
                                                   (3.0 / 2, "3:2", "1536x1024"), (2.0 / 3, "2:3", "1024x1536"), (16.0 / 9, "16:9", "1536x864"), (9.0 / 16, "9:16", "864x1536")]
        let best = options.min { abs(log($0.0 / ratio)) < abs(log($1.0 / ratio)) }!
        return (best.1, best.2)
    }

    /// Picture by description (the server's picture engines, or Kandinsky / Alice AI ART).
    /// A picture by description; `prefer` — the engine the user picked goes first (an older server ignores it).
    func generateImage(prompt: String, prefer: String? = nil, aspectRatio: String? = nil, requestKey: String? = nil) async throws -> UIImage {
        var body: [String: Any] = ["prompt": prompt]
        if let prefer { body["prefer"] = prefer }
        if let aspectRatio { body["aspectRatio"] = aspectRatio }
        if let requestKey { body["requestKey"] = requestKey }
        let json = try await post("v1/ai/image", body, timeout: 300)
        guard let base64 = json["image"] as? String, let data = Data(base64Encoded: base64), let result = UIImage(data: data) else { throw ClaudeError.badResponse }
        return result
    }
}

/// Закреплённый за домом движок отверг запрос рендера по рецепту (HTTP 400, ошибка про движок, 408 или 5xx):
/// `GeometryLockedRender` повторяет попытку движками сервера по порядку; отказ насовсем снимает закрепление дома.
// MARK: - Короткие запросы помощника

extension ServerAIClient {
    /// Отдельная сессия для коротких запросов голосового помощника (ответ и голос): не ждёт минутами, как рендер.
    private static let quickSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }()

    /// Голосовой режим начинается: открыть соединение с сервером заранее (TLS, HTTP/2), чтобы первая фраза не ждала
    /// рукопожатия. Лёгкий GET «что умеет сервер» (его же приложение спрашивает при запуске) — без данных разговора.
    /// Возвращает метки голоса помощника (пусто — старый сервер или нет связи).
    static func warmUp(_ base: URL) async -> [String: String] {
        let request = AIServerConfig.request(base, "v1/ai/capabilities", timeout: 10, contentType: nil)
        guard let (data, _) = try? await quickSession.data(for: request) else { return [:] }
        return (try? JSONDecoder().decode(AICapabilities.self, from: data))?.voice ?? [:]
    }

    /// POST к серверу приложения с общими заголовками (`AIServerConfig.request`); 401 с `attest: true` — продлить
    /// подлинность приложения и повторить один раз. Статус ответа проверяет вызывающий (AssistantClient).
    static func send(_ base: URL, _ path: String, body: Data, timeout: TimeInterval,
                     accept: String? = "application/json") async throws -> (data: Data, response: HTTPURLResponse) {
        guard await AIConsent.require(forPath: path) else { throw AIConsentDeclined() }
        var renewed = false
        while true {
            var request = AIServerConfig.request(base, path, method: "POST", timeout: timeout, contentType: "application/json", accept: accept)
            request.httpBody = body
            let (data, response) = try await quickSession.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if !renewed, needsAttest(data, status: http.statusCode), await AppIntegrity.renew() {
                renewed = true
                continue
            }
            return (data, http)
        }
    }

    /// То же, но ответ — по мере прихода (голос Ники): возвращается, как только пришли заголовки. Ошибка (не 2xx) читается
    /// целиком — её текст в `failure`.
    static func open(_ base: URL, _ path: String, body: Data, timeout: TimeInterval,
                     accept: String) async throws -> (bytes: URLSession.AsyncBytes?, failure: Data, response: HTTPURLResponse) {
        guard await AIConsent.require(forPath: path) else { throw AIConsentDeclined() }
        var renewed = false
        while true {
            var request = AIServerConfig.request(base, path, method: "POST", timeout: timeout, contentType: "application/json", accept: accept)
            request.httpBody = body
            let (bytes, response) = try await quickSession.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if (200...299).contains(http.statusCode) { return (bytes, Data(), http) }
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            if !renewed, needsAttest(data, status: http.statusCode), await AppIntegrity.renew() {
                renewed = true
                continue
            }
            return (nil, data, http)
        }
    }
}

/// Сервер занят (429 «слишком много запросов подряд» или движки заняты): `RenderRetry` ждёт `RenderPolicy.busyPause`
/// и повторяет тем же ключом задачи — попытка кадра не тратится, общий срок кадра идёт.
struct RenderBusy: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct RenderEngineRejected: LocalizedError {
    let message: String
    /// Временный сбой движка (408, 5xx): закрепление дома остаётся, только этот кадр идёт с подстраховкой.
    var transient = false
    var errorDescription: String? { message }
}

// MARK: - Кадр рендера: срок, остановка, повтор, возврат из фона, этапы на плашке задачи

/// Почему кадр остановлен — понятный текст и что делать.
enum RenderStop: LocalizedError, Equatable {
    case cancelled, timedOut, lostInBackground
    var errorDescription: String? {
        switch self {
        case .cancelled: return "Рендер остановлен. Готовое сохранено — запустите ещё раз, продолжим с того же места.".tr
        case .timedOut: return "ИИ рисует дольше 10 минут — остановили. Нажмите ещё раз: готовое сохранено, продолжим с того же места.".tr
        case .lostInBackground: return "Связь прервалась, пока приложение было свёрнуто.".tr
        }
    }
}

/// Текущий кадр для сторожа и плашки: ключ задачи, кадр и его название. Запрос с ключом задачи
/// (`AppStore.photorealRender(requestKey:)`) сам сообщает их, если экран не сказал заранее.
final class RenderContext: @unchecked Sendable {
    @TaskLocal static var current: RenderContext?
    var job: String?
    var item: String?
    var title: String

    init(job: String?, item: String?, title: String) {
        self.job = job
        self.item = item
        self.title = title
    }

    /// Запрос с ключом задачи: запомнить задачу и кадр («Кадр 3»), если их ещё не знали.
    func adopt(requestKey: String?) {
        guard let requestKey else { return }
        if job == nil { job = RenderJobKey.job(requestKey: requestKey) }
        if item == nil { item = RenderJobKey.item(requestKey: requestKey) }
        // Номер кадра — ведущие цифры: метка запуска («3-9F2A1C») название кадра не теряет.
        if title.isEmpty, let item, let index = RenderJobKey.index(item: item) { title = String(format: "Кадр %lld".tr, index + 1) }
    }
}

/// Остановленные с плашки задачи и этапы кадров на плашке.
@MainActor enum RenderJobs {
    private static var stopped: Set<String> = []

    static func stop(_ job: String) { stopped.insert(job) }
    /// Задачу запустили снова — её кадры больше не остановлены.
    static func clear(_ job: String) { stopped.remove(job) }
    static func isStopped(_ job: String?) -> Bool { job.map(stopped.contains) ?? false }

    /// Этап кадра на плашку его задачи; nil — кадр больше не рисуется.
    static func report(_ context: RenderContext?, _ step: RenderStep?) {
        guard let context, let job = context.job, let item = context.item else { return }
        LiveProgress.shared.renderStage(job: job, item: item, title: context.title, step: step)
    }
}

private final class RenderBox<T> { var result: Result<T, Error>? }
@MainActor private final class RenderWatch {
    var clock: RenderClock
    var stop: RenderStop?
    init(limit: TimeInterval) { clock = RenderClock(limit: limit) }
}

/// Кадр с повтором и сроком (правила — `RenderPolicy`, проверены тестами):
/// — общий срок `limit` активного времени (в фоне не идёт): вышел — понятная ошибка, а не вечное ожидание;
/// — «Остановить» на плашке задачи — запрос в пути отменяется сразу;
/// — связь оборвалась — пауза и повтор; приложение свернули — дождаться возврата и повторить сразу;
/// повтор идёт с тем же ключом задачи: готовый кадр сервер отдаёт из кэша бесплатно, рисующийся — ждёт тот же рендер.
/// `job`/`item`/`title` — задача и кадр, если экран знает их заранее (иначе их сообщит запрос с ключом);
/// `track` — показывать «готово»/ошибку кадра на плашке (экран, который сам ведёт этапы кадра, ставит false).
enum RenderRetry {
    @MainActor static func run<T>(attempts: Int = RenderPolicy.attempts, limit: TimeInterval = RenderPolicy.jobLimit,
                                  job: String? = nil, item: String? = nil, title: String = "", track: Bool = true,
                                  _ make: @escaping @MainActor () async throws -> T) async throws -> T {
        let context = RenderContext(job: job, item: item, title: title)
        let watch = RenderWatch(limit: limit)
        var failed = 0
        var busy = 0
        while true {
            // Экран закрыли или задачу отменили во время паузы перед повтором — новый запрос не начинаем.
            if Task.isCancelled {
                if track { RenderJobs.report(context, nil) }
                throw CancellationError()
            }
            if RenderJobs.isStopped(context.job) {
                if track { RenderJobs.report(context, nil) }
                throw RenderStop.cancelled
            }
            let box = RenderBox<T>()
            watch.stop = nil
            let worker = Task { @MainActor in
                await RenderContext.$current.withValue(context) {
                    do { box.result = .success(try await make()) } catch { box.result = .failure(error) }
                }
            }
            let dog = Task { @MainActor in await RenderRetry.watchdog(watch, context: context, worker: worker) }
            await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            dog.cancel()
            if case .success(let value)? = box.result {
                if track { RenderJobs.report(context, .done) }
                return value
            }
            var error: Error = CancellationError()
            if case .failure(let thrown)? = box.result { error = thrown }
            if Task.isCancelled {
                if track { RenderJobs.report(context, nil) }
                throw CancellationError()
            }
            let failure = classify(error, stop: watch.stop)
            guard case .retry(let pause) = RenderPolicy.decide(failure, attempt: failure == .busy ? busy : failed, attempts: attempts,
                                                               active: watch.clock.active, limit: limit) else {
                if track { RenderJobs.report(context, nil) }
                if failure == .lostInBackground { throw RenderStop.timedOut }
                if let stop = watch.stop { throw stop }
                throw error
            }
            if failure == .transport { failed += 1 }
            // «Сервер занят»: счёт повторов и пауза — в срок кадра (`RenderPolicy.busyAttempts`).
            if failure == .busy { busy += 1; watch.clock.spend(pause) }
            // Свернули приложение — ждём возвращения (срок в фоне не идёт), потом повтор с тем же ключом.
            if UIApplication.shared.applicationState != .active { RenderJobs.report(context, .waiting) }
            while UIApplication.shared.applicationState != .active, !Task.isCancelled, !RenderJobs.isStopped(context.job) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            // Сервер занят — кадр по‑прежнему «рисуется» (связь не обрывалась).
            RenderJobs.report(context, failure == .busy ? .drawing : .retrying)
            if pause > 0 { try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000)) }
        }
    }

    /// Сторож попытки: раз в секунду — не остановили ли задачу, не вышел ли срок, не вернулись ли из долгого фона.
    @MainActor private static func watchdog(_ watch: RenderWatch, context: RenderContext, worker: Task<Void, Never>) async {
        var last = Date()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { return }
            let now = Date()
            let dt = now.timeIntervalSince(last)
            last = now
            if RenderJobs.isStopped(context.job) { watch.stop = .cancelled; worker.cancel(); return }
            switch watch.clock.tick(dt, appActive: UIApplication.shared.applicationState == .active) {
            case .expired: watch.stop = .timedOut; worker.cancel(); return
            case .resumed: watch.stop = .lostInBackground; worker.cancel(); return
            case .running: continue
            }
        }
    }

    @MainActor private static func classify(_ error: Error, stop: RenderStop?) -> RenderPolicy.Failure {
        switch stop {
        case .cancelled?: return .cancelled
        case .timedOut?: return .timedOut
        case .lostInBackground?: return .lostInBackground
        case nil: break
        }
        if let stop = error as? RenderStop { return stop == .cancelled ? .cancelled : stop == .timedOut ? .timedOut : .lostInBackground }
        if error is RenderBusy { return .busy }
        guard let url = error as? URLError, url.code != .cancelled else { return error is CancellationError ? .cancelled : .server }
        // Обрыв, пока приложение свёрнуто, — не неудачная попытка: вернёмся и повторим.
        return UIApplication.shared.applicationState == .active ? .transport : .lostInBackground
    }
}

/// Темп кадров рендера (`RenderSpeed.pace`): грани точек 360° и кадры прогулки, которые рисуются параллельно, стартуют
/// не чаще предела сервера «запросов в минуту с установки» — иначе сервер ответил бы 429. Часы — время с запуска
/// устройства (сон телефона не считается: темп выходит только осторожнее).
@MainActor final class RenderPacer {
    static let shared = RenderPacer()
    private var starts: [TimeInterval] = []

    /// Дождаться места в минутном окне и занять его. Отмена (Стоп, срок кадра) прерывает ожидание.
    func acquire(limit: Int) async throws {
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            starts.removeAll { now - $0 >= 60 }
            let wait = RenderSpeed.pacerWait(starts: starts, now: now, limit: limit)
            if wait <= 0 {
                starts.append(now)
                return
            }
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }
}

/// Копия номера установки в файле приложения (Application Support/install-id): переживает перенос приложения
/// в другую команду разработчика, когда связка ключей становится пустой. Баланс хранится на сервере — копия его не удвоит.
enum InstallIDBackup {
    static let name = "install-id"
    private static var file: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return dir.appendingPathComponent(name)
    }

    static func read() -> String? {
        guard let file, let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.count >= 16 && id.count <= 64 ? id : nil
    }

    /// Копия на месте, а прочитать её сейчас нельзя.
    static var isClosed: Bool {
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return false }
        return (try? Data(contentsOf: file)) == nil
    }

    static func write(_ id: String) {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(id.utf8).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// Сжатые картинки запроса по рецепту для повторов того же кадра: попытки 2–3 и повтор после обрыва шлют те же эскиз
/// и образцы — сжимать их заново (до 9 картинок по 2048 px) незачем. Картинки сравниваются по самому объекту (слабые
/// ссылки: кэш их не держит, отпущенный эскиз выпадает из кэша), хранится несколько последних кадров.
final class RecipeImageCache: @unchecked Sendable {
    static let shared = RecipeImageCache()

    struct Key {
        let sketch: UIImage
        let low: Bool
        let references: [UIImage]
        let products: [UUID]
    }

    private final class Entry {
        weak var sketch: UIImage?
        let low: Bool
        let references: [Weak]
        let products: [UUID]
        let value: ServerAIClient.RecipeImages
        init(_ key: Key, _ value: ServerAIClient.RecipeImages) {
            sketch = key.sketch; low = key.low; references = key.references.map(Weak.init); products = key.products; self.value = value
        }
        func matches(_ key: Key) -> Bool {
            guard let sketch, sketch === key.sketch, low == key.low, products == key.products,
                  references.count == key.references.count else { return false }
            return zip(references, key.references).allSatisfy { $0.image != nil && $0.image === $1 }
        }
    }

    private final class Weak {
        weak var image: UIImage?
        init(_ image: UIImage) { self.image = image }
    }

    /// Кадров одновременно в работе бывает до 8 (кино‑прогулка) и до 18 граней (три точки 360°).
    private let capacity = 24
    private var entries: [Entry] = []
    private let lock = NSLock()

    func get(_ key: Key) -> ServerAIClient.RecipeImages? {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll { $0.sketch == nil }
        return entries.first { $0.matches(key) }?.value
    }

    /// Кадр готов (или брошен): его сжатые картинки больше не нужны.
    func drop(sketch: UIImage) {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll { $0.sketch == nil || $0.sketch === sketch }
    }

    func put(_ key: Key, _ value: ServerAIClient.RecipeImages) {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll { $0.sketch == nil || $0.matches(key) }
        entries.append(Entry(key, value))
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
    }
}
