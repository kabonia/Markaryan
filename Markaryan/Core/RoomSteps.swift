import Foundation

// MARK: - Следующий шаг комнаты — одна функция на всё приложение
// Жёлтая кнопка внизу страницы комнаты, строка «дальше» на плитке комнаты и в сводке квартиры. Чистый Foundation
// (Tests/Room): факты о комнате собирает приложение (`AppStore.roomFacts`), решение — здесь.
// Строки — русские ключи каталога, `.tr` и цена — в экранах.

/// Что известно о комнате.
struct RoomFacts: Equatable {
    /// Акт приёмки. `partly` — подписал один из двоих; пустой черновик, который приложение завело само, — это ещё не акт.
    enum Act: Equatable { case missing, partly, signed }

    // Дизайн
    /// Сколько вариантов.
    var variants = 0
    /// Человек отметил у этапа «Дизайн»: уже сделан или не нужен — сами его не предлагаем.
    var skipsDesign = false
    /// То же про этап «Смета»: не нужна или ремонт уже дальше.
    var skipsEstimate = false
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
    /// Смета объекта уже посчитана. Комнаты складываются в неё сами, поэтому у комнаты своей отметки нет.
    var hasEstimate = false
    // Работы
    /// Дела комнаты: её задачи и работы графика.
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

    /// Работы в комнате начались: дальше ведут они, а не дизайн со сметой. Записанные, но не начатые дела («заказать
    /// кухню») дизайну не мешают.
    var worksStarted: Bool { tasksStarted > 0 || remarks > 0 || act != .missing }

    /// Путь комнаты на линейке, 0…1, шесть делений: размеры, дизайн, смета, работы — два, приёмка.
    var progress: Double {
        if act == .signed { return 1 }
        // Работы идут — размеры, дизайн и смета позади, даже если их делали не здесь.
        let before: Double = worksStarted ? 3 : 1 + (variants > 0 || skipsDesign ? 1 : 0) + (hasEstimate || skipsEstimate ? 1 : 0)
        let share = tasks > 0 ? Double(tasksDone) / Double(tasks) : 0
        return min(before + share * 2, 5) / 6
    }
}

