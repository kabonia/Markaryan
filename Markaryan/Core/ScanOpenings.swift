import Foundation

/// Проёмы плана по сетке лидара после скана. Окна и проходы без дверей — точно по откосам: RoomPlan ставит их с ошибкой
/// в 5–20 см. У дверей с полотном размер не трогается (видна коробка, а план хранит проём в стене), но если полотно
/// было открыто, по нему видно петли и сторону открывания (`ScanDoors`). Зеркало, которое RoomPlan принял за окно,
/// дверь или проход, из плана уходит: откосов у него нет, а за стеной лидар видит отражение комнаты.
enum ScanOpenings {
    struct Report: Equatable {
        /// Окна и проходы, у которых поправлен размер.
        var resized = 0
        /// Самая большая поправка края, м.
        var largest = 0.0
        /// Зеркала, убранные из проёмов.
        var mirrors = 0
        /// Двери, у которых по открытому полотну видно петли и сторону открывания.
        var swings = 0
        /// Из них открываются наружу.
        var outward = 0
        var isEmpty: Bool { resized == 0 && mirrors == 0 && swings == 0 }
    }

    struct Result {
        var plan: FloorPlan
        var report = Report()
        /// Поправленные проёмы (с прежним id) и убранные зеркала.
        var updated: [PlanSegment] = []
        var removed: Set<UUID> = []

        /// Те же поправки на другом плане (его могли поправить, пока шёл разбор): по id проёмов, чего там нет — пропускается.
        func applied(to other: FloorPlan) -> FloorPlan {
            guard !updated.isEmpty || !removed.isEmpty else { return other }
            var plan = other
            plan.segments.removeAll { removed.contains($0.id) }
            for segment in updated {
                if let index = plan.segments.firstIndex(where: { $0.id == segment.id }) { plan.segments[index] = segment }
            }
            return plan
        }
    }

    /// Поправка меньше этой — не поправка (шум сетки), м.
    static let minChange = 0.015
    /// Меньше этого окно или проход не становится, м.
    static let minSize = 0.3

