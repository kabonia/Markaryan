import Foundation

// MARK: - Откосы проёмов и зеркала по сетке лидара
//
// RoomPlan ставит окна и проходы с ошибкой в 5–20 см, а зеркало лидар видит как дыру в стене: луч уходит от зеркала
// в комнату, и за стеной появляется её отражение. Здесь — общая математика для плана (`ScanOpenings`), 3D‑модели
// комнаты (`RoomModelBuilder`) и деталей (`ScanFeatureFinder`): откосы проёма по сетке и проверка «за стеной —
// отражение комнаты». Только Foundation.

/// Точка сетки в осях стены: `s` — вдоль стены, `r` — от поверхности стены в комнату (за стеной — меньше нуля),
/// `h` — высота от пола; нормаль: `ns` — вдоль стены, `nr` — в комнату, `nz` — вверх; `a` — площадь, м².
struct WallSample {
    var s: Double
    var r: Double
    var h: Double
    var ns: Double
    var nr: Double
    var nz: Double
    var a: Double
}

/// Точка поверхности в осях комнаты: `p` — (x, y по плану, высота от пола), `n` — единичная нормаль в тех же осях,
/// `a` — площадь, м².
struct SurfacePoint {
    var p: SIMD3<Double>
    var n: SIMD3<Double>
    var a: Double
}

enum ScanMirrors {
    /// Поверхность стены по сетке: точка на ней у пола, единичные «вдоль стены» и «в комнату» (обе горизонтальные).
    struct Plane {
        var origin: SIMD3<Double>
        var along: SIMD3<Double>
        var normal: SIMD3<Double>

        func sample(_ point: SurfacePoint) -> WallSample {
            let rel = point.p - origin
            return WallSample(s: (rel * along).sum(), r: (rel * normal).sum(), h: rel.z,
                              ns: (point.n * along).sum(), nr: (point.n * normal).sum(), nz: point.n.z, a: point.a)
        }
    }

    // MARK: Откосы

    /// Край проёма по его откосу.
    struct Edge: Equatable {
        /// Где откос выходит на поверхность стены: вдоль стены (бока) или по высоте (верх, низ), м.
        var at: Double
        /// Глубина откоса за поверхностью стены, м.
        var depth: Double
        /// Площадь точек откоса, м².
        var support: Double
        /// Доля точек этой стороны, которые легли на одну плоскость откоса: у арки верх изогнут — доля мала.
        var share: Double
        /// Та же грань продолжается перед стеной, в комнате, м²: у зеркала рядом со шкафом отражение его боковины
        /// выглядит откосом — но боковина есть и перед стеной. У настоящего откоса перед стеной ничего (наличник тоньше 3 см).
        var front = 0.0

        /// Откос говорит, что в стене настоящее отверстие: не глубже 60 см (отражение боковой стены уходит вглубь
        /// на всю комнату) и не продолжается перед стеной.
        var real: Bool { depth < 0.6 && front < 0.5 * support }
    }

    struct Reveals: Equatable {
        var left: Edge?
        var right: Edge?
        var head: Edge?
        var sill: Edge?
        /// Виден хоть один откос.
        var any: Bool { left != nil || right != nil || head != nil || sill != nil }
        /// В стене настоящее отверстие: настоящий бок или верх (подоконник не в счёт — отражение столешницы под зеркалом
        /// выглядит так же). У зеркала таких откосов нет.
        var real: Bool { [left, right, head].contains { $0?.real == true } }
    }

