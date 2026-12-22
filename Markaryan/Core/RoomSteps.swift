import Foundation

// MARK: - Следующий шаг комнаты — одна функция на всё приложение
// Жёлтая кнопка внизу страницы комнаты, строка «дальше» на плитке комнаты и в сводке квартиры. Чистый Foundation
// (Tests/Room): факты о комнате собирает приложение (`AppStore.roomFacts`), решение — здесь.
// Строки — русские ключи каталога, `.tr` и цена — в экранах.

/// Что известно о комнате.
struct RoomFacts: Equatable {
    enum Act: Equatable { case missing, draft, signed }

    // Дизайн
    /// Сколько вариантов.
    var variants = 0
    /// В выбранном варианте есть мебель — можно рисовать картинки.
    var hasFurniture = false
    /// ИИ делает дизайн прямо сейчас: платную кнопку не показываем — второй раз не заплатят.
    var designing = false
    /// Рисуются картинки.
    var rendering = false
    var renders = RoomRenders()
    /// Сколько ракурсов у комнаты (для цены «до N кредитов»).
    var shots = 4
    /// Картинки можно сделать (сервер ИИ доступен).
    var canRender = true
    // Смета
    var estimate: FloorPlan.EstimateState = .missing
    // Работы
    var tasks = 0
    /// Начатые: в работе и готовые.
    var tasksStarted = 0
    var tasksDone = 0
    /// Замечания комнаты: все, ещё не принятые, не отправленные мастеру, исправленные мастером (ждут вас).
    var remarks = 0
    var remarksOpen = 0
    var remarksToSend = 0
    var remarksToCheck = 0
    var act: Act = .missing
    /// Снимков этой комнаты.
    var photos = 0

    /// Работы в комнате начались: дальше ведут они, а не дизайн со сметой.
    var worksStarted: Bool { tasks > 0 || remarks > 0 || act != .missing }
}

/// Следующий шаг комнаты.
enum RoomStep: Equatable {
    /// ИИ делает дизайн — подождать.
    case waitDesign
    case design
    case estimate
    /// Комнату или вариант поменяли после расчёта.
    case recount
    case addWork
    /// Работы записаны, но не начаты.
    case startWork
    /// Снимок: `before` — работы ещё не начаты, снимаем «до ремонта».
    case photo(before: Bool)
    /// Мастер исправил — проверить.
    case checkRemarks(Int)
    case sendRemarks(Int)
    /// Замечания у мастера.
    case openRemarks(Int)
    case accept
    case signAct
    /// Комната принята.
    case accepted

    /// Решение: пока работ нет — дизайн, потом смета, потом работы; пошли работы — сначала то, что ждёт человека.
    static func next(_ f: RoomFacts) -> RoomStep {
        guard f.worksStarted else {
            if f.designing { return .waitDesign }
            if f.variants == 0 { return .design }
            switch f.estimate {
            case .missing: return .estimate
            case .outdated: return .recount
            case .ready: return .addWork
            }
        }
        if f.remarksToCheck > 0 { return .checkRemarks(f.remarksToCheck) }
        if f.remarksToSend > 0 { return .sendRemarks(f.remarksToSend) }
        if f.tasksDone < f.tasks {
            // Снимок «до ремонта» потом не сделать — он раньше начала работ.
            if f.tasksStarted == 0 { return f.photos == 0 ? .photo(before: true) : .startWork }
            return .photo(before: false)
        }
        if f.remarksOpen > 0 { return .openRemarks(f.remarksOpen) }
        switch f.act {
        case .signed: return .accepted
        case .draft: return .signAct
        case .missing: return .accept
        }
    }

    /// Вкладки страницы комнаты.
    enum Tab: String, CaseIterable, Identifiable, Codable {
        case dims, design, estimate, works, photos

        var id: String { rawValue }

        var title: String {
            switch self {
            case .dims: return "Размеры"
            case .design: return "Дизайн"
            case .estimate: return "Смета"
            case .works: return "Работы"
            case .photos: return "Фото"
            }
        }
    }

    /// Где живёт этот шаг.
    var tab: Tab {
        switch self {
        case .waitDesign, .design: return .design
        case .estimate, .recount: return .estimate
        case .photo: return .photos
        case .addWork, .startWork, .checkRemarks, .sendRemarks, .openRemarks, .accept, .signAct, .accepted: return .works
        }
    }

