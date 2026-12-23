import UserNotifications

// MARK: - Уведомления раздела «Деньги»: платежи и закупка
// Что и когда придёт — PaymentMoments.swift (под тестами). Разрешение спрашиваем, только когда человек сам просит напомнить;
// выключены — дата остаётся в объекте, и напоминание встанет само, когда уведомления включат (`AppStore.syncMoneyReminders`).

@MainActor
enum MoneyReminders {
    /// Разрешены ли уведомления: nil — ещё не спрашивали.
    static func allowed() async -> Bool? {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: return nil
        case .denied: return false
        default: return true
        }
    }

    /// Спросить разрешение, если ещё не спрашивали. false — уведомления выключены.
    @discardableResult
    static func ask() async -> Bool {
        if let known = await allowed() { return known }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// Пересборки идут по одной, в порядке правок: иначе старая могла дописать уже снятое напоминание после новой.
    private static var last: Task<Void, Never>?

    private static func inTurn<Value: Sendable>(_ work: @escaping @MainActor () async -> Value) -> Task<Value, Never> {
        let before = last
        let task = Task { @MainActor in
            await before?.value
            return await work()
        }
        last = Task { _ = await task.value }
        return task
    }

    private static func add(_ id: String, _ content: UNMutableNotificationContent, at date: Date) async {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content,
                                                                                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
    }

    /// Снять стоящие напоминания с этими приставками, кроме `kept`.
    private static func remove(_ prefixes: [String], except kept: Set<String> = []) async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { id in !kept.contains(id) && prefixes.contains { id.hasPrefix($0) } }
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }

    // MARK: Платежи

    /// Неоплаченные платежи объекта, о которых напоминаем.
    struct Payments: Sendable {
        struct Stage: Sendable {
            var id: UUID
            var title: String
            var payee: String
            var due: Date
            /// Сколько платить к дате: без удержанного до исправления замечаний. 0 — сумма не указана.
            var sum: Double
        }

        var object: UUID
        var name: String
        var stages: [Stage]

        /// Все этапы графика и их суммы: берём те, где есть дата и «напомнить».
        init(object: UUID, name: String, stages: [PaymentStage], amounts: [Double], isPaid: (PaymentStage) -> Bool) {
            self.object = object
            self.name = name
            self.stages = stages.enumerated().compactMap { index, stage in
                guard stage.remind, let due = stage.due, !isPaid(stage) else { return nil }
                let full = index < amounts.count ? amounts[index] : 0
                return Stage(id: stage.id, title: stage.title, payee: stage.payee, due: due, sum: full - (full * stage.hold / 100).rounded())
            }
        }
    }

    /// Поставить напоминания о платежах заново. `all` — это все объекты: снимается и то, что осталось от удалённых. Номера — как у
    /// прежней версии: её напоминания заменяются, а не приходят вторыми. `asks` — человек только что включил напоминание.
    static func syncPayments(_ objects: [Payments], all: Bool = false, asks: Bool = false) {
        _ = inTurn {
            // Сначала новые, потом лишние: приложение могут закрыть на полпути, и напоминаний не осталось бы совсем.
            var fresh = Set<String>()
            if objects.contains(where: { !$0.stages.isEmpty }) {
                if asks { await ask() }
                if await allowed() == true { fresh = await put(objects) }
            }
            await remove(all ? ["payment-"] : objects.map { "payment-\($0.object.uuidString)-" }, except: fresh)
        }
    }

    private static func put(_ objects: [Payments]) async -> Set<String> {
        var ids = Set<String>()
        for object in objects {
            for stage in object.stages {
                let who = stage.payee.isEmpty ? "" : " · " + stage.payee
                let sum = stage.sum > 0 ? " — " + CalculationEngine.money(stage.sum) : ""
                for moment in PaymentMoments.moments(due: stage.due) {
                    let content = UNMutableNotificationContent()
                    content.title = String(format: "Оплата: %@".tr, stage.title.tr)
                    content.body = object.name + who + sum
                    guard NotifyPrefs.configure(content, .payments, at: moment.date) else { return [] }
                    let id = "payment-\(object.object.uuidString)-\(stage.id.uuidString)-" + moment.mark
                    await add(id, content, at: moment.date)
                    ids.insert(id)
                }
            }
        }
        return ids
    }

    /// «Платежи» выключили в «Уведомлениях»: снять то, что уже поставлено.
    static func cancelPayments() {
        _ = inTurn { await remove(["payment-"]) }
    }

    /// Объект удалили.
    static func forget(_ object: UUID) {
        _ = inTurn {
            await remove(["payment-\(object.uuidString)-"])
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [purchaseID(object.uuidString)])
        }
    }

    // MARK: Закупка

    /// Номер напоминания списка — как у прежней версии.
    nonisolated static func purchaseID(_ projectKey: String) -> String { "shopping-" + ShoppingListStore.fileName(for: projectKey) }

    static func purchaseState(_ list: ShoppingList, allowed: Bool?) -> PurchaseMoment.State {
        PurchaseMoment.state(reminder: list.reminder, isAllBought: !list.items.contains { !$0.isBought }, allowed: allowed, isKindOn: NotifyPrefs.isOn(.deliveries))
    }

    /// Пересобрать напоминание списка: в тексте — то, что ещё не куплено. Возвращает, что будет на самом деле, — для карточки
    /// напоминания. `asks` — человек сам ставит напоминание.
    @discardableResult
    static func syncPurchase(_ list: ShoppingList, asks: Bool = false) async -> PurchaseMoment.State {
        await inTurn { () -> PurchaseMoment.State in
            let id = purchaseID(list.projectKey)
            if asks, list.reminder != nil { await ask() }
            let state = purchaseState(list, allowed: await allowed())
            guard case .on(let date) = state else {
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
                return state
            }
            ShoppingText.localize = { $0.tr }
            ShoppingText.isRussian = AppLanguage.isRussian
            let content = UNMutableNotificationContent()
            content.title = list.reminderTitle + (list.title.isEmpty ? "" : " · " + list.title)
            content.body = list.reminderBody()
            NotifyPrefs.configure(content, .deliveries, at: date)
            await add(id, content, at: date)
            return state
        }.value
    }
}

