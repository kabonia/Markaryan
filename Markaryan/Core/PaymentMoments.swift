import Foundation

// MARK: - Напоминание о платеже: когда придёт и придёт ли
//
// На платеже было написано «напомним накануне и в день оплаты», даже если уведомления выключены или срок сегодня, — и ничего
// не приходило. Одна и та же функция теперь и ставит уведомления, и отвечает экрану, что будет на самом деле.
// Только Foundation: проверяется на Linux (Tests/Money).

enum PaymentMoments {
    struct Moment: Equatable {
        /// «eve» — накануне в 10:00, «day» — в день оплаты в 9:00.
        var mark: String
        var date: Date
    }

    /// Что сказать под «Напомнить».
    enum State: Equatable {
        /// Не просили напоминать.
        case off
        case noDate
        /// Срок сегодня или прошёл: напоминать поздно.
        case tooLate(isToday: Bool)
        /// Разрешения ещё не спрашивали: спросим по касанию.
        case unasked
        /// Уведомления приложения выключены в настройках iPhone.
        case blocked
        /// Выключен вид «Платежи» в «Уведомлениях».
        case kindOff
        case on([Date])
    }

    /// Моменты, которые ещё впереди.
    static func moments(due: Date, now: Date = Date(), calendar: Calendar = .current) -> [Moment] {
        let eve = calendar.date(byAdding: .day, value: -1, to: due).flatMap { calendar.date(bySettingHour: 10, minute: 0, second: 0, of: $0) }
        let day = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: due)
        return [("eve", eve), ("day", day)].compactMap { mark, date in date.flatMap { $0 > now ? Moment(mark: mark, date: $0) : nil } }
    }

    /// `allowed` — разрешены ли уведомления (nil — ещё не спрашивали), `isKindOn` — включён ли вид «Платежи».
    static func state(due: Date?, remind: Bool, allowed: Bool?, isKindOn: Bool, now: Date = Date(), calendar: Calendar = .current) -> State {
        guard remind else { return .off }
        guard let due else { return .noDate }
        let ahead = moments(due: due, now: now, calendar: calendar)
        guard !ahead.isEmpty else { return .tooLate(isToday: calendar.isDate(due, inSameDayAs: now)) }
        guard let allowed else { return .unasked }
        guard allowed else { return .blocked }
        return isKindOn ? .on(ahead.map(\.date)) : .kindOff
    }
}

/// Что сделать, чтобы напоминание пришло.
enum ReminderFix: Equatable {
    /// Спросить разрешение.
    case ask
    /// Открыть настройки iPhone.
    case phoneSettings
    /// Открыть «Уведомления» приложения.
    case appSettings
}

extension PaymentMoments.State {
    var fix: ReminderFix? {
        switch self {
        case .unasked: return .ask
        case .blocked: return .phoneSettings
        case .kindOff: return .appSettings
        case .off, .noDate, .tooLate, .on: return nil
        }
    }
}

// MARK: - Напоминание «Пора за покупками»

/// Текст собирался один раз, когда ставили напоминание: докупил половину — в субботу приходил старый список. Теперь его
/// пересобирают после каждой правки списка, своей и соавтора; всё куплено — напоминать не о чем.
enum PurchaseMoment {
    enum State: Equatable {
        /// Напоминания нет или его время прошло.
        case none
        /// Всё куплено: не придёт, пока не добавят новое.
        case done
        case unasked
        case blocked
        case kindOff
        case on(Date)
    }

    static func state(reminder: Date?, isAllBought: Bool, allowed: Bool?, isKindOn: Bool, now: Date = Date()) -> State {
        guard let reminder, reminder > now else { return .none }
        if isAllBought { return .done }
        guard let allowed else { return .unasked }
        guard allowed else { return .blocked }
        return isKindOn ? .on(reminder) : .kindOff
    }
}

extension PurchaseMoment.State {
    var fix: ReminderFix? {
        switch self {
        case .unasked: return .ask
        case .blocked: return .phoneSettings
        case .kindOff: return .appSettings
        case .none, .done, .on: return nil
        }
    }
}
