import Foundation

// MARK: - Геометрия помещения по сетке лидара: неровности, уклоны, завал стен, углы, высота
// После поиска деталей (`FeatureScan.run`) тот же разбор сетки меряет сами поверхности: пол, потолок и каждую стену
// клетками 20 × 20 см (средняя высота или отступ точек клетки — шум лидара сглаживается до нескольких миллиметров),
// без коробов, ступеней, балок, скатов, проёмов, предметов скана и узкой полосы у стыков (сетка там скругляет угол).
// По клеткам: плоскость (уклон пола и потолка, завал стены), перепад, просвет под 2‑метровым правилом (и у впадин, и у
// горбов — правило на огибающей), слой до ровной поверхности через самый выступающий горб — то, что
// нужно для стяжки, наливного пола и штукатурки по маякам. Углы между стенами — по их настоящим поверхностям.
// Только Foundation — проверяется тестом (Tests/Scan).

extension FeatureScan {
    /// Размер клетки карт, м.
    static let surveyCell = 0.2

    /// Геометрия помещения; nil — сетка не видела ни пола, ни стен.
    func survey() -> RoomSurvey? {
        let floor = floorSurvey()
        let ceilingPlane = ceilingSurvey()
        let wallList = wallSurveys()
        guard floor != nil || !wallList.isEmpty else { return nil }
        var out = RoomSurvey()
        out.floor = floor?.plane
        out.ceiling = ceilingPlane?.plane
        out.walls = wallList.map(\.wall)
        out.corners = corners(wallList)
        if let floor, let ceilingPlane { out.height = ceilingPlane.level - floor.level }
        return out
    }

    // MARK: Пол и потолок

    struct PlaneResult {
        var plane: RoomSurvey.Plane
        /// Средний уровень по клеткам, м от пола комнаты.
        var level: Double
    }

    /// Прямоугольники, которые не меряются: тела у стен, ступени, подиумы, детали потолка (выросшие на `grow`).
    private func excluded(_ kinds: Set<PlanFeature.Kind>, grow: Double) -> [PlanRect] {
        var rects = bodies.map { $0.rect.grown(by: grow) }
        for f in features where kinds.contains(f.kind) {
            if let rect = f.planRect { rects.append(rect.grown(by: grow)) }
        }
        rects += plan.columns.map { $0.rect.grown(by: grow) }
        return rects
    }

    private func floorSurvey() -> PlaneResult? {
        let skip = excluded([.step, .podium, .threshold], grow: 0.05)
        var values: [(PlanPoint, Double, Double)] = []
        for index in up {
            let p = points[index]
            guard p.inside, !p.blocked, abs(p.h) <= 0.15 else { continue }
            let at = p.plan
            guard wallGap(at) >= 0.12, !skip.contains(where: { $0.contains(at) }) else { continue }
            values.append((at, p.h, p.a))
        }
        return planeSurvey(values, sign: 1)
    }

    private func ceilingSurvey() -> PlaneResult? {
        guard ceilingSeen else { return nil }
        let skip = excluded([.beam, .crossbar, .ceilingBox, .ceilingLevel, .slopedCeiling, .lamp], grow: 0.06)
        var values: [(PlanPoint, Double, Double)] = []
        for index in down {
            let p = points[index]
            guard p.inside, !p.blockedHigh, !onSlope[index], abs(p.h - ceiling) <= 0.15 else { continue }
            let at = p.plan
            guard wallGap(at) >= 0.15, !skip.contains(where: { $0.contains(at) }) else { continue }
            values.append((at, p.h, p.a))
        }
        // «В комнату» у потолка — вниз.
        return planeSurvey(values, sign: -1)
    }

