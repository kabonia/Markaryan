import Foundation

// Тип объекта: квартира, дом или помещение (офис, магазин, кафе в здании). От него зависит, что показывать:
// у дома — участок, фасад, кровля и улица; у квартиры и помещения — вид из окна с этажа, без участка.
// Не путать с `Apartment` — это группа комнат одного скана (она есть и у дома).
// Только Foundation: тип, распознавание и снимок для 3D/рендера собираются тестами на Linux.

enum ProjectKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case apartment
    case house
    case premises

    var id: String { rawValue }

    /// Неизвестное значение (из будущей версии) не ломает чтение объекта.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ProjectKind(rawValue: raw) ?? .house
    }

    /// Участок, фасад, кровля, улица в прогулке — только у дома.
    var hasExterior: Bool { self == .house }
    /// Внутри здания: вид из окна, этаж.
    var inBuilding: Bool { !hasExterior }

    var title: String {
        switch self {
        case .apartment: "Квартира"
        case .house: "Дом"
        case .premises: "Помещение"
        }
    }
    /// «Весь дом» в студии и прогулке.
    var wholeTitle: String {
        switch self {
        case .apartment: "Вся квартира"
        case .house: "Весь дом"
        case .premises: "Всё помещение"
        }
    }
    /// Строка под плиткой в листе «Новый объект».
    var pickerSubtitle: String {
        switch self {
        case .apartment: "Ремонт, вид из окна"
        case .house: "Стройка, фасад, участок"
        case .premises: "Офис, магазин, кафе"
        }
    }
    var symbol: String {
        switch self {
        case .apartment: "building.2"
        case .house: "house"
        case .premises: "storefront"
        }
    }
    var symbolFill: String {
        switch self {
        case .apartment: "building.2.fill"
        case .house: "house.fill"
        case .premises: "storefront.fill"
        }
    }
    /// Для промптов рендера.
    var english: String {
        switch self {
        case .apartment: "an apartment"
        case .house: "a private house"
        case .premises: "commercial premises"
        }
    }
    /// «Смета квартиры» / «Смета дома» на пути объекта.
    var estimateTitle: String {
        switch self {
        case .apartment: "Смета квартиры"
        case .house: "Смета дома"
        case .premises: "Смета помещения"
        }
    }

    /// Имя группы комнат одного скана: «Квартира 2», «Дом» / «Этаж 2», «Помещение 1».
    func groupName(_ number: Int, levels: Int = 1) -> String {
        switch self {
        case .apartment: "Квартира \(number)"
        case .premises: "Помещение \(number)"
        case .house: levels > 1 ? "Этаж \(number)" : (number <= 1 ? "Дом" : "Дом \(number)")
        }
    }

    /// Этапы в паспорте объекта.
    var stages: [String] {
        switch self {
        case .house: ["Планирование", "Подготовка", "Фундамент", "Коробка", "Кровля", "Отделка", "Сдан"]
        case .apartment, .premises: ["Планирование", "Демонтаж", "Черновые работы", "Инженерия", "Чистовая отделка", "Мебель и техника", "Сдан"]
        }
    }
    /// Этапы, и текущий этап объекта, даже если его нет в списке (сменили тип).
    func stages(keeping current: String) -> [String] {
        let list = stages
        let clean = current.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty || list.contains(clean) ? list : [clean] + list
    }

    /// Статьи бюджета по умолчанию (новый объект или бюджет без сумм).
    var budgetTitles: [String] {
        switch self {
        case .house: ["Подготовка", "Фундамент", "Коробка", "Кровля", "Инженерия", "Фасад", "Отделка", "Доставка и техника"]
        case .apartment: ["Демонтаж", "Черновые работы", "Электрика", "Сантехника", "Отделка", "Двери и окна", "Мебель и техника", "Доставка и вывоз мусора"]
        case .premises: ["Демонтаж", "Черновые работы", "Электрика и слаботочка", "Вентиляция и кондиционирование", "Сантехника", "Отделка", "Вывеска и оборудование", "Доставка и вывоз мусора"]
        }
    }

    /// Статьи — нетронутый список другого типа: выбрали «Квартира», а в бюджете ещё «Фундамент» и «Кровля».
    func replaces(_ titles: [String]) -> Bool { titles != budgetTitles && Self.allCases.contains { $0.budgetTitles == titles } }

    /// Веха «site»: у дома — выезд на участок, у квартиры — замер и правила УК.
    var siteMilestone: (title: String, subtitle: String) {
        switch self {
        case .house: ("Выезд на объект", "Уточнить участок и состав работ")
        case .apartment: ("Замер и согласования", "Уточнить состав работ, правила УК и время для шумных работ")
        case .premises: ("Замер и согласования", "Уточнить состав работ, требования арендодателя и пожарные нормы")
        }
    }

    /// Тост, когда тип распознался заново.
    var changeNotice: String {
        switch self {
        case .apartment: "Похоже, это квартира — в прогулке вид из окна"
        case .house: "Похоже, это дом — показываем участок и фасад"
        case .premises: "Похоже, это помещение — в прогулке вид из окна"
        }
    }

    /// Пустое состояние героя объекта.
    var emptyHint: String {
        switch self {
        case .apartment: "Отсканируйте комнаты — появится 3D‑модель квартиры и вид из окна"
        case .house: "Отсканируйте комнаты или дом снаружи — появится 3D‑модель дома"
        case .premises: "Отсканируйте помещение — появится 3D‑модель и вид из окна"
        }
    }
}