    /// Надпись кнопки на первой вкладке — целой фразой: «Дальше: сделать дизайн».
    var button: String {
        switch self {
        case .waitDesign: return "Делаем дизайн…"
        case .design: return "Дальше: сделать дизайн"
        case .estimate: return "Дальше: посчитать смету"
        case .recount: return "Дальше: пересчитать смету"
        case .addWork: return "Дальше: добавить работы"
        case .startWork: return "Дальше: начать работы"
        case .photo(let before): return before ? "Дальше: снять комнату до ремонта" : "Дальше: снять фото работ"
        case .checkRemarks: return "Дальше: проверить исправленное"
        case .sendRemarks: return "Дальше: отправить замечания мастеру"
        case .openRemarks: return "Посмотреть замечания"
        case .accept: return "Дальше: принять работы"
        case .signAct: return "Дальше: подписать акт"
        case .accepted: return "Открыть акт приёмки"
        }
    }

    /// Строка на плитке комнаты: коротко, с маленькой буквы.
    var short: String {
        switch self {
        case .waitDesign: return "делаем дизайн"
        case .design: return "дальше: дизайн"
        case .estimate: return "дальше: смета"
        case .recount: return "смета устарела"
        case .addWork: return "дальше: работы"
        case .startWork: return "работы не начаты"
        case .photo(let before): return before ? "снимите «до ремонта»" : "идут работы"
        case .checkRemarks: return "проверьте исправленное"
        case .sendRemarks: return "есть замечания"
        case .openRemarks: return "мастер исправляет"
        case .accept: return "пора принимать"
        case .signAct: return "подпишите акт"
        case .accepted: return "принята"
        }
    }

    /// Стоит кредитов: цену показать прямо на кнопке.
    var isPaid: Bool { self == .design }

    /// Насколько срочно (меньше — важнее): из шагов всех комнат квартиры показываем самый важный.
    var urgency: Int {
        switch self {
        case .checkRemarks: return 0
        case .signAct: return 1
        case .accept: return 2
        case .sendRemarks: return 3
        case .design: return 4
        case .estimate, .recount: return 5
        case .addWork: return 6
        case .startWork: return 7
        case .photo: return 8
        case .openRemarks: return 9
        case .waitDesign: return 10
        case .accepted: return 11
        }
    }
}

// MARK: Жёлтая кнопка вкладки

/// Одна жёлтая кнопка внизу страницы комнаты: на «Размерах» — следующий шаг, на остальных вкладках — главное дело вкладки.
struct RoomButton: Equatable {
    enum Action: Equatable {
        /// Выбор стиля → новый дизайн.
        case makeDesign
        /// ИИ уже работает (дизайн или картинки): вместо кнопки — ход.
        case wait
        /// Нарисовать картинки: эти ракурсы (пусто — все).
        case makeRenders([Int])
        case addToEstimate
        /// «Сколько купить»: материалы комнаты.
        case materials
        case addWork
        /// Список работ комнаты: отметить, что начали.
        case startWork
        case photo
        case checkRemarks
        case sendRemarks
        case openRemarks
        /// Приёмка: шаг 1 «Проверьте».
        case startCheck
        /// Приёмка: шаг 2 «Подпишите акт».
        case signAct
        case openAct
    }

    /// Что стоит кредитов.
    enum Price: Equatable {
        case design
        /// Столько картинок, цена — «до N кредитов».
        case renders(Int)
    }

    let action: Action
    /// Русский ключ.
    let title: String
    var price: Price? = nil
    /// Подставить в «%lld» надписи; nil — подставлять нечего.
    var count: Int? = nil

    static func on(_ tab: RoomStep.Tab, _ facts: RoomFacts) -> RoomButton {
        switch tab {
        case .dims: return next(facts)
        case .design: return design(facts)
        case .estimate:
            switch facts.estimate {
            case .missing: return RoomButton(action: .addToEstimate, title: "Добавить в общую смету")
            case .outdated: return RoomButton(action: .addToEstimate, title: "Пересчитать общую смету")
            case .ready: return RoomButton(action: .materials, title: "Сколько купить")
            }
        case .works: return works(facts)
        case .photos: return RoomButton(action: .photo, title: "Снять фото")
        }
    }

    private static func next(_ facts: RoomFacts) -> RoomButton {
        let step = RoomStep.next(facts)
        let action: Action
        switch step {
        case .waitDesign: action = .wait
        case .design: action = .makeDesign
        case .estimate, .recount: action = .addToEstimate
        case .addWork: action = .addWork
        case .startWork: action = .startWork
        case .photo: action = .photo
        case .checkRemarks: action = .checkRemarks
        case .sendRemarks: action = .sendRemarks
        case .openRemarks: action = .openRemarks
        case .accept: action = .startCheck
        case .signAct: action = .signAct
        case .accepted: action = .openAct
        }
        return RoomButton(action: action, title: step.button, price: step.isPaid ? .design : nil)
    }

