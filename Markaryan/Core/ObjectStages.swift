import Foundation

// MARK: - Шесть этапов объекта: пройден сам, «Уже сделано» и «Не нужно»
//
// Обмер → Дизайн → Смета → Закупка → Ремонт → Приёмка. Раньше этап нельзя было ни отметить, ни пропустить: без дизайна
// в приложении объект навсегда оставался на втором этапе, а подписанный акт не закрывал «Приёмку». Теперь этап пройден,
// если это видно по данным объекта или так сказал человек, и отметку можно вернуть.
// «План стройки» (шесть старых вех с другими названиями) больше не показываем; уже отмеченные вехи засчитываем.
// Только Foundation: проверяется тестами (Tests/Works).

/// Этап объекта. Порядок и названия — те же, что у `MaketStage`: номер − 1 — его `rawValue`.
enum ObjectStage: String, Codable, CaseIterable, Identifiable {
    case measure, design, estimate, purchase, works, acceptance

    var id: String { rawValue }
    var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    var number: Int { index + 1 }

    init?(index: Int) {
        guard Self.allCases.indices.contains(index) else { return nil }
        self = Self.allCases[index]
    }

    /// Русский ключ.
    var title: String {
        switch self {
        case .measure: return "Обмер"
        case .design: return "Дизайн"
        case .estimate: return "Смета"
        case .purchase: return "Закупка"
        case .works: return "Ремонт"
        case .acceptance: return "Приёмка"
        }
    }

    /// Кнопка «этого не будет» (русский ключ); nil — этап не пропускают: ремонт и приёмка бывают у всех.
    var skipTitle: String? {
        switch self {
        case .measure: return "Обмер не нужен"
        case .design: return "Дизайн не нужен"
        case .estimate: return "Смета не нужна"
        case .purchase: return "Закупка не нужна"
        case .works, .acceptance: return nil
        }
    }

    /// Старая веха «Плана стройки», которая значит то же самое.
    var milestone: String? {
        switch self {
        case .measure, .design: return nil
        case .estimate: return "estimate"
        case .purchase: return "contract"
        case .works: return "work"
        case .acceptance: return "acceptance"
        }
    }
}

/// Отметка человека на этапе.
struct StageMark: Codable, Equatable, Identifiable {
    enum State: String, Codable { case done, skipped }

    var stage: ObjectStage
    var state: State
    var date: Date

    var id: String { stage.rawValue }

    init(stage: ObjectStage, state: State, date: Date = Date()) {
        self.stage = stage; self.state = state; self.date = date
    }

    // Этап или отметку из новой версии эта не поймёт — тогда запись пропускаем (см. `ObjectWorks.stages`).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stage = try c.decode(ObjectStage.self, forKey: .stage)
        state = try c.decode(State.self, forKey: .state)
        date = (try? c.decodeIfPresent(Date.self, forKey: .date)) ?? Date()
    }

    private enum CodingKeys: String, CodingKey { case stage, state, date }
}

/// Что видно по данным объекта.
struct StageFacts: Equatable {
    /// Комнаты; дом, снятый снаружи, — тоже обмер.
    var rooms = 0
    /// Комнат с дизайном; или картинка дизайна, сделанная по фото.
    var designs = 0
    /// Сумма сметы или смета, посчитанная по документам.
    var hasEstimate = false
    /// Список закупки: всего позиций и куплено (0 — списка нет или он ещё не прочитан).
    var toBuy = 0
    var bought = 0
    /// Списка закупки нет, но траты есть уже во всех статьях сметы: закупка позади. «Куплено 3 из 8» по статьям не
    /// пишем — это не покупки.
    var costsSpent = false
    /// Работы графика.
    var works = 0
    var worksDone = 0
    /// Задачи: по ним видна доля «Ремонта», пока графика нет. Сам этап они не закрывают: «позвонить мастеру» — не ремонт.
    var tasks = 0
    var tasksDone = 0
    /// Ремонт уже идёт: работа начата, есть отчёт за день или подпись под актом.
    var worksStarted = false
    /// Хозяин принял все комнаты или объект целиком.
    var accepted = false
    /// Отмеченные вехи старого «Плана стройки».
    var milestones: Set<String> = []
}

/// Путь объекта.
struct ObjectStagePath: Equatable {
    enum Status: Equatable {
        /// Пройден по данным объекта.
        case done
        /// Человек отметил «Уже сделано» — здесь или вехой старого «Плана стройки».
        case marked
        /// Человек отметил «Не нужно».
        case skipped
        /// Ремонт уже идёт, а этого этапа в приложении не было: он позади, хоть и не сделан здесь.
        case passed
        /// Сейчас.
        case now
        /// Впереди.
        case ahead

        var isBehind: Bool { self != .now && self != .ahead }
        /// Галочка: сделано, а не пропущено.
        var isDone: Bool { self == .done || self == .marked }
    }

    var facts: StageFacts
    var marks: [StageMark]

    init(facts: StageFacts, marks: [StageMark] = []) {
        self.facts = facts
        self.marks = marks
    }

    func mark(_ stage: ObjectStage) -> StageMark? { marks.last { $0.stage == stage } }

