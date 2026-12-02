import Foundation

// MARK: - Замеры по 3D‑модели: уровень земли, объём кучи над землёй, площадь, машины вывоза.
// Только Foundation — проверяется тестами. Координаты модели: y — вверх, метры (модели Object Capture — в метрах).

enum MeshMeasure {
    /// Уровень земли: медиана самых низких 10 % вершин по краю модели (земля вокруг кучи), иначе — по всем вершинам.
    static func groundLevel(_ v: [P3]) -> Double {
        guard !v.isEmpty else { return 0 }
        let xs = v.map(\.x), zs = v.map(\.z)
        let x0 = (xs.min() ?? 0), x1 = (xs.max() ?? 0), z0 = (zs.min() ?? 0), z1 = (zs.max() ?? 0)
        let margin = 0.15 * max(x1 - x0, z1 - z0)
        let border = v.filter { $0.x < x0 + margin || $0.x > x1 - margin || $0.z < z0 + margin || $0.z > z1 - margin }
        let pool = (border.count >= 20 ? border : v).map(\.y).sorted()
        let low = Array(pool.prefix(max(1, pool.count / 10)))
        return low[low.count / 2]
    }

    /// Объём между поверхностью и землёй, м³. Каждый треугольник — вертикальная призма до земли со знаком «смотрит вверх/вниз»:
    /// для открытой поверхности (куча, рельеф) это объём под ней, для замкнутого предмета — его объём над землёй.
    /// `inside` — только треугольники с центром в выбранной области (куча, а не забор рядом).
    static func volumeAbove(_ v: [P3], triangles: [(Int, Int, Int)], ground: Double, inside: ((P2) -> Bool)? = nil) -> Double {
        var volume = 0.0
        for (a, b, c) in triangles {
            guard a < v.count, b < v.count, c < v.count else { continue }
            let p0 = v[a], p1 = v[b], p2 = v[c]
            if let inside, !inside(P2(x: (p0.x + p1.x + p2.x) / 3, z: (p0.z + p1.z + p2.z) / 3)) { continue }
            let h = max(0, (p0.y + p1.y + p2.y) / 3 - ground)
            guard h > 0 else { continue }
            let normalY = (p1 - p0).cross(p2 - p0).y     // = удвоенная площадь проекции со знаком
            volume += normalY / 2 * h
        }
        return abs(volume)
    }

    /// Площадь поверхности модели в области (м²) — для окраски, укрытия плёнкой и т. п.
    static func surfaceArea(_ v: [P3], triangles: [(Int, Int, Int)], inside: ((P2) -> Bool)? = nil) -> Double {
        triangles.reduce(0) { sum, t in
            guard t.0 < v.count, t.1 < v.count, t.2 < v.count else { return sum }
            let p0 = v[t.0], p1 = v[t.1], p2 = v[t.2]
            if let inside, !inside(P2(x: (p0.x + p1.x + p2.x) / 3, z: (p0.z + p1.z + p2.z) / 3)) { return sum }
            return sum + (p1 - p0).cross(p2 - p0).length / 2
        }
    }

    /// Сколько машин: по кузову (м³) с запасом 10 % на неплотную загрузку.
    static func trucks(_ volume: Double, body: Double) -> Int { volume <= 0 ? 0 : Int(ceil(volume * 1.1 / body)) }

    /// Куча целиком по одному касанию.
    struct Heap {
        var volume: Double      // м³ над основанием
        var footprint: Double   // м², площадь основания
        var height: Double      // м, наибольшая высота над основанием
        var surface: Double     // м², поверхность (плёнка, укрывной материал)
        var toe: [P3]           // подошва кучи — замкнутый контур
        var slopePct: Double    // уклон земли под кучей, %
    }

