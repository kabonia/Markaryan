import SwiftUI
import UIKit
import WebKit

// MARK: - Живая студия: дом с участком, который крутят, нажимают и достраивают
// Рисует страница LiveStudio/ (исходники tools/live-studio), данные и ответы — отсюда: план, трубы, цены, постройка по словам,
// съёмка двора. Сцена не поднялась — студия показывает обычный 3D‑дом.

/// Что открыть.
struct LiveHouseRequest: Identifiable {
    let id = UUID()
    var plans: [FloorPlan]
    /// Вариант дизайна каждой комнаты (id плана → id варианта).
    var chosen: [UUID: UUID] = [:]
    var kind: ProjectKind = .house
    /// Пример: двор и постройки не сохраняются.
    var demo = false
    /// Что сделать сразу: "xray", "scan" или слова.
    var open: String?
    /// Только «Рентген» — с экрана «Электрика и трубы».
    var only = false

    /// Чьи постройки и двор: дом, иначе комната.
    var key: UUID { plans.first.map { $0.apartmentID ?? $0.id } ?? id }
}

extension Transaction {
    /// Сменить картинку без движения окна.
    static var still: Transaction {
        var still = Transaction()
        still.disablesAnimations = true
        return still
    }
}

/// Чем закончили.
enum LiveHouseExit: Equatable {
    /// «‹» — выйти.
    case back
    /// «План» — комнаты и план дома.
    case plan
    /// «Мебель и стены» этой комнаты.
    case room(UUID)
    /// Посчитать электрику и воду.
    case engineering
    /// Сцена не запустилась на этом iPhone.
    case failed
}

// MARK: Файлы: постройки и снятый двор

/// Лежат рядом с обмерами дома: уходят вместе с объектом и со «Стереть все данные».
enum LiveHouseStore {
    private static func file(_ name: String, _ id: UUID) -> URL { HouseScanStore.root.appendingPathComponent(name + "-" + id.uuidString + ".json") }

    static func state(_ id: UUID) -> Data? { try? Data(contentsOf: file("live", id)) }

    @discardableResult static func save(state: Data, for id: UUID) -> Bool { write(state, to: file("live", id)) }

    static func yard(_ id: UUID) -> LiveYard? {
        (try? Data(contentsOf: file("yard", id))).flatMap { try? JSONDecoder().decode(LiveYard.self, from: $0) }
    }

    @discardableResult static func save(yard: LiveYard, for id: UUID) -> Bool {
        guard let data = try? JSONEncoder().encode(yard) else { return false }
        return write(data, to: file("yard", id))
    }

    static func remove(_ id: UUID) {
        for name in ["live", "yard"] { try? FileManager.default.removeItem(at: file(name, id)) }
    }

    private static func write(_ data: Data, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: HouseScanStore.root, withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}

// MARK: - Файлы страницы

/// Отдаёт странице её файлы из приложения и план дома (`house.json`). Сети у страницы нет.
private final class LiveHouseFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "livehouse"
    static let start = URL(string: scheme + "://app/index.html")!
    var house = Data()

    private static let folder = Bundle.main.url(forResource: "LiveStudio", withExtension: nil)

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = String(url.path.dropFirst())
        guard let data = path == "house.json" ? house : file(path) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let headers = ["Content-Type": type(path), "Content-Length": String(data.count), "Access-Control-Allow-Origin": "*", "Cache-Control": "no-store"]
        if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) { task.didReceive(response) }
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    private func file(_ path: String) -> Data? {
        guard !path.contains(".."), let folder = Self.folder else { return nil }
        return try? Data(contentsOf: folder.appendingPathComponent(path), options: .mappedIfSafe)
    }

    private func type(_ path: String) -> String {
        switch (path as NSString).pathExtension {
        case "html": return "text/html; charset=utf-8"
        case "js": return "text/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "webp": return "image/webp"
        default: return "application/octet-stream"
        }
    }
}

// MARK: - Разговор со сценой

