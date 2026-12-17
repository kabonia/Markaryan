import Foundation

// MARK: - Детали помещения по сетке лидара
// RoomPlan даёт стены, двери, окна и предметы, но не видит короб у стояка (и скошенный в углу), уступ у стены, нишу,
// балку и поперечину под потолком, перепад и скат потолка, ступень и подиум, перепад пола в проёме, форму арки и толщину
// её свода, стояк, потолочный плинтус. Их ищем по сетке
// ARKit (`LidarChunk`), как колонны (`ColumnFinder`): точки всех поверхностей с нормалями → плоские куски параллельно
// стенам, под потолком и над полом → детали `PlanFeature` (источник `.lidar`) в координатах комнаты.
// Пороги — под точность сетки лидара: шум по глубине 1–2 см, треугольники в несколько сантиметров.
// Только Foundation — проверяется тестом (Tests/Scan). До 400 000 точек — доли секунды, но не на главном потоке;
// во время скана — по живой сетке и предварительному плану, точек меньше (`pointLimit`), всё по клеткам, без перебора пар.
// Высокие комнаты (до 8 м): лидар iPhone достаёт около 5 м — где сетки нет, деталей не придумываем, а то, что выше
// 4,5 м, помечаем «проверить»: размер — по камере.

/// Точка поверхности сетки лидара в координатах скана (x, z — пол; y — высота): центр треугольника (у крупного —
/// центр каждой его части), единичная нормаль (сторона — по нормалям ARKit) и площадь, которую точка представляет, м².
struct ScanMeshPoint: Equatable {
    var x: Float
    var y: Float
    var z: Float
    var nx: Float
    var ny: Float
    var nz: Float
    var area: Float
}

enum ScanFeatureFinder {
    /// Точки всех поверхностей сетки (стены, пол, потолок, наклонные) в мировых координатах. Треугольник со стороной
    /// длиннее `maxEdge` делится на части (до 8 × 8), чтобы крупные плоские куски не оставляли дыр.
    /// Больше `limit` точек — равномерно прореживает (площадь оставшихся точек растёт в той же мере).
    static func meshPoints(_ chunks: [LidarChunk], maxEdge: Float = 0.08, limit: Int = 400_000) -> [ScanMeshPoint] {
        guard limit > 0 else { return [] }
        // Треугольников намного больше, чем нужно точек (живая сетка большой комнаты), — берём каждый `stride`-й,
        // его площадь — за всех пропущенных.
        let faceCount = chunks.reduce(0) { $0 + $1.faces.count / 3 }
        let stride = max(1, faceCount / limit)
        let weight = Float(stride)
        var out: [ScanMeshPoint] = []
        out.reserveCapacity(min(limit * 2, faceCount / stride + 1))
        for chunk in chunks where chunk.transform.count == 16 {
            let world = chunk.vertices.map { LidarMesher.apply(chunk.transform, $0) }
            let hasNormals = chunk.normals.count == chunk.vertices.count
            var k = 0
            while k + 2 < chunk.faces.count {
                let ia = Int(chunk.faces[k]), ib = Int(chunk.faces[k + 1]), ic = Int(chunk.faces[k + 2])
                k += 3 * stride
                guard ia < world.count, ib < world.count, ic < world.count else { continue }
                let a = world[ia], b = world[ib], c = world[ic]
                var normal = LidarMesher.cross(b - a, c - a)
                let doubled = LidarMesher.length(normal)
                guard doubled > 1e-10, doubled.isFinite else { continue }
                normal = normal / doubled
                if hasNormals {
                    let hint = LidarMesher.rotate(chunk.transform, chunk.normals[ia] + chunk.normals[ib] + chunk.normals[ic])
                    if LidarMesher.dot(normal, hint) < 0 { normal = normal * -1 }
                }
                let area = doubled / 2 * weight
                let edge = max(LidarMesher.length(b - a), LidarMesher.length(c - b), LidarMesher.length(a - c))
                let parts = max(1, min(8, Int((edge / max(0.005, maxEdge)).rounded(.up))))
                if parts == 1 {
                    let centre = (a + b + c) / 3
                    out.append(ScanMeshPoint(x: centre.x, y: centre.y, z: centre.z, nx: normal.x, ny: normal.y, nz: normal.z, area: area))
                    continue
                }
                // parts² одинаковых треугольников: «вверх» (i, j) и «вниз» между ними; точка — в центре каждого.
                let share = area / Float(parts * parts)
                let u = (b - a) / Float(parts), v = (c - a) / Float(parts)
                for i in 0..<parts {
                    for j in 0..<(parts - i) {
                        let first = a + u * (Float(i) + 1.0 / 3.0) + v * (Float(j) + 1.0 / 3.0)
                        out.append(ScanMeshPoint(x: first.x, y: first.y, z: first.z, nx: normal.x, ny: normal.y, nz: normal.z, area: share))
                        if i + j < parts - 1 {
                            let second = a + u * (Float(i) + 2.0 / 3.0) + v * (Float(j) + 2.0 / 3.0)
                            out.append(ScanMeshPoint(x: second.x, y: second.y, z: second.z, nx: normal.x, ny: normal.y, nz: normal.z, area: share))
                        }
                    }
                }
            }
        }
        guard out.count > limit else { return out }
        let step = Double(out.count) / Double(limit)
        let scale = Float(step)
        var thin: [ScanMeshPoint] = []
        thin.reserveCapacity(limit)
        for i in 0..<limit {
            var point = out[min(out.count - 1, Int(Double(i) * step))]
            point.area *= scale
            thin.append(point)
        }
        return thin
    }

    /// Выше этой высоты от пола сетка лидара iPhone ненадёжна (дальность около 5 м): деталь — «проверить».
    static let reachHeight = 4.5
    /// Заметка к такой детали (ключ перевода).
    static let beyondReachNote = "выше дальности лидара — размер по камере"

    /// Детали комнаты `plan` (после normalize, PlanCleanup и колонн) по кускам сетки. `floorY` — высота пола в
    /// координатах скана; точки скана переводятся в координаты комнаты через `plan.placement?.unapply`.
    /// Пропускает то, что уже есть: стены, колонны (`plan.columns`) и предметы скана (`plan.objects`).
    /// Во время скана — по живой сетке и предварительному плану с `pointLimit` около 80 000 (десятки миллисекунд);
    /// недостающие стены и непросканированный потолок деталей не дают.
    static func find(chunks: [LidarChunk], plan: FloorPlan, floorY: Float, pointLimit: Int = 400_000) -> [PlanFeature] {
        find(in: meshPoints(chunks, limit: pointLimit), plan: plan, floorY: floorY)
    }

    /// То же по готовым точкам (`meshPoints`).
    static func find(in mesh: [ScanMeshPoint], plan: FloorPlan, floorY: Float) -> [PlanFeature] {
        let walls = PlanWalls.numbered(plan)
        guard mesh.count >= 50, plan.outline.count >= 3, !walls.isEmpty else { return [] }
        let scan = FeatureScan(mesh: mesh, plan: plan, floorY: floorY, walls: walls)
        return scan.run()
    }

    /// Детали и геометрия помещения (неровности, уклоны, завал стен, углы, высота — `RoomSurvey`) за один разбор
    /// сетки — после скана, по полной сетке.
    struct Analysis {
        var features: [PlanFeature]
        var survey: RoomSurvey?
    }

    static func analyze(chunks: [LidarChunk], plan: FloorPlan, floorY: Float, pointLimit: Int = 400_000) -> Analysis {
        analyze(in: meshPoints(chunks, limit: pointLimit), plan: plan, floorY: floorY)
    }

    static func analyze(in mesh: [ScanMeshPoint], plan: FloorPlan, floorY: Float) -> Analysis {
        let walls = PlanWalls.numbered(plan)
        guard mesh.count >= 50, plan.outline.count >= 3, !walls.isEmpty else { return Analysis(features: [], survey: nil) }
        let scan = FeatureScan(mesh: mesh, plan: plan, floorY: floorY, walls: walls)
        let features = scan.run()
        return Analysis(features: features, survey: scan.survey())
    }
}

// MARK: - Разбор

/// Один разбор одной комнаты: точки в координатах комнаты, уровни пола и потолка, плоскости стен, затем проходы
/// по стенам, потолку, полу, проёмам, стоякам и потолочному плинтусу.
final class FeatureScan {
    struct Point {
        var x: Double
        var y: Double
        /// Высота над полом, м.
        var h: Double
        /// Нормаль в осях комнаты: nx, ny — по плану, nz — вверх.
        var nx: Double
        var ny: Double
        var nz: Double
        /// Горизонтальная единичная нормаль (у вертикальных поверхностей).
        var hx: Double
        var hy: Double
        var a: Double
        var inside: Bool
        /// На предмете скана или колонне (для потолка — только на высоком предмете).
        var blocked: Bool
        var blockedHigh: Bool
        var plan: PlanPoint { PlanPoint(x: x, y: y) }
    }

    struct Wall {
        let side: WallSide
        /// Где на самом деле поверхность стены по сетке: сдвиг от линии плана в комнату, м.
        var d0 = 0.0
        /// Двери, проёмы и окна на стене: от и до, м от начала стены.
        var openings: [(from: Double, to: Double)] = []
        var windows: [WallSide.Opening] { side.windows }
        var rotation: Double { atan2(-side.normal.x, side.normal.y) }
    }

    /// Тело у стены (короб, уступ, ниша, стояк…): деталь, её прямоугольник на плане и опора (площадь точек).
    struct Body {
        var feature: PlanFeature
        var rect: PlanRect
        var support: Double
    }

    /// Плоский кусок в осях комнаты (u — вдоль главного направления стен, v — поперёк).
    struct Patch {
        var u0: Double
        var u1: Double
        var v0: Double
        var v1: Double
        var h: Double
        var area: Double
        /// Разброс высоты внутри куска (10–90 %), м: верх ступени и низ балки плоские, наклонный пол — нет.
        var spread = 0.0
        /// Точки куска (номера в `points`).
        var members: [Int] = []
        var lu: Double { u1 - u0 }
        var lv: Double { v1 - v0 }
    }

    let plan: FloorPlan
    let outline: [PlanPoint]
    var walls: [Wall]
    var points: [Point] = []
    var vertical: [Int] = []
    var up: [Int] = []
    var down: [Int] = []
    var slanted: [Int] = []
    /// Наклонные вниз (12…72° от горизонтали) — кандидаты в скаты потолка; `onSlope` — точки найденных скатов
    /// (они не потолок, не балки и не карниз).
    var tilted: [Int] = []
    var onSlope: [Bool] = []
    var ceiling = 2.7
    /// Потолок виден сеткой (уровень найден по точкам, а не взят из плана).
    var ceilingSeen = false
    /// Докуда по высоте видны стены (99,5 % площади точек у стен ниже); nil — стен почти не видно.
    var wallTop: Double?
    /// Стены видны (не ниже 2,4 м) намного ниже потолка — высокая комната, лидар не достал (или верх ещё не
    /// просканирован). Видны совсем невысоко — скан только начался: деталей до потолка не достраиваем.
    var reachLimited: Bool { wallTop.map { $0 >= 2.4 && $0 < ceiling - 0.5 } ?? false }
    /// Верх видимой части стен: потолок или, в высокой комнате, докуда достал лидар.
    var visibleTop: Double { reachLimited ? (wallTop ?? ceiling) : ceiling }
    /// Главное направление стен (радианы, −45°…45°).
    let frame: Double
    var bodies: [Body] = []
    var features: [PlanFeature] = []
    /// Потолочный плинтус по стенам: клетки по 10 см вдоль стены, где он виден, и его сечение (высота, вынос).
    var corniceBins: [[Bool]] = []
    var corniceProfile: [[(height: Double, depth: Double)]] = []

    static let binSize = 0.1
    /// Поправка края по точкам: точки — центры треугольников, край куска на треть треугольника дальше.
    static let pad = 0.012

