import Foundation

// MARK: - Макет объекта: где стоят комнаты
// Квартира со скана — как на самом деле, этаж за этажом; комнаты, снятые по одной, — рядами. Раньше они тянулись длинной
// цепочкой и мельчали, а второго этажа на макете не было вовсе. Чистый Foundation, проверяется тестами (Tests/HomePath);
// рисует `MaketModelView`.

struct MaketLayout {
    struct Room: Identifiable {
        let id: UUID
        let name: String
        let outline: [PlanPoint]
        /// Точка внутри комнаты для ярлыка: у буквы «Г» середина рамки лежит снаружи.
        let label: PlanPoint
        let height: Double
        /// Комната на своём месте макета: по ней рисуют окна, двери и мебель. Только для рисунка — это облегчённая копия без
        /// скана и прежних вариантов: открывают и сохраняют комнату по `id`.
        let plan: FloorPlan

        init(plan: FloorPlan, name: String) {
            id = plan.id
            self.name = name
            outline = plan.outline
            label = ApartmentLayout.Room(id: plan.id, number: 1, name: name, plan: plan).labelPoint
            height = plan.ceilingHeight
            self.plan = plan
        }
    }

    /// Зазор между комнатами, снятыми по одной, м.
    static let gap = 0.8

    let rooms: [Room]
    /// Этажи, где есть комнаты (0 — первый), и тот, что на макете. Этажей больше одного — рядом с «2D · 3D» переключатель.
    let levels: [Int]
    let level: Int

    var isEmpty: Bool { rooms.isEmpty }

    /// `level` — какой этаж показать; nil или пустой этаж — первый этаж квартиры или дома.
    init(plans: [FloorPlan], level wanted: Int? = nil) {
        let real = plans.filter { Self.isDrawable($0) }
        // Квартира со скана — одним куском. Сканов несколько (вторая квартира, досняли на другой день) — каждый своим,
        // самый большой первым: раньше второй рассыпался на отдельные комнаты.
        let homes = Self.bySize(Apartment.group(real).filter { $0.rooms.count > 1 })
        let floors = Set(real.map { $0.level ?? 0 }).sorted()
        let first = homes.first?.levels.first ?? floors.first ?? 0
        let shown = floors.contains(wanted ?? first) ? wanted ?? first : first
        levels = floors
        level = shown

        // Этажи дома стоят друг над другом, поэтому при переключении макет не прыгает.
        var blocks: [Block] = []
        for home in homes {
            let light = Apartment(id: home.id, name: home.name, rooms: home.rooms.map { Self.light($0) })
            let layout = ApartmentLayout(light, level: shown)
            if !layout.rooms.isEmpty { blocks.append(Block(plans: layout.rooms.map(\.plan), width: layout.width, depth: layout.depth)) }
        }
        let placed = Set(homes.flatMap { $0.rooms.map(\.id) })
        let single = real.filter { !placed.contains($0.id) && ($0.level ?? 0) == shown }.map { plan -> Block in
            let box = plan.bounds
            let corner = PlanPoint(x: -box.minX, y: -box.minY)
            return Block(plans: [Self.light(plan).moved(turn: 0, shift: corner)], width: box.maxX - box.minX, depth: box.maxY - box.minY)
        }
        // Глубокие раньше: ряд получается ровным.
        blocks += single.sorted { $0.depth > $1.depth }

        let names = Dictionary(real.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let places = Self.places(blocks.map { (width: $0.width, depth: $0.depth) })
        rooms = zip(blocks, places).flatMap { block, place in
            block.plans.map { plan in Room(plan: plan.moved(turn: 0, shift: place), name: names[plan.id] ?? plan.name) }
        }
    }

    /// На каком этаже комната: выбрали её в списке — макет сам переключается.
    static func level(of room: UUID, in plans: [FloorPlan]) -> Int? { plans.first { $0.id == room }.map { $0.level ?? 0 } }

    /// «1 этаж» (уже переведено).
    static func floorTitle(_ level: Int) -> String { String(format: "%lld этаж".tr, level + 1) }

    /// За стеной a—b этой комнаты — другая комната: такую перегородку рисуем низкой, иначе она закроет соседнюю. Смотрим не
    /// только середину: за длинной стеной гостиной — две спальни, и посередине как раз перегородка между ними.
    func isShared(_ a: PlanPoint, _ b: PlanPoint, of room: UUID) -> Bool {
        let along = b - a, length = along.length
        guard length > 1e-6 else { return false }
        let side = PlanPoint(x: along.y / length, y: -along.x / length) * 0.3
        return [0.5, 0.25, 0.75].contains { share in
            let point = a + along * share
            return rooms.contains { other in
                other.id != room && (PlanMath.contains(other.outline, point + side) || PlanMath.contains(other.outline, point - side))
            }
        }
    }

    /// Площадь контура, м².
    static func area(_ outline: [PlanPoint]) -> Double {
        guard outline.count >= 3 else { return 0 }
        var total = 0.0
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            total += a.x * b.y - b.x * a.y
        }
        return abs(total) / 2
    }

