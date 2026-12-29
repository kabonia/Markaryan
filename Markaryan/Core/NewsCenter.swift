import Combine
import UIKit
import UserNotifications

// MARK: - «Что нового», пока приложение закрыто
//
// iPhone время от времени будит приложение на несколько секунд (BackgroundRefresh). За это время забираем ответы мастеров,
// правки второго участника, цены и ответ оператора, говорим о новом уведомлениями и переставляем напоминания. Что считать
// новостью и какими словами — NewsRules (под тестами); здесь — сеть, показ и память на диске. Приложение открыто — молчим:
// новое видно на самих экранах, поэтому всё, что застали при выходе из него, уже не новость.
//
// Для push место одно — `check()`: сервер разбудит приложение сразу, а дальше всё то же самое.

@MainActor final class NewsCenter {
    static let shared = NewsCenter()

    /// О чём уже сказали. Меняют NewsCenter и ReminderCenter (фото дня, советы).
    var ledger: NewsLedger {
        get {
            if let loaded { return loaded }
            let read = StoreFiles.read(Self.key).flatMap { try? JSONDecoder().decode(NewsLedger.self, from: $0) } ?? NewsLedger()
            loaded = read
            return read
        }
        set { loaded = newValue }
    }
    private var loaded: NewsLedger?
    /// Что лежит на диске.
    private var saved: NewsLedger?
    private static let key = "news"

    private var checking: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()
    private weak var store: AppStore?

    /// Секунд на все ответы сети: iPhone даёт фоновому обновлению около тридцати на всё.
    private static let limit: Double = 22

    // MARK: Вход и выход