    init(mesh: [ScanMeshPoint], plan: FloorPlan, floorY: Float, walls numbered: [WallSide]) {
        self.plan = plan
        outline = plan.outline
        walls = numbered.map { side in
            var wall = Wall(side: side)
            wall.openings = (side.doors + side.windows).map { ($0.from, $0.to) }
            return wall
        }
        let longest = numbered.max { $0.length < $1.length }
        let angle = longest.map { atan2($0.direction.y, $0.direction.x) } ?? 0
        frame = angle - (angle / (Double.pi / 2)).rounded() * (Double.pi / 2)
        corniceBins = numbered.map { [Bool](repeating: false, count: max(1, Int(($0.length / Self.binSize).rounded(.up)))) }
        corniceProfile = numbered.map { _ in [] }

        // В координаты комнаты: точка — через placement, нормаль — поворотом обратно.
        let placement = plan.placement
        let turn = placement?.rotation ?? 0
        let cosTurn = cos(turn), sinTurn = sin(turn)
        let objects = plan.objects.map { (rect: PlanRect(center: $0.center, width: $0.width, depth: $0.depth, rotation: $0.rotation).grown(by: 0.06), height: $0.height) }
        let columns = plan.columns
        points.reserveCapacity(mesh.count)
        for m in mesh {
            guard m.x.isFinite, m.y.isFinite, m.z.isFinite, m.area.isFinite, m.area > 0 else { continue }
            let scanPoint = PlanPoint(x: Double(m.x), y: Double(m.z))
            let p = placement?.unapply(scanPoint) ?? scanPoint
            let nx = Double(m.nx) * cosTurn + Double(m.nz) * sinTurn
            let ny = -Double(m.nx) * sinTurn + Double(m.nz) * cosTurn
            let nz = Double(m.ny)
            let flat = (nx * nx + ny * ny).squareRoot()
            var blocked = false, blockedHigh = false
            for column in columns where column.contains(p, margin: 0.05) {
                blocked = true
                blockedHigh = true
                break
            }
            if !blocked {
                for object in objects where object.rect.contains(p) {
                    blocked = true
                    if (object.height ?? 9) >= 1.5 { blockedHigh = true }
                }
            }
            points.append(Point(x: p.x, y: p.y, h: Double(m.y - floorY), nx: nx, ny: ny, nz: nz,
                                hx: flat > 1e-6 ? nx / flat : 0, hy: flat > 1e-6 ? ny / flat : 0, a: Double(m.area),
                                inside: PlanMath.contains(outline, p), blocked: blocked, blockedHigh: blockedHigh))
        }
        levels()
        for (index, point) in points.enumerated() {
            if abs(point.nz) < 0.35 { vertical.append(index) }
            else if point.nz > 0.85 { up.append(index) }
            else if point.nz < -0.85 { down.append(index) }
            else if point.nz <= -0.3 { slanted.append(index) }
            if point.nz < -0.3 && point.nz > -0.978 { tilted.append(index) }
        }
        onSlope = [Bool](repeating: false, count: points.count)
        for index in walls.indices { walls[index].d0 = wallPlane(walls[index].side) }
    }

    func run() -> [PlanFeature] {
        wallPass()
        acceptBodies()
        bevelPass()
        risers()
        slopePass()
        ceilingPass()
        floorPass()
        doorLevels()
        arches()
        transoms()
        cornicePass()
        // Выше дальности лидара размер по сетке не точен: проверить, размер — по камере.
        for index in features.indices where (features[index].bottom ?? 0) + (features[index].height ?? 0) > ScanFeatureFinder.reachHeight {
            features[index].needsCheck = true
            if features[index].note == nil { features[index].note = ScanFeatureFinder.beyondReachNote }
        }
        let order = PlanFeature.Kind.allCases
        return features.sorted { a, b in
            let ga = PlanFeature.Group.allCases.firstIndex(of: a.group) ?? 0, gb = PlanFeature.Group.allCases.firstIndex(of: b.group) ?? 0
            if ga != gb { return ga < gb }
            let ka = order.firstIndex(of: a.kind) ?? 0, kb = order.firstIndex(of: b.kind) ?? 0
            if ka != kb { return ka < kb }
            if (a.wall ?? 0) != (b.wall ?? 0) { return (a.wall ?? 0) < (b.wall ?? 0) }
            let ca = a.center ?? PlanPoint(x: 0, y: 0), cb = b.center ?? PlanPoint(x: 0, y: 0)
            return ca.x + ca.y < cb.x + cb.y
        }
    }

    // MARK: Уровни пола и потолка

    /// Пол — самый частый уровень горизонталей вверх около нуля; потолок — самый высокий уровень горизонталей вниз
    /// с заметной площадью (балки и короба висят ниже него), к которому подходят стены (или на трети площади пола).
    /// Потолка не видно (высокая комната, не просканирован) — высота из плана, `ceilingSeen` = false.
    private func levels() {
        var floorBins = [Double](repeating: 0, count: 31)
        var floorTotal = 0.0
        for point in points where point.nz > 0.85 && point.inside && !point.blocked && abs(point.h) <= 0.15 {
            floorBins[min(30, max(0, Int(((point.h + 0.15) * 100).rounded())))] += point.a
            floorTotal += point.a
        }
        var floor0 = 0.0
        if floorTotal >= 0.3 {
            var best = 0, bestArea = -1.0
            for i in 0..<31 {
                let sum = floorBins[max(0, i - 1)...min(30, i + 1)].reduce(0, +)
                if sum > bestArea { bestArea = sum; best = i }
            }
            let level = Double(best) / 100 - 0.15
            var sum = 0.0, weight = 0.0
            for point in points where point.nz > 0.85 && point.inside && !point.blocked && abs(point.h - level) <= 0.02 {
                sum += point.h * point.a
                weight += point.a
            }
            if weight > 0 { floor0 = sum / weight }
        }
        if floor0 != 0 { for index in points.indices { points[index].h -= floor0 } }

        // Докуда видны стены: вертикальные точки не дальше 25 см от линий стен, клетки по 5 см до 12 м.
        var wallBins = [Double](repeating: 0, count: 240)
        var wallTotal = 0.0
        for point in points where abs(point.nz) < 0.35 && point.h >= 0 {
            let p = point.plan
            guard walls.contains(where: { PlanMath.distance(p, toSegment: $0.side.start, $0.side.end) <= 0.25 }) else { continue }
            wallBins[min(239, Int(point.h / 0.05))] += point.a
            wallTotal += point.a
        }
        if wallTotal >= 0.5 {
            var sum = 0.0
            for (i, value) in wallBins.enumerated() {
                sum += value
                if sum >= 0.995 * wallTotal { wallTop = Double(i + 1) * 0.05; break }
            }
        }

        // Ищем до высоты стен во всю высоту + 0,8 м: у старого плана высота потолка — среднее всех стен, низкая стенка
        // (полустенка, стена под скатом) могла её опустить так, что настоящий потолок выше окна поиска.
        let reach = max(plan.ceilingHeight, plan.fullWallHeight)
        let low = 1.6, high = max(reach + 0.8, 2.6)
        let count = Int(((high - low) / 0.02).rounded(.up)) + 1
        var bins = [Double](repeating: 0, count: count)
        for point in points where point.nz < -0.85 && point.inside && !point.blockedHigh && point.h >= low && point.h <= high {
            bins[min(count - 1, max(0, Int(((point.h - low) / 0.02).rounded())))] += point.a
        }
        func window(_ i: Int) -> Double { bins[max(0, i - 2)...min(count - 1, i + 2)].reduce(0, +) }
        let windows = (0..<count).map(window)
        let strongest = windows.max() ?? 0
        ceiling = plan.ceilingHeight > 1.8 ? plan.ceilingHeight : 2.7
        guard strongest >= 0.5 else { return }
        let roomArea = max(0.5, plan.area)
        for i in stride(from: count - 1, through: 0, by: -1) {
            let here = windows[i]
            guard here >= max(0.5, 0.2 * strongest) else { continue }
            if i + 1 < count && windows[i + 1] > here { continue }
            if i > 0 && windows[i - 1] > here { continue }
            let level = low + Double(i) * 0.02
            // Низ балки высоко над стенами, которые видны до 5 м, — не потолок: стены к нему не подходят.
            if let top = wallTop, abs(level - top) > 0.3, here < 0.3 * roomArea { continue }
            ceilingSeen = true
            var sum = 0.0, weight = 0.0
            for point in points where point.nz < -0.85 && point.inside && !point.blockedHigh && abs(point.h - level) <= 0.04 {
                sum += point.h * point.a
                weight += point.a
            }
            if weight > 0 { ceiling = sum / weight }
            return
        }
    }

    /// Настоящая поверхность стены по сетке: самый частый отступ точек, смотрящих в комнату, ±15 см от линии плана.
    private func wallPlane(_ side: WallSide) -> Double {
        var bins = [Double](repeating: 0, count: 31)
        var total = 0.0
        for index in vertical {
            let p = points[index]
            guard p.h >= 0.3, p.h <= ceiling - 0.3, p.hx * side.normal.x + p.hy * side.normal.y > 0.9 else { continue }
            let rel = p.plan - side.start
            let s = rel.dot(side.direction), d = rel.dot(side.normal)
            guard s >= 0.1, s <= side.length - 0.1, abs(d) <= 0.15 else { continue }
            bins[min(30, max(0, Int(((d + 0.15) * 100).rounded())))] += p.a
            total += p.a
        }
        guard total >= 0.15 else { return 0 }
        var best = 0, bestArea = -1.0
        for i in 0..<31 {
            let sum = bins[max(0, i - 1)...min(30, i + 1)].reduce(0, +)
            if sum > bestArea { bestArea = sum; best = i }
        }
        let level = Double(best) / 100 - 0.15
        var sum = 0.0, weight = 0.0
        for index in vertical {
            let p = points[index]
            guard p.h >= 0.3, p.h <= ceiling - 0.3, p.hx * side.normal.x + p.hy * side.normal.y > 0.9 else { continue }
            let rel = p.plan - side.start
            let s = rel.dot(side.direction), d = rel.dot(side.normal)
            guard s >= 0.1, s <= side.length - 0.1, abs(d - level) <= 0.02 else { continue }
            sum += d * p.a
            weight += p.a
        }
        return weight > 0 ? sum / weight : 0
    }

    // MARK: Стены: короба, выступы, уступы, ниши

    private struct Sample {
        var s: Double
        var h: Double
        var r: Double
        var a: Double
    }

    private func wallPass() {
        for (w, wall) in walls.enumerated() {
            let side = wall.side
            var front: [Sample] = []
            var back: [Sample] = []
            for index in vertical {
                let p = points[index]
                let facing = p.hx * side.normal.x + p.hy * side.normal.y
                guard facing > 0.9 else { continue }
                let rel = p.plan - side.start
                let s = rel.dot(side.direction)
                guard s >= -0.05, s <= side.length + 0.05 else { continue }
                let r = rel.dot(side.normal) - wall.d0
                if r >= 0.035 && r <= 0.75 {
                    guard p.inside, !p.blocked, p.h >= -0.05, p.h <= ceiling + 0.05 else { continue }
                    front.append(Sample(s: s, h: p.h, r: r, a: p.a))
                } else if r <= -0.045 && r >= -0.62 {
                    guard s >= 0.03, s <= side.length - 0.03, p.h >= 0, p.h <= ceiling else { continue }
                    guard !wall.openings.contains(where: { s >= $0.from - 0.1 && s <= $0.to + 0.1 }) else { continue }
                    guard PlanMath.contains(outline, side.point(s, offset: wall.d0 + 0.05)) else { continue }
                    back.append(Sample(s: s, h: p.h, r: r, a: p.a))
                }
            }
            for group in groups(front, length: side.length) { frontBody(group, wall: w) }
            for group in groups(back, length: side.length) { niche(group, wall: w) }
        }
    }

    /// Связные куски точек на развёртке стены (клетки 5 × 5 см, отступы соседей ближе 4 см).
    private func groups(_ samples: [Sample], length: Double) -> [[Sample]] {
        guard samples.count >= 8 else { return [] }
        var cells = ScanCells(x0: -0.1, y0: -0.1, x1: length + 0.1, y1: ceiling + 0.15, cell: 0.05)
        var cellOf = [Int](repeating: -1, count: samples.count)
        for (k, sample) in samples.enumerated() {
            guard let i = cells.index(sample.s, sample.h) else { continue }
            cells.add(i, value: sample.r, weight: sample.a)
            cellOf[k] = i
        }
        let labels = cells.label(minArea: 0.25 * 0.0025, reach: 2, tolerance: 0.04)
        var out: [Int32: [Sample]] = [:]
        for (k, sample) in samples.enumerated() where cellOf[k] >= 0 && labels[cellOf[k]] >= 0 {
            out[labels[cellOf[k]], default: []].append(sample)
        }
        return out.keys.sorted().compactMap { key in out[key].flatMap { $0.count >= 8 ? $0 : nil } }
    }

