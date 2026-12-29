import Foundation

// MARK: - 2D plan geometry (metres, x → right, y → down, origin at the top-left of the plan)

struct PlanPoint: Codable, Hashable {
    var x: Double
    var y: Double
    static func + (a: PlanPoint, b: PlanPoint) -> PlanPoint { PlanPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: PlanPoint, b: PlanPoint) -> PlanPoint { PlanPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: PlanPoint, k: Double) -> PlanPoint { PlanPoint(x: a.x * k, y: a.y * k) }
    func distance(to other: PlanPoint) -> Double { hypot(x - other.x, y - other.y) }
    func dot(_ other: PlanPoint) -> Double { x * other.x + y * other.y }
    /// z of the cross product: > 0 when `other` is clockwise from this vector on screen (y points down).
    func cross(_ other: PlanPoint) -> Double { x * other.y - y * other.x }
    var length: Double { hypot(x, y) }
}

struct PlanSegment: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case wall, door, window, opening }
    var id = UUID()
    var kind: Kind
    var start: PlanPoint
    var end: PlanPoint
    var height: Double
    /// Metres from the floor to the bottom of a window or door, as the scan measured it; nil — unknown (window sill 0.85).
    var elevation: Double? = nil
    /// Тип окна (только у `.window`): профиль, стеклопакет, створки, комплектация. nil — тип не выбран: окно не идёт в смету.
    var window: WindowSpec? = nil
    /// Тип двери (только у `.door`, проём без полотна типа не имеет). nil — тип не выбран: дверь не идёт в смету.
    var door: DoorSpec? = nil
    /// Куда открывалась дверь на скане (лидар видел открытое полотно, `ScanDoors`): true — наружу, false — внутрь;
    /// петли тогда — у `start`. nil — не видно. Выбранный тип двери (`door.opensOut`) важнее.
    var scanOpensOut: Bool? = nil
    var length: Double { start.distance(to: end) }

    /// Своя цена окна или двери по счёту; nil — примерная.
    var ownPrice: OpeningOwnPrice? {
        let price = kind == .window ? window?.ownPrice : kind == .door ? door?.ownPrice : nil
        return price?.isEmpty == false ? price : nil
    }
}

extension PlanSegment {
    /// Мягкое чтение: старые планы — без типов; тип окна или двери, который не читается (испорчен или из новой версии),
    /// пропадает, а сам проём и весь план остаются.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(Kind.self, forKey: .kind)
        start = try c.decode(PlanPoint.self, forKey: .start)
        end = try c.decode(PlanPoint.self, forKey: .end)
        height = try c.decode(Double.self, forKey: .height)
        elevation = try c.decodeIfPresent(Double.self, forKey: .elevation)
        window = (try? c.decodeIfPresent(WindowSpec.self, forKey: .window)) ?? nil
        door = (try? c.decodeIfPresent(DoorSpec.self, forKey: .door)) ?? nil
        scanOpensOut = (try? c.decodeIfPresent(Bool.self, forKey: .scanOpensOut)) ?? nil
    }

    /// Дверь открывается наружу (из комнаты): по выбранному типу, а без типа — как на скане.
    var opensOutward: Bool { kind == .door && (door?.opensOut ?? scanOpensOut ?? false) }

    /// Окно в пол (французское, панорамное, балконный витраж): низ ниже 10 см. Подоконника у него нет, плинтус под ним не идёт.
    var isFloorWindow: Bool { kind == .window && (elevation ?? 0.85) < 0.1 }
    /// Дверь с полотном (не проём без двери): её считают штуками и ставят.
    var isDoorLeaf: Bool { kind == .door }
}

// MARK: - Типы окон и дверей (хранятся в самом проёме плана)

/// Профиль окна.
enum WindowProfile: String, Codable, CaseIterable, Identifiable {
    case pvc, aluminiumWarm, aluminiumCold, wood, woodAluminium, steel

