import SwiftUI

// MARK: - «Дом снаружи»: отправка, ожидание и список макетов
//
// Один центр на приложение, а не опрос из каждого экрана: скан уходит и дожидается макета, даже если экран закрыли;
// приложение перезапустили — `resume()` продолжит. Готовые макеты сразу лежат на iPhone (HouseScanBook) и открываются
// без связи. Ход — на плашке задач, итог — уведомлением; «Открыть» ведёт на страницу дома (`.house(номер)`).

@MainActor final class HouseScanCenter: ObservableObject {
    static let shared = HouseScanCenter()

    /// Отправка скана, которая идёт прямо сейчас.
    struct Sending: Equatable {
        let folder: URL
        var share = 0.0
        var text = "Готовим скан…"
    }

    /// Чем кончилась отправка.
    enum Outcome {
        case sent(HouseScanRemote)
        /// Сервер обработку выключил: скан ждёт на iPhone, отправим сами.
        case later
        /// Не хватает кредитов: скан на iPhone, предложить «Пополнить».
        case short
        /// Не вышло: слова человеку. `again` — тот же скан можно отправить ещё раз.
        case trouble(String, again: Bool)
    }

    /// Макеты этого iPhone, новые сверху; удалённых человеком здесь нет.
    @Published private(set) var pages: [HouseScanBook.Page] = []
    /// Снятое, но не отправленное.
    @Published private(set) var unsent: [HouseScanStore.Pending] = []
    @Published private(set) var sending: Sending?
    /// Почему список не обновился; nil — свежий. Уже переведено.
    @Published private(set) var problem: String?
    /// Диск прочитан: до этого «макетов нет» говорить рано.
    @Published private(set) var loaded = false
    /// Макет, который сейчас удаляется: строка сереет, а не исчезает раньше времени — вдруг не выйдет.
    @Published private(set) var deleting: String?
    private var followers: [String: Task<Void, Never>] = [:]
    private var refreshing: Task<Void, Never>?
    private static let waitingKey = "houseScans.waiting"

