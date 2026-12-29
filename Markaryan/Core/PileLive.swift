import Foundation

// MARK: - Куча в камере: обошли — и кубы уже на экране
// iPhone Pro видит саму поверхность: счёт — `MeshMeasure.heap` по живой сетке, здесь — золотая сетка поверх песка и сколько
// круга уже обошли. Обычный iPhone видит только землю: человек ставит точки по низу кучи, а высота выходит из угла, под которым
// ложится материал. Только Foundation — Tests/Pile.

/// Сколько круга обошли: кольцо из долей, пройденное зажигается.
struct CircleTrail: Equatable, Sendable {
    static let parts = 36
    /// С этой доли круг считаем замкнутым: последние шаги человек доходит сам.
    static let whole = 0.94

    private(set) var lit = [Bool](repeating: false, count: Self.parts)
    private var last: Double?

    init() {}

    var share: Double { Double(lit.filter { $0 }.count) / Double(Self.parts) }
    var isClosed: Bool { share >= Self.whole }

    /// Угол, с которого смотрят сейчас, радианы. Между двумя соседними замерами круг проходят насквозь; прыжок больше
    /// четверти — телефон отвернули, а не обошли.
    mutating func add(_ angle: Double) {
        guard angle.isFinite else { return }
        if let last {
            let step = remainder(angle - last, 2 * .pi)
            if abs(step) < .pi / 4 {
                let count = max(1, Int((abs(step) / (2 * .pi) * Double(Self.parts) * 2).rounded(.up)))
                for i in 1...count { light(last + step * Double(i) / Double(count)) }
            } else {
                light(angle)
            }
        } else {
            light(angle)
        }
        last = angle
    }

    private mutating func light(_ angle: Double) {
        let turn = (angle / (2 * .pi)).truncatingRemainder(dividingBy: 1)
        lit[min(Self.parts - 1, Int((turn < 0 ? turn + 1 : turn) * Double(Self.parts)))] = true
    }
}

/// Точки по низу кучи на обычном iPhone.
enum PileOutline {
    /// Объём материала, который лёг сам: в каждой точке он поднимается от края под своим углом. Круг даёт конус, вытянутая
    /// подошва — вал. `area` — м², `height` — до верхушки, м.
    static func heap(_ points: [P2], angle: Double) -> (volume: Double, area: Double, height: Double)? {
        guard let box = bounds(points) else { return nil }
        let slope = tan(angle * .pi / 180), cell = max(0.03, max(box.width, box.depth) / 90)
        var volume = 0.0, area = 0.0, height = 0.0
        var z = box.z + cell / 2
        while z < box.z + box.depth {
            var x = box.x + cell / 2
            while x < box.x + box.width {
                let p = P2(x: x, z: z)
                if contains(points, p) {
                    let rise = edge(points, p) * slope
                    volume += rise * cell * cell
                    area += cell * cell
                    height = max(height, rise)
                }
                x += cell
            }
            z += cell
        }
        return area > 0.05 ? (volume, area, height) : nil
    }

    /// Яма со стенками прямо вниз: площадь по краю × глубина.
    static func area(_ points: [P2]) -> Double {
        guard points.count >= 3 else { return 0 }
        var sum = 0.0
        for i in points.indices { let a = points[i], b = points[(i + 1) % points.count]; sum += a.x * b.z - b.x * a.z }
        return abs(sum) / 2
    }

    static func contains(_ points: [P2], _ p: P2) -> Bool {
        var inside = false, j = points.count - 1
        for i in points.indices {
            let a = points[i], b = points[j]
            if (a.z > p.z) != (b.z > p.z), p.x < (b.x - a.x) * (p.z - a.z) / (b.z - a.z) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// До ближайшего края, м.
    private static func edge(_ points: [P2], _ p: P2) -> Double {
        var best = Double.infinity
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count], dx = b.x - a.x, dz = b.z - a.z, long = dx * dx + dz * dz
            let t = long > 1e-12 ? min(max(((p.x - a.x) * dx + (p.z - a.z) * dz) / long, 0), 1) : 0
            best = min(best, hypot(p.x - a.x - dx * t, p.z - a.z - dz * t))
        }
        return best
    }

    static func bounds(_ points: [P2]) -> (x: Double, z: Double, width: Double, depth: Double)? {
        guard points.count >= 3, points.allSatisfy({ $0.x.isFinite && $0.z.isFinite }) else { return nil }
        let x0 = points.map(\.x).min()!, x1 = points.map(\.x).max()!, z0 = points.map(\.z).min()!, z1 = points.map(\.z).max()!
        guard x1 - x0 > 0.2 || z1 - z0 > 0.2, x1 - x0 < 80, z1 - z0 < 80 else { return nil }
        return (x0, z0, x1 - x0, z1 - z0)
    }

    /// Точки обходят в любом порядке и направлении: соединяем по кругу вокруг середины.
    static func ordered(_ points: [P2]) -> [P2] {
        guard points.count > 3 else { return points }
        let x = points.map(\.x).reduce(0, +) / Double(points.count), z = points.map(\.z).reduce(0, +) / Double(points.count)
        return points.sorted { atan2($0.z - z, $0.x - x) < atan2($1.z - z, $1.x - x) }
    }
}

