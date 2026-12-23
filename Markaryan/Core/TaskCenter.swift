import SwiftUI
import UIKit

// MARK: - Задачи, которые идут, пока пользуетесь приложением: прогулка по рендеру, живой рендер 360°, кадры дома, рендеры,
// смета по документам. Экран задачи можно свернуть — плашка поверх приложения показывает ход, «Открыть» ведёт к самому
// результату (адрес — Core/ResultAddress.swift, открывает Core/ResultOpener.swift). Готовое ждёт на плашке, пока его не
// открыли или не закрыли, — и после перезапуска приложения. Результат уже на экране (`.showsResult(адрес)`) — плашки нет.
// Ход пишет LiveProgress (тот же, что в Dynamic Island), поэтому функции менять почти не нужно.

@MainActor
final class TaskCenter: ObservableObject {
    static let shared = TaskCenter()

    struct Item: Identifiable, Equatable {
        let id: String
        let kind: String
        var title: String
        var symbol: String
        var stage: String
        var progress: Double = 0
        var finished = false
        var failed = false
        var action: String?
        var updatedAt = Date()
        /// Что делается сейчас внутри задачи («Кухня · ИИ рисует фотореализм · ещё 2 в работе»); nil — как в `stage`.
        var detail: String?
        /// Когда задачу запустили — на плашке идёт время, видно, что она жива.
        var startedAt = Date()
        /// «≈ ещё 4 мин» — по настоящей скорости задачи; nil — пока неизвестно.
        var remaining: String?
        /// Можно остановить с плашки.
        var stoppable = false
        /// Не вышло, а экран дал «Повторить» (повтор продолжает с того же места по ключу задачи).
        var retryable = false
        /// Шаги процесса (те же, что в Dynamic Island: «Чтение», «Объёмы»… или кадры) и текущий шаг (с 0); пусто — без шагов.
        var steps: [String] = []
        var step: Int?
        /// Где идёт: объект или комната («Квартира на Ленина»), nil — не известно.
        var place: String?
        /// Последние смены этапа со временем — журнал на экране «Что сейчас происходит» (не больше `logLimit`).
        var log: [LogEntry] = []
        /// Куда ведёт «Открыть»: эта смета, эта картинка. nil — пока не известно (рендер студии узнаёт свой файл в конце).
        var address: ResultAddress?
    }

    /// Запись журнала процесса: когда и что началось.
    struct LogEntry: Identifiable, Equatable {
        let id = UUID()
        let time: Date
        var text: String
    }

    /// Сколько последних смен этапа помнить у задачи.
    static let logLimit = 8

    /// Экран, который открывает «Открыть» на плашке (поверх всего приложения).
    enum Screen: Identifiable {
        case walk(map: WalkMap, bodies: [WallBody]?, title: String)
        case house(twin: HouseTwin, look: TwinLook)
        var id: String {
            switch self {
            case .walk(let map, _, let title): return "walk-\(title)-\(map.rooms.count)"
            case .house(let twin, _): return "house-\(twin.size)-\(twin.eave)"
            }
        }
    }

    @Published private(set) var items: [Item] = []
    @Published var presented: Screen?
    /// Открыт экран «Что сейчас происходит» этой задачи (касание плашки или карточки в Dynamic Island); nil — закрыт.
    @Published var detailID: String?
    /// Процессы, о которых знает только карточка Dynamic Island (приложение перезапускали): их показывает экран подробностей.
    private(set) var orphans: [String: Item] = [:]
    /// Как вернуться к результату задачи (экран, откуда её запустили); без него — вкладка по виду задачи.
    private var openers: [String: @MainActor () -> Void] = [:]
    /// Как остановить задачу (экран передал сам); без него — рендеры с ключом задачи (`RenderJobKey`).
    private var stoppers: [String: @MainActor () -> Void] = [:]
    /// «Повторить» на плашке задачи, которая не удалась (экран передал сам).
    private var retriers: [String: @MainActor () -> Void] = [:]
    /// Этапы кадров, которые рисуются сейчас: ход задачи между готовыми кадрами.
    private var batches: [String: RenderBatch] = [:]
    /// Задан приложением: открыть вкладку по виду задачи (смета → «Смета», рендеры → «Дизайн»).
    var openKind: (@MainActor (String) -> Void)?
    /// Готовое, которое ещё не открыли, — на диске.
    private var shelf = ReadyShelf()
    private static var shelfURL: URL { UserDataPaths.base.appendingPathComponent("ready-results.json") }
    /// Окно поверх приложения, с которого запустили задачу: остались на нём до конца — оно само покажет готовое.
    private var homes: [String: Home] = [:]
    private struct Home { weak var screen: UIViewController? }
    private var deletions: NSObjectProtocol?
    /// Задачи этого запуска: остановили и убрали — её запоздалый финал плашку не возвращает.
    private var started: Set<String> = []

