import UserNotifications

// MARK: - Уведомления раздела «Деньги»: платежи и закупка — словами на экране
// Ставит их ReminderCenter вместе со всеми, что и когда придёт — PaymentMoments.swift (под тестами). Разрешение спрашиваем, только
// когда человек сам просит напомнить; выключены — дата остаётся в объекте, и напоминание встанет само, когда их включат.

@MainActor
enum MoneyReminders {
    /// Разрешены ли уведомления: nil — ещё не спрашивали.
    static func allowed() async -> Bool? { await NotifyPermission.allowed() }

    /// Спросить разрешение, если ещё не спрашивали. false — уведомления выключены.
    @discardableResult
    static func ask() async -> Bool { await NotifyPermission.ask() }

    static func purchaseState(_ list: ShoppingList, allowed: Bool?) -> PurchaseMoment.State {
        PurchaseMoment.state(reminder: list.reminder, isAllBought: !list.items.contains { !$0.isBought }, allowed: allowed, isKindOn: NotifyPrefs.isOn(.deliveries))
    }

    /// Список уже записан: поставить напоминание и сказать, что будет на самом деле, — для карточки напоминания. `asks` —
    /// человек сам ставит напоминание.
    @discardableResult
    static func syncPurchase(_ list: ShoppingList, asks: Bool = false) async -> PurchaseMoment.State {
        if asks, list.reminder != nil { await ask() }
        await ReminderCenter.rebuildNow(AppStore.main())
        return purchaseState(list, allowed: await allowed())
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
