import Foundation

// MARK: - Кто чем занят: один взгляд на команду
// Состояние каждого — из графика, сданных работ, замечаний и задач. Кто ждёт хозяина — первым: там дело стоит. Проверка — Tests/Works.

struct CrewPulse: Equatable, Identifiable {
    enum State: Int, Comparable {
        /// Сдал работу, исправил замечание, спросил что‑то: ждёт вас.
        case waitsYou
        /// Срок прошёл, а работа не готова.
        case late
        case working
        /// Работа впереди или стоит: ждёт материал или пока высохнет.
        case waits
        /// Всё своё сделал.
        case done
        /// Ничего не поручено.
        case idle

        static func < (a: State, b: State) -> Bool { a.rawValue < b.rawValue }
    }

    let id: UUID
    let name: String
    let state: State
    /// Что делает — слова человека: «Паркет — гостиная»; у «ждёт вас» — что сдал.
    var subject = ""
    /// Доля готового, 0…1.
    var progress: Double?
    /// До какого дня работает или когда начнёт.
    var date: Date?
    /// Почему стоит — русский ключ.
    var reason = ""
    /// Что открыть касанием.
    var target: WaitingItem.Target?

    /// Русский ключ метки справа.
    var tag: String {
        switch state {
        case .waitsYou: return "ждёт вас"
        case .late: return "опаздывает"
        case .working: return "работает"
        case .waits: return "впереди"
        case .done: return "закончил"
        case .idle: return "без дела"
        }
    }

    static func make(id: UUID, name: String, works: ObjectWorks, tasks: [(id: UUID, title: String, done: Bool, going: Bool)] = [], now: Date = Date(), calendar: Calendar = .current) -> CrewPulse {
        let today = calendar.startOfDay(for: now), key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func his(_ other: UUID?, _ text: String) -> Bool { other.map { $0 == id } ?? (!key.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key) }
        let own = works.schedule.filter { $0.kind == .work && his($0.assigneeID, $0.assignee) }

        // Ждёт хозяина: сдал, исправил, просит.
        if let handed = works.handovers.filter({ $0.waits && his($0.workerID, $0.worker) }).min(by: { $0.at < $1.at }) {
            let title = works.schedule.first { $0.id == handed.id }?.titleWithPlace ?? tasks.first { $0.id == handed.id }?.title
            if let title, tasks.first(where: { $0.id == handed.id })?.done != true {
                return CrewPulse(id: id, name: name, state: .waitsYou, subject: title, reason: "сдал, примите", target: handed.isTask ? .task(handed.id) : .work(handed.id))
            }
        }
        if let fixed = works.remarks.filter({ $0.awaitsCheck && his($0.assigneeID, $0.assignee) }).min(by: { $0.number < $1.number }) {
            return CrewPulse(id: id, name: name, state: .waitsYou, subject: fixed.title, reason: "исправил, проверьте", target: .remark(fixed.id))
        }
        if let asks = works.reports.filter({ $0.awaitsAccept && !$0.needs.isEmpty && his($0.authorID, $0.author) }).max(by: { $0.date < $1.date }) {
            return CrewPulse(id: id, name: name, state: .waitsYou, subject: asks.needs.components(separatedBy: .newlines).first ?? asks.needs, reason: "просит", target: .report(asks.id))
        }

        if let late = own.filter({ $0.isLate(now: now, calendar: calendar) }).min(by: { $0.end < $1.end }) {
            return CrewPulse(id: id, name: name, state: .late, subject: late.titleWithPlace, progress: late.status == .inProgress ? late.progress : nil, date: late.end, target: .work(late.id))
        }
        if let going = own.filter({ $0.status == .inProgress }).min(by: { $0.end < $1.end }) {
            return CrewPulse(id: id, name: name, state: .working, subject: going.titleWithPlace, progress: going.progress, date: going.end, target: .work(going.id))
        }
        if let task = tasks.first(where: { $0.going && !$0.done }) { return CrewPulse(id: id, name: name, state: .working, subject: task.title, target: .task(task.id)) }
        if let next = own.filter({ $0.status == .waiting }).min(by: { $0.start < $1.start }) {
            var pulse = CrewPulse(id: id, name: name, state: .waits, subject: next.titleWithPlace, date: next.start, target: .work(next.id))
            // Срок начала пришёл, а материала нет — дело за хозяином.
            let due = calendar.startOfDay(for: next.start) <= today
            if Drying.early(next, in: works.schedule, now: now, calendar: calendar) != nil { pulse.reason = "ждёт, пока высохнет" }
            else if due, !next.has(.material), !next.prep.isEmpty || next.note.lowercased().contains("ждёт") { return CrewPulse(id: id, name: name, state: .waitsYou, subject: next.titleWithPlace, date: next.start, reason: "ждёт материал", target: .work(next.id)) }
            return pulse
        }
        if let task = tasks.first(where: { !$0.done }) { return CrewPulse(id: id, name: name, state: .waits, subject: task.title, target: .task(task.id)) }
        if let last = own.filter({ $0.status == .done }).max(by: { $0.end < $1.end }) { return CrewPulse(id: id, name: name, state: .done, subject: last.titleWithPlace, target: .work(last.id)) }
        return CrewPulse(id: id, name: name, state: .idle)
    }

    /// Кто ждёт — первым, без дела — последним; внутри — по дню.
    static func sorted(_ list: [CrewPulse]) -> [CrewPulse] {
        list.sorted { a, b in a.state != b.state ? a.state < b.state : (a.date ?? .distantFuture, a.name) < (b.date ?? .distantFuture, b.name) }
    }
}
