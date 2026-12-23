import Foundation

// MARK: - «Участок»: форма. Стороны и диагонали → контур, проверка углов, место для постройки
//
// Рулеткой на участке меряют стороны, одну‑две диагонали или просто знают, что угол прямой. Контур ищем так, чтобы все
// вписанные размеры сошлись сразу (наименьшие квадраты): лишняя диагональ не мешает, а показывает ошибку в замерах.
// Чистый Foundation — Tests/Parcel.

extension ParcelSides {
    /// Чего не так в размерах.
    enum Trouble: Equatable {
        /// Сторону ещё не вписали.
        case empty(Int)
        /// Сторона длиннее всех остальных вместе: участок не замкнётся.
        case longSide(Int)
        /// Размеры спорят между собой: на столько метров не сходятся.
        case mismatch(Double)
        /// Стороны пересеклись.
        case crossed
    }

    enum Result: Equatable {
        /// Форма определена. `gap` — расхождение замеров, м.
        case ready([ParcelPoint], gap: Double)
        /// Стороны сходятся, но участок «гуляет»: не хватает ещё `missing` размеров. Форма примерная.
        case loose([ParcelPoint], missing: Int)
        case wrong(Trouble)

        var corners: [ParcelPoint]? {
            switch self {
            case .ready(let c, _), .loose(let c, _): return c
            case .wrong: return nil
            }
        }
    }

    /// Сменить число сторон: лишние диагонали и отметки уходят вместе с углами.
    mutating func setCount(_ count: Int) {
        let count = min(max(count, Self.limit.lowerBound), Self.limit.upperBound)
        while sides.count < count { sides.append(0) }
        if sides.count > count { sides.removeLast(sides.count - count) }
        diagonals = diagonals.filter { $0.from < count && $0.to < count && isDiagonal($0.from, $0.to) }
        corners = corners.filter { $0.key < count }
    }

    /// Стороны участка, отмеченного на карте: чтобы поправить одну цифру рулеткой, а не вводить всё. nil — сторон слишком много.
    init?(_ plan: ParcelPlan) {
        let polygon = plan.polygon, n = polygon.count
        guard Self.limit.contains(n) else { return nil }
        self.init(sides: plan.sideLengths.map { ($0 * 10).rounded() / 10 })
        let area = GeoMath.signedArea(polygon)
        mirrored = area > 0
        // Диагонали называют форму однозначно только у выпуклого участка: у «Г» их человек впишет сам.
        let convex = polygon.indices.allSatisfy { Self.turn(polygon[($0 + n - 1) % n], polygon[$0], polygon[($0 + 1) % n]) * area > 0 }
        guard convex, n > 3 else { return }
        diagonals = (2..<(n - 1)).map { ParcelDiagonal(from: 0, to: $0, length: (GeoMath.length(polygon[0], polygon[$0]) * 10).rounded() / 10) }
    }

    /// Не соседние углы — между ними диагональ, а не сторона.
    func isDiagonal(_ a: Int, _ b: Int) -> Bool {
        let n = sides.count, d = abs(a - b)
        return a != b && a < n && b < n && d != 1 && d != n - 1
    }

    /// Какие диагонали можно вписать: из угла 1 — первыми, их проще мерить от одного колышка.
    var possibleDiagonals: [(from: Int, to: Int)] {
        var list: [(from: Int, to: Int)] = []
        for a in sides.indices {
            for b in sides.indices where b > a && isDiagonal(a, b) { list.append((from: a, to: b)) }
        }
        return list
    }

    // MARK: Решение

    func solve() -> Result {
        let n = sides.count
        guard Self.limit.contains(n) else { return .wrong(.empty(0)) }
        if let index = sides.firstIndex(where: { !($0 > 0) || !$0.isFinite }) { return .wrong(.empty(index)) }
        let total = sides.reduce(0, +)
        if let index = sides.firstIndex(where: { $0 >= total - $0 }) { return .wrong(.longSide(index)) }

        let laws = self.laws
        var best: (corners: [SIMD2<Double>], gap: Double)?
        for start in starts(total) {
            let solved = Self.fit(start, laws)
            guard solved.gap.isFinite, Self.crossing(solved.corners) == nil, turnsAgree(solved.corners) else { continue }
            if best == nil || solved.gap < best!.gap - 1e-6 { best = solved }
        }
        guard let best else {
            // Ни одна попытка не дала участка без пересечений: спорят размеры или стороны перекрестились.
            let gap = starts(total).map { Self.fit($0, laws).gap }.min() ?? 0
            return .wrong(gap > Self.tolerance(total) ? .mismatch(gap) : .crossed)
        }
        guard best.gap <= Self.tolerance(total) else { return .wrong(.mismatch(best.gap)) }
        let corners = Self.settled(best.corners, mirrored: mirrored)
        let missing = max(0, 2 * n - 3 - Self.rank(best.corners, laws))
        return missing == 0 ? .ready(corners, gap: best.gap) : .loose(corners, missing: missing)
    }

