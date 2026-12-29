import Foundation

// MARK: - Калькулятор без лишних вопросов: что спросить, что подставлено, что взять из обмера
// Чистый Foundation (Tests/RepairQuote). Поля и формулы — Calculator.swift, площади комнаты — RoomMaterials.surfaces.

/// Что облицовывают в комнате: у плитки площадь бывает и пола, и стен.
enum CalculatorSurface: String, CaseIterable, Identifiable {
    case floor, walls
    var id: String { rawValue }
    /// Ключ каталога строк.
    var title: String { self == .floor ? "Пол" : "Стены" }
}

extension CalculationKind {
    /// Под «Уточнить»: расход, упаковка, запас и мелкие размеры — обычные уже подставлены. На виду остаются размеры и цена.
    var refineFields: Set<String> {
        let common: Set<String> = ["reserve", "consumption", "package"]
        switch self {
        case .masonry: return common.union(["blockLength", "blockHeight", "joint"])
        case .tiles: return common.union(["glue", "glueBag"])
        case .rebar: return common.union(["stock"])
        case .roof: return common.union(["overhang"])
        case .concreteMix: return common.union(["sand", "gravel", "water"])
        case .drywall: return common.union(["sheetLength", "sheetWidth", "screws"])
        case .fence: return common.union(["sheetWidth", "postStep", "rails", "postDepth", "hole"])
        case .wallpaper: return common.union(["rollWidth", "rollLength", "rapport"])
        case .laminate: return common.union(["underlay"])
        case .skirting: return common.union(["plank", "corners"])
        case .waterproofing: return common.union(["upturn", "shower", "coats"])
        case .electricPoints: return common.union(["cable"])
        case .archRoof: return common.union(["sheetWidth", "sheetLength"])
        case .slab, .strip, .piles, .insulation, .screed, .plaster, .paint, .selfLeveling, .slopes, .primer: return common
        }
    }

    /// Размеры, которые человек вписывает сам, — в порядке полей.
    var sizeFields: [FieldSpec] { fields.filter { !refineFields.contains($0.id) && $0.id != "price" && $0.id != "labor" } }

    /// Своих размеров ещё нет: ответ на экране — пример («Пример для 25 м², впишите свои»).
    func isExample(_ values: [String: String]) -> Bool {
        sizeFields.allSatisfy { (values[$0.id] ?? $0.initial).trimmingCharacters(in: .whitespaces) == $0.initial }
    }

    /// Главный размер примера: «25 м²», «10 м» (единица — ключ, на экран — `.tr`).
    var exampleSize: (value: String, unit: String)? { sizeFields.first.map { ($0.initial, $0.unit) } }

    /// Что выбрать перед «Взять из обмера»; пусто — выбирать нечего.
    var surfaces: [CalculatorSurface] { self == .tiles ? CalculatorSurface.allCases : [] }

    /// «Взять из обмера»: поля, которые знает план комнаты; nil — этот калькулятор не про комнату (фундамент, крыша, забор).
    func values(from plan: FloorPlan, surface: CalculatorSurface = .floor) -> [String: String]? {
        let s = RoomMaterials.surfaces(plan)
        let numbers: [String: Double]
        switch self {
        case .screed, .selfLeveling: numbers = ["area": s.floor]
        case .tiles: numbers = ["area": surface == .floor ? s.floor : s.wallsNet]
        case .laminate: numbers = ["area": s.floor, "perimeter": s.perimeter, "doors": s.doorsWidth]
        case .skirting: numbers = ["perimeter": s.perimeter, "doors": s.doorsWidth]
        case .waterproofing:
            let shower = RoomWorks.suggested(for: RoomKind.detect(plan: plan, proposal: plan.chosenProposal)).showerZone
            numbers = ["area": s.floor, "perimeter": s.perimeter, "shower": shower ? RoomMaterials.showerWalls : 0]
        // Проёмы калькулятор вычитает сам.
        case .plaster, .paint, .drywall: numbers = ["area": s.wallsGross, "openings": s.openings]
        case .primer: numbers = ["area": s.wallsNet]
        case .wallpaper:
            let gaps = plan.segments.filter { $0.kind != .wall }.reduce(0) { $0 + $1.length }
            numbers = ["perimeter": s.perimeter, "height": s.height, "openings": gaps]
        case .slopes:
            let windows = plan.windowsOnly
            guard !windows.isEmpty else { return nil }
            // Окна разные — берём средние: общая длина откосов та же.
            let count = Double(windows.count)
            numbers = ["width": windows.reduce(0) { $0 + $1.length } / count, "height": windows.reduce(0) { $0 + $1.height } / count, "count": count]
        case .electricPoints:
            let design = plan.chosenProposal
            let electric = ElectricPlanner.plan(for: plan, proposal: design, room: RoomKind.detect(plan: plan, proposal: design))
            numbers = ["sockets": Double(electric.sockets.count + electric.unplaced.count), "switches": Double(electric.switches.count), "lights": Double(electric.lights.count)]
        case .slab, .strip, .piles, .concreteMix, .rebar, .masonry, .roof, .insulation, .fence, .archRoof: return nil
        }
        // Комната без размеров — подставлять нечего.
        guard numbers.values.allSatisfy({ $0.isFinite }), numbers.values.contains(where: { $0 > 0.01 }) else { return nil }
        return numbers.mapValues { CalculationEngine.inputText((max(0, $0) * 100).rounded() / 100) }
    }
}

// MARK: - Плитка: размер, диагональ и затирка

/// Готовые размеры плитки с обычной упаковкой, запас на диагональ и сколько нужно затирки.
enum TileCalc {
    struct Size: Hashable, Identifiable {
        let width: Double
        let height: Double
        /// Площадь в упаковке, м².
        let pack: Double
        var id: String { title }
        /// «60×60», см.
        var title: String { "\(Int(width))×\(Int(height))" }
    }

    static let sizes = [Size(width: 20, height: 20, pack: 1.04), Size(width: 30, height: 30, pack: 1.08), Size(width: 30, height: 60, pack: 1.44),
                        Size(width: 60, height: 60, pack: 1.44), Size(width: 60, height: 120, pack: 1.44)]
    /// Под этим ключом размер лежит рядом с полями расчёта; пустая строка — «Другой».
    static let key = "tileSize"

    /// Выбранный размер. Расчёт сохранили до появления размеров — узнаём по упаковке; своя упаковка — nil, «Другой».
    static func size(_ values: [String: String]) -> Size? {
        if let title = values[key] { return sizes.first { $0.title == title } }
        guard let pack = CalculationEngine.parse(values["package"] ?? "") else { return nil }
        return sizes.last { abs($0.pack - pack) < 0.001 && $0.height <= 60 }
    }

    /// Запас на подрезку, %: прямо и по диагонали.
    static let straight = 10.0, diagonal = 25.0

    /// Плитка и шов, на которые считаем затирку, мм.
    static let thickness = 9.0, joint = 2.0

    /// Затирка, кг, — как в материалах комнаты, запас 10 % уже внутри. `area` — площадь укладки без запаса, м².
    static func groutKg(area: Double, size: Size) -> Double {
        guard area > 0, size.width > 0, size.height > 0 else { return 0 }
        return (area * RoomMaterials.groutRate(widthMM: size.width * 10, lengthMM: size.height * 10, thicknessMM: thickness, jointMM: joint) * 10).rounded() / 10
    }
}
