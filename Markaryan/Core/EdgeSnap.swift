import Foundation

// MARK: - Рулетка: точка сама прилипает к углу и краю
// Вокруг крестика берётся маленький чёрно‑белый кусочек кадра. В нём ищем прямые края: рама окна, косяк двери, плинтус, угол
// стены. Два края сходятся рядом с крестиком — точка встаёт в угол; край один — на него, напротив крестика. Обои с рисунком и
// ковёр прямых краёв не дают, и точка остаётся под крестиком. Работает на любом iPhone; без экрана — Tests/EdgeSnap.

struct EdgeSnap: Equatable {
    enum Kind: Equatable { case corner, edge }
    var kind: Kind
    /// Место в кусочке кадра: точки от левого верхнего угла.
    var x: Double
    var y: Double
}

enum EdgeFinder {
    /// Прямой край: нормаль (`cos`, `sin`) и расстояние от середины кусочка.
    struct Line: Equatable {
        var cos: Double
        var sin: Double
        var rho: Double
        /// Точки края вдоль линии, от середины кусочка: где край на самом деле есть.
        var along: [Double]
    }

    /// Слабее — не край, а шум и тень (разница яркости на шаг, 0…255).
    static let weakest = 9.0
    /// Сколько прямых краёв ищем: у угла комнаты их три.
    static let most = 4

    /// Угол или край рядом с серединой кусочка. `reach` — как далеко точка вправе уйти от крестика, в точках кусочка.
    static func find(_ pixels: [UInt8], width: Int, height: Int, reach: Double) -> EdgeSnap? {
        nearest(lines(pixels, width: width, height: height), width: width, height: height, reach: reach)
    }

    // MARK: Что ближе к крестику

    static func nearest(_ lines: [Line], width: Int, height: Int, reach: Double) -> EdgeSnap? {
        let cx = Double(width) / 2, cy = Double(height) / 2
        var corner: (x: Double, y: Double, far: Double)?
        for i in lines.indices {
            for j in lines.indices where j > i {
                let a = lines[i], b = lines[j]
                let det = a.cos * b.sin - a.sin * b.cos
                // Острее 25° — не угол, а две почти одинаковые линии: край рамы и её тень.
                guard abs(det) > 0.42 else { continue }
                let x = (a.rho * b.sin - b.rho * a.sin) / det
                let y = (a.cos * b.rho - b.cos * a.rho) / det
                let far = (x * x + y * y).squareRoot()
                guard far <= reach, near(a, x, y), near(b, x, y), far < (corner?.far ?? .infinity) else { continue }
                corner = (x, y, far)
            }
        }
        if let corner { return EdgeSnap(kind: .corner, x: cx + corner.x, y: cy + corner.y) }
        // Один край держит слабее угла: иначе точку не увести от плинтуса на пол.
        let close = lines.filter { abs($0.rho) <= reach * 0.6 && near($0, $0.cos * $0.rho, $0.sin * $0.rho) }
        guard let line = close.min(by: { abs($0.rho) < abs($1.rho) }) else { return nil }
        return EdgeSnap(kind: .edge, x: cx + line.cos * line.rho, y: cy + line.sin * line.rho)
    }

    /// Край рядом с этим местом настоящий, а не только на продолжении линии.
    private static func near(_ line: Line, _ x: Double, _ y: Double, within: Double = 9) -> Bool {
        let place = -line.sin * x + line.cos * y
        return line.along.filter { abs($0 - place) <= within }.count >= 4
    }

    // MARK: Прямые края

    static func lines(_ pixels: [UInt8], width: Int, height: Int) -> [Line] {
        guard width >= 24, height >= 24, pixels.count >= width * height else { return [] }
        let soft = blurred(pixels, width: width, height: height)
        var edges = edgePoints(soft, width: width, height: height)
        let all = edges.count
        var found: [Line] = []
        // Край должен тянуться хотя бы на четверть кусочка: короткие чёрточки — это рисунок обоев.
        let least = Double(min(width, height)) * 0.25
        while found.count < most, edges.count >= Int(least) {
            guard let rough = strongest(edges, width: width, height: height), let line = fitted(rough, edges), Double(line.along.count) >= least else { break }
            found.append(line)
            let left = edges.filter { abs($0.x * line.cos + $0.y * line.sin - line.rho) > 3.5 || abs($0.cos * line.cos + $0.sin * line.sin) < 0.9 }
            guard left.count < edges.count else { break }
            edges = left
        }
        // Краёв много, а прямые из них — малая часть: это рисунок обоев, плитка с крошкой, листва. Прилипать не к чему.
        let straight = found.reduce(0) { $0 + $1.along.count }
        return Double(straight) >= Double(all) * 0.25 ? found : []
    }

    private struct Edge {
        var x: Double
        var y: Double
        /// Куда растёт яркость — это нормаль края.
        var cos: Double
        var sin: Double
        var power: Double
    }

    private static func blurred(_ pixels: [UInt8], width: Int, height: Int) -> [Double] {
        var rows = [Double](repeating: 0, count: width * height), out = rows
        for y in 0..<height {
            for x in 0..<width {
                let left = Double(pixels[y * width + max(0, x - 1)]), right = Double(pixels[y * width + min(width - 1, x + 1)])
                rows[y * width + x] = (left + 2 * Double(pixels[y * width + x]) + right) / 4
            }
        }
        for y in 0..<height {
            for x in 0..<width {
                let up = rows[max(0, y - 1) * width + x], down = rows[min(height - 1, y + 1) * width + x]
                out[y * width + x] = (up + 2 * rows[y * width + x] + down) / 4
            }
        }
        return out
    }