@MainActor final class LiveHouseModel: NSObject, ObservableObject {
    let request: LiveHouseRequest
    /// Сцена на экране.
    @Published private(set) var ready = false
    /// Снимаем двор: камера поверх сцены.
    @Published var scanning = false
    /// Слушаем человека: что уже услышали.
    @Published private(set) var hearing: String?
    /// Не хватает кредитов: окно пополнения.
    @Published var topUp = false
    let web: WKWebView

    var onExit: (LiveHouseExit) -> Void = { _ in }
    /// «В смету»: true — записали.
    var onEstimate: ([(name: String, sum: Double)]) async -> Bool = { _ in false }
    /// Настройки сетей объекта и нормы — как на экране «Инженерные сети».
    var networks: (saved: EngineeringSettings.Saved, standard: EngStandard)?
    /// Комната или объект — в историю кредитов.
    var place: AIPlace?

    private let files = LiveHouseFiles()
    private let voice = VoiceCommandRecognizer()
    private var networkAnswer: [String: Any]?
    private var restarts = 0
    private var open: String?
    private var watchdog: Task<Void, Never>?
    private var closed = false

    private static let handler = "live"
    private static let tierKey = "liveStudio.tier"
    private static let hintKey = "liveStudio.hint"

    init(_ request: LiveHouseRequest) {
        self.request = request
        open = request.open
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(files, forURLScheme: LiveHouseFiles.scheme)
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.addScriptMessageHandler(LiveHouseEar(self), contentWorld: .page, name: Self.handler)
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
    }

    // MARK: Запуск