    /// Разбор проёмов плана `plan` (после normalize и PlanCleanup) по точкам сетки `mesh` (`ScanFeatureFinder.meshPoints`,
    /// координаты скана); `floorY` — пол в координатах скана.
    static func refine(_ plan: FloorPlan, mesh: [ScanMeshPoint], floorY: Float) -> Result {
        var result = Result(plan: plan)
        let sides = PlanWalls.numbered(plan)
        guard mesh.count >= 200, !sides.isEmpty, plan.segments.contains(where: { $0.kind != .wall }) else { return result }
        let placement = plan.placement ?? .identity
        let c = cos(placement.rotation), s = sin(placement.rotation)
        let outline = plan.outline
        var points: [SurfacePoint] = []
        var inside: [Bool] = []
        points.reserveCapacity(mesh.count)
        inside.reserveCapacity(mesh.count)
        for m in mesh {
            guard m.x.isFinite, m.y.isFinite, m.z.isFinite, m.area.isFinite, m.area > 0 else { continue }
            let p = placement.unapply(PlanPoint(x: Double(m.x), y: Double(m.z)))
            let nx = Double(m.nx) * c + Double(m.nz) * s
            let ny = -Double(m.nx) * s + Double(m.nz) * c
            points.append(SurfacePoint(p: SIMD3(p.x, p.y, Double(m.y - floorY)), n: SIMD3(nx, ny, Double(m.ny)), a: Double(m.area)))
            inside.append(PlanMath.contains(outline, p))
        }
        // Для проверки зеркал (нужна редко): поверхности комнаты кроме пола и потолка — и всё, что за её стенами.
        var mirrorData: (room: ScanMirrors.Room, outside: [SurfacePoint])?
        func mirrorCheck() -> (room: ScanMirrors.Room, outside: [SurfacePoint]) {
            if let mirrorData { return mirrorData }
            var inRoom: [SurfacePoint] = [], outside: [SurfacePoint] = []
            for (i, point) in points.enumerated() {
                if !inside[i] { outside.append(point) } else if abs(point.n.z) < 0.85 { inRoom.append(point) }
            }
            let data = (ScanMirrors.Room(inRoom), outside)
            mirrorData = data
            return data
        }
        var done = Set<UUID>()
        let ceiling = max(1.5, plan.ceilingHeight)
        // Предметы скана (шкаф, холодильник у двери) и колонны: их бок — не полотно.
        let things = plan.objects.map { PlanRect(center: $0.center, width: $0.width, depth: $0.depth, rotation: $0.rotation) }
            + plan.columns.map { PlanRect(center: $0.center, width: $0.width, depth: $0.depth, rotation: $0.rotation) }
        // Сначала стены по контуру: проём в перегородке виден с обеих сторон, разбирается один раз.
        for side in sides.sorted(by: { !$0.isPartition && $1.isPartition }) {
            let onWall = (side.doors + side.windows).sorted { $0.from < $1.from }
            for opening in onWall where !done.contains(opening.segment.id) {
                done.insert(opening.segment.id)
                guard let index = result.plan.segments.firstIndex(where: { $0.id == opening.segment.id }) else { continue }
                let segment = result.plan.segments[index]
                let plane = wallPlane(side, points, from: opening.from, to: opening.to, ceiling: ceiling)
                let bottom = segment.kind == .window ? max(0, segment.elevation ?? 0.85) : max(0, segment.elevation ?? 0)
                let top = bottom + max(0.1, segment.height)
                var samples: [WallSample] = []
                for point in points {
                    let w = plane.sample(point)
                    guard w.s >= opening.from - 0.5, w.s <= opening.to + 0.5, w.h >= bottom - 0.5, w.h <= top + 0.5,
                          w.r >= -0.7, w.r <= 0.45 else { continue }
                    samples.append(w)
                }
                let reveals = ScanMirrors.reveals(samples, from: opening.from, to: opening.to, bottom: bottom, top: top,
                                                  sill: segment.kind == .window)
                if !reveals.real && !side.isPartition {
                    let check = mirrorCheck()
                    let verdict = ScanMirrors.reflection(check.outside, plane: plane, s0: opening.from, s1: opening.to, h0: bottom, h1: top,
                                                         room: check.room)
                    let window = segment.kind == .window
                    if verdict.mirror(share: window ? ScanMirrors.windowShare : ScanMirrors.openingShare,
                                      matched: window ? ScanMirrors.windowMatched : ScanMirrors.openingMatched) {
                        result.plan.segments.remove(at: index)
                        result.removed.insert(segment.id)
                        result.report.mirrors += 1
                        continue
                    }
                }
                if segment.kind == .door {
                    // Проём в перегородке смотрит в эту же комнату с обеих сторон — «внутрь» у него нет.
                    guard !side.isPartition,
                          let hung = hung(segment, from: opening.from, to: opening.to, side: side, plane: plane, points: points,
                                          reveals: reveals, top: top, things: things) else { continue }
                    result.plan.segments[index] = hung
                    result.updated.append(hung)
                    result.report.swings += 1
                    if hung.scanOpensOut == true { result.report.outward += 1 }
                    continue
                }
                let others = onWall.filter { $0.segment.id != segment.id }
                guard let fixed = resized(segment, opening: opening, side: side, reveals: reveals, samples: samples,
                                          bottom: bottom, top: top, others: others) else { continue }
                result.plan.segments[index] = fixed.segment
                result.updated.append(fixed.segment)
                result.report.resized += 1
                result.report.largest = max(result.report.largest, fixed.change)
            }
        }
        return result
    }