// MARK: - Чек‑листы контроля по типу объекта

/// Пункт «Чек‑листов контроля»: `key` хранится в отметках объекта (`checklistDone`), `title` — русский ключ каталога.
struct ControlChecklistItem: Hashable, Sendable {
    let key: String
    let title: String
    /// Пункт про шумные работы: под ним — «проверьте правила вашего региона» (и часы для Москвы).
    var isNoiseRule: Bool { key == "apt-noise" }
}

struct ControlChecklistGroup: Hashable, Sendable {
    let title: String
    let items: [ControlChecklistItem]
}

extension ProjectKind {
    /// Пункты по типу: у дома — прежние (ключи те же, старые отметки остаются), у квартиры и помещения —
    /// согласования, УК и соседи вместо участка, фундамента и бетона. Общие пункты держат прежние ключи.
    var checklist: [ControlChecklistGroup] {
        func item(_ key: String, _ title: String) -> ControlChecklistItem { ControlChecklistItem(key: key, title: title) }
        let acceptance = ControlChecklistGroup(title: "Перед приёмкой", items: [
            item("finish-1", "Проверить геометрию, уровни и вертикали"),
            item("finish-2", "Протестировать электрику, воду и канализацию"),
            item("finish-3", "Собрать исполнительную и гарантийную документацию")
        ])
        switch self {
        case .house:
            return [
                ControlChecklistGroup(title: "Перед стартом", items: [
                    item("start-1", "Уточнить границы участка и разрешённое использование"),
                    item("start-2", "Согласовать смету, договор и график оплаты"),
                    item("start-3", "Проверить подъезд, место для материалов и техники"),
                    item("start-4", "Сделать геологию или хотя бы шурф под фундамент"),
                    item("start-5", "Решить вопрос временного электричества и воды")
                ]),
                ControlChecklistGroup(title: "Во время работ", items: [
                    item("work-1", "Фиксировать скрытые работы на фото до закрытия"),
                    item("work-2", "Сверять этап с проектом и сметой"),
                    item("work-3", "Проверять паспорта на бетон и арматуру"),
                    item("work-4", "Подписывать акты по каждому этапу"),
                    item("work-5", "Вести бюджет: план, факт и остаток")
                ]),
                acceptance
            ]
        case .apartment, .premises:
            return [
                ControlChecklistGroup(title: "Перед стартом", items: [
                    item("apt-replan", "Согласовать перепланировку до начала работ"),
                    item("start-2", "Согласовать смету, договор и график оплаты"),
                    item("apt-notify", "Уведомить УК и соседей о ремонте"),
                    item("apt-noise", "Шумные работы — только в разрешённые часы"),
                    item("apt-risers", "Перекрытие стояков — по заявке в УК")
                ]),
                ControlChecklistGroup(title: "Во время работ", items: [
                    item("apt-lift", "Защитить лифт и места общего пользования"),
                    item("work-1", "Фиксировать скрытые работы на фото до закрытия"),
                    item("apt-waterproof", "Акт скрытых работ на гидроизоляцию с фото пролива"),
                    item("work-2", "Сверять этап с проектом и сметой"),
                    item("work-4", "Подписывать акты по каждому этапу"),
                    item("work-5", "Вести бюджет: план, факт и остаток"),
                    item("apt-waste", "Вывоз мусора по правилам дома")
                ]),
                acceptance
            ]
        }
    }
}

