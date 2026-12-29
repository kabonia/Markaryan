import Foundation

// MARK: - «Сколько стоит ремонт»: бесплатная сумма «от … до …» — комнаты объекта или просто площадь
// Чистый Foundation (Tests/RepairQuote). Своих цен здесь нет: всё считает живая смета студии (`StudioEstimate.make`),
// поэтому у той же комнаты с тем же дизайном и тем же «что вошло» суммы совпадают. Строки — русские ключи, `.tr` вызывают
// экраны; уже переведено только то, где об этом сказано. Связка с объектом — RepairQuote+App.swift.

struct RepairQuote: Equatable {
    /// Комната расчёта: свой дизайн или, если его нет, обычная отделка.
    struct Room {
        var plan: FloorPlan
        var design: DesignProposal
        /// Дизайна у комнаты нет: посчитана обычная отделка (`typicalDesign`).
        var isPlain: Bool
        /// Комнаты в объекте нет: взята обычная для вписанной площади, без замера.
        var isGuessed = false

        var kind: RoomKind { RoomKind.detect(plan: plan, proposal: design) }
    }

    /// Простой, обычный или дорогой ремонт.
    var tier: WorkTier
    /// Вся квартира — вместе с щитом, коллектором, подъёмом и вывозом мусора; одна комната — только её работы.
    var whole: Bool
    /// Смета студии без мебели: из неё «Что вошло», график, сохранение и отправка.
    var estimate: StudioEstimate
    /// Мебель и техника из дизайна — отдельным разделом: в студии, в бюджете и, если попросят, в предложении.
    var goods = StudioEstimate()
    /// Площадь пола, м².
    var area: Double
    var works: MoneyRange
    var materials: MoneyRange
    /// Мебель и техника из дизайна, ₽: в сумму не вошли, но человек должен о них знать.
    var furniture: Double
    var missing: [Missing]
    /// Чем отделаны комнаты — ключи, на экран — `finishText`.
    var finish: [String]
    /// Сколько комнат посчитано и сколько из них — с обычной отделкой: дизайна у них ещё нет.
    var rooms: Int
    var plainRooms: Int
    /// Посчитано по одной площади, без замера: точнее будет по скану.
    var isGuessed: Bool
    /// Поправка на город или своя, с которой посчитаны работы (1 — Москва).
    var laborFactor: Double
    /// Чего в сумме нет, но купить придётся (`extraText`).
    var extra = Extra()

    /// Смета вместе с мебелью дизайна: ремонт в ней тот же (`StudioEstimate.repair`).
    var furnished: StudioEstimate { StudioEstimate(lines: estimate.lines + goods.lines) }

    /// Итог складывается из тех же округлённых сумм, что на экране: 195 + 125 = 320.
    var total: MoneyRange { works + materials }
    var isEmpty: Bool { total.typical <= 0 }
    /// За квадратный метр пола, ₽.
    var perM2: Double { area > 0.01 ? total.typical / area : 0 }
    /// Черновые работы, электрика и сантехника тоже посчитаны — это ремонт «под ключ», а не одна отделка.
    var isTurnkey: Bool { !missing.contains(.rough) && !missing.contains(.electrics) && !missing.contains(.plumbing) }

    // MARK: Что посчитать

