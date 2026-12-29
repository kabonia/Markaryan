import Foundation
import UserNotifications

// MARK: - Напоминания: поставить и снять
//
// Что и когда придёт — ReminderPlan (под тестами). Здесь — прочитать объекты, спросить у iPhone, что уже стоит, добавить
// новое, снять лишнее. Зовут после любой правки, при входе и выходе, после фонового обновления: `store.rebuildReminders()`.

@MainActor enum ReminderCenter {
    private static var pending: Task<Void, Never>?
    private static var last: Task<Void, Never>?
    /// Что ставили в этот запуск: номер → содержимое. То же самое второй раз не ставим.
    private static var placed: [String: String] = [:]

    /// Пересобрать, когда правки утихнут: печатают название задачи — один проход, а не по букве.
    static func rebuild(_ store: AppStore) {
        guard !ScreenshotMode.active else { return }
        pending?.cancel()
        pending = Task { [weak store] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, let store else { return }
            pending = nil
            await rebuildNow(store)
        }
    }

    /// Пересобрать сейчас. Пересборки идут по одной: старая не допишет снятое напоминание после новой.
    static func rebuildNow(_ store: AppStore) async {
        guard !ScreenshotMode.active else { return }
        pending?.cancel()
        pending = nil
        let before = last
        let task = Task { @MainActor in
            await before?.value
            await run(store)
        }
        last = task
        await task.value
    }

    private static func run(_ store: AppStore) async {
        let center = UNUserNotificationCenter.current()
        // Без вопроса: спросим, когда человек сам поставит дату или включит вид.
        let canPlace = await NotifyPermission.reaches()
        let standing = await center.pendingNotificationRequests().map(\.identifier)
        let foreign = standing.filter { !ReminderPlan.isOurs($0) }.count
        // Отсюда и до постановки — без пауз: объекты, фото дня и советы — об одном и том же.
        let now = Date(), objects = objects(store)
        let extra = extras(objects, store: store, canPlace: canPlace, now: now)
        ShoppingText.localize = { $0.tr }
        ShoppingText.isRussian = AppLanguage.isRussian
        let plan = canPlace ? ReminderPlan.build(objects, extra: extra, room: ReminderPlan.limit - foreign, now: now) { NotifyPrefs.isOn($0) } : []
        NewsCenter.shared.save()

        // Сначала снять лишнее: мест всего 64, и новые могли бы не поместиться.
        let wanted = Set(plan.map(\.id))
        let extraIDs = standing.filter { ReminderPlan.isOurs($0) && !wanted.contains($0) }
        if !extraIDs.isEmpty { center.removePendingNotificationRequests(withIdentifiers: extraIDs) }
        placed = placed.filter { wanted.contains($0.key) }
        let stays = Set(standing)
        for reminder in plan {
            let mark = signature(reminder)
            if stays.contains(reminder.id), placed[reminder.id] == mark { continue }
            guard let request = request(reminder) else { continue }
            if (try? await center.add(request)) != nil { placed[reminder.id] = mark }
        }

        // Пришедшее, о чём напоминать больше незачем: оплатили, приняли, прочитали — здесь или на другом телефоне.
        let delivered = await center.deliveredNotifications().map(\.request), shown = delivered.map(\.identifier)
        guard !shown.isEmpty else { return }
        let over = delivered.filter { ReminderPlan.isOver($0.identifier, info: $0.content.userInfo as? [String: String] ?? [:], objects) }.map(\.identifier)
            + NewsLedger.over(shown, current: NewsCenter.works(store))
        if !over.isEmpty { center.removeDeliveredNotifications(withIdentifiers: over) }
    }