    /// Дверь, открытая во время скана: петли — в начало сегмента (`start`, так их рисует план), сторона — в
    /// `scanOpensOut`. Края проёма — по откосам коробки, если они видны рядом с планом; толщина стены — по их глубине.
    /// Полотна не видно (закрыта, открыта на 180°, загорожена) — nil, дверь как была.
    private static func hung(_ segment: PlanSegment, from planFrom: Double, to planTo: Double, side: WallSide,
                             plane: ScanMirrors.Plane, points: [SurfacePoint], reveals: ScanMirrors.Reveals, top: Double,
                             things: [PlanRect]) -> PlanSegment? {
        var from = planFrom, to = planTo
        if let left = reveals.left, left.real, abs(left.at - from) <= 0.15 { from = left.at }
        if let right = reveals.right, right.real, abs(right.at - to) <= 0.15 { to = right.at }
        let depth = max(reveals.left.map { $0.real ? $0.depth : 0 } ?? 0, reveals.right.map { $0.real ? $0.depth : 0 } ?? 0)
        var samples: [WallSample] = []
        for point in points {
            let w = plane.sample(point)
            guard abs(w.nz) < 0.3, w.s >= from - 1.3, w.s <= to + 1.3, w.r >= -1.6, w.r <= 1.3, w.h >= 0.25,
                  w.h <= top + 0.75 else { continue }
            samples.append(w)
        }
        let blocked: (Double, Double) -> Bool = { s, r in
            let p = plane.origin + plane.along * s + plane.normal * r
            let q = PlanPoint(x: p.x, y: p.y)
            return things.contains { $0.contains(q, margin: 0.03) }
        }
        guard let swing = ScanDoors.swing(samples, from: from, to: to, top: top, jambDepth: depth >= 0.03 ? depth : 0.3,
                                          blocked: blocked) else { return nil }
        var hung = segment
        let startAtFrom = side.project(segment.start).along <= side.project(segment.end).along
        if startAtFrom != swing.hingeAtFrom { swap(&hung.start, &hung.end) }
        hung.scanOpensOut = !swing.inward
        return hung.start == segment.start && hung.scanOpensOut == segment.scanOpensOut ? nil : hung
    }

    /// Поверхность стены по сетке у проёма: самый частый отступ граней, смотрящих в комнату, в ±15 см от линии плана —
    /// до метра по бокам от проёма, а мало точек там — по всей стене; затем среднее в 2 см от него.
    private static func wallPlane(_ side: WallSide, _ points: [SurfacePoint], from: Double, to: Double, ceiling: Double) -> ScanMirrors.Plane {
        func frame(_ d0: Double) -> ScanMirrors.Plane {
            let o = side.start + side.normal * d0
            return ScanMirrors.Plane(origin: SIMD3(o.x, o.y, 0), along: SIMD3(side.direction.x, side.direction.y, 0),
                                     normal: SIMD3(side.normal.x, side.normal.y, 0))
        }
        let base = frame(0)
        for (lo, hi) in [(from - 1.0, to + 1.0), (0.1, side.length - 0.1)] {
            var bins = [Double](repeating: 0, count: 31)
            var items: [(r: Double, a: Double)] = []
            for point in points {
                let w = base.sample(point)
                guard w.nr > 0.9, abs(w.r) <= 0.15, w.h >= 0.3, w.h <= ceiling - 0.3, w.s >= max(0.05, lo),
                      w.s <= min(side.length - 0.05, hi), w.s < from - 0.05 || w.s > to + 0.05 else { continue }
                bins[min(30, max(0, Int(((w.r + 0.15) * 100).rounded())))] += w.a
                items.append((w.r, w.a))
            }
            guard items.reduce(0, { $0 + $1.a }) >= 0.1 else { continue }
            var best = 0, bestArea = -1.0
            for i in 0..<31 {
                let sum = bins[max(0, i - 1)...min(30, i + 1)].reduce(0, +)
                if sum > bestArea { bestArea = sum; best = i }
            }
            let level = Double(best) / 100 - 0.15
            var sum = 0.0, weight = 0.0
            for item in items where abs(item.r - level) <= 0.02 { sum += item.r * item.a; weight += item.a }
            return frame(weight > 0 ? sum / weight : level)
        }
        return base
    }