    var id: String { rawValue }
    var title: String {
        switch self {
        case .pvc: return "ПВХ (металлопластик)"
        case .aluminiumWarm: return "Тёплый алюминий"
        case .aluminiumCold: return "Холодный алюминий"
        case .wood: return "Дерево (евробрус)"
        case .woodAluminium: return "Дерево‑алюминий"
        case .steel: return "Сталь"
        }
    }
    /// Стеклопакеты, которые этот профиль держит: холодный алюминий — одинарное стекло или тонкий однокамерный,
    /// тёплые профили — от однокамерного.
    var glazings: [WindowGlazing] {
        switch self {
        case .aluminiumCold: return [.single, .double]
        case .steel: return WindowGlazing.allCases
        case .pvc, .aluminiumWarm, .wood, .woodAluminium: return [.double, .doubleEnergy, .triple]
        }
    }
    /// Обычный выбор для этого профиля: холодный алюминий — одинарное стекло, остальные — двухкамерный.
    var typicalGlazing: WindowGlazing { self == .aluminiumCold ? .single : .triple }
    /// Тяжёлый или дорогой в монтаже профиль: ставится по ставке крупного окна.
    var isHeavy: Bool {
        switch self {
        case .aluminiumWarm, .wood, .woodAluminium, .steel: return true
        case .pvc, .aluminiumCold: return false
        }
    }
    /// English for render prompts.
    var renderNoun: String {
        switch self {
        case .pvc: return "PVC"
        case .aluminiumWarm: return "slim thermally broken aluminium"
        case .aluminiumCold: return "slim aluminium"
        case .wood: return "laminated timber"
        case .woodAluminium: return "timber-aluminium"
        case .steel: return "slim steel"
        }
    }
}

/// Остекление. Как принято в России: «однокамерный» — два стекла, «двухкамерный» — три.
enum WindowGlazing: String, Codable, CaseIterable, Identifiable {
    case single, double, doubleEnergy, triple

    var id: String { rawValue }
    var title: String {
        switch self {
        case .single: return "Одинарное стекло"
        case .double: return "Однокамерный стеклопакет"
        case .doubleEnergy: return "Однокамерный энергосберегающий"
        case .triple: return "Двухкамерный стеклопакет"
        }
    }
    /// Сопротивление теплопередаче, м²·°С/Вт (та же шкала, что в энергоаудите дома).
    var rValue: Double {
        switch self {
        case .single: return 0.18
        case .double: return 0.38
        case .doubleEnergy: return 0.59
        case .triple: return 0.55
        }
    }
    var renderNoun: String {
        switch self {
        case .single: return "single glazing"
        case .double: return "double glazing"
        case .doubleEnergy: return "energy-saving double glazing"
        case .triple: return "triple glazing"
        }
    }
    /// Нужное окну R по ГСОП города: 0,00005 · ГСОП + 0,3 — как в энергоаудите дома (Москва ≈ 0,53, Сочи ≈ 0,36).
    static func requiredR(gsop: Double) -> Double { 0.00005 * max(0, gsop) + 0.3 }
}

/// Створка окна.
enum WindowSash: String, Codable, CaseIterable, Identifiable {
    case fixed, turn, tiltTurn, tilt, slide

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fixed: return "Глухая"
        case .turn: return "Поворотная"
        case .tiltTurn: return "Поворотно‑откидная"
        case .tilt: return "Откидная (фрамуга)"
        case .slide: return "Раздвижная"
        }
    }
    /// Открывается (нужны фурнитура, сетка).
    var opens: Bool { self != .fixed }
    var renderNoun: String {
        switch self {
        case .fixed: return "fixed"
        case .turn: return "side-hung"
        case .tiltTurn: return "tilt-turn"
        case .tilt: return "top-hung transom"
        case .slide: return "sliding"
        }
    }
}

/// Цена окна или двери по счёту, ₽ за штуку: точная, вместо примерной.
struct OpeningOwnPrice: Codable, Hashable {
    /// Само изделие со всем, что выбрано: у окна — фурнитура, подоконник, откосы, отлив, сетки; у двери — полотно с коробкой,
    /// наличники, доборы. nil — примерная цена. Ноль — тоже цена: уже куплено.
    var item: Double? = nil
    /// Установка. nil — примерная цена.
    var install: Double? = nil

    init(item: Double? = nil, install: Double? = nil) {
        self.item = Self.clean(item)
        self.install = Self.clean(install)
    }

    /// Как в счёте: «Окно» и «С установкой». Одна сумма «с установкой» — это и есть вся цена.
    init(item: Double?, withInstall: Double?) {
        guard let whole = Self.clean(withInstall) else { self.init(item: item); return }
        let part = min(Self.clean(item) ?? whole, whole)
        self.init(item: part, install: whole - part)
    }

