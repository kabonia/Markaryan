import Foundation

/// Распашная дверь по сетке лидара: полотно, открытое во время скана, — вертикальная пластина почти в ширину проёма,
/// которая отходит от одного откоса. У этого откоса — петли; с какой стороны стены пластина — туда дверь и открывается.
/// Закрытую дверь (полотно в плоскости стены) и открытую на 180° (вдоль стены) так не разобрать — nil.
/// Не полотно: стена или шкаф у откоса — они идут дальше полотна или выше двери, бок холодильника — ниже верха двери,
/// или это предмет скана.
/// Только Foundation — проверяется тестом (Tests/Scan).
enum ScanDoors {
    struct Swing: Equatable {
        /// Петли — у начала проёма вдоль стены (`from`), иначе — у конца (`to`).
        var hingeAtFrom: Bool
        /// Полотно — в комнате (дверь открывается внутрь), иначе — за стеной (наружу).
        var inward: Bool
        /// Насколько было открыто полотно во время скана, градусы от закрытого.
        var angle: Double
        /// Видимая длина полотна, м.
        var length: Double
        /// Площадь полотна по сетке, м².
        var area: Double
    }

    /// Меньше этого полотна не принимаем, м².
    static let minArea = 0.25

    /// Точки у двери в осях стены (`ScanMirrors.Plane`: s — вдоль стены, r — от лица стены в комнату, h — от пола):
    /// s — проём ± 1,3 м, r — от −1,6 до 1,3 м, h — от 0,25 м до верха двери + 0,75 м. `from`/`to` — края проёма,
    /// `top` — верх двери, `jambDepth` — глубина откосов (толщина стены у двери). `blocked(s, r)` — место занято
    /// предметом скана (бок шкафа у двери — не полотно).
    static func swing(_ samples: [WallSample], from: Double, to: Double, top: Double, jambDepth: Double = 0.3,
                      blocked: (Double, Double) -> Bool = { _, _ in false }) -> Swing? {
        let width = to - from
        guard width >= 0.45, width <= 1.3, top >= 1.6, from.isFinite, to.isFinite, top.isFinite else { return nil }
        // Оси — от середины проёма: прямая полотна проходит рядом с ней, и отступ ρ укладывается в ±3 м, где бы дверь
        // ни стояла на длинной стене.
        let mid = (from + to) / 2
        let near: [WallSample] = samples.compactMap { w in
            guard abs(w.s - mid) <= width / 2 + 1.4, w.r >= -1.7, w.r <= 1.4 else { return nil }
            var shifted = w
            shifted.s -= mid
            return shifted
        }
        return centred(near, from: from - mid, to: to - mid, top: top, jambDepth: jambDepth, blocked: { blocked($0 + mid, $1) })
    }

