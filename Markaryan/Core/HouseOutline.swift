import Foundation

// MARK: - Дом обводится, пока идёте: стены, окна и скаты золотыми линиями поверх камеры
//
// Камера находит плоскости стен, окон и дверей (ARKit) и сетку скатов (датчик глубины). Здесь из них собираются линии и черновой
// размер дома: сразу видно, что уже снято. Точные размеры считает обработчик после отправки — эти «примерно».
// Мир: y вверх, метры. Чистый Foundation без simd‑функций: проверяется тестами на Linux (Tests/HouseOutline).

struct HouseOutline: Equatable {
    typealias V = SIMD3<Float>

    enum Kind: String { case wall, window, door, roof }

    /// Прямоугольник на стене: середина, направление вдоль стены (горизонтально, единичное), ширина, низ и верх.
    struct Plane: Equatable {
        var kind: Kind
        var center: V
        var along: V
        var width: Float
        var bottom: Float
        var top: Float

        var height: Float { top - bottom }
        var left: V { V(center.x, 0, center.z) - along * (width / 2) }
        var right: V { V(center.x, 0, center.z) + along * (width / 2) }
        /// Углы по кругу, от нижнего левого.
        var corners: [V] {
            [V(left.x, bottom, left.z), V(right.x, bottom, right.z), V(right.x, top, right.z), V(left.x, top, left.z)]
        }

        init(kind: Kind, center: V, along: V, width: Float, bottom: Float, top: Float) {
            self.kind = kind; self.center = center; self.along = HouseOutline.flat(along); self.width = width; self.bottom = bottom; self.top = top
        }

        /// Плоскость ARKit: точки границы в мире и нормаль стены. nil — не стена: лежит или слишком мала.
        init?(kind: Kind, boundary: [V], normal: V) {
            guard boundary.count >= 3, abs(normal.y) < 0.25 else { return nil }
            let side = HouseOutline.flat(V(-normal.z, 0, normal.x))
            let middle = boundary.reduce(V(0, 0, 0), +) / Float(boundary.count)
            let along = boundary.map { HouseOutline.dot($0 - middle, side) }, heights = boundary.map(\.y)
            guard let a = along.min(), let b = along.max(), let low = heights.min(), let high = heights.max(), b - a > 0.3, high - low > 0.3 else { return nil }
            self.init(kind: kind, center: middle + side * ((a + b) / 2), along: side, width: b - a, bottom: low, top: high)
        }
    }

    /// Скат: многоугольник в мире (четыре угла).
    struct Slope: Equatable { var corners: [V] }

    struct Line: Equatable {
        var a: V
        var b: V
        var kind: Kind
    }

    private(set) var walls: [Plane] = []
    /// Окна и двери, которые камера узнала сама.
    private(set) var openings: [Plane] = []
    private(set) var slopes: [Slope] = []

    var isEmpty: Bool { walls.isEmpty }

    /// `ground` — высота земли; `center` — куда смотрели, обходя дом: дальние и чужие стены (соседский дом, забор) не его.
    init(planes: [Plane], slopes: [Slope] = [], ground: Float, center: V?) {
        func near(_ p: Plane) -> Bool {
            guard let center else { return true }
            let d = p.center - center
            return (d.x * d.x + d.z * d.z).squareRoot() < 18
        }
        // Забор и сугроб — тоже вертикальные: стена дома хотя бы с человеческий рост.
        let real = planes.filter { $0.kind == .wall && $0.width >= 0.8 && $0.top - ground >= 1.9 && $0.height >= 0.9 && near($0) }
        walls = Self.merged(real).map { wall in
            var wall = wall
            // Низ стены камера часто не видит за кустами: до земли доводим сами.
            if wall.bottom - ground < 1.2 { wall.bottom = ground }
            return wall
        }
        let walls = walls
        openings = planes.filter { p in
            (p.kind == .window || p.kind == .door) && p.width < 7 && p.height < 4 && walls.contains { Self.lies(p, on: $0) }
        }
        self.slopes = slopes.filter { $0.corners.count >= 3 }
    }

    init() {}

    /// Что рисовать: у каждой стены, окна и ската — свой контур.
    var lines: [Line] {
        var out: [Line] = []
        func ring(_ points: [V], _ kind: Kind) {
            for i in points.indices { out.append(Line(a: points[i], b: points[(i + 1) % points.count], kind: kind)) }
        }
        for wall in walls { ring(wall.corners, .wall) }
        for opening in openings { ring(opening.corners, opening.kind) }
        for slope in slopes { ring(slope.corners, .roof) }
        return out
    }

    // MARK: Склейка кусков одной стены

    static func dot(_ a: V, _ b: V) -> Float { a.x * b.x + a.y * b.y + a.z * b.z }
    static func flat(_ v: V) -> V {
        let l = (v.x * v.x + v.z * v.z).squareRoot()
        return l > 1e-5 ? V(v.x / l, 0, v.z / l) : V(1, 0, 0)
    }

    /// Насколько далеко `p` от плоскости стены.
    private static func off(_ p: V, _ wall: Plane) -> Float { abs(dot(V(p.x - wall.center.x, 0, p.z - wall.center.z), V(-wall.along.z, 0, wall.along.x))) }

    private static func lies(_ p: Plane, on wall: Plane) -> Bool {
        abs(dot(p.along, wall.along)) > 0.96 && off(p.center, wall) < 0.45 && abs(dot(p.center - wall.center, wall.along)) < wall.width / 2 + 0.3
    }