    /// Пол или потолок по точкам (место, высота, площадь): клетки по главному направлению стен, фильтр 3 × 3 по
    /// медиане (ножка стула, тапок), плоскость, перепад, правило, слой до горизонтали. `sign` — куда «в комнату»
    /// (у пола вверх, у потолка вниз).
    private func planeSurvey(_ values: [(PlanPoint, Double, Double)], sign: Double) -> PlaneResult? {
        let cell = Self.surveyCell
        let c = cos(frame), s = sin(frame)
        let us = outline.map { $0.x * c + $0.y * s }, vs = outline.map { -$0.x * s + $0.y * c }
        guard let u0 = us.min(), let u1 = us.max(), let v0 = vs.min(), let v1 = vs.max() else { return nil }
        let columns = max(1, min(400, Int(((u1 - u0) / cell).rounded(.up)))), rows = max(1, min(400, Int(((v1 - v0) / cell).rounded(.up))))
        var area = [Double](repeating: 0, count: columns * rows), sum = area
        for (at, h, a) in values {
            let u = at.x * c + at.y * s - u0, v = -at.x * s + at.y * c - v0
            let i = Int(u / cell), j = Int(v / cell)
            guard i >= 0, j >= 0, i < columns, j < rows else { continue }
            area[j * columns + i] += a
            sum[j * columns + i] += h * a
        }
        var raw = [Double?](repeating: nil, count: columns * rows)
        for k in raw.indices where area[k] >= 0.3 * cell * cell { raw[k] = sum[k] / area[k] }
        let grid = Self.medianFiltered(raw, columns: columns, rows: rows)
        let known = grid.indices.filter { grid[$0] != nil }
        guard known.count >= 6 else { return nil }
        let origin = PlanPoint(x: u0 * c - v0 * s, y: u0 * s + v0 * c)
        func centre(_ k: Int) -> PlanPoint {
            let u = (Double(k % columns) + 0.5) * cell, v = (Double(k / columns) + 0.5) * cell
            return origin + PlanPoint(x: u * c - v * s, y: u * s + v * c)
        }
        // Плоскость h = a + bx·x + by·y.
        let fit = Self.planeFit(known.map { (centre($0).x, centre($0).y, grid[$0]!) })
        let level = known.reduce(0) { $0 + grid[$1]! } / Double(known.count)
        // «В комнату» от среднего уровня: у пола — выше среднего, у потолка — ниже.
        var into = [Double?](repeating: nil, count: grid.count)
        for k in known { into[k] = sign * (grid[k]! - level) }
        let sorted = known.map { into[$0]! }.sorted()
        let high = Self.at(sorted, 0.99), lowValue = Self.at(sorted, 0.01)
        let fills = sorted.map { max(0, high - $0) }
        let bumpIndex = known.max { into[$0]! < into[$1]! }, dipIndex = known.min { into[$0]! < into[$1]! }
        // Уклон: куда поверхность понижается (у потолка — опускается к полу: тоже вниз по высоте).
        let gradient = PlanPoint(x: fit.bx, y: fit.by)
        let descent = gradient.length > 1e-12 ? gradient * (-1 / gradient.length) : PlanPoint(x: 1, y: 0)
        let flatness = Self.straightedge(into, columns: columns, rows: rows, cell: cell)
        let floorArea = max(0.5, plan.area)
        let plane = RoomSurvey.Plane(slope: gradient.length, direction: atan2(descent.y, descent.x), range: max(0, high - lowValue),
                                     flatness: flatness, fillMean: fills.reduce(0, +) / Double(max(1, fills.count)),
                                     fillMax: max(0, high - (sorted.first ?? high)), bump: bumpIndex.map(centre), dip: dipIndex.map(centre),
                                     coverage: min(1, Double(known.count) * cell * cell / floorArea),
                                     grid: RoomSurvey.Grid(x0: origin.x, y0: origin.y, angle: frame, cell: cell, columns: columns, rows: rows,
                                                           mm: Self.millimetres(into)))
        return PlaneResult(plane: plane, level: level)
    }

    // MARK: Стены

    struct WallResult {
        var wall: RoomSurvey.Wall
        /// Наклон поверхности вдоль стены (м на м) — для углов.
        var drift: Double
        var index: Int
    }