    /// Дизайн: нет вариантов — сделать; есть, но без картинок — нарисовать; часть не вышла — дорисовать; всё готово — ещё вариант.
    private static func design(_ facts: RoomFacts) -> RoomButton {
        if facts.designing { return RoomButton(action: .wait, title: "Делаем дизайн…") }
        if facts.variants == 0 { return RoomButton(action: .makeDesign, title: "Сделать дизайн", price: .design) }
        if facts.rendering { return RoomButton(action: .wait, title: "Делаем рендеры…") }
        let another = RoomButton(action: .makeDesign, title: "Сделать новый вариант", price: .design)
        guard facts.canRender, facts.hasFurniture, facts.shots > 0 else { return another }
        let renders = facts.renders
        func all(_ title: String) -> RoomButton {
            RoomButton(action: .makeRenders([]), title: title, price: .renders(facts.shots), count: facts.shots)
        }
        if renders.hasPictures && renders.outdated { return all("Обновить рендеры: %lld") }
        if renders.isPartial {
            return RoomButton(action: .makeRenders(renders.missing), title: "Дорисовать недостающие: %lld", price: .renders(renders.missing.count),
                              count: renders.missing.count)
        }
        if renders.ready == 0 { return all(renders.exact > 0 ? "Сделать ещё раз: %lld" : "Сделать рендеры: %lld") }
        return another
    }

    private static func works(_ facts: RoomFacts) -> RoomButton {
        if facts.remarksToCheck > 0 { return RoomButton(action: .checkRemarks, title: "Проверить исправленное: %lld", count: facts.remarksToCheck) }
        if facts.act == .draft { return RoomButton(action: .signAct, title: "Подписать акт") }
        if facts.act == .signed && facts.remarksOpen == 0 && facts.tasksDone == facts.tasks { return RoomButton(action: .openAct, title: "Открыть акт приёмки") }
        if !facts.worksStarted { return RoomButton(action: .addWork, title: "Добавить работу") }
        return RoomButton(action: .startCheck, title: "Начать проверку")
    }
}

// MARK: Задачи комнаты

/// Какие задачи — про эту комнату: привязанные к ней и, у старых задач без привязки, те, где комната названа словами
/// («Плитка в ванной» → «Ванная»). Две «Спальни» — ищем полное название («спальня 2»).
enum RoomTasks {
    /// Имена комнат объекта в порядке создания — по ним видно, что «спальня» одна.
    struct Rooms {
        let names: [UUID: String]
        private let counts: [String: Int]

        init(_ rooms: [(id: UUID, name: String)]) {
            names = Dictionary(rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            var counts: [String: Int] = [:]
            for room in rooms {
                let base = RoomTasks.firstWord(room.name)
                if !base.isEmpty { counts[base, default: 0] += 1 }
            }
            self.counts = counts
        }

        fileprivate func isUnique(_ base: String) -> Bool { !base.isEmpty && counts[base] == 1 }
    }

    /// `text` — название и заметки задачи, `link` — комната, к которой её привязали.
    static func belongs(text: String, link: UUID?, to room: UUID, in rooms: Rooms) -> Bool {
        guard let name = rooms.names[room] else { return false }
        // Привязана к другой комнате этого объекта — слова не важны; комнату удалили — снова ищем по словам.
        if let link, rooms.names[link] != nil { return link == room }
        let lower = text.lowercased()
        let base = firstWord(name)
        if rooms.isUnique(base) { return mentions(lower, base) }
        let full = clean(name)
        guard full.count >= 3, lower.contains(full) else { return false }
        // «Обои, спальня 2» — про «Спальню 2», а не заодно и про «Спальню».
        return !rooms.names.values.contains { other in
            let longer = clean(other)
            return longer.count > full.count && longer.contains(full) && lower.contains(longer)
        }
    }

    private static func clean(_ name: String) -> String { name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Первое слово названия строчными: «Кухня‑столовая» → «кухня»; короче трёх букв («WC») — пусто.
    static func firstWord(_ name: String) -> String {
        let word = name.lowercased().split(whereSeparator: { !$0.isLetter }).first.map { String($0) } ?? ""
        return word.count >= 3 ? word : ""
    }

    /// Упомянута ли комната: слово начинается с основы («кухня» → «кухн…»). Короткое название («зал», «холл») — само
    /// слово или с одной буквой окончания: «залить» — не зал.
    static func mentions(_ text: String, _ base: String) -> Bool {
        let words = text.split(whereSeparator: { !$0.isLetter })
        let count = base.count
        guard count > 4 else { return words.contains { $0 == base || ($0.count == count + 1 && $0.hasPrefix(base)) } }
        let stem = String(base.prefix(max(4, count - 2)))
        return words.contains { $0.hasPrefix(stem) }
    }
}
