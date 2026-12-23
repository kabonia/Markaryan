import Foundation

// MARK: - Что с комнатой
// По делам комнаты (`RoomTasks`, RoomSteps.swift) и по подписанному акту. Чем комнату обмерили — камерой, рулеткой или по фото плана —
// на это не влияет: раньше каждая комната «не с датчика» сразу получала красный «!» и слова «снять трассы».
// Чистый Foundation, проверяется тестами (Tests/HomePath).

enum RoomWorkState: String, CaseIterable, Equatable {
    case notStarted, inProgress, done, accepted

    /// Русский ключ.
    var title: String {
        switch self {
        case .notStarted: return "не начато"
        case .inProgress: return "в работе"
        case .done: return "готово"
        case .accepted: return "принята"
        }
    }

    /// Состояние каждой комнаты объекта. Акт подписан владельцем — «принята»; что‑то идёт или сделано не всё —
    /// «в работе»; все дела закрыты — «готово»; дел нет — «не начато».
    static func all(plans: [FloorPlan], tasks: [ProjectTask], works: ObjectWorks? = nil) -> [UUID: RoomWorkState] {
        let rooms = RoomTasks.Rooms(plans)
        var total: [UUID: Int] = [:], done: [UUID: Int] = [:], going = Set<UUID>()
        func count(_ text: String, _ link: UUID?, isDone: Bool, isGoing: Bool) {
            for id in RoomTasks.rooms(text: text, link: link, in: rooms) {
                total[id, default: 0] += 1
                if isDone { done[id, default: 0] += 1 }
                if isGoing { going.insert(id) }
            }
        }
        for task in tasks { count(task.title + " " + task.notes, task.roomID, isDone: task.status == .done, isGoing: task.status == .inProgress) }
        for job in works?.schedule ?? [] where job.kind == .work {
            count(job.place + " " + job.title, nil, isDone: job.status == .done, isGoing: job.status == .inProgress)
        }
        var out: [UUID: RoomWorkState] = [:]
        for plan in plans {
            let id = plan.id, all = total[id] ?? 0, ready = done[id] ?? 0
            if works?.isAccepted(id) == true { out[id] = .accepted }
            else if going.contains(id) || (ready > 0 && ready < all) { out[id] = .inProgress }
            else { out[id] = all > 0 && ready == all ? .done : .notStarted }
        }
        return out
    }

    /// Порядок плиток на «Доме»: где идёт работа, потом остальные, готовые — в конце; внутри — недавние первыми.
    static func ordered(_ plans: [FloorPlan], states: [UUID: RoomWorkState]) -> [FloorPlan] {
        func rank(_ plan: FloorPlan) -> Int {
            switch states[plan.id] ?? .notStarted {
            case .inProgress: return 0
            case .notStarted: return 1
            case .done: return 2
            case .accepted: return 3
            }
        }
        return plans.sorted { a, b in
            let one = rank(a), two = rank(b)
            return one == two ? (a.editedAt ?? a.createdAt) > (b.editedAt ?? b.createdAt) : one < two
        }
    }
}

// MARK: - Дела комнаты

extension RoomTasks {
    /// Задачи комнаты — для её вкладки «Работы» и замечаний.
    static func tasks(of planID: UUID, plans: [FloorPlan], tasks: [ProjectTask]) -> [ProjectTask] {
        let rooms = Rooms(plans)
        return tasks.filter { belongs(text: $0.title + " " + $0.notes, link: $0.roomID, to: planID, in: rooms) }
    }
}

extension RoomTasks.Rooms {
    init(_ plans: [FloorPlan]) { self.init(plans.map { (id: $0.id, name: $0.name) }) }
}

// MARK: - Трубы и провода

/// «Снимите трубы и провода, пока стены открыты» — одной строкой, только на «Ремонте» и только пока такого фото нет:
/// закроют стены — узнать, где трубы, будет негде.
enum HiddenWorksHint {
    /// Русский ключ.
    static let text = "Снимите трубы и провода, пока стены открыты"

    /// Комнаты, где скрытые работы ещё не сняты. Фото «на весь объект» закрывает вопрос целиком.
    static func rooms(plans: [FloorPlan], photos: [ProjectPhoto], states: [UUID: RoomWorkState]) -> [UUID] {
        let hidden = photos.filter { $0.hidden == true }
        guard !hidden.contains(where: { $0.roomID == nil }) else { return [] }
        let ready = Set(hidden.compactMap(\.roomID))
        return plans.map(\.id).filter { id in
            let state = states[id] ?? .notStarted
            return !ready.contains(id) && state != .done && state != .accepted
        }
    }

    static func shows(path: MaketPath, plans: [FloorPlan], photos: [ProjectPhoto], states: [UUID: RoomWorkState]) -> Bool {
        path.current == .remont && !rooms(plans: plans, photos: photos, states: states).isEmpty
    }
}