    /// Откосы проёма `from…to` (вдоль стены) и `bottom…top` (по высоте), которые дал скан: каждый край ищется в `reach`
    /// от своего места. Бока — грани, смотрящие в проём, верх — грань вниз, низ (`sill`, у окна) — подоконник:
    /// в толще стены, а не виден — доска в комнате. Край — там, где откос выходит на поверхность стены: у откоса
    /// с раскрытием — самое широкое место. Откос должен доходить до поверхности стены — рама и импост в глубине не он.
    static func reveals(_ samples: [WallSample], from: Double, to: Double, bottom: Double, top: Double,
                        sill: Bool, reach: Double = 0.4) -> Reveals {
        var result = Reveals()
        let tall = top - bottom, wide = to - from
        guard tall > 0.2, wide > 0.2, tall.isFinite, wide.isFinite else { return result }
        // Бока — по средней части высоты: у верха и низа откосы сходятся углами.
        let band = max(0.08, 0.15 * tall)
        let h0 = bottom + band, h1 = top - band
        if h1 - h0 >= 0.15 {
            var left: [Item] = [], right: [Item] = []
            for p in samples where abs(p.nz) < 0.35 && p.r >= -0.65 && p.r <= 0.01 && p.h >= h0 && p.h <= h1 {
                if p.ns >= 0.55, abs(p.s - from) <= reach { left.append(Item(x: p.s, r: p.r, y: p.h, a: p.a)) }
                if p.ns <= -0.55, abs(p.s - to) <= reach { right.append(Item(x: p.s, r: p.r, y: p.h, a: p.a)) }
            }
            result.left = fit(left, cover: h0...h1, minDepth: 0.025).map { front($0, samples) { $0.ns >= 0.55 && abs($0.nz) < 0.35 && $0.h >= h0 && $0.h <= h1 ? $0.s : nil } }
            result.right = fit(right, cover: h0...h1, minDepth: 0.025).map { front($0, samples) { $0.ns <= -0.55 && abs($0.nz) < 0.35 && $0.h >= h0 && $0.h <= h1 ? $0.s : nil } }
        }
        // Верх и низ — по средней части ширины (между найденными боками).
        let a = result.left?.at ?? from, b = result.right?.at ?? to
        let margin = max(0.05, 0.15 * (b - a))
        let s0 = a + margin, s1 = b - margin
        guard s1 - s0 >= 0.15 else { return result }
        var head: [Item] = [], low: [Item] = []
        for p in samples where p.s >= s0 && p.s <= s1 && p.r >= -0.65 {
            if p.nz <= -0.75, p.r <= 0.01, abs(p.h - top) <= reach { head.append(Item(x: p.h, r: p.r, y: p.s, a: p.a)) }
            if sill, p.nz >= 0.75, p.r <= 0.3, abs(p.h - bottom) <= reach, p.h >= 0.15 { low.append(Item(x: p.h, r: p.r, y: p.s, a: p.a)) }
        }
        result.head = fit(head, cover: s0...s1, minDepth: 0.025).map { front($0, samples) { $0.nz <= -0.75 && $0.s >= s0 && $0.s <= s1 ? $0.h : nil } }
        if sill {
            // Подоконник в толще стены точнее доски в комнате: под доской бывает батарея, рядом — стол.
            let inner = low.filter { $0.r <= 0.02 }
            result.sill = fit(inner.reduce(0) { $0 + $1.a } >= 0.01 ? inner : low, cover: s0...s1, minDepth: 0)
        }
        return result
    }

    /// Площадь той же грани перед стеной: точки, для которых `position` даёт положение (та же ориентация), в 5 см от края
    /// откоса и от 3 см до его глубины в комнату.
    private static func front(_ edge: Edge, _ samples: [WallSample], _ position: (WallSample) -> Double?) -> Edge {
        var edge = edge
        let reach = min(0.45, edge.depth + 0.05)
        for p in samples where p.r >= 0.03 && p.r <= reach {
            if let x = position(p), abs(x - edge.at) <= 0.05 { edge.front += p.a }
        }
        return edge
    }

    /// Сколько у места стены `s0…s1`, `h0…h1` поверхности на самой стене (`on`) и чего‑то за ней, смотрящего в комнату
    /// (`behind`: рама, стекло, отражение), м²; `area` — площадь места.
    static func wall(_ samples: [WallSample], s0: Double, s1: Double, h0: Double, h1: Double) -> (on: Double, behind: Double, area: Double) {
        guard s1 > s0, h1 > h0 else { return (0, 0, 0) }
        var on = 0.0, behind = 0.0
        for p in samples where p.s >= s0 && p.s <= s1 && p.h >= h0 && p.h <= h1 {
            if p.nr >= 0.8, abs(p.r) <= 0.04 { on += p.a } else if p.nr >= 0.5, p.r < -0.06, p.r >= -0.7 { behind += p.a }
        }
        return (on, behind, (s1 - s0) * (h1 - h0))
    }

    private struct Item {
        /// Положение края (вдоль стены или по высоте).
        var x: Double
        var r: Double
        /// Положение по длине откоса — для покрытия.
        var y: Double
        var a: Double
    }

