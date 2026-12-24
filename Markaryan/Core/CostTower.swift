import Foundation

// MARK: - Башня сметы: комнаты кубами, чем дороже — тем выше
// Чистая геометрия: контуры комнат с макета и суммы → грани в ровной проекции «сверху наискосок», порядок рисования, куда нажали.

struct CostTower: Equatable {
    struct Spot: Equatable {
        let x: Double, y: Double
    }

    struct Face: Equatable {
        let points: [Spot]
        /// 0 — тёмная сторона, 1 — светлая.
        let light: Double
    }

    struct Block: Identifiable, Equatable {
        let id: UUID
        let sum: Double
        let roof: [Spot]
        let walls: [Face]
        /// Где подпись: середина крыши.
        let label: Spot
    }

    /// Дальние раньше: ближние рисуются поверх.
    let blocks: [Block]
    /// Габарит рисунка — от нуля.
    let width: Double, height: Double

    var isEmpty: Bool { blocks.isEmpty }

    /// - Parameter rooms: контуры в метрах и точка внутри комнаты. Комнаты без суммы — низкой плитой: видно, что они есть.
    init(rooms: [(id: UUID, outline: [Spot], label: Spot)], sums: [UUID: Double], tall: Double = 0.42) {
        let real = rooms.filter { $0.outline.count >= 3 }
        let flat = real.flatMap { $0.outline.map(Self.ground) }
        guard let left = flat.map(\.x).min(), let right = flat.map(\.x).max(), right > left else {
            blocks = []; width = 0; height = 0
            return
        }
        let top = max(sums.values.max() ?? 0, 1), full = (right - left) * tall
        func lift(_ id: UUID) -> Double { max(full * 0.05, full * max(sums[id] ?? 0, 0) / top) }
        let raised = real.map { room -> (id: UUID, depth: Double, roof: [Spot], walls: [Face], label: Spot) in
            let up = lift(room.id), base = room.outline.map(Self.ground)
            let clockwise = Self.area(room.outline) < 0
            var walls: [(near: Double, face: Face)] = []
            for index in base.indices {
                let next = (index + 1) % base.count, a = room.outline[index], b = room.outline[next]
                // Наружу смотрит направо от обхода против часовой стрелки.
                let sign = clockwise ? -1.0 : 1.0, nx = (b.y - a.y) * sign, ny = -(b.x - a.x) * sign, long = (nx * nx + ny * ny).squareRoot()
                guard long > 0.001, nx + ny > 0.001 else { continue }
                let low = base[index], other = base[next]
                walls.append((a.x + a.y + b.x + b.y, Face(points: [low, other, Spot(x: other.x, y: other.y - up), Spot(x: low.x, y: low.y - up)], light: 0.5 + 0.5 * nx / long)))
            }
            let middle = Self.ground(room.label)
            return (room.id, room.outline.map { $0.x + $0.y }.reduce(0, +) / Double(room.outline.count), base.map { Spot(x: $0.x, y: $0.y - up) },
                    walls.sorted { $0.near < $1.near }.map(\.face), Spot(x: middle.x, y: middle.y - up))
        }.sorted { $0.depth < $1.depth }
        let ys = raised.flatMap { $0.roof.map(\.y) + $0.walls.flatMap { $0.points.map(\.y) } } + flat.map(\.y)
        let low = ys.min() ?? 0
        func shift(_ p: Spot) -> Spot { Spot(x: p.x - left, y: p.y - low) }
        blocks = raised.map { item in
            Block(id: item.id, sum: sums[item.id] ?? 0, roof: item.roof.map(shift), walls: item.walls.map { Face(points: $0.points.map(shift), light: $0.light) }, label: shift(item.label))
        }
        width = right - left
        height = (ys.max() ?? 0) - low
    }

    /// Какой куб под пальцем: ближний, если накрыли двое.
    func block(at spot: Spot) -> UUID? {
        blocks.last { block in Self.inside(spot, block.roof) || block.walls.contains { Self.inside(spot, $0.points) } }?.id
    }

    // MARK: Проекция

    private static func ground(_ p: Spot) -> Spot { Spot(x: (p.x - p.y) * 0.866, y: (p.x + p.y) * 0.5) }

    /// Площадь со знаком: положительная — обход против часовой стрелки (ось y вверх).
    private static func area(_ points: [Spot]) -> Double {
        points.indices.reduce(0) { sum, index in
            let a = points[index], b = points[(index + 1) % points.count]
            return sum + (a.x * b.y - b.x * a.y) / 2
        }
    }

    private static func inside(_ p: Spot, _ shape: [Spot]) -> Bool {
        var hit = false, before = shape.count - 1
        for index in shape.indices {
            let a = shape[index], b = shape[before]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { hit.toggle() }
            before = index
        }
        return hit
    }
}

// MARK: - Линейка‑ползунок

/// Значение под жёлтой чертой: линейку тянут пальцем, она встаёт на ближайшее деление.
struct RulerScale: Equatable {
    let low: Double, high: Double
    /// Цена деления: 1 м², 0,1 м.
    let step: Double
    /// Через сколько делений крупное с числом.
    var major = 10
    /// Ширина деления в точках.
    var pitch = 9.0

    var count: Int { max(0, Int(((high - low) / step).rounded())) }

    func clamped(_ value: Double) -> Double { min(max(value, low), high) }

    /// Ближайшее деление; число без хвостов вида 2,6999.
    func snapped(_ value: Double) -> Double {
        let index = ((clamped(value) - low) / step).rounded()
        return ((low + index * step) * 1_000).rounded() / 1_000
    }

    /// Куда уехали, сдвинув линейку на столько точек: вправо — меньше.
    func moved(from value: Double, by points: Double) -> Double { clamped(value - points / pitch * step) }

    /// Какие деления видны: номер и сдвиг от черты в точках.
    func ticks(at value: Double, width: Double) -> [(index: Int, x: Double)] {
        let middle = (clamped(value) - low) / step, half = width / 2 / pitch
        let from = max(0, Int((middle - half).rounded(.down))), to = min(count, Int((middle + half).rounded(.up)))
        guard from <= to else { return [] }
        return (from...to).map { ($0, (Double($0) - middle) * pitch) }
    }

    func value(_ index: Int) -> Double { ((low + Double(index) * step) * 1_000).rounded() / 1_000 }
    /// Крупные деления — на круглых числах, где бы линейка ни начиналась: 9, 10, 11, а не 9,1 и 10,1.
    func isMajor(_ index: Int) -> Bool {
        let big = value(index) / (step * Double(major))
        return abs(big - big.rounded()) < 1e-6
    }
}
