import Foundation

// MARK: - Штриховки как семейства линий (формат .pat AutoCAD): одно описание — и для PDF, и для HATCH в DXF.
// Только Foundation. Угол, начало, смещение соседней линии (вдоль, поперёк — в осях линии) и штрихи — мм бумаги
// при шаге 2 мм; `DHatch.spacing` масштабирует узор.

struct DPatternLine {
    var angle: Double
    var origin: DPoint
    /// Сдвиг следующей линии: вдоль линии и поперёк (как delta‑x, delta‑y в .pat).
    var delta: DPoint
    /// Штрихи: + штрих, − пробел, 0 — точка; пусто — сплошная.
    var dashes: [Double]
}

enum DrawingPatterns {
    /// Имя узора в DXF (свои имена — чтобы CAD не подменял своим одноимённым).
    static func dxfName(_ p: DHatchPattern) -> String {
        switch p {
        case .diagonal: return "SP_DIAG"
        case .cross: return "SP_CROSS"
        case .concrete: return "SP_CONC"
        case .reinforced: return "SP_RCONC"
        case .insulation: return "SP_INSUL"
        case .earth: return "SP_EARTH"
        case .wood: return "SP_WOOD"
        case .grid: return "SP_GRID"
        case .dense: return "SP_DENSE"
        case .dots: return "SP_DOTS"
        }
    }

    /// Семейства линий узора при шаге 2 мм (k = 1); `angle` — поворот всего узора.
    static func lines(_ h: DHatch) -> [DPatternLine] {
        let k = h.spacing / 2
        func L(_ a: Double, _ ox: Double, _ oy: Double, _ dx: Double, _ dy: Double, _ dashes: [Double] = []) -> DPatternLine {
            DPatternLine(angle: a, origin: DPoint(ox * k, oy * k), delta: DPoint(dx * k, dy * k), dashes: dashes.map { $0 * k })
        }
        let r = h.angle - 45
        var base: [DPatternLine]
        switch h.pattern {
        case .diagonal: base = [L(45, 0, 0, 0, 2)]
        case .dense: base = [L(45, 0, 0, 0, 1)]
        case .cross: base = [L(45, 0, 0, 0, 2), L(135, 0, 0, 0, 2)]
        case .concrete, .reinforced:
            // Гексагональная решётка 4 мм: треугольники со стороной 0,9 мм и точки (ГОСТ 2.306 «бетон»).
            base = [L(0, 0, 0, 2, 3.4641, [0.9, -3.1]),
                    L(60, 0, 0, 2, -3.4641, [0.9, -3.1]),
                    L(120, 0.9, 0, -2, -3.4641, [0.9, -3.1]),
                    L(0, 2.3, 1.6, 2, 3.4641, [0, -4]),
                    L(0, 0.4, 2.6, 2, 3.4641, [0, -4])]
            if h.pattern == .reinforced { base += [L(45, 0, 0, 0, 3)] }
            return base
        case .insulation: base = [L(45, 0, 0, 1.25, 2.5, [1.6, -0.9]), L(135, 0, 0, 1.25, 2.5, [1.6, -0.9])]
        case .earth: base = [L(45, 0, 0, 2, 1.2, [2, -2]), L(45, 1, 0.6, 2, 1.2, [0, -4])]
        case .wood: base = [L(30, 0, 0, 0, 1.6), L(120, 0, 0, 1.6, 6, [1.2, -4.8])]
        case .dots: base = [L(0, 0, 0, 0.75, 1.5, [0, -1.5])]
        case .grid:
            let (gx, gy) = h.grid ?? (300, 300)
            return [DPatternLine(angle: 0, origin: h.gridOrigin, delta: DPoint(0, gy), dashes: []),
                    DPatternLine(angle: 90, origin: h.gridOrigin, delta: DPoint(0, -gx), dashes: [])]
        }
        return base.map { var l = $0; l.angle += r; l.origin = l.origin.rotated(r); return l }
    }

    /// Отрезки узора в контуре (для PDF): для каждой линии семейства — куски внутри контуров, штрихи — отдельно.
    static func segments(_ loops: [[DPoint]], _ line: DPatternLine, limit: Int = 4000) -> [(DPoint, DPoint)] {
        let box = DGeom.bounds(loops.flatMap { $0 })
        guard !box.isEmpty else { return [] }
        let d = DPoint.polar(line.angle), n = d.left
        let offset = d * line.delta.x + n * line.delta.y
        let step = offset.dot(n)
        guard abs(step) > 1e-6 else { return [] }
        let ts = box.corners.map { ($0 - line.origin).dot(n) / step }
        let kmin = Int((ts.min() ?? 0).rounded(.down)) - 1
        let kmax = Int((ts.max() ?? 0).rounded(.up)) + 1
        var result: [(DPoint, DPoint)] = []
        let period = line.dashes.reduce(0) { $0 + abs($1) }
        guard kmax - kmin < 20000 else { return [] }
        for kk in kmin...kmax {
            let start = line.origin + offset * Double(kk)
            for (t0, t1) in DGeom.clip(lineFrom: start, direction: d, loops: loops) {
                if period <= 1e-9 {
                    result.append((start + d * t0, start + d * t1))
                } else {
                    var t = (t0 / period).rounded(.down) * period
                    while t < t1 {
                        var u = t
                        for dash in line.dashes {
                            let len = abs(dash)
                            if dash >= 0 {
                                let a = max(u, t0), b = min(u + len, t1)
                                if dash == 0 { if u >= t0 && u <= t1 { result.append((start + d * u, start + d * (u + 0.001))) } }
                                else if b > a { result.append((start + d * a, start + d * b)) }
                            }
                            u += len
                        }
                        t += period
                        if result.count > limit { return result }
                    }
                }
            }
            if result.count > limit { break }
        }
        return result
    }
}