    /// Помещение, когда комнат в объекте ещё нет.
    enum Place: String, CaseIterable, Identifiable {
        case flat, room, kitchen, bathroom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .flat: return "Вся квартира"
            case .room: return "Комната"
            case .kitchen: return "Кухня"
            case .bathroom: return "Санузел"
            }
        }
        var kind: RoomKind {
            switch self {
            case .room, .flat: return .living
            case .kitchen: return .kitchen
            case .bathroom: return .bathroom
            }
        }
        /// Площадь, с которой расчёт имеет смысл, м².
        var limits: ClosedRange<Double> {
            switch self {
            case .flat: return 18...1_000
            case .room: return 2...300
            case .kitchen: return 2...80
            case .bathroom: return 1...50
            }
        }
        /// Обычная площадь — подсказка в пустом поле.
        var sample: Double {
            switch self {
            case .flat: return 54
            case .room: return 18
            case .kitchen: return 10
            case .bathroom: return 4
            }
        }
        /// Что не так с площадью (уже переведено); nil — можно считать.
        /// `show` — площадь с единицей, если человек считает не в метрах.
        func problem(_ area: Double?, show: ((Double) -> String)? = nil) -> String? {
            guard let area, area.isFinite, area > 0 else { return PriceText.tr("Впишите площадь.") }
            guard !limits.contains(area) else { return nil }
            if let show { return String(format: PriceText.tr("Площадь — от %@ до %@."), show(limits.lowerBound), show(limits.upperBound)) }
            return String(format: PriceText.tr("Площадь — от %@ до %@ м²."), CalculationEngine.format(limits.lowerBound), CalculationEngine.format(limits.upperBound))
        }
    }

    /// Что считали в прошлый раз: помещение, площадь и какой ремонт (`AppStore.lastInputs["repairQuote"]`).
    struct Input: Equatable {
        static let key = "repairQuote"
        var place: Place = .flat
        /// nil — площадь ещё не вписывали: на экране подсказка, а не чужая цифра.
        var area: Double? = nil
        var tier: WorkTier = .standard
        /// Что человек сделает сам (`OwnHands`); nil — ничего.
        var hands: [String]? = nil

        init(place: Place = .flat, area: Double? = nil, tier: WorkTier = .standard) {
            self.place = place
            self.area = area
            self.tier = tier
        }

        /// Незнакомое и испорченное читается как «ещё не выбирали».
        init(_ saved: [String: String]?) {
            place = (saved?["place"]).flatMap(Place.init(rawValue:)) ?? .flat
            area = (saved?["area"]).flatMap(Double.init).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            tier = (saved?["tier"]).flatMap(WorkTier.init(rawValue:)) ?? .standard
            hands = (saved?["hands"]).map { $0.split(separator: ",").map(String.init) }.flatMap { $0.isEmpty ? nil : $0 }
        }

        var saved: [String: String] {
            var out = ["place": place.rawValue, "tier": tier.rawValue]
            if let area { out["area"] = String(area) }
            if let hands { out["hands"] = hands.joined(separator: ",") }
            return out
        }
    }

    /// Комната объекта. Есть дизайн — считаем его (`design` — выбранный вариант, иначе последний), нет — обычную отделку
    /// по виду комнаты; `works` — работы, которые человек уже выбрал в этой комнате (плитка, обои).
    static func room(_ plan: FloorPlan, design: DesignProposal? = nil, works: RoomWorks? = nil) -> Room {
        if let chosen = design ?? plan.chosenProposal { return Room(plan: plan, design: chosen.placed(in: plan), isPlain: false) }
        return Room(plan: plan, design: typicalDesign(for: plan, works: works), isPlain: true)
    }

    /// Комнаты по одной площади. Квартира — санузел, кухня, прихожая и жилые комнаты обычных размеров: стен и плитки
    /// столько, сколько бывает на самом деле, а не одна комната в 54 м². Площадь вне пределов — пусто.
    static func rooms(_ place: Place, area: Double) -> [Room] {
        guard place.problem(area) == nil else { return [] }
        let parts = place == .flat ? flatParts(area) : [Part(name: PriceText.tr(place.title), kind: place.kind, area: area)]
        return parts.enumerated().compactMap { index, part in
            guard var plan = box(part) else { return nil }
            // Номера одни и те же при каждом пересчёте: списки на экране не мигают, одинаковые расчёты равны.
            plan.id = UUID(uuidString: String(format: "5E7A0000-0000-4000-8000-%012X", index + 1)) ?? plan.id
            return Room(plan: plan, design: typicalDesign(for: plan, kind: part.kind), isPlain: true, isGuessed: true)
        }
    }

    /// Часть квартиры; название уже переведено.
    struct Part: Equatable {
        var name: String
        var kind: RoomKind
        var area: Double
    }

    /// Из чего обычно состоит квартира такой площади.
    static func flatParts(_ area: Double) -> [Part] {
        func named(_ title: String, _ numbered: String, _ index: Int, of count: Int) -> String {
            count > 1 ? String(format: PriceText.tr(numbered), index + 1) : PriceText.tr(title)
        }
        let baths = area < 75 ? 1 : (area < 140 ? 2 : 3)
        let bath = min(6, max(3, area * 0.075))
        let kitchen = min(16, max(5, area * 0.18))
        let hall = min(16, max(2.5, area * 0.1))
        let rest = area - bath * Double(baths) - kitchen - hall
        let count = max(1, Int((rest / 16).rounded()))
        var out = (0..<baths).map { Part(name: named("Санузел", "Санузел %lld", $0, of: baths), kind: .bathroom, area: bath) }
        out.append(Part(name: PriceText.tr("Кухня"), kind: .kitchen, area: kitchen))
        out.append(Part(name: PriceText.tr("Прихожая"), kind: .hall, area: hall))
        out += (0..<count).map { Part(name: named("Комната", "Комната %lld", $0, of: count), kind: .living, area: rest / Double(count)) }
        return out
    }

    /// Прямоугольная комната 5 : 4 — так ближе всего к обычной по длине стен.
    private static func box(_ part: Part) -> FloorPlan? {
        let width = (part.area * 1.25).squareRoot()
        let window = part.kind != .bathroom && part.kind != .hall
        return FloorPlanBuilder.manual(name: part.name, width: width, depth: part.area / width, window: window)
    }

    // MARK: Обычная отделка, когда дизайна нет

    /// Ламинат и покраска в комнате, плитка на полу кухни, плитка на полу и стенах санузла; `works` — что человек уже
    /// выбрал в работах комнаты. Приборы нужны только сантехнику и электрику — сами они в сумму не входят.
    static func typicalDesign(for plan: FloorPlan, kind: RoomKind? = nil, works: RoomWorks? = nil) -> DesignProposal {
        let kind = kind ?? RoomKind.detect(plan: plan, proposal: nil)
        let works = works ?? RoomWorks.suggested(for: kind)
        var design = DesignProposal()
        design.title = plan.name
        design.roomKind = kind.rawValue
        // Расставлять нечего: предметы — для счёта точек, а не для картинки.
        design.layoutVersion = 1
        if works.floorTiles {
            design.floor = finish("Плитка на полу", "tile-white")
        } else if works.laminate {
            design.floor = finish("Ламинат", "")
        } else if kind == .garage || kind == .warehouse {
            design.floor = finish("Бетонный пол", "concrete")
        } else {
            design.floor = finish("", StudioPriceBook.untouched)
        }
        if works.wallTiles {
            design.walls = finish("Плитка на стенах", "tile-metro")
        } else if works.wallpaper == true {
            design.walls = finish("Обои", "wallpaper")
        } else {
            design.walls = finish("Покраска стен", works.paintWalls ? "" : StudioPriceBook.untouched)
        }
        switch works.resolvedCeiling {
        case .stretch: design.ceiling = finish("Натяжной потолок", StudioPriceBook.stretch)
        case .paint where !works.paintCeiling: design.ceiling = finish("", StudioPriceBook.untouched)
        default: design.ceiling = finish("Шпаклёвка и покраска потолка", "")
        }
        design.furniture = fixtures(kind, plan: plan)
        return design
    }

    private static func finish(_ material: String, _ pattern: String) -> DesignFinish {
        var finish = DesignFinish()
        finish.material = material
        finish.pattern = pattern
        return finish
    }

    /// Приборы встают вдоль стен, как в жизни: от их мест зависит, сколько розеток посчитает электрика.
    private static func fixtures(_ kind: RoomKind, plan: FloorPlan) -> [DesignFurniture] {
        appliances(kind, plan: plan).reduce(into: []) { $0.append(FurnitureEditor.placeNew($1, plan: plan, furniture: $0)) }
    }

    private static func appliances(_ kind: RoomKind, plan: FloorPlan) -> [DesignFurniture] {
        let b = plan.bounds
        let x = (b.minX + b.maxX) / 2, y = (b.minY + b.maxY) / 2
        func item(_ name: String, _ kind: String, _ width: Double, _ depth: Double) -> DesignFurniture {
            DesignFurniture(name: name, kind: kind, x: x, y: y, width: width, depth: depth, rotation: 0)
        }
        switch kind {
        case .bathroom:
            let small = [item("Унитаз", "toilet", 0.4, 0.65), item("Раковина", "sink", 0.6, 0.45)]
            // Туалет до 2 м² — без ванны и стиральной машины.
            guard plan.netFloorArea >= 2 else { return small }
            return small + [item("Ванна", "bathtub", 1.5, 0.7), item("Стиральная машина", "washer", 0.6, 0.55),
                            item("Полотенцесушитель", "towel", 0.5, 0.1)]
        case .kitchen, .cafe:
            return [item("Кухонный гарнитур", "kitchen", 2.4, 0.6), item("Посудомоечная машина", "appliance", 0.6, 0.6),
                    item("Холодильник", "appliance", 0.6, 0.6)]
        default:
            return []
        }
    }

    // MARK: Расчёт

    /// «Под ключ»: о чём человек уже сказал в настройках объекта — как есть, остальное включено. Эти же настройки
    /// «Сохранить в объект» записывает в объект — и смета студии с расчётом сходятся.
    static func turnkey(_ settings: ObjectPriceSettings, tier: WorkTier? = nil) -> ObjectPriceSettings {
        var out = settings
        out.tier = tier ?? settings.tier
        out.includeRough = settings.includeRough ?? true
        out.includeElectrics = settings.includeElectrics ?? true
        out.includePlumbing = settings.includePlumbing ?? true
        out.includeLogistics = settings.includeLogistics ?? true
        return out
    }

    /// Смета студии по этим комнатам → «от … до …», работы и материалы отдельно и чего в сумме нет.
    /// `whole` — вся квартира (комнаты объекта или площадь квартиры); false — одна комната: щит, коллектор, подъём
    /// и вывоз мусора — общие, в её сумму не входят (в смете студии они тоже отдельно, «Весь объект»).
    static func make(_ rooms: [Room], options: StudioEstimate.Options, whole: Bool = true) -> RepairQuote {
        var options = options
        // Считаем просто площадь — свои работы открытого объекта к ней не относятся.
        if rooms.contains(where: \.isGuessed) { options.ownWorks = [] }
        let full = StudioEstimate.make(rooms.map { (plan: $0.plan, proposal: $0.design) }, options: options)
        let plain = Set(rooms.filter(\.isPlain).map(\.plan.id))
        var lines: [StudioEstimate.Line] = [], goods: [StudioEstimate.Line] = []
        var works = MoneyRange.zero, materials = MoneyRange.zero
        for line in full.lines {
            if line.group == "Мебель" {
                // Приборы обычной отделки — не выбранная мебель: их цену не показываем.
                if !plain.contains(line.roomID) { goods.append(line) }
                continue
            }
            guard whole || line.roomID != StudioEstimate.objectRoomID else { continue }
            lines.append(line)
            works = works + line.laborRange
            materials = materials + line.materialRange
        }
        let estimate = StudioEstimate(lines: lines)
        let sums = split(works, materials)
        return RepairQuote(tier: options.tier ?? .standard, whole: whole, estimate: estimate, goods: StudioEstimate(lines: goods), area: rooms.reduce(0) { $0 + $1.plan.netFloorArea },
                           works: sums.works, materials: sums.materials, furniture: goods.reduce(0) { $0 + $1.furniture },
                           missing: missing(estimate, rooms: rooms, options: options, whole: whole),
                           finish: finish(rooms, tier: options.tier ?? .standard), rooms: rooms.count, plainRooms: plain.count,
                           isGuessed: rooms.contains(where: \.isGuessed), laborFactor: options.laborFactor,
                           extra: extra(estimate, rooms: rooms, options: options))
    }

    /// Округляется итог, а материалы — остаток: «работы + материалы = итог», и итог тот же, что в сохранённой смете и в файлах.
    private static func split(_ works: MoneyRange, _ materials: MoneyRange) -> (works: MoneyRange, materials: MoneyRange) {
        let sum = works + materials, total = sum.shown(as: sum.typical), work = works.shown(as: sum.typical)
        func rest(_ side: KeyPath<MoneyRange, Double>) -> Double { max(0, total[keyPath: side] - work[keyPath: side]) }
        let stuff = MoneyRange(low: min(rest(\.low), rest(\.typical)), typical: rest(\.typical), high: max(rest(\.high), rest(\.typical)))
        func labor(_ side: KeyPath<MoneyRange, Double>) -> Double { total[keyPath: side] - stuff[keyPath: side] }
        return (MoneyRange(low: labor(\.low), typical: labor(\.typical), high: labor(\.high)), stuff)
    }

    /// Комнаты студии той же сметой, что на «Смете»: у комнаты без дизайна — обычная отделка; открыты не все комнаты объекта — щит и вывоз
    /// мусора в сумму не входят. `floor` — один этаж из нескольких.
    static func studio(_ rooms: [(plan: FloorPlan, proposal: DesignProposal?)], options: StudioEstimate.Options, floor: Bool = false) -> RepairQuote {
        let here = Set(rooms.map(\.plan.id)), whole = options.objectRooms.isDisjoint(with: here) || options.objectRooms.isSubset(of: here)
        return make(rooms.map { room($0.plan, design: $0.proposal, works: options.roomWorks?($0.plan)) }, options: options, whole: whole && !floor)
    }

    /// Три ремонта сразу — на карточках видно, во сколько обойдётся каждый. Настройки объекта, кроме уровня, — из `options`.
    static func tiers(_ rooms: [Room], options: StudioEstimate.Options, whole: Bool = true) -> [RepairQuote] {
        var copy = options
        if let electrics = options.electrics {
            // Точки электрики от уровня не зависят, а считаются дольше всего остального: один раз на все три.
            let points = Dictionary(rooms.map { ($0.plan.id, electrics($0.plan, $0.design)) }, uniquingKeysWith: { first, _ in first })
            copy.electrics = { plan, _ in points[plan.id] ?? [] }
        }
        return WorkTier.allCases.map { tier in
            copy.tier = tier
            return make(rooms, options: copy, whole: whole)
        }
    }

    /// Виды работ по ходу ремонта: обычная цена каждого — для «Что вошло».
    var groups: [(group: String, total: Double)] { estimate.byGroup() }

    /// Сумма комнаты в строке «Гостиная ≈ 320 тыс. ₽» — та же цифра, что в расчёте этой комнаты. Щит, коллектор, подъём и вывоз
    /// мусора — на всю квартиру, отдельной строкой (`StudioEstimate.objectRoomID`).
    struct RoomSum: Identifiable, Equatable {
        var id: UUID
        /// Название комнаты; у общей строки — «Весь объект» (ключ).
        var name: String
        var total: Double
        var isShared: Bool { id == StudioEstimate.objectRoomID }
    }

    /// Комнаты по порядку, общая строка — последней.
    var roomSums: [RoomSum] {
        var order: [UUID] = [], names: [UUID: String] = [:], works: [UUID: Double] = [:], materials: [UUID: Double] = [:]
        for line in estimate.lines {
            if names[line.roomID] == nil { order.append(line.roomID); names[line.roomID] = line.room }
            works[line.roomID, default: 0] += line.labor
            materials[line.roomID, default: 0] += line.material
        }
        let sums = order.map { id -> RoomSum in
            let sum = (works[id] ?? 0) + (materials[id] ?? 0)
            return RoomSum(id: id, name: names[id] ?? "", total: MoneyRange(exact: sum).shown(as: sum).typical)
        }
        return sums.filter { !$0.isShared } + sums.filter(\.isShared)
    }

    /// Название сохранённой сметы: «Ремонт 54 м², обычный» · «Гостиная: ремонт 18 м², обычный» (уже переведено).
    func title(room: String? = nil) -> String {
        let size = CalculationEngine.format((area * 10).rounded() / 10), kind = PriceText.tr(tier.title).lowercased()
        guard let room, !room.isEmpty else { return String(format: PriceText.tr("Ремонт %@ м², %@"), size, kind) }
        return String(format: PriceText.tr("%@: ремонт %@ м², %@"), room, size, kind)
    }

    /// Что за ремонт — под суммой: «покраска, прочный ламинат, плитка на кухне и в санузле» (уже переведено).
    var finishText: String { finish.map(PriceText.tr).joined(separator: ", ") }

    /// Чем отделаны комнаты: у комнат с дизайном — по нему, у остальных — что посчитали и какого уровня.
    private static func finish(_ rooms: [Room], tier: WorkTier) -> [String] {
        let plain = rooms.filter(\.isPlain)
        guard !rooms.isEmpty else { return [] }
        if plain.isEmpty { return ["материалы из дизайна"] }
        if plain.count < rooms.count { return ["где есть дизайн — по нему", "остальное — обычная отделка"] }
        let dry = rooms.filter { $0.kind != .bathroom }
        func has(_ test: (DesignProposal) -> Bool) -> Bool { dry.contains { test($0.design) } }
        guard !dry.isEmpty else {
            switch tier {
            case .economy: return ["недорогая плитка на полу и стенах"]
            case .standard: return ["хорошая плитка на полу и стенах"]
            case .premium: return ["дорогая плитка на полу и стенах"]
            }
        }
        var parts: [String] = []
        if has({ $0.walls.pattern.isEmpty }) { parts.append(tier == .premium ? "моющаяся краска" : "покраска") }
        if has({ $0.walls.pattern.hasPrefix("wallpaper") }) { parts.append("обои") }
        if has({ $0.floor.pattern.isEmpty }) {
            switch tier {
            case .economy: parts.append("простой ламинат")
            case .standard: parts.append("прочный ламинат")
            case .premium: parts.append("паркетная доска")
            }
        }
        let tiled = dry.filter { $0.design.floor.pattern.hasPrefix("tile") }, wet = dry.count < rooms.count
        if !tiled.isEmpty && tiled.allSatisfy({ $0.kind == .kitchen }) {
            parts.append(wet ? "плитка на кухне и в санузле" : "плитка на полу кухни")
        } else {
            if !tiled.isEmpty { parts.append("плитка на полу") }
            if wet { parts.append("плитка в санузле") }
        }
        if has({ $0.floor.pattern == "concrete" }) { parts.append("бетонный пол") }
        return parts
    }

    // MARK: Чего в сумме нет

    /// Чего в сумме нет: видно сразу под ней.
    enum Missing: String, CaseIterable, Identifiable {
        case furniture, fixtures, openings, slopes, demolition, rough, electrics, plumbing, logistics, shared
        var id: String { rawValue }
        var title: String {
            switch self {
            case .furniture: return "мебель и техника"
            case .fixtures: return "ванна, унитаз и раковина"
            case .openings: return "новые окна и двери"
            case .slopes: return "откосы окон"
            case .demolition: return "снятие старой отделки"
            case .rough: return "черновые работы"
            case .electrics: return "электрика"
            case .plumbing: return "работа сантехника"
            case .logistics: return "вывоз мусора"
            case .shared: return "щит и вывоз мусора на всю квартиру"
            }
        }
        /// Настройка объекта, которая это включает; nil — выбирают в дизайне, в окнах и дверях или в работах комнаты.
        var setting: WritableKeyPath<ObjectPriceSettings, Bool?>? {
            switch self {
            case .rough: return \.includeRough
            case .electrics: return \.includeElectrics
            case .plumbing: return \.includePlumbing
            case .logistics: return \.includeLogistics
            case .furniture, .fixtures, .openings, .slopes, .demolition, .shared: return nil
            }
        }
    }

    /// «Не вошло: мебель и техника, вывоз мусора» (уже переведено); вошло всё — nil.
    static func missingText(_ items: [Missing]) -> String? {
        guard !items.isEmpty else { return nil }
        return String(format: PriceText.tr("Не вошло: %@"), items.map { PriceText.tr($0.title) }.joined(separator: ", "))
    }
    var missingText: String? { Self.missingText(missing) }

    /// Двери, сантехника, доставка и непредвиденное — примерно, чтобы итог не стал неожиданностью.
    struct Extra: Equatable {
        var parts: [String] = []
        var sum = 0.0
    }

    /// «Сверх этого примерно 340 тыс. ₽: двери, сантехника, доставка, непредвиденное» (уже переведено); nil — считать нечего.
    var extraText: String? {
        guard extra.sum > 0 else { return nil }
        return String(format: PriceText.tr("Сверх этого примерно %@: %@"), MoneyText.short(extra.sum), extra.parts.map(PriceText.tr).joined(separator: ", "))
    }

    private static func extra(_ estimate: StudioEstimate, rooms: [Room], options: StudioEstimate.Options) -> Extra {
        guard estimate.repair > 0 else { return Extra() }
        var out = Extra()
        func add(_ title: String, _ sum: Double) {
            guard sum > 0.5 else { return }
            out.parts.append(title)
            out.sum += sum
        }
        let plans = rooms.map(\.plan)
        // Дверь без выбранного типа — обычная межкомнатная с установкой; тот же каталог, что у дверей в смете.
        add("двери", OpeningTwins.once(in: plans).reduce(0) { sum, item in
            var segment = plans[item.place.plan].segments[item.place.segment]
            guard segment.kind == .door, segment.door == nil else { return sum }
            segment.door = DoorSpec()
            return sum + StudioPriceBook.openingLines(for: segment, wallThickness: 0, factor: options.laborFactor, materialsFactor: options.materialsFactor, overrides: options.overrides).lines.reduce(0) { $0 + $1.total }
        })
        let fixtures: Set = ["toilet", "sink", "shower", "bathtub", "towel"]
        add("сантехника", rooms.filter(\.isPlain).flatMap(\.design.furniture).filter { fixtures.contains($0.kind) }.reduce(0) { $0 + StudioPriceBook.furniture($1, tier: options.tier) })
        add("доставка", estimate.materials * 0.05)
        add("непредвиденное", estimate.repair * 0.1)
        return out
    }

    /// То же из примечания сохранённой сметы: «Не вошло: мебель и техника, ванна, унитаз и раковина.» → что это было. Смета
    /// по‑русски, а строка под суммой — на языке приложения.
    static func missing(inNote note: String) -> [Missing] {
        var rest = note
        // Длинные названия — первыми: «вывоз мусора» есть и внутри «щит и вывоз мусора на всю квартиру».
        let found = Missing.allCases.sorted { $0.title.count > $1.title.count }.filter { item in
            guard let range = rest.range(of: item.title) else { return false }
            rest.removeSubrange(range)
            return true
        }
        return Missing.allCases.filter(found.contains)
    }

    /// Что человек убрал из сметы объекта сам.
    static func missing(in settings: ObjectPriceSettings) -> [Missing] {
        Missing.allCases.filter { item in item.setting.map { settings[keyPath: $0] == false } ?? false }
    }
    /// Только работы: срок ремонта от мебели и приборов не зависит.
    var missingWorks: [Missing] { missing.filter { $0 != .furniture && $0 != .fixtures } }
    /// Мебель дизайна показана рядом отдельным разделом — среди «Не вошло» её не повторяем.
    var missingBesideGoods: [Missing] { goods.lines.isEmpty ? missing : plainRooms == 0 ? missingWorks : missing.filter { $0 != .furniture } }

    /// «Добавить» у строки «Не вошло»: включить то, что включается настройкой объекта.
    static func include(_ items: [Missing], in settings: inout ObjectPriceSettings) {
        for item in items { if let setting = item.setting { settings[keyPath: setting] = true } }
    }

    private static func missing(_ estimate: StudioEstimate, rooms: [Room], options: StudioEstimate.Options, whole: Bool) -> [Missing] {
        let kinds = rooms.map(\.kind)
        let stages = Set(estimate.lines.map(\.workStage))
        var out: [Missing] = [.furniture]
        if kinds.contains(.bathroom) { out.append(.fixtures) }
        // Окно и дверь с выбранным типом — строка без кода работы; одни откосы старого окна — ещё не новое окно.
        if !estimate.lines.contains(where: { $0.workStage == .windowsDoors && $0.code == nil }) { out.append(.openings) }
        if options.rough, rooms.contains(where: { $0.plan.windows.contains { $0.window == nil } }), !estimate.lines.contains(where: { $0.code?.hasPrefix("win.slopes") == true }) {
            out.append(.slopes)
        }
        if !options.rough { out.append(.rough) } else if !stages.contains(.demolition) { out.append(.demolition) }
        if options.electrics == nil { out.append(.electrics) }
        if !options.plumbing && kinds.contains(where: { $0 == .bathroom || $0 == .kitchen }) { out.append(.plumbing) }
        if options.logistics == nil { out.append(.logistics) } else if !whole { out.append(.shared) }
        return out
    }
}

