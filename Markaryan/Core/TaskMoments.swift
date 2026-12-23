import Foundation

// MARK: - Когда напомнить о задаче
//
// Обычная задача — накануне в 9:00. У «Перезвонить» свой час, у «Приедет» — час приезда: раньше оба терялись, и
// «перезвонить сегодня в 18:30» не напоминало вовсе. Только Foundation: проверяется тестами (Tests/Works), ставит
// напоминания TaskReminders (BackgroundAI.swift).

struct TaskMoment: Equatable {
    enum Kind: Equatable {
        /// Накануне в 9:00.
        case eve
        /// В день срока.
        case day
        /// В час, который выбрал человек.
        case exact
        /// За час до приезда мастера.
        case hourBefore
    }

    var date: Date
    var kind: Kind
}

enum TaskMoments {
    /// Во сколько напоминаем, если человек не выбрал время сам.
    static let hour = 9
    /// Позже этого часа о сегодняшней задаче не напоминаем: вечер уже закончился.
    static let lastHour = 21
    /// iOS хранит не больше 64 отложенных уведомлений на всё приложение — задачам отдаём часть.
    static let limit = 40

    /// Ближайшие моменты задачи; пусто — напоминать не о чем.
    /// `since` — когда поставили срок: задаче на сегодня, записанной днём, напоминаем в ближайший час, а той, о которой уже
    /// напомнили утром, второй раз — нет.
    static func list(due: Date?, remindAt: Date?, timed: Bool, since: Date, now: Date, calendar: Calendar = .current) -> [TaskMoment] {
        if let remindAt { return remindAt > now ? [TaskMoment(date: remindAt, kind: .exact)] : [] }
        guard let due else { return [] }
        let day = calendar.startOfDay(for: due)
        let eve = calendar.date(byAdding: .day, value: -1, to: day).flatMap { at(hour, on: $0, calendar) }
        let before = eve.flatMap { $0 > now ? TaskMoment(date: $0, kind: .eve) : nil }
        if timed {
            guard due > now else { return [] }
            let near = due.addingTimeInterval(-3600)
            // До приезда меньше часа — хотя бы в сам срок.
            return [before, near > now ? TaskMoment(date: near, kind: .hourBefore) : TaskMoment(date: due, kind: .exact)].compactMap { $0 }
        }
        if let before { return [before] }
        guard let morning = at(hour, on: day, calendar) else { return [] }
        if morning > now { return [TaskMoment(date: morning, kind: .day)] }
        guard calendar.isDate(due, inSameDayAs: now), since >= morning, let soon = nextHour(after: since, calendar), soon > now,
              calendar.isDate(soon, inSameDayAs: now), calendar.component(.hour, from: soon) <= lastHour else { return [] }
        return [TaskMoment(date: soon, kind: .day)]
    }

    /// Моменты всех задач: ближайшие первыми и не больше, чем разрешает iOS.
    static func nearest<T>(_ items: [(item: T, moments: [TaskMoment])], limit: Int = limit) -> [(item: T, moment: TaskMoment)] {
        let all = items.flatMap { entry in entry.moments.map { (item: entry.item, moment: $0) } }
        return Array(all.enumerated().sorted { ($0.element.moment.date, $0.offset) < ($1.element.moment.date, $1.offset) }.map(\.element).prefix(limit))
    }

    /// Час суток без сдвигов: в день перевода часов «плюс девять часов от полуночи» — не девять утра.
    private static func at(_ hour: Int, on day: Date, _ calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)
    }

    /// Ближайший ровный час, до которого не меньше десяти минут: только что записал — и сразу уведомление ни к чему.
    private static func nextHour(after date: Date, _ calendar: Calendar) -> Date? {
        calendar.nextDate(after: date.addingTimeInterval(600), matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime)
    }
}