/// Кто определил тип: человек, голос, ответ при первом запуске или распознавание.
enum ProjectKindSource: String, Codable, Sendable {
    case user, voice, onboarding, detected

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ProjectKindSource(rawValue: raw) ?? .detected
    }

    /// Выбор человека автоматика не перезаписывает.
    var isChoice: Bool { self != .detected }
}

/// Что видно из окон квартиры/помещения: под каждый вид — свой фон прогулки и фраза промпта.
enum WindowOutlook: String, CaseIterable, Identifiable, Codable, Sendable {
    case courtyard, park, city, skyline

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = WindowOutlook(rawValue: raw) ?? .courtyard
    }

    var title: String {
        switch self {
        case .courtyard: "Двор"
        case .park: "Парк"
        case .city: "Город"
        case .skyline: "Панорама"
        }
    }
    /// «вид на двор».
    var phrase: String {
        switch self {
        case .courtyard: "вид на двор"
        case .park: "вид на парк"
        case .city: "вид на город"
        case .skyline: "панорама города"
        }
    }
    var symbol: String {
        switch self {
        case .courtyard: "tree"
        case .park: "leaf"
        case .city: "building.2"
        case .skyline: "sun.horizon"
        }
    }
    var english: String {
        switch self {
        case .courtyard: "a green residential courtyard with trees, a playground and parked cars, the next building about 40 m away"
        case .park: "the tree crowns of a park seen from above, paths below and low-rise buildings in the distance"
        case .city: "the rooftops of neighbouring buildings and the streets below, a city skyline on the horizon"
        case .skyline: "a distant city panorama far below, lots of sky and a low horizon"
        }
    }

    /// Вид по этажу: 1–3 — двор; 4–9 — парк (в крупном городе — город); 10–16 — город; 17+ — панорама.
    nonisolated static func auto(floor: Int, floors: Int? = nil, bigCity: Bool = true) -> WindowOutlook {
        switch floor {
        case ..<4: return .courtyard
        case 4...9:
            // Верхний этаж невысокого дома в крупном городе — всё равно крыши, а не кроны.
            return bigCity ? .city : .park
        case 10...16: return .city
        default: return .skyline
        }
    }
}

// MARK: - Распознавание

/// Всё, по чему видно, квартира это или дом. Считается из данных объекта (AppStore) или руками в тестах.
struct ProjectKindSignals: Sendable, Equatable {
    var explicit: ProjectKind? = nil
    var name = ""
    var address = ""
    var notes = ""
    var floor: Int? = nil
    var houseScans = 0
    var levels = 0
    var hasStairs = false
    var area: Double = 0
    var rooms = 0
    /// Магазин, кафе, склад, офис.
    var commercialRooms = 0
    /// Из них торговые: магазин, кафе (кабинет и кладовка бывают и в квартире).
    var tradeRooms = 0
    /// В скольких из 4 сторон есть окна (по раскладке группы комнат).
    var windowSides = 0
    var windows = 0
    var houseBudget = false
    var onboarding: ProjectKind? = nil

    init(explicit: ProjectKind? = nil, name: String = "", address: String = "", notes: String = "", floor: Int? = nil,
         houseScans: Int = 0, levels: Int = 0, hasStairs: Bool = false, area: Double = 0, rooms: Int = 0,
         commercialRooms: Int = 0, tradeRooms: Int = 0, windowSides: Int = 0, windows: Int = 0,
         houseBudget: Bool = false, onboarding: ProjectKind? = nil) {
        self.explicit = explicit
        self.name = name
        self.address = address
        self.notes = notes
        self.floor = floor
        self.houseScans = houseScans
        self.levels = levels
        self.hasStairs = hasStairs
        self.area = area
        self.rooms = rooms
        self.commercialRooms = commercialRooms
        self.tradeRooms = tradeRooms
        self.windowSides = windowSides
        self.windows = windows
        self.houseBudget = houseBudget
        self.onboarding = onboarding
    }

