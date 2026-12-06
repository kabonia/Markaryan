import Foundation
import UIKit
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
    private static var plist: [String: Any] {
        guard let url = Bundle.main.url(forResource: "AIServer", withExtension: "plist"), let data = try? Data(contentsOf: url),
              let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [:] }
        return value
    }
    static var baseURL: URL? {
        guard let raw = (plist["AI_SERVER_URL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.lowercased().hasPrefix("https://"), !raw.contains("example") else { return nil }
        return URL(string: raw.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }
    /// Server of market prices and partner contractors (may differ from the AI server). Falls back to the AI server.
    static var marketURL: URL? {
        guard let raw = (plist["MARKET_SERVER_URL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.lowercased().hasPrefix("https://"), !raw.contains("example") else { return baseURL }
        return URL(string: raw.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }
    static var appToken: String { (plist["APP_TOKEN"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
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

    /// Random id of this installation (kept in the Keychain): the server counts daily limits by it.
    static var installID: String {
        if let saved = KeychainStore.read("ai-install-id"), saved.count >= 16 { return saved }
        let id = UUID().uuidString
        KeychainStore.save(id, account: "ai-install-id")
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
        // Это приложение показывает цену по размеру задачи заранее — сервер считает по ней при любом номере сборки
        // (старые сборки без заголовка платят прежнюю цену, которую и показывают).
        request.setValue("2", forHTTPHeaderField: "X-App-Pricing")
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

    init() {}
    private enum CodingKeys: String, CodingKey { case chat, vision, imageGenerate, imageEdit, imageEngines, providers, designModels, renderModels }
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
    }
}

/// Client of the app's AI server (GigaChat / YandexGPT behind it, keys only on the server).
struct ServerAIClient: AIEngine {
    let base: URL
    /// The model the user picked for the design (OpenRouter id): the server tries it first. Nil — the server's order.
    var designModel: String? = nil
    /// "helper": the server answers with its cheap, fast model (the in-app helper).
    var tier: String? = nil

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

    private static func messages(_ turns: [ClaudeTurn]) -> [[String: Any]] {
        turns.map { turn in
            var item: [String: Any] = ["role": turn.role.rawValue, "text": turn.text]
            if let image = turn.image, let jpeg = ClaudeClient.jpeg(image) { item["image"] = jpeg.base64EncodedString() }
            return item
        }
    }

    /// Market prices with sources for every material and work of a design project (the server searches the web).
    func priceEstimate(city: String, items: [MarketEstimateRequestItem]) async throws -> MarketEstimate {
        let json = try await post("v1/ai/price-estimate", ["city": city, "items": items.map(\.dictionary)], timeout: 280)
        return try JSONDecoder().decode(MarketEstimate.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// Name of a long job for the «готово» notification; nil — a quick request that does not need the background session.
    private static func backgroundTitle(_ path: String) -> String? {
        switch path {
        // Кадры рендера — обычной сессией: фоновая сессия iOS отправляет их по одному (4 кадра ≈ 4 минуты вместо одной).
        // Свернули приложение — кадр в пути iOS даёт доделать; готовый кадр сервер помнит по ключу задачи (повтор бесплатно).
        case "v1/ai/json": return "Дизайн‑проект"
        case "v1/ai/price-estimate": return "Смета по рынку"
        default: return nil
        }
    }

    /// Запрос в пути, а приложение свернули: iOS даёт ещё немного времени дослать его и получить ответ.
    @MainActor private static func beginBackground() -> UIBackgroundTaskIdentifier {
        var id = UIBackgroundTaskIdentifier.invalid
        id = UIApplication.shared.beginBackgroundTask(withName: "smetapro-ai") {
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
        return id
    }

    private static func endBackground(_ id: UIBackgroundTaskIdentifier) {
        guard id != .invalid else { return }
        Task { @MainActor in UIApplication.shared.endBackgroundTask(id) }
    }

    private static func failure(_ data: Data, status: Int) -> Error {
        ClaudeError.from(data, status: status)
    }

    /// 401 с `attest: true` — сессия подлинности кончилась или сервер её не знает: продлить и повторить один раз.
    private static func needsAttest(_ data: Data, status: Int) -> Bool {
        status == 401 && ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["attest"] as? Bool == true
    }

    private func post(_ path: String, _ body: [String: Any], timeout: TimeInterval = 200, renewed: Bool = false) async throws -> [String: Any] {
        let data: Data
        let status: Int
        if let title = Self.backgroundTitle(path) {
            // Long jobs survive minimising the app; a notification tells when they are done.
            let (received, response) = try await BackgroundAI.shared.send(try request(path, body: body, timeout: timeout), title: title)
            data = received; status = response.statusCode
        } else {
            let background = await Self.beginBackground()
            defer { Self.endBackground(background) }
            let (received, response) = try await Self.session.data(for: try request(path, body: body, timeout: timeout))
            data = received; status = (response as? HTTPURLResponse)?.statusCode ?? 0
        }
        if !renewed, Self.needsAttest(data, status: status), await AppIntegrity.renew() {
            return try await post(path, body, timeout: timeout, renewed: true)
        }
        guard (200...299).contains(status) else { throw Self.failure(data, status: status) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ClaudeError.badResponse }
        return json
    }

    func stream(system: String, turns: [ClaudeTurn], maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var body: [String: Any] = ["system": system, "messages": Self.messages(turns), "maxTokens": maxTokens, "stream": true]
                    if let tier { body["tier"] = tier }
                    let (bytes, response) = try await Self.session.bytes(for: try request("v1/ai/chat", body: body, accept: "text/event-stream"))
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200...299).contains(status) else {
                        var data = Data()
                        for try await byte in bytes { data.append(byte) }
                        throw Self.failure(data, status: status)
                    }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
                        if let delta = event["delta"] as? String { continuation.yield(delta) }
                        if let error = event["error"] as? String { throw ClaudeError.api(AIErrorText.make(error, status: 503, refunded: event["refunded"] as? Bool == true)) }
                        if event["done"] as? Bool == true { break }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func complete(system: String, turns: [ClaudeTurn], maxTokens: Int) async throws -> String {
        var body: [String: Any] = ["system": system, "messages": Self.messages(turns), "maxTokens": maxTokens]
        if let tier { body["tier"] = tier }
        let json = try await post("v1/ai/chat", body)
        guard let text = json["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ClaudeError.emptyAnswer }
        return text
    }

    func structured(system: String, turns: [ClaudeTurn], toolName: String, toolDescription: String, schema: [String: Any], maxTokens: Int) async throws -> Data {
        try await structuredAnswer(system: system, turns: turns, toolName: toolName, toolDescription: toolDescription, schema: schema, maxTokens: maxTokens).data
    }

    /// The server says which model answered (the picked one or its fallback); an older server says nothing.
    func structuredAnswer(system: String, turns: [ClaudeTurn], toolName: String, toolDescription: String, schema: [String: Any], maxTokens: Int) async throws -> (data: Data, model: String?) {
        var body: [String: Any] = ["system": system, "messages": Self.messages(turns), "name": toolName, "description": toolDescription, "schema": schema, "maxTokens": maxTokens]
        if let designModel { body["model"] = designModel }
        func answer(_ json: [String: Any]) throws -> (data: Data, model: String?) {
            guard let result = json["json"] else { throw ClaudeError.badResponse }
            return (try JSONSerialization.data(withJSONObject: result), json["model"] as? String)
        }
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
        let maxSide: CGFloat = 2048
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        // 0,88: эскиз 3D — ровные заливки, на глаз без разницы с 0,92, а файл на четверть меньше (быстрее по мобильной сети).
        guard let jpeg = resized.jpegData(compressionQuality: 0.88) else { throw ClaudeError.api("Не удалось подготовить изображение.") }
        let shape = Self.shape(of: image)
        var body: [String: Any] = ["image": jpeg.base64EncodedString(), "prompt": prompt + MaterialReference.prompt(references), "engine": engine, "size": shape.size, "aspectRatio": shape.ratio]
        // The client's own materials and products go as extra reference pictures after the scene.
        let samples = references.filter(\.ready).compactMap { $0.jpeg?.base64EncodedString() }
        if !samples.isEmpty { body["references"] = samples }
        if let prefer { body["prefer"] = prefer }
        // Ключ задачи (кадр прогулки, ракурс дома): ответ потерялся — повтор сервер отдаёт готовым и бесплатно.
        if let requestKey { body["requestKey"] = requestKey }
        // Сервер укладывает кадр со всеми запасными движками в 4 минуты — ждём чуть дольше, чтобы его ответ дошёл.
        let json = try await post("v1/ai/image-edit", body, timeout: RenderPolicy.requestTimeout)
        guard let base64 = json["image"] as? String, let data = Data(base64Encoded: base64), let result = UIImage(data: data) else { throw ClaudeError.badResponse }
        let id = json["engine"] as? String ?? engine
        return RenderedImage(image: result, engine: id, title: json["title"] as? String ?? id)
    }

    /// 360°‑панорама по эскизу 21:9 («Живой рендер 360°»): эскиз уходит целиком (3072 px), ответ — 21:9 в 4K.
    func editPanorama(_ image: UIImage, prompt: String, references: [MaterialReference] = [], requestKey: String? = nil) async throws -> RenderedImage {
        let maxSide: CGFloat = 3072
        let scale = min(1, maxSide / max(image.size.width * image.scale, image.size.height * image.scale))
        let size = CGSize(width: max(1, (image.size.width * image.scale * scale).rounded()), height: max(1, (image.size.height * image.scale * scale).rounded()))
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = resized.jpegData(compressionQuality: 0.86) else { throw ClaudeError.api("Не удалось подготовить изображение.") }
        var body: [String: Any] = ["image": jpeg.base64EncodedString(), "prompt": prompt + MaterialReference.prompt(references), "engine": "auto",
                                   "size": "3072x1317", "aspectRatio": "21:9", "resolution": "4K"]
        let samples = references.filter(\.ready).compactMap { $0.jpeg?.base64EncodedString() }
        if !samples.isEmpty { body["references"] = samples }
        if let requestKey { body["requestKey"] = requestKey }
        let json = try await post("v1/ai/image-edit", body, timeout: RenderPolicy.requestTimeout)
        guard let base64 = json["image"] as? String, let data = Data(base64Encoded: base64), let result = UIImage(data: data) else { throw ClaudeError.badResponse }
        let id = json["engine"] as? String ?? "auto"
        return RenderedImage(image: result, engine: id, title: json["title"] as? String ?? id)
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
    func generateImage(prompt: String, prefer: String? = nil) async throws -> UIImage {
        var body: [String: Any] = ["prompt": prompt]
        if let prefer { body["prefer"] = prefer }
        let json = try await post("v1/ai/image", body, timeout: 300)
        guard let base64 = json["image"] as? String, let data = Data(base64Encoded: base64), let result = UIImage(data: data) else { throw ClaudeError.badResponse }
        return result
    }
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
        if title.isEmpty, let item, let index = Int(item) { title = String(format: "Кадр %lld".tr, index + 1) }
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
        while true {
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
            guard case .retry(let pause) = RenderPolicy.decide(failure, attempt: failed, attempts: attempts, active: watch.clock.active, limit: limit) else {
                if track { RenderJobs.report(context, nil) }
                if failure == .lostInBackground { throw RenderStop.timedOut }
                if let stop = watch.stop { throw stop }
                throw error
            }
            if failure == .transport { failed += 1 }
            // Свернули приложение — ждём возвращения (срок в фоне не идёт), потом повтор с тем же ключом.
            if UIApplication.shared.applicationState != .active { RenderJobs.report(context, .waiting) }
            while UIApplication.shared.applicationState != .active, !Task.isCancelled, !RenderJobs.isStopped(context.job) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            RenderJobs.report(context, .retrying)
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
        guard let url = error as? URLError, url.code != .cancelled else { return error is CancellationError ? .cancelled : .server }
        // Обрыв, пока приложение свёрнуто, — не неудачная попытка: вернёмся и повторим.
        return UIApplication.shared.applicationState == .active ? .transport : .lostInBackground
    }
}
