import Foundation

// MARK: - Картинка калькулятора: стопка покупки, линейка под размером, плитка на стене
// Чистый Foundation (Tests/RepairQuote). Рисует Views/CalculatorPictures.swift.

/// Стопка того, что привезут: мешки, пачки, рулоны.
struct MaterialPile: Equatable, Sendable {
    enum Shape: String, CaseIterable, Sendable { case bag, pack, roll, can, sheet, bar, block, mixer }

    let shape: Shape
    /// Сколько купить.
    let count: Int
    /// Сколько штук в одной нарисованной: 120 мешков — это 12 рисунков по 10.
    let each: Int

    /// Больше на рисунке не различить.
    static let most = 18

    init(shape: Shape, count: Int) {
        self.shape = shape
        self.count = max(0, count)
        let steps = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1_000, 2_000, 5_000, 10_000, 100_000, 1_000_000]
        let most = shape == .mixer ? 6 : Self.most
        each = steps.first { Int((Double(max(0, count)) / Double($0)).rounded(.up)) <= most } ?? 1_000_000
    }

    var shown: Int { count == 0 ? 0 : Int((Double(count) / Double(each)).rounded(.up)) }

    /// Сколько в ряду: широкое — меньше.
    var perRow: Int {
        switch shape {
        case .bag, .pack, .can: return 6
        case .roll, .block: return 7
        case .sheet, .bar: return 1
        case .mixer: return 3
        }
    }

    /// Ряды снизу вверх: 14 мешков — 6, 6 и 2.
    var rows: [Int] {
        guard shown > 0 else { return [] }
        let full = shown / perRow, rest = shown % perRow
        return Array(repeating: perRow, count: full) + (rest > 0 ? [rest] : [])
    }

    /// Строка расчёта, которую везут из магазина, — по ней стопка и главное число.
    static func line(_ kind: CalculationKind) -> (label: String, shape: Shape)? {
        switch kind {
        case .plaster, .screed, .selfLeveling: return ("Мешки к покупке", .bag)
        case .concreteMix: return ("Мешки цемента", .bag)
        case .masonry: return ("Блоки с запасом", .block)
        case .paint: return ("Банки к покупке", .can)
        case .primer: return ("Канистры к покупке", .can)
        case .waterproofing: return ("Вёдра к покупке", .can)
        case .tiles, .laminate, .insulation: return ("Упаковки к покупке", .pack)
        case .wallpaper: return ("Рулоны к покупке", .roll)
        case .skirting: return ("Планки к покупке", .bar)
        case .rebar: return ("Прутков к покупке", .bar)
        case .drywall: return ("Листы с запасом", .sheet)
        case .slopes: return ("Сэндвич‑панели 3 × 1,5 м", .sheet)
        case .archRoof: return ("Листы к покупке", .sheet)
        case .fence: return ("Листы профнастила", .sheet)
        case .slab, .strip, .piles: return ("Бетон с запасом", .mixer)
        case .roof, .electricPoints: return nil
        }
    }

    /// Бетона в одной машине, м³.
    static let mixer = 7.0

    static func make(_ kind: CalculationKind, _ result: CalculationResult) -> MaterialPile? {
        guard let line = line(kind), let value = result.lines.first(where: { $0.label == line.label })?.value, value.isFinite, value > 0, value < 1e9 else { return nil }
        return MaterialPile(shape: line.shape, count: Int((line.shape == .mixer ? value / mixer : value).rounded(.up)))
    }

    /// «14 мешков» по‑русски: слово к числу. nil — единица остаётся своей (м³).
    static func noun(_ kind: CalculationKind, _ n: Int) -> String? {
        func form(_ one: String, _ few: String, _ many: String) -> String {
            let hundred = abs(n) % 100, ten = hundred % 10
            if (11...14).contains(hundred) { return many }
            return ten == 1 ? one : (2...4).contains(ten) ? few : many
        }
        switch kind {
        case .plaster, .screed, .selfLeveling, .concreteMix: return form("мешок", "мешка", "мешков")
        case .masonry: return form("блок", "блока", "блоков")
        case .paint: return form("банка", "банки", "банок")
        case .primer: return form("канистра", "канистры", "канистр")
        case .waterproofing: return form("ведро", "ведра", "вёдер")
        case .tiles, .laminate, .insulation: return form("пачка", "пачки", "пачек")
        case .wallpaper: return form("рулон", "рулона", "рулонов")
        case .skirting: return form("планка", "планки", "планок")
        case .rebar: return form("пруток", "прутка", "прутков")
        case .drywall, .archRoof, .fence: return form("лист", "листа", "листов")
        case .slopes: return form("панель", "панели", "панелей")
        case .slab, .strip, .piles, .roof, .electricPoints: return nil
        }
    }

    /// Главная строка расчёта: что везут, а без этого — первая величина.
    static func main(_ kind: CalculationKind, _ result: CalculationResult) -> ResultLine? {
        result.lines.first { $0.label == line(kind)?.label } ?? result.purchasableLines(for: kind).first ?? result.lines.first
    }
}