extension WorkTier {
    /// Чем этот ремонт отличается — простыми словами, для карточек «Простой · Обычный · Дорогой».
    var plainDetail: String {
        switch self {
        case .economy: return "недорогие материалы и мастера"
        case .standard: return "прочные материалы, средние цены мастеров"
        case .premium: return "дорогие материалы, опытные мастера"
        }
    }
}

extension StudioEstimate.Line {
    /// Работа по строке: от — обычно — до. В прайсе работ края — самые дешёвые и самые дорогие мастера; все работы сразу
    /// по краю не бывают, поэтому берём середину между обычной ценой и краем. Своя цена — без разброса.
    var laborRange: MoneyRange {
        guard labor > 0, source != .user else { return MoneyRange(exact: labor) }
        guard let code, let rate = WorksPriceBook.rate(code), rate.typical > 0, rate.low > 0, rate.high >= rate.typical else {
            return MoneyRange(low: labor * 0.85, typical: labor, high: labor * 1.2)
        }
        let down = (1 + min(1, rate.low / rate.typical)) / 2
        let up = (1 + rate.high / rate.typical) / 2
        return MoneyRange(low: labor * down, typical: labor, high: labor * up)
    }

    /// Материалы: дешевле обычного процентов на 15, дороже — на 20. Своя цена — без разброса.
    var materialRange: MoneyRange {
        guard material > 0, !ownMaterial else { return MoneyRange(exact: material) }
        return MoneyRange(low: material * 0.85, typical: material, high: material * 1.2)
    }
}