    // MARK: Расстановка

    /// Комнат больше — раньше; поровну — в том порядке, в каком снимали.
    private static func bySize(_ homes: [Apartment]) -> [Apartment] {
        homes.enumerated().sorted { a, b in
            let one = a.element.rooms.count, two = b.element.rooms.count
            return one == two ? a.offset < b.offset : one > two
        }.map(\.element)
    }

    private struct Block {
        let plans: [FloorPlan]
        let width: Double
        let depth: Double
    }

    private static func isDrawable(_ plan: FloorPlan) -> Bool {
        let box = plan.bounds
        return plan.outline.count >= 3 && box.maxX - box.minX > 0.3 && box.maxY - box.minY > 0.3
    }

    /// Без того, чего на макете не видно: макет строится на каждый кадр экрана, а цветная модель комнаты тяжёлая.
    private static func light(_ plan: FloorPlan) -> FloorPlan {
        var out = plan
        out.survey = nil
        out.scan3D = nil
        out.features = []
        out.proposals = plan.proposals.last.map { [$0] } ?? []
        return out
    }

    /// Левые верхние углы: рядами, чтобы ширина с глубиной вместе были меньше всего — тогда макет крупнее. Неполный ряд — посередине.
    static func places(_ sizes: [(width: Double, depth: Double)]) -> [PlanPoint] {
        guard sizes.count > 1 else { return sizes.map { _ in PlanPoint(x: 0, y: 0) } }
        var best: (places: [PlanPoint], cost: Double, skew: Double)?
        var limit = -gap
        for size in sizes {
            limit += size.width + gap
            let packed = rows(sizes, limit: limit)
            let cost = packed.width + packed.depth, skew = abs(packed.width - packed.depth)
            if let best, best.cost < cost - 1e-6 || (abs(best.cost - cost) <= 1e-6 && best.skew <= skew) { continue }
            best = (packed.places, cost, skew)
        }
        return best?.places ?? []
    }

    private static func rows(_ sizes: [(width: Double, depth: Double)], limit: Double) -> (places: [PlanPoint], width: Double, depth: Double) {
        var places: [PlanPoint] = [], row: [Int] = [], ends: [(row: [Int], width: Double)] = []
        var x = 0.0, y = 0.0, deepest = 0.0
        for (index, size) in sizes.enumerated() {
            if !row.isEmpty, x + size.width > limit + 1e-6 {
                ends.append((row, x - gap))
                y += deepest + gap
                x = 0; deepest = 0; row = []
            }
            places.append(PlanPoint(x: x, y: y))
            row.append(index)
            x += size.width + gap
            deepest = max(deepest, size.depth)
        }
        ends.append((row, x - gap))
        let width = ends.map(\.width).max() ?? 0
        for end in ends {
            for index in end.row { places[index].x += (width - end.width) / 2 }
        }
        return (places, width, y + deepest)
    }
}