    private static func centred(_ samples: [WallSample], from: Double, to: Double, top: Double, jambDepth: Double,
                                blocked: (Double, Double) -> Bool) -> Swing? {
        let low = 0.3, high = min(top - 0.12, 1.95)
        guard high - low >= 1.0 else { return nil }
        // Вертикальные грани по высоте полотна голосуют за прямую (Хаф): угол нормали φ — 90…270° (прямые вдоль стены —
        // на краю, их не берём), шаг 2°; отступ ρ = s·cos φ + r·sin φ, шаг 1 см.
        let angles = 90, rhoMin = -3.0, rhoBins = 600
        var votes = [Double](repeating: 0, count: angles * rhoBins)
        var faces: [(w: WallSample, phi: Double)] = []
        // Торцы откосов: полотно, открытое на 90°, лежит с ними на одной прямой — они не полотно.
        let depth = min(0.6, max(0.05, jambDepth))
        func jamb(_ w: WallSample) -> Bool {
            (abs(w.s - from) <= 0.06 || abs(w.s - to) <= 0.06) && w.r >= -depth - 0.03 && w.r <= 0.03
        }
        for w in samples {
            guard abs(w.nz) < 0.3, w.h >= low, w.h <= high, !jamb(w) else { continue }
            let length = hypot(w.ns, w.nr)
            guard length > 0.9 else { continue }
            var phi = atan2(w.nr, w.ns) * 180 / .pi
            phi = phi.truncatingRemainder(dividingBy: 180)
            if phi < 0 { phi += 180 }
            if phi < 90 { phi += 180 }
            // Полотно открыто на 15…135° — его прямая не ближе 15° к стене.
            guard abs(phi - 180) <= 76 else { continue }
            faces.append((w, phi))
            let k = min(angles - 1, max(0, Int((phi - 90) / 2)))
            let rad = (Double(k) * 2 + 91) * .pi / 180
            let rho = w.s * cos(rad) + w.r * sin(rad)
            let j = Int(((rho - rhoMin) * 100).rounded())
            guard j >= 0, j < rhoBins else { continue }
            votes[k * rhoBins + j] += w.a
        }
        guard faces.count >= 20 else { return nil }
        // Пики: сумма по ±2° и ±2 см; соседние с уже взятым пиком (±10°, ±10 см) не берём. Восемь: стены и мебель у двери
        // дают прямые сильнее полотна.
        func score(_ k: Int, _ j: Int) -> Double {
            var sum = 0.0
            for dk in -1...1 where k + dk >= 0 && k + dk < angles {
                for dj in -2...2 where j + dj >= 0 && j + dj < rhoBins { sum += votes[(k + dk) * rhoBins + j + dj] }
            }
            return sum
        }
        var peaks: [(k: Int, j: Int, score: Double)] = []
        var taken: [(k: Int, j: Int)] = []
        for _ in 0..<8 {
            var best: (k: Int, j: Int, score: Double)?
            for k in 0..<angles {
                for j in 0..<rhoBins where votes[k * rhoBins + j] > 0 {
                    guard !taken.contains(where: { abs($0.k - k) <= 5 && abs($0.j - j) <= 10 }) else { continue }
                    let value = score(k, j)
                    if value > (best?.score ?? 0.1) { best = (k, j, value) }
                }
            }
            guard let best else { break }
            peaks.append(best)
            taken.append((best.k, best.j))
        }
        var found: [Swing] = []
        for peak in peaks {
            let phi = Double(peak.k) * 2 + 91
            let rad = phi * .pi / 180
            let rho = rhoMin + Double(peak.j) / 100
            if let swing = leaf(faces, phi: phi, normal: (cos(rad), sin(rad)), rho: rho, from: from, to: to, top: top,
                                low: low, high: high, samples: samples, blocked: blocked) {
                found.append(swing)
            }
        }
        guard let best = found.max(by: { $0.area < $1.area }), best.area >= minArea else { return nil }
        // Другое полотно (другие петли или другая сторона) почти такое же — не знаем, какое настоящее.
        let rival = found.contains { ($0.hingeAtFrom != best.hingeAtFrom || $0.inward != best.inward) && $0.area >= 0.6 * best.area }
        return rival ? nil : best
    }