    /// Размеры куска на развёртке: края по 0,5 % точек, отступ — медиана, разброс отступа (10–90 %).
    private struct Extent {
        var s0: Double
        var s1: Double
        var h0: Double
        var h1: Double
        var r: Double
        var spread: Double
        var area: Double
        var width: Double { s1 - s0 }
        var tall: Double { h1 - h0 }
    }

    private func extent(_ group: [Sample], length: Double) -> Extent {
        let s = group.map(\.s).sorted(), h = group.map(\.h).sorted(), r = group.map(\.r).sorted()
        let pad = Self.pad, q = Self.edge(group.count)
        return Extent(s0: max(0, Self.at(s, q) - pad), s1: min(length, Self.at(s, 1 - q) + pad),
                      h0: max(0, Self.at(h, q) - pad), h1: min(ceiling, Self.at(h, 1 - q) + pad),
                      r: Self.at(r, 0.5), spread: Self.at(r, 0.9) - Self.at(r, 0.1), area: group.reduce(0) { $0 + $1.a })
    }

    /// Какую долю крайних точек не считать краем: несколько случайных точек, но не больше 0,5 % — у длинного куска
    /// 0,5 % — это уже целый ряд клеток, и край выходил бы на сантиметры короче.
    static func edge(_ count: Int) -> Double { min(0.005, 4 / Double(max(1, count))) }