    /// Поле «С установкой»; nil — установку считаем примерно.
    var withInstall: Double? { install.map { $0 + (item ?? 0) } }
    var isEmpty: Bool { item == nil && install == nil }

    private static func clean(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && (0...100_000_000).contains($0) ? $0 : nil } }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(item: (try? c.decodeIfPresent(Double.self, forKey: .item)) ?? nil, install: (try? c.decodeIfPresent(Double.self, forKey: .install)) ?? nil)
    }
}

/// Тип окна: профиль, остекление, створки слева направо и комплектация.
struct WindowSpec: Codable, Hashable {
    var profile: WindowProfile = .pvc
    var glazing: WindowGlazing = .double
    /// Створки слева направо (вид из комнаты).
    var sashes: [WindowSash] = [.fixed, .tiltTurn]
    /// Цвет снаружи: свободный текст или RAL («антрацит», «RAL 7016»); nil — белый.
    var colorOutside: String? = nil
    /// Подоконник (у окна в пол его нет).
    var sill: Bool = true
    /// Откосы изнутри.
    var slopes: Bool = true
    /// Отлив снаружи.
    var ebb: Bool = true
    /// Москитные сетки на открывающиеся створки.
    var mosquitoNet: Bool = false
    /// Своя цена по счёту; nil — примерная.
    var ownPrice: OpeningOwnPrice? = nil

    /// То же окно без цены: марку в чертеже и ведомости определяет тип, а не счёт.
    var typeOnly: WindowSpec { var copy = self; copy.ownPrice = nil; return copy }

    /// Сколько створок открывается.
    var openingSashes: Int { sashes.filter(\.opens).count }

    /// Цвет снаружи не белый: у ПВХ это ламинация.
    var isColoredOutside: Bool { Self.colorWord(colorOutside) != "white" }

    /// Ширина одной створки окна шириной `windowWidth` (створки делят окно поровну), м.
    func sashWidth(windowWidth: Double) -> Double { max(0, windowWidth) / Double(max(1, sashes.count)) }

    /// Открывающаяся створка шире 90 см — тяжёлая, провисает: стоит разделить импостом.
    func hasHeavySash(windowWidth: Double) -> Bool {
        let swings = sashes.contains { $0 == .turn || $0 == .tiltTurn || $0 == .tilt }
        return swings && sashWidth(windowWidth: windowWidth) > 0.9
    }

    /// Стеклопакет держит тепло для климата с этим ГСОП (допуск 5 %, как в энергоаудите дома).
    func isWarmEnough(gsop: Double) -> Bool { glazing.rValue >= WindowGlazing.requiredR(gsop: gsop) * 0.95 }

    /// Обычная раскладка створок по ширине окна: до 0,9 м — одна открывается; до 1,8 — глухая и открывающаяся;
    /// до 2,7 — три, крайние открываются; шире — четыре. Раздвижные — все створки раздвижные, по 0,8–1,2 м.
    static func typicalSashes(width: Double, opener: WindowSash = .tiltTurn) -> [WindowSash] {
        if opener == .slide {
            return Array(repeating: .slide, count: min(6, max(2, Int((width / 1.0).rounded()))))
        }
        let open = opener == .fixed ? WindowSash.tiltTurn : opener
        if width <= 0.9 { return [open] }
        if width <= 1.8 { return [.fixed, open] }
        if width <= 2.7 { return [open, .fixed, open] }
        return [open, .fixed, .fixed, open]
    }

    /// English phrase for render prompts, e.g. "white PVC frames, triple glazing, 2 sashes (fixed, tilt-turn)".
    var renderPhrase: String {
        let outside = Self.colorWord(colorOutside)
        // У ПВХ цвет — ламинация снаружи, изнутри рама белая; алюминий, сталь и дерево окрашены целиком.
        let frames = profile == .pvc
            ? "white PVC frames" + (outside == "white" ? "" : " (\(outside) laminated outside)")
            : "\(outside) \(profile.renderNoun) frames"
        let list = sashes.isEmpty ? [WindowSash.fixed] : sashes
        let sashText = list.count == 1
            ? "\(list[0].renderNoun) sash"
            : "\(list.count) sashes (\(list.map(\.renderNoun).joined(separator: ", ")))"
        return "\(frames), \(glazing.renderNoun), \(sashText)"
    }