    private func wallSurveys() -> [WallResult] {
        let cell = Self.surveyCell
        let top = visibleTop
        guard top > 1.0 else { return [] }
        var out: [WallResult] = []
        for (w, wall) in walls.enumerated() {
            let side = wall.side
            guard side.length >= 0.6 else { continue }
            let columns = max(1, Int((side.length / cell).rounded(.up))), rows = max(1, Int((top / cell).rounded(.up)))
            let openings = (side.doors + side.windows).map { opening -> (Double, Double, Double, Double) in
                let bottom = opening.segment.elevation ?? (opening.segment.kind == .window ? 0.85 : 0)
                return (opening.from - 0.08, opening.to + 0.08, bottom - 0.08, bottom + opening.segment.height + 0.08)
            }
            let blocks = bodies.filter { $0.feature.wall == side.number }.map { $0.rect.grown(by: 0.05) }
            var area = [Double](repeating: 0, count: columns * rows), sum = area
            for index in vertical {
                let p = points[index]
                guard !p.blocked, p.hx * side.normal.x + p.hy * side.normal.y > 0.85, p.h >= 0.1, p.h <= top - 0.1 else { continue }
                let rel = p.plan - side.start
                let along = rel.dot(side.direction)
                guard along >= 0.1, along <= side.length - 0.1 else { continue }
                let r = rel.dot(side.normal) - wall.d0
                guard abs(r) <= 0.08 else { continue }
                guard !openings.contains(where: { along >= $0.0 && along <= $0.1 && p.h >= $0.2 && p.h <= $0.3 }) else { continue }
                guard !blocks.contains(where: { $0.contains(p.plan) }) else { continue }
                let i = min(columns - 1, Int(along / cell)), j = min(rows - 1, Int(p.h / cell))
                area[j * columns + i] += p.a
                sum[j * columns + i] += r * p.a
            }
            var raw = [Double?](repeating: nil, count: columns * rows)
            for k in raw.indices where area[k] >= 0.3 * cell * cell { raw[k] = sum[k] / area[k] }
            let grid = Self.medianFiltered(raw, columns: columns, rows: rows)
            let known = grid.indices.filter { grid[$0] != nil }
            guard known.count >= 6 else { continue }
            func along(_ k: Int) -> Double { (Double(k % columns) + 0.5) * cell }
            func height(_ k: Int) -> Double { (Double(k / columns) + 0.5) * cell }
            // Завал: плоскость r = a + b·s + c·h; c·высота — на сколько верх ушёл от низа.
            let full = Self.planeFit(known.map { (along($0), height($0), grid[$0]!) })
            let rowsSeen = Set(known.map { $0 / columns })
            guard rowsSeen.count >= 3 else { continue }
            // Отклонения от вертикальной плоскости r = a + b·s (завал в карте виден: верх и низ разного цвета).
            let line = Self.lineFit(known.map { (along($0), grid[$0]! - full.by * height($0)) })
            let meanHeight = known.reduce(0) { $0 + height($1) } / Double(known.count)
            var into = [Double?](repeating: nil, count: grid.count)
            for k in known { into[k] = grid[k]! - (line.a + line.b * along(k) + full.by * meanHeight) }
            let sorted = known.map { into[$0]! }.sorted()
            let high = Self.at(sorted, 0.99)
            let fills = sorted.map { max(0, high - $0) }
            // Неровности — без завала: от полной плоскости.
            let residual = known.map { grid[$0]! - (full.a + full.bx * along($0) + full.by * height($0)) }.sorted()
            let openingArea = (side.doors + side.windows).reduce(0) { $0 + ($1.to - $1.from) * $1.segment.height }
            let covered = bodies.filter { $0.feature.wall == side.number }.reduce(0) { $0 + $1.rect.width * min(top, $1.feature.height ?? top) }
            let free = max(0.3, side.length * top - openingArea - covered)
            // Завал — на высоту, где стену видели: низкая стена (под скатом мансарды, перегородка) — не до потолка.
            // Видна до полосы под потолком (верхние клетки бывают пустыми) — на всю высоту.
            let seenTop = Double((rowsSeen.max() ?? 0) + 1) * cell
            let reach = seenTop >= ceilingSpan - 0.1 - 2 * cell ? ceilingSpan : max(cell, seenTop)
            let result = RoomSurvey.Wall(number: side.number, plumb: full.by * reach, height: reach,
                                         range: max(0, Self.at(residual, 0.99) - Self.at(residual, 0.01)),
                                         flatness: Self.straightedge(into, columns: columns, rows: rows, cell: cell),
                                         fillMean: fills.reduce(0, +) / Double(max(1, fills.count)),
                                         fillMax: max(0, high - (sorted.first ?? high)),
                                         coverage: min(1, Double(known.count) * cell * cell / free),
                                         grid: RoomSurvey.Grid(x0: 0, y0: 0, cell: cell, columns: columns, rows: rows, mm: Self.millimetres(into)),
                                         middle: side.point(side.length / 2, offset: wall.d0), facing: atan2(side.normal.y, side.normal.x))
            out.append(WallResult(wall: result, drift: line.b, index: w))
        }
        return out
    }