    /// Признаки из комнат объекта (этажи, лестница, площадь, окна по сторонам, коммерческие комнаты).
    init(plans: [FloorPlan], explicit: ProjectKind? = nil, name: String = "", address: String = "", notes: String = "",
         passportArea: String = "", floor: Int? = nil, houseScans: Int = 0, houseBudget: Bool = false,
         onboarding: ProjectKind? = nil) {
        self.init(explicit: explicit, name: name, address: address, notes: notes, floor: floor, houseScans: houseScans,
                  houseBudget: houseBudget, onboarding: onboarding)
        rooms = plans.count
        levels = plans.isEmpty ? 0 : Set(plans.map { $0.level ?? 0 }).count
        hasStairs = plans.contains { plan in
            plan.objects.contains { $0.name == "Лестница" }
                || plan.proposals.contains { $0.furniture.contains { $0.kind == "stairs" } }
        }
        let roomsArea = plans.reduce(0) { $0 + $1.area }
        area = roomsArea > 0 ? roomsArea : Self.number(in: passportArea)
        for plan in plans {
            guard let kind = RoomKind.fromScan(plan) else { continue }
            if [.shop, .cafe].contains(kind) { tradeRooms += 1; commercialRooms += 1 }
            if [.office, .warehouse].contains(kind) { commercialRooms += 1 }
        }
        windows = plans.reduce(0) { $0 + $1.windows.count }
        windowSides = Self.windowSides(plans)
    }

    /// «54,5 м²» → 54.5.
    nonisolated static func number(in text: String) -> Double {
        var digits = ""
        var started = false
        for ch in text.replacingOccurrences(of: ",", with: ".") {
            if ch.isNumber || (ch == "." && started && !digits.contains(".")) { digits.append(ch); started = true }
            else if started { break }
        }
        return Double(digits) ?? 0
    }

    /// Стороны с окнами: окна группы комнат (одного скана) по ближайшей стороне общей рамки; максимум по группам.
    nonisolated static func windowSides(_ plans: [FloorPlan]) -> Int {
        var groups: [UUID: [FloorPlan]] = [:]
        var single: [[FloorPlan]] = []
        for plan in plans {
            if let id = plan.apartmentID { groups[id, default: []].append(plan) } else { single.append([plan]) }
        }
        var best = 0
        for rooms in Array(groups.values) + single where rooms.contains(where: { !$0.windows.isEmpty }) {
            let layout = ApartmentLayout(Apartment(id: UUID(), name: "", rooms: rooms))
            let b = layout.bounds
            var sides = Set<Int>()
            for room in layout.rooms {
                for window in room.plan.windows {
                    let m = (window.start + window.end) * 0.5
                    let gaps = [m.x - b.minX, b.maxX - m.x, m.y - b.minY, b.maxY - m.y]
                    if let side = gaps.indices.min(by: { gaps[$0] < gaps[$1] }) { sides.insert(side) }
                }
            }
            best = max(best, sides.count)
        }
        return best
    }

    /// Статьи бюджета, которые бывают только у дома.
    nonisolated static func isHouseBudgetLine(_ title: String) -> Bool {
        let t = title.lowercased()
        return ["фундамент", "коробка", "кровля", "фасад", "стены и перекрыт"].contains { t.contains($0) }
    }
}

struct ProjectKindGuess: Sendable, Equatable {
    let kind: ProjectKind
    /// 0…1.
    let confidence: Double
    /// По‑русски, для «Почему?».
    let reasons: [String]
    var isSure: Bool { confidence >= ProjectKindDetector.sureThreshold }
    var shouldAsk: Bool { !isSure }
}

enum ProjectKindDetector {
    static let sureThreshold = 0.75

    nonisolated static func detect(_ s: ProjectKindSignals) -> ProjectKindGuess {
        if let explicit = s.explicit { return ProjectKindGuess(kind: explicit, confidence: 1, reasons: ["вы выбрали"]) }
        return tally(s).guess
    }