    /// Рулеткой по траве точнее не выходит: полпроцента периметра, но не меньше 30 см.
    static func tolerance(_ perimeter: Double) -> Double { max(0.3, perimeter * 0.005) }

    /// Условие: расстояние между углами или прямой угол.
    private enum Law {
        case length(Int, Int, Double)
        case right(Int, Int, Int)
    }

    private var laws: [Law] {
        let n = sides.count
        var list: [Law] = sides.indices.map { .length($0, ($0 + 1) % n, sides[$0]) }
        list += diagonals.filter { isDiagonal($0.from, $0.to) && $0.length > 0 }.map { .length($0.from, $0.to, $0.length) }
        list += corners.keys.sorted().filter { $0 < n }.map { .right(($0 + n - 1) % n, $0, ($0 + 1) % n) }
        return list
    }

    /// Прямой угол смотрит туда, куда сказано: внутренний — внутрь участка.
    private func turnsAgree(_ points: [SIMD2<Double>]) -> Bool {
        let n = points.count
        return corners.allSatisfy { index, kind in
            guard index < n else { return true }
            let turn = Self.turn(points[(index + n - 1) % n], points[index], points[(index + 1) % n])
            return kind == .right ? turn > 0 : turn < 0
        }
    }

    private static func turn(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> Double {
        (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
    }

    /// С чего начать поиск: вписанный в круг многоугольник (самая «полная» форма) и обход по известным углам.
    private func starts(_ total: Double) -> [[SIMD2<Double>]] {
        [Self.cyclic(sides), walked(spread: 0), walked(spread: 0.35), walked(spread: -0.35)]
    }

    /// Многоугольник с такими сторонами, вписанный в круг: против часовой стрелки.
    static func cyclic(_ sides: [Double]) -> [SIMD2<Double>] {
        let longest = sides.max() ?? 1
        func angle(_ side: Double, _ r: Double) -> Double { 2 * asin(min(1, side / (2 * r))) }
        // Самая длинная сторона может оказаться «за» центром круга: тогда её дуга — больше половины.
        let big = sides.firstIndex(of: longest) ?? 0
        let around = sides.reduce(0) { $0 + angle($1, longest / 2) }
        let outside = around < 2 * .pi
        func turn(_ r: Double) -> Double {
            var sum = 0.0
            for (i, side) in sides.enumerated() { sum += i == big && outside ? 2 * .pi - angle(side, r) : angle(side, r) }
            return sum - 2 * .pi
        }
        var low = longest / 2, high = sides.reduce(0, +) * 50
        for _ in 0..<200 {
            let middle = (low + high) / 2
            // Центр внутри: больше радиус — меньше сумма; центр снаружи — наоборот.
            if (turn(middle) > 0) != outside { low = middle } else { high = middle }
        }
        let r = (low + high) / 2
        var a = 0.0
        return sides.enumerated().map { i, side in
            let point = SIMD2(cos(a) * r, sin(a) * r)
            a += i == big && outside ? 2 * .pi - angle(side, r) : angle(side, r)
            return point
        }
    }

    /// Обход по сторонам: у прямых углов поворот известен, остальное делим поровну. `spread` раскачивает деление.
    private func walked(spread: Double) -> [SIMD2<Double>] {
        let n = sides.count
        let known = corners.reduce(0.0) { $0 + ($1.value == .right ? 90 : -90) }
        let free = (0..<n).filter { corners[$0] == nil }
        let share = free.isEmpty ? 0 : (360 - known) / Double(free.count)
        var heading = 0.0, at = SIMD2<Double>(0, 0), points: [SIMD2<Double>] = []
        for i in 0..<n {
            points.append(at)
            let a = heading * .pi / 180
            at += SIMD2(cos(a), sin(a)) * sides[i]
            let next = (i + 1) % n
            switch corners[next] {
            case .right: heading += 90
            case .inner: heading -= 90
            case nil: heading += share * (1 + (free.firstIndex(of: next).map { $0 % 2 == 0 } == true ? spread : -spread))
            }
        }
        return points
    }

    // MARK: Наименьшие квадраты

    private static func residuals(_ p: [SIMD2<Double>], _ laws: [Law]) -> [Double] {
        laws.map { law in
            switch law {
            case .length(let a, let b, let want): return GeoMath.length(p[a], p[b]) - want
            case .right(let a, let b, let c):
                let u = p[a] - p[b], v = p[c] - p[b]
                let scale = max(1e-9, ((u * u).sum().squareRoot() + (v * v).sum().squareRoot()) / 2)
                return (u * v).sum() / scale
            }
        }
    }

    /// Производные по каждой координате (разностью): размеров немного, точности хватает.
    private static func slopes(_ p: [SIMD2<Double>], _ laws: [Law]) -> [[Double]] {
        let base = residuals(p, laws), h = 1e-6
        var columns: [[Double]] = []
        for i in p.indices {
            for axis in 0..<2 {
                var moved = p
                moved[i][axis] += h
                columns.append(zip(residuals(moved, laws), base).map { ($0 - $1) / h })
            }
        }
        return columns
    }

    /// Подвинуть углы так, чтобы размеры сошлись (Левенберг — Марквардт). `gap` — самое большое расхождение, м.
    private static func fit(_ start: [SIMD2<Double>], _ laws: [Law]) -> (corners: [SIMD2<Double>], gap: Double) {
        var p = start, damping = 1e-3
        var error = residuals(p, laws).reduce(0) { $0 + $1 * $1 }
        for _ in 0..<120 {
            let r = residuals(p, laws), columns = slopes(p, laws), size = columns.count
            var matrix = [[Double]](repeating: [Double](repeating: 0, count: size + 1), count: size)
            for i in 0..<size {
                for j in 0..<size { matrix[i][j] = zip(columns[i], columns[j]).reduce(0) { $0 + $1.0 * $1.1 } }
                matrix[i][i] += damping
                matrix[i][size] = -zip(columns[i], r).reduce(0) { $0 + $1.0 * $1.1 }
            }
            guard let step = linear(&matrix) else { damping *= 10; continue }
            var next = p
            for i in p.indices { next[i] += SIMD2(step[2 * i], step[2 * i + 1]) }
            let new = residuals(next, laws).reduce(0) { $0 + $1 * $1 }
            if new < error {
                let gain = error - new
                p = next; error = new; damping = max(1e-9, damping / 5)
                if gain < 1e-14 { break }
            } else {
                damping *= 4
                if damping > 1e8 { break }
            }
        }
        return (p, residuals(p, laws).map(abs).max() ?? 0)
    }

    /// Система уравнений методом Гаусса; последний столбец — правая часть.
    private static func linear(_ m: inout [[Double]]) -> [Double]? {
        let n = m.count
        for i in 0..<n {
            guard let pivot = (i..<n).max(by: { abs(m[$0][i]) < abs(m[$1][i]) }), abs(m[pivot][i]) > 1e-14 else { return nil }
            m.swapAt(i, pivot)
            for row in 0..<n where row != i {
                let k = m[row][i] / m[i][i]
                if k == 0 { continue }
                for column in i...n { m[row][column] -= k * m[i][column] }
            }
        }
        return (0..<n).map { m[$0][n] / m[$0][$0] }
    }

    /// Сколько независимых размеров вписано: участку из n углов нужно 2n − 3.
    private static func rank(_ p: [SIMD2<Double>], _ laws: [Law]) -> Int {
        var rows = slopes(p, laws)
        var rank = 0
        let width = laws.count
        for column in 0..<width {
            guard rank < rows.count, let pivot = (rank..<rows.count).max(by: { abs(rows[$0][column]) < abs(rows[$1][column]) }),
                  abs(rows[pivot][column]) > 1e-3 else { continue }
            rows.swapAt(rank, pivot)
            for row in (rank + 1)..<max(rank + 1, rows.count) {
                let k = rows[row][column] / rows[rank][column]
                for c in column..<width { rows[row][c] -= k * rows[rank][c] }
            }
            rank += 1
        }
        return rank
    }

    /// Поставить чертёж ровно: сторона 1–2 сверху слева направо, обход по часовой стрелке, середина в нуле.
    private static func settled(_ points: [SIMD2<Double>], mirrored: Bool) -> [ParcelPoint] {
        guard points.count >= 2 else { return points.map(ParcelPoint.init) }
        let d = points[1] - points[0], turn = -atan2(d.y, d.x) * 180 / .pi
        var out = points.map { GeoMath.rotate($0 - points[0], degrees: turn) }
        // Решали против часовой стрелки — участок над стороной 1–2; человек читает сверху вниз.
        let sign: Double = GeoMath.signedArea(out) > 0 ? -1 : 1
        out = out.map { SIMD2($0.x, $0.y * sign) }
        if mirrored { out = out.map { SIMD2(-$0.x, $0.y) } }
        return ParcelShape.centered(out).map(ParcelPoint.init)
    }

    /// Какие стороны пересеклись; nil — контур честный.
    static func crossing(_ points: [SIMD2<Double>]) -> (Int, Int)? { ParcelShape.crossing(points) }
}

extension GeoMath {
    /// Площадь со знаком: плюс — обход против часовой стрелки.
    static func signedArea(_ polygon: [SIMD2<Double>]) -> Double {
        var sum = 0.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    /// Середина площади (у «Г» — не среднее углов).
    static func middle(_ polygon: [SIMD2<Double>]) -> SIMD2<Double> {
        let area = signedArea(polygon)
        guard abs(area) > 1e-9 else { return polygon.reduce(SIMD2(0, 0), +) / Double(max(polygon.count, 1)) }
        var x = 0.0, y = 0.0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count], k = a.x * b.y - b.x * a.y
            x += (a.x + b.x) * k
            y += (a.y + b.y) * k
        }
        return SIMD2(x, y) / (6 * area)
    }
}

// MARK: - Контур: проверка и правка

enum ParcelShape {
    /// Больше углов — уже не участок, а ошибка.
    static let maxCorners = 60