    private init() {
        guard !ScreenshotMode.active else { return }
        shelf = ReadyShelf.load(Self.shelfURL)
        items = shelf.items.map(Self.item)
        deletions = NotificationCenter.default.addObserver(forName: DataDeletion.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshReady() }
        }
    }

    var running: [Item] { items.filter { !$0.finished } }

    /// `total` — сколько кадров в задаче (этапы рисующихся кадров двигают ход между готовыми); `stop` — как остановить.
    /// `steps` — шаги процесса (их видно на экране подробностей), `place` — объект или комната, `startedAt` — когда процесс
    /// начался на самом деле (продолжение после перезапуска приложения).
    func start(_ id: String, kind: String, title: String, symbol: String, stage: String, total: Int? = nil,
               steps: [String] = [], place: String? = nil, startedAt: Date? = nil,
               open: (@MainActor () -> Void)?, stop: (@MainActor () -> Void)? = nil, retry: (@MainActor () -> Void)? = nil) {
        if let open { openers[id] = open }
        started.insert(id)
        PerfTrack.taskStarted(id)
        stoppers[id] = stop
        retriers[id] = retry
        batches[id] = RenderBatch(total: total)
        // Запустили снова — остановка прошлого раза снята; готовое продолжится по ключу задачи.
        if let job = RenderJobKey.job(taskID: id), RenderJobKey.stoppable(taskID: id) { RenderJobs.clear(job) }
        var item = Item(id: id, kind: kind, title: title, symbol: symbol, stage: stage)
        item.stoppable = stop != nil || RenderJobKey.stoppable(taskID: id)
        item.steps = steps
        item.step = steps.isEmpty ? nil : 0
        item.place = place.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        if let startedAt { item.startedAt = startedAt }
        item.log = [LogEntry(time: Date(), text: stage)]
        item.address = .of(task: id)
        orphans[id] = nil
        // Запустили снова: прошлое готовое и прошлая ошибка этой задачи — уже не новость.
        unshelve(id)
        HelperCenter.shared.worked(id)
        homes[id] = Self.showsOwnResult(id) ? Self.launchScreen().map { Home(screen: $0) } : nil
        put(item)
    }

    private func put(_ item: Item) {
        withAnimation(.snappy) {
            if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item } else { items.append(item) }
        }
    }

    func setRemaining(_ id: String, _ text: String?) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].remaining != text else { return }
        items[index].remaining = text
    }

    /// Продолжить показ процесса, который идёт и после перезапуска приложения (смета на сервере): плашка и подробности
    /// появляются снова. Уже показанный не трогаем.
    func resume(_ id: String, kind: String, title: String, symbol: String, stage: String, steps: [String] = [], place: String? = nil,
                startedAt: Date, progress: Double, step: Int? = nil) {
        guard !items.contains(where: { $0.id == id }) else { return }
        start(id, kind: kind, title: title, symbol: symbol, stage: stage, total: steps.isEmpty ? nil : steps.count, steps: steps,
              place: place, startedAt: startedAt, open: nil)
        update(id, stage: stage, progress: progress, step: step)
    }

    func update(_ id: String, stage: String, progress: Double, step: Int? = nil) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        PerfTrack.taskUpdated(id, progress: progress, step: step)
        var batch = batches[id] ?? RenderBatch(total: nil)
        batch.caller(progress: progress)
        batches[id] = batch
        if items[index].stage != stage { Self.note(&items[index], stage) }
        if let step, !items[index].steps.isEmpty { items[index].step = min(max(0, step), items[index].steps.count - 1) }
        items[index].stage = stage
        items[index].progress = batch.fraction
        items[index].detail = Self.detail(batch)
        items[index].updatedAt = Date()
    }

    /// Этап одного кадра задачи `job` (по ключу задачи): ход и «что делается сейчас» на плашке.
    @discardableResult
    func renderStage(job: String, item: String, title: String, step: RenderStep?) -> Item? {
        guard let index = items.firstIndex(where: { !$0.finished && RenderJobKey.matches(taskID: $0.id, job: job) }) else { return nil }
        let id = items[index].id
        var batch = batches[id] ?? RenderBatch(total: nil)
        let before = batch.items[item]?.step
        batch.set(item, title: title, step: step)
        batches[id] = batch
        // В журнал — новый этап кадра («Кухня · Проверяем геометрию»), а не каждое повторное сообщение о нём.
        if let step, step != before { Self.note(&items[index], title.isEmpty ? step.title.tr : title + " · " + step.title.tr) }
        items[index].progress = max(0, batch.fraction)
        items[index].detail = Self.detail(batch)
        items[index].updatedAt = Date()
        return items[index]
    }

    /// Запись в журнал задачи (повтор той же строки подряд не пишем; помним последние `logLimit`). Бегущие проценты
    /// одного этапа («Камера проходит по комнатам · 45 %») обновляют его запись, а не забивают журнал.
    private static func note(_ item: inout Item, _ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, item.log.last?.text != text else { return }
        if let last = item.log.last, text.contains("%"), last.text.filter({ !$0.isNumber }) == text.filter({ !$0.isNumber }) {
            item.log[item.log.count - 1].text = text
            return
        }
        item.log.append(LogEntry(time: Date(), text: text))
        if item.log.count > logLimit { item.log.removeFirst(item.log.count - logLimit) }
    }

    /// Кадры задачи, которые рисуются сейчас, — каждый со своим этапом (по порядку запуска). Только чтение.
    func frames(_ id: String) -> [RenderBatch.Entry] { batches[id]?.active ?? [] }

    /// Задача по номеру: идущая или готовая, а если приложение перезапускали — то, что знает карточка Dynamic Island.
    func item(_ id: String) -> Item? { items.first { $0.id == id } ?? orphans[id] }

    /// Показать «Что сейчас происходит» для процесса `id` (касание карточки в Dynamic Island / на экране блокировки).
    /// Незнакомый номер (приложение перезапускали) — по тому, что знает карточка: этап и ход. Ничего нет — false.
    @discardableResult
    func showDetail(_ id: String) -> Bool {
        if !items.contains(where: { $0.id == id }) {
            guard let snapshot = LiveProgress.shared.snapshot(id) else { return false }
            orphans[id] = snapshot
        }
        detailID = id
        return true
    }

    /// «Кухня · ИИ рисует фотореализм · ещё 2 в работе».
    private static func detail(_ batch: RenderBatch) -> String? {
        guard let latest = batch.latest else { return nil }
        var text = latest.title.isEmpty ? latest.step.title.tr : latest.title + " · " + latest.step.title.tr
        let more = batch.active.count - 1
        if more > 0 { text += " · " + String(format: "ещё %lld в работе".tr, more) }
        return text
    }

    /// true — результат уже перед глазами: ни плашка, ни уведомление не нужны.
    @discardableResult
    func finish(_ id: String, stage: String, failed: Bool, action: String?) -> Bool {
        // Приложение перезапускали, пока задача шла: о ней знает только карточка Dynamic Island.
        if !started.contains(id), !items.contains(where: { $0.id == id }), let known = LiveProgress.shared.snapshot(id) { items.append(known) }
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        if items[index].address == nil { items[index].address = .of(task: id) }
        withAnimation(.snappy) {
            items[index].stage = stage
            items[index].finished = true
            items[index].failed = failed
            if !failed { items[index].progress = 1 }
            // Кнопка называет то, что откроется: «Открыть смету», «Смотреть ролик».
            items[index].action = failed ? action : items[index].address?.button.tr ?? action
            items[index].retryable = failed && retriers[id] != nil
            items[index].detail = nil
            if !failed, !items[index].steps.isEmpty { items[index].step = items[index].steps.count - 1 }
            Self.note(&items[index], stage)
            items[index].updatedAt = Date()
        }
        batches[id] = nil
        failed ? Haptics.warning() : Haptics.success()
        guard !failed else {
            forgetFailure(id, startedAt: items[index].startedAt)
            return false
        }
        HelperCenter.shared.online()
        if isOnScreen(items[index]) {
            dismiss(id)
            return true
        }
        shelve(items[index])
        return false
    }

    /// Не вышло — плашка живёт 15 минут: причина и «Повторить» есть и в сообщении, а оно само не исчезает.
    private func forgetFailure(_ id: String, startedAt: Date) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(15 * 60))
            // Тот же номер мог достаться новому запуску — его плашку не трогаем.
            guard let self, let item = self.items.first(where: { $0.id == id }), item.failed, item.startedAt == startedAt else { return }
            self.dismiss(id)
        }
    }

    // MARK: Готовое ждёт, пока его не откроют

    /// Готово то, чего экран не ждал: ответ пришёл, пока приложение было закрыто. true — результат и так перед глазами.
    @discardableResult
    func ready(_ id: String, kind: String, title: String, symbol: String, stage: String, place: String?, address: ResultAddress) -> Bool {
        let result = ReadyResult(id: id, kind: kind, title: title, symbol: symbol, stage: stage, place: place, address: address, at: Date())
        HelperCenter.shared.worked(id)
        if ShownResults.shows(address) {
            dismiss(id)
            LiveProgress.shared.forget(id)
            return true
        }
        put(Self.item(result))
        shelf.put(result)
        shelf.save(Self.shelfURL)
        return false
    }

    private static func item(_ ready: ReadyResult) -> Item {
        var item = Item(id: ready.id, kind: ready.kind, title: ready.title, symbol: ready.symbol, stage: ready.stage)
        item.progress = 1
        item.finished = true
        item.place = ready.place
        item.address = ready.address
        item.action = ready.address?.button.tr
        item.startedAt = ready.at
        item.updatedAt = ready.at
        item.log = [LogEntry(time: ready.at, text: ready.stage)]
        return item
    }

    private func shelve(_ item: Item) {
        shelf.put(ReadyResult(id: item.id, kind: item.kind, title: item.title, symbol: item.symbol, stage: item.stage, place: item.place,
                              address: item.address, at: item.updatedAt))
        shelf.save(Self.shelfURL)
    }

    private func unshelve(_ id: String) { if shelf.remove(id) { shelf.save(Self.shelfURL) } }

    /// Картинка легла в «Мои файлы» — «Смотреть» ведёт к ней (конвейер рендера узнаёт файл позже самой задачи).
    /// `job` — ключ задачи рендера (`RenderJobKey`).
    func attach(_ address: ResultAddress, job: String) {
        guard let index = items.lastIndex(where: { RenderJobKey.matches(taskID: $0.id, job: job) }), items[index].address == nil else { return }
        items[index].address = address
        guard items[index].finished, !items[index].failed else { return }
        items[index].action = address.button.tr
        if shelf.setAddress(items[index].id, address) { shelf.save(Self.shelfURL) }
    }

    /// Результат задачи виден на странице самой вещи (дом с рендером): «Открыть» ведёт туда — и после перезапуска приложения. Звать
    /// сразу после `LiveProgress.start`.
    func lead(_ id: String, to address: ResultAddress) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].address = address
    }

    /// Готовое удалили — плашка о нём не нужна. Прогулку и дом после перезапуска открыть нечем — честно ведём в раздел.
    func refreshReady() {
        for item in items where item.finished && !item.failed && openers[item.id] == nil {
            guard let address = item.address, address.place != .section, !ResultOpener.exists(address) else { continue }
            if (address.place == .walk || address.place == .house) && UserDataPaths.exists(.live360, key: address.id ?? "") {
                let section = ResultAddress(.section, id: item.kind)
                if let index = items.firstIndex(where: { $0.id == item.id }) {
                    items[index].address = section
                    items[index].action = section.button.tr
                }
                if shelf.setAddress(item.id, section) { shelf.save(Self.shelfURL) }
            } else {
                dismiss(item.id)
            }
        }
    }

    // MARK: Результат уже на экране

    /// К результату пришли своей дорогой, а не с плашки (или закрыли то, что его закрывало): напоминать о нём больше не нужно.
    /// Зовёт опрос экрана (AssistantOverlay), поэтому сначала — самая дешёвая проверка.
    func dropSeen() {
        for item in items where item.finished && !item.failed && ShownResults.shows(item.address) { dismiss(item.id) }
    }

    private func isOnScreen(_ item: Item) -> Bool {
        if ShownResults.shows(item.address) { return true }
        guard UIApplication.shared.applicationState == .active, let screen = homes[item.id]?.screen else { return false }
        return AssistantOverlay.shared.appTopController() === screen
    }

    /// Окно, с которого запустили. Лист с кнопкой «Начать» закроется — результат покажет экран под ним. nil — запустили с
    /// вкладки: там экраны сменяются, и о готовом скажет плашка (или метка `.showsResult`).
    private static func launchScreen() -> UIViewController? {
        var screen = AssistantOverlay.shared.appTopController()
        while let sheet = screen, sheet.modalPresentationStyle != .fullScreen, sheet.modalPresentationStyle != .overFullScreen,
              let under = sheet.presentingViewController { screen = under }
        return screen?.presentingViewController == nil ? nil : screen
    }

    /// Прогулка, дом и студия сами показывают готовое на том же экране, с которого запускали.
    private static func showsOwnResult(_ id: String) -> Bool {
        ["walk-", "live360-", "street360-", "house360-", "housephotos-", "housepicture-", "render-studio"].contains { id.hasPrefix($0) }
    }

    /// Остановят и запустят снова — второй раз не спишем: прогулка, 360° и дом сами помнят готовое, а картинку, которую сервер
    /// уже рисует, он отдаст по прежнему ключу (FrameKeys).
    static func resumes(_ id: String) -> Bool {
        if ["walk-", "live360-", "street360-", "house360-", "housephotos-"].contains(where: id.hasPrefix) { return true }
        return FrameKeys.shared.holds { key in
            guard let job = RenderJobKey.job(requestKey: key) else { return false }
            return RenderJobKey.matches(taskID: id, job: job)
        }
    }

    /// «Остановить»: запросы задачи в пути отменяются сразу, готовое остаётся (повтор продолжит с того же места).
    func cancel(_ id: String) {
        PerfTrack.taskStopped(id)
        if let stop = stoppers[id] { stop() } else if RenderJobKey.stoppable(taskID: id), let job = RenderJobKey.job(taskID: id) { RenderJobs.stop(job) }
        dismiss(id)
    }

    /// «Повторить»: задача запускается снова — готовое не рисуется второй раз (ключ задачи), продолжается с того же места.
    func retry(_ id: String) {
        let again = retriers[id]
        // Карточку на экране блокировки не закрываем: её займёт новый запуск.
        remove(id)
        again?()
    }

    /// «Открыть»: идёт — экран, откуда запустили; готово — сам результат; не вышло — туда, где можно повторить.
    /// Плашка уходит, когда результат показан.
    /// `section` — вид задачи, если о ней ничего не известно (карточка Dynamic Island после перезапуска). `failed` — задачи не
    /// помнит и карточка, а вышла ли она, известно: пришли из уведомления «не получилось».
    func open(_ id: String, section: String = "", failed unknown: Bool = false) {
        // Приложение перезапускали — чем кончилось, знает карточка на экране блокировки: не вышло — прошлый результат той же
        // комнаты за новый не выдаём.
        let item = item(id) ?? LiveProgress.shared.snapshot(id)
        let failed = item?.failed ?? unknown
        let address = item?.address ?? .of(task: id)
        let kind = item?.kind ?? (section.isEmpty ? Self.section(address) : section)
        let opener = openers[id]
        if item?.finished == false {
            // Без своего экрана — туда, где это делают: в комнату, к сметам.
            if let opener { reopen(id, opener) } else if let place = address.flatMap(ResultOpener.origin), ResultOpener.open(place) {} else { openKind?(kind) }
            return
        }
        // Прогулку и дом открывает их экран: он помнит, с чего запускали. Остальное — сразу результат.
        let own = address.map { $0.place == .walk || $0.place == .house } ?? true
        // Самого результата уже нет или его не вышло — туда, где его делали: в комнату, к сметам.
        let targets = (failed ? [] : [address]) + [address.flatMap(ResultOpener.origin)]
        if let opener, own || failed {
            reopen(id, opener)
        } else if targets.compactMap({ $0 }).contains(where: ResultOpener.open) {
        } else if let opener {
            reopen(id, opener)
        } else {
            openKind?(kind)
        }
        dismiss(id)
    }

    /// Экран, откуда запускали, открывается от корня приложения: что лежит поверх вкладок, сначала закрываем. Поверх — занятый
    /// экран (идёт скан, подписывают акт): его не трогаем, просьба ждёт.
    private func reopen(_ id: String, _ opener: @escaping @MainActor () -> Void) {
        Task {
            while AppNavigator.shared.busy { try? await Task.sleep(for: .milliseconds(300)) }
            _ = await AppNavigator.shared.closeWindows()
            opener()
        }
    }

    /// Показать результат по адресу: касание уведомления, ссылка.
    func show(_ address: ResultAddress) {
        if address.place == .process {
            open(address.id ?? "", failed: true)
        } else if let item = items.first(where: { $0.finished && !$0.failed && $0.address == address }) {
            open(item.id)
        } else if !ResultOpener.open(address) {
            ResultOpener.openSection(of: address)
        }
    }

    /// Раздел, где искать, если самого результата нет.
    private static func section(_ address: ResultAddress?) -> String {
        guard let address else { return "" }
        return [.estimate, .payment, .shopping].contains(address.place) ? "smeta" : "render"
    }

    /// Карточка процесса в Dynamic Island и на экране блокировки (smetapro://process/<вид>?id=<номер>): готовое — сразу
    /// результат, идущее — «Что сейчас происходит»; `open` — кнопка в конце. Старая ссылка без номера или процесс, о котором
    /// ничего не известно, — раздел.
    func openProcess(kind: String, id: String?, open: Bool) {
        guard let id, !id.isEmpty else { openKind?(kind); return }
        let known = item(id) ?? LiveProgress.shared.snapshot(id)
        if open || known?.finished == true {
            self.open(id, section: kind)
        } else if known != nil {
            AppNavigator.shared.go(.process(id))
        } else {
            openKind?(kind)
        }
    }

    /// Убрать с плашки: открыли, закрыли крестиком, увидели. Карточка на экране блокировки и уведомление уходят вместе с ней.
    func dismiss(_ id: String) {
        let finished = item(id)?.finished ?? true
        remove(id)
        if finished { LiveProgress.shared.forget(id) }
    }

    /// Только плашка: карточку и уведомление займёт следующее.
    func remove(_ id: String) {
        withAnimation(.snappy) { items.removeAll { $0.id == id } }
        unshelve(id)
        homes[id] = nil
        openers[id] = nil
        stoppers[id] = nil
        retriers[id] = nil
        batches[id] = nil
        orphans[id] = nil
    }
}