    /// Тип для объекта, где его не выбирали (новый, старый после обновления, «Без объекта»). Ошибка «дом принят за
    /// квартиру» прячет участок, фасад и кровлю — поэтому при неуверенности остаётся дом (как было до типов), а
    /// квартира или помещение — только уверенно или по прямым признакам (номер квартиры, слова, этаж, цель при первом
    /// запуске, комнаты магазина), когда прямых признаков дома нет. Уверенность 0 — чип спросит без подсказки.
    nonisolated static func detectKeepingHouse(_ s: ProjectKindSignals) -> ProjectKindGuess {
        if let explicit = s.explicit { return ProjectKindGuess(kind: explicit, confidence: 1, reasons: ["вы выбрали"]) }
        let t = tally(s)
        let guess = t.guess
        guard guess.kind != .house, !guess.isSure else { return guess }
        if t.strong.contains(guess.kind) && !t.strong.contains(.house) { return guess }
        return ProjectKindGuess(kind: .house, confidence: 0, reasons: t.reasons[.house] ?? ["пока мало данных"])
    }

    /// Очки по типам. `strong` — у типа есть прямой признак (не только площадь, окна или априори).
    private struct Tally {
        var score: [ProjectKind: Double] = [.apartment: 0, .house: 0, .premises: 0]
        var reasons: [ProjectKind: [String]] = [:]
        var strong = Set<ProjectKind>()

        mutating func add(_ kind: ProjectKind, _ points: Double, _ reason: String, strong isStrong: Bool = true) {
            score[kind, default: 0] += points
            reasons[kind, default: []].append(reason)
            if isStrong { strong.insert(kind) }
        }

        var guess: ProjectKindGuess {
            let order: [ProjectKind] = [.apartment, .house, .premises]
            let ranked = order.sorted { (score[$0] ?? 0) > (score[$1] ?? 0) }
            let top = score[ranked[0]] ?? 0
            let second = score[ranked[1]] ?? 0
            let confidence = min(0.95, max(0, (top - second) / (top + 1)))
            return ProjectKindGuess(kind: ranked[0], confidence: confidence, reasons: reasons[ranked[0]] ?? [])
        }
    }

    private nonisolated static func tally(_ s: ProjectKindSignals) -> Tally {
        var t = Tally()

        // 2. Слова в названии, адресе и заметке.
        let text = [s.name, s.address, s.notes].joined(separator: " ")
        if apartmentNumber(in: text) != nil { t.add(.apartment, 4, "адрес с номером квартиры") }
        let words = wordHits(text)
        if words.contains(.apartment) { t.add(.apartment, 3, "в названии или адресе — квартира") }
        if words.contains(.house) { t.add(.house, 3, "в названии или адресе — дом, дача или участок") }
        if words.contains(.premises) { t.add(.premises, 3, "в названии или адресе — офис, магазин или кафе") }
        let apartmentWords = (t.score[.apartment] ?? 0) > 0

        // 3. Этаж квартиры в паспорте.
        if let floor = s.floor {
            if floor >= 2 { t.add(.apartment, 3, "этаж квартиры в паспорте") } else if floor == 1 { t.add(.apartment, 1, "этаж в паспорте") }
        }
        // 4. макет дома снаружи.
        if s.houseScans > 0 { t.add(.house, 4, "есть макет дома снаружи") }
        // 5. Этажи и лестница.
        if s.levels >= 2 || s.hasStairs {
            if apartmentWords {
                t.add(.apartment, 1, "двухуровневая квартира")
            } else {
                if s.levels >= 2 { t.add(.house, 2.5, "несколько этажей") }
                if s.hasStairs { t.add(.house, 1, "лестница между этажами") }
            }
        }
        // 6. Окна по сторонам (слабый признак: скан бывает неполным).
        if s.windowSides >= 3 && s.windows >= 6 {
            t.add(.house, 1.5, "окна на три‑четыре стороны", strong: false)
        } else if s.windows > 0 && s.windowSides <= 2 && s.rooms >= 3 && s.levels <= 1 {
            t.add(.apartment, 1, "окна на одну‑две стороны", strong: false)
        }
        // 7. Площадь (слабый признак: одноэтажная дача бывает 60–140 м², квартира — больше 200).
        if s.area > 200 {
            t.add(.house, 2, "площадь больше 200 м²", strong: false)
        } else if s.area >= 25 && s.area <= 140 && s.levels <= 1 {
            t.add(.apartment, 1, "площадь как у квартиры", strong: false)
        }
        // 8. Коммерческие комнаты.
        if s.rooms > 0 && s.commercialRooms * 2 >= s.rooms && (s.tradeRooms > 0 || s.commercialRooms == s.rooms) {
            t.add(.premises, 3, "магазин, кафе или офис среди комнат")
        }
        // 9. Бюджет дома.
        if s.houseBudget { t.add(.house, 2, "в бюджете фундамент, кровля или фасад") }
        // 10. Цель при первом запуске — только если больше ничего нет.
        let anything = t.score.values.contains { $0 > 0 }
        if !anything, let goal = s.onboarding { t.add(goal, 1, "цель при первом запуске") }
        // 11. Априори — квартира (основной сценарий; без улицы).
        t.score[.apartment, default: 0] += 0.5
        if !anything && s.onboarding == nil { t.reasons[.apartment, default: []].append("пока мало данных") }
        return t
    }

