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

/// Двор и постройки — у объекта: комнаты добавляют, объединяют и правят, а участок один. Лежат рядом с обмерами дома: уходят вместе с
/// объектом и со «Стереть все данные».
enum LiveHouseStore {
    private static let names = ["live", "yard", "builds"]

    private static func file(_ name: String, _ id: UUID) -> URL { HouseScanStore.root.appendingPathComponent(name + "-" + id.uuidString + ".json") }
    private static func exists(_ name: String, _ id: UUID) -> Bool { FileManager.default.fileExists(atPath: file(name, id).path) }

    static func state(_ object: UUID) -> Data? { try? Data(contentsOf: file("live", object)) }

    @discardableResult static func save(state: Data, for object: UUID) -> Bool { write(state, to: file("live", object)) }

    static func yard(_ object: UUID) -> LiveYard? {
        (try? Data(contentsOf: file("yard", object))).flatMap { try? JSONDecoder().decode(LiveYard.self, from: $0) }
    }

    @discardableResult static func save(yard: LiveYard, for object: UUID) -> Bool {
        guard let data = try? JSONEncoder().encode(yard) else { return false }
        return write(data, to: file("yard", object))
    }

    static func hasYard(_ object: UUID, _ plans: [FloorPlan]) -> Bool { ([object] + keys(plans)).contains { exists("yard", $0) } }

    static func remove(_ id: UUID) {
        for name in names { try? FileManager.default.removeItem(at: file(name, id)) }
    }

    // MARK: Постройки ИИ, которые ещё не встали на участок