    /// Цвет из свободного текста — по-английски для рендера; "white", если не указан.
    static func colorWord(_ text: String?) -> String {
        let value = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = value.lowercased()
        guard !lower.isEmpty else { return "white" }
        let table: [(keys: [String], word: String)] = [
            (["антрац", "7016", "anthracite"], "anthracite grey"),
            (["черн", "чёрн", "9005", "black"], "black"),
            (["бел", "9016", "9003", "9010", "white"], "white"),
            (["сер", "7040", "grey", "gray"], "grey"),
            (["золот", "дуб", "oak"], "golden oak"),
            (["орех", "walnut"], "walnut"),
            (["коричн", "8017", "8019", "brown"], "brown"),
            (["крем", "слонов", "9001", "cream"], "cream"),
            (["бронз", "bronze"], "bronze"),
        ]
        if let match = table.first(where: { row in row.keys.contains { lower.contains($0) } }) { return match.word }
        return "\(value)-coloured"
    }
}

extension WindowSpec {
    /// Мягкое чтение: поле, которого нет или которое не читается, получает значение по умолчанию; незнакомая створка — глухая.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        profile = value(.profile, WindowProfile.pvc)
        glazing = value(.glazing, WindowGlazing.double)
        let names: [String]? = (try? c.decodeIfPresent([String].self, forKey: .sashes)) ?? nil
        sashes = names.map { list in list.map { WindowSash(rawValue: $0) ?? .fixed } } ?? [.fixed, .tiltTurn]
        colorOutside = (try? c.decodeIfPresent(String.self, forKey: .colorOutside)) ?? nil
        sill = value(.sill, true)
        slopes = value(.slopes, true)
        ebb = value(.ebb, true)
        mosquitoNet = value(.mosquitoNet, false)
        ownPrice = (try? c.decodeIfPresent(OpeningOwnPrice.self, forKey: .ownPrice)) ?? nil
    }
}

/// Вид двери.
enum DoorKind: String, Codable, CaseIterable, Identifiable {
    case interior, entrance, balcony, sliding, pocket

    var id: String { rawValue }
    var title: String {
        switch self {
        case .interior: return "Межкомнатная"
        case .entrance: return "Входная"
        case .balcony: return "Балконная"
        case .sliding: return "Раздвижная"
        case .pocket: return "Пенал (в стену)"
        }
    }
    /// Материалы, из которых такие двери делают (первый — обычный выбор).
    var materials: [DoorMaterial] {
        switch self {
        case .interior: return [.ecoVeneer, .laminate, .enamel, .veneer, .solidWood, .glass, .pvc, .aluminium]
        case .sliding: return [.ecoVeneer, .laminate, .enamel, .veneer, .solidWood, .glass, .aluminium]
        case .pocket: return [.ecoVeneer, .laminate, .enamel, .veneer, .solidWood, .glass]
        case .entrance: return [.steel, .laminate, .ecoVeneer, .enamel, .veneer, .steelThermo, .pvc, .aluminium, .solidWood]
        case .balcony: return [.pvc, .aluminium, .solidWood]
        }
    }
    var defaultMaterial: DoorMaterial { materials.first ?? .ecoVeneer }
    /// Полотно в коробке на петлях (у раздвижной и пенала — на роликах).
    var isInteriorFamily: Bool { self == .interior || self == .sliding || self == .pocket }
}

/// Материал полотна (у входной — отделка панели или вся дверь).
enum DoorMaterial: String, Codable, CaseIterable, Identifiable {
    case laminate, ecoVeneer, veneer, solidWood, enamel, glass, steel, steelThermo, pvc, aluminium

    var id: String { rawValue }
    var title: String {
        switch self {
        case .laminate: return "Ламинат"
        case .ecoVeneer: return "Экошпон"
        case .veneer: return "Шпон"
        case .solidWood: return "Массив"
        case .enamel: return "Эмаль"
        case .glass: return "Стекло"
        case .steel: return "Металл"
        case .steelThermo: return "Металл с терморазрывом"
        case .pvc: return "ПВХ"
        case .aluminium: return "Алюминий"
        }
    }
    var renderNoun: String {
        switch self {
        case .laminate: return "laminated leaf"
        case .ecoVeneer: return "eco-veneer leaf"
        case .veneer: return "natural wood veneer leaf"
        case .solidWood: return "solid wood leaf"
        case .enamel: return "smooth painted enamel leaf"
        case .glass: return "frameless tempered glass leaf"
        case .steel: return "steel leaf"
        case .steelThermo: return "thermally broken steel leaf"
        case .pvc: return "white PVC frame with glass"
        case .aluminium: return "aluminium frame with glass"
        }
    }
}