extension RulerScale {
    /// Линейка под размером калькулятора. Точное число вписывают — оно может лежать и между делениями, и за краем.
    static func field(_ kind: CalculationKind, _ field: FieldSpec) -> RulerScale {
        let zero = field.allowsZero ? 0.0 : nil
        switch field.unit {
        case "м²":
            if field.id == "openings" { return RulerScale(low: 0, high: 100, step: 0.5, major: 10) }
            return RulerScale(low: zero ?? 1, high: 500, step: 1)
        case "м³": return RulerScale(low: zero ?? 0.5, high: 100, step: 0.5)
        case "°": return RulerScale(low: 5, high: 70, step: 1)
        case "мм":
            switch (kind, field.id) {
            case (.plaster, _), (.selfLeveling, _): return RulerScale(low: 1, high: 60, step: 1)
            case (.screed, _): return RulerScale(low: 20, high: 200, step: 5)
            case (.rebar, _): return RulerScale(low: 6, high: 40, step: 2, major: 5, pitch: 14)
            case (.strip, "height"): return RulerScale(low: 300, high: 2_500, step: 50)
            default: return RulerScale(low: 20, high: 1_000, step: 10)
            }
        case "шт.":
            if ["layers", "coats"].contains(field.id) { return RulerScale(low: 1, high: 6, step: 1, major: 1, pitch: 48) }
            return RulerScale(low: zero ?? 1, high: 200, step: 1)
        case "м":
            let long = ["fence.length", "strip.length", "masonry.length", "skirting.perimeter"].contains(kind.rawValue + "." + field.id)
            return long ? RulerScale(low: 1, high: 300, step: 0.5) : RulerScale(low: zero ?? 0.1, high: 40, step: 0.1)
        default: return RulerScale(low: zero ?? 1, high: 100, step: 1)
        }
    }
}

/// Стена (или прямоугольный пол) под плитку: раскладку двигают пальцем вбок, у краёв видно, какие выйдут подрезки.
struct TileWall: Equatable, Sendable {
    struct Hole: Equatable, Sendable { let from: Double, bottom: Double, to: Double, top: Double }

    var width: Double
    var height: Double
    var holes: [Hole] = []

    static let joint = 0.002
    /// Уже пяти сантиметров полоску трудно отрезать, и её видно.
    static let narrow = 0.05

    /// Площадь без окон и дверей, м².
    var area: Double {
        max(0, width * height - holes.reduce(0) { $0 + max(0, min($1.to, width) - max($1.from, 0)) * max(0, min($1.top, height) - max($1.bottom, 0)) })
    }

    /// Рисунок: плиток столько, что их видно. Мелкая плитка на огромной стене — уже сплошная сетка.
    func fits(_ tile: TileCalc.Size) -> Bool {
        width > 0.05 && height > 0.05 && width * height / max(0.0001, tile.width * tile.height / 10_000) <= 1_500
    }

    /// `shift` — где начинается первая целая плитка, м; nil — как лучше.
    func layout(_ tile: TileCalc.Size, shift: Double? = nil) -> TileLayout {
        TileLayout.wall(length: width, height: height, holes: holes.map { ($0.from, $0.bottom, $0.to, $0.top) },
                        tile: TileSize(width: tile.width / 100, length: tile.height / 100), joint: Self.joint, offset: shift)
    }