    static func builds(_ object: UUID) -> [[String: Any]] {
        (try? Data(contentsOf: file("builds", object))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
    }

    /// За постройку заплачено: лежит здесь, пока сцена не поставит её и не сохранит участок. Номер — по деталям: та же второй раз не встанет.
    @discardableResult static func keep(build: [String: Any], for object: UUID) -> String? {
        guard let parts = build["parts"].flatMap(LiveHouse.data) else { return nil }
        let id = AILaunch.mark([String(decoding: parts, as: UTF8.self)])
        let known = builds(object).filter { $0["id"] as? String != id } + [build.merging(["id": id]) { $1 }]
        return LiveHouse.data(known).map { write($0, to: file("builds", object)) } == true ? id : nil
    }

    /// Участок сохранён вместе с этими постройками.
    static func placed(_ ids: Set<String>, for object: UUID) {
        guard !ids.isEmpty, exists("builds", object) else { return }
        let left = builds(object).filter { !ids.contains($0["id"] as? String ?? "") }
        if left.isEmpty { try? FileManager.default.removeItem(at: file("builds", object)) } else if let data = LiveHouse.data(left) { _ = write(data, to: file("builds", object)) }
    }

    /// «Открыть» на готовой постройке: живой дом этого объекта, она встанет при входе.
    static func address(_ object: UUID?) -> ResultAddress { ResultAddress(.screen, id: "liveHouse", object: object) }

    // MARK: Комнаты и объекты меняются, двор остаётся

    /// Комната, у которой снимали двор: живой дом открываем с ней, а не с той, что правили последней.
    static func room(_ object: UUID, _ plans: [FloorPlan]) -> UUID? {
        adopt(object, plans)
        return base(object)?.room(in: plans)
    }

    private static func base(_ object: UUID) -> YardBase? { yard(object)?.base ?? state(object).flatMap(LiveHouse.base) }

    /// Прежняя версия хранила двор под номером дома или комнаты.
    static func keys(_ plans: [FloorPlan]) -> [UUID] { Array(Set(plans.map(\.id) + plans.compactMap(\.apartmentID))) }

    /// Двор прежней версии — самый поздний — теперь двор объекта.
    static func adopt(_ object: UUID, _ plans: [FloorPlan]) {
        for name in ["live", "yard"] where !exists(name, object) {
            func date(_ id: UUID) -> Date { (try? file(name, id).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
            guard let key = keys(plans).filter({ exists(name, $0) }).max(by: { date($0) < date($1) }) else { continue }
            let house = plans.filter { $0.apartmentID == key }, base = YardBase(house.isEmpty ? plans.filter { $0.id == key } : house)
            var kept = false
            if name == "yard" {
                if var yard = yard(key) { yard.base = base; kept = save(yard: yard, for: object) }
            } else if let old = state(key).flatMap({ try? JSONSerialization.jsonObject(with: $0) }), let data = LiveHouse.saved(old, base: base) {
                kept = save(state: data, for: object)
            }
            if kept { try? FileManager.default.removeItem(at: file(name, key)) }
        }
    }

    /// Комнаты переехали в другой объект. От дома, у которого снимали двор, в прежнем ничего не осталось — двор едет следом.
    static func hand(from old: ProjectWorkspace?, to new: ProjectWorkspace?) {
        guard let old, let new, let base = base(old.id), base.room(in: old.floorPlans) == nil, base.room(in: new.floorPlans) != nil else { return }
        for name in names where !exists(name, new.id) { try? FileManager.default.moveItem(at: file(name, old.id), to: file(name, new.id)) }
    }

    /// Копия объекта: двор свой, номера комнат в ней новые.
    static func copy(from old: UUID, to new: UUID, rooms: [String: String]) {
        for name in ["live", "yard"] {
            guard var text = try? String(contentsOf: file(name, old), encoding: .utf8) else { continue }
            for (was, now) in rooms { text = text.replacingOccurrences(of: was, with: now) }
            _ = write(Data(text.utf8), to: file(name, new))
        }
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
    /// «В смету»: "ok" — записали, "kept" — решили оставить как есть, "demo" — это пример, nil — не вышло.
    var onEstimate: ([(name: String, sum: Double)]) async -> String? = { _ in nil }
    /// Пол комнаты поменяли в сцене: записать в саму комнату. Возвращает её план.
    var onFloor: (UUID, String) -> FloorPlan? = { _, _ in nil }
    /// Чьи двор и постройки.
    var object = AppStore.looseWorkID
    /// Поправка города к ценам за метр.
    var region = HouseWear.Place()
    /// Настройки сетей объекта и нормы — как на экране «Инженерные сети».
    var networks: (saved: EngineeringSettings.Saved, standard: EngStandard)?
    /// Комната или объект — в историю кредитов.
    var place: AIPlace?

    private let files = LiveHouseFiles()
    private let voice = VoiceCommandRecognizer()
    private var networkAnswer: [String: Any]?
    private var plans: [FloorPlan]
    private var restarts = 0
    /// iPhone выгрузил страницу, пока на неё не смотрели: соберём заново, когда вернутся.
    private var lost = false
    private var open: String?
    private var watchdog: Task<Void, Never>?
    private var closed = false
    /// Сцену уже собирали: экран мог показаться снова после камеры.
    private(set) var started = false

    private static let handler = "live"
    private static let tierKey = "liveStudio.tier"
    private static let hintKey = "liveStudio.hint"

    init(_ request: LiveHouseRequest) {
        self.request = request
        plans = request.plans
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
        started = true
        ready = false
        lost = false
        var extras = LiveHouse.Extras()
        extras.demo = request.demo
        extras.yard = yard ?? (request.demo ? nil : LiveHouseStore.yard(object))
        extras.state = state ?? (request.demo ? nil : LiveHouseStore.state(object))
        extras.builds = request.demo ? [] : LiveHouseStore.builds(object)
        extras.title = { $0.tr }
        extras.locale = AppLanguage.isRussian ? "ru-RU" : Locale.current.identifier(.bcp47)
        extras.words = Self.words
        extras.open = open
        extras.only = request.only
        extras.tier = min(3, Self.tier + restarts)
        extras.hint = !UserDefaults.standard.bool(forKey: Self.hintKey)
        extras.buildPrice = request.demo ? nil : price
        extras.facadePrices = LiveHouse.facades.compactMapValues { HouseWear.of($0)?.perMeter(region) }
        extras.floorPrices = LiveHouse.floors.mapValues { id in
            let price = StudioPriceBook.floor(id)
            return price.material * region.materials + price.labor * region.labor
        }
        extras.workPrices = (region.materials, region.labor)
        extras.textScale = min(1.5, UIFontMetrics.default.scaledValue(for: 16) / 16)
        let plans = HouseBuildBox(value: plans), chosen = request.chosen, more = HouseBuildBox(value: extras)
        Task {
            let made = await Task.detached(priority: .userInitiated) {
                (scene: LiveHouse.scene(plans: plans.value, chosen: chosen, extras: more.value).flatMap(LiveHouse.data), base: YardBase(plans.value))
            }.value
            guard !closed else { return }
            guard let scene = made.scene else { onExit(.failed); return }
            base = made.base
            files.house = scene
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

    /// Двор и постройки этого захода: у примера больше нигде и нет, а своё не пропадёт с экрана, даже когда на iPhone кончилось место.
    private var yard: LiveYard?
    private var state: Data?
    /// Стены дома в нынешней раскладке: с ними сохраняются двор и постройки.
    private var base: YardBase?
    /// Что сказать, когда сцена появится.
    private var later: String?
    private var toldFull = false

    /// Экран закрыли: сцена не рисует и не держит память.
    func close() {
        guard !closed else { return }
        closed = true
        watchdog?.cancel()
        calm?.cancel()
        voice.stop()
        web.stopLoading()
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.load(URLRequest(url: URL(string: "about:blank")!))
    }

    func sleep() { web.evaluateJavaScript("window.LiveStudio?.sleep()", completionHandler: nil) }
    func wake() { if lost { load() } else { web.evaluateJavaScript("window.LiveStudio?.wake()", completionHandler: nil) } }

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
        self.yard = yard
        if !request.demo, !LiveHouseStore.save(yard: yard, for: object) { later = "Двор не сохранился: на iPhone мало места.".tr }
        open = "scan"
        load()
    }

    /// Слова сцены на языке приложения. По‑русски — только те, что на iPad звучат иначе: «Двор в iPad», а не «в телефоне».
    private static let words: [String: String] = {
        guard let url = Bundle.main.url(forResource: "strings", withExtension: "json", subdirectory: "LiveStudio"),
              let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([String].self, from: data) else { return [:] }
        return Dictionary(list.map { ($0, $0.tr) }, uniquingKeysWith: { a, _ in a }).filter { $0.key != $0.value }
    }()

    /// Насколько проще рисовать: по памяти iPhone, а не успевал — как подобрала сама сцена. Тормозить могло и от жары или записи экрана:
    /// через неделю пробуем на ступень красивее.
    private static var tier: Int {
        let memory = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824, own = memory < 3.3 ? 3 : memory < 4.5 ? 2 : memory < 6.5 ? 1 : 0
        let defaults = UserDefaults.standard
        guard let saved = defaults.object(forKey: tierKey) as? Int, saved > own else { return own }
        guard Date().timeIntervalSince(defaults.object(forKey: tierKey + ".at") as? Date ?? .distantPast) > 7 * 86_400 else { return saved }
        remember(tier: saved - 1)
        return saved - 1
    }

    private static func remember(tier: Int) {
        UserDefaults.standard.set(min(max(tier, 0), 3), forKey: tierKey)
        UserDefaults.standard.set(Date(), forKey: tierKey + ".at")
    }

    // MARK: Ответы

    fileprivate func answer(_ kind: String, _ body: [String: Any]) async -> Any? {
        guard !closed else { return nil }
        switch kind {
        case "haptic":
            Haptics.tap()
        case "ready":
            watchdog?.cancel()
            // Подсказку сцена показывает, только когда ей больше нечего показать.
            if open == nil, !request.only { UserDefaults.standard.set(true, forKey: Self.hintKey) }
            open = nil
            withAnimation(.easeOut(duration: 0.3)) { ready = true }
            if let later { say(later) }
            later = nil
            calm?.cancel()
            calm = Task { [weak self] in
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { self?.restarts = 0 }
            }
        case "save":
            guard let state = body["state"], let data = LiveHouse.saved(state, base: base) else { return nil }
            self.state = data
            guard !request.demo else { return nil }
            if LiveHouseStore.save(state: data, for: object) {
                LiveHouseStore.placed(LiveHouse.builds(ofState: state), for: object)
            } else if !toldFull {
                toldFull = true
                say("Участок не сохраняется: на iPhone мало места.".tr)
            }
        case "floor":
            guard let room = (body["room"] as? String).flatMap(UUID.init(uuidString:)), let material = body["mat"] as? String,
                  let plan = onFloor(room, material), let at = plans.firstIndex(where: { $0.id == room }) else { return nil }
            plans[at] = plan
        case "own":
            AppNavigator.shared.go(body["what"] as? String == "scan" ? .yardScan : body["what"] as? String == "build" ? .buildWords : .liveHouse)
        case "tier":
            if let tier = (body["tier"] as? NSNumber)?.intValue { Self.remember(tier: tier) }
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
            return await onEstimate(items)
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

    /// iPhone отобрал память у страницы: ещё раз, проще; третий раз подряд — обычный 3D. Пока приложение свёрнуто или поверх камера, это
    /// обычное дело: соберём сцену, когда вернутся.
    fileprivate func restart() {
        guard !closed else { return }
        guard UIApplication.shared.applicationState == .active, !scanning else { lost = true; return }
        restarts += 1
        if restarts > 2 { onExit(.failed) } else { load() }
    }

    /// Минута без сбоев — прошлые не в счёт.
    private var calm: Task<Void, Never>?

    private func engineering() async -> [String: Any]? {
        if let networkAnswer { return networkAnswer }
        let plans = HouseBuildBox(value: plans), kind = request.kind, networks = networks
        let names = Dictionary(self.plans.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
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
        guard !text.isEmpty, !request.demo else { return nil }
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
                try await ServerAIClient(base: base).owned(PaidOwner(object: object)).structured(system: system, turns: [ClaudeTurn(role: .user, text: text)], toolName: LiveHouse.buildTool,
                                                                toolDescription: "3D‑модель постройки", schema: schema, maxTokens: 9000)
            }
            guard let made = LiveHouse.checkedBuild(data) else { return nil }
            // Сначала на диск: уйти со сцены могли раньше, чем она её поставит.
            let id = LiveHouseStore.keep(build: made, for: object) ?? ""
            Haptics.success()
            if closed {
                TaskCenter.shared.ready("yard-build-" + id, kind: "render", title: AIWork.yardBuild.title.tr, symbol: "hammer.fill", stage: "Готово".tr,
                                        place: nil, address: LiveHouseStore.address(object))
            }
            return made.merging(["id": id]) { $1 }
        } catch is CancellationError {
            return ["quiet": true]
        } catch {
            Haptics.warning()
            if closed { HelperCenter.shared.failed(error, action: AIWork.yardBuild.title) }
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
    @State private var asked: CheckedContinuation<String?, Never>?
    /// После камеры экран показывается снова: второй раз не начинаем.
    @State private var begun = false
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
        // Дом ещё строится, и кнопки сцены под её заставкой.
        .overlay(alignment: .topLeading) {
            if !model.ready { CircleGlassButton("chevron.left", label: "Назад", tone: .dark) { done(.back) }.padding(.leading, 14).padding(.top, 12) }
        }
        .statusBarHidden(false)
        .preferredColorScheme(.dark)
        .onAppear(perform: begin)
        // Под камерой и окном кредитов экран не виден, но открыт.
        .onDisappear { if !model.scanning, !model.topUp { model.close() } }
        .onChange(of: phase) { _, phase in if phase != .active { model.sleep() } else if !model.scanning { model.wake() } }
        .fullScreenCover(isPresented: $model.scanning, onDismiss: scanned) {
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
        guard !begun else { return }
        begun = true
        model.onExit = { exit in done(exit) }
        model.onEstimate = { items in await put(items) }
        model.onFloor = { room, material in lay(material, in: room) }
        model.region = HouseMoney.place(store)
        if !model.request.demo {
            model.object = store.activeProjectID ?? AppStore.looseWorkID
            LiveHouseStore.adopt(model.object, store.floorPlans)
            model.networks = (EngineeringSettings.load(store.activeProjectID), StudioNetworks.automaticStandard(region: store.userRegion))
        }
        model.place = AIPlace(title: store.inObject ? store.projectDisplayName : "", objectID: store.activeProjectID)
        // «Снять двор», а он ещё не снят: сразу камера, дом соберётся уже со двором.
        guard model.request.open == "scan", !model.request.demo, LiveHouseStore.yard(model.object) == nil else { model.load(); return }
        Task {
            // Окно студии само ещё открывается, а два окна во весь экран разом iOS не показывает.
            try? await Task.sleep(for: .milliseconds(450))
            model.scanning = true
        }
    }

    /// Камеру закрыли. Пришли только снимать и передумали — обратно; камера здесь не умеет — двор показан примерно.
    private func scanned() {
        if model.started { model.wake() } else if YardScanModel.supported { done(.back) } else { model.load() }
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

    // MARK: Пол — в саму комнату

    /// Тот же пол в студии, смете и прогулке; живая сцена возьмёт его из комнаты.
    private func lay(_ material: String, in room: UUID) -> FloorPlan? {
        guard !model.request.demo, let id = LiveHouse.floors[material], let floor = FinishCatalog.floors.first(where: { $0.id == id }), var plan = store.planInAnyObject(room) else { return nil }
        if plan.proposals.isEmpty { plan.proposals = [WalkPainting.blank(for: plan)] }
        let at = model.request.chosen[room].flatMap { id in plan.proposals.firstIndex { $0.id == id } } ?? plan.proposals.count - 1
        plan.proposals[at].floor.pattern = floor.id
        plan.proposals[at].floor.material = floor.name
        plan.proposals[at].floor.color = FinishNames.floors[floor.id]?.hex ?? plan.proposals[at].floor.color
        plan.proposals[at].floor.english = FinishNames.floors[floor.id]?.english ?? ""
        plan.proposals[at].editedAt = Date()
        store.updatePlanInAnyObject(plan)
        return plan
    }

    // MARK: «В смету»: постройки участка — своими строками бюджета объекта

    private func put(_ items: [(name: String, sum: Double)]) async -> String? {
        guard !model.request.demo else { return "demo" }
        let transfer = store.yardTransfer(model.object, items: items)
        guard let ask = store.budgetQuestion(transfer) else { return store.putToBudget(transfer) > 0 ? "ok" : nil }
        pending = transfer
        question = ask
        return await withCheckedContinuation { asked = $0 }
    }

    private func decide(_ answer: BudgetAnswer?) {
        guard let continuation = asked else { question = nil; return }
        asked = nil
        question = nil
        let transfer = pending
        pending = nil
        guard let answer, let transfer else { continuation.resume(returning: "kept"); return }
        continuation.resume(returning: store.putToBudget(transfer, answer: answer) > 0 ? "ok" : nil)
    }
}

extension AppStore {
    /// Постройки участка из живой студии — одной своей статьёй: повторный перенос заменяет прежний, и сделанный прежней версией — под
    /// номером дома или комнаты.
    func yardTransfer(_ object: UUID, items: [(name: String, sum: Double)]) -> BudgetTransfer {
        let known = LiveHouseStore.keys(floorPlans).first { ledger.planned(from: "yard-" + $0.uuidString) != nil }
        let source = "yard-" + (known ?? object).uuidString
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