    /// Окно или проход по откосам: каждый край — по своему откосу, если сдвиг заметен (от 1,5 см) и не спорит
    /// со стеной: расширение не заходит на место, где сетка видит саму стену, сужение не отрезает раму или стекло;
    /// края не наезжают на соседний проём. Верх прохода без двери — только ровный (у арки верх не трогается),
    /// низ — только у окна (подоконник). nil — поправлять нечего.
    private static func resized(_ segment: PlanSegment, opening: WallSide.Opening, side: WallSide, reveals: ScanMirrors.Reveals,
                                samples: [WallSample], bottom: Double, top: Double,
                                others: [WallSide.Opening]) -> (segment: PlanSegment, change: Double)? {
        var from = opening.from, to = opening.to, low = bottom, high = top
        /// Можно ли двинуть край из `old` в `new`: полоса между ними — `strip(a, b)` → (on, behind, area).
        func allowed(old: Double, new: Double, outward: Bool, strip: (Double, Double) -> (on: Double, behind: Double, area: Double)) -> Bool {
            guard abs(new - old) >= minChange else { return false }
            let a = min(old, new) + 0.03, b = max(old, new) - 0.03
            guard b > a else { return true }
            let seen = strip(a, b)
            guard seen.area > 0 else { return true }
            if outward { return seen.on < 0.3 * seen.area }
            return !(seen.behind >= 0.3 * seen.area && seen.behind > seen.on)
        }
        let h0 = bottom + 0.1, h1 = top - 0.1
        func clear(_ a: Double, _ b: Double) -> Bool { !others.contains { $0.from < b - 0.02 && $0.to > a + 0.02 } }
        if let left = reveals.left, left.at >= -0.05, left.at < to - minSize,
           allowed(old: from, new: left.at, outward: left.at < from, strip: { ScanMirrors.wall(samples, s0: $0, s1: $1, h0: h0, h1: h1) }),
           clear(left.at, to) {
            from = max(0, left.at)
        }
        if let right = reveals.right, right.at <= side.length + 0.05, right.at > from + minSize,
           allowed(old: to, new: right.at, outward: right.at > to, strip: { ScanMirrors.wall(samples, s0: $0, s1: $1, h0: h0, h1: h1) }),
           clear(from, right.at) {
            to = min(side.length, right.at)
        }
        let s0 = from + 0.1, s1 = to - 0.1
        let flatHead = segment.kind == .window || (reveals.head?.share ?? 0) >= 0.7
        if let head = reveals.head, flatHead, head.at > low + minSize,
           allowed(old: high, new: head.at, outward: head.at > high, strip: { ScanMirrors.wall(samples, s0: s0, s1: s1, h0: $0, h1: $1) }) {
            high = head.at
        }
        if segment.kind == .window, let sill = reveals.sill, sill.at >= 0, sill.at < high - minSize,
           allowed(old: low, new: sill.at, outward: sill.at < low, strip: { ScanMirrors.wall(samples, s0: s0, s1: s1, h0: $0, h1: $1) }) {
            low = sill.at
        }
        let change = max(abs(from - opening.from), abs(to - opening.to), abs(low - bottom), abs(high - top))
        guard change >= minChange, to - from >= minSize, high - low >= minSize else { return nil }
        var fixed = segment
        let forward = (segment.end - segment.start).dot(side.direction) >= 0
        let offStart = side.project(segment.start).offset, offEnd = side.project(segment.end).offset
        fixed.start = side.point(forward ? from : to, offset: offStart)
        fixed.end = side.point(forward ? to : from, offset: offEnd)
        fixed.height = high - low
        // Низ окна, которого скан не знал (nil — «подоконник 0,85»), остаётся неизвестным, пока его не нашли.
        if segment.kind == .window, segment.elevation != nil || low != bottom { fixed.elevation = low }
        return (fixed, change)
    }
}