    /// Подсказка по тексту (подсвечивает плитку в листе «Новый объект»), без выбора.
    nonisolated static func textHint(_ text: String) -> ProjectKind? {
        if apartmentNumber(in: text) != nil { return .apartment }
        let hits = wordHits(text)
        for kind in [ProjectKind.premises, .house, .apartment] where hits.contains(kind) { return kind }
        return nil
    }

    /// Номер квартиры в адресе: «кв. 12», «кв12», «квартира 5», «apt 4», «flat 7». «д. 5/12» — не квартира.
    nonisolated static func apartmentNumber(in address: String) -> Int? {
        let t = tokens(address)
        let markers: Set<String> = ["кв", "квартира", "apt", "apartment", "flat"]
        for (index, token) in t.enumerated() where markers.contains(token) {
            var next = index + 1
            if next < t.count, t[next] == "№" || t[next] == "n" || t[next] == "no" { next += 1 }
            if next < t.count, let number = Int(t[next]), number > 0, number < 100_000 { return number }
        }
        return nil
    }

    /// Голос и чат: «это квартира», «у меня дом», «квартира на седьмом этаже», «это офис»,
    /// «this is an apartment on the 7th floor». «У меня в квартире течёт кран» — не тип (нет «квартира» как имени).
    nonisolated static func spoken(_ text: String) -> (kind: ProjectKind, floor: Int?)? {
        let t = tokens(text)
        guard !t.isEmpty, t.count <= 10 else { return nil }
        let names: [(ProjectKind, Set<String>)] = [
            (.apartment, ["квартира", "однушка", "двушка", "трешка", "студия", "apartment", "flat", "condo"]),
            (.house, ["дом", "дача", "коттедж", "таунхаус", "дуплекс", "house", "cottage", "townhouse"]),
            (.premises, ["офис", "магазин", "кафе", "помещение", "салон", "ресторан", "office", "shop", "store", "cafe", "premises"])
        ]
        guard let found = t.enumerated().lazy.compactMap({ index, token in
            names.first { $0.1.contains(token) }.map { (kind: $0.0, index: index) }
        }).first else { return nil }
        let floor = spokenFloor(t)
        let lead: Set<String> = ["это", "у", "объект", "мой", "моя", "мое", "наш", "наша", "тип", "this", "it", "its", "my", "our"]
        guard (lead.contains(t[0]) && found.index <= 4) || (found.index == 0 && floor != nil) else { return nil }
        // Вся фраза — про тип и этаж: «мой дом в 3D», «это дом 5 по улице…» — не тип.
        let filler: Set<String> = lead.union(["меня", "is", "s", "a", "an", "on", "the", "на", "в", "этаж", "этаже", "этажа", "floor",
                                              "th", "st", "nd", "rd", "м", "й", "ом", "доме", "здании", "building", "многоэтажке", "новостройке"])
        let ordinalStems = ["перв", "втор", "трет", "четверт", "пят", "шест", "седьм", "восьм", "девят", "десят", "надцат", "двадцат",
                            "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "ground"]
        for (index, token) in t.enumerated() where index != found.index {
            let ok = filler.contains(token) || Int(token) != nil || ordinalStems.contains { token.hasPrefix($0) || token.contains("надцат") }
            if !ok { return nil }
        }
        // «Дом 5» — номер здания, не тип.
        if found.kind == .house, found.index + 1 < t.count, Int(t[found.index + 1]) != nil { return nil }
        return (found.kind, floor)
    }

    /// «на 7 этаже», «на седьмом этаже», «7‑й этаж», «7th floor», «seventh floor».
    nonisolated static func spokenFloor(_ t: [String]) -> Int? {
        guard let at = t.firstIndex(where: { $0.hasPrefix("этаж") || $0 == "floor" }) else { return nil }
        let ordinals: [(String, Int)] = [
            ("одиннадцат", 11), ("двенадцат", 12), ("тринадцат", 13), ("четырнадцат", 14), ("пятнадцат", 15), ("шестнадцат", 16),
            ("семнадцат", 17), ("восемнадцат", 18), ("девятнадцат", 19), ("двадцат", 20), ("перв", 1), ("втор", 2), ("трет", 3),
            ("четверт", 4), ("пят", 5), ("шест", 6), ("седьм", 7), ("восьм", 8), ("девят", 9), ("десят", 10),
            ("first", 1), ("second", 2), ("third", 3), ("fourth", 4), ("fifth", 5), ("sixth", 6), ("seventh", 7), ("eighth", 8),
            ("ninth", 9), ("tenth", 10), ("ground", 1)
        ]
        for back in 1...2 where at - back >= 0 {
            let word = t[at - back]
            if let n = Int(word), n >= 0, n < 200 { return n }
            if let hit = ordinals.first(where: { word.hasPrefix($0.0) }) { return hit.1 }
        }
        return nil
    }

    /// Слова, по которым видно тип (каждый тип — один раз).
    nonisolated static func wordHits(_ text: String) -> Set<ProjectKind> {
        let t = tokens(text)
        var hits = Set<ProjectKind>()
        let apartmentPrefixes = ["квартир", "однушк", "двушк", "трешк", "евродвушк", "евротрешк", "новостройк", "вторичк", "апартамент"]
        let apartmentExact: Set<String> = ["жк", "студия", "студии", "apartment", "flat", "condo"]
        let housePrefixes = ["коттедж", "дач", "участок", "участк", "таунхаус", "дуплекс", "усадьб", "вилл", "cottage", "villa", "townhouse"]
        let houseExact: Set<String> = ["баня", "бани", "ижс", "снт", "днт", "house"]
        let premisesPrefixes = ["офис", "магазин", "салон", "ресторан", "шоурум", "помещени", "аптек", "кофейн"]
        let premisesExact: Set<String> = ["кафе", "склад", "склада", "склады", "office", "shop", "store", "cafe", "restaurant"]
        for (index, token) in t.enumerated() {
            let next = index + 1 < t.count ? t[index + 1] : ""
            if apartmentExact.contains(token) || apartmentPrefixes.contains(where: { token.hasPrefix($0) }) { hits.insert(.apartment) }
            if houseExact.contains(token) || housePrefixes.contains(where: { token.hasPrefix($0) }) { hits.insert(.house) }
            // «уч. 14» — номер участка.
            if token == "уч", Int(next) != nil { hits.insert(.house) }
            // «Дом» как имя объекта; «дом 5» в адресе — номер здания, «ремонт дома» — не считается.
            if token == "дом", Int(next) == nil, next != "№" { hits.insert(.house) }
            if premisesExact.contains(token) || premisesPrefixes.contains(where: { token.hasPrefix($0) }) { hits.insert(.premises) }
        }
        return hits
    }

    /// Нижний регистр, ё→е; буквы и цифры — отдельные слова («кв12» → «кв», «12»), «№» — отдельно.
    nonisolated static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        var digits = false
        func flush() { if !current.isEmpty { out.append(current); current = "" } }
        for ch in text.lowercased().replacingOccurrences(of: "ё", with: "е") {
            if ch == "№" { flush(); out.append("№"); continue }
            if ch.isNumber {
                if !digits { flush() }
                digits = true
                current.append(ch)
            } else if ch.isLetter {
                if digits { flush() }
                digits = false
                current.append(ch)
            } else {
                flush()
            }
        }
        flush()
        return out
    }
}