/// Тип двери: вид, материал, створки, открывание и комплектация.
struct DoorSpec: Codable, Hashable {
    var kind: DoorKind = .interior
    var material: DoorMaterial = .ecoVeneer
    /// Створки: 1 или 2.
    var leaves: Int = 1
    /// Открывается наружу (из комнаты).
    var opensOut: Bool = false
    var threshold: Bool = false
    /// Доборы, см: насколько стена толще коробки; nil — без доборов.
    var extensionCm: Double? = nil
    /// Наличники с двух сторон (у входной — наличник и откосы изнутри).
    var trimBothSides: Bool = true
    /// Своя цена по счёту; nil — примерная.
    var ownPrice: OpeningOwnPrice? = nil

    /// Та же дверь без цены — как `WindowSpec.typeOnly`.
    var typeOnly: DoorSpec { var copy = self; copy.ownPrice = nil; return copy }

    /// Доборы считают планками по 100 мм шириной и 2070 мм длиной: две стойки и верх; шире 10 см — по две планки на место.
    var extensionPlanks: Int {
        guard let centimetres = extensionCm, centimetres.isFinite, centimetres > 0.4 else { return 0 }
        return 3 * max(1, Int((centimetres / 10 - 1e-9).rounded(.up)))
    }

    /// Ширина полотна под проём (коробка 25–30 мм с каждой стороны и монтажные зазоры): 600/700/800/900 мм;
    /// nil — проём нестандартный (полотно на заказ или расширение проёма).
    static func suggestedLeafMM(openingMM: Int) -> Int? {
        let free = openingMM - 75
        // Уже 665 мм не встаёт даже полотно 600 с коробкой — такой проём нестандартный, как и шире 1015 мм.
        guard free <= 940 else { return nil }
        return [600, 700, 800, 900].last { $0 <= free + 10 }
    }

    /// Доборы для стены толщиной `wallThickness` м: стена минус коробка 70 мм, см, с округлением вверх; nil — не нужны.
    static func suggestedExtensionCm(wallThickness: Double) -> Double? {
        guard wallThickness.isFinite else { return nil }
        let extra = wallThickness * 100 - 7
        guard extra > 0.5 else { return nil }
        // 0,29 м · 100 = 28,999…: без допуска шум округления даёт лишний сантиметр.
        return (extra - 1e-6).rounded(.up)
    }

    /// English phrase for render prompts, e.g. "interior swing door, eco-veneer leaf, casings on both sides".
    var renderPhrase: String {
        let double = leaves >= 2 ? "double-leaf " : ""
        var parts: [String]
        switch kind {
        case .interior: parts = ["\(double)interior swing door", material.renderNoun]
        case .entrance: parts = ["\(double)entrance door", material.renderNoun]
        case .balcony: parts = ["glazed \(double)balcony door", material.renderNoun]
        case .sliding: parts = ["\(double)sliding door on a wall-mounted track", material.renderNoun]
        case .pocket: parts = ["\(double)pocket door sliding into the wall", material.renderNoun]
        }
        if kind != .balcony { parts.append(trimBothSides ? "casings on both sides" : "casing on one side") }
        if threshold { parts.append("with a threshold") }
        return parts.joined(separator: ", ")
    }
}

extension DoorSpec {
    /// Мягкое чтение, как у `WindowSpec`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        kind = value(.kind, DoorKind.interior)
        material = value(.material, DoorMaterial.ecoVeneer)
        leaves = max(1, min(2, value(.leaves, 1)))
        opensOut = value(.opensOut, false)
        threshold = value(.threshold, false)
        extensionCm = (try? c.decodeIfPresent(Double.self, forKey: .extensionCm)) ?? nil
        trimBothSides = value(.trimBothSides, true)
        ownPrice = (try? c.decodeIfPresent(OpeningOwnPrice.self, forKey: .ownPrice)) ?? nil
    }
}