/// Золотая сетка поверх кучи или ямы: линии вдоль и поперёк, лежащие на поверхности.
enum PileNet {
    /// Куски сетки в мире. `toe` — подошва по кругу. `lines` — сколько линий по большей стороне.
    static func lines(_ v: [P3], triangles: [(Int, Int, Int)], toe: [P3], lines count: Int = 12) -> [[P3]] {
        let edge = toe.map { P2(x: $0.x, z: $0.z) }
        guard let box = PileOutline.bounds(edge) else { return [] }
        let step = max(box.width, box.depth) / Double(count), fine = step / 3
        let columns = Int(box.width / fine) + 2, rows = Int(box.depth / fine) + 2
        guard columns * rows < 40_000 else { return [] }
        // Высота в узлах — по треугольникам сверху: точек сетки мало, и пустых мест между ними не видно.
        var sum = [Double](repeating: 0, count: columns * rows), hits = [Double](repeating: 0, count: columns * rows)
        for (a, b, c) in triangles {
            guard a < v.count, b < v.count, c < v.count else { continue }
            let p = v[a], q = v[b], r = v[c]
            let x0 = min(p.x, q.x, r.x), x1 = max(p.x, q.x, r.x), z0 = min(p.z, q.z, r.z), z1 = max(p.z, q.z, r.z)
            let i0 = max(0, Int(((x0 - box.x) / fine).rounded(.up))), i1 = min(columns - 1, Int(((x1 - box.x) / fine).rounded(.down)))
            let j0 = max(0, Int(((z0 - box.z) / fine).rounded(.up))), j1 = min(rows - 1, Int(((z1 - box.z) / fine).rounded(.down)))
            guard i0 <= i1, j0 <= j1 else { continue }
            let below = (q.z - r.z) * (p.x - r.x) + (r.x - q.x) * (p.z - r.z)
            guard abs(below) > 1e-12 else { continue }
            for j in j0...j1 { for i in i0...i1 {
                let x = box.x + Double(i) * fine, z = box.z + Double(j) * fine
                let l = ((q.z - r.z) * (x - r.x) + (r.x - q.x) * (z - r.z)) / below, m = ((r.z - p.z) * (x - r.x) + (p.x - r.x) * (z - r.z)) / below
                guard l >= -1e-6, m >= -1e-6, l + m <= 1 + 1e-6 else { continue }
                sum[j * columns + i] += l * p.y + m * q.y + (1 - l - m) * r.y
                hits[j * columns + i] += 1
            } }
        }
        func node(_ i: Int, _ j: Int) -> P3? {
            guard i < columns, j < rows, hits[j * columns + i] > 0 else { return nil }
            let p = P2(x: box.x + Double(i) * fine, z: box.z + Double(j) * fine)
            guard PileOutline.contains(edge, p) else { return nil }
            return P3(x: p.x, y: sum[j * columns + i] / hits[j * columns + i] + 0.01, z: p.z)
        }
        var out: [[P3]] = []
        func collect(_ points: [P3?]) {
            var line: [P3] = []
            for point in points {
                if let point { line.append(point) } else { if line.count > 1 { out.append(line) }; line = [] }
            }
            if line.count > 1 { out.append(line) }
        }
        for j in stride(from: 0, to: rows, by: 3) { collect((0..<columns).map { node($0, j) }) }
        for i in stride(from: 0, to: columns, by: 3) { collect((0..<rows).map { node(i, $0) }) }
        return out
    }

    /// Купол над точками, которые человек поставил по низу: та же сетка, но высота — по откосу материала.
    static func dome(_ points: [P2], ground: Double, angle: Double, lines count: Int = 10) -> [[P3]] {
        guard let box = PileOutline.bounds(points) else { return [] }
        let columns = count * 3 + 1, rows = count * 3 + 1
        var v: [P3] = [], triangles: [(Int, Int, Int)] = []
        let slope = tan(angle * .pi / 180)
        for j in 0..<rows { for i in 0..<columns {
            let p = P2(x: box.x + box.width * Double(i) / Double(columns - 1), z: box.z + box.depth * Double(j) / Double(rows - 1))
            let rise = PileOutline.contains(points, p) ? PileOutline.reach(points, p) * slope : 0
            v.append(P3(x: p.x, y: ground + rise, z: p.z))
        } }
        for j in 0..<(rows - 1) { for i in 0..<(columns - 1) {
            let a = j * columns + i
            triangles.append((a, a + columns, a + 1))
            triangles.append((a + 1, a + columns, a + columns + 1))
        } }
        return lines(v, triangles: triangles, toe: points.map { P3(x: $0.x, y: ground, z: $0.z) }, lines: count)
    }
}

extension PileOutline {
    /// До края подошвы — для купола.
    static func reach(_ points: [P2], _ p: P2) -> Double { edge(points, p) }
}

/// Куски живой сетки рядом с кучей: дальние стены и забор только мешают и тормозят.
struct PileSoup: Sendable {
    private(set) var vertices: [P3] = []
    private(set) var triangles: [(Int, Int, Int)] = []

    init() {}

    /// `inside` — от середины кучи не дальше, м.
    mutating func add(_ points: [P3], faces: [(Int, Int, Int)], around center: P2, inside reach: Double) {
        var place = [Int](repeating: -1, count: points.count)
        func keep(_ i: Int) -> Int {
            if place[i] < 0 { place[i] = vertices.count; vertices.append(points[i]) }
            return place[i]
        }
        for (a, b, c) in faces where a < points.count && b < points.count && c < points.count {
            let p = points[a]
            guard abs(p.x - center.x) < reach, abs(p.z - center.z) < reach else { continue }
            triangles.append((keep(a), keep(b), keep(c)))
        }
    }

    var isEmpty: Bool { triangles.isEmpty }
}