    /// Фото дня и советы: выключены или iPhone не разрешил — молчат и запоминают нынешнее, чтобы потом не рассказывать старое.
    private static func extras(_ objects: [ReminderObject], store: AppStore, canPlace: Bool, now: Date) -> [Reminder] {
        let news = NewsCenter.shared
        var out: [Reminder] = []
        if canPlace, NotifyPrefs.isOn(.photoOfDay) {
            if let photos = news.ledger.photos.plan(objects, now: now) { out.append(photos) }
        } else {
            news.ledger.photos.settle(objects)
        }
        let places = canPlace && NotifyPrefs.isOn(.nika) ? tipPlaces(objects, store: store) : []
        out += news.ledger.tips.plan(places, opened: news.ledger.opened ?? now, now: now)
        if canPlace, NotifyPrefs.isOn(.dayReport) { out += DayReport.evening(objects, now: now, money: { CalculationEngine.money($0) }) }
        if canPlace, NotifyPrefs.isOn(.morning) {
            out += MorningCall.plan(now: now, money: { CalculationEngine.money($0) }) { morning($0, objects: objects, store: store) }
        }
        if canPlace, NotifyPrefs.isOn(.payments) {
            out += objects.filter { !$0.isSilent && !$0.isLoose }.compactMap { object in
                let cap = MoneyGauge.cap(limit: store.budgetLimit(for: object.workspace.id), planned: object.workspace.budgetPlanned)
                let short = ReminderPlan.short(object.workspace, cap: cap, now: now)
                return news.ledger.tellsShort(object.workspace.id, at: short?.date, now: now) ? short : nil
            }
        }
        if canPlace {
            out += WeatherWatch.shared.calls.filter { call in call.at > now && call.isActual(objects) }.map { $0.reminder { WeatherWatch.day($0) } }
        }
        return out
    }