    enum Trouble: Equatable {
        case fewCorners(Int)
        /// Стороны пересеклись: номера углов, с которых они начинаются.
        case crossed(Int, Int)
        /// Меньше 20 м²: углы стоят почти в одной точке.
        case tiny
        /// Больше 100 гектаров: не похоже на участок под дом.
        case huge
    }

    static func trouble(_ corners: [ParcelPoint]) -> Trouble? {
        guard corners.count >= 3 else { return .fewCorners(3 - corners.count) }
        let polygon = corners.map(\.v)
        if let (a, b) = crossing(polygon) { return .crossed(a, b) }
        let area = GeoMath.area(polygon)
        return area < 20 ? .tiny : area > 1_000_000 ? .huge : nil
    }

    static func crossing(_ points: [SIMD2<Double>]) -> (Int, Int)? {
        let n = points.count
        guard n > 3 else { return nil }
        for i in 0..<n {
            for j in (i + 1)..<n where j != i + 1 && !(i == 0 && j == n - 1) {
                if GeoMath.crosses(points[i], points[(i + 1) % n], points[j], points[(j + 1) % n]) { return (i, j) }
            }
        }
        return nil
    }

    /// Куда вставить новый угол в уже замкнутый участок: в сторону, которой он ближе всего удлинит обход и не перекрестит её.
    static func place(for point: SIMD2<Double>, in polygon: [SIMD2<Double>]) -> Int {
        guard polygon.count >= 3 else { return polygon.count }
        var best = polygon.count, least = Double.infinity
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            var longer = GeoMath.length(a, point) + GeoMath.length(point, b) - GeoMath.length(a, b)
            var tried = polygon
            tried.insert(point, at: i + 1)
            if crossing(tried) != nil { longer += 1e6 }
            if longer < least { least = longer; best = i + 1 }
        }
        return best
    }