    /// План → сцена: комнаты считаются не на главном потоке, экран не замирает.
    func load() {
        guard !closed else { return }
        ready = false
        var extras = LiveHouse.Extras()
        extras.yard = request.demo ? demoYard : LiveHouseStore.yard(request.key)
        extras.state = request.demo ? demoState : LiveHouseStore.state(request.key)
        extras.locale = AppLanguage.isRussian ? "ru-RU" : Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        extras.words = Self.words
        extras.open = open
        extras.only = request.only
        extras.tier = min(3, Self.tier + restarts)
        extras.hint = !UserDefaults.standard.bool(forKey: Self.hintKey)
        extras.buildPrice = price
        extras.floorPrices = Dictionary(uniqueKeysWithValues: ["oak", "walnut"].map { ($0, StudioPriceBook.floor($0).total) })
        let plans = HouseBuildBox(value: request.plans), chosen = request.chosen, more = HouseBuildBox(value: extras)
        Task {
            let made = await Task.detached(priority: .userInitiated) {
                LiveHouse.scene(plans: plans.value, chosen: chosen, extras: more.value).flatMap(LiveHouse.data)
            }.value
            guard !closed else { return }
            guard let made else { onExit(.failed); return }
            files.house = made
            web.load(URLRequest(url: LiveHouseFiles.start))
        }
        // Страница молчит — не держим человека у пустого экрана.
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000_000)
            guard !Task.isCancelled, let self, !self.ready, !self.closed else { return }
            self.onExit(.failed)
        }
    }

    /// Двор и постройки примера живут, пока открыт экран.
    private var demoYard: LiveYard?
    private var demoState: Data?

    /// Экран закрыли: сцена не рисует и не держит память.
    func close() {
        guard !closed else { return }
        closed = true
        watchdog?.cancel()
        voice.stop()
        web.stopLoading()
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.load(URLRequest(url: URL(string: "about:blank")!))
    }

    func sleep() { web.evaluateJavaScript("window.LiveStudio?.sleep()", completionHandler: nil) }
    func wake() { web.evaluateJavaScript("window.LiveStudio?.wake()", completionHandler: nil) }

    /// Сказать сцене словами: «зима», «баня из бревна», «покажи кухню».
    func command(_ text: String) { call("command", text) }
    /// Короткий ответ внизу сцены.
    func say(_ text: String) { call("say", text) }

    private func call(_ name: String, _ text: String) {
        guard let data = try? JSONEncoder().encode([text]), let list = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.LiveStudio?.\(name)(\(list)[0])", completionHandler: nil)
    }

    /// Двор сняли: сцена собирается заново, двор появляется золотой волной.
    func apply(_ yard: LiveYard) {
        if request.demo { demoYard = yard } else { LiveHouseStore.save(yard: yard, for: request.key) }
        open = "scan"
        load()
    }

    /// Слова сцены на языке приложения; по‑русски переводить нечего.
    private static let words: [String: String] = {
        guard !AppLanguage.isRussian, let url = Bundle.main.url(forResource: "strings", withExtension: "json", subdirectory: "LiveStudio"),
              let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([String].self, from: data) else { return [:] }
        return Dictionary(list.map { ($0, $0.tr) }, uniquingKeysWith: { a, _ in a })
    }()

    /// Насколько проще рисовать: что подобрала сама сцена, а в первый раз — по памяти iPhone.
    private static var tier: Int {
        if let saved = UserDefaults.standard.object(forKey: tierKey) as? Int { return saved }
        let memory = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        return memory < 3.3 ? 3 : memory < 4.5 ? 2 : memory < 6.5 ? 1 : 0
    }

    // MARK: Ответы

    fileprivate func answer(_ kind: String, _ body: [String: Any]) async -> Any? {
        guard !closed else { return nil }
        switch kind {
        case "haptic":
            Haptics.tap()
        case "ready":
            watchdog?.cancel()
            open = nil
            UserDefaults.standard.set(true, forKey: Self.hintKey)
            withAnimation(.easeOut(duration: 0.3)) { ready = true }
        case "save":
            guard let state = body["state"], let data = LiveHouse.data(state) else { return nil }
            if request.demo { demoState = data } else { LiveHouseStore.save(state: data, for: request.key) }
        case "tier":
            if let tier = (body["tier"] as? NSNumber)?.intValue { UserDefaults.standard.set(min(max(tier, 0), 3), forKey: Self.tierKey) }
        case "eng":
            return await engineering()
        case "build":
            return await build(String((body["text"] as? String ?? "").prefix(300)))
        case "voice":
            return await listen()
        case "estimate":
            let items = (body["items"] as? [[String: Any]] ?? []).compactMap { item -> (name: String, sum: Double)? in
                guard let name = item["name"] as? String, let sum = (item["sum"] as? NSNumber)?.doubleValue, sum.isFinite, sum > 0 else { return nil }
                return (name, sum)
            }
            guard !items.isEmpty else { return nil }
            return await onEstimate(items) ? "ok" : nil
        case "scan":
            sleep()
            scanning = true
        case "edit":
            if let id = (body["room"] as? String).flatMap(UUID.init(uuidString:)) { onExit(.room(id)) }
        case "plan":
            onExit(.plan)
        case "engineering":
            onExit(.engineering)
        case "close":
            onExit(.back)
        case "lost":
            restart()
        case "fail":
            onExit(.failed)
        default:
            break
        }
        return nil
    }

    /// iPhone отобрал память у страницы: ещё раз, проще; второй раз — обычный 3D.
    fileprivate func restart() {
        guard !closed else { return }
        restarts += 1
        if restarts > 2 { onExit(.failed) } else { load() }
    }

    private func engineering() async -> [String: Any]? {
        if let networkAnswer { return networkAnswer }
        let plans = HouseBuildBox(value: request.plans), kind = request.kind, networks = networks
        let names = Dictionary(request.plans.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let made = await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<[String: Any]> in
            var input = EngineeringInput(plans: plans.value, kind: kind)
            if let networks {
                input = EngineeringInput(plans: plans.value, kind: kind, options: networks.saved.options, edits: networks.saved.edits,
                                         standard: networks.saved.options.standard ?? networks.standard)
            }
            return HouseBuildBox(value: LiveHouse.engineering(Engineering.plan(input), names: names) { $0.tr })
        }.value.value
        networkAnswer = made
        return made
    }

    // MARK: Постройка по словам

    /// «2 кредита» — на кнопке сцены; оплата выключена — без цены.
    private var price: String? {
        let price = BillingCenter.shared.price(.yardBuild)
        guard BillingCenter.shared.me?.enabled == true, price.credits != nil else { return nil }
        return price.text
    }

    private func build(_ text: String) async -> [String: Any]? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let base = AIServerConfig.baseURL, AppNetwork.shared.online else {
            return ["error": "Интернета нет. Готовые постройки ставятся и без него.".tr]
        }
        guard await AIConsent.require(.text) else { return ["quiet": true] }
        let gate = BillingCenter.shared.gate(.yardBuild, online: true)
        if case .topUp = gate.action {
            topUp = true
            return ["quiet": true]
        }
        let schema = (try? JSONSerialization.jsonObject(with: Data(LiveHouse.buildSchema.utf8))) as? [String: Any] ?? [:]
        let system = LiveHouse.buildSystem(language: AppLanguage.code)
        do {
            let data = try await AILaunch(.yardBuild, price: gate.price, place: place).run {
                try await ServerAIClient(base: base).structured(system: system, turns: [ClaudeTurn(role: .user, text: text)], toolName: LiveHouse.buildTool,
                                                                toolDescription: "3D‑модель постройки", schema: schema, maxTokens: 9000)
            }
            guard let made = LiveHouse.checkedBuild(data) else { return nil }
            Haptics.success()
            return made
        } catch is CancellationError {
            return ["quiet": true]
        } catch {
            Haptics.warning()
            return ["error": SavedFailure(error).text]
        }
    }

    // MARK: Голос

    /// Слушаем, пока человек говорит: замолчал на секунду с небольшим — отдаём сцене.
    private func listen() async -> String? {
        if hearing != nil { stopListening(); return nil }
        await voice.start()
        guard voice.listening else {
            if let problem = voice.problem { say(problem) }
            return nil
        }
        hearing = ""
        var last = "", quiet = 0.0, total = 0.0
        while voice.listening, hearing != nil, total < 20 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            total += 0.1
            if voice.text != last { last = voice.text; hearing = last; quiet = 0 } else { quiet += 0.1 }
            if !last.isEmpty, quiet > 1.4 { break }
            if last.isEmpty, quiet > 6 { break }
        }
        let said = voice.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cancelled = hearing == nil
        voice.stop()
        hearing = nil
        return cancelled || said.isEmpty ? nil : said
    }

    func stopListening() {
        hearing = nil
        voice.stop()
    }
}