    static func at(_ sorted: [Double], _ q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        return sorted[min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * q).rounded())))]
    }

    /// Грань перед стеной: от пола до потолка — короб или выступ; от пола с горизонтальным верхом — уступ
    /// (под окном — короб радиатора); невысокая, неглубокая, висит над полом — радиатор; у потолка — карниз.
    /// Радиатор висит на 6–40 см над полом: у самого пола (до 12 см) его отличает пол, видный под ним, или нет верха;
    /// выше — открытый пол перед ним (низ грани не спрятан за мебелью) или пол под ним.
    private func frontBody(_ group: [Sample], wall w: Int) {
        let wall = walls[w], side = wall.side
        let e = extent(group, length: side.length)
        let depth = e.r
        guard e.width > 0.02, e.tall > 0.02, e.spread <= 0.05 else { return }
        let coverage = e.area / (e.width * e.tall)
        // В высокой комнате грань, видная до верха видимой части стен, идёт дальше — до потолка (размер по камере).
        let fromFloor = e.h0 <= 0.12, toCeiling = e.h1 >= ceiling - 0.12 || (reachLimited && e.h1 >= visibleTop - 0.12)
        // Ступенчатый потолочный плинтус: узкая полоса под самым потолком.
        if ceilingSeen && e.h1 >= ceiling - 0.12 && e.h0 >= ceiling - 0.25 && e.tall <= 0.2 && depth <= 0.16 && coverage >= 0.3 {
            markCornice(w, from: e.s0, to: e.s1, height: e.tall, depth: depth)
            return
        }
        let lowest = group.map(\.h).min() ?? 0
        let raised = !toCeiling && lowest >= 0.04 && e.h0 <= 0.4
        guard e.width >= 0.2, e.tall >= 0.2, coverage >= 0.4, fromFloor || raised else { return }
        let middle = (e.s0 + e.s1) / 2
        let rect = PlanRect(center: side.point(middle, offset: wall.d0 + depth / 2), width: e.width, depth: depth, rotation: wall.rotation)
        // Грань кончается у низа короба на потолке или балки над ней (кухонный угол: стояк в коробе под коробом вдоль
        // стены) — это короб до их низа, а не уступ.
        let under = toCeiling ? nil : undersideAbove(rect, top: e.h1)
        let windowShare = wall.windows.map { max(0, min($0.to, e.s1) - max($0.from, e.s0)) }.max() ?? 0
        let underWindow = wall.windows.first { max(0, min($0.to, e.s1) - max($0.from, e.s0)) >= 0.5 * e.width }
        var feature = PlanFeature(kind: .box, wall: side.number, center: rect.center, rotation: wall.rotation, width: e.width, depth: depth,
                                  height: e.tall, bottom: 0, source: .lidar, confidence: min(1, coverage) * min(1, e.area / 0.3),
                                  needsCheck: coverage < 0.6)
        if toCeiling || under != nil {
            // Штора у окна (от пола до потолка, неглубоко) — не короб; весь отрезок стены — не выступ, а стена.
            guard fromFloor, windowShare < 0.5 * e.width || depth > 0.25, e.width <= 0.9 * side.length else { return }
            guard solid(rect) else { return }
            feature.kind = depth < 0.1 || e.width > 1.5 ? .protrusion : .box
            feature.height = under ?? ceiling
            if under == nil && e.h1 < ceiling - 0.12 { feature.needsCheck = true }
        } else {
            guard e.h1 <= ceiling - 0.15 else { return }
            let top = hasTop(rect, at: e.h1)
            let radiatorSized = lowest >= 0.04 && depth <= 0.16 && e.h1 <= 1.2
            let front = PlanRect(center: side.point(middle, offset: wall.d0 + depth + 0.2), width: max(0.1, e.width - 0.06),
                                 depth: 0.3, rotation: wall.rotation)
            let hanging = radiatorSized && (e.h0 > 0.12 ? floorSeen(front) || !solid(rect) : !top || !solid(rect))
            if hanging {
                feature.kind = .radiator
                feature.bottom = max(0, e.h0)
                feature.height = e.tall
                feature.needsCheck = true
            } else if fromFloor && top {
                guard solid(rect) else { return }
                feature.height = e.h1
                if let window = underWindow, (window.segment.elevation ?? 0.85) >= e.h1 - 0.15 {
                    feature.kind = .radiatorBox
                } else {
                    feature.kind = .ledge
                }
            } else {
                return
            }
        }
        bodies.append(Body(feature: feature, rect: rect, support: e.area))
    }

    /// Ниша: плоская грань за поверхностью стены (5–60 см), не в проёме.
    private func niche(_ group: [Sample], wall w: Int) {
        let wall = walls[w], side = wall.side
        let e = extent(group, length: side.length)
        let depth = -e.r
        guard e.width >= 0.2, e.tall >= 0.2, e.spread <= 0.05, depth >= 0.045, depth <= 0.62, e.width <= 0.9 * side.length else { return }
        let coverage = e.area / (e.width * e.tall)
        guard coverage >= 0.4 else { return }
        let middle = (e.s0 + e.s1) / 2
        let rect = PlanRect(center: side.point(middle, offset: wall.d0 - depth / 2), width: e.width, depth: depth, rotation: wall.rotation)
        // Зеркало: за стеной лидар видит отражение комнаты — плоская грань в нём (отражение человека со сканом) не ниша.
        guard !mirrored(w, s0: e.s0, s1: e.s1, h0: e.h0, h1: e.h1) else { return }
        // Большая «ниша» на высоте подоконника может оказаться окном, которого не увидел скан.
        let feature = PlanFeature(kind: .niche, wall: side.number, center: rect.center, rotation: wall.rotation, width: e.width, depth: depth,
                                  height: e.tall, bottom: e.h0, source: .lidar, confidence: min(1, coverage) * min(1, e.area / 0.15),
                                  needsCheck: coverage < 0.6 || e.width * e.tall > 0.6)
        bodies.append(Body(feature: feature, rect: rect, support: e.area))
    }

    /// Поверхности комнаты (кроме пола и потолка) и всё, что за её стенами, — для проверки зеркал; собираются один раз,
    /// когда понадобятся.
    private lazy var mirrorData: (room: ScanMirrors.Room, outside: [SurfacePoint]) = {
        var inRoom: [SurfacePoint] = [], outside: [SurfacePoint] = []
        for p in points {
            let point = SurfacePoint(p: SIMD3(p.x, p.y, p.h), n: SIMD3(p.nx, p.ny, p.nz), a: p.a)
            if !p.inside { outside.append(point) } else if abs(p.nz) < 0.85 { inRoom.append(point) }
        }
        return (ScanMirrors.Room(inRoom), outside)
    }()

    /// За местом стены `s0…s1`, `h0…h1` — отражение комнаты (зеркало), а не углубление: боковых откосов нет, а то, что
    /// видно за стеной, после отражения ложится на поверхности комнаты (`ScanMirrors.reflection`).
    private func mirrored(_ w: Int, s0: Double, s1: Double, h0: Double, h1: Double) -> Bool {
        let wall = walls[w], side = wall.side
        guard !side.isPartition else { return false }
        let o = side.start + side.normal * wall.d0
        let plane = ScanMirrors.Plane(origin: SIMD3(o.x, o.y, 0), along: SIMD3(side.direction.x, side.direction.y, 0),
                                      normal: SIMD3(side.normal.x, side.normal.y, 0))
        var samples: [WallSample] = []
        for p in points {
            let sample = plane.sample(SurfacePoint(p: SIMD3(p.x, p.y, p.h), n: SIMD3(p.nx, p.ny, p.nz), a: p.a))
            guard sample.s >= s0 - 0.5, sample.s <= s1 + 0.5, sample.h >= h0 - 0.5, sample.h <= h1 + 0.5,
                  sample.r >= -0.7, sample.r <= 0.45 else { continue }
            samples.append(sample)
        }
        let sides = ScanMirrors.reveals(samples, from: s0, to: s1, bottom: h0, top: h1, sill: false, reach: 0.15)
        guard sides.left?.real != true, sides.right?.real != true else { return false }
        let data = mirrorData
        return ScanMirrors.reflection(data.outside, plane: plane, s0: s0, s1: s1, h0: h0, h1: h1, room: data.room)
            .mirror(share: ScanMirrors.voidShare, matched: ScanMirrors.voidMatched)
    }

    /// Низ короба на потолке (или балки, перепада потолка) прямо над верхом детали у стены: горизонталь вниз в 20 см
    /// вокруг детали — не ниже её верха на 5 см и не выше на 15, от 4 до 75 см под потолком, от 0,02 м². Её высота
    /// (медиана по площади) — верх детали; nil — над деталью такой нет (у грани просто не виден верх).
    private func undersideAbove(_ rect: PlanRect, top: Double) -> Double? {
        let around = rect.grown(by: 0.2)
        var items: [(h: Double, a: Double)] = []
        var total = 0.0
        for index in down {
            let p = points[index]
            guard p.inside, !p.blockedHigh, p.h >= top - 0.05, p.h <= top + 0.15, p.h >= ceiling - 0.75, p.h <= ceiling - 0.04,
                  around.contains(p.plan) else { continue }
            items.append((p.h, p.a))
            total += p.a
        }
        guard total >= 0.02 else { return nil }
        items.sort { $0.h < $1.h }
        var sum = 0.0
        for item in items {
            sum += item.a
            if sum >= total / 2 { return item.h }
        }
        return items.last?.h
    }

    /// Под телом у стены не видно пола (видно меньше 30 %): тело сплошное, а не грань чего-то стоящего поодаль.
    private func solid(_ rect: PlanRect) -> Bool {
        let inner = PlanRect(center: rect.center, width: rect.width - 0.08, depth: rect.depth - 0.07, rotation: rect.rotation)
        guard inner.width > 0.02, inner.depth > 0.02, inner.width * inner.depth >= 0.004 else { return true }
        let seen = area(up, in: inner) { abs($0.h) <= 0.04 }
        return seen < 0.3 * inner.width * inner.depth
    }

    /// Пол в прямоугольнике виден (≥ 30 % площади): там ничего не стоит.
    private func floorSeen(_ rect: PlanRect) -> Bool {
        area(up, in: rect) { abs($0.h) <= 0.04 } >= 0.3 * rect.width * rect.depth
    }

    /// Сверху тела — горизонталь на высоте его верха (≥ 30 % площади).
    private func hasTop(_ rect: PlanRect, at height: Double) -> Bool {
        let seen = area(up, in: rect.grown(by: 0.01)) { abs($0.h - height) <= 0.05 }
        return seen >= 0.3 * rect.width * rect.depth
    }

    private func area(_ indices: [Int], in rect: PlanRect, where test: (Point) -> Bool) -> Double {
        let corners = rect.corners
        let minX = corners.map(\.x).min() ?? 0, maxX = corners.map(\.x).max() ?? 0
        let minY = corners.map(\.y).min() ?? 0, maxY = corners.map(\.y).max() ?? 0
        var total = 0.0
        for index in indices {
            let p = points[index]
            guard p.x >= minX, p.x <= maxX, p.y >= minY, p.y <= maxY, test(p), rect.contains(p.plan) else { continue }
            total += p.a
        }
        return total
    }

    /// Одно тело — одна деталь: короб в углу виден гранью с обеих стен — остаётся грань с большей опорой.
    /// Колонны плана не повторяются.
    private func acceptBodies() {
        var accepted: [Body] = []
        for body in bodies.sorted(by: { $0.support > $1.support }) {
            if plan.columns.contains(where: { $0.rect.grown(by: 0.03).overlaps(body.rect) }) { continue }
            let shrunk = body.rect.grown(by: -0.02)
            if accepted.contains(where: { $0.rect.grown(by: -0.02).overlaps(shrunk) }) { continue }
            accepted.append(body)
        }
        bodies = accepted
        features += accepted.map(\.feature)
    }

    // MARK: Стояки и трубы

    /// Тонкое вертикальное тело (до 20 см) у стены или в углу от пола до потолка: внизу, посередине и вверху.
    private func risers() {
        let b = plan.bounds
        var cells = ScanCells(x0: b.minX - 0.2, y0: b.minY - 0.2, x1: b.maxX + 0.2, y1: b.maxY + 0.2, cell: 0.03)
        let total = cells.nx * cells.ny
        var low = [Int32](repeating: 0, count: total), high = [Int32](repeating: 0, count: total)
        var mid: [(index: Int, cell: Int, wall: Int, r: Double)] = []
        // Верхний пояс — под потолком или, в высокой комнате, под верхом видимой части стен.
        let top = visibleTop
        let useHigh = top > 2.1
        let openings = plan.segments.filter { $0.kind != .wall }
        for index in vertical {
            let p = points[index]
            guard p.inside, !p.blocked, p.h >= 0.15, p.h <= ceiling - 0.1 else { continue }
            var nearest = Double.infinity, nearestWall = -1
            for (w, wall) in walls.enumerated() {
                let rel = p.plan - wall.side.start
                let s = rel.dot(wall.side.direction)
                guard s >= -0.05, s <= wall.side.length + 0.05 else { continue }
                let r = rel.dot(wall.side.normal) - wall.d0
                guard r >= -0.1, r <= 0.45 else { continue }
                if r < nearest { nearest = r; nearestWall = w }
            }
            guard nearestWall >= 0, nearest >= 0.035, nearest <= 0.35 else { continue }
            guard !openings.contains(where: { PlanMath.distance(p.plan, toSegment: $0.start, $0.end) < 0.12 }) else { continue }
            guard let cell = cells.index(p.x, p.y) else { continue }
            if p.h <= 0.7 {
                low[cell] += 1
            } else if p.h >= 0.9 && p.h <= 1.7 {
                cells.add(cell, value: 0, weight: p.a)
                mid.append((index, cell, nearestWall, nearest))
            } else if useHigh && p.h >= top - 0.6 && p.h <= top - 0.15 {
                high[cell] += 1
            }
        }
        guard mid.count >= 6 else { return }
        let labels = cells.label(minArea: 1e-9, reach: 2, tolerance: 1)
        var groups: [Int32: [Int]] = [:]
        for (k, item) in mid.enumerated() where labels[item.cell] >= 0 { groups[labels[item.cell], default: []].append(k) }
        for key in groups.keys.sorted() {
            guard let group = groups[key], group.count >= 6 else { continue }
            // Стена — та, к которой ближе большинство точек.
            var votes: [Int: Int] = [:]
            for k in group { votes[mid[k].wall, default: 0] += 1 }
            guard let w = votes.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key else { continue }
            let wall = walls[w], side = wall.side
            var along: [Double] = [], across: [Double] = []
            for k in group {
                let rel = points[mid[k].index].plan - side.start
                along.append(rel.dot(side.direction))
                across.append(rel.dot(side.normal) - wall.d0)
            }
            along.sort()
            across.sort()
            let s0 = Self.at(along, 0.01) - Self.pad, s1 = Self.at(along, 0.99) + Self.pad
            let r0 = Self.at(across, 0.01), r1 = Self.at(across, 0.99) + Self.pad
            let width = s1 - s0
            guard width >= 0.025, width < 0.2, r1 - r0 < 0.2 else { continue }
            // Внизу и вверху — то же тело.
            let box = PlanRect(center: side.point((s0 + s1) / 2, offset: wall.d0 + (r0 + r1) / 2), width: width + 0.08, depth: r1 - r0 + 0.08, rotation: wall.rotation)
            let need = Int32(max(3, group.count / 20))
            guard cellSum(low, cells: cells, rect: box) >= need else { continue }
            if useHigh { guard cellSum(high, cells: cells, rect: box) >= need else { continue } }
            // Видна передняя сторона: круглая труба — диаметр по ширине, центр на радиус глубже передней стороны.
            let diameter = width
            let centre = side.point((s0 + s1) / 2, offset: wall.d0 + max(diameter / 2, r1 - diameter / 2))
            let rect = PlanRect(center: centre, width: diameter, depth: diameter, rotation: wall.rotation)
            if bodies.contains(where: { $0.rect.grown(by: 0.03).overlaps(rect) }) { continue }
            if plan.columns.contains(where: { $0.rect.grown(by: 0.03).overlaps(rect) }) { continue }
            features.append(PlanFeature(kind: diameter < 0.06 ? .pipe : .riser, wall: side.number, center: centre, rotation: wall.rotation,
                                        width: diameter, depth: diameter, height: ceiling, bottom: 0, source: .lidar,
                                        confidence: min(1, Double(group.count) / 60), needsCheck: true))
        }
    }

    private func cellSum(_ counts: [Int32], cells: ScanCells, rect: PlanRect) -> Int32 {
        let corners = rect.corners
        let minX = corners.map(\.x).min() ?? 0, maxX = corners.map(\.x).max() ?? 0
        let minY = corners.map(\.y).min() ?? 0, maxY = corners.map(\.y).max() ?? 0
        let i0 = max(0, Int(((minX - cells.x0) / cells.cell).rounded(.down))), i1 = min(cells.nx - 1, Int(((maxX - cells.x0) / cells.cell).rounded(.down)))
        let j0 = max(0, Int(((minY - cells.y0) / cells.cell).rounded(.down))), j1 = min(cells.ny - 1, Int(((maxY - cells.y0) / cells.cell).rounded(.down)))
        guard i0 <= i1, j0 <= j1 else { return 0 }
        var total: Int32 = 0
        for j in j0...j1 {
            for i in i0...i1 {
                let centre = PlanPoint(x: cells.x0 + (Double(i) + 0.5) * cells.cell, y: cells.y0 + (Double(j) + 0.5) * cells.cell)
                if rect.contains(centre, margin: cells.cell / 2) { total += counts[j * cells.nx + i] }
            }
        }
        return total
    }

    // MARK: Потолок: балки, поперечины, короба, перепады

    private func patches(_ indices: [Int], tolerance: Double) -> [Patch] {
        let b = plan.bounds
        var cells = ScanCells(x0: b.minX - 0.2, y0: b.minY - 0.2, x1: b.maxX + 0.2, y1: b.maxY + 0.2, cell: 0.05)
        var cellOf = [Int](repeating: -1, count: indices.count)
        for (k, index) in indices.enumerated() {
            let p = points[index]
            guard let i = cells.index(p.x, p.y) else { continue }
            cells.add(i, value: p.h, weight: p.a)
            cellOf[k] = i
        }
        let labels = cells.label(minArea: 0.25 * 0.0025, reach: 2, tolerance: tolerance)
        var groups: [Int32: [Int]] = [:]
        for (k, index) in indices.enumerated() where cellOf[k] >= 0 && labels[cellOf[k]] >= 0 {
            groups[labels[cellOf[k]], default: []].append(index)
        }
        let c = cos(frame), s = sin(frame)
        var out: [Patch] = []
        for key in groups.keys.sorted() {
            guard let group = groups[key], group.count >= 8 else { continue }
            var us: [Double] = [], vs: [Double] = [], hs: [Double] = []
            var area = 0.0, sum = 0.0
            for index in group {
                let p = points[index]
                us.append(p.x * c + p.y * s)
                vs.append(-p.x * s + p.y * c)
                hs.append(p.h)
                area += p.a
                sum += p.h * p.a
            }
            us.sort()
            vs.sort()
            hs.sort()
            let q = Self.edge(group.count)
            out.append(Patch(u0: Self.at(us, q) - Self.pad, u1: Self.at(us, 1 - q) + Self.pad,
                             v0: Self.at(vs, q) - Self.pad, v1: Self.at(vs, 1 - q) + Self.pad, h: sum / max(1e-9, area), area: area,
                             spread: Self.at(hs, 0.9) - Self.at(hs, 0.1), members: group))
        }
        return out
    }

    /// Куски одной балки (сетка с дырами) — одна балка: та же высота, на одной линии, разрыв до 40 см.
    private func mergedStrips(_ list: [Patch]) -> [Patch] {
        var patches = list
        var changed = true
        while changed {
            changed = false
            search: for i in patches.indices {
                for j in patches.indices where j > i {
                    let a = patches[i], b = patches[j]
                    guard abs(a.h - b.h) <= 0.04 else { continue }
                    let overlapV = min(a.v1, b.v1) - max(a.v0, b.v0), gapU = max(a.u0, b.u0) - min(a.u1, b.u1)
                    let overlapU = min(a.u1, b.u1) - max(a.u0, b.u0), gapV = max(a.v0, b.v0) - min(a.v1, b.v1)
                    let alongU = max(a.lv, b.lv) <= 0.6 && overlapV >= 0.7 * min(a.lv, b.lv) && gapU <= 0.4
                    let alongV = max(a.lu, b.lu) <= 0.6 && overlapU >= 0.7 * min(a.lu, b.lu) && gapV <= 0.4
                    guard alongU || alongV else { continue }
                    let area = a.area + b.area
                    patches[i] = Patch(u0: min(a.u0, b.u0), u1: max(a.u1, b.u1), v0: min(a.v0, b.v0), v1: max(a.v1, b.v1),
                                       h: (a.h * a.area + b.h * b.area) / max(1e-9, area), area: area, spread: max(a.spread, b.spread),
                                       members: a.members + b.members)
                    patches.remove(at: j)
                    changed = true
                    break search
                }
            }
        }
        return patches
    }

    private func planPoint(u: Double, v: Double) -> PlanPoint {
        let c = cos(frame), s = sin(frame)
        return PlanPoint(x: u * c - v * s, y: u * s + v * c)
    }

    func wallGap(_ p: PlanPoint) -> Double {
        plan.walls.map { PlanMath.distance(p, toSegment: $0.start, $0.end) }.min() ?? .infinity
    }

    private func nearestWall(_ p: PlanPoint) -> Int? {
        walls.indices.min { PlanMath.distance(p, toSegment: walls[$0].side.start, walls[$0].side.end) < PlanMath.distance(p, toSegment: walls[$1].side.start, walls[$1].side.end) }
    }

    /// Горизонтали вниз на 4–72 см ниже потолка: узкие длинные — балки (от стены до стены — поперечины, вдоль стены —
    /// короба на потолке, совсем мелкие вдоль стены — потолочный плинтус), широкие — короба и перепады потолка.
    /// Потолка не видно — только увиденные балки, поперечины и короба вдоль стен, все «проверить»: перепад и
    /// плинтус без потолка не отличить от самого потолка.
    private func ceilingPass() {
        let candidates = down.filter { index in
            let p = points[index]
            let drop = ceiling - p.h
            return p.inside && !p.blockedHigh && !onSlope[index] && drop >= 0.04 && drop <= 0.72
        }
        let roomArea = max(0.5, plan.area)
        for patch in mergedStrips(patches(candidates, tolerance: 0.035)) {
            let lu = patch.lu, lv = patch.lv
            guard lu > 0, lv > 0 else { continue }
            let long = max(lu, lv), short = min(lu, lv)
            let coverage = patch.area / (lu * lv)
            // Низ балки и короба плоский: кусок с разбросом высоты — пологий скат или неровный потолок, не деталь.
            guard patch.area >= 0.04, long >= 0.35, coverage >= 0.3, patch.spread <= 0.04 else { continue }
            let drop = ceiling - patch.h
            let centre = planPoint(u: (patch.u0 + patch.u1) / 2, v: (patch.v0 + patch.v1) / 2)
            let axisU = PlanPoint(x: cos(frame), y: sin(frame)), axisV = PlanPoint(x: -sin(frame), y: cos(frame))
            let along = lu >= lv ? axisU : axisV, across = lu >= lv ? axisV : axisU
            let turn = atan2(along.y, along.x)
            let confidence = min(1, coverage) * min(1, patch.area / 0.2)
            let strip = short <= 0.6 && long >= 2.5 * short && long >= 0.8
            if strip || (short <= 0.16 && long >= 0.5) {
                let sides = [centre + across * (short / 2), centre - across * (short / 2)]
                let ends = [centre + along * (long / 2), centre - along * (long / 2)]
                if let side = sides.first(where: { wallGap($0) < 0.08 }), let w = nearestWall(side) {
                    let wall = walls[w]
                    let s0 = ends.map { wall.side.project($0).along }.min() ?? 0, s1 = ends.map { wall.side.project($0).along }.max() ?? 0
                    if drop <= 0.16 && short <= 0.16 {
                        if ceilingSeen { markCornice(w, from: s0, to: s1, height: drop, depth: short) }
                        continue
                    }
                    guard strip else { continue }
                    // Короб вдоль стены: оси как у стены (x — вдоль, +y — в комнату).
                    let middle = (max(0, s0) + min(wall.side.length, s1)) / 2
                    let length = min(wall.side.length, s1) - max(0, s0)
                    let offset = wall.side.project(centre).offset
                    features.append(PlanFeature(kind: .ceilingBox, wall: wall.side.number, center: wall.side.point(middle, offset: offset),
                                                rotation: wall.rotation, width: length, depth: short, height: drop, length: length,
                                                bottom: patch.h, source: .lidar, confidence: confidence, needsCheck: coverage < 0.55 || !ceilingSeen))
                    continue
                }
                guard strip else { continue }
                let crossing = ends.allSatisfy { wallGap($0) < 0.15 }
                features.append(PlanFeature(kind: crossing ? .crossbar : .beam, center: centre, rotation: turn, width: long, depth: short,
                                            height: drop, length: long, bottom: patch.h, source: .lidar, confidence: confidence,
                                            needsCheck: coverage < 0.55 || drop < 0.06 || !ceilingSeen))
                continue
            }
            guard ceilingSeen, short >= 0.25, patch.area >= 0.12 else { continue }
            let rect = PlanRect(center: centre, width: lu, depth: lv, rotation: frame)
            let c = rect.corners
            let touching = (0..<4).filter { wallGap((c[$0] + c[($0 + 1) % 4]) * 0.5) < 0.1 }.count
            let level = patch.area >= 0.25 * roomArea || (touching >= 2 && short >= 0.8)
            var feature = PlanFeature(kind: level ? .ceilingLevel : .ceilingBox, center: centre, rotation: frame, width: lu, depth: lv,
                                      height: drop, bottom: patch.h, source: .lidar, confidence: confidence, needsCheck: coverage < 0.55)
            if !level && touching > 0 { feature.wall = nearestWall(centre).map { walls[$0].side.number } }
            features.append(feature)
        }
    }

    // MARK: Пол: ступени и подиумы

    /// Горизонтали вверх на 3–50 см над полом от 0,25 м²: через всю комнату (или большая часть пола) — ступень
    /// (перепад пола), иначе подиум. Уступы у стен и предметы скана — не они.
    private func floorPass() {
        let candidates = up.filter { index in
            let p = points[index]
            return p.inside && !p.blocked && ((p.h >= 0.03 && p.h <= 0.5) || (p.h <= -0.03 && p.h >= -0.3))
        }
        for patch in patches(candidates, tolerance: 0.025) {
            let lu = patch.lu, lv = patch.lv
            guard lu >= 0.35, lv >= 0.35, patch.area >= 0.25 else { continue }
            let coverage = patch.area / (lu * lv)
            // Верх ступени и подиума плоский; пол с уклоном (балкон, гараж) поднимается плавно — это не ступень.
            guard coverage >= 0.5, patch.spread <= 0.025, sharpEdge(patch) else { continue }
            if patch.h < 0 {
                // Часть пола ниже основного (утопленная зона, плитка ниже ламината): ступень вниз.
                let centre = planPoint(u: (patch.u0 + patch.u1) / 2, v: (patch.v0 + patch.v1) / 2)
                features.append(PlanFeature(kind: .step, center: centre, rotation: frame, width: lu, depth: lv, height: -patch.h,
                                            bottom: patch.h, source: .lidar, confidence: min(1, coverage) * min(1, patch.area / 0.6),
                                            needsCheck: true, note: "ниже основного пола"))
                continue
            }
            let centre = planPoint(u: (patch.u0 + patch.u1) / 2, v: (patch.v0 + patch.v1) / 2)
            let rect = PlanRect(center: centre, width: lu, depth: lv, rotation: frame)
            if bodies.contains(where: { $0.rect.grown(by: 0.05).overlaps(rect.grown(by: -0.05)) }) { continue }
            if plan.columns.contains(where: { $0.rect.overlaps(rect.grown(by: -0.05)) }) { continue }
            let c = rect.corners
            let near = (0..<4).map { wallGap((c[$0] + c[($0 + 1) % 4]) * 0.5) < 0.1 }
            let across = (near[0] && near[2]) || (near[1] && near[3])
            let step = patch.area >= 0.3 * max(0.5, plan.area) || across
            features.append(PlanFeature(kind: step ? .step : .podium, center: centre, rotation: frame, width: lu, depth: lv,
                                        height: patch.h, bottom: 0, source: .lidar, confidence: min(1, coverage) * min(1, patch.area / 0.6),
                                        needsCheck: patch.area < 0.6 || coverage < 0.7))
        }
    }

    /// Край ступени или подиума резкий: в полосе 5–15 см вокруг куска пол уже на другом уровне — у основного пола
    /// (до 1,2 см или до 30 % высоты куска) или дальше куска (соседняя ступень). Пол там почти на высоте самого куска —
    /// это плавная яма, горб или уклон пола (срез по 3 см выделил его часть): не ступень, а неровность пола, её меряет
    /// обследование пола — ступени из него вырезаются. Ближайшие 5 см не смотрим: там край скруглён сеткой. Пола вокруг
    /// почти не видно (кусок от стены до стены, под мебелью) — край не проверить, кусок остаётся.
    private func sharpEdge(_ patch: Patch) -> Bool {
        guard !patch.members.isEmpty, abs(patch.h) >= 0.01 else { return true }
        let b = plan.bounds
        let cells = ScanCells(x0: b.minX - 0.3, y0: b.minY - 0.3, x1: b.maxX + 0.3, y1: b.maxY + 0.3, cell: 0.05)
        // 2 — клетки куска и соседние с ними, 1 — полоса на 2–3 клетки от куска.
        var mark = [UInt8](repeating: 0, count: cells.nx * cells.ny)
        var own = Set<Int>()
        for index in patch.members {
            if let i = cells.index(points[index].x, points[index].y) { own.insert(i) }
        }
        for i in own {
            let ci = i % cells.nx, cj = i / cells.nx
            for dj in -3...3 {
                let j = cj + dj
                guard j >= 0, j < cells.ny else { continue }
                for di in -3...3 {
                    let k = ci + di
                    guard k >= 0, k < cells.nx else { continue }
                    mark[j * cells.nx + k] = max(mark[j * cells.nx + k], max(abs(di), abs(dj)) <= 1 ? 2 : 1)
                }
            }
        }
        let level = max(0.012, 0.3 * abs(patch.h))
        var total = 0.0, smooth = 0.0
        for index in up {
            let p = points[index]
            guard p.inside, !p.blocked, abs(p.h) <= 0.6, let i = cells.index(p.x, p.y), mark[i] == 1, wallGap(p.plan) >= 0.08 else { continue }
            total += p.a
            let t = p.h / patch.h
            if abs(p.h) > level && t > 0 && t < 1.3 { smooth += p.a }
        }
        guard total >= 0.02 else { return true }
        return smooth < 0.5 * total
    }

    // MARK: Арки

    /// Арка: над проёмом (дверь или проём без двери) стена спускается к краям дугой. По каждой полоске 2,5 см вдоль
    /// проёма — самая нижняя точка стены над ним; по этим точкам подбирается форма (`fitArch`: полуциркульная,
    /// эллипс, лучковая, «романтика», трапеция, полуарка) — пята, подъём, скругление; толщина свода — по его точкам.
    private func arches() {
        for wall in walls {
            let side = wall.side
            for opening in side.doors where opening.segment.kind == .door || opening.segment.kind == .opening {
                let segment = opening.segment
                let top = (segment.elevation ?? 0) + segment.height
                let low = max(0.9, top - 0.9), high = ceiling - 0.03
                let step = 0.025
                let middle = (opening.from + opening.to) / 2, half = max(0.05, (opening.to - opening.from) / 2)
                // Полоски по проёму RoomPlan (без 3 см у краёв) и ещё по две за каждым краем: края у RoomPlan неточны на
                // 2–3 см, и крутой конец свода у пяты может оказаться за ними. Полоски — поровну от середины проёма.
                let inner = Int((opening.to - opening.from - 0.06) / step), pad = 2
                let count = inner + 2 * pad, start = middle - Double(count) * step / 2
                guard inner >= 8, low < high else { continue }
                // Точка стены у проёма: вертикальная, смотрит в комнату, на плоскости стены; s — вдоль стены, полоска.
                func column(_ p: Point, from bottom: Double) -> (s: Double, column: Int)? {
                    guard p.h >= bottom, p.h <= high, p.hx * side.normal.x + p.hy * side.normal.y > 0.8 else { return nil }
                    let rel = p.plan - side.start
                    let s = rel.dot(side.direction)
                    guard s >= start, s < start + Double(count) * step, abs(rel.dot(side.normal) - wall.d0) <= 0.05 else { return nil }
                    return (s, min(count - 1, Int((s - start) / step)))
                }
                // Простенок: стена есть и под полосой (до 40 см ниже), в проёме под аркой её нет. По каждой полоске —
                // докуда он доходит к середине проёма; точки полоски от края до этого места — тот же простенок, не свод
                // (полоска на краю проёма — наполовину простенок, наполовину свод у самой пяты). Ещё на 6 см за полосками —
                // где кончаются простенки: это и есть края проёма под сводом (точнее краёв RoomPlan).
                var jamb = [Double?](repeating: nil, count: count)
                var lefts: [Double] = [], rights: [Double] = []
                let end = start + Double(count) * step
                for index in vertical {
                    let p = points[index]
                    guard p.h < low, p.h >= low - 0.4, p.hx * side.normal.x + p.hy * side.normal.y > 0.8 else { continue }
                    let rel = p.plan - side.start
                    let s = rel.dot(side.direction)
                    guard s >= start - 0.06, s < end + 0.06, abs(rel.dot(side.normal) - wall.d0) <= 0.05 else { continue }
                    if s < middle { lefts.append(s) } else { rights.append(s) }
                    guard s >= start, s < end else { continue }
                    let k = min(count - 1, Int((s - start) / step))
                    jamb[k] = s < middle ? max(jamb[k] ?? -.infinity, s) : min(jamb[k] ?? .infinity, s)
                }
                // Край простенка — вторая с краю точка (одна случайная точка в проёме не сдвигает край); дальше 6 см вглубь
                // проёма от края RoomPlan — не простенок (дверное полотно, вещь у стены).
                lefts.sort(by: >)
                rights.sort()
                let leftJamb = lefts.count >= 2 ? lefts[1] : lefts.first, rightJamb = rights.count >= 2 ? rights[1] : rights.first
                let jambs = (left: leftJamb.flatMap { $0 <= opening.from + 0.06 ? $0 : nil },
                             right: rightJamb.flatMap { $0 >= opening.to - 0.06 ? $0 : nil })
                var profile = [Double?](repeating: nil, count: count)
                // Где вдоль стены лежит самая нижняя точка полоски: у пят свод крутой, и середина полоски дала бы точку
                // на сантиметры ниже свода в этом месте (полукруг выходил эллипсом или лучковой).
                var at = [Double](repeating: 0, count: count)
                for index in vertical {
                    let p = points[index]
                    guard let (s, k) = column(p, from: low) else { continue }
                    if let edge = jamb[k], s < middle ? s <= edge : s >= edge { continue }
                    if p.h < (profile[k] ?? .infinity) {
                        profile[k] = p.h
                        at[k] = s
                    }
                }
                // Края, где стена уходит ниже полосы (простенок рядом с проёмом, проём скана шире настоящего), — не дуга.
                // Полоска на самом краю проёма задевает простенок узкой щелью — его нижняя точка бывает на пару
                // сантиметров выше низа полосы: простенок — всё, что ниже 6 см над ним.
                let wallBelow = low + 0.06
                var first = 0, last = count - 1
                while first < last, profile[first].map({ $0 <= wallBelow }) ?? true { first += 1 }
                while last > first, profile[last].map({ $0 <= wallBelow }) ?? true { last -= 1 }
                var xs: [Double] = [], ps: [Double] = []
                for column in first...last {
                    guard let value = profile[column], value > wallBelow else { continue }
                    xs.append(at[column])
                    ps.append(value)
                }
                let seen = min(1, Double(xs.filter { $0 >= opening.from + 0.03 && $0 <= opening.to - 0.03 }.count) / Double(inner))
                guard xs.count >= 8, seen >= 0.5 else { continue }
                // Свод виден: профиль меняется по высоте хотя бы на 6 см (у обычной двери верх ровный).
                guard let lowest = ps.min(), let highest = ps.max(), highest - lowest >= 0.06 else { continue }
                // Форма — по профилю в осях детали (x — по её оси, от середины проёма).
                let sign = PlanPoint(x: cos(wall.rotation), y: sin(wall.rotation)).dot(side.direction) >= 0 ? 1.0 : -1.0
                // Края по простенкам — в осях профиля (x — от середины проёма по оси детали).
                let ends = sign > 0 ? (low: jambs.left.map { $0 - middle }, high: jambs.right.map { $0 - middle })
                    : (low: jambs.right.map { middle - $0 }, high: jambs.left.map { middle - $0 })
                guard let refined = Self.fitArchEdges(xs.map { sign * ($0 - middle) }, ps, half: half, ends: ends) else { continue }
                let fit = refined.fit
                let rise = fit.rise, spring = fit.spring
                guard rise >= 0.07, fit.rms <= 0.03 + 0.15 * rise, spring >= 1.0, spring + rise <= ceiling + 0.05 else { continue }
                // Свод виден по нескольким полоскам: ниже замка (на 4 см и на четверть подъёма) хотя бы по две с каждой
                // стороны, у полуарки — три со стороны дуги. Одна-две низкие полоски у края при ровном верхе — точки
                // откоса, попавшие в профиль при шуме сетки, а не свод.
                let crown = spring + rise - max(0.04, 0.25 * rise)
                let lows = zip(xs, ps).filter { $0.1 < crown }.map { sign * ($0.0 - middle) - refined.shift }
                let left = lows.filter { $0 < 0 }.count, right = lows.count - left
                switch fit.shape {
                case .halfArchStart: guard left >= 3 else { continue }
                case .halfArchEnd: guard right >= 3 else { continue }
                default: guard left >= 2, right >= 2 else { continue }
                }
                // Проверить: форма на границе (подъём против полупролёта у 0,9 и 1,1 — эллипс или полукруг, у 0,95 —
                // лучковая или полукруг) и сложная форма с мелким скосом или скруглением — так выглядят и углы обычного
                // проёма, затянутые сеткой.
                let ratio = rise / refined.half
                let borderline = (fit.shape == .ellipse || fit.shape == .segmental || (fit.shape == .semicircle && abs(ratio - 1) > 0.005))
                    && [0.9, 0.95, 1.1].contains { abs(ratio - $0) <= 0.03 }
                let smallCorner = fit.radius != nil && (rise < 0.25 || (fit.radius ?? 0) < 0.25)
                // Почти полукруг (подъём около полупролёта) при краях только от RoomPlan (простенок не виден): полукруг,
                // высокий эллипс и лучковая здесь различаются краем проёма на 1–2 см.
                let unsure = fit.radius == nil && (ends.low == nil || ends.high == nil) && abs(ratio - 1) < 0.25
                var arch = PlanFeature(kind: .arch, wall: side.number, center: side.point(middle), rotation: wall.rotation,
                                       width: opening.to - opening.from, height: rise, bottom: spring, source: .lidar,
                                       confidence: min(1, seen),
                                       needsCheck: fit.rms > 0.025 || seen < 0.8 || borderline || smallCorner || unsure,
                                       opening: segment.id, shape: fit.shape, radius: fit.radius)
                arch.depth = soffitDepth(wall, from: opening.from, to: opening.to, spring: spring, top: spring + rise)
                features.append(arch)
            }
        }
    }

    /// Подбор формы арки по профилю свода (x — от середины проёма, p — высота низа стены над ним): эллипс и лучковая —
    /// по два параметра (пята, подъём); «романтика», трапеция и полуарка — ещё и размер скругления или скоса. Форма
    /// сложнее берётся, только если заметно точнее (на четверть и на 3 мм); мелкая сложная (подъём меньше 15 см,
    /// полуарка — меньше 20 см) — не арка: nil.
    struct ArchFit {
        var shape: PlanFeature.Shape
        var spring: Double
        var rise: Double
        var radius: Double?
        var rms: Double
    }

    /// Вес точки профиля — невязка по нормали к своду, а не по высоте: у пят свод крутой, и нижняя точка полоски (центр
    /// треугольника сетки чуть выше края проёма) на сантиметр-два выше свода в том же месте — сдвиг на миллиметры вдоль
    /// стены. По высоте такие точки перевешивали весь свод (полукруг выходил лучковой с пятой выше), по нормали невязка
    /// в √(1 + k²) раз меньше (k — крутизна свода в точке).
    private static func weight(_ x: Double, _ lift: (Double) -> Double, at value: Double? = nil) -> Double {
        // Шаг к середине проёма: у пяты точка снаружи свода дала бы ноль.
        let h = x < 0 ? 0.002 : -0.002
        let k = (lift(x + h) - (value ?? lift(x))) / h
        return 1 / (1 + k * k)
    }

    /// Пята по форме `lift` (взвешенные наименьшие квадраты при заданной форме, веса — `weight`) и разброс по нормали.
    private static func archScore(_ xs: [Double], _ ps: [Double], _ lift: (Double) -> Double) -> (spring: Double, rms: Double) {
        var lifts = [Double](repeating: 0, count: xs.count), weights = lifts
        var total = 0.0, sum = 0.0
        for k in xs.indices {
            lifts[k] = lift(xs[k])
            weights[k] = weight(xs[k], lift, at: lifts[k])
            total += weights[k]
            sum += weights[k] * (ps[k] - lifts[k])
        }
        guard total > 1e-9 else { return (0, .infinity) }
        let spring = sum / total
        var squares = 0.0
        for k in xs.indices { let r = ps[k] - spring - lifts[k]; squares += weights[k] * r * r }
        return (spring, (squares / total).squareRoot())
    }

    /// Подбор формы с уточнением краёв проёма. Края у RoomPlan неточны (±2–3 см), а у пят свод крутой: при проёме на
    /// 2 см шире полукруг выходил высоким эллипсом, на 2 см уже — лучковой. Сдвиг середины и полупролёт подбираются по
    /// самому профилю в пределах ±3 см через 5 мм простыми формами (они дешёвые); полукруг почти так же точный —
    /// его края (см. `simpleArch`). Затем полный подбор при найденных краях, и берётся точнейший из двух — края RoomPlan
    /// остаются, если с новыми не точнее хотя бы на 0,5 мм. nil — не арка (см. `fitArch`).
    /// `ends` — края по простенкам (докуда видна стена ниже пяты), по x профиля: края свода — у них (±1,2 см); края
    /// RoomPlan дальше — не в счёт. По одному профилю края не различить: полукруг и лучковая чуть уже — почти одна дуга.
    /// `shift` — на сколько середина свода правее середины проёма (по x профиля), `half` — полупролёт свода.
    static func fitArchEdges(_ xs: [Double], _ ps: [Double], half a: Double, ends: (low: Double?, high: Double?) = (nil, nil))
        -> (fit: ArchFit, shift: Double, half: Double)? {
        func agrees(_ shift: Double, _ half: Double) -> Bool {
            if let low = ends.low, abs(shift - half - low) > 0.012 { return false }
            if let high = ends.high, abs(shift + half - high) > 0.012 { return false }
            return true
        }
        var grid: [(shift: Double, half: Double)] = []
        for i in -6...6 { for j in -6...6 { grid.append((Double(i) * 0.005, a + Double(j) * 0.005)) } }
        if let low = ends.low, let high = ends.high { grid.append(((low + high) / 2, (high - low) / 2)) }
        grid = grid.filter { $0.half > 0.1 }
        let agreed = grid.filter { agrees($0.shift, $0.half) }
        // Простенки видны не дальше 3 см от краёв RoomPlan — края свода ищутся только у них; иначе — по всей сетке.
        let candidates = agreed.isEmpty ? grid : agreed
        // При краях RoomPlan — как прежде: не арка там — не арка вовсе (мелкая сложная форма — углы обычного проёма).
        var base: ArchFit?
        if agreed.isEmpty || agrees(0, a) {
            guard let fit = fitArch(xs, ps, half: a) else { return nil }
            base = fit
        }
        var best: (rms: Double, shift: Double, half: Double)?
        var round: (rms: Double, shift: Double, half: Double)?
        for (shift, half) in candidates {
            let moved = xs.map { $0 - shift }
            if let fit = simpleArch(moved, ps, half: half), fit.rms < (best?.rms ?? .infinity) - 1e-9 { best = (fit.rms, shift, half) }
            let circle = archScore(moved, ps) { ArchProfile.lift($0, shape: .semicircle, halfWidth: half, rise: half, radius: nil) }
            if circle.rms < (round?.rms ?? .infinity) - 1e-9 { round = (circle.rms, shift, half) }
        }
        guard var edges = best else { return base.map { ($0, 0, a) } }
        if let round, round.rms <= max(1.15 * edges.rms, edges.rms + 0.0005) { edges = round }
        let moved = edges.shift != 0 || edges.half != a ? fitArch(xs.map { $0 - edges.shift }, ps, half: edges.half) : nil
        guard let base else { return moved.map { ($0, edges.shift, edges.half) } }
        guard let moved, moved.rms < base.rms - 0.0005 else { return (base, 0, a) }
        return (moved, edges.shift, edges.half)
    }

    static func fitArch(_ xs: [Double], _ ps: [Double], half a: Double) -> ArchFit? {
        guard xs.count >= 4, a > 0.05 else { return nil }
        return complexArch(xs, ps, half: a, simple: simpleArch(xs, ps, half: a))
    }

    /// Простые формы — эллипс (полукруг) и лучковая, по два параметра (пята и подъём).
    static func simpleArch(_ xs: [Double], _ ps: [Double], half a: Double) -> ArchFit? {
        guard xs.count >= 4, a > 0.05 else { return nil }
        var simple: ArchFit?
        // Эллипс (полукруг): p = пята + подъём · √(1 − (x/a)²) — наименьшими квадратами, сначала по высоте, затем по
        // нормали (веса `weight` при первом подъёме); разброс — как у остальных форм (`archScore`).
        let fs = xs.map { x -> Double in let t = x / a; return max(0, 1 - t * t).squareRoot() }
        func ellipseRise(_ weights: [Double]?) -> Double? {
            var sw = 0.0, sf = 0.0, sff = 0.0, sp = 0.0, sfp = 0.0
            for k in xs.indices {
                let w = weights?[k] ?? 1, f = fs[k], p = ps[k]
                sw += w; sf += w * f; sff += w * f * f; sp += w * p; sfp += w * f * p
            }
            let det = sw * sff - sf * sf
            guard det > 1e-9 else { return nil }
            return (sw * sfp - sf * sp) / det
        }
        if let first = ellipseRise(nil), first > 0,
           let rise = ellipseRise(xs.map { x in weight(x) { ArchProfile.lift($0, shape: .ellipse, halfWidth: a, rise: first, radius: nil) } }),
           rise > 0 {
            let score = archScore(xs, ps) { ArchProfile.lift($0, shape: .ellipse, halfWidth: a, rise: rise, radius: nil) }
            simple = ArchFit(shape: abs(rise - a) <= 0.1 * a ? .semicircle : .ellipse, spring: score.spring, rise: rise, radius: nil,
                             rms: score.rms)
        }
        // Лучковая: дуга окружности с подъёмом f (перебор), пята — наименьшими квадратами.
        var f = 0.04
        while f <= a * 0.98 {
            let rise = f
            let result = archScore(xs, ps) { ArchProfile.lift($0, shape: .segmental, halfWidth: a, rise: rise, radius: nil) }
            if result.rms < (simple?.rms ?? .infinity) - 1e-9 {
                simple = ArchFit(shape: rise >= 0.95 * a ? .semicircle : .segmental, spring: result.spring, rise: rise, radius: nil, rms: result.rms)
            }
            f += 0.01
        }
        // Полукруг (подъём — полупролёт) почти так же точен — он: у пят точек мало, и высокая лучковая или эллипс с
        // подъёмом около полупролёта подстраиваются под те же точки чуть точнее. Для расчёта они одно и то же,
        // а полукруглые арки — самые частые.
        let round = archScore(xs, ps) { ArchProfile.lift($0, shape: .semicircle, halfWidth: a, rise: a, radius: nil) }
        if let best = simple, round.rms <= max(1.15 * best.rms, best.rms + 0.0005) {
            simple = ArchFit(shape: .semicircle, spring: round.spring, rise: a, radius: nil, rms: round.rms)
        }
        return simple
    }

    private static func complexArch(_ xs: [Double], _ ps: [Double], half a: Double, simple: ArchFit?) -> ArchFit? {
        func score(_ lift: (Double) -> Double) -> (spring: Double, rms: Double) { archScore(xs, ps, lift) }
        // Три параметра: скругление/скос по горизонтали `c` и подъём — грубо через 2 см, затем точнее через 5 мм.
        var complex: ArchFit?
        for shape in [PlanFeature.Shape.romance, .trapezoid, .halfArchStart, .halfArchEnd] {
            let half = shape == .halfArchStart || shape == .halfArchEnd
            // Полуарка — дуга хотя бы на полпролёта (скругление у одного угла меньше — затянутый сеткой угол проёма).
            let cMin = half ? max(0.08, 0.5 * a) : 0.08, cMax = half ? 2 * a : a
            var best: ArchFit?
            // Скругление или скос выше своей ширины больше чем в 2,5 раза — не свод, а почти отвесный край проёма
            // (точки откоса, попавшие в профиль).
            func trial(_ c: Double, _ rise: Double) {
                guard c >= cMin, c <= cMax, rise >= 0.05, rise <= 2.5 * c else { return }
                let result = score { ArchProfile.lift($0, shape: shape, halfWidth: a, rise: rise, radius: c) }
                if result.rms < (best?.rms ?? .infinity) {
                    best = ArchFit(shape: shape, spring: result.spring, rise: rise, radius: c, rms: result.rms)
                }
            }
            var c = cMin
            while c <= cMax + 1e-9 {
                var rise = 0.05
                while rise <= 1.2 { trial(c, rise); rise += 0.02 }
                c += 0.02
            }
            if let coarse = best {
                var c = (coarse.radius ?? 0.08) - 0.02
                while c <= (coarse.radius ?? 0.08) + 0.02 + 1e-9 {
                    var rise = coarse.rise - 0.02
                    while rise <= coarse.rise + 0.02 + 1e-9 { trial(c, rise); rise += 0.005 }
                    c += 0.005
                }
            }
            if let best, best.rms < (complex?.rms ?? .infinity) { complex = best }
        }
        // Лучше всего ложится мелкая сложная форма (подъём меньше 15 см, у полуарки — 20 см: ровный верх и скосы или
        // скругления по углам, скос в одном углу) — это не арка, а углы обычного проёма, затянутые сеткой, пеной или
        // наличником: nil.
        func enough(_ fit: ArchFit) -> Bool { fit.rise >= (fit.shape == .halfArchStart || fit.shape == .halfArchEnd ? 0.2 : 0.15) }
        guard let simple else { return complex.flatMap { enough($0) ? $0 : nil } }
        if let complex, complex.rms < 0.75 * simple.rms, simple.rms - complex.rms > 0.003 { return enough(complex) ? complex : nil }
        return simple
    }

    /// Толщина свода арки (откос на толщину стены): точки свода над проёмом смотрят вниз или вдоль стены, лежат за
    /// поверхностью стены; глубина — по самым дальним (2 %). nil — свода не видно.
    private func soffitDepth(_ wall: Wall, from: Double, to: Double, spring: Double, top: Double) -> Double? {
        let side = wall.side
        var depths: [Double] = []
        var area = 0.0
        for p in points {
            guard p.h >= spring - 0.02, p.h <= top + 0.04, p.nz < 0.5 else { continue }
            guard abs(p.nx * side.normal.x + p.ny * side.normal.y) < 0.5 else { continue }
            let rel = p.plan - side.start
            let s = rel.dot(side.direction)
            guard s >= from + 0.04, s <= to - 0.04 else { continue }
            let r = rel.dot(side.normal) - wall.d0
            guard r <= -0.015, r >= -0.7 else { continue }
            depths.append(-r)
            area += p.a
        }
        guard area >= 0.02, depths.count >= 12 else { return nil }
        depths.sort()
        let depth = Self.at(depths, 0.98) + Self.pad
        guard depth >= 0.05, depth <= 0.7, Self.at(depths, 0.98) - Self.at(depths, 0.02) >= 0.5 * depth else { return nil }
        return depth
    }

    // MARK: Скошенные короба в углах

    /// Угол двух стен (общий конец ближе 15 см, угол 30–150°): точка пересечения поверхностей стен и направления от
    /// угла вдоль каждой стены.
    private func corner(_ a: Int, _ b: Int) -> (point: PlanPoint, alongA: PlanPoint, alongB: PlanPoint)? {
        let sa = walls[a].side, sb = walls[b].side
        guard abs(sa.direction.cross(sb.direction)) > 0.5 else { return nil }
        let pairs: [(PlanPoint, PlanPoint, Double, Double)] = [
            (sa.start, sb.start, 1, 1), (sa.start, sb.end, 1, -1), (sa.end, sb.start, -1, 1), (sa.end, sb.end, -1, -1)
        ]
        guard let shared = pairs.first(where: { $0.0.distance(to: $0.1) < 0.15 }) else { return nil }
        let pa = sa.start + sa.normal * walls[a].d0, pb = sb.start + sb.normal * walls[b].d0
        let denominator = sa.direction.cross(sb.direction)
        let t = (pb - pa).cross(sb.direction) / denominator
        let point = pa + sa.direction * t
        guard point.distance(to: shared.0) < 0.4 else { return nil }
        return (point, sa.direction * shared.2, sb.direction * shared.3)
    }

    /// Короб в углу гранью наискосок (треугольный на плане, частый у стояков): вертикальная грань между соседними
    /// стенами смотрит в комнату между их нормалями (±30° от биссектрисы), идёт от пола до потолка (или до верха
    /// видимой части стен). Катеты — по стенам от угла: деталь `box` формы `bevel`, стена — та, где катет длиннее.
    private func bevelPass() {
        let top = visibleTop
        guard top > 1.2 else { return }
        for a in walls.indices {
            for b in walls.indices where b > a {
                guard let corner = corner(a, b) else { continue }
                let nA = walls[a].side.normal, nB = walls[b].side.normal
                let bisector = nA + nB
                guard bisector.length > 0.5 else { continue }
                let middle = bisector * (1 / bisector.length)
                var picked: [Int] = []
                var sum = PlanPoint(x: 0, y: 0)
                for index in vertical {
                    let p = points[index]
                    guard p.inside, !p.blocked, p.h >= 0.1, p.h <= top - 0.05 else { continue }
                    let facing = PlanPoint(x: p.hx, y: p.hy)
                    guard facing.dot(middle) > 0.85, facing.dot(nA) < 0.97, facing.dot(nB) < 0.97 else { continue }
                    let rel = p.plan - corner.point
                    let ua = rel.dot(corner.alongA), ub = rel.dot(corner.alongB)
                    guard ua > 0.015, ub > 0.015, ua < 0.9, ub < 0.9 else { continue }
                    picked.append(index)
                    sum = sum + facing * p.a
                }
                guard picked.count >= 20, sum.length > 1e-9 else { continue }
                let face = sum * (1 / sum.length)
                let ca = corner.alongA.dot(face), cb = corner.alongB.dot(face)
                guard ca > 0.3, cb > 0.3 else { continue }
                let offsets = picked.map { (points[$0].plan - corner.point).dot(face) }.sorted()
                let t = Self.at(offsets, 0.5)
                guard t > 0.05, Self.at(offsets, 0.9) - Self.at(offsets, 0.1) <= 0.04 else { continue }
                let legA = t / ca, legB = t / cb
                // Сетка ARKit скругляет каждый внутренний угол полосой наискосок в 5–8 см — это не короб: катеты от 12 см.
                guard legA >= 0.12, legB >= 0.12, legA <= 0.9, legB <= 0.9 else { continue }
                let onFace = picked.filter { abs((points[$0].plan - corner.point).dot(face) - t) <= 0.04 }
                let heights = onFace.map { points[$0].h }.sorted()
                let q = Self.edge(heights.count)
                let h0 = Self.at(heights, q) - Self.pad, h1 = Self.at(heights, 1 - q) + Self.pad
                guard h0 <= 0.15 else { continue }
                let mainIsA = legA >= legB
                let main = mainIsA ? a : b
                let along = mainIsA ? legA : legB, across = mainIsA ? legB : legA
                let alongDir = mainIsA ? corner.alongA : corner.alongB, acrossDir = mainIsA ? corner.alongB : corner.alongA
                let wall = walls[main]
                let centre = corner.point + alongDir * (along / 2) + acrossDir * (across / 2)
                let rect = PlanRect(center: centre, width: along, depth: across, rotation: wall.rotation)
                // Грань до потолка (до верха видимой части стен) — короб на всю высоту; кончается у низа короба на
                // потолке или балки над углом (кухонный угол: стояк под коробом вдоль стены) — короб до их низа.
                let under = h1 >= top - 0.15 ? nil : undersideAbove(rect, top: h1)
                guard h1 >= top - 0.15 || under != nil else { continue }
                let diagonal = (legA * legA + legB * legB).squareRoot()
                let seen = onFace.reduce(0) { $0 + points[$1].a }
                let coverage = seen / max(1e-6, diagonal * (h1 - max(0, h0)))
                guard coverage >= 0.35 else { continue }
                if bodies.contains(where: { $0.rect.grown(by: -0.02).overlaps(rect.grown(by: -0.02)) }) { continue }
                if plan.columns.contains(where: { $0.rect.grown(by: 0.03).overlaps(rect.grown(by: -0.03)) }) { continue }
                let feature = PlanFeature(kind: .box, wall: wall.side.number, center: centre, rotation: wall.rotation, width: along,
                                          depth: across, height: under ?? ceiling, bottom: 0, source: .lidar,
                                          confidence: min(1, coverage) * min(1, seen / 0.3), needsCheck: coverage < 0.6 || reachLimited,
                                          shape: alongDir.dot(rect.axisX) > 0 ? .bevel : .bevelEnd)
                bodies.append(Body(feature: feature, rect: rect, support: seen))
                features.append(feature)
            }
        }
    }

    // MARK: Скаты потолка

    /// Скат потолка (мансарда, скос под лестницей): плоская поверхность вниз под 12–72° к горизонтали от 0,4 м².
    /// Точки — по направлению нормали (по 10°), затем клетками 10 см по плоскости ската (одна плоскость ±5 см).
    /// Размеры: вдоль нижнего края (`width`), заложение (`depth`), подъём (`height`), низ (`bottom`); +y детали — вверх
    /// по скату. Нижний край у стены — её номер (стена под скатом, «колено»).
    private func slopePass() {
        let candidates = tilted.filter { points[$0].inside && !points[$0].blockedHigh && points[$0].h >= 0.5 }
        guard candidates.count >= 30 else { return }
        func bin(_ p: Point) -> Int {
            let azimuth = atan2(p.ny, p.nx)
            return min(35, max(0, Int(((azimuth + Double.pi) / (2 * Double.pi) * 36).rounded(.down)))) % 36
        }
        var bins = [Double](repeating: 0, count: 36)
        for index in candidates { bins[bin(points[index])] += points[index].a }
        var used = Set<Int>()
        let b = plan.bounds
        for _ in 0..<6 {
            guard let best = (0..<36).filter({ !used.contains($0) }).max(by: { bins[$0] < bins[$1] }), bins[best] >= 0.25 else { break }
            let group = Set([best - 1, best, best + 1].map { ($0 + 36) % 36 })
            used.formUnion(group)
            let members = candidates.filter { !onSlope[$0] && group.contains(bin(points[$0])) }
            var gx = 0.0, gy = 0.0, tangent = 0.0, total = 0.0
            for index in members {
                let p = points[index]
                let flat = (p.nx * p.nx + p.ny * p.ny).squareRoot()
                gx += p.hx * p.a; gy += p.hy * p.a
                tangent += flat / max(0.05, abs(p.nz)) * p.a
                total += p.a
            }
            guard total >= 0.3, (gx * gx + gy * gy) > 1e-12 else { continue }
            let g = PlanPoint(x: gx, y: gy) * (1 / (gx * gx + gy * gy).squareRoot())
            let k = tangent / total
            var cells = ScanCells(x0: b.minX - 0.2, y0: b.minY - 0.2, x1: b.maxX + 0.2, y1: b.maxY + 0.2, cell: 0.1)
            var cellOf = [Int](repeating: -1, count: members.count)
            for (m, index) in members.enumerated() {
                let p = points[index]
                guard let i = cells.index(p.x, p.y) else { continue }
                cells.add(i, value: p.h - k * p.plan.dot(g), weight: p.a)
                cellOf[m] = i
            }
            let labels = cells.label(minArea: 0.0015, reach: 2, tolerance: 0.05)
            var parts: [Int32: [Int]] = [:]
            for (m, index) in members.enumerated() where cellOf[m] >= 0 && labels[cellOf[m]] >= 0 {
                parts[labels[cellOf[m]], default: []].append(index)
            }
            for key in parts.keys.sorted() {
                guard let part = parts[key] else { continue }
                let area = part.reduce(0) { $0 + points[$1].a }
                guard area >= 0.4 else { continue }
                // Плоскость ската h = c + k′·s (s — вдоль g) наименьшими квадратами.
                var sw = 0.0, ss = 0.0, sh = 0.0, sss = 0.0, ssh = 0.0
                for index in part {
                    let p = points[index], w = p.a, sAlong = p.plan.dot(g)
                    sw += w; ss += w * sAlong; sh += w * p.h; sss += w * sAlong * sAlong; ssh += w * sAlong * p.h
                }
                let det = sw * sss - ss * ss
                guard det > 1e-9 else { continue }
                let slope = (sw * ssh - ss * sh) / det, c0 = (sh - slope * ss) / sw
                guard slope >= 0.21, slope <= 3.1 else { continue }
                let e = PlanPoint(x: g.y, y: -g.x)
                let us = part.map { points[$0].plan.dot(e) }.sorted(), vs = part.map { points[$0].plan.dot(g) }.sorted()
                let q = Self.edge(part.count)
                let u0 = Self.at(us, q) - Self.pad, u1 = Self.at(us, 1 - q) + Self.pad
                let s0 = Self.at(vs, q) - Self.pad, s1 = Self.at(vs, 1 - q) + Self.pad
                let width = u1 - u0, run = s1 - s0
                guard width >= 0.4, run >= 0.3 else { continue }
                let coverage = area / (1 + slope * slope).squareRoot() / (width * run)
                guard coverage >= 0.3 else { continue }
                let low = c0 + slope * s0, rise = slope * run
                let centre = e * ((u0 + u1) / 2) + g * ((s0 + s1) / 2)
                let lowEdge = e * ((u0 + u1) / 2) + g * s0
                let knee = walls.filter { abs($0.side.normal.dot(g)) > 0.9 }
                    .min { PlanMath.distance(lowEdge, toSegment: $0.side.start, $0.side.end) < PlanMath.distance(lowEdge, toSegment: $1.side.start, $1.side.end) }
                let wallNumber = knee.flatMap { PlanMath.distance(lowEdge, toSegment: $0.side.start, $0.side.end) < 0.3 ? $0.side.number : nil }
                features.append(PlanFeature(kind: .slopedCeiling, wall: wallNumber, center: centre, rotation: atan2(e.y, e.x), width: width,
                                            depth: run, height: rise, bottom: max(0, low), source: .lidar,
                                            confidence: min(1, coverage) * min(1, area / 1.0), needsCheck: coverage < 0.55))
                for index in part { onSlope[index] = true }
            }
        }
    }

    // MARK: Перепад пола у проёмов

    /// Пол за дверью или проёмом выше или ниже пола комнаты на 1–25 см (плитка в коридоре и ламинат в комнате,
    /// порог, ступень в проёме): пол сразу за проёмом (30 см – 1,2 м за стеной) против пола перед ним (5–60 см в комнату).
    /// Деталь — `threshold` в проёме, высота — перепад, заметка — выше или ниже.
    private func doorLevels() {
        func median(_ items: [(h: Double, a: Double)]) -> Double {
            let sorted = items.sorted { $0.h < $1.h }
            let half = sorted.reduce(0) { $0 + $1.a } / 2
            var sum = 0.0
            for item in sorted {
                sum += item.a
                if sum >= half { return item.h }
            }
            return sorted.last?.h ?? 0
        }
        for wall in walls {
            let side = wall.side
            // Проём выше пола (окно-раздача, проход над тумбой) — не переход: пол за ним виден, но порога там нет.
            // Балконная дверь на пороге 10–25 см — переход: перепад пола за ней меряется.
            for opening in side.doors where opening.to - opening.from >= 0.5 && (opening.segment.elevation ?? 0) <= 0.3 {
                let s0 = opening.from + 0.08, s1 = opening.to - 0.08
                var near: [(h: Double, a: Double)] = [], beyond: [(h: Double, a: Double)] = []
                for index in up {
                    let p = points[index]
                    guard abs(p.h) <= 0.3, !p.blocked else { continue }
                    let rel = p.plan - side.start
                    let s = rel.dot(side.direction)
                    guard s >= s0, s <= s1 else { continue }
                    let r = rel.dot(side.normal) - wall.d0
                    if r >= 0.05 && r <= 0.6 && p.inside {
                        near.append((p.h, p.a))
                    } else if r <= -0.3 && r >= -1.2 && !p.inside {
                        beyond.append((p.h, p.a))
                    }
                }
                let nearArea = near.reduce(0) { $0 + $1.a }, beyondArea = beyond.reduce(0) { $0 + $1.a }
                guard nearArea >= 0.03, beyondArea >= 0.03 else { continue }
                let difference = median(beyond) - median(near)
                guard abs(difference) >= 0.01, abs(difference) <= 0.25 else { continue }
                features.append(PlanFeature(kind: .threshold, wall: side.number, center: side.point(opening.middle, offset: wall.d0),
                                            rotation: wall.rotation, width: opening.to - opening.from, depth: 0.06, height: abs(difference),
                                            length: opening.to - opening.from, bottom: 0, source: .lidar,
                                            confidence: min(1, min(nearArea, beyondArea) / 0.15),
                                            needsCheck: abs(difference) < 0.015 || min(nearArea, beyondArea) < 0.08,
                                            note: difference > 0 ? "за проёмом пол выше" : "за проёмом пол ниже", opening: opening.segment.id))
            }
        }
    }

    // MARK: Фрамуги

    /// Окно высоко под потолком (низ выше 1,6 м) — фрамуга (над кухонными шкафами, над дверью).
    private func transoms() {
        for wall in walls {
            for opening in wall.side.windows {
                let segment = opening.segment
                guard let sill = segment.elevation, sill >= 1.6 else { continue }
                features.append(PlanFeature(kind: .transom, wall: wall.side.number, center: wall.side.point((opening.from + opening.to) / 2),
                                            rotation: wall.rotation, width: opening.to - opening.from, height: segment.height, bottom: sill,
                                            source: .lidar, confidence: 0.9, opening: segment.id))
            }
        }
    }

    // MARK: Потолочный плинтус

    private func markCornice(_ w: Int, from: Double, to: Double, height: Double, depth: Double) {
        guard w < corniceBins.count else { return }
        let count = corniceBins[w].count
        let i0 = max(0, Int((from / Self.binSize).rounded(.down))), i1 = min(count - 1, Int((to / Self.binSize).rounded(.up)) - 1)
        guard i0 <= i1 else { return }
        for i in i0...i1 { corniceBins[w][i] = true }
        corniceProfile[w].append((height, depth))
    }

    /// Вдоль стены под потолком — наклонная полоса (галтель, карниз) шире естественного скругления угла сетки
    /// (дальше 2,5 см и от стены, и от потолка) или узкая ступенька: по стене, где она видна на половине длины, —
    /// одна деталь «потолочный плинтус» (размер — проверить).
    private func cornicePass() {
        guard ceilingSeen else { return }
        for (w, wall) in walls.enumerated() {
            let side = wall.side
            var binArea = [Double](repeating: 0, count: corniceBins[w].count)
            var sizes: [Double] = []
            for index in slanted where !onSlope[index] {
                let p = points[index]
                guard p.inside, p.nz <= -0.3, p.nz >= -0.9 else { continue }
                let flat = (p.nx * p.nx + p.ny * p.ny).squareRoot()
                guard flat > 0.2, (p.nx * side.normal.x + p.ny * side.normal.y) / flat > 0.7 else { continue }
                let rel = p.plan - side.start
                let s = rel.dot(side.direction)
                let r = rel.dot(side.normal) - wall.d0, drop = ceiling - p.h
                guard s >= 0, s <= side.length, r >= 0.025, r <= 0.16, drop >= 0.025, drop <= 0.16 else { continue }
                binArea[min(binArea.count - 1, Int(s / Self.binSize))] += p.a
                sizes.append(r + drop)
            }
            for (i, value) in binArea.enumerated() where value >= 0.001 { corniceBins[w][i] = true }
            if sizes.count >= 10 {
                sizes.sort()
                let size = Self.at(sizes, 0.5)
                corniceProfile[w].append((size, size))
            }
            let bins = corniceBins[w]
            guard let firstBin = bins.firstIndex(of: true), let lastBin = bins.lastIndex(of: true) else { continue }
            let covered = bins.filter { $0 }.count
            guard Double(covered) >= 0.5 * Double(bins.count) else { continue }
            var s0 = Double(firstBin) * Self.binSize, s1 = min(side.length, Double(lastBin + 1) * Self.binSize)
            if s0 <= 0.3 { s0 = 0 }
            if side.length - s1 <= 0.3 { s1 = side.length }
            let heights = corniceProfile[w].map(\.height).sorted(), depths = corniceProfile[w].map(\.depth).sorted()
            let height = heights.isEmpty ? 0.08 : Self.at(heights, 0.5), depth = depths.isEmpty ? 0.08 : Self.at(depths, 0.5)
            let length = s1 - s0
            features.append(PlanFeature(kind: .cornice, wall: side.number, center: side.point((s0 + s1) / 2, offset: wall.d0 + depth / 2),
                                        rotation: wall.rotation, width: length, depth: depth, height: height, length: length,
                                        bottom: ceiling - height, source: .lidar,
                                        confidence: min(1, Double(covered) / Double(max(1, bins.count))), needsCheck: true))
        }
    }
}