    static func centered(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let middle = GeoMath.middle(points)
        return points.map { $0 - middle }
    }

    /// Поставить чертёж на карту: повернуть вокруг середины вместе с постройками и привязать середину к точке.
    static func placed(_ plan: ParcelPlan, at anchor: GeoPoint, turned degrees: Double) -> ParcelPlan {
        var out = plan
        let middle = GeoMath.middle(plan.polygon)
        out.corners = plan.corners.map { ParcelPoint(GeoMath.rotate($0.v - middle, degrees: degrees)) }
        out.buildings = plan.buildings.map { building in
            var moved = building
            moved.center = GeoMath.rotate(building.center - middle, degrees: degrees)
            moved.angle = normal(building.angle + degrees)
            return moved
        }
        out.anchor = anchor
        return out
    }

    /// Прежние границы стояли на карте, а новые — без места (стороны, выписка МСК): поставить туда же. Стороны — ещё и
    /// повернуть, как стояли; вышло совсем не то — пусть человек поставит сам.
    private static func anchored(_ new: ParcelPlan, like old: ParcelPlan) -> ParcelPlan {
        guard new.anchor == nil, let from = old.anchor, old.corners.count >= 3 else { return new }
        let middle = GeoMath.middle(old.polygon), geo = GeoMath.geo(middle, origin: from)
        let point = GeoPoint(lat: geo[0], lon: geo[1])
        // Местная система выписки и так смотрит на север.
        if new.way == .document { return placed(new, at: point, turned: 0) }
        guard new.corners.count == old.corners.count else { return new }
        let a = centered(new.polygon), b = old.polygon.map { $0 - middle }
        var cross = 0.0, dot = 0.0
        for i in a.indices {
            cross += a[i].x * b[i].y - a[i].y * b[i].x
            dot += (a[i] * b[i]).sum()
        }
        let out = placed(new, at: point, turned: atan2(cross, dot) * 180 / .pi)
        let miss = out.polygon.indices.map { GeoMath.length(out.polygon[$0], b[$0]) }.max() ?? 0
        return miss <= max(3, old.perimeter * 0.08) ? out : new
    }