    /// Один раз при запуске приложения.
    func start(_ store: AppStore) {
        guard self.store !== store, !ScreenshotMode.active else { return }
        self.store = store
        NotifyCategories.install()
        ShopNearbyCenter.shared.install(store)
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.entered() }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.left() }
        }
        center.addObserver(forName: NotifyPrefs.changed, object: nil, queue: .main) { [weak store] note in
            let turnedOn = note.userInfo?[NotifyPrefs.kindKey] != nil
            Task { @MainActor in
                // Человек сам включил вид — самое время спросить iPhone. Разрешат — напоминания пересоберутся ещё раз.
                if turnedOn { await NotifyPermission.ask() }
                if let store { ReminderCenter.rebuild(store) }
            }
        }
        // Любая правка — своя, соавтора, голосом, из копии — и архив: напоминания собираются заново по тому, что записано.
        store.$projectWorkspaces.dropFirst().sink { [weak store] _ in
            Task { @MainActor in if let store { ReminderCenter.rebuild(store) } }
        }.store(in: &bag)
        MaketObjectArchive.shared.$ids.dropFirst().sink { [weak store] _ in
            Task { @MainActor in
                guard let store else { return }
                ReminderCenter.rebuild(store)
                ObjectKeeper.shared.changed(store)
            }
        }.store(in: &bag)
        if UIApplication.shared.applicationState == .active { Task { await entered() } }
    }

    private func entered() async {
        guard let store else { return }
        begin(store)
        ledger.opened = Date()
        look(store, silently: true)
        save()
        await WeatherWatch.shared.refresh(store)
        ReminderCenter.rebuild(store)
        // Точка отсчёта «с этого дня»: без неё первый ответ сервера был бы пустым уже в фоне.
        if ledger.mark == nil, ledger.asksFeed(now: Date()) {
            ledger.take(await Self.ask(nil), now: Date())
            save()
        }
    }

    /// Уходят из приложения: всё, что в нём есть, человек уже видел; недособранные напоминания ставим, пока iOS даёт время.
    private func left() {
        guard let store else { return }
        ledger.opened = Date()
        look(store, silently: true)
        ledger.learn(local, now: Date())
        ledger.asked = SupportCenter.shared.tickets.contains { $0.status != "closed" && $0.status != "answered" }
        save()
        BackgroundRefresh.schedule(waiting: isWaiting)
        var time = UIBackgroundTaskIdentifier.invalid
        time = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(time)
            time = .invalid
        }
        Task { @MainActor in
            await ReminderCenter.rebuildNow(store)
            guard time != .invalid else { return }
            UIApplication.shared.endBackgroundTask(time)
            time = .invalid
        }
    }

    /// Первый запуск этой версии: то, что уже лежит в объектах, — не новость.
    private func begin(_ store: AppStore) {
        guard ledger.since == nil else { return }
        ledger.since = Date()
        ledger.photos.settle(ReminderCenter.objects(store))
    }

    // MARK: Проверка

    /// Узнать новое и сказать о нём. Повторный вызов ждёт идущую проверку. Нет связи — метка прежняя, спросим в другой раз.
    func check() async {
        if let checking { return await checking.value }
        guard !ScreenshotMode.active, Self.isReadable else { return }
        let task = Task { await self.run() }
        checking = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        checking = nil
    }

    private func run() async {
        let store = AppStore.main()
        start(store)
        begin(store)
        // Что уже лежало на этом iPhone до ответа сети — человек видел в прошлый раз.
        let answer = await gather(store)
        guard !Task.isCancelled else { return }
        let isOpen = UIApplication.shared.applicationState == .active
        // Сначала уведомления, потом память: оборвут посередине — то же уведомление заменит себя само, а не потеряется.
        let items: [NewsItem]
        if case .page(_, let page) = answer { items = page } else { items = answer == .old ? local : [] }
        var notes: [NewsNote] = []
        if !isOpen {
            notes = NewsFeed.notes(items.filter { !$0.isResult }, told: ledger.told, isSeen: { self.isSeen($0) }, isSilent: { Self.isSilent($0) },
                                   isHere: { item in ProposalHistoryStore.shared.records.contains { $0.link?.id == item.id } })
        }
        notes += look(store, silently: isOpen)
        for note in notes { Self.tell(note) }
        if items.contains(where: { $0.kind == "support" }) { ledger.asked = false }
        if items.contains(where: { $0.kind == "proposal" }) { await ProposalLinks.shared.refresh() }
        ledger.learn(items, now: Date())
        ledger.take(answer, now: Date())
        save()
        store.flush(wait: true)
        await ReminderCenter.rebuildNow(store)
    }

    /// Все источники разом и не дольше, чем есть времени.
    private func gather(_ store: AppStore) async -> NewsFeed.Answer {
        let shared = store.objects.map(\.id).filter { ObjectSync.code($0) != nil && !MaketObjectArchive.shared.contains($0) }
        let since = ledger.mark, asks = ledger.asksFeed(now: Date())
        let work = Task { () -> NewsFeed.Answer in
            async let crew: Void = Self.crew()
            async let results: Void = DocEstimateCenter.shared.catchUp()
            async let houses: Void = HouseScanCenter.shared.catchUp()
            async let objects: Void = Self.exchange(shared, store)
            var answer = asks ? await Self.ask(since) : NewsFeed.Answer.old
            if answer == .old {
                await SupportCenter.shared.refresh()
                await TenderCenter.shared.refreshIfNeeded()
                // Прежний сервер «отвечает» старым способом: заново отсчитывать шесть часов незачем.
                answer = .old
            }
            _ = await (crew, results, houses, objects)
            return answer
        }
        let timer = Task {
            try? await Task.sleep(for: .seconds(Self.limit))
            work.cancel()
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    private static func crew() async { _ = await CrewInbox.shared.fetch() }

    private static func exchange(_ objects: [UUID], _ store: AppStore) async {
        for id in objects {
            guard !Task.isCancelled else { return }
            await ObjectSync.refresh(store, object: id)
        }
    }

    private static func ask(_ mark: String?) async -> NewsFeed.Answer {
        guard let base = AIServerConfig.marketURL else { return .trouble }
        var request = AIServerConfig.request(base, "v1/news", timeout: 15)
        if let mark, let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = [URLQueryItem(name: "since", value: mark)]
            request.url = parts.url
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return .trouble }
        return NewsFeed.answer(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    // MARK: Что видели и что молчит

    /// Мастера: новое в объектах — и запомнить всё нынешнее.
    @discardableResult
    private func look(_ store: AppStore, silently: Bool) -> [NewsNote] {
        let current = Self.works(store, known: ledger.works ?? [])
        let fresh = ledger.fresh(current, silently: silently).map(\.note)
        return WorksNews.digest(fresh.filter { $0.kind.map { NotifyPrefs.isOn($0) } ?? true })
    }

    static func works(_ store: AppStore, known: Set<String> = []) -> [WorksNews] {
        let live = ReminderCenter.objects(store, shopping: false).filter { !$0.isSilent }
        let named = live.filter { !$0.isLoose }.count > 1
        return live.flatMap { WorksNews.current($0.workspace, name: named && !$0.isLoose ? $0.workspace.displayName : nil, known: known) }
    }

    /// Ответы оператора и цены, которые уже есть в приложении, — теми же событиями, что присылает сервер.
    private var local: [NewsItem] {
        let since = ledger.since ?? .distantPast
        func isNew(_ at: String) -> Bool { SupportTicket.parse(at).map { $0 > since } ?? false }
        var out: [NewsItem] = []
        for ticket in SupportCenter.shared.tickets {
            guard let last = ticket.messages.last(where: \.isManager), isNew(last.at) else { continue }
            out.append(NewsItem(kind: "support", id: ticket.id, title: ticket.topicTitle.tr, at: last.at, number: ticket.number, text: last.text))
        }
        for tender in TenderCenter.shared.tenders {
            for bid in tender.bids where isNew(bid.at) {
                out.append(NewsItem(kind: "price", id: tender.id, title: tender.title, at: bid.at, bid: bid.id, name: bid.name, total: bid.total))
            }
        }
        return out
    }

    /// Человек уже читал это в приложении.
    private func isSeen(_ item: NewsItem) -> Bool {
        switch item.kind {
        case "support": return SupportCenter.shared.hasSeen(item.id, item.at)
        case "price": return UserDefaults.standard.string(forKey: "tenderSeen." + item.id).map { item.at <= $0 } ?? false
        default: return false
        }
    }

    /// Цены на объект из архива не показываем.
    private static func isSilent(_ item: NewsItem) -> Bool {
        guard item.kind == "price", let object = UserDefaults.standard.string(forKey: "tenderObject." + item.id).flatMap(UUID.init(uuidString:)) else { return false }
        return MaketObjectArchive.shared.contains(object)
    }

    /// Мастер молчит, оператор не ответил, смета считается — проверяем чаще.
    var isWaiting: Bool {
        guard let store else { return false }
        if !DocEstimateCenter.shared.running.isEmpty || HouseScanCenter.shared.isWaiting { return true }
        if ledger.asked { return true }
        if TenderCenter.shared.tenders.contains(where: { $0.stoppedAt == nil && $0.closed != true && $0.winner == nil }) { return true }
        if ProposalHistoryStore.shared.records.contains(where: { $0.link.map { !$0.isOver() && $0.state.signed == nil } ?? false }) { return true }
        return store.projectWorkspaces.contains { workspace in
            !MaketObjectArchive.shared.contains(workspace.id) && (workspace.works?.links ?? []).contains(where: \.isOpen)
        }
    }

    // MARK: Показ

    private static func tell(_ note: NewsNote) {
        BackgroundAI.notify(id: note.id, title: note.title, body: note.body, result: note.link, kind: note.kind,
                            group: note.id.hasPrefix("news-proposal-") ? NotifyCategories.proposal : NotifyCategories.support)
    }

    /// Прочитали переписку или посмотрели цены — уведомления о них из списка уходят.
    static func read(_ address: ResultAddress) {
        guard let id = address.id, address.place == .ticket || address.place == .priceRequest else { return }
        let prefix = (address.place == .ticket ? "news-support-" : "news-price-") + id
        Task {
            let center = UNUserNotificationCenter.current()
            let ids = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(prefix) }
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    // MARK: Диск

    func save() {
        guard !ScreenshotMode.active, ledger != saved, let data = try? JSONEncoder().encode(ledger) else { return }
        StoreFiles.write(data, key: Self.key)
        saved = ledger
    }

    /// iPhone перезагрузили и ещё не разблокировали: файлы закрыты. Прочитать их пустыми и записать поверх нельзя.
    private static var isReadable: Bool {
        guard let file = StoreFiles.folder?.appendingPathComponent("projectWorkspaces.json"),
              FileManager.default.fileExists(atPath: file.path) else { return true }
        return (try? FileHandle(forReadingFrom: file)).map { ((try? $0.close()) != nil) } ?? false
    }
}
