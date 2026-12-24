import Foundation

// MARK: - Мастер одним взглядом: сколько заплатили, замечания, отставание — и о чём спросить, когда звоните
// Чистый Foundation (Tests/Works). Слова — русские ключи; числа и имена подставляет экран.

struct MasterFacts: Equatable {
    /// Записано в «Потрачено» на его имя, ₽.
    let paid: Double
    /// Замечания: сколько ещё не принято и сколько было всего.
    let open: Int
    let total: Int
    /// Работы: насколько опаздывает самая поздняя, дней; 0 — в срок, nil — работ в графике нет.
    let late: Int?

    static func make(id: UUID?, name: String, works: ObjectWorks, spends: [(payee: String, amount: Double)], now: Date = Date(), calendar: Calendar = .current) -> MasterFacts {
        let key = clean(name)
        func his(_ other: UUID?, _ text: String) -> Bool {
            if let id, let other { return id == other }
            return !key.isEmpty && clean(text) == key
        }
        let remarks = works.remarks.filter { his($0.assigneeID, $0.assignee) }
        let jobs = works.schedule.filter { $0.kind == .work && his($0.assigneeID, $0.assignee) }
        let today = calendar.startOfDay(for: now)
        let late = jobs.filter { $0.status != .done }.map { max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: $0.end), to: today).day ?? 0) }.max()
        return MasterFacts(paid: key.isEmpty ? 0 : spends.filter { clean($0.payee) == key }.reduce(0) { $0 + $1.amount },
                           open: remarks.filter { !$0.isClosed }.count, total: remarks.count, late: jobs.isEmpty ? nil : late ?? 0)
    }

    private static func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

/// Вопрос к мастеру: что спросить и откуда мы это взяли.
struct CallTopic: Identifiable, Equatable {
    enum Kind: String { case late, finish, ready, start, remark, meet, report }

    let kind: Kind
    /// Работа, замечание или доставка, о которой вопрос.
    let subject: String
    let date: Date?
    var id: String { kind.rawValue + subject }

    /// Русский ключ: «%1$@» — о чём, «%2$@» — день.
    var text: String {
        switch kind {
        case .late: return "Когда закончите «%1$@»? Срок был %2$@"
        case .finish: return "Успеете «%1$@» к %2$@?"
        case .ready: return "Что ещё нужно, чтобы начать «%1$@» %2$@?"
        case .start: return "Начинаете «%1$@» %2$@ — всё в силе?"
        case .remark: return "Когда исправите: «%1$@»?"
        case .meet: return "Кто встретит: «%1$@», %2$@?"
        case .report: return "Пришлёте фото за сегодня?"
        }
    }

    /// Самое важное — первым; больше четырёх за один звонок не спросить.
    static func list(id: UUID?, name: String, works: ObjectWorks, now: Date = Date(), calendar: Calendar = .current, limit: Int = 4) -> [CallTopic] {
        let own = works.duties(of: id, name: name), today = calendar.startOfDay(for: now)
        func days(_ date: Date) -> Int { calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0 }
        func title(_ work: WorkItem) -> String { work.place.isEmpty ? work.title : work.title + ", " + work.place }
        var topics: [CallTopic] = []
        let going = own.works.filter { $0.status == .inProgress || days($0.start) <= 0 }
        for work in going where days(work.end) < 0 { topics.append(CallTopic(kind: .late, subject: title(work), date: work.end)) }
        for work in going where (0...4).contains(days(work.end)) { topics.append(CallTopic(kind: .finish, subject: title(work), date: work.end)) }
        for remark in own.remarks where remark.status == .returned || remark.due.map({ days($0) < 0 }) == true {
            topics.append(CallTopic(kind: .remark, subject: remark.title, date: nil))
        }
        for work in own.works where work.status == .waiting && (1...6).contains(days(work.start)) {
            topics.append(CallTopic(kind: WorkPrep.allCases.allSatisfy { work.prep.contains($0.rawValue) } ? .start : .ready, subject: title(work), date: work.start))
        }
        // Доставку встречает тот, кто на объекте.
        if !going.isEmpty {
            for event in works.schedule where event.kind == .event && event.status != .done && (0...3).contains(days(event.start)) {
                topics.append(CallTopic(kind: .meet, subject: event.title, date: event.start))
            }
        }
        for remark in own.remarks where remark.status == .open || remark.status == .sent {
            topics.append(CallTopic(kind: .remark, subject: remark.title, date: nil))
        }
        if !going.isEmpty, !works.reports.contains(where: { calendar.isDate($0.date, inSameDayAs: now) }) { topics.append(CallTopic(kind: .report, subject: "", date: nil)) }
        var seen = Set<String>()
        return Array(topics.filter { seen.insert($0.id).inserted }.prefix(limit))
    }
}