// MARK: - Сетка клеток

/// Клетки на плоскости: площадь точек и среднее значение (отступ, высота); связные куски занятых клеток.
struct ScanCells {
    let x0: Double
    let y0: Double
    let cell: Double
    let nx: Int
    let ny: Int
    var area: [Double]
    var sum: [Double]

    init(x0: Double, y0: Double, x1: Double, y1: Double, cell: Double) {
        self.x0 = x0
        self.y0 = y0
        self.cell = cell
        let w = (x1 - x0) / cell, h = (y1 - y0) / cell
        nx = w.isFinite ? max(1, min(4000, Int(w.rounded(.up)))) : 1
        ny = h.isFinite ? max(1, min(4000, Int(h.rounded(.up)))) : 1
        area = [Double](repeating: 0, count: nx * ny)
        sum = area
    }

    func index(_ x: Double, _ y: Double) -> Int? {
        let fx = (x - x0) / cell, fy = (y - y0) / cell
        guard fx >= 0, fy >= 0, fx < Double(nx), fy < Double(ny) else { return nil }
        return Int(fy) * nx + Int(fx)
    }

    mutating func add(_ index: Int, value: Double, weight: Double) {
        area[index] += weight
        sum[index] += value * weight
    }

    /// Номера связных кусков (−1 — пустая клетка): занятые клетки (площадь ≥ `minArea`), соседи до `reach` клеток
    /// (перескакивает дыры сетки), средние значения соседей отличаются не больше чем на `tolerance`.
    func label(minArea: Double, reach: Int, tolerance: Double) -> [Int32] {
        var labels = [Int32](repeating: -1, count: nx * ny)
        var next: Int32 = 0
        var stack: [Int] = []
        for start in 0..<(nx * ny) where area[start] >= minArea && labels[start] < 0 {
            labels[start] = next
            stack.append(start)
            while let current = stack.popLast() {
                let ci = current % nx, cj = current / nx
                let value = sum[current] / area[current]
                for dj in -reach...reach {
                    let j = cj + dj
                    guard j >= 0, j < ny else { continue }
                    for di in -reach...reach {
                        let i = ci + di
                        guard i >= 0, i < nx else { continue }
                        let k = j * nx + i
                        guard labels[k] < 0, area[k] >= minArea, abs(sum[k] / area[k] - value) <= tolerance else { continue }
                        labels[k] = next
                        stack.append(k)
                    }
                }
            }
            next += 1
        }
        return labels
    }
}