    /// Подошва ищется сама: 36 лучей от точки касания вниз по склону — до места, где склон выполаживается
    /// (земля) или снова начинается подъём (соседний предмет). По точкам подошвы — плоскость основания,
    /// поэтому объём верный и на участке с уклоном. Как в профессиональных программах для складов сыпучих.
    static func heap(_ v: [P3], triangles: [(Int, Int, Int)], seed: P2) -> Heap? {
        guard v.count >= 3, !triangles.isEmpty else { return nil }
        var x0 = Double.infinity, x1 = -Double.infinity, z0 = Double.infinity, z1 = -Double.infinity
        for p in v { x0 = min(x0, p.x); x1 = max(x1, p.x); z0 = min(z0, p.z); z1 = max(z1, p.z) }
        let spacing = (max((x1 - x0) * (z1 - z0), 1e-4) / Double(v.count)).squareRoot()
        let cell = min(0.5, max(0.03, spacing * 1.5))
        let cols = Int((x1 - x0) / cell) + 1, rows = Int((z1 - z0) / cell) + 1
        guard cols * rows <= 4_000_000 else { return nil }
        // Верх поверхности по клеткам.
        var top = [Double](repeating: -.infinity, count: cols * rows)
        for p in v {
            let i = min(cols - 1, max(0, Int((p.x - x0) / cell))), j = min(rows - 1, max(0, Int((p.z - z0) / cell)))
            top[j * cols + i] = max(top[j * cols + i], p.y)
        }
        // Сглаживание 3 × 3 (убирает «ступеньки» от максимума в клетке) и плавная высота между клетками.
        var smooth = [Double](repeating: -.infinity, count: cols * rows)
        for j in 0..<rows { for i in 0..<cols {
            var sum = 0.0, n = 0.0
            for dj in -1...1 { for di in -1...1 {
                let ii = i + di, jj = j + dj
                guard ii >= 0, jj >= 0, ii < cols, jj < rows, top[jj * cols + ii] > -.infinity else { continue }
                sum += top[jj * cols + ii]; n += 1
            } }
            if n > 0 { smooth[j * cols + i] = sum / n }
        } }
        func height(_ x: Double, _ z: Double) -> Double? {
            let fx = (x - x0) / cell - 0.5, fz = (z - z0) / cell - 0.5
            let i = Int(fx.rounded(.down)), j = Int(fz.rounded(.down))
            let tx = fx - Double(i), tz = fz - Double(j)
            var sum = 0.0, weight = 0.0
            for (di, dj, w) in [(0, 0, (1 - tx) * (1 - tz)), (1, 0, tx * (1 - tz)), (0, 1, (1 - tx) * tz), (1, 1, tx * tz)] {
                let ii = i + di, jj = j + dj
                guard ii >= 0, jj >= 0, ii < cols, jj < rows, smooth[jj * cols + ii] > -.infinity else { continue }
                sum += smooth[jj * cols + ii] * w; weight += w
            }
            return weight > 1e-6 ? sum / weight : nil
        }
        guard let h0 = height(seed.x, seed.z) else { return nil }
        let window = max(0.3, 3 * cell)
        let reach = max(x1 - x0, z1 - z0)
        var toe: [P3] = []
        for k in 0..<36 {
            let a = Double(k) / 36 * 2 * .pi
            let d = P2(x: cos(a), z: sin(a))
            var samples: [(s: Double, h: Double)] = [(0, h0)]
            var lowest = 0, foot: Int?, misses = 0, steep = false
            var s = cell
            while s < reach {
                let p = seed + d * s
                if let h = height(p.x, p.z) {
                    misses = 0
                    samples.append((s, h))
                    // Низ считаем только после спуска по склону: через вершину луч может сначала идти вверх.
                    if steep && h < samples[lowest].h { lowest = samples.count - 1 }
                    if steep && h > samples[lowest].h + 0.15 { foot = lowest; break }     // спустились и снова вверх — соседний предмет
                    if let b = samples.lastIndex(where: { $0.s <= s - window }) {
                        let slope = (samples[b].h - h) / (s - samples[b].s)
                        if slope > 0.3 && !steep { steep = true; lowest = samples.count - 1 }
                        if steep && slope < 0.15 { foot = samples.count - 1; break }    // выположилось — уже земля
                    }
                } else {
                    misses += 1
                    if misses > 3 { break }                                             // модель кончилась
                }
                s += cell
            }
            let m = samples[foot ?? lowest]
            let p = seed + d * m.s
            toe.append(P3(x: p.x, y: m.h, z: p.z))
        }
        // Плоскость основания y = a·x + b·z + c по подошве; выбросы (луч ушёл далеко) — отбрасываем и пересчитываем.
        func fit(_ pts: [P3]) -> (Double, Double, Double)? {
            var sxx = 0.0, sxz = 0.0, szz = 0.0, sx = 0.0, sz = 0.0, sy = 0.0, sxy = 0.0, szy = 0.0
            let n = Double(pts.count)
            for p in pts { sxx += p.x * p.x; sxz += p.x * p.z; szz += p.z * p.z; sx += p.x; sz += p.z; sy += p.y; sxy += p.x * p.y; szy += p.z * p.y }
            let m = [[sxx, sxz, sx], [sxz, szz, sz], [sx, sz, n]], r = [sxy, szy, sy]
            func det(_ a: [[Double]]) -> Double {
                a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0]) + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
            }
            let dm = det(m)
            guard abs(dm) > 1e-9 else { return nil }
            func col(_ i: Int) -> [[Double]] { m.enumerated().map { row in row.element.enumerated().map { $0.offset == i ? r[row.offset] : $0.element } } }
            return (det(col(0)) / dm, det(col(1)) / dm, det(col(2)) / dm)
        }
        let flat: (Double, Double, Double) = (0, 0, toe.map(\.y).sorted()[toe.count / 2])
        var plane = fit(toe) ?? flat
        let residuals = toe.map { abs($0.y - (plane.0 * $0.x + plane.1 * $0.z + plane.2)) }
        let limit = residuals.sorted()[Int(Double(residuals.count) * 0.8)] + 0.03
        let kept = zip(toe, residuals).filter { $0.1 <= limit }.map(\.0)
        if kept.count >= 6, let refit = fit(kept) { plane = refit }
        if (plane.0 * plane.0 + plane.1 * plane.1).squareRoot() > 0.6 { plane = flat }    // круче 31° — не земля
        let base: (Double, Double) -> Double = { plane.0 * $0 + plane.1 * $1 + plane.2 }
        // Контур подошвы и что внутри.
        let poly = toe.map { P2(x: $0.x, z: $0.z) }
        func inside(_ p: P2) -> Bool {
            var c = false
            var j = poly.count - 1
            for i in 0..<poly.count {
                let a = poly[i], b = poly[j]
                if (a.z > p.z) != (b.z > p.z), p.x < (b.x - a.x) * (p.z - a.z) / (b.z - a.z) + a.x { c.toggle() }
                j = i
            }
            return c
        }
        var volume = 0.0, surface = 0.0, peak = 0.0
        for (a, b, c) in triangles {
            guard a < v.count, b < v.count, c < v.count else { continue }
            let p0 = v[a], p1 = v[b], p2 = v[c]
            guard inside(P2(x: (p0.x + p1.x + p2.x) / 3, z: (p0.z + p1.z + p2.z) / 3)) else { continue }
            let n = (p1 - p0).cross(p2 - p0)
            surface += n.length / 2
            let h = ((p0.y - base(p0.x, p0.z)) + (p1.y - base(p1.x, p1.z)) + (p2.y - base(p2.x, p2.z))) / 3
            peak = max(peak, p0.y - base(p0.x, p0.z), p1.y - base(p1.x, p1.z), p2.y - base(p2.x, p2.z))
            if h > 0 { volume += n.y / 2 * h }
        }
        // Площадь основания — клетки внутри подошвы, где поверхность выше земли на 3 см и больше.
        var cells = 0
        for j in 0..<rows { for i in 0..<cols where smooth[j * cols + i] > -.infinity {
            let x = x0 + (Double(i) + 0.5) * cell, z = z0 + (Double(j) + 0.5) * cell
            if smooth[j * cols + i] - base(x, z) > 0.03, inside(P2(x: x, z: z)) { cells += 1 }
        } }
        let ground = toe.map { P3(x: $0.x, y: base($0.x, $0.z), z: $0.z) }
        return Heap(volume: abs(volume), footprint: Double(cells) * cell * cell, height: peak, surface: surface, toe: ground,
                    slopePct: (plane.0 * plane.0 + plane.1 * plane.1).squareRoot() * 100)
    }

    /// Яма, котлован, траншея: та же «куча», только вниз — считаем по перевёрнутой модели. `height` — глубина.
    static func pit(_ v: [P3], triangles: [(Int, Int, Int)], seed: P2) -> Heap? {
        guard var h = heap(v.map { P3(x: $0.x, y: -$0.y, z: $0.z) }, triangles: triangles, seed: seed) else { return nil }
        h.toe = h.toe.map { P3(x: $0.x, y: -$0.y, z: $0.z) }
        return h
    }

    /// Что под пальцем: куча или яма. Ноль — не нашли ни того, ни другого.
    static func heapOrPit(_ v: [P3], triangles: [(Int, Int, Int)], seed: P2, minHeight: Double = 0.08) -> (heap: Heap, pit: Bool)? {
        if let h = heap(v, triangles: triangles, seed: seed), h.height >= minHeight, h.volume > 0.005 { return (h, false) }
        if let h = pit(v, triangles: triangles, seed: seed), h.height >= minHeight, h.volume > 0.005 { return (h, true) }
        return nil
    }

    /// Площадь плоского многоугольника по точкам в 3D (стена, скат, проём) — формула Ньюэлла.
    static func polygonArea(_ p: [P3]) -> Double {
        guard p.count >= 3 else { return 0 }
        var n = P3(x: 0, y: 0, z: 0)
        for i in 1..<(p.count - 1) { n = n + (p[i] - p[0]).cross(p[i + 1] - p[0]) }
        return n.length / 2
    }

    /// Грунт из ямы в кузове занимает больше места: коэффициент разрыхления ≈ 1,25.
    static let swell = 1.25
}
