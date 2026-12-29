import Foundation

// MARK: - «Сегодня и завтра»: кто пришёл, что делает и что подготовить к завтра
// Только из записанного: график, доставки, задачи, приёмка. Проверка — Tests/Works.

struct SitePlan: Equatable {
    struct Row: Identifiable, Equatable {
        enum Kind: String { case work, event, task, dry, prep, check }
        let kind: Kind
        /// Работа, доставка или задача.
        let target: UUID?
        /// Кто: имя мастера; у доставки и задачи — пусто.
        var who = ""
        /// Уже слова человека: название работы или доставки.
        let title: String
        /// Русский ключ с одной подстановкой `date` или без неё.
        var note = ""
        var date: Date?
        var id: String { kind.rawValue + (target?.uuidString ?? "") + title + note }
    }

    /// Доставки сегодня и что сохнет: люди — в `ObjectWorks.onSite`.
    var today: [Row] = []
    /// Что подготовить к завтра.
    var tomorrow: [Row] = []
    /// Последний день работ; nil — графика нет.
    var finish: Date?
    /// Насколько отстаём, дней: самая опоздавшая работа.
    var late = 0

    var weeksLeft: Int?

    init(_ works: ObjectWorks, tasks: [(id: UUID, title: String, who: String, due: Date?, done: Bool)] = [], now: Date = Date(), calendar: Calendar = .current) {
        let day = calendar.startOfDay(for: now)
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return }
        func on(_ date: Date?, _ wanted: Date) -> Bool { date.map { calendar.isDate($0, inSameDayAs: wanted) } ?? false }

        for event in works.events(on: day, calendar: calendar) { today.append(Row(kind: .event, target: event.id, title: event.titleWithPlace, note: event.note)) }
        for wait in Drying.now(works.schedule, now: now, calendar: calendar) {
            today.append(Row(kind: .dry, target: wait.work.id, title: wait.work.titleWithPlace, note: "сохнет, можно дальше %@", date: wait.until))
        }
        for task in tasks where !task.done && on(task.due, day) { today.append(Row(kind: .task, target: task.id, who: task.who, title: task.title)) }

        // Завтра начинается: чего к этому не хватает.
        for work in works.schedule.filter({ $0.kind == .work && $0.status == .waiting && on($0.start, next) }).sorted(by: { $0.title < $1.title }) {
            tomorrow.append(Row(kind: .work, target: work.id, who: work.assignee, title: work.titleWithPlace, note: "начинается"))
            for thing in WorkPrep.allCases where !work.has(thing) { tomorrow.append(Row(kind: .prep, target: work.id, title: work.title, note: thing.ask)) }
        }
        for event in works.events(on: next, calendar: calendar) { tomorrow.append(Row(kind: .event, target: event.id, title: event.titleWithPlace, note: event.note)) }
        for work in works.schedule.filter({ $0.kind == .work && $0.status == .inProgress && on($0.end, next) }) {
            tomorrow.append(Row(kind: .check, target: work.id, who: work.assignee, title: work.titleWithPlace, note: "последний день: проверьте и примите"))
        }
        for task in tasks where !task.done && on(task.due, next) { tomorrow.append(Row(kind: .task, target: task.id, who: task.who, title: task.title)) }

        let open = works.schedule.filter { $0.kind == .work && $0.status != .done }
        finish = open.isEmpty ? nil : ScheduleShift.finish(works.schedule)
        late = works.lateWorks(now: now, calendar: calendar).map { calendar.dateComponents([.day], from: calendar.startOfDay(for: $0.end), to: day).day ?? 0 }.max() ?? 0
        if let finish, finish > day { weeksLeft = Int((Double(calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: finish)).day ?? 0) / 7).rounded(.up)) }
    }
}

extension WorkPrep {
    /// Что сделать накануне. Русский ключ.
    var ask: String {
        switch self {
        case .material: return "проверьте, что материал на объекте"
        case .master: return "спросите мастера, придёт ли"
        case .place: return "освободите место"
        }
    }
}