// MARK: - Подписи

extension PaymentMoments.State {
    private static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.wide).hour().minute()) }

    /// Под «Напомнить» на платеже — что будет на самом деле. С `fix` — строкой со стрелкой.
    var text: String {
        switch self {
        case .off: return "без напоминания — включите".tr
        case .noDate: return "Укажите дату — напомним накануне и в день оплаты".tr
        case .tooLate(let isToday): return (isToday ? "Срок сегодня — напоминания не будет" : "Срок прошёл — напоминания не будет").tr
        case .unasked: return "Разрешите уведомления — иначе напоминание не придёт".tr
        case .blocked: return "Уведомления выключены в настройках iPhone — включить".tr
        case .kindOff: return "Напоминания о платежах выключены — включить".tr
        case .on(let dates):
            guard dates.count > 1 else { return String(format: "Напомним %@".tr, dates.first.map(Self.day) ?? "") }
            return String(format: "Напомним %@ и %@".tr, Self.day(dates[0]), Self.day(dates[1]))
        }
    }
}

extension PurchaseMoment.State {
    /// Строка напоминания в «Закупке»; nil — напоминания нет.
    var text: String? {
        switch self {
        case .none: return nil
        case .done: return "Всё куплено — напоминание не придёт".tr
        case .unasked: return "Разрешите уведомления — иначе напоминание не придёт".tr
        case .blocked: return "Уведомления выключены в настройках iPhone — включить".tr
        case .kindOff: return "Напоминания о закупке выключены — включить".tr
        case .on(let date): return String(format: "Напомню %@".tr, date.formatted(.dateTime.day().month().hour().minute()))
        }
    }
}