/// Следующий шаг комнаты.
enum RoomStep: Equatable {
    /// ИИ делает дизайн — подождать.
    case waitDesign
    case design
    /// Посчитать смету объекта: комната в ней — одна из строк.
    case estimate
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
            if f.variants == 0, !f.skipsDesign { return .design }
            if !f.hasEstimate, !f.skipsEstimate { return .estimate }
            if f.tasks == 0 { return .addWork }
            // Снимок «до ремонта» потом не сделать — он раньше начала работ.
            return f.photos == 0 ? .photo(before: true) : .startWork
        }
        if f.remarksToCheck > 0 { return .checkRemarks(f.remarksToCheck) }
        if f.remarksToSend > 0 { return .sendRemarks(f.remarksToSend) }
        // Один уже подписал — вторая подпись важнее неотмеченных задач.
        if f.act == .partly { return .signAct }
        if f.tasksDone < f.tasks { return f.tasksStarted == 0 ? .startWork : .photo(before: false) }
        if f.remarksOpen > 0 { return .openRemarks(f.remarksOpen) }
        return f.act == .signed ? .accepted : .accept
    }

    /// Вкладки страницы комнаты — одно перечисление на приложение (`RoomTab`, AppPlaces.swift).
    typealias Tab = RoomTab

    /// Где живёт этот шаг.
    var tab: Tab {
        switch self {
        case .waitDesign, .design: return .design
        case .estimate: return .estimate
        case .photo: return .photos
        case .addWork, .startWork, .checkRemarks, .sendRemarks, .openRemarks, .accept, .signAct, .accepted: return .works
        }
    }

    /// Куда ведёт этот шаг: смета у объекта одна, остальное живёт в комнате.
    func place(_ room: UUID) -> AppPlace { self == .estimate ? .estimate : .room(room, tab) }

    /// Надпись кнопки на первой вкладке — целой фразой: «Дальше: сделать дизайн».
    var button: String {
        switch self {
        case .waitDesign: return "Делаем дизайн…"
        case .design: return "Дальше: сделать дизайн"
        case .estimate: return "Дальше: посчитать смету"
        case .addWork: return "Дальше: добавить работы"
        case .startWork: return "Дальше: начать работы"
        case .photo(let before): return before ? "Дальше: снять фото до ремонта" : "Дальше: снять фото работ"
        case .checkRemarks: return "Дальше: проверить исправленное"
        case .sendRemarks: return "Дальше: отправить замечания мастеру"
        case .openRemarks: return "Посмотреть замечания"
        case .accept: return "Дальше: принять работы"
        case .signAct: return "Дальше: подписать акт"
        case .accepted: return "Открыть акт приёмки"
        }
    }

    /// Что с комнатой сейчас — крупно на её странице.
    var state: String {
        switch self {
        case .waitDesign: return "Делаем дизайн"
        case .design: return "Комната снята"
        case .estimate: return "Дизайн готов"
        case .addWork: return "Смета посчитана"
        case .startWork: return "Можно начинать"
        case .photo(let before): return before ? "Скоро ремонт" : "Идут работы"
        case .checkRemarks: return "Мастер исправил"
        case .sendRemarks: return "Есть замечания"
        case .openRemarks: return "Мастер исправляет"
        case .accept: return "Работы сделаны"
        case .signAct: return "Осталось подписать"
        case .accepted: return "Комната готова"
        }
    }

    /// То же по фактам: пропущенный этап готовым не называем.
    static func state(_ f: RoomFacts) -> String {
        let step = next(f)
        guard step == .estimate || step == .addWork else { return step.state }
        if step == .addWork, f.hasEstimate { return step.state }
        return f.variants == 0 ? "Комната снята" : "Дизайн готов"
    }

    /// То же дело, что `button`, но коротко: рядом уже сказано, что с комнатой.
    var deal: String {
        switch self {
        case .waitDesign: return "Делаем дизайн…"
        case .design: return "Сделать дизайн"
        case .estimate: return "Посчитать смету"
        case .addWork: return "Добавить работы"
        case .startWork: return "Начать работы"
        case .photo(let before): return before ? "Снять фото до ремонта" : "Снять комнату сегодня"
        case .checkRemarks: return "Проверить исправленное"
        case .sendRemarks: return "Отправить замечания"
        case .openRemarks: return "Посмотреть замечания"
        case .accept: return "Принять работы"
        case .signAct: return "Подписать акт"
        case .accepted: return "Открыть акт приёмки"
        }
    }

    /// Строка на плитке комнаты: коротко, с маленькой буквы.
    var short: String {
        switch self {
        case .waitDesign: return "делаем дизайн"
        case .design: return "дальше: дизайн"
        case .estimate: return "дальше: смета"
        case .addWork: return "дальше: работы"
        case .startWork: return "работы не начаты"
        case .photo(let before): return before ? "дальше: фото до ремонта" : "идут работы"
        case .checkRemarks: return "проверьте исправленное"
        case .sendRemarks: return "есть замечания"
        case .openRemarks: return "мастер исправляет"
        case .accept: return "пора принимать"
        case .signAct: return "подпишите акт"
        case .accepted: return "принята"
        }
    }

    /// Под названием состояния на странице комнаты: то, чего оно ещё не сказало.
    var hint: String {
        switch self {
        case .sendRemarks: return "мастер их ещё не видел"
        case .openRemarks: return "посмотрите, что осталось"
        case .photo(before: false): return "снимите, что сделано"
        case .accepted: return "акт подписан"
        default: return short
        }
    }

    /// В «Объектах» рядом с именем комнаты: что осталось. Русский ключ.
    var left: String {
        switch self {
        case .waitDesign: return "делаем дизайн"
        case .design: return "осталось выбрать стиль"
        case .estimate: return "осталось узнать цену"
        case .addWork: return "осталось записать работы"
        case .startWork: return "работы не начаты"
        case .photo(let before): return before ? "осталось снять фото до ремонта" : "идут работы"
        case .checkRemarks: return "мастер исправил, проверьте"
        case .sendRemarks: return "замечания ещё не у мастера"
        case .openRemarks: return "мастер исправляет"
        case .accept: return "работы сделаны"
        case .signAct: return "осталось подписать акт"
        case .accepted: return "ремонт принят"
        }
    }

    /// Там же справа жёлтым — одно дело, одним‑двумя словами. Русский ключ.
    var action: String {
        switch self {
        case .waitDesign, .openRemarks, .accepted: return "Открыть"
        case .design: return "Выбрать"
        case .estimate: return "Посчитать"
        case .addWork: return "Добавить"
        case .startWork: return "Начать"
        case .photo: return "Снять фото"
        case .checkRemarks: return "Проверить"
        case .sendRemarks: return "Отправить"
        case .accept: return "Принять"
        case .signAct: return "Подписать"
        }
    }

    var isFinished: Bool { self == .accepted }

    /// С этой комнаты продолжают: у неё есть своё дело. «Записать работы» — дело всего объекта: закупка и график.
    var leads: Bool { !isFinished && self != .addWork }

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
        case .estimate: return 5
        case .addWork: return 6
        case .startWork: return 7
        case .photo: return 8
        case .openRemarks: return 9
        case .waitDesign: return 10
        case .accepted: return 11
        }
    }
}