    /// Полотно на прямой пика: точки в полосе ±3,5 см с той же нормалью, уточнённая прямая, концы, петля, сторона,
    /// проверки «не стена и не шкаф».
    private static func leaf(_ faces: [(w: WallSample, phi: Double)], phi: Double, normal: (Double, Double), rho: Double,
                             from: Double, to: Double, top: Double, low: Double, high: Double, samples: [WallSample],
                             blocked: (Double, Double) -> Bool) -> Swing? {
        // Прямая: точка и направление; уточняется по самим точкам (главная ось), два раза.
        var point = (s: normal.0 * rho, r: normal.1 * rho)
        var dir = (s: -normal.1, r: normal.0)
        var inliers: [WallSample] = []
        for pass in 0..<3 {
            let band = pass == 0 ? 0.035 : 0.03
            inliers = faces.compactMap { face in
                let off = (face.w.s - point.s) * -dir.r + (face.w.r - point.r) * dir.s
                return abs(off) <= band && abs(face.phi - phi) <= 12 ? face.w : nil
            }
            let total = inliers.reduce(0) { $0 + $1.a }
            guard total > 0.05 else { return nil }
            let cs = inliers.reduce(0) { $0 + $1.s * $1.a } / total, cr = inliers.reduce(0) { $0 + $1.r * $1.a } / total
            var xx = 0.0, xy = 0.0, yy = 0.0
            for w in inliers {
                let ds = w.s - cs, dr = w.r - cr
                xx += ds * ds * w.a; xy += ds * dr * w.a; yy += dr * dr * w.a
            }
            let theta = 0.5 * atan2(2 * xy, xx - yy)
            point = (cs, cr)
            dir = (cos(theta), sin(theta))
        }
        // Концы полотна: 3‑й и 97‑й процентили по длине.
        let along = inliers.map { (t: ($0.s - point.s) * dir.s + ($0.r - point.r) * dir.r, a: $0.a) }.sorted { $0.t < $1.t }
        let total = along.reduce(0) { $0 + $1.a }
        func percentile(_ q: Double) -> Double {
            var sum = 0.0
            for item in along {
                sum += item.a
                if sum >= q * total { return item.t }
            }
            return along.last?.t ?? 0
        }
        let t0 = percentile(0.03), t1 = percentile(0.97)
        let length = t1 - t0
        let width = to - from
        guard length >= max(0.4, 0.55 * width), length <= width + 0.15 else { return nil }
        let ends = [(s: point.s + dir.s * t0, r: point.r + dir.r * t0), (s: point.s + dir.s * t1, r: point.r + dir.r * t1)]
        // Петля — конец у откоса (± 15 см вдоль стены, не дальше 60 см за лицо стены), свободный конец — в стороне от стены.
        var choice: (hinge: Int, atFrom: Bool, gap: Double)?
        for hinge in 0..<2 {
            let end = ends[hinge], free = ends[1 - hinge]
            guard end.r >= -0.6, end.r <= 0.12, abs(free.r) >= 0.2 else { continue }
            for atFrom in [true, false] {
                let gap = abs(end.s - (atFrom ? from : to))
                guard gap <= 0.15, gap < (choice?.gap ?? .infinity) else { continue }
                choice = (hinge, atFrom, gap)
            }
        }
        guard let choice else { return nil }
        let hinge = ends[choice.hinge], free = ends[1 - choice.hinge]
        let leafDir = (s: (free.s - hinge.s) / length, r: (free.r - hinge.r) / length)
        let closed = choice.atFrom ? 1.0 : -1.0
        let angle = acos(max(-1, min(1, leafDir.s * closed))) * 180 / .pi
        guard angle >= 15, angle <= 135 else { return nil }
        let inward = free.r > hinge.r
        // Площадь и покрытие: по длине (клетки 10 см) и по высоте (клетки 20 см).
        let direction = choice.hinge == 0 ? 1.0 : -1.0
        var area = 0.0
        var cellsAlong = Set<Int>(), cellsUp = Set<Int>()
        for w in inliers {
            let t = (w.s - point.s) * dir.s + (w.r - point.r) * dir.r
            guard t >= t0, t <= t1 else { continue }
            area += w.a
            cellsAlong.insert(Int((t - t0) / 0.1))
            cellsUp.insert(Int((w.h - low) / 0.2))
        }
        let alongCells = max(1, Int((length / 0.1).rounded(.up))), upCells = max(1, Int(((high - low) / 0.2).rounded(.up)))
        guard Double(cellsAlong.count) >= 0.6 * Double(alongCells), Double(cellsUp.count) >= 0.5 * Double(upCells) else { return nil }
        // Не стена: дальше свободного конца и выше двери на той же прямой почти ничего.
        let perLength = area / length, perHeight = area / (high - low)
        var beyond = 0.0, above = 0.0
        for w in samples where abs(w.nz) < 0.3 {
            let off = (w.s - point.s) * -dir.r + (w.r - point.r) * dir.s
            guard abs(off) <= 0.035 else { continue }
            let t = (w.s - point.s) * dir.s + (w.r - point.r) * dir.r
            let past = direction > 0 ? t - t1 : t0 - t
            if past >= 0.08, past <= 0.7, w.h >= low, w.h <= high { beyond += w.a }
            if t >= t0, t <= t1, w.h >= top + 0.08, w.h <= top + 0.7 { above += w.a }
        }
        guard beyond / 0.62 <= 0.3 * perLength, above / 0.62 <= 0.3 * perHeight else { return nil }
        // Полотно — почти до верха двери (над ним зазор 1–3 см): бок холодильника или шкафа ниже двери — не полотно.
        var heights: [(h: Double, a: Double)] = []
        let cosLimit = cos(12 * Double.pi / 180)
        for w in samples where abs(w.nz) < 0.3 && w.h >= low && w.h <= top + 0.08 {
            let off = (w.s - point.s) * -dir.r + (w.r - point.r) * dir.s
            let t = (w.s - point.s) * dir.s + (w.r - point.r) * dir.r
            let n = hypot(w.ns, w.nr)
            guard abs(off) <= 0.035, t >= t0, t <= t1, n > 0.9, abs(w.ns * -dir.r + w.nr * dir.s) / n >= cosLimit else { continue }
            heights.append((w.h, w.a))
        }
        heights.sort { $0.h < $1.h }
        let heightTotal = heights.reduce(0) { $0 + $1.a }
        var reach = 0.0, sum = 0.0
        for item in heights {
            sum += item.a
            if sum >= 0.97 * heightTotal { reach = item.h; break }
        }
        guard reach >= top - 0.15 else { return nil }
        // Не предмет скана (бок шкафа, стеллаж у двери).
        let marks = [0.25, 0.5, 0.75].map { (s: hinge.s + leafDir.s * length * $0, r: hinge.r + leafDir.r * length * $0) }
        guard marks.filter({ blocked($0.s, $0.r) }).count < 2 else { return nil }
        return Swing(hingeAtFrom: choice.atFrom, inward: inward, angle: angle, length: length, area: area)
    }
}
