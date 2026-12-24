import Foundation

// MARK: - «Внутри»: где встать, чтобы увидеть комнату
// Раньше камера просто опускалась под тем местом, где висела, — и человек оказывался носом в стену или в столешницу. Теперь
// встаём там, откуда видно больше всего пола и мебели: не ближе 45 см к стене, не внутри предмета, лицом в глубину комнаты.

enum StudioStand {
    typealias Point = SIMD2<Double>

    struct Thing {
        /// Углы на полу по порядку.
        var corners: [Point]
        /// Выше глаз — закрывает то, что за ним.
        var tall: Bool
    }

    struct Spot: Equatable {
        var eye: Point
        /// Куда смотреть: середина того, что видно.
        var target: Point
    }

    /// `across` — угол обзора по ширине, градусы.
    static func best(outline: [Point], things: [Thing] = [], across: Double = StudioLens.eyeAcross) -> Spot? {
        guard outline.count >= 3 else { return nil }
        let xs = outline.map(\.x), ys = outline.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(), x1 - x0 > 0.8, y1 - y0 > 0.8, x1 - x0 < 200, y1 - y0 < 200 else { return nil }
        let cell = max(0.3, ((x1 - x0) * (y1 - y0) / 260).squareRoot())
        // Середины клеток пола — их и считаем увиденными; клетка с мебелью дороже: на неё смотреть интереснее.
        var floor: [(at: Point, worth: Double)] = []
        for i in 0..<max(1, Int(((x1 - x0) / cell).rounded(.up))) {
            for j in 0..<max(1, Int(((y1 - y0) / cell).rounded(.up))) {
                let p = Point(x0 + (Double(i) + 0.5) * cell, y0 + (Double(j) + 0.5) * cell)
                guard inside(p, outline) else { continue }
                floor.append((p, things.contains { inside(p, $0.corners) } ? 1.8 : 1))
            }
        }
        let walls = edges(outline), blocks = things.filter(\.tall).flatMap { edges($0.corners) }
        let half = max(20, min(across, 100)) * .pi / 360
        func free(_ p: Point, _ margin: Double) -> Bool {
            walls.allSatisfy { distance(p, $0) >= margin } && !things.contains { inside(p, $0.corners) || edges($0.corners).contains { distance(p, $0) < margin * 0.6 } }
        }
        // В тесной комнате запас от стены меньше — лишь бы встать.
        let stands = [0.45, 0.3, 0.15].lazy.map { margin in floor.map(\.at).filter { free($0, margin) } }.first { !$0.isEmpty } ?? []
        var best: (score: Double, spot: Spot)?
        for eye in stands {
            let seen = floor.compactMap { cell -> (angle: Double, far: Double, worth: Double, at: Point)? in
                let d = cell.at - eye, far = (d * d).sum().squareRoot()
                guard far > 0.7, !walls.contains(where: { crosses(eye, cell.at, $0) }), !blocks.contains(where: { crosses(eye, cell.at, $0) }) else { return nil }
                return (atan2(d.y, d.x), far, cell.worth, cell.at)
            }
            for k in 0..<24 {
                let way = Double(k) * .pi / 12
                var score = 0.0, sum = Point(0, 0), weight = 0.0
                for cell in seen {
                    let turn = abs(remainder(cell.angle - way, 2 * .pi))
                    guard turn < half else { continue }
                    // Дальнее видно маленьким, но оно и даёт глубину: растёт до четырёх метров.
                    let w = cell.worth * (0.4 + 0.6 * min(cell.far, 4) / 4) * (1 - 0.3 * turn / half)
                    score += w; sum += cell.at * w; weight += w
                }
                guard weight > 0, score > (best?.score ?? 0) * 1.0001 else { continue }
                best = (score, Spot(eye: eye, target: sum / weight))
            }
        }
        return best?.spot
    }

    // MARK: Геометрия

    private typealias Edge = (a: Point, b: Point)

    private static func edges(_ polygon: [Point]) -> [Edge] { polygon.indices.map { (polygon[$0], polygon[($0 + 1) % polygon.count]) } }

    static func inside(_ p: Point, _ polygon: [Point]) -> Bool {
        var hit = false, j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { hit.toggle() }
            j = i
        }
        return hit
    }

    private static func distance(_ p: Point, _ edge: Edge) -> Double {
        let d = edge.b - edge.a, long = (d * d).sum()
        let t = long > 0 ? max(0, min(1, ((p - edge.a) * d).sum() / long)) : 0
        let gap = p - (edge.a + d * t)
        return (gap * gap).sum().squareRoot()
    }

    private static func crosses(_ p: Point, _ q: Point, _ edge: Edge) -> Bool {
        func side(_ a: Point, _ b: Point, _ c: Point) -> Double { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        let one = side(p, q, edge.a), two = side(p, q, edge.b), three = side(edge.a, edge.b, p), four = side(edge.a, edge.b, q)
        return one * two < 0 && three * four < 0
    }
}