/// Держит экран слабо: иначе страница и экран держали бы друг друга.
private final class LiveHouseEar: NSObject, WKScriptMessageHandlerWithReply {
    private weak var model: LiveHouseModel?
    @MainActor init(_ model: LiveHouseModel) { self.model = model }

    @MainActor func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return (nil, nil) }
        return (await model?.answer(kind, body) ?? NSNull(), nil)
    }
}

extension LiveHouseModel: WKNavigationDelegate {
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { restart() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { if !closed { onExit(.failed) } }
}

// MARK: - Экран

private struct LiveHousePage: UIViewRepresentable {
    let model: LiveHouseModel
    func makeUIView(context: Context) -> WKWebView { model.web }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

struct LiveHouseScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var phase
    @StateObject private var model: LiveHouseModel
    @State private var question: BudgetQuestion?
    @State private var pending: BudgetTransfer?
    @State private var asked: CheckedContinuation<Bool, Never>?
    private let done: (LiveHouseExit) -> Void

    @MainActor init(_ request: LiveHouseRequest, done: @escaping (LiveHouseExit) -> Void) {
        _model = StateObject(wrappedValue: LiveHouseModel(request))
        self.done = done
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            LiveHousePage(model: model).ignoresSafeArea()
            if let words = model.hearing { ear(words) }
        }
        .statusBarHidden(false)
        .preferredColorScheme(.dark)
        .onAppear(perform: begin)
        .onDisappear { model.close() }
        .onChange(of: phase) { _, phase in if phase == .active { model.wake() } else { model.sleep() } }
        .fullScreenCover(isPresented: $model.scanning, onDismiss: { model.wake() }) {
            YardScanScreen(plans: model.request.plans) { yard in
                model.scanning = false
                if let yard { model.apply(yard) }
            }
        }
        .sheet(isPresented: $model.topUp) { PlaceWindow(.credits) }
        .confirmationDialog(Text(verbatim: question?.title ?? ""), isPresented: Binding(get: { question != nil }, set: { if !$0 { decide(nil) } }),
                            titleVisibility: .visible) {
            if let question {
                Button(question.button(.replace)) { decide(.replace) }
                Button(question.button(.add)) { decide(.add) }
            }
            Button("Оставить как есть", role: .cancel) { decide(nil) }
        }
        .helperScreen("Живая студия")
        // Внизу свой микрофон: он понимает «зима», «баня из бревна», «покажи кухню».
        .hidesAssistantOrb()
    }