    private init() {
        let root = HouseScanStore.root
        Task { [weak self] in
            let saved = await Task.detached(priority: .userInitiated) { HouseScanBook.all(in: root) }.value
            guard let self else { return }
            show(HouseScanBook.merged(saved, with: pages.map(\.scan), now: Date()))
            loaded = true
        }
        // Удалили объект вместе с домом или стёрли данные — список перечитать сразу.
        NotificationCenter.default.addObserver(forName: DataDeletion.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.reread() }
        }
        // Удалённое давно и насовсем: его размеры на iPhone больше не нужны.
        let gone = DataLedger.hiddenKeys(.houseScan)
        Task.detached(priority: .utility) { for id in gone { HouseScanBook.remove(id, in: root) } }
        AppNetwork.shared.whenBack("houseScan") { [weak self] in self?.resume() }
    }

    // MARK: Что есть

    func page(_ id: String) -> HouseScanBook.Page? { pages.first { $0.scan.id == id } }

    /// Размеры дома по номеру скана — с ключом, по которому хранится его отделка.
    func house(_ id: String) -> HouseResult? { page(id).flatMap { Self.result($0.scan) } }

    static func result(_ scan: HouseScanRemote) -> HouseResult? {
        guard var house = scan.result else { return nil }
        house.key = "scan-" + scan.id
        return house
    }

    /// Последний готовый дом объекта — для 3D‑студии, сметы и плитки «Дом снаружи». nil — дома у объекта нет.
    func latest(in object: UUID?) -> HouseScanBook.Page? { pages(in: object).first { $0.scan.isReady } }

    /// Дома этого объекта: сначала добавленные в него, за ними — снятые раньше и никуда не добавленные (иначе их не найти).
    func pages(in object: UUID?) -> [HouseScanBook.Page] {
        let links = ObjectLinks.shared
        // Недогруженный скан уже стоит строкой «не отправлен»: второй строкой о том же он не нужен.
        let unfinished = Set(unsent.compactMap(\.state.serverID))
        let pages = pages.filter { $0.scan.status != "uploading" || !unfinished.contains($0.scan.id) }
        let own = object == AppStore.looseWorkID ? nil : object
        let mine = own == nil ? [] : pages.filter { links.object(of: .houseScan, id: $0.scan.id) == own }
        return mine + pages.filter { links.object(of: .houseScan, id: $0.scan.id) == nil }
    }

    // MARK: Обновить

    /// Запуск и возврат в приложение: перечитать неотправленное, догнать считающееся, дослать отложенное.
    func resume() {
        reloadUnsent()
        // Сканов нет и не ждали — сервер не тревожим.
        guard !Self.waiting.isEmpty || pages.contains(where: { $0.scan.isWorking }) || unsent.contains(where: \.goesByItself) else { return }
        for id in Self.waiting { follow(id) }
        Task { await refresh(); await sendRest() }
    }

    /// iPhone разбудил приложение: ответ о макете могли отложить, а он уже готов.
    func catchUp() async {
        guard !Self.waiting.isEmpty, let uploader = HouseScanUploader() else { return }
        for id in Self.waiting.sorted() {
            guard !Task.isCancelled, let scan = try? await uploader.status(id), Self.waiting.contains(id) else { continue }
            guard !scan.isWorking else { continue }
            show(scan)
        }
    }

    func reloadUnsent() { unsent = HouseScanStore.pending() }

    /// Список с сервера. Второй вызов, пока идёт первый, ждёт его же.
    func refresh() async {
        if let refreshing { await refreshing.value; return }
        let job = Task { await fetch() }
        refreshing = job
        await job.value
        refreshing = nil
    }

    private func fetch() async {
        reloadUnsent()
        guard let uploader = HouseScanUploader() else { problem = "Сервис макетов сейчас недоступен.".tr; loaded = true; return }
        do {
            let fresh = try await uploader.list()
            for scan in fresh { take(scan, showing: false) }
            show(HouseScanBook.merged(pages, with: fresh, now: Date()))
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
        loaded = true
    }

    /// Состояние скана с сервера: на диск, в список, а законченный, которого ждали, — объявить.
    private func take(_ scan: HouseScanRemote, showing: Bool = true) {
        // Ответ о скане, который тем временем удалили.
        guard deleting != scan.id, !DataLedger.isHidden(.houseScan, key: scan.id) else { return }
        if scan.status != "uploading" { HouseScanBook.save(scan, in: HouseScanStore.root) }
        if showing {
            let others = pages.filter { $0.scan.id != scan.id }
            show(HouseScanBook.merged(others, with: others.map(\.scan) + [scan], now: Date()))
        }
        if scan.isWorking { follow(scan.id); progress(scan) } else if Self.waiting.contains(scan.id) { announce(scan) }
    }

    private func show(_ list: [HouseScanBook.Page]) {
        let hidden = DataLedger.hiddenKeys(.houseScan)
        let visible = list.filter { !hidden.contains($0.scan.id) }
        if visible != pages { withAnimation(.snappy) { pages = visible } }
    }

    /// Что‑то удалили или вернули: список — как на диске. Спрятанное с диска не стираем: удаление объекта без связи возвращает
    /// макет в список, и его размеры должны быть на месте.
    private func reread() async {
        let root = HouseScanStore.root
        let saved = await Task.detached(priority: .userInitiated) { HouseScanBook.all(in: root) }.value
        show(saved)
        reloadUnsent()
    }

    // MARK: Ждать макет

    var isWaiting: Bool { !Self.waiting.isEmpty }
    private static var waiting: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: waitingKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: waitingKey) }
    }

    private static func task(_ id: String) -> String { "housescan-" + id }
    private static let usual: TimeInterval = 150

    /// Дождаться макета. Запрос «до конца» едет фоновой загрузкой: iOS держит его и у свёрнутого приложения.
    private func follow(_ id: String) {
        guard followers[id] == nil else { return }
        Self.waiting.insert(id)
        if !TaskCenter.shared.running.contains(where: { $0.id == Self.task(id) }) {
            LiveProgress.shared.start(Self.task(id), kind: "walk", title: "Макет дома".tr, symbol: "house.lodge.fill", stage: "В очереди".tr,
                                      expected: Self.usual, open: { AppNavigator.shared.go(.house(id)) })
        }
        followers[id] = Task { [weak self] in
            let look = Task { [weak self] in await self?.watch(id) }
            await self?.wait(id)
            look.cancel()
            self?.followers[id] = nil
        }
    }

    /// Пока приложение на экране, ход обновляется сам, даже если длинный запрос ещё молчит.
    private func watch(_ id: String) async {
        while !Task.isCancelled, Self.waiting.contains(id) {
            if UIApplication.shared.applicationState == .active, let scan = try? await HouseScanUploader()?.status(id), !Task.isCancelled { take(scan) }
            try? await Task.sleep(for: .seconds(12))
        }
    }

    private func wait(_ id: String) async {
        var failures = 0
        var canWait = true
        while !Task.isCancelled, Self.waiting.contains(id) {
            guard canWait, let uploader = HouseScanUploader() else {
                // Прежний сервер ждать не умеет: ход спрашивает `watch`, здесь только проверяем, что ещё ждём.
                try? await Task.sleep(for: .seconds(20))
                continue
            }
            do {
                let (data, response) = try await BackgroundAI.shared.send(uploader.waiting(id), title: "Макет дома")
                switch HouseScanBook.answer(data, status: response.statusCode) {
                case .scan(let scan):
                    failures = 0
                    take(scan)
                    // Сервер ответил раньше времени — переспросим, но не без передышки.
                    if scan.isWorking { try? await Task.sleep(for: .seconds(3)) }
                case .gone: Self.waiting.remove(id); LiveProgress.shared.finish(Self.task(id), stage: "Скана больше нет".tr, failed: true)
                case .noWaiting: canWait = false
                case .trouble: failures += 1
                }
            } catch {
                failures += 1
            }
            if failures > 0 { try? await Task.sleep(for: .seconds(HouseScanBook.pause(afterFailures: failures))) }
        }
    }

    /// Ответ, который iOS привезла уже после перезапуска: экран его не ждёт. true — это был скан дома.
    func landed(_ data: Data) {
        guard case .scan(let scan) = HouseScanBook.answer(data, status: 200) else { return }
        show(scan)
    }

    private func show(_ scan: HouseScanRemote) {
        // О задаче прошлого запуска плашка не знает: без неё не будет ни уведомления, ни «Открыть».
        TaskCenter.shared.resume(Self.task(scan.id), kind: "walk", title: "Макет дома".tr, symbol: "house.lodge.fill", stage: Self.stage(scan),
                                 startedAt: Date(), progress: scan.progress ?? 0)
        take(scan)
    }

    private func progress(_ scan: HouseScanRemote) {
        let share = scan.progress ?? 0
        LiveProgress.shared.update(Self.task(scan.id), stage: Self.stage(scan), progress: share, remaining: share > 0.05 ? Self.usual * (1 - share) : Self.usual)
    }

    /// Что сейчас со сканом, уже переведено.
    static func stage(_ scan: HouseScanRemote) -> String {
        switch scan.status {
        case "queued":
            guard let place = scan.queuePosition else { return "В очереди".tr }
            return place > 1 ? String(format: "В очереди: %lld".tr, place) : "Скоро начнём".tr
        case "processing": return (scan.message ?? "Собираем макет…").tr
        default: return (scan.message ?? "Собираем макет…").tr
        }
    }

    private func announce(_ scan: HouseScanRemote) {
        Self.waiting.remove(scan.id)
        if scan.isReady {
            LiveProgress.shared.finish(Self.task(scan.id), stage: "Макет дома готов".tr, action: "Открыть".tr)
        } else {
            LiveProgress.shared.finish(Self.task(scan.id), stage: Self.failure(scan), failed: true)
            // Кредиты за неудачную обработку сервер вернул — показать настоящий остаток.
            Task { await BillingCenter.shared.refresh() }
        }
    }

    /// Почему макет не получился — и что с кредитами. Уже переведено.
    static func failure(_ scan: HouseScanRemote) -> String {
        AIErrorText.make(scan.message ?? "Макет не получился. Снимите дом ещё раз.", status: 500, refunded: true)
    }

    // MARK: Отправить

    /// Принимает ли сервер сканы: спросить до прогулки вокруг дома, но не дольше трёх секунд. Нет связи — считаем, что да:
    /// снять можно и сейчас, скан дождётся на iPhone.
    func accepts() async -> Bool {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in await HelperCenter.shared.store?.refreshAICapabilities(force: true) }
            group.addTask { try? await Task.sleep(for: .seconds(3)) }
            await group.next()
            group.cancelAll()
        }
        return AIFeatures.shared.isEnabled("houseScan")
    }

    /// Упаковать и отправить. `object` — чей это дом. Отправку ведёт центр: экран можно закрыть, ход и причина неудачи — на плашке
    /// задач. Цена с кнопки — `AILaunch(.houseOutside, …).run { … }` вокруг вызова.
    func send(_ folder: URL, frames: Int, object: UUID?) async -> Outcome {
        guard let uploader = HouseScanUploader() else {
            return .trouble("Сервер ИИ не настроен — скан сохранён в телефоне, отправим позже.".tr, again: true)
        }
        if sending != nil { return .trouble("Уже отправляем другой скан — этот подождёт.".tr, again: true) }
        sending = Sending(folder: folder)
        let pill = Self.uploadTask(folder)
        startPill(pill, folder: folder, frames: frames, object: object)
        defer { sending = nil; reloadUnsent() }
        do {
            let scan = try await uploader.upload(folder: folder, frames: frames, lidar: true) { [weak self] share, text in
                self?.sending?.share = share
                self?.sending?.text = text
                LiveProgress.shared.update(pill, stage: text.tr, progress: share, remaining: nil)
            }
            if let object, object != AppStore.looseWorkID {
                ObjectLinks.shared.link(.houseScan, id: scan.id, to: object, title: "Дом снаружи".tr)
            }
            LiveProgress.shared.cancel(pill)
            take(scan)
            return .sent(scan)
        } catch {
            // Отметка «функция выключена» приходит вместе с ответом сервера, но следующим ходом главного потока.
            await Task.yield()
            let outcome = outcome(error, folder: folder)
            finishPill(pill, outcome)
            return outcome
        }
    }

    private func outcome(_ error: Error, folder: URL) -> Outcome {
        let words = error.localizedDescription
        // Сервер окончательно отказал (скан не принят, кредиты вернулись): отправлять его ещё раз незачем.
        if HouseScanStore.state(of: folder)?.status == "failed" { return .trouble(words, again: false) }
        // Дальше решает человек: пополнить или согласиться с новой ценой. Сами больше не пробуем.
        if (error as? ClaudeError)?.needsTopUp == true { remember(folder, sendWhenOn: false); return .short }
        if error is AIPayNeeded {
            remember(folder, sendWhenOn: false)
            Task { await BillingCenter.shared.refresh() }
            return .trouble(words, again: true)
        }
        if !AIFeatures.shared.isEnabled("houseScan") { remember(folder, sendWhenOn: true); return .later }
        if error is AIConsentDeclined { return .trouble(words, again: true) }
        return .trouble(String(format: "Загрузка прервалась: %@. Скан сохранён — нажмите «Отправить», когда будет связь.".tr, words), again: true)
    }

    // MARK: Плашка отправки

    private static func uploadTask(_ folder: URL) -> String { "houseupload-" + folder.lastPathComponent }

    private func startPill(_ pill: String, folder: URL, frames: Int, object: UUID?) {
        let again: @MainActor () -> Void = {
            Task { _ = await Self.launch(HouseScanStore.state(of: folder)?.agreed).run { await HouseScanCenter.shared.send(folder, frames: frames, object: object) } }
        }
        LiveProgress.shared.start(pill, kind: "walk", title: "Отправляем скан дома".tr, symbol: "icloud.and.arrow.up", stage: "Готовим скан…".tr,
                                  expected: 180, open: { AppNavigator.shared.go(.houseOutside) }, retry: again)
    }

    /// Не вышло, а экран могли закрыть: причина остаётся на плашке, там же — «Повторить».
    private func finishPill(_ pill: String, _ outcome: Outcome) {
        switch outcome {
        case .sent, .later, .trouble(_, again: false): LiveProgress.shared.cancel(pill)
        case .short: LiveProgress.shared.finish(pill, stage: "Не хватает кредитов. Скан сохранён на iPhone.".tr, failed: true)
        case .trouble(let words, again: true): LiveProgress.shared.finish(pill, stage: words, failed: true)
        }
    }

    // MARK: Дослать самим

    private static func launch(_ agreed: Int?) -> AILaunch {
        AILaunch(.houseOutside, price: agreed.map { AIPrice.credits($0) }, place: AIPlace(title: "Дом снаружи"))
    }

    /// Обещали отправить сами — и на какую цену человек согласился: дороже без него не спишется.
    private func remember(_ folder: URL, sendWhenOn: Bool) {
        guard var state = HouseScanStore.state(of: folder) else { return }
        state.sendWhenOn = sendWhenOn
        if let agreed = AILaunch.current?.maxCredits { state.agreed = agreed }
        HouseScanStore.save(state, in: folder)
    }

    /// Связь вернулась или сервер снова принимает сканы — дослать то, что обещали: прерванную загрузку (она уже оплачена) и скан,
    /// который ждал выключенную обработку. Без вопросов и только с данным согласием.
    private func sendRest() async {
        guard AIConsent.shared.isGranted, sending == nil, let scan = unsent.first(where: \.goesByItself) else { return }
        if scan.state.sendWhenOn == true {
            guard await accepts(), sending == nil else { return }
        }
        _ = await Self.launch(scan.state.agreed).run { await send(scan.folder, frames: scan.state.frames, object: scan.state.object) }
    }

    // MARK: Удалить

    /// Удалить макет: оплаченное (размеры и 3D‑модель) — в «Оплаченные», скан — с сервера. Не вышло — слова человеку, макет на месте.
    func delete(_ scan: HouseScanRemote) async -> String? {
        guard let uploader = HouseScanUploader() else { return "Сервис макетов сейчас недоступен.".tr }
        guard deleting == nil else { return nil }
        deleting = scan.id
        defer { deleting = nil }
        // Сначала забираем оплаченную 3D‑модель: после удаления взять её будет неоткуда.
        if scan.isReady, scan.hasModel {
            do { _ = try await uploader.model(scan.id) } catch is URLError {
                return "Не удалось сохранить оплаченную 3D‑модель — нет связи. Попробуйте ещё раз, когда появится интернет.".tr
            } catch {}
        }
        do { try await uploader.delete(scan.id) } catch { return error.localizedDescription }
        if scan.isReady { DataDeletionCenter.archiveHouseScan(id: scan.id, result: scan.result) }
        Self.waiting.remove(scan.id)
        followers[scan.id]?.cancel()
        if scan.isWorking { LiveProgress.shared.cancel(Self.task(scan.id)) }
        HouseScanBook.remove(scan.id, in: HouseScanStore.root)
        let house = scan.result
        Task.detached(priority: .utility) { HouseDraftStore.forget(house) }
        for path in UserDataPaths.paths(.houseScan, key: scan.id) { try? FileManager.default.removeItem(at: path) }
        DataLedger.hide(.houseScan, key: scan.id)
        ObjectLinks.shared.unlink(.houseScan, id: scan.id)
        withAnimation(.snappy) { pages.removeAll { $0.scan.id == scan.id } }
        DataDeletionCenter.announce()
        Haptics.success()
        return nil
    }

    /// Удалить неотправленный скан с iPhone: спросим и дадим «Отменить».
    func deleteUnsent(_ scan: HouseScanStore.Pending) {
        UndoCenter.shared.deleteHouseWalk(scan) { withAnimation(.snappy) { self.reloadUnsent() } }
    }
}