    /// Плоскость откоса: пик положения у поверхности стены (20 см от неё), затем прямая x = at + наклон·r по точкам
    /// в 3,5 см от неё (откос с раскрытием — наклонная). nil — откоса нет: мало точек, не доходит до стены, мельче
    /// `minDepth` или виден меньше чем на половине своей длины.
    private static func fit(_ items: [Item], cover: ClosedRange<Double>, minDepth: Double) -> Edge? {
        guard items.count >= 6 else { return nil }
        let face = items.filter { $0.r >= -0.2 }
        guard face.reduce(0, { $0 + $1.a }) >= 0.004, let lo = face.map(\.x).min(), let hi = face.map(\.x).max() else { return nil }
        let count = max(1, Int(((hi - lo) / 0.01).rounded(.up)) + 1)
        guard count <= 400 else { return nil }
        var bins = [Double](repeating: 0, count: count)
        for item in face { bins[min(count - 1, max(0, Int(((item.x - lo) / 0.01).rounded())))] += item.a }
        var peak = 0, best = -1.0
        for i in 0..<count {
            let sum = bins[max(0, i - 1)...min(count - 1, i + 1)].reduce(0, +)
            if sum > best { best = sum; peak = i }
        }
        var at = lo + Double(peak) * 0.01, slope = 0.0
        var inliers: [Item] = []
        for _ in 0..<4 {
            inliers = items.filter { abs($0.x - (at + slope * $0.r)) <= 0.035 }
            let w = inliers.reduce(0) { $0 + $1.a }
            guard w > 0 else { return nil }
            let mr = inliers.reduce(0) { $0 + $1.a * $1.r } / w
            let mx = inliers.reduce(0) { $0 + $1.a * $1.x } / w
            var srr = 0.0, srx = 0.0
            for item in inliers {
                srr += item.a * (item.r - mr) * (item.r - mr)
                srx += item.a * (item.r - mr) * (item.x - mx)
            }
            let span = (inliers.map(\.r).max() ?? 0) - (inliers.map(\.r).min() ?? 0)
            // Наклон — только по откосу заметной глубины: по узкой полоске он случаен.
            slope = span >= 0.08 && srr > 1e-9 ? max(-0.6, min(0.6, srx / srr)) : 0
            at = mx - slope * mr
        }
        let support = inliers.reduce(0) { $0 + $1.a }
        let atFace = inliers.filter { $0.r >= -0.08 }.reduce(0) { $0 + $1.a }
        guard support >= 0.012, atFace >= 0.004, at.isFinite else { return nil }
        // Глубина — по самым глубоким 3 % площади.
        var depth = 0.0, sum = 0.0
        for item in inliers.sorted(by: { $0.r < $1.r }) {
            sum += item.a
            if sum >= 0.03 * support { depth = max(0, -item.r); break }
        }
        guard depth >= minDepth else { return nil }
        // Откос виден хотя бы на половине своей длины (клетки по 10 см).
        let cells = max(1, Int(((cover.upperBound - cover.lowerBound) / 0.1).rounded(.up)))
        var seen = [Bool](repeating: false, count: cells)
        for item in inliers where cover.contains(item.y) {
            seen[min(cells - 1, max(0, Int((item.y - cover.lowerBound) / 0.1)))] = true
        }
        guard Double(seen.filter { $0 }.count) >= 0.5 * Double(cells) else { return nil }
        let all = items.reduce(0) { $0 + $1.a }
        return Edge(at: at, depth: depth, support: support, share: all > 0 ? support / all : 0)
    }

    // MARK: Зеркала

    /// Поверхности комнаты, с которыми сверяется отражение: точки в клетках по 5 см.
    final class Room {
        static let cell = 0.05
        private let points: [SurfacePoint]
        private var cells: [SIMD3<Int32>: [Int32]] = [:]

        init(_ points: [SurfacePoint]) {
            self.points = points
            cells.reserveCapacity(points.count / 2)
            for (i, point) in points.enumerated() { cells[Self.key(point.p), default: []].append(Int32(i)) }
        }

        var isEmpty: Bool { points.isEmpty }

        static func key(_ p: SIMD3<Double>) -> SIMD3<Int32> {
            SIMD3(Int32(max(-1e6, min(1e6, (p.x / cell).rounded(.down)))), Int32(max(-1e6, min(1e6, (p.y / cell).rounded(.down)))),
                  Int32(max(-1e6, min(1e6, (p.z / cell).rounded(.down)))))
        }