    /// Высота стены для завала: потолок (или верх видимой части стен в высокой комнате).
    private var ceilingSpan: Double { reachLimited ? visibleTop : ceiling }

    /// Углы между соседними стенами по их настоящим поверхностям (стена может идти не по линии плана — `drift`).
    private func corners(_ list: [WallResult]) -> [RoomSurvey.Corner] {
        var out: [RoomSurvey.Corner] = []
        for (n, first) in list.enumerated() {
            for second in list[(n + 1)...] {
                let a = walls[first.index].side, b = walls[second.index].side
                let ends: [(PlanPoint, Double, PlanPoint, Double)] = [
                    (a.start, 1, b.start, 1), (a.start, 1, b.end, -1), (a.end, -1, b.start, 1), (a.end, -1, b.end, -1)
                ]
                guard let shared = ends.first(where: { $0.0.distance(to: $0.2) < 0.15 }) else { continue }
                guard abs(a.direction.cross(b.direction)) > 0.5 else { continue }
                // Направления от угла вдоль настоящих поверхностей стен.
                func surface(_ side: WallSide, drift: Double, away: Double) -> PlanPoint {
                    let d = side.direction + side.normal * drift
                    return d * (away / d.length)
                }
                let ea = surface(a, drift: first.drift, away: shared.1), eb = surface(b, drift: second.drift, away: shared.3)
                var angle = acos(max(-1, min(1, ea.dot(eb)))) * 180 / Double.pi
                let point = (shared.0 + shared.2) * 0.5
                // Внутренний угол комнаты больше 180° (Г‑образная комната) — снаружи биссектрисы.
                let bisector = ea + eb
                if bisector.length > 1e-6, !PlanMath.contains(outline, point + bisector * (0.1 / bisector.length)) { angle = 360 - angle }
                out.append(RoomSurvey.Corner(walls: [a.number, b.number].sorted(), point: point, angle: angle))
            }
        }
        return out.sorted { ($0.walls.first ?? 0, $0.walls.last ?? 0) < ($1.walls.first ?? 0, $1.walls.last ?? 0) }
    }

    // MARK: Счёт

    /// Одиночный выброс — ножка, тапок, розетка — не горб: клетка, которая отличается от медианы соседей 3 × 3 больше
    /// чем на `spike`, берёт эту медиану; плавный горб или уклон (соседи тоже выше) остаётся как есть.
    static func medianFiltered(_ grid: [Double?], columns: Int, rows: Int, spike: Double = 0.003) -> [Double?] {
        var out = grid
        for j in 0..<rows {
            for i in 0..<columns where grid[j * columns + i] != nil {
                var near: [Double] = []
                for dj in -1...1 {
                    for di in -1...1 {
                        let x = i + di, y = j + dj
                        guard x >= 0, y >= 0, x < columns, y < rows, let value = grid[y * columns + x] else { continue }
                        near.append(value)
                    }
                }
                guard near.count >= 3, let value = grid[j * columns + i] else { continue }
                near.sort()
                let median = near[near.count / 2]
                if abs(value - median) > spike { out[j * columns + i] = median }
            }
        }
        return out
    }

    /// Плоскость z = a + bx·x + by·y наименьшими квадратами; вырожденный случай — среднее.
    static func planeFit(_ samples: [(Double, Double, Double)]) -> (a: Double, bx: Double, by: Double) {
        let n = Double(samples.count)
        guard n >= 3 else { return (samples.map(\.2).reduce(0, +) / max(1, n), 0, 0) }
        let mx = samples.reduce(0) { $0 + $1.0 } / n, my = samples.reduce(0) { $0 + $1.1 } / n, mz = samples.reduce(0) { $0 + $1.2 } / n
        var sxx = 0.0, syy = 0.0, sxy = 0.0, sxz = 0.0, syz = 0.0
        for (x, y, z) in samples {
            let dx = x - mx, dy = y - my, dz = z - mz
            sxx += dx * dx; syy += dy * dy; sxy += dx * dy; sxz += dx * dz; syz += dy * dz
        }
        let det = sxx * syy - sxy * sxy
        if det > 1e-12 {
            let bx = (sxz * syy - syz * sxy) / det, by = (syz * sxx - sxz * sxy) / det
            return (mz - bx * mx - by * my, bx, by)
        }
        // Все клетки в одну линию: наклон только вдоль неё.
        if sxx > syy, sxx > 1e-12 { let bx = sxz / sxx; return (mz - bx * mx, bx, 0) }
        if syy > 1e-12 { let by = syz / syy; return (mz - by * my, 0, by) }
        return (mz, 0, 0)
    }