    /// Что скажет Ника утром этого дня — по всем живым объектам, открытый первым: и уведомление, и экран «Утро за 30 секунд».
    /// Что решить, знаем только на сегодня и завтра.
    static func morning(_ day: Date, objects: [ReminderObject], store: AppStore) -> MorningBrief? {
        let live = objects.filter { !$0.isSilent }
        guard !live.isEmpty else { return nil }
        let calendar = Calendar.current, many = live.filter { !$0.isLoose }.count > 1
        var brief = MorningBrief(now: day)
        for object in live.sorted(by: { a, b in a.workspace.id == store.activeProjectID && b.workspace.id != store.activeProjectID }) {
            let workspace = object.workspace, name = many && !object.isLoose ? workspace.displayName : nil
            func with(_ text: String) -> String { [text, name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
            brief.works += (workspace.works?.schedule ?? []).map {
                MorningBrief.Work(title: $0.title, place: with($0.place), start: $0.start, end: $0.end, done: $0.status == .done, object: workspace.id)
            }
            let due = workspace.tasks.filter { task in task.status != .done && task.dueDate.map { calendar.isDate($0, inSameDayAs: day) } ?? false }
            brief.tasks += due.map { task in task.clock.map { $0.formatted(date: .omitted, time: .shortened) + " " + task.title } ?? task.title }
            if day.timeIntervalSinceNow < 36 * 3600 {
                let waits = store.waiting(in: workspace, now: day)
                if brief.waiting.isEmpty, !waits.isEmpty { brief.waitingObject = workspace.id }
                brief.waiting += waits.map { with($0.title) }
            }
            guard !object.isLoose else { continue }
            // Удержанное до исправления замечаний утром не называем: платят без него.
            for line in workspace.ledger.payments(workspace.paymentStages ?? [], contract: workspace.paymentContractSum ?? 0) where !line.isPaid && line.isOpen {
                brief.payments.append(.init(title: with(line.stage.title), amount: line.now, due: line.stage.due, object: workspace.id))
            }
        }
        return brief
    }

    // MARK: Из чего собираем

    /// `shopping` false — без списков закупки: они читаются с диска.
    static func objects(_ store: AppStore, shopping: Bool = true) -> [ReminderObject] {
        let lists = ShoppingListStore()
        return store.projectWorkspaces.map { workspace in
            let isLoose = workspace.id == AppStore.looseWorkID
            // Доступ к чужому объекту закрыли — он остаётся копией «на память», его сроки уже не наши.
            let isSilent = MaketObjectArchive.shared.contains(workspace.id) || ObjectAccessCenter.shared.lost(workspace.id) != nil
            return ReminderObject(workspace: workspace, shopping: shopping && !isSilent ? lists.current(workspace.id.uuidString) : nil,
                                  isLoose: isLoose, isSilent: isSilent)
        }
    }

    /// Открытый объект — первым: о нём и совет полезнее.
    private static func tipPlaces(_ objects: [ReminderObject], store: AppStore) -> [NikaTips.Place] {
        let live = objects.filter { !$0.isSilent && !$0.isLoose }
        let sorted = live.filter { $0.workspace.id == store.activeProjectID } + live.filter { $0.workspace.id != store.activeProjectID }
        return sorted.map { object in
            let workspace = object.workspace
            var place = NikaTips.Place(id: workspace.id)
            place.name = live.count > 1 ? workspace.displayName : nil
            place.works = workspace.works ?? ObjectWorks()
            place.waiting = { date in store.waiting(in: workspace, now: date) }
            place.purchaseLeft = object.shopping?.items.filter { !$0.isBought }.count ?? 0
            if workspace.id == store.activeProjectID { place.next = next(store) }
            return place
        }
    }

    /// Дело из «Дальше», если срочного нет. Всё сделано — советовать нечего.
    private static func next(_ store: AppStore) -> NikaTips.Idea? {
        let step = NextStep.stage(NextStep.Facts.active(store))
        guard step.kind == .stage else { return nil }
        return NikaTips.Idea(key: "next-" + step.id, title: step.title, text: step.detail, link: ResultAddress(to: step.open, object: store.activeProjectID))
    }

    // MARK: Уведомление

    private static func signature(_ reminder: Reminder) -> String {
        let parts = ["\(reminder.date.timeIntervalSince1970)", reminder.title, reminder.body, reminder.link?.url.absoluteString ?? "", reminder.phone ?? "",
                     "\(NotifyPrefs.quiet)", "\(NotifyPrefs.discreet)", TimeZone.current.identifier, reminder.category ?? "", "\(reminder.info.sorted { $0.key < $1.key })"]
        return parts.joined(separator: "|")
    }

    private static func request(_ reminder: Reminder) -> UNNotificationRequest? {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        var info = reminder.info
        if let category = reminder.category { content.categoryIdentifier = category }
        if let link = reminder.link { info[ResultAddress.notificationKey] = link.url.absoluteString }
        // Позвонить можно прямо из уведомления — номер есть у «Перезвонить» и «Приедет».
        if let phone = reminder.phone, PhoneRU.telURL(phone) != nil {
            content.categoryIdentifier = NotifyCategories.call
            info[TaskReminders.phoneKey] = phone
        }
        content.userInfo = info
        guard NotifyPrefs.configure(content, reminder.kind, at: reminder.date) else { return nil }
        // Прогноз — не платёж: «Не беспокоить» он не обходит.
        if reminder.id.hasPrefix(ReminderPlan.shortPrefix), content.interruptionLevel == .timeSensitive { content.interruptionLevel = .active }
        let trigger = UNCalendarNotificationTrigger(dateMatching: ReminderPlan.components(reminder), repeats: false)
        return UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger)
    }
}

extension AppStore {
    /// Напоминания всех объектов — заново по тому, что записано сейчас. Правки объектов зовут это сами (NewsCenter.start);
    /// отдельно звать нужно, только если поменялось то, что лежит не в объекте. `asks` — человек сам поставил дату или
    /// включил напоминание: можно спросить разрешение iPhone.
    func rebuildReminders(asks: Bool = false) {
        guard !isExample else { return }
        guard asks else { ReminderCenter.rebuild(self); return }
        Task { [weak self] in
            await NotifyPermission.ask()
            if let self { ReminderCenter.rebuild(self) }
        }
    }
}