extension RoomTab {
    /// Русский ключ.
    var title: String {
        switch self {
        case .dims: return "Размеры"
        case .design: return "Дизайн"
        case .estimate: return "Смета"
        case .works: return "Работы"
        case .photos: return "Фото"
        }
    }

    var symbol: String {
        switch self {
        case .dims: return "arrow.left.and.right"
        case .design: return "sofa"
        case .estimate: return "banknote"
        case .works: return "checklist"
        case .photos: return "photo.on.rectangle"
        }
    }
}

// MARK: Кнопки вкладки

/// Кнопки внизу страницы комнаты. Жёлтая одна (`on`): на «Размерах» — следующий шаг, на остальных вкладках — главное дело
/// вкладки. Второе дело (`second`) — белая; платное повторение («ещё вариант», «обновить рендеры») — всегда белая.
struct RoomButton: Equatable {
    enum Action: Equatable {
        /// Выбор стиля → новый дизайн.
        case makeDesign
        /// ИИ уже работает (дизайн или картинки): вместо кнопки — ход.
        case wait
        /// Нарисовать картинки: эти ракурсы (пусто — все).
        case makeRenders([Int])
        /// Комната в 3D‑студии.
        case open3D
        /// «Смета» объекта: посчитать её.
        case openEstimate
        /// «Сколько купить»: материалы комнаты.
        case materials
        case addWork
        /// Список работ комнаты: отметить, что начали.
        case startWork
        case photo
        /// Добавить снимки из галереи.
        case gallery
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
        case .design: return design(facts).first
        case .estimate: return RoomButton(action: .materials, title: "Сколько купить")
        case .works: return works(facts)
        case .photos: return RoomButton(action: .photo, title: "Снять фото")
        }
    }

    /// Белая кнопка рядом с жёлтой; nil — второго дела на вкладке нет.
    static func second(_ tab: RoomStep.Tab, _ facts: RoomFacts) -> RoomButton? {
        switch tab {
        case .design: return design(facts).second
        case .photos: return RoomButton(action: .gallery, title: "Из галереи")
        case .dims, .estimate, .works: return nil
        }
    }

    /// Жёлтая кнопка на самой комнате: следующее дело коротко.
    static func hub(_ facts: RoomFacts) -> RoomButton {
        let next = next(facts)
        return RoomButton(action: next.action, title: RoomStep.next(facts).deal, price: next.price)
    }

    private static func next(_ facts: RoomFacts) -> RoomButton {
        let step = RoomStep.next(facts)
        let action: Action
        switch step {
        case .waitDesign: action = .wait
        case .design: action = .makeDesign
        case .estimate: action = .openEstimate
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

    /// Дизайн: нет вариантов — сделать; есть, но без рендеров — нарисовать; каких‑то нет — дорисовать. Рендеры есть или
    /// сделать их нельзя — открыть в 3D, а переделать за кредиты — белой.
    private static func design(_ facts: RoomFacts) -> (first: RoomButton, second: RoomButton?) {
        if facts.designing { return (RoomButton(action: .wait, title: "Делаем дизайн…"), nil) }
        if facts.variants == 0 { return (RoomButton(action: .makeDesign, title: "Сделать дизайн", price: .design), nil) }
        if facts.rendering { return (RoomButton(action: .wait, title: "Делаем рендеры…"), nil) }
        let open = RoomButton(action: .open3D, title: "Открыть в 3D")
        let another = RoomButton(action: .makeDesign, title: "Сделать новый вариант", price: .design)
        guard facts.canRender, facts.hasFurniture, facts.shots > 0 else { return (open, another) }
        let renders = facts.renders
        func draw(_ title: String, _ shots: [Int] = []) -> RoomButton {
            let count = shots.isEmpty ? facts.shots : shots.count
            return RoomButton(action: .makeRenders(shots), title: title, price: .renders(count), count: count)
        }
        // Рендеры уже делали, но файлы не здесь (они у соавтора) — ещё раз платить не зовём, но даём.
        if renders.elsewhere { return (open, draw("Сделать рендеры: %lld")) }
        if !renders.hasPictures { return (draw("Сделать рендеры: %lld"), another) }
        if renders.outdated { return (open, draw("Обновить рендеры: %lld")) }
        if renders.isPartial { return (draw("Дорисовать недостающие: %lld", renders.missing), another) }
        // Вместо рендера стоит точный вид из 3D: ИИ нарисовал неточно, кредиты за кадр вернулись. Попробовать ещё можно, но
        // это не «следующий шаг»: иначе жёлтая кнопка просила бы одно и то же без конца.
        if renders.ready == 0 || !renders.missing.isEmpty { return (open, draw("Сделать ещё раз: %lld", renders.missing)) }
        return (open, another)
    }

    /// Работы: сначала то, что ждёт человека (как в следующем шаге), иначе — проверка; проверять ещё нечего — добавить работу.
    private static func works(_ facts: RoomFacts) -> RoomButton {
        guard facts.worksStarted else { return RoomButton(action: .addWork, title: "Добавить работу") }
        switch RoomStep.next(facts) {
        case .checkRemarks(let count): return RoomButton(action: .checkRemarks, title: "Проверить исправленное: %lld", count: count)
        case .sendRemarks(let count): return RoomButton(action: .sendRemarks, title: "Отправить замечания мастеру: %lld", count: count)
        case .signAct: return RoomButton(action: .signAct, title: "Подписать акт")
        case .accepted: return RoomButton(action: .openAct, title: "Открыть акт приёмки")
        default: return RoomButton(action: .startCheck, title: "Начать проверку")
        }
    }
}

// MARK: Задачи комнаты

/// Какие дела — про эту комнату: привязанные к ней и, если привязки нет (старые задачи, работы графика), те, где комната
/// названа словами в любом падеже: «Плитка в ванной» → «Ванная», «Обои в спальне 2» → «Спальня 2».
enum RoomTasks {
    /// Комнаты объекта: имена — словами, чтобы не разбирать их заново для каждой задачи.
    struct Rooms {
        private struct Room {
            let id: UUID
            let words: [String]
            /// Комнату узнать по первому слову: у «Кухни‑столовой» это «кухня». Не годится, если так начинается ещё одна
            /// комната или слово ни о чём не говорит («Большая спальня»), — тогда нужно название целиком.
            let byFirst: Bool
            /// Иероглифы между словами не разделяют — ищем название целиком.
            let whole: String?
        }

        private let list: [Room]
        private let ids: Set<UUID>

        init(_ rooms: [(id: UUID, name: String)]) {
            let named = rooms.map { (id: $0.id, name: $0.name, words: RoomTasks.words($0.name)) }
            var counts: [String: Int] = [:]
            for room in named { if let first = room.words.first { counts[first, default: 0] += 1 } }
            list = named.map { room in
                let name = RoomTasks.fold(room.name).trimmingCharacters(in: .whitespacesAndNewlines)
                let ideographic = name.unicodeScalars.contains { $0.properties.isIdeographic }
                let byFirst = room.words.first.map { counts[$0] == 1 && $0.first?.isLetter == true && !RoomTasks.vague.contains(RoomTasks.stem($0)) } ?? false
                return Room(id: room.id, words: room.words, byFirst: byFirst, whole: ideographic ? name : nil)
            }
            ids = Set(rooms.map(\.id))
        }

        var all: Set<UUID> { ids }
        func contains(_ id: UUID) -> Bool { ids.contains(id) }

        /// Комнаты, названные в тексте. «Спальня 2» — это не заодно и «Спальня»: слова, занятые более длинным названием
        /// другой комнаты, второй раз не считаются.
        func named(in text: String) -> Set<UUID> {
            let words = RoomTasks.words(text, stops: true), folded = RoomTasks.fold(text)
            var full: [(id: UUID, range: Range<Int>)] = []
            for room in list where !room.words.isEmpty && room.words.count <= words.count {
                for start in 0...(words.count - room.words.count)
                where room.words.indices.allSatisfy({ RoomTasks.isForm(words[start + $0], of: room.words[$0]) }) {
                    full.append((room.id, start..<(start + room.words.count)))
                }
            }
            var found = Set<UUID>()
            for room in list {
                if let whole = room.whole, folded.contains(whole) { found.insert(room.id); continue }
                var places = full.filter { $0.id == room.id }.map(\.range)
                if room.byFirst, let first = room.words.first {
                    places += words.indices.filter { RoomTasks.isForm(words[$0], of: first) }.map { $0..<($0 + 1) }
                }
                let own = places.contains { place in
                    !full.contains { $0.id != room.id && $0.range.count > place.count && $0.range.lowerBound <= place.lowerBound && $0.range.upperBound >= place.upperBound }
                }
                if own { found.insert(room.id) }
            }
            return found
        }
    }

    /// Комнаты, про которые дело: `text` — название и заметки, `link` — комната, к которой его привязали. Привязано к
    /// комнате этого объекта — слова не важны; комнату удалили — снова ищем по словам.
    static func rooms(text: String, link: UUID?, in rooms: Rooms) -> Set<UUID> {
        if let link, rooms.contains(link) { return [link] }
        return rooms.named(in: text)
    }

    /// Про эту ли комнату дело.
    static func belongs(text: String, link: UUID?, to room: UUID, in rooms: Rooms) -> Bool {
        Self.rooms(text: text, link: link, in: rooms).contains(room)
    }

    static func fold(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "ё", with: "е") }

    /// Слова и числа строчными. Одиночные буквы («с/у») словами не считаем: предлогов вокруг слишком много. `stops` — на
    /// месте знаков препинания пустое слово: «Обои в спальне: 2 рулона» — не про «Спальню 2».
    static func words(_ text: String, stops: Bool = false) -> [String] {
        let parts = stops ? fold(text).split { ":;.,()—\n".contains($0) }.map { String($0) } : [fold(text)]
        return Array(parts.map { part in
            part.split { !$0.isLetter && !$0.isNumber }.map { String($0) }.filter { $0.count > 1 || $0.first?.isNumber == true }
        }.joined(separator: [""]))
    }

    /// Тот же ли это слово в другом падеже: «кухне» — «кухня», «санузле» — «санузел». «Залить» — не «зал», «кабина» — не
    /// «кабинет»; номера — только точно.
    static func isForm(_ word: String, of base: String) -> Bool {
        if word == base { return true }
        guard base.count > 2, base.first?.isLetter == true else { return false }
        guard base.count > 4 else { return word.count == base.count + 1 && word.hasPrefix(base) }
        return word.hasPrefix(stem(base))
    }

    /// Основа: без окончания «‑ая», «‑ое», «‑ий», без последней гласной, у «санузел» — без беглой «е».
    fileprivate static func stem(_ word: String) -> String {
        for ending in ["ая", "яя", "ое", "ее", "ый", "ий", "ой", "ел"] where word.hasSuffix(ending) { return String(word.dropLast(2)) }
        guard let last = word.last, "аеиоуыьэюяй".contains(last) || "aeiou".contains(last) else { return word }
        return String(word.dropLast())
    }

    /// По этим словам комнату не узнать: «большие окна», «позвонить мастеру» — не про «Большую спальню» и «Мастер‑спальню».
    fileprivate static let vague: Set<String> = [
        "больш", "мал", "маленьк", "главн", "верхн", "нижн", "перв", "втор", "треть", "нов", "стар", "общ", "дальн", "ближн", "лев", "прав",
        "мастер", "комнат", "помещени", "этаж", "big", "small", "main", "master", "first", "second", "new", "old", "room",
    ]
}