    private func begin() {
        model.onExit = { exit in done(exit) }
        model.onEstimate = { items in await put(items) }
        if !model.request.demo {
            model.networks = (EngineeringSettings.load(store.activeProjectID), StudioNetworks.automaticStandard(region: store.userRegion))
        }
        model.place = AIPlace(title: store.inObject ? store.projectDisplayName : "", objectID: store.activeProjectID)
        model.load()
    }

    /// Слышим — видно, что именно; касание останавливает.
    private func ear(_ words: String) -> some View {
        Button { model.stopListening() } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.accent)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                Text(verbatim: words.isEmpty ? "Говорите…".tr : words).maketFont(17, .semibold).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .background(Color.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14).padding(.bottom, 14)
        .transition(.opacity)
        .accessibilityHint(Text("Остановить"))
    }

    // MARK: «В смету»: постройки участка — своими строками бюджета объекта

    private func put(_ items: [(name: String, sum: Double)]) async -> Bool {
        guard !model.request.demo else { return false }
        let transfer = store.yardTransfer(model.request.key, items: items)
        guard let ask = store.budgetQuestion(transfer) else { return store.putToBudget(transfer) > 0 }
        pending = transfer
        question = ask
        return await withCheckedContinuation { asked = $0 }
    }

    private func decide(_ answer: BudgetAnswer?) {
        guard let continuation = asked else { question = nil; return }
        asked = nil
        question = nil
        let saved = answer.map { answer in pending.map { store.putToBudget($0, answer: answer) > 0 } ?? false } ?? false
        pending = nil
        continuation.resume(returning: saved)
    }
}

extension AppStore {
    /// Постройки участка из живой студии — одной своей статьёй: повторный перенос заменяет прежний.
    func yardTransfer(_ key: UUID, items: [(name: String, sum: Double)]) -> BudgetTransfer {
        let source = "yard-" + key.uuidString
        return BudgetTransfer(source: source, scope: .extra, lines: [BudgetTransfer.Line(article: "Постройки на участке", amount: items.reduce(0) { $0 + $1.sum })],
                              itemID: source)
    }
}

#if DEBUG
/// Снимки экрана: пример «Дом в соснах».
struct LiveHouseDemoRoute: View {
    let state: String

    static let yard = LiveYard(border: [PlanPoint(x: -9, y: -8), PlanPoint(x: 24, y: -9), PlanPoint(x: 25, y: 22), PlanPoint(x: -8, y: 23)],
                               terrace: [PlanPoint(x: 2, y: 12), PlanPoint(x: 11, y: 12), PlanPoint(x: 11, y: 16), PlanPoint(x: 2, y: 16)],
                               trees: [.init(x: -5, y: 18, height: 8, leafy: true), .init(x: 20, y: 17, height: 13, leafy: false),
                                       .init(x: 21, y: -4, height: 13, leafy: false), .init(x: -6, y: -3, height: 7, leafy: true)])

    var body: some View {
        LiveHouseScreen(LiveHouseRequest(plans: DemoContent.villa().rooms, demo: true, open: command, only: state == "live-only")) { _ in }
    }

    private var command: String? {
        switch state {
        case "live-xray", "live-only": return "xray"
        case "live-winter": return "зима"
        case "live-build": return "беседка 4 на 5"
        case "live-yard": return "scan"
        default: return nil
        }
    }
}
#endif
