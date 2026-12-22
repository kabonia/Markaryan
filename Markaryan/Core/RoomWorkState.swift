import Foundation

// MARK: - Что с комнатой
// По делам, где комната названа, и по подписанному акту. Чем комнату обмерили — камерой, рулеткой или по фото плана —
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
        let names = RoomNames(plans)
        let texts = tasks.map { RoomTaskText($0) }
        let jobs = (works?.schedule ?? []).filter { $0.kind == .work }
        let jobTexts = jobs.map { RoomTaskText($0.place + " " + $0.title) }
        let accepted = Set((works?.acts ?? []).filter(\.acceptedByOwner).compactMap(\.roomID))
        var out: [UUID: RoomWorkState] = [:]
        for plan in plans {
            if accepted.contains(plan.id) { out[plan.id] = .accepted; continue }
            var total = 0, done = 0, going = false
            for (index, text) in texts.enumerated() where names.matches(plan, text) {
                total += 1
                if tasks[index].status == .done { done += 1 } else if tasks[index].status == .inProgress { going = true }
            }
            for (index, text) in jobTexts.enumerated() where names.matches(plan, text) {
                total += 1
                if jobs[index].status == .done { done += 1 } else if jobs[index].status == .inProgress { going = true }
            }
            out[plan.id] = going || (done > 0 && done < total) ? .inProgress : (total > 0 && done == total ? .done : .notStarted)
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

// MARK: - Комната в тексте дела

/// Дела с комнатой не связаны, поэтому комнату ищем по названию в тексте: «Плитка в ванной» → «Ванная»,
/// «Устранить: … (Кухня)» → «Кухня». Две «Спальни» — основа общая, тогда нужно полное имя: «спальня 2».
struct RoomNames {
    private let counts: [String: Int]

    init(_ plans: [FloorPlan]) {
        var counts: [String: Int] = [:]
        for plan in plans {
            let base = Self.firstWord(plan.name)
            if !base.isEmpty { counts[base, default: 0] += 1 }
        }
        self.counts = counts
    }

    func matches(_ plan: FloorPlan, _ text: RoomTaskText) -> Bool {
        let base = Self.firstWord(plan.name)
        if !base.isEmpty, counts[base] == 1 { return text.mentions(base) }
        let full = RoomTaskText.fold(plan.name).trimmingCharacters(in: .whitespacesAndNewlines)
        return full.count >= 3 && text.text.contains(full)
    }

    /// Задачи комнаты — для её вкладки «Работы» и замечаний.
    static func tasks(of planID: UUID, plans: [FloorPlan], tasks: [ProjectTask]) -> [ProjectTask] {
        guard let plan = plans.first(where: { $0.id == planID }) else { return [] }
        let names = RoomNames(plans)
        return tasks.filter { names.matches(plan, RoomTaskText($0)) }
    }

    /// Первое слово названия строчными: «Кухня‑столовая» → «кухня»; короче трёх букв («WC») — пусто.
    static func firstWord(_ name: String) -> String {
        let word = RoomTaskText.fold(name).split(whereSeparator: { !$0.isLetter }).first.map { String($0) } ?? ""
        return word.count >= 3 ? word : ""
    }
}

/// Текст дела для поиска комнаты: название и заметки строчными и по словам, «ё» и «е» — одна буква.
struct RoomTaskText {
    let text: String
    let words: [String]

    init(_ raw: String) {
        text = Self.fold(raw)
        words = text.split(whereSeparator: { !$0.isLetter }).map { String($0) }
    }

    init(_ task: ProjectTask) { self.init(task.title + " " + task.notes) }

    static func fold(_ raw: String) -> String { raw.lowercased().replacingOccurrences(of: "ё", with: "е") }

    /// Упомянута ли комната: слово начинается с основы названия («гостиная» → «гостин…», «кухня» → «кухн…»).
    /// Короткое название («зал», «холл») — только само слово или с одной буквой окончания: «залить» — не зал.
    func mentions(_ base: String) -> Bool {
        let count = base.count
        guard count > 4 else {
            return words.contains { $0 == base || ($0.count == count + 1 && $0.hasPrefix(base)) }
        }
        let stem = Self.stem(base)
        return words.contains { $0.hasPrefix(stem) }
    }

    /// Что в названии не меняется. У «кухни» и «гостиной» уходит окончание, а «гараж», «подвал» и «балкон» остаются целиком:
    /// по четырём буквам «Гарантия на окна» становилась делом гаража, «Подвести воду» — подвала. У «санузла» беглая «е».
    static func stem(_ base: String) -> String {
        guard base.count > 4, let last = base.last else { return base }
        if "аеиоуыэюяйь".contains(last) { return String(base.prefix(max(4, base.count - 2))) }
        return base.hasSuffix("ел") ? String(base.dropLast(2)) : base
    }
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