    /// Куски одной плоскости рядом — одна стена. Ступенька в стене больше 35 см остаётся ступенькой.
    static func merged(_ planes: [Plane]) -> [Plane] {
        var list = planes.sorted { $0.width * $0.height > $1.width * $1.height }
        var again = true
        while again {
            again = false
            outer: for i in list.indices {
                for j in list.indices where j > i {
                    let a = list[i], b = list[j]
                    guard abs(dot(a.along, b.along)) > 0.97, off(b.center, a) < 0.35 else { continue }
                    let shift = dot(b.center - a.center, a.along)
                    guard abs(shift) - (a.width + b.width) / 2 < 1.0 else { continue }
                    let low = min(-a.width / 2, shift - b.width / 2), high = max(a.width / 2, shift + b.width / 2)
                    list[i] = Plane(kind: .wall, center: a.center + a.along * ((low + high) / 2), along: a.along, width: high - low,
                                    bottom: min(a.bottom, b.bottom), top: max(a.top, b.top))
                    list.remove(at: j)
                    again = true
                    break outer
                }
            }
        }
        return list
    }

    // MARK: Скаты по сетке датчика

    /// Кусочек сетки: точка и нормаль (вверх).
    struct Patch: Equatable {
        var point: V
        var normal: V
        init(point: V, normal: V) { self.point = point; self.normal = normal.y < 0 ? normal * -1 : normal }
    }

    /// Скаты — куски с уклоном 12–65° выше `ground` + 2,1 м, собранные по стороне света; меньше двадцати кусков — ещё не скат.
    static func slopes(_ patches: [Patch], ground: Float, least: Int = 20) -> [Slope] {
        var groups: [Int: [Patch]] = [:]
        for p in patches where p.point.y > ground + 2.1 && p.normal.y > 0.42 && p.normal.y < 0.978 {
            var angle = atan2(p.normal.z, p.normal.x)
            if angle < 0 { angle += 2 * .pi }
            groups[Int((angle / (.pi / 6)).rounded()) % 12, default: []].append(p)
        }
        // Скат на границе двух сторон света — один: меньшая доля уходит к большей соседней.
        for key in groups.keys.sorted(by: { (groups[$0]?.count ?? 0, $0) < (groups[$1]?.count ?? 0, $1) }) {
            guard let own = groups[key] else { continue }
            let neighbours = [(key + 11) % 12, (key + 1) % 12].filter { (groups[$0]?.count ?? 0) > own.count }
            if let best = neighbours.max(by: { (groups[$0]?.count ?? 0) < (groups[$1]?.count ?? 0) }) { groups[best]? += own; groups[key] = nil }
        }
        return groups.keys.sorted().compactMap { key in
            guard let list = groups[key], list.count >= least else { return nil }
            let normal = unit(list.reduce(V(0, 0, 0)) { $0 + $1.normal })
            let level = flat(V(-normal.z, 0, normal.x)), up = unit(cross(normal, level))
            let rise = up.y < 0 ? up * -1 : up
            // Крайние значения без выбросов: по 4 % с каждой стороны.
            func span(_ axis: V) -> (Float, Float) {
                let values = list.map { dot($0.point, axis) }.sorted(), cut = values.count / 25
                return (values[cut], values[values.count - 1 - cut])
            }
            let depth = list.map { dot($0.point, normal) }.sorted()[list.count / 2]
            let (left, right) = span(level), (low, high) = span(rise)
            guard right - left > 0.8, high - low > 0.5 else { return nil }
            func at(_ x: Float, _ y: Float) -> V { level * x + rise * y + normal * depth }
            return Slope(corners: [at(left, low), at(right, low), at(right, high), at(left, high)])
        }
    }

    static func cross(_ a: V, _ b: V) -> V { V(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
    static func unit(_ v: V) -> V {
        let l = dot(v, v).squareRoot()
        return l > 1e-6 ? v / l : V(0, 1, 0)
    }

    // MARK: Черновой размер

    struct Draft: Equatable {
        /// Длинная и короткая стороны и высота стен, м (до 10 см).
        var length: Double
        var width: Double
        var eave: Double
    }

    /// Дом в плане по снятым стенам. Нужны стены хотя бы в двух направлениях: по одной стене ширины не узнать.
    func draft(ground: Float) -> Draft? {
        guard walls.count >= 2, let longest = walls.max(by: { $0.width < $1.width }) else { return nil }
        let u = longest.along, v = HouseOutline.V(-u.z, 0, u.x)
        guard walls.contains(where: { abs(Self.dot($0.along, v)) > 0.9 && $0.width > 1.5 }) || Self.pair(walls, u) else { return nil }
        let points = walls.flatMap { [$0.left, $0.right] }
        let us = points.map { Self.dot($0, u) }, vs = points.map { Self.dot($0, v) }
        guard let u0 = us.min(), let u1 = us.max(), let v0 = vs.min(), let v1 = vs.max(), u1 - u0 > 2, v1 - v0 > 2 else { return nil }
        let tops = walls.sorted { $0.width > $1.width }.prefix(4).map { $0.top - ground }.sorted()
        func tenth(_ x: Float) -> Double { (Double(x) * 10).rounded() / 10 }
        return Draft(length: tenth(max(u1 - u0, v1 - v0)), width: tenth(min(u1 - u0, v1 - v0)), eave: tenth(tops[tops.count / 2]))
    }

    /// Две параллельные стены по разные стороны дома — ширина тоже известна.
    private static func pair(_ walls: [Plane], _ u: V) -> Bool {
        let same = walls.filter { abs(dot($0.along, u)) > 0.95 }
        return same.contains { a in same.contains { off($0.center, a) > 3 } }
    }
}