/// Maps the room's own plan coordinates to the scan (apartment) coordinates:
/// turn by `rotation` (radians, x towards y — clockwise on screen) about the origin, then move by (x, y).
struct PlanPlacement: Codable, Hashable {
    var x: Double
    var y: Double
    var rotation: Double

    static let identity = PlanPlacement(x: 0, y: 0, rotation: 0)

    func apply(_ point: PlanPoint) -> PlanPoint {
        let c = cos(rotation), s = sin(rotation)
        return PlanPoint(x: point.x * c - point.y * s + x, y: point.x * s + point.y * c + y)
    }

    /// Обратно: точка в координатах скана → в координатах комнаты.
    func unapply(_ point: PlanPoint) -> PlanPoint {
        let c = cos(rotation), s = sin(rotation)
        let dx = point.x - x, dy = point.y - y
        return PlanPoint(x: dx * c + dy * s, y: -dx * s + dy * c)
    }

    /// Placement after the room's coordinates were turned by `angle` and then moved by `shift`.
    func undoing(rotation angle: Double, thenShift shift: PlanPoint) -> PlanPlacement {
        // new = R(angle)·old + shift  →  old = R(−angle)·(new − shift)  →  scan = R(rotation − angle)·(new − shift) + (x, y)
        let turn = rotation - angle
        let c = cos(turn), s = sin(turn)
        return PlanPlacement(x: x - (shift.x * c - shift.y * s), y: y - (shift.x * s + shift.y * c), rotation: turn)
    }
}

/// «3D‑модель как есть»: цветная модель комнаты со скана. Файлы лежат в папке `folder` рядом со сканами комнат;
/// модель записана в координатах плана на момент сборки, `pose` переводит её в нынешние (план могли повернуть или сдвинуть).
struct RoomScan3D: Codable, Hashable {
    var folder: String
    var pose: PlanPlacement = .identity
    var createdAt = Date()
    /// Доля стен, пола и потолка, снятая в цвете, 0…1.
    var seen: Double = 0
    /// Сколько предметов в слоях (мебель, техника, сантехника, остальное) — для подписи без чтения файла.
    var items: Int = 0

    /// Та же модель после того, как координаты плана повернули на `turn` и сдвинули на `shift`.
    func moved(turn: Double, shift: PlanPoint) -> RoomScan3D {
        let c = cos(turn), s = sin(turn)
        var copy = self
        copy.pose = PlanPlacement(x: pose.x * c - pose.y * s + shift.x, y: pose.x * s + pose.y * c + shift.y, rotation: pose.rotation + turn)
        return copy
    }
}

struct PlanObject: Codable, Identifiable {
    var id = UUID()
    var name: String
    var center: PlanPoint
    var width: Double
    var depth: Double
    /// Radians, clockwise in plan coordinates.
    var rotation: Double
    /// Высота по скану, м (нет — у старых сканов и предметов, добавленных руками).
    var height: Double? = nil
}

/// Колонна или пилон: часть здания от пола до потолка. Её не двигает дизайн и не убирает «С дизайном»:
/// мебель обходит её, отделка считает её стороны, прогулка в неё не проходит.
/// Прямоугольная (`box`) — как предмет: `width` вдоль своей оси x, `depth` — вдоль y, `rotation` — радианы, как у `PlanObject`.
/// Круглая (`round`) — `width` = `depth` = диаметр. Пилон у стены (`attached`) стоит одной стороной (−y) вплотную к стене.
struct PlanColumn: Codable, Identifiable, Hashable {
    enum Shape: String, Codable { case box, round }
    /// Откуда взялась: нашёл скан или поставил человек.
    enum Source: String, Codable { case scan, manual }

    var id = UUID()
    var shape: Shape = .box
    var center: PlanPoint
    var width: Double
    var depth: Double
    var rotation: Double = 0
    var attached = false
    var source: Source = .manual
    /// Скан видел не все стороны — размер стоит сверить рулеткой (на плане — «?»).
    var needsCheck = false

    init(id: UUID = UUID(), shape: Shape = .box, center: PlanPoint, width: Double, depth: Double, rotation: Double = 0,
         attached: Bool = false, source: Source = .manual, needsCheck: Bool = false) {
        self.id = id
        self.shape = shape
        self.center = center
        self.width = width
        self.depth = shape == .round ? width : depth
        self.rotation = rotation
        self.attached = attached
        self.source = source
        self.needsCheck = needsCheck
    }