// MARK: - Снимок для 3D, прогулки и рендера

/// Тип активного объекта, этаж и вид из окон — для прогулки, студии и промптов (без AppStore, с любого потока).
struct ObjectSetting: Codable, Equatable, Sendable {
    var kind: ProjectKind
    /// Этаж квартиры; nil — средний (5) для квартиры/помещения.
    var floor: Int? = nil
    var floors: Int? = nil
    var outlook: WindowOutlook? = nil
    var city = ""
    var bigCity = true
    var latitude: Double? = nil
    var longitude: Double? = nil

    /// «Дом в соснах»: демо и примеры — всегда дом.
    static let demoHouse = ObjectSetting(kind: .house)

    static let defaultsKey = "objectSetting.current"

    /// Снимок активного объекта; нет — демо‑дом (старое поведение).
    static var current: ObjectSetting {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let value = try? JSONDecoder().decode(ObjectSetting.self, from: data) else { return .demoHouse }
        return value
    }

    static func publish(_ setting: ObjectSetting) {
        guard let data = try? JSONEncoder().encode(setting) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    var floorNumber: Int { floor ?? 5 }
    var resolvedOutlook: WindowOutlook { outlook ?? .auto(floor: floorNumber, floors: floors, bigCity: bigCity) }
    /// Высота глаза над землёй, м: этажи по 3 м, цоколь 1.2 м, глаз 1.55 м.
    var eyeAboveGround: Double { max(1.55, Double(floorNumber - 1) * 3.0 + 1.2 + 1.55) }

    /// «7 этаж · вид на двор» (у дома пусто).
    var windowViewRussian: String {
        guard kind.inBuilding else { return "" }
        let level = floorNumber <= 0 ? "Цоколь" : "\(floorNumber) этаж"
        return level + " · " + resolvedOutlook.phrase
    }

    /// «Квартира · 7 этаж · вид на двор».
    var subtitleRussian: String {
        kind.inBuilding ? kind.title + " · " + windowViewRussian : kind.title
    }

    nonisolated static func ordinal(_ n: Int) -> String {
        let tens = (n / 10) % 10
        let suffix: String
        if tens == 1 { suffix = "th" } else {
            switch n % 10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        return "\(n)\(suffix)"
    }

    private var inCity: String {
        let clean = city.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "" : " in \(clean)"
    }

    private var floorEnglish: String { floorNumber <= 0 ? "the ground floor" : "the \(Self.ordinal(floorNumber)) floor" }

    /// "This is an apartment on the 7th floor of a 17-storey residential building in Kazan."
    var promptContextEnglish: String {
        switch kind {
        case .house:
            return "This is a private house with its own plot\(inCity)."
        case .apartment:
            let building = floors.map { "a \($0)-storey residential building" } ?? "a multi-storey residential building"
            return "This is an apartment on \(floorEnglish) of \(building)\(inCity)."
        case .premises:
            let building = floors.map { "a \($0)-storey building" } ?? "a city building"
            return "These are commercial premises on \(floorEnglish) of \(building)\(inCity)."
        }
    }

    /// Одна фраза «что за окном» для всех рендеров интерьера: ИИ держит вид и высоту, а не рисует сад.
    var windowViewEnglish: String {
        guard kind.inBuilding else {
            return "Context: this is a private house; through the windows — the garden and trees of its own plot at ground level."
        }
        let height = Int(eyeAboveGround.rounded())
        let view = kind == .premises && floorNumber <= 2 ? "the city street below" : resolvedOutlook.english
        return "Context: " + promptContextEnglish.replacingOccurrences(of: "This is", with: "this is").replacingOccurrences(of: "These are", with: "these are")
            + " The view through the windows is \(view), seen from about \(height) m above ground (\(floorEnglish)): keep exactly this view and this height as in the render."
            + " Never show a private garden, lawn, fence, terrace or countryside at ground level outside. Do not add a balcony unless it is in the render."
    }
}