    /// Новые границы вместо прежних: постройки остаются там же относительно середины участка.
    static func replaced(_ old: ParcelPlan?, by new: ParcelPlan) -> ParcelPlan {
        guard let old else { return new }
        var out = anchored(new, like: old)
        out.maxCoverage = old.maxCoverage
        if old.corners.count == new.corners.count { out.sides = old.sides }
        // Обе привязаны к карте — постройка остаётся на своём месте на земле, а не на чертеже.
        let shift: SIMD2<Double>
        if let from = old.anchor, let to = out.anchor, let point = GeoMath.local([[from.lat, from.lon]], origin: to).first, GeoMath.length(point, SIMD2(0, 0)) < 500 {
            shift = point
        } else {
            shift = GeoMath.middle(out.polygon) - GeoMath.middle(old.polygon)
        }
        out.buildings = old.buildings.map { var moved = $0; moved.center = $0.center + shift; return moved }
        return out
    }

    /// Угол в пределах (−180…180].
    static func normal(_ degrees: Double) -> Double {
        var a = degrees.truncatingRemainder(dividingBy: 360)
        if a <= -180 { a += 360 }
        if a > 180 { a -= 360 }
        return a
    }

    // MARK: Постройка пальцем

    /// Поворот прилипает к направлению сторон (в пределах `reach`) — ровно вдоль забора одним движением.
    static func snapped(_ degrees: Double, to plan: ParcelPlan, reach: Double = 4) -> Double {
        var best = normal(degrees), miss = reach
        for direction in directions(plan) {
            for quarter in 0..<4 {
                let target = normal(direction + Double(quarter) * 90)
                let d = abs(normal(degrees - target))
                if d < miss { miss = d; best = target }
            }
        }
        return best
    }

    /// Направления сторон, градусы в пределах 0..<90: дальше — то же с поворотом на четверть.
    static func directions(_ plan: ParcelPlan) -> [Double] {
        var list: [Double] = []
        let polygon = plan.polygon
        // Длинные стороны — первыми: вдоль них дом и ставят.
        for i in polygon.indices.sorted(by: { plan.sideLengths[$0] > plan.sideLengths[$1] }) {
            let d = polygon[(i + 1) % polygon.count] - polygon[i]
            var a = (atan2(d.y, d.x) * 180 / .pi).truncatingRemainder(dividingBy: 90)
            if a < 0 { a += 90 }
            if a > 89.5 { a = 0 }
            if !list.contains(where: { abs($0 - a) < 1 }) { list.append(a) }
        }
        return list
    }

    /// Постройка не уезжает с чертежа дальше края участка.
    static func held(_ building: ParcelBuilding, in plan: ParcelPlan) -> ParcelBuilding {
        let xs = plan.corners.map(\.x), ys = plan.corners.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let bottom = ys.min(), let top = ys.max() else { return building }
        var out = building
        out.x = min(max(building.x, left), right)
        out.y = min(max(building.y, bottom), top)
        return out
    }