    /// Сделано по данным — без отметок человека.
    func isDoneByFacts(_ stage: ObjectStage) -> Bool {
        switch stage {
        case .measure: return facts.rooms > 0
        case .design: return facts.designs > 0
        case .estimate: return facts.hasEstimate
        case .purchase: return facts.toBuy > 0 ? facts.bought >= facts.toBuy : facts.costsSpent
        case .works: return facts.accepted || (facts.works > 0 && facts.worksDone >= facts.works)
        case .acceptance: return facts.accepted
        }
    }

    /// Отметил старой вехой «Плана стройки». Это слова человека, а не данные: такую отметку тоже можно вернуть.
    private func isTicked(_ stage: ObjectStage) -> Bool { stage.milestone.map(facts.milestones.contains) ?? false }

    private func isBehind(_ stage: ObjectStage) -> Bool {
        func passed(_ stage: ObjectStage) -> Bool { mark(stage) != nil || isTicked(stage) || isDoneByFacts(stage) }
        if passed(stage) || passed(.acceptance) { return true }
        // Ремонт идёт — обмер, дизайн, смету и закупку уже не ждём: раньше такой объект навсегда оставался «на дизайне».
        return stage.index < ObjectStage.works.index && (facts.worksStarted || passed(.works))
    }

    /// Первый этап, который ещё не позади; nil — пройдены все.
    var current: ObjectStage? { ObjectStage.allCases.first { !isBehind($0) } }

    func status(_ stage: ObjectStage) -> Status {
        if isDoneByFacts(stage) { return .done }
        switch mark(stage)?.state {
        case .done: return .marked
        case .skipped: return .skipped
        case nil: break
        }
        if isTicked(stage) { return .marked }
        if isBehind(stage) { return .passed }
        return stage == current ? .now : .ahead
    }

    /// Сколько этапов позади (для полосы и «Этап 3 из 6»).
    var passed: Int { ObjectStage.allCases.filter(isBehind).count }

    /// Доля текущего этапа 0…1 — только там, где её честно видно: закупка и ремонт.
    var share: Double {
        switch current {
        case .purchase: return facts.toBuy > 0 ? Double(facts.bought) / Double(facts.toBuy) : 0
        case .works:
            if facts.works > 0 { return Double(facts.worksDone) / Double(facts.works) }
            return facts.tasks > 0 ? Double(facts.tasksDone) / Double(facts.tasks) : 0
        default: return 0
        }
    }

    /// Заливка линейки пути 0…1.
    var progress: Double {
        guard current != nil else { return 1 }
        return min(1, (Double(passed) + share) / Double(ObjectStage.allCases.count))
    }

    /// «Этап 3 из 6 · Смета»; все позади — «Все этапы пройдены».
    var line: String {
        guard let current else { return "Все этапы пройдены".tr }
        return String(format: "Этап %lld из %lld · %@".tr, current.number, ObjectStage.allCases.count, current.title.tr)
    }

    /// Что предложить у этапа. «Уже сделано» — пока он не пройден сам; «Не нужно» — где это бывает; у будущего — «Мы уже
    /// здесь»; «Вернуть» — когда позади он только из‑за отметки человека.
    enum Offer: Equatable {
        case done, skip, here, undo

        /// Русский ключ.
        var title: String {
            switch self {
            case .done: return "Уже сделано"
            case .skip: return "Не нужно"
            case .here: return "Мы уже здесь"
            case .undo: return "Вернуть этап"
            }
        }
    }

    func offers(_ stage: ObjectStage) -> [Offer] {
        switch status(stage) {
        case .done: return []
        case .marked, .skipped: return [.undo]
        case .passed: return [.done]
        case .now: return stage.skipTitle == nil ? [.done] : [.done, .skip]
        case .ahead: return [.here]
        }
    }

    /// «Мы уже здесь»: чем отметить всё, что до этого этапа ещё не позади. Ремонт перед «Приёмкой» — сделан, остальное
    /// в приложении просто не вели.
    func marks(before stage: ObjectStage) -> [StageMark] {
        ObjectStage.allCases.filter { $0.index < stage.index && !isBehind($0) }.map { StageMark(stage: $0, state: $0 == .works ? .done : .skipped) }
    }

    /// Состояние этапа словами (русский ключ); nil — ничего не писать.
    func note(_ stage: ObjectStage) -> String? {
        switch status(stage) {
        case .done: return "готово"
        case .marked: return "отметили сами"
        case .skipped, .passed: return "этап пропущен"
        case .now: return "сейчас"
        case .ahead: return nil
        }
    }
}

extension ObjectWorks {
    /// Отметить этап или снять отметку (`state == nil`).
    mutating func markStage(_ stage: ObjectStage, _ state: StageMark.State?, at date: Date = Date()) {
        if let state {
            let mark = StageMark(stage: stage, state: state, date: date)
            if let index = stages.firstIndex(where: { $0.stage == stage }) {
                if stages[index].state != state { stages[index] = mark }
            } else {
                stages.append(mark)
            }
        } else {
            stages.removeAll { $0.stage == stage }
        }
    }

    /// Работы на объекте уже идут: это видно по графику, отчёту за день или подписи под актом.
    var isUnderway: Bool {
        schedule.contains { $0.kind == .work && $0.status != .waiting } || !reports.isEmpty || acts.contains(where: \.isSigned)
    }
}