    /// Точки краёв: перепад яркости самый сильный поперёк края (тонкая линия, а не полоса).
    private static func edgePoints(_ soft: [Double], width: Int, height: Int) -> [Edge] {
        var gx = [Double](repeating: 0, count: width * height), gy = gx, power = gx
        var top = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                func at(_ dx: Int, _ dy: Int) -> Double { soft[(y + dy) * width + x + dx] }
                let right = at(1, -1) + 2 * at(1, 0) + at(1, 1), left = at(-1, -1) + 2 * at(-1, 0) + at(-1, 1)
                let down = at(-1, 1) + 2 * at(0, 1) + at(1, 1), up = at(-1, -1) + 2 * at(0, -1) + at(1, -1)
                let i = y * width + x
                gx[i] = (right - left) / 8
                gy[i] = (down - up) / 8
                power[i] = (gx[i] * gx[i] + gy[i] * gy[i]).squareRoot()
                top = max(top, power[i])
            }
        }
        let least = max(weakest, top * 0.22), cx = Double(width) / 2, cy = Double(height) / 2
        var out: [Edge] = []
        for y in 2..<(height - 2) {
            for x in 2..<(width - 2) {
                let i = y * width + x, value = power[i]
                guard value >= least else { continue }
                let nx = gx[i] / value, ny = gy[i] / value
                let step = Int(ny.rounded()) * width + Int(nx.rounded())
                guard value >= power[i + step], value > power[i - step] else { continue }
                out.append(Edge(x: Double(x) + 0.5 - cx, y: Double(y) + 0.5 - cy, cos: nx, sin: ny, power: min(value, 60)))
            }
        }
        return out
    }

    /// Линия, за которую «проголосовало» больше всего точек.
    private static func strongest(_ edges: [Edge], width: Int, height: Int) -> (cos: Double, sin: Double, rho: Double)? {
        let angles = 60, step = 1.5
        let half = Int((Double(width * width + height * height).squareRoot() / 2 / step).rounded(.up)) + 1
        var votes = [Double](repeating: 0, count: angles * (2 * half + 1))
        for edge in edges {
            let own = Int((atan2(edge.sin, edge.cos) / .pi * Double(angles)).rounded())
            for shift in -2...2 {
                let k = ((own + shift) % angles + angles) % angles
                let angle = Double(k) * .pi / Double(angles)
                let rho = edge.x * cos(angle) + edge.y * sin(angle)
                let r = Int((rho / step).rounded()) + half
                guard r >= 0, r <= 2 * half else { continue }
                votes[k * (2 * half + 1) + r] += 1 + edge.power / 60
            }
        }
        guard let best = votes.indices.max(by: { votes[$0] < votes[$1] }), votes[best] > 0 else { return nil }
        let angle = Double(best / (2 * half + 1)) * .pi / Double(angles)
        return (cos(angle), sin(angle), Double(best % (2 * half + 1) - half) * step)
    }

    /// Точнее: линия, которая лучше всего проходит через свои точки.
    private static func fitted(_ rough: (cos: Double, sin: Double, rho: Double), _ edges: [Edge]) -> Line? {
        var line = rough
        for _ in 0..<2 {
            let own = edges.filter { abs($0.x * line.cos + $0.y * line.sin - line.rho) <= 2.2 && abs($0.cos * line.cos + $0.sin * line.sin) > 0.86 }
            guard own.count >= 6 else { return nil }
            let n = Double(own.count)
            let mx = own.reduce(0) { $0 + $1.x } / n, my = own.reduce(0) { $0 + $1.y } / n
            var xx = 0.0, yy = 0.0, xy = 0.0
            for point in own {
                xx += (point.x - mx) * (point.x - mx)
                yy += (point.y - my) * (point.y - my)
                xy += (point.x - mx) * (point.y - my)
            }
            // Направление, вдоль которого точки вытянуты; нормаль — поперёк.
            let along = 0.5 * atan2(2 * xy, xx - yy)
            line = (-sin(along), cos(along), 0)
            line.rho = mx * line.cos + my * line.sin
        }
        let own = edges.filter { abs($0.x * line.cos + $0.y * line.sin - line.rho) <= 2.2 && abs($0.cos * line.cos + $0.sin * line.sin) > 0.86 }
        return Line(cos: line.cos, sin: line.sin, rho: line.rho, along: own.map { -line.sin * $0.x + line.cos * $0.y })
    }
}

/// Прилипло — держим, а не мигаем: угол нашёлся два раза подряд — точка встаёт, потерялся на три — отпускает.
struct SnapHold: Equatable {
    private(set) var held: EdgeSnap?
    private var seen: EdgeSnap.Kind?
    private var times = 0
    private var lost = 0

    /// Новый взгляд. true — прилипло только что: лёгкий толчок.
    mutating func take(_ found: EdgeSnap?) -> Bool {
        guard let found else {
            seen = nil
            times = 0
            lost += 1
            if lost >= 3 { held = nil }
            return false
        }
        lost = 0
        if seen == found.kind { times += 1 } else { seen = found.kind; times = 1 }
        if let held, held.kind == found.kind { self.held = found; return false }
        guard times >= 2 else { return false }
        held = found
        return true
    }

    mutating func drop() { self = SnapHold() }
}