    /// Мягкое чтение: поля, которых нет в старых сохранениях, получают значения по умолчанию.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        shape = try c.decodeIfPresent(Shape.self, forKey: .shape) ?? .box
        center = try c.decode(PlanPoint.self, forKey: .center)
        width = try c.decode(Double.self, forKey: .width)
        depth = try c.decodeIfPresent(Double.self, forKey: .depth) ?? width
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        attached = try c.decodeIfPresent(Bool.self, forKey: .attached) ?? false
        source = try c.decodeIfPresent(Source.self, forKey: .source) ?? .manual
        needsCheck = try c.decodeIfPresent(Bool.self, forKey: .needsCheck) ?? false
    }

    /// Прямоугольник колонны (у круглой — описанный квадрат).
    var rect: PlanRect { PlanRect(center: center, width: width, depth: depth, rotation: rotation) }

    /// Контур на плане: четыре угла или 24 точки окружности.
    var footprint: [PlanPoint] {
        guard shape == .round else { return rect.corners }
        let radius = width / 2
        return (0..<24).map { index in
            let angle = Double(index) / 24 * 2 * .pi + rotation
            return center + PlanPoint(x: cos(angle), y: sin(angle)) * radius
        }
    }

    /// Площадь, которую колонна занимает на полу, м².
    var area: Double { shape == .round ? .pi * width * width / 4 : width * depth }

    /// Длина сторон самой колонны, которые видно из комнаты (у пилона сторона у стены не считается), м. Сколько колонны
    /// прибавляют к стенам и плинтусу комнаты — `FloorPlan.columnsPerimeter`: полосы стен за ними не отделываются.
    var exposedPerimeter: Double {
        if shape == .round { return .pi * width }
        return attached ? width + depth * 2 : (width + depth) * 2
    }

    /// Точка внутри колонны (или ближе `margin` к ней).
    func contains(_ point: PlanPoint, margin: Double = 0) -> Bool {
        shape == .round ? point.distance(to: center) <= width / 2 + margin : rect.contains(point, margin: margin)
    }

    /// 0 внутри, иначе кратчайшее расстояние до колонны.
    func distance(to point: PlanPoint) -> Double {
        shape == .round ? max(0, point.distance(to: center) - width / 2) : rect.distance(to: point)
    }

    /// Стороны контура — отрезками (для прогулки, проверок расстановки, чертежей).
    var edges: [(PlanPoint, PlanPoint)] {
        let points = footprint
        return points.indices.map { (points[$0], points[($0 + 1) % points.count]) }
    }

    /// Та же колонна, повёрнутая на `turn` радиан вокруг начала координат и сдвинутая на `shift`.
    func moved(turn: Double, shift: PlanPoint) -> PlanColumn {
        let c = cos(turn), s = sin(turn)
        var column = self
        column.center = PlanPoint(x: center.x * c - center.y * s + shift.x, y: center.x * s + center.y * c + shift.y)
        column.rotation = rotation + turn
        return column
    }
}

// MARK: - Turned rectangles (furniture footprints, door swings, clearances)

/// Rectangle turned in the plan: `width` along its own x axis, `depth` along its own y axis,
/// `rotation` in radians (x towards y — clockwise on screen). Same convention as `DesignFurniture`.
struct PlanRect: Hashable {
    var center: PlanPoint
    var width: Double
    var depth: Double
    var rotation: Double

    var axisX: PlanPoint { PlanPoint(x: cos(rotation), y: sin(rotation)) }
    var axisY: PlanPoint { PlanPoint(x: -sin(rotation), y: cos(rotation)) }
    /// Corners in order: back-left, back-right, front-right, front-left (front = +y of the rectangle).
    var corners: [PlanPoint] {
        let ax = axisX * (width / 2), ay = axisY * (depth / 2)
        return [center - ax - ay, center + ax - ay, center + ax + ay, center - ax + ay]
    }
    var edges: [(PlanPoint, PlanPoint)] { let c = corners; return (0..<4).map { (c[$0], c[($0 + 1) % 4]) } }

    /// The same rectangle grown (positive) or shrunk (negative) on every side.
    func grown(by amount: Double) -> PlanRect {
        PlanRect(center: center, width: max(0.001, width + amount * 2), depth: max(0.001, depth + amount * 2), rotation: rotation)
    }