    /// Найти место: отступы соблюдены, на другие постройки не налезает, запас — побольше. nil — не помещается.
    static func place(_ building: ParcelBuilding, in plan: ParcelPlan) -> ParcelBuilding? {
        let polygon = plan.polygon
        guard polygon.count >= 3, let left = polygon.map(\.x).min(), let right = polygon.map(\.x).max(),
              let bottom = polygon.map(\.y).min(), let top = polygon.map(\.y).max() else { return nil }
        let step = max(0.5, max(right - left, top - bottom) / 36)
        let others = plan.buildings.filter { $0.id != building.id }
        let blocks = others.map(\.footprint)
        var best: ParcelBuilding?, score = -Double.infinity
        var angles: [Double] = []
        for direction in directions(plan).prefix(4) { angles += [direction, direction + 90] }
        func consider(_ point: SIMD2<Double>, _ angle: Double, _ order: Int) -> Bool {
            guard GeoMath.contains(point, polygon) else { return false }
            var tried = building
            tried.angle = normal(angle)
            tried.center = point
            let footprint = tried.footprint
            guard GeoMath.inside(footprint, polygon) else { return false }
            let spare = ParcelRules.gaps(footprint, tried.kind, in: plan).map { $0.distance - $0.need }.min() ?? 0
            guard spare >= -0.001 else { return false }
            var apart = 0.0
            for (index, other) in others.enumerated() {
                let d = GeoMath.distance(between: footprint, and: blocks[index])
                if d < 1 { return true }
                // Чего не хватает до советуемого расстояния — штраф, но не запрет.
                if let need = ParcelRules.between(tried.kind, other.kind), d < need { apart += (need - d) / need }
            }
            // Запас до двух метров важен, больше — уже нет; дальше — ближе к середине и вдоль длинной стороны.
            let away = GeoMath.length(tried.center, GeoMath.middle(polygon)) / max(1, right - left)
            let value = min(spare, 2) - apart * 4 - away * 0.2 - Double(order) * 0.01
            if value > score { score = value; best = tried }
            return true
        }
        for (order, angle) in angles.enumerated() {
            // Дом встаёт впритык — сетка такое место пропустит: сперва углы и середина разрешённой полосы.
            var fits: [SIMD2<Double>] = []
            for point in tightSpots(building, angle: angle, in: plan) where consider(point, angle, order) { fits.append(point) }
            if !fits.isEmpty { _ = consider(fits.reduce(SIMD2(0, 0), +) / Double(fits.count), angle, order) }
            var y = bottom
            while y <= top {
                var x = left
                while x <= right {
                    _ = consider(SIMD2(x, y), angle, order)
                    x += step
                }
                y += step
            }
        }
        return best
    }

    /// Где может стоять середина постройки, прижатой сразу к двум границам: пересечения линий, отодвинутых внутрь на отступ.
    private static func tightSpots(_ building: ParcelBuilding, angle: Double, in plan: ParcelPlan) -> [SIMD2<Double>] {
        let polygon = plan.polygon, ccw = GeoMath.signedArea(polygon) > 0
        var turned = building
        turned.angle = normal(angle)
        turned.center = SIMD2(0, 0)
        let own = turned.footprint
        // Прямая: внутрь направлено `inside`, середина не ближе `reach` вдоль него.
        var lines: [(inside: SIMD2<Double>, reach: Double)] = []
        for i in polygon.indices {
            let a = polygon[i], d = polygon[(i + 1) % polygon.count] - a
            let long = max(GeoMath.length(a, a + d), 1e-9)
            let inside = (ccw ? SIMD2(-d.y, d.x) : SIMD2(d.y, -d.x)) / long
            let half = own.map { -($0 * inside).sum() }.max() ?? 0
            lines.append((inside, (a * inside).sum() + half + ParcelRules.setback(building.kind, to: plan.side(i))))
        }
        // У участка со многими углами хватит сетки: пар слишком много, а тесных мест — нет.
        guard lines.count <= 16 else { return [] }
        var spots: [SIMD2<Double>] = []
        for i in lines.indices {
            for j in lines.indices where j > i {
                let a = lines[i], b = lines[j]
                let cross = a.inside.x * b.inside.y - a.inside.y * b.inside.x
                guard abs(cross) > 0.05 else { continue }
                spots.append(SIMD2((a.reach * b.inside.y - b.reach * a.inside.y) / cross, (a.inside.x * b.reach - b.inside.x * a.reach) / cross))
            }
        }
        return spots
    }

    /// Поместится ли дом таких размеров хоть где‑нибудь.
    static func canPlace(_ building: ParcelBuilding, in plan: ParcelPlan) -> Bool { place(building, in: plan) != nil }
}