    /// Крайние подрезки слева и справа, м; 0 — край попал на шов.
    func sides(_ tile: TileCalc.Size, shift: Double) -> (left: Double, right: Double) {
        let size = tile.width / 100, module = size + Self.joint
        func rest(_ value: Double) -> Double { let r = value.truncatingRemainder(dividingBy: module); return r < 0 ? r + module : r }
        let left = max(0, rest(shift) - Self.joint), right = min(size, rest(width - shift))
        return (left < 0.0005 || left > size - 0.0005 ? 0 : left, right < 0.0005 || right > size - 0.0005 ? 0 : right)
    }

    /// Верхний ряд под потолком, м; 0 — целый.
    func top(_ tile: TileCalc.Size) -> Double {
        let size = tile.height / 100, rest = height.truncatingRemainder(dividingBy: size + Self.joint)
        return rest < 0.0005 || rest > size - 0.0005 ? 0 : rest
    }

    enum Trouble: Equatable { case side(Double), top(Double) }

    /// Узкая полоска: сбоку её убирают сдвигом, под потолком — нет.
    func trouble(_ tile: TileCalc.Size, shift: Double) -> Trouble? {
        let edge = sides(tile, shift: shift), side = [edge.left, edge.right].filter { $0 > 0 }.min() ?? 1
        if side < Self.narrow { return .side(side) }
        let row = top(tile)
        return row > 0 && row < Self.narrow ? .top(row) : nil
    }

    /// Лучшее начало: подрезки по краям и у проёмов как можно шире.
    func best(_ tile: TileCalc.Size) -> Double {
        let module = tile.width / 100 + Self.joint
        let shift = layout(tile).origin.x.truncatingRemainder(dividingBy: module)
        return shift < 0 ? shift + module : shift
    }

    /// Плиток на стену и сколько уходит в подрезку, %.
    func count(_ tile: TileCalc.Size, shift: Double) -> (tiles: Int, waste: Int) {
        let plan = layout(tile, shift: shift), laid = Double(plan.pieces.count) * tile.width * tile.height / 10_000
        guard laid > 0 else { return (0, 0) }
        return (plan.pieces.count, max(0, Int(((1 - plan.area / laid) * 100).rounded())))
    }

    /// Пол комнаты, если он прямоугольный.
    static func floor(_ plan: FloorPlan) -> TileWall? {
        let b = plan.bounds, w = b.maxX - b.minX, h = b.maxY - b.minY
        guard w > 0.3, h > 0.3, plan.columns.isEmpty, abs(plan.netFloorArea - w * h) < 0.03 * w * h else { return nil }
        return TileWall(width: (w * 100).rounded() / 100, height: (h * 100).rounded() / 100)
    }

    /// Стены комнаты с окнами и дверями: номер стены и сама стена.
    static func walls(_ plan: FloorPlan) -> [(index: Int, wall: TileWall)] {
        RoomWalls.list(plan).filter { !$0.isShort && $0.height > 0.3 }.map { side in
            (side.index, TileWall(width: (side.length * 100).rounded() / 100, height: (side.height * 100).rounded() / 100,
                                  holes: side.openings.map { Hole(from: $0.from, bottom: $0.bottom, to: $0.to, top: $0.top) }))
        }
    }

    // MARK: Рядом с полями расчёта

    static let wideKey = "tileWide", highKey = "tileHigh"

    /// Стена, которую вписали: площадь в поле всё ещё её. Проёмов здесь уже не знаем — их знает комната.
    static func saved(_ values: [String: String]) -> TileWall? {
        guard let w = CalculationEngine.parse(values[wideKey] ?? ""), let h = CalculationEngine.parse(values[highKey] ?? ""), w > 0, h > 0,
              let area = CalculationEngine.parse(values["area"] ?? ""), abs(area - w * h) < 0.02 * w * h + 0.01 else { return nil }
        return TileWall(width: w, height: h)
    }
}