    /// Прямая y = a + b·x наименьшими квадратами.
    static func lineFit(_ samples: [(Double, Double)]) -> (a: Double, b: Double) {
        let n = Double(samples.count)
        guard n >= 2 else { return (samples.first?.1 ?? 0, 0) }
        let mx = samples.reduce(0) { $0 + $1.0 } / n, my = samples.reduce(0) { $0 + $1.1 } / n
        var sxx = 0.0, sxy = 0.0
        for (x, y) in samples { sxx += (x - mx) * (x - mx); sxy += (x - mx) * (y - my) }
        let b = sxx > 1e-12 ? sxy / sxx : 0
        return (my - b * mx, b)
    }

    /// Наибольший просвет под 2‑метровым правилом по строкам и столбцам карты «в комнату»: на впадине правило ложится
    /// на края (верхняя огибающая точек окна), просвет — посередине; на горбе (провис потолка, бочка стены) правило
    /// качается на вершине, просвет — у концов (та же огибающая перевёрнутого профиля). Окно — 2 м (или вся длина,
    /// если короче), в окне хотя бы 4 видимые клетки на 70 % его длины.
    static func straightedge(_ grid: [Double?], columns: Int, rows: Int, cell: Double) -> Double {
        var worst = 0.0
        func run(_ line: [Double?]) {
            let span = max(2, min(line.count, Int((2.0 / cell).rounded()) + 1))
            guard line.count >= 2 else { return }
            var start = 0
            while start + span <= line.count || start == 0 {
                let end = min(line.count, start + span)
                var xs: [Double] = [], ys: [Double] = []
                for k in start..<end { if let v = line[k] { xs.append(Double(k)); ys.append(v) } }
                if xs.count >= 4, let first = xs.first, let last = xs.last, last - first >= 0.7 * Double(end - start - 1) {
                    worst = max(worst, gapUnderHull(xs, ys), gapUnderHull(xs, ys.map { -$0 }))
                }
                if end >= line.count { break }
                start += 1
            }
        }
        for j in 0..<rows { run((0..<columns).map { grid[j * columns + $0] }) }
        for i in 0..<columns { run((0..<rows).map { grid[$0 * columns + i] }) }
        return worst
    }

    /// Верхняя огибающая точек (x по возрастанию) и наибольшая высота от неё вниз до точки.
    static func gapUnderHull(_ xs: [Double], _ ys: [Double]) -> Double {
        var hull: [Int] = []
        for k in xs.indices {
            while hull.count >= 2 {
                let a = hull[hull.count - 2], b = hull[hull.count - 1]
                // b ниже отрезка a–k (или на нём) — не на огибающей.
                let cross = (xs[b] - xs[a]) * (ys[k] - ys[a]) - (ys[b] - ys[a]) * (xs[k] - xs[a])
                if cross >= 0 { hull.removeLast() } else { break }
            }
            hull.append(k)
        }
        var gap = 0.0, h = 0
        for k in xs.indices {
            while h + 1 < hull.count, xs[hull[h + 1]] < xs[k] { h += 1 }
            let a = hull[h], b = hull[min(hull.count - 1, h + 1)]
            let top = xs[b] > xs[a] ? ys[a] + (ys[b] - ys[a]) * (xs[k] - xs[a]) / (xs[b] - xs[a]) : ys[a]
            gap = max(gap, top - ys[k])
        }
        return gap
    }

    /// Карта в миллиметрах (Int16), невидимые клетки — `Grid.unseen`.
    static func millimetres(_ grid: [Double?]) -> [Int16] {
        grid.map { value in
            guard let value, value.isFinite else { return RoomSurvey.Grid.unseen }
            return Int16(max(-32000, min(32000, (value * 1000).rounded())))
        }
    }
}