/// Плашка поверх приложения: идёт задача — значок, название, ход; готово — «Открыть». Касание плашки — «Что сейчас
/// происходит» (несколько задач — листаются там же); кнопки «Открыть», «Остановить» и крестик работают как раньше.
struct TaskPill: View {
    @ObservedObject private var center = TaskCenter.shared
    @State private var confirmStop: TaskCenter.Item?

    var body: some View {
        if let item = center.items.last {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(Theme.stroke, lineWidth: 3)
                    Circle().trim(from: 0, to: item.finished ? 1 : max(0.04, item.progress))
                        .stroke(item.failed ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.accentGradient), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.4), value: item.progress)
                    Image(systemName: item.finished ? (item.failed ? "exclamationmark" : "checkmark") : item.symbol)
                        .font(.caption.weight(.bold)).foregroundStyle(item.failed ? Theme.danger : Theme.accent)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(item.title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                        if center.items.count > 1 {
                            Text("+\(center.items.count - 1)").font(.footnote.weight(.heavy)).foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.accentGradient, in: MaketPlate())
                        }
                    }
                    TaskStageLine(item: item)
                }
                Spacer(minLength: 4)
                if item.finished {
                    Button { Haptics.tap(); if item.retryable { center.retry(item.id) } else { center.open(item.id) } } label: {
                        Text(item.retryable ? "Повторить".tr : (item.action ?? "Открыть").tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 12).padding(.vertical, 7).background(Theme.accentGradient, in: MaketPlate())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text((item.retryable ? "Повторить" : item.address?.title ?? item.action ?? "Открыть").tr))
                    // Крестик — с полем 44 pt: промах мимо значка не открывает задачу (под ним касание плашки).
                    Button { center.dismiss(item.id) } label: {
                        Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Theme.muted).frame(width: 28, height: 28)
                            .tapArea(8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Скрыть")
                } else {
                    Text("\(Int((item.progress * 100).rounded())) %").font(.footnote.weight(.bold).monospacedDigit()).foregroundStyle(Theme.accent)
                        .contentTransition(.numericText(value: item.progress))
                    if item.stoppable {
                        Button { Haptics.tap(); confirmStop = item } label: {
                            Image(systemName: "stop.fill").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.inkSecondary)
                                .frame(width: 26, height: 26).quietPlate()
                                .tapArea(9)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Остановить")
                    }
                }
            }
            .padding(.leading, 8).padding(.trailing, 10).padding(.vertical, 8)
            // Светлое стекло‑капсула над плавающей панелью (RootView поднимает её выше шара помощника).
            .glassSurface(in: MaketPlate())
            // Верх плашки — прокрутка вкладок заканчивается над ней (последняя кнопка не прячется под плашкой).
            .background(ScreenFrameReader { FloatingTabBarState.shared.setPillTop($0.height > 1 ? $0.minY : nil) })
            .onDisappear { FloatingTabBarState.shared.setPillTop(nil) }
            .contentShape(MaketPlate())
            .onTapGesture {
                Haptics.tap()
                center.detailID = item.id
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .modifier(StopTaskConfirmation(item: $confirmStop))
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: Text("Что сейчас происходит")) { center.detailID = item.id }
        }
    }
}