        /// Есть ли поверхность ближе 5 см к точке с почти той же нормалью (|косинус| ≥ 0,7: сторона грани по обходу
        /// треугольника в сетке ARKit не всегда та, что видна).
        func matches(_ p: SIMD3<Double>, normal: SIMD3<Double>) -> Bool {
            let k = Self.key(p)
            for dx: Int32 in -1...1 {
                for dy: Int32 in -1...1 {
                    for dz: Int32 in -1...1 {
                        guard let list = cells[SIMD3(k.x &+ dx, k.y &+ dy, k.z &+ dz)] else { continue }
                        for i in list {
                            let q = points[Int(i)]
                            let d = q.p - p
                            if (d * d).sum() <= 0.0025, abs((q.n * normal).sum()) >= 0.7 { return true }
                        }
                    }
                }
            }
            return false
        }
    }

    /// Что за местом стены: отражённое и совпавшее с комнатой.
    struct Verdict: Equatable {
        /// Площадь поверхностей за местом (глубже 8 см за стеной, не дальше 7 м), м².
        var behind = 0.0
        /// Сколько из неё после отражения легло на поверхности комнаты, м².
        var matched = 0.0
        /// Где поверхность зеркала относительно стены (в комнату — больше нуля), м.
        var offset = 0.0
        var share: Double { behind > 0 ? matched / behind : 0 }

        /// Зеркало: за местом достаточно поверхностей, и не меньше `share` их — отражение комнаты (от `matched` м²).
        func mirror(share least: Double, matched area: Double) -> Bool { behind >= 0.1 && matched >= area && share >= least }
    }

    /// Пороги «это зеркало»: окно со скана — строже (за стеклом бывает балкон, ночью стекло само отражает).
    static let openingShare = 0.45, openingMatched = 0.08
    static let windowShare = 0.6, windowMatched = 0.15
    static let voidShare = 0.4, voidMatched = 0.08

    /// Отражение за местом стены `s0…s1`, `h0…h1`: поверхности за ней (`candidates` — точки вне комнаты), которые видны
    /// через это место, отражаются плоскостью зеркала обратно в комнату и сверяются с `room`. Пол и потолок не
    /// считаются: их отражение — тот же пол и потолок, а за проёмом в соседней комнате пол на той же высоте. Боковые
    /// стены — тоже (отражаются в свою же плоскость): остаются грани, смотрящие на зеркало (противоположная стена,
    /// фасады мебели). Зеркало может висеть на раме — его плоскость ищется в −2…+20 см от стены.
    static func reflection(_ candidates: [SurfacePoint], plane: Plane, s0: Double, s1: Double, h0: Double, h1: Double,
                           room: Room) -> Verdict {
        var list: [(p: SIMD3<Double>, r: Double, n: SIMD3<Double>, a: Double)] = []
        var total = 0.0
        for point in candidates {
            let w = plane.sample(point)
            let depth = -w.r
            guard depth > 0.08, depth <= 7, abs(w.nz) < 0.85, abs(w.nr) >= 0.5 else { continue }
            // Через место видно и то, что за ним наискось: чем глубже, тем шире.
            let grow = 0.1 + 0.7 * depth
            guard w.s >= s0 - grow, w.s <= s1 + grow, w.h >= h0 - grow, w.h <= h1 + grow else { continue }
            list.append((point.p, w.r, point.n, point.a))
            total += point.a
        }
        var best = Verdict(behind: total)
        guard total >= 0.1, !room.isEmpty, !list.isEmpty else { return best }
        // Не больше 6000 точек на пробу: равномерно через одну‑две (доля от этого не меняется).
        let every = max(1, list.count / 6000)
        var sampled = 0.0
        for i in Swift.stride(from: 0, to: list.count, by: every) { sampled += list[i].a }
        guard sampled > 0 else { return best }
        for step in 0...11 {
            let offset = -0.02 + 0.02 * Double(step)
            var matched = 0.0
            for i in Swift.stride(from: 0, to: list.count, by: every) {
                let item = list[i]
                let reflected = item.p + plane.normal * (2 * (offset - item.r))
                let normal = item.n - plane.normal * (2 * (item.n * plane.normal).sum())
                if room.matches(reflected, normal: normal) { matched += item.a }
            }
            let scaled = matched * total / sampled
            if scaled > best.matched { best = Verdict(behind: total, matched: scaled, offset: offset) }
        }
        return best
    }
}