    func contains(_ point: PlanPoint, margin: Double = 0) -> Bool {
        let d = point - center
        return abs(d.dot(axisX)) <= width / 2 + margin && abs(d.dot(axisY)) <= depth / 2 + margin
    }

    /// 0 inside, otherwise the shortest distance to the rectangle.
    func distance(to point: PlanPoint) -> Double {
        let d = point - center
        let ox = max(0, abs(d.dot(axisX)) - width / 2), oy = max(0, abs(d.dot(axisY)) - depth / 2)
        return hypot(ox, oy)
    }

    /// Interiors overlap (rectangles that only touch do not).
    func overlaps(_ other: PlanRect) -> Bool {
        for axis in [axisX, axisY, other.axisX, other.axisY] {
            let a = corners.map { $0.dot(axis) }, b = other.corners.map { $0.dot(axis) }
            if (a.max() ?? 0) <= (b.min() ?? 0) + 1e-9 || (b.max() ?? 0) <= (a.min() ?? 0) + 1e-9 { return false }
        }
        return true
    }

    func crosses(_ a: PlanPoint, _ b: PlanPoint) -> Bool {
        if contains(a, margin: -1e-9) || contains(b, margin: -1e-9) { return true }
        return edges.contains { PlanMath.segmentsCross($0.0, $0.1, a, b) }
    }
}

enum PlanMath {
    /// Even–odd rule; points exactly on the boundary may go either way.
    static func contains(_ polygon: [PlanPoint], _ point: PlanPoint) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > point.y) != (b.y > point.y), point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// Twice the signed area: positive when the points go clockwise on screen (y down).
    static func signedArea2(_ polygon: [PlanPoint]) -> Double {
        guard polygon.count >= 3 else { return 0 }
        return polygon.indices.reduce(0) { sum, i in sum + polygon[i].cross(polygon[(i + 1) % polygon.count]) }
    }

    /// Proper crossing of two segments (touching at an end point does not count).
    static func segmentsCross(_ a: PlanPoint, _ b: PlanPoint, _ c: PlanPoint, _ d: PlanPoint) -> Bool {
        let d1 = (b - a).cross(c - a), d2 = (b - a).cross(d - a)
        let d3 = (d - c).cross(a - c), d4 = (d - c).cross(b - c)
        return ((d1 > 1e-12 && d2 < -1e-12) || (d1 < -1e-12 && d2 > 1e-12)) && ((d3 > 1e-12 && d4 < -1e-12) || (d3 < -1e-12 && d4 > 1e-12))
    }

    static func distance(_ point: PlanPoint, toSegment a: PlanPoint, _ b: PlanPoint) -> Double {
        let ab = b - a
        let lengthSquared = ab.dot(ab)
        guard lengthSquared > 1e-12 else { return point.distance(to: a) }
        let t = max(0, min(1, (point - a).dot(ab) / lengthSquared))
        return point.distance(to: a + ab * t)
    }

    /// Interiors of two convex polygons overlap (separating axis test; touching does not count).
    static func convexOverlap(_ a: [PlanPoint], _ b: [PlanPoint]) -> Bool {
        guard a.count >= 3, b.count >= 3 else { return false }
        for polygon in [a, b] {
            for i in polygon.indices {
                let p = polygon[i], q = polygon[(i + 1) % polygon.count]
                let axis = PlanPoint(x: p.y - q.y, y: q.x - p.x)
                guard axis.length > 1e-12 else { continue }
                let pa = a.map { $0.dot(axis) }, pb = b.map { $0.dot(axis) }
                if (pa.max() ?? 0) <= (pb.min() ?? 0) + 1e-9 || (pb.max() ?? 0) <= (pa.min() ?? 0) + 1e-9 { return false }
            }
        }
        return true
    }

    /// The whole rectangle is inside the polygon: corners inside, no wall crosses it, no corner of the room pokes into it.
    static func polygon(_ polygon: [PlanPoint], contains rect: PlanRect) -> Bool {
        guard rect.corners.allSatisfy({ contains(polygon, $0) }) else { return false }
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            if rect.contains(a, margin: -1e-6) { return false }
            if rect.edges.contains(where: { segmentsCross($0.0, $0.1, a, b) }) { return false }
        }
        return true
    }
}