/// Вторая строка плашки: что делается сейчас и сколько уже идёт («Кухня · ИИ рисует фотореализм · 1:24»).
struct TaskStageLine: View {
    let item: TaskCenter.Item
    var body: some View {
        HStack(spacing: 4) {
            Text(item.detail ?? item.stage).lineLimit(1)
            if !item.finished {
                Text(verbatim: "·")
                Text(item.startedAt, style: .timer).monospacedDigit().fixedSize()
                if let remaining = item.remaining {
                    Text(verbatim: "·")
                    Text(remaining).lineLimit(1).fixedSize()
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.muted)
    }
}

/// Ход задачи внизу экрана, крупно: что делается, настоящая шкала и проценты, сколько идёт (тикает само) и сколько
/// осталось по настоящей скорости. Для экранов во весь экран (прогулка), где плашки приложения не видно.
struct TaskProgressBar: View {
    let id: String
    @ObservedObject private var center = TaskCenter.shared
    /// Касание — «Что сейчас происходит» поверх экрана (экраны во весь экран закрывают корневой лист приложения).
    @State private var showDetail = false

    var body: some View {
        if let item = center.items.first(where: { $0.id == id }), !item.finished {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(systemName: item.symbol).font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                    Text(item.title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 6)
                    Text("\(Int((item.progress * 100).rounded())) %").font(.subheadline.weight(.heavy).monospacedDigit()).foregroundStyle(Theme.accent)
                        .contentTransition(.numericText(value: item.progress))
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        MaketPlate().fill(Theme.accentTint)
                        MaketPlate().fill(Theme.accentGradient)
                            .frame(width: max(8, geo.size.width * CGFloat(min(1, max(0, item.progress)))))
                            .animation(.easeOut(duration: 0.5), value: item.progress)
                    }
                }
                .frame(height: 8)
                HStack(spacing: 4) {
                    Text(item.detail ?? item.stage).lineLimit(1)
                    Spacer(minLength: 6)
                    Image(systemName: "clock").imageScale(.small)
                    Text(item.startedAt, style: .timer).monospacedDigit().fixedSize()
                    if let remaining = item.remaining {
                        Text(verbatim: "·")
                        Text(remaining).lineLimit(1).fixedSize()
                    }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.inkSecondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .glassCard(radius: 18)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture { Haptics.tap(); showDetail = true }
            .sheet(isPresented: $showDetail) { ProcessDetailView(startID: id, opensScreen: false) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text("Что сейчас происходит"))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// «Остановить задачу?» — и заплатят ли за повтор: по тому, что с картинкой на самом деле, а не по виду задачи.
struct StopTaskConfirmation: ViewModifier {
    @Binding var item: TaskCenter.Item?
    func body(content: Content) -> some View {
        content.confirmationDialog("Остановить задачу?", isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), titleVisibility: .visible, presenting: item) { task in
            Button("Остановить", role: .destructive) { LiveProgress.shared.cancel(task.id) }
            Button("Продолжить", role: .cancel) {}
        } message: { task in
            Text((TaskCenter.resumes(task.id) ? "Запустите ещё раз — продолжим с того же места, второй раз не спишем."
                : "Картинка, которую ИИ уже рисует, будет оплачена.").tr)
        }
    }
}

/// «Свернуть»: экран задачи закрывается, задача идёт дальше — её видно на плашке поверх приложения.
struct MinimizeTaskButton: View {
    var action: () -> Void
    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Label("Свернуть — пользоваться приложением", systemImage: "chevron.down.circle.fill")
                .font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Theme.accentGradient, in: MaketPlate())
                .shadow(color: Theme.cardShadow, radius: 10, y: 6)
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
    }
}
