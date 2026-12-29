import Foundation

// MARK: - Дом из сканов комнат: комнаты на свои места, этажи друг над другом, контур дома, фасад, окна и крыша.
// Только Foundation — проверяется тестами на Linux (Tests/HouseAssembly). Координаты — метры плана (x вправо, y вниз).
// «Дом» — общая система координат всех комнат: поза комнаты (`PlanPlacement`) переводит её собственный план в дом,
// и её же приложение пишет в `FloorPlan.placement` (тогда `ApartmentLayout` показывает весь дом одним планом).

enum HouseAssembly {
    /// Толщины стен и что считать одним сканом.
    struct Options: Codable, Equatable {
        /// Перегородка между комнатами, м: зазор между гранями соседних комнат.
        var partition = 0.12
        /// Наружная стена с утеплением и отделкой, м.
        var exterior = 0.4
        /// Цоколь: пол первого этажа выше земли, м.
        var plinth = 0.45
        /// Комнаты одного скана (одна сессия) двигаются вместе — их взаимное положение уже верное.
        var keepScanGroups = true
    }

    /// Толщина перекрытия между этажами, м (как в `HouseStack`).
    static let slab = 0.3

    /// Комната в сборке: её план (свои координаты), этаж, скан и поза в доме.
    struct Room: Identifiable {
        let id: UUID
        var name: String
        var plan: FloorPlan
        var level: Int
        /// Скан, в котором комната снята вместе с другими (их `placement` — в общих координатах скана).
        var group: UUID?
        var pose: PlanPlacement

        init(plan: FloorPlan, level: Int? = nil, group: UUID? = nil, pose: PlanPlacement? = nil) {
            id = plan.id
            name = plan.name
            self.plan = plan
            self.level = level ?? plan.level ?? 0
            self.group = group
            self.pose = pose ?? plan.placement ?? .identity
        }

        /// Контур пола в доме.
        var outline: [PlanPoint] { plan.outline.map(pose.apply) }
        var area: Double { plan.area }
        var center: PlanPoint {
            let o = outline
            guard !o.isEmpty else { return PlanPoint(x: pose.x, y: pose.y) }
            return o.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(o.count))
        }
    }

    /// Комнаты из сохранённых планов: план — в своих координатах, группа — квартира скана, поза — `placement`
    /// (у отдельной комнаты он ведёт в её собственный скан и для дома ничего не значит — тогда поза нулевая).
    /// `ungroup` — уже собранный дом, который собирают заново: его комнаты двигаются по одной, с прежних мест.
    static func rooms(from plans: [FloorPlan], ungroup: UUID? = nil) -> [Room] {
        plans.map { plan in
            let grouped = plan.apartmentID != nil
            return Room(plan: plan, level: plan.level ?? 0, group: plan.apartmentID == ungroup ? nil : plan.apartmentID,
                        pose: grouped ? (plan.placement ?? .identity) : .identity)
        }
    }

    /// Планы с позой, этажом и общей квартирой — так их сохраняет приложение.
    static func plans(_ rooms: [Room], apartmentID: UUID, name: String) -> [FloorPlan] {
        rooms.map { room in
            var plan = room.plan
            plan.placement = room.pose
            plan.level = room.level == 0 ? nil : room.level
            plan.apartmentID = apartmentID
            plan.apartmentName = name
            return plan
        }
    }

    /// Ещё не собранные комнаты — рядами, как снятые по одной (на каждом этаже своё «поле»), чтобы их было видно.
    /// Комнаты одного скана (`group`) идут блоком — их взаимное положение верное.
    static func spread(_ rooms: [Room], rowWidth: Double = 16, gap: Double = 1.0) -> [Room] {
        var result = rooms
        for level in Array(Set(rooms.map(\.level))).sorted() {
            var blocks: [[Int]] = []
            var byGroup: [UUID: Int] = [:]
            for i in result.indices where result[i].level == level {
                if let g = result[i].group, let at = byGroup[g] { blocks[at].append(i); continue }
                if let g = result[i].group { byGroup[g] = blocks.count }
                blocks.append([i])
            }
            var x = 0.0, y = 0.0, rowHeight = 0.0
            for block in blocks {
                let b = box(block.flatMap { result[$0].outline })
                let w = b.maxX - b.minX, h = b.maxY - b.minY
                if x > 0, x + w > rowWidth { x = 0; y += rowHeight + gap; rowHeight = 0 }
                for i in block {
                    result[i].pose.x += x - b.minX
                    result[i].pose.y += y - b.minY
                }
                x += w + gap
                rowHeight = max(rowHeight, h)
            }
        }
        return result
    }

    // MARK: Поза: сложение и обратная

    static func compose(_ a: PlanPlacement, _ b: PlanPlacement) -> PlanPlacement {
        let t = rotate(PlanPoint(x: b.x, y: b.y), a.rotation)
        return PlanPlacement(x: t.x + a.x, y: t.y + a.y, rotation: normalized(a.rotation + b.rotation))
    }

    static func inverse(_ p: PlanPlacement) -> PlanPlacement {
        let t = rotate(PlanPoint(x: -p.x, y: -p.y), -p.rotation)
        return PlanPlacement(x: t.x, y: t.y, rotation: normalized(-p.rotation))
    }

    static func rotate(_ v: PlanPoint, _ angle: Double) -> PlanPoint {
        let c = cos(angle), s = sin(angle)
        return PlanPoint(x: v.x * c - v.y * s, y: v.x * s + v.y * c)
    }

    /// Угол в (−π, π].
    static func normalized(_ angle: Double) -> Double {
        var a = remainder(angle, 2 * .pi)
        if a <= -.pi { a += 2 * .pi }
        return a
    }

    /// Повернуть позу вокруг точки дома.
    static func turned(_ pose: PlanPlacement, by angle: Double, around pivot: PlanPoint) -> PlanPlacement {
        let t = rotate(PlanPoint(x: pose.x, y: pose.y) - pivot, angle) + pivot
        return PlanPlacement(x: t.x, y: t.y, rotation: normalized(pose.rotation + angle))
    }

    // MARK: Рёбра комнат

    /// Отрезок стены или проёма с нормалью внутрь комнаты.
    struct Edge {
        var a: PlanPoint
        var b: PlanPoint
        var kind: PlanSegment.Kind
        var inward: PlanPoint
        var room: Int
        var length: Double { a.distance(to: b) }
        var mid: PlanPoint { (a + b) * 0.5 }
        var dir: PlanPoint { let l = max(1e-9, length); return (b - a) * (1 / l) }
        var isPassage: Bool { kind == .door || kind == .opening }

        func moved(_ pose: PlanPlacement) -> Edge {
            Edge(a: pose.apply(a), b: pose.apply(b), kind: kind, inward: HouseAssembly.rotate(inward, pose.rotation), room: room)
        }
    }

    /// Рёбра плана в его координатах: внутрь — сторона, где пол комнаты.
    static func edges(of plan: FloorPlan, room: Int) -> [Edge] {
        let outline = plan.outline
        return plan.segments.compactMap { s in
            let v = s.end - s.start, l = v.length
            guard l > 0.05 else { return nil }
            let n = PlanPoint(x: -v.y / l, y: v.x / l)
            let m = (s.start + s.end) * 0.5
            let probe = 0.08
            let inside = PlanMath.contains(outline, m + n * probe)
            let other = PlanMath.contains(outline, m - n * probe)
            let inward = inside || !other ? n : n * -1
            return Edge(a: s.start, b: s.end, kind: s.kind, inward: inward, room: room)
        }
    }

    typealias Box = (minX: Double, minY: Double, maxX: Double, maxY: Double)

    static func box(_ points: [PlanPoint], pad: Double = 0) -> Box {
        guard let f = points.first else { return (0, 0, 0, 0) }
        var b = (minX: f.x, minY: f.y, maxX: f.x, maxY: f.y)
        for p in points { b = (min(b.minX, p.x), min(b.minY, p.y), max(b.maxX, p.x), max(b.maxY, p.y)) }
        return (b.minX - pad, b.minY - pad, b.maxX + pad, b.maxY + pad)
    }

    static func intersects(_ a: Box, _ b: Box) -> Bool { a.minX <= b.maxX && b.minX <= a.maxX && a.minY <= b.maxY && b.minY <= a.maxY }

    // MARK: Стыки: общая стена, двери на обеих сторонах, окно в соседа

    struct Contact {
        /// Общая стена, м.
        var shared = 0.0
        /// Двери, совпавшие с дверью соседа (проход есть с обеих сторон).
        var doors = 0
        /// Дверь упирается в глухую стену соседа.
        var blindDoors = 0
        /// Окно смотрит в соседнюю комнату, м.
        var windows = 0.0
        /// Стены на одной линии со стенами соседей (общий фасад, общая ось коридора) — признак верного места.
        var aligned = 0
        /// Середины совпавших дверей (для подсветки).
        var doorPoints: [PlanPoint] = []
        /// Общие участки стен (для подсветки).
        var spans: [(PlanPoint, PlanPoint)] = []
    }

    /// Как рёбра `mine` (уже в доме) прилегают к рёбрам `others`: через перегородку `gap`.
    static func contact(_ mine: [Edge], _ others: [Edge], gap: Double, tolerance: Double = 0.07, keepSpans: Bool = false) -> Contact {
        var c = Contact()
        let passages = others.filter(\.isPassage)
        for g in mine {
            let gl = g.length
            if g.kind == .wall, gl > 0.5, others.contains(where: { h in
                h.kind == .wall && h.length > 0.5 && g.inward.dot(h.inward) > 0.995 && abs((g.mid - h.a).dot(h.inward)) < 0.03
                    && (g.a.distance(to: h.a) > 0.05 || g.b.distance(to: h.b) > 0.05)
            }) { c.aligned += 1 }
            for h in others {
                // Параллельны, смотрят друг на друга, между ними — перегородка.
                guard abs(g.dir.cross(h.dir)) < 0.06, g.inward.dot(h.inward) < -0.95 else { continue }
                let distance = (g.mid - h.a).dot(h.inward * -1)
                guard abs(distance - gap) < tolerance else { continue }
                let u = h.dir
                let h0 = 0.0, h1 = h.length
                let g0 = (g.a - h.a).dot(u), g1 = (g.b - h.a).dot(u)
                let lo = max(h0, min(g0, g1)), hi = min(h1, max(g0, g1))
                let overlap = hi - lo
                guard overlap > 0.05 else { continue }
                switch (g.kind, h.kind) {
                case (.wall, .wall):
                    c.shared += overlap
                    if keepSpans { c.spans.append((h.a + u * lo, h.a + u * hi)) }
                case (.window, _), (_, .window):
                    c.windows += overlap
                default:
                    break
                }
            }
            // Дверь: напротив — дверь соседа (совпала) или его глухая стена.
            if g.isPassage {
                let facing = others.contains { h in
                    h.kind == .wall && abs(g.dir.cross(h.dir)) < 0.06 && g.inward.dot(h.inward) < -0.95
                        && abs((g.mid - h.a).dot(h.inward * -1) - gap) < tolerance
                        && (g.mid - h.a).dot(h.dir) > 0.05 && (g.mid - h.a).dot(h.dir) < h.length - 0.05
                }
                let target = g.mid
                if let pair = passages.first(where: { h in
                    let expected = h.mid + h.inward * (-gap)
                    return expected.distance(to: target) < max(0.25, 0.3 * gl) && sameWidth(h.length, gl) && g.inward.dot(h.inward) < -0.9
                }) {
                    c.doors += 1
                    c.doorPoints.append((pair.mid + target) * 0.5)
                } else if facing {
                    c.blindDoors += 1
                }
            }
        }
        // Двери соседа, упёршиеся в наши глухие стены.
        for h in passages {
            let matched = mine.contains { g in
                g.isPassage && (h.mid + h.inward * (-gap)).distance(to: g.mid) < max(0.25, 0.3 * h.length) && sameWidth(h.length, g.length)
                    && g.inward.dot(h.inward) < -0.9
            }
            guard !matched else { continue }
            let blind = mine.contains { g in
                g.kind == .wall && abs(g.dir.cross(h.dir)) < 0.06 && g.inward.dot(h.inward) < -0.95
                    && abs((h.mid - g.a).dot(g.inward * -1) - gap) < tolerance
                    && (h.mid - g.a).dot(g.dir) > 0.05 && (h.mid - g.a).dot(g.dir) < g.length - 0.05
            }
            if blind { c.blindDoors += 1 }
        }
        return c
    }

    /// Одна и та же дверь, снятая с двух сторон: ширина сходится до 6 см (у широкого проёма — до 8 %).
    static func sameWidth(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= max(0.065, 0.08 * max(a, b)) }

    /// Площадь пересечения комнат (по сетке 0,2 м), м². С `limit` — считает до него (сначала грубо, по сетке 0,5 м):
    /// для отказа хватает «больше limit».
    static func overlap(_ outlines: [[PlanPoint]], with others: [[PlanPoint]], step: Double = 0.2, limit: Double = .infinity) -> Double {
        // Соседи через перегородку не пересекаются и габаритами (с запасом 5 см) — считаем только настоящие наложения.
        let otherBoxes = others.map { box($0, pad: -0.05) }
        func count(_ step: Double, stopAt: Int) -> Int {
            var hits = 0
            for outline in outlines where outline.count >= 3 {
                let b = box(outline)
                let near = others.indices.filter { intersects(otherBoxes[$0], box(outline, pad: -0.05)) }
                guard !near.isEmpty else { continue }
                var y = b.minY + step / 2
                while y < b.maxY {
                    var x = b.minX + step / 2
                    while x < b.maxX {
                        let p = PlanPoint(x: x, y: y)
                        if near.contains(where: { PlanMath.contains(others[$0], p) }), PlanMath.contains(outline, p) {
                            hits += 1
                            if hits > stopAt { return hits }
                        }
                        x += step
                    }
                    y += step
                }
            }
            return hits
        }
        if limit.isFinite {
            let coarse = 0.5
            let rough = count(coarse, stopAt: Int((limit * 2 / (coarse * coarse)).rounded(.up)))
            if Double(rough) * coarse * coarse > limit * 2 { return Double(rough) * coarse * coarse }
        }
        let stop = limit.isFinite ? Int((limit / (step * step)).rounded(.up)) : Int.max
        return Double(count(step, stopAt: stop)) * step * step
    }

    // MARK: Автосборка

    /// Итог сборки: позы комнат и что не встало.
    struct Assembly {
        var rooms: [Room]
        /// Комнаты без стыка с остальными — отложены справа, их ставят пальцем.
        var loose: Set<UUID> = []
        /// Совпавшие двери на всех этажах.
        var doors = 0
        /// Общие стены, м.
        var shared = 0.0
    }

    /// Блок: комнаты, которые двигаются вместе (одна или комнаты одного скана), и их позы относительно блока.
    private struct Unit {
        var members: [Int]
        var relative: [PlanPlacement]
        var area: Double
    }

    private struct Candidate {
        var unit: Int
        var pose: PlanPlacement
        var score: Double
        var doors: Int
        var shared: Double
    }

    /// Собрать дом: на каждом этаже комнаты встают к соседям по общим стенам и дверям, этажи — друг над другом.
    static func assemble(_ input: [Room], options: Options = Options()) -> Assembly {
        var rooms = input
        var loose = Set<UUID>()
        var doors = 0, shared = 0.0
        let levels = Array(Set(rooms.map(\.level))).sorted()
        for level in levels {
            let indices = rooms.indices.filter { rooms[$0].level == level }
            let result = assembleLevel(rooms, indices: indices, options: options)
            for (index, pose) in result.poses { rooms[index].pose = pose }
            loose.formUnion(result.loose.map { rooms[$0].id })
            doors += result.doors
            shared += result.shared
        }
        // Этажи над нижним — по контуру нижнего.
        if let base = levels.first {
            for level in levels.dropFirst() {
                let below = levels.last { $0 < level } ?? base
                let fit = stackFloor(rooms, level: level, onto: below, options: options)
                for index in rooms.indices where rooms[index].level == level { rooms[index].pose = compose(fit, rooms[index].pose) }
            }
        }
        return Assembly(rooms: rooms, loose: loose, doors: doors, shared: shared)
    }

    private static func units(_ rooms: [Room], indices: [Int], options: Options) -> [Unit] {
        var result: [Unit] = []
        var grouped: [UUID: Int] = [:]
        for index in indices {
            let room = rooms[index]
            if options.keepScanGroups, let group = room.group, let at = grouped[group] {
                result[at].members.append(index)
                result[at].relative.append(room.pose)
                result[at].area += room.area
            } else {
                let relative = options.keepScanGroups && room.group != nil ? room.pose : .identity
                if options.keepScanGroups, let group = room.group { grouped[group] = result.count }
                result.append(Unit(members: [index], relative: [relative], area: room.area))
            }
        }
        return result
    }

    /// Самое длинное направление стен блока в доме (для прямых углов).
    private static func dominantAngle(_ edges: [Edge]) -> Double {
        guard let longest = edges.filter({ $0.kind == .wall }).max(by: { $0.length < $1.length }) else { return 0 }
        return atan2(longest.dir.y, longest.dir.x)
    }

    /// Частичная сборка этажа: где стоят блоки и сколько набрано очков.
    private struct Partial {
        var placed: Set<Int> = []
        var poses: [Int: PlanPlacement] = [:]
        var edges: [Edge] = []
        var boxes: [Box] = []
        var outlines: [[PlanPoint]] = []
        /// Двери без пары (индексы в `edges`).
        var open: [Int] = []
        var score = 0.0
        var doors = 0
        var shared = 0.0
    }

    /// Этаж: от узла (комнаты с самым большим числом дверей) к соседям — сначала жадно по лучшему стыку; если двери
    /// остались без пары, перебор как в пазле. Жадный выбор ошибается, когда двери одинаковые: комната встаёт к чужой
    /// двери, а её место потом нужно другой.
    private static func assembleLevel(_ rooms: [Room], indices: [Int], options: Options)
        -> (poses: [Int: PlanPlacement], loose: [Int], doors: Int, shared: Double) {
        let list = units(rooms, indices: indices, options: options)
        guard !list.isEmpty else { return ([:], [], 0, 0) }
        let local = rooms.indices.map { edges(of: rooms[$0].plan, room: $0) }
        // Рёбра и контуры блока в его координатах.
        let unitEdges: [[Edge]] = list.map { unit in
            zip(unit.members, unit.relative).flatMap { member, rel in local[member].map { $0.moved(rel) } }
        }
        let unitOutlines: [[[PlanPoint]]] = list.map { unit in
            zip(unit.members, unit.relative).map { member, rel in rooms[member].plan.outline.map(rel.apply) }
        }
        let unitAxes = unitEdges.map(dominantAngle)

        func placing(_ state: Partial, _ u: Int, _ pose: PlanPlacement) -> Partial {
            var next = state
            next.placed.insert(u)
            next.poses[u] = pose
            let moved = unitEdges[u].map { $0.moved(pose) }
            let base = next.edges.count
            next.edges += moved
            for (k, g) in moved.enumerated() where g.isPassage {
                let expected = g.mid + g.inward * (-options.partition)
                if let at = next.open.firstIndex(where: { i in
                    let h = next.edges[i]
                    return h.room != g.room && h.inward.dot(g.inward) < -0.9 && h.mid.distance(to: expected) < max(0.25, 0.3 * g.length)
                }) {
                    next.open.remove(at: at)
                } else {
                    next.open.append(base + k)
                }
            }
            next.boxes += moved.map { box([$0.a, $0.b]) }
            next.outlines += unitOutlines[u].map { $0.map(pose.apply) }
            return next
        }

        // Первым — самый большой блок; если комнаты уже собирали (поза не нулевая), он остаётся на месте.
        let anchor = list.indices.max { list[$0].area < list[$1].area } ?? 0
        func origin(_ u: Int) -> Partial {
            let pose: PlanPlacement = list[u].members.count == 1 && list[u].relative[0] == .identity
                ? rooms[list[u].members[0]].pose
                : PlanPlacement(x: 0, y: 0, rotation: -unitAxes[u])
            return placing(Partial(), u, pose)
        }
        let start = origin(anchor)
        let axis = dominantAngle(start.edges)

        func evaluate(_ state: Partial, _ u: Int, _ pose: PlanPlacement, full: Bool) -> Candidate? {
            let moved = unitEdges[u].map { $0.moved(pose) }
            let b = box(moved.flatMap { [$0.a, $0.b] }, pad: options.partition + 0.2)
            var near: [Edge] = []
            for i in state.edges.indices where intersects(b, state.boxes[i]) { near.append(state.edges[i]) }
            let c = contact(moved, near, gap: options.partition)
            var score = c.shared + 2.5 * Double(c.doors) - 2.0 * Double(c.blindDoors) - 3 * c.windows + 0.3 * Double(c.aligned)
            if full {
                let area = overlap(unitOutlines[u].map { $0.map(pose.apply) }, with: state.outlines, limit: 0.5)
                if area > 0.5 { return nil }
                score -= 8 * area
            }
            return Candidate(unit: u, pose: pose, score: score, doors: c.doors, shared: c.shared)
        }

        /// Позы блока, при которых его ребро `e` встаёт напротив ребра `f` (дома) через перегородку: вдоль — по середине,
        /// по началу или по концу.
        func alignedPoses(_ e: Edge, _ f: Edge, unit: Int, alignments: [Int]) -> [PlanPlacement] {
            let target = f.inward * -1
            var angle = atan2(target.y, target.x) - atan2(e.inward.y, e.inward.x)
            // Прямые углы: блок встаёт по осям дома, если почти по ним.
            let delta = remainder(angle + unitAxes[unit] - axis, .pi / 2)
            if abs(delta) < 6 * .pi / 180 { angle -= delta }
            angle = normalized(angle)
            let ra = rotate(e.a, angle), rb = rotate(e.b, angle), rm = rotate(e.mid, angle)
            let dir = f.dir
            let face = f.a + target * options.partition
            let perp = (face - rm).dot(target)
            let ga = (ra - f.a).dot(dir), gb = (rb - f.a).dot(dir)
            return alignments.map { mode in
                let along: Double
                switch mode {
                case 0: along = f.length / 2 - (ga + gb) / 2
                case 1: along = -min(ga, gb)
                default: along = f.length - max(ga, gb)
                }
                let t = target * perp + dir * along
                return PlanPlacement(x: t.x, y: t.y, rotation: angle)
            }
        }

        /// Лучшие стыки для частичной сборки: сначала по дверям, если их нет — по стенам.
        func candidates(_ state: Partial, walls: Bool = true) -> [Candidate] {
            for phase in 0..<(walls ? 2 : 1) {
                var pool: [Candidate] = []
                let theirs = state.edges.filter { phase == 0 ? $0.isPassage : ($0.kind == .wall && $0.length > 0.6) }
                for u in list.indices where !state.placed.contains(u) {
                    var seen = Set<String>()
                    var found: [Candidate] = []
                    let mine = unitEdges[u].filter { phase == 0 ? $0.isPassage : ($0.kind == .wall && $0.length > 0.6) }
                    for e in mine {
                        for f in theirs {
                            if phase == 0, !sameWidth(e.length, f.length) { continue }
                            for pose in alignedPoses(e, f, unit: u, alignments: phase == 0 ? [0] : [0, 1, 2]) {
                                let key = "\(Int((pose.x * 50).rounded())):\(Int((pose.y * 50).rounded())):\(Int((pose.rotation * 500).rounded()))"
                                guard seen.insert(key).inserted, let c = evaluate(state, u, pose, full: false) else { continue }
                                if phase == 0 && c.doors == 0 { continue }
                                found.append(c)
                            }
                        }
                    }
                    found.sort { $0.score > $1.score }
                    for c in found.prefix(6) { if let full = evaluate(state, u, c.pose, full: true) { pool.append(full) } }
                }
                pool = pool.filter { $0.score > (phase == 0 ? 0.5 : 0.8) }
                if !pool.isEmpty { return pool.sorted { $0.score > $1.score } }
            }
            return []
        }

        func commit(_ state: Partial, _ c: Candidate) -> Partial {
            var child = placing(state, c.unit, c.pose)
            child.score += c.score
            child.doors += c.doors
            child.shared += c.shared
            return child
        }
        func finalScore(_ state: Partial) -> Double { state.score - 6 * Double(list.count - state.placed.count) }
        /// Жадно до конца; `walls: false` — только по дверям (в переборе: стыки по стенам дороги и одинаковы для всех веток).
        func greedy(_ state: Partial, walls: Bool = true) -> Partial {
            var s = state
            while s.placed.count < list.count, let c = candidates(s, walls: walls).first { s = commit(s, c) }
            return s
        }
        // Начинаем с узла — комнаты с самым большим числом дверей (при равенстве — с самой большой).
        let doorCount = unitEdges.map { $0.filter(\.isPassage).count }
        let order = list.indices.sorted { (doorCount[$0], list[$0].area) > (doorCount[$1], list[$1].area) }

        // Как пазл: незакрытая дверь собранного должна вести в комнату. Перебор с отсечением: берём дверь, к которой
        // подходит меньше всего комнат, пробуем каждую; дверь без пары — наружу (штраф). Ограничен числом шагов.
        func unmatched(_ state: Partial) -> [Int] { state.open }
        func complete(_ state: Partial) -> Double { finalScore(state) - 1.0 * Double(unmatched(state).count) }
        // Сверху: каждая оставшаяся комната прилегает всеми стенами без окон и закрывает все свои двери.
        var optimistic = [Double](repeating: 0, count: list.count)
        for u in list.indices {
            let windows = unitEdges[u].filter { $0.kind == .window }
            let walls = unitEdges[u].filter { w in
                w.kind == .wall && !windows.contains { abs($0.dir.cross(w.dir)) < 0.05 && PlanMath.distance($0.mid, toSegment: w.a, w.b) < 0.05 }
            }
            // Стены соседи закрывают не все (часть — наружные): 0,6 — с запасом против настоящих домов.
            optimistic[u] = 0.6 * walls.reduce(0) { $0 + $1.length } + 2.5 * Double(doorCount[u]) + 0.3 * Double(walls.count)
        }
        let hub = order.first ?? anchor
        let first = greedy(origin(hub), walls: false)
        var record = (state: first, value: complete(first))
        var solved = first.placed.count == list.count && unmatched(first).isEmpty
        var steps = 0
        // Шагов на перебор; найдя дом, где все двери с парами, ищем ещё немного — вдруг стены сходятся лучше.
        var budget = list.count > 14 ? 1200 : 2000
        func search(_ state: Partial, skipped: Set<Int>) {
            steps += 1
            guard steps < budget else { return }
            let remaining = list.indices.filter { !state.placed.contains($0) }
            let bound = state.score + remaining.reduce(0) { $0 + optimistic[$1] }
            guard bound > record.value + 1e-6 else { return }
            let open = unmatched(state).filter { !skipped.contains($0) }
            if remaining.isEmpty || open.isEmpty {
                let done = greedy(state, walls: false)
                let value = complete(done)
                if value > record.value + 1e-6 { record = (done, value)}
                // Все комнаты на местах, все двери с парами — это и есть дом.
                if !solved, done.placed.count == list.count, unmatched(done).count <= skipped.count {
                    solved = true
                    budget = min(budget, steps + 800)
                }
                return
            }
            // Самая «тесная» дверь: к ней подходит меньше всего комнат.
            var tightest: (door: Int, options: [Candidate])?
            for i in open {
                let f = state.edges[i]
                var options: [Candidate] = []
                for u in remaining {
                    for e in unitEdges[u] where e.isPassage && sameWidth(e.length, f.length) {
                        for pose in alignedPoses(e, f, unit: u, alignments: [0]) {
                            guard let cheap = evaluate(state, u, pose, full: false), cheap.doors > 0, cheap.score > 0.5,
                                  let c = evaluate(state, u, pose, full: true) else { continue }
                            options.append(c)
                        }
                    }
                }
                if tightest == nil || options.count < tightest!.options.count { tightest = (i, options) }
                if options.count <= 1 { break }
            }
            guard let tightest else { return }
            for c in tightest.options.sorted(by: { $0.score > $1.score }) { search(commit(state, c), skipped: skipped) }
            // Дверь наружу (вход, балкон) — без пары.
            if tightest.options.isEmpty || skipped.count < 1 { search(state, skipped: skipped.union([tightest.door])) }
        }
        if !solved { search(origin(hub), skipped: []) }
        // Комнаты без дверей к остальным — по стенам, один раз для лучшей сборки.
        var best = greedy(record.state)

        // Без стыка — справа от собранного, в ряд: их ставят пальцем.
        var loose: [Int] = []
        for u in list.indices where !best.placed.contains(u) {
            let b = box(best.outlines.flatMap { $0 })
            let own = box(unitOutlines[u].flatMap { $0 })
            best = placing(best, u, PlanPlacement(x: b.maxX + 1.0 - own.minX, y: b.minY - own.minY, rotation: 0))
            loose += list[u].members
        }
        var poses: [Int: PlanPlacement] = [:]
        for (u, pose) in best.poses {
            for (member, rel) in zip(list[u].members, list[u].relative) { poses[member] = compose(pose, rel) }
        }
        return (poses, loose, best.doors, best.shared)
    }

    // MARK: Этажи

    /// Этаж: уровень, отметка пола от пола первого этажа и высота потолка.
    struct Floor: Equatable {
        let level: Int
        let elevation: Double
        let height: Double
    }

    static func floors(_ rooms: [Room]) -> [Floor] {
        var result: [Floor] = []
        var elevation = 0.0
        for level in Array(Set(rooms.map(\.level))).sorted() {
            let height = max(2.2, min(8, rooms.filter { $0.level == level }.map(\.plan.ceilingHeight).max() ?? 2.7))
            result.append(Floor(level: level, elevation: elevation, height: height))
            elevation += height + slab
        }
        return result
    }

    /// Мокрые комнаты: над ними обычно такие же (стояки).
    static func isWet(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["сануз", "ванн", "туалет", "душ", "wc", "bath", "toilet", "shower", "постироч", "laundry"].contains { n.contains($0) }
    }

    /// Лестница: на обоих этажах она на одном месте.
    static func isStairs(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["лестни", "stair", "escalera", "楼梯"].contains { n.contains($0) }
    }

    /// Поза, которая ставит этаж `level` на этаж `below`: контур над контуром, стены над стенами, лестница над лестницей, санузлы над
    /// санузлами.
    static func stackFloor(_ rooms: [Room], level: Int, onto below: Int, options: Options) -> PlanPlacement {
        let upper = rooms.filter { $0.level == level }
        let lower = rooms.filter { $0.level == below }
        guard !upper.isEmpty, !lower.isEmpty else { return .identity }
        let upperShape = footprint(upper, options: options)
        let lowerShape = footprint(lower, options: options)
        guard upperShape.count >= 3, lowerShape.count >= 3 else { return .identity }
        let upperWet = upper.filter { isWet($0.name) }.map(\.outline)
        let lowerWet = lower.filter { isWet($0.name) }.map(\.outline)
        let wetArea = upper.filter { isWet($0.name) }.reduce(0) { $0 + $1.area }
        let upperStairs = upper.filter { isStairs($0.name) }.map(\.outline)
        let lowerStairs = lower.filter { isStairs($0.name) }.map(\.outline)
        let stairsArea = min(upper.filter { isStairs($0.name) }.reduce(0) { $0 + $1.area }, lower.filter { isStairs($0.name) }.reduce(0) { $0 + $1.area })
        let perimeter = upperShape.indices.reduce(0) { $0 + upperShape[$1].distance(to: upperShape[($1 + 1) % upperShape.count]) }
        let samples = samplePoints(upperShape, step: 0.25)
        let lowerBox = box(lowerShape)
        let anchors = corners(upperShape)
        let targets = corners(lowerShape)
        let center = upperShape.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(upperShape.count))
        var best: (pose: PlanPlacement, score: Double) = (.identity, -.infinity)
        for quarter in 0..<4 {
            let angle = Double(quarter) * .pi / 2
            let turn = PlanPlacement(x: 0, y: 0, rotation: angle)
            let turnedAnchors = anchors.map(turn.apply)
            for a in turnedAnchors {
                for t in targets {
                    let shift = t - a
                    let pose = PlanPlacement(x: shift.x, y: shift.y, rotation: angle)
                    // Быстрая отсечка: центр верхнего этажа над нижним.
                    let c = pose.apply(center)
                    guard c.x > lowerBox.minX - 1, c.x < lowerBox.maxX + 1, c.y > lowerBox.minY - 1, c.y < lowerBox.maxY + 1 else { continue }
                    let inside = samples.filter { PlanMath.contains(lowerShape, pose.apply($0)) }.count
                    let share = samples.isEmpty ? 0 : Double(inside) / Double(samples.count)
                    let moved = upperShape.map(pose.apply)
                    let edges = coincident(moved, lowerShape)
                    // Главное — этаж над этажом; затем стены над стенами; санузлы над санузлами — при равенстве.
                    var score = share * 10 + 3 * edges / max(1, perimeter) - (quarter == 0 ? 0 : 0.01)
                    if share > 0.6, !upperWet.isEmpty, !lowerWet.isEmpty {
                        score += 1.5 * min(1, overlap(upperWet.map { $0.map(pose.apply) }, with: lowerWet, step: 0.25) / max(0.5, wetArea))
                    }
                    if share > 0.4, !upperStairs.isEmpty, !lowerStairs.isEmpty {
                        score += 3 * min(1, overlap(upperStairs.map { $0.map(pose.apply) }, with: lowerStairs, step: 0.25) / max(0.5, stairsArea))
                    }
                    if score > best.score + 1e-9 { best = (pose, score) }
                }
            }
        }
        return best.pose
    }

    /// Точки сетки внутри многоугольника.
    static func samplePoints(_ polygon: [PlanPoint], step: Double) -> [PlanPoint] {
        let b = box(polygon)
        var points: [PlanPoint] = []
        var y = b.minY + step / 2
        while y < b.maxY {
            var x = b.minX + step / 2
            while x < b.maxX {
                let p = PlanPoint(x: x, y: y)
                if PlanMath.contains(polygon, p) { points.append(p) }
                x += step
            }
            y += step
        }
        return points
    }

    /// Вершины для совмещения: сам контур, если он простой, иначе углы габарита.
    private static func corners(_ polygon: [PlanPoint]) -> [PlanPoint] {
        if polygon.count <= 16 { return polygon }
        let b = box(polygon)
        return [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
    }

    /// Сколько метров сторон `a` лежит на сторонах `b` (±5 см).
    static func coincident(_ a: [PlanPoint], _ b: [PlanPoint], tolerance: Double = 0.05) -> Double {
        var total = 0.0
        for i in a.indices {
            let p = a[i], q = a[(i + 1) % a.count]
            let l = p.distance(to: q)
            guard l > 0.05 else { continue }
            let u = (q - p) * (1 / l)
            for j in b.indices {
                let r = b[j], s = b[(j + 1) % b.count]
                let m = r.distance(to: s)
                guard m > 0.05 else { continue }
                let v = (s - r) * (1 / m)
                guard abs(u.cross(v)) < 0.02, abs((r - p).cross(u)) < tolerance else { continue }
                let r0 = (r - p).dot(u), s0 = (s - p).dot(u)
                total += max(0, min(l, max(r0, s0)) - max(0, min(r0, s0)))
            }
        }
        return total
    }

    // MARK: Контур дома

    /// Внутренний контур наружных стен: объединение комнат, перегородки и узкие щели закрыты. Комнаты всех этажей
    /// (контур дома — по самому широкому). Стороны — точно по стенам комнат.
    static func footprint(_ rooms: [Room], options: Options = Options()) -> [PlanPoint] {
        let outlines = rooms.map(\.outline).filter { $0.count >= 3 }
        guard !outlines.isEmpty else { return [] }
        let all = outlines.flatMap { $0 }
        let b0 = box(all)
        var r = 0.05
        while ((b0.maxX - b0.minX) / r + 20) * ((b0.maxY - b0.minY) / r + 20) > 1_600_000 { r *= 1.5 }
        let margin = 10.0 * r
        let originX = b0.minX - margin, originY = b0.minY - margin
        let w = Int(((b0.maxX - b0.minX + 2 * margin) / r).rounded(.up))
        let h = Int(((b0.maxY - b0.minY + 2 * margin) / r).rounded(.up))
        guard w > 2, h > 2 else { return [] }
        var grid = [Bool](repeating: false, count: w * h)
        // Заливка комнат по строкам.
        for outline in outlines {
            let n = outline.count
            for j in 0..<h {
                let y = originY + (Double(j) + 0.5) * r
                var xs: [Double] = []
                for i in 0..<n {
                    let a = outline[i], c = outline[(i + 1) % n]
                    if (a.y > y) != (c.y > y) { xs.append(a.x + (y - a.y) * (c.x - a.x) / (c.y - a.y)) }
                }
                xs.sort()
                var k = 0
                while k + 1 < xs.count {
                    let i0 = max(0, Int(((xs[k] - originX) / r - 0.5).rounded(.up)))
                    let i1 = min(w - 1, Int(((xs[k + 1] - originX) / r - 0.5).rounded(.down)))
                    if i0 <= i1 { for i in i0...i1 { grid[j * w + i] = true } }
                    k += 2
                }
            }
        }
        // Закрытие (расширить и сузить): щели перегородок и стыки с наружной стеной.
        let k = max(1, Int(((options.partition + 0.08) / 2 / r).rounded(.up)))
        grid = morph(grid, w: w, h: h, radius: k, grow: true)
        grid = morph(grid, w: w, h: h, radius: k, grow: false)
        // Дыры внутри (неотснятая лестница, шахта) — тоже дом.
        var outside = [Bool](repeating: false, count: w * h)
        var stack: [Int] = []
        for i in 0..<w { stack.append(i); stack.append((h - 1) * w + i) }
        for j in 0..<h { stack.append(j * w); stack.append(j * w + w - 1) }
        while let cell = stack.popLast() {
            guard !outside[cell], !grid[cell] else { continue }
            outside[cell] = true
            let i = cell % w, j = cell / w
            if i > 0 { stack.append(cell - 1) }
            if i < w - 1 { stack.append(cell + 1) }
            if j > 0 { stack.append(cell - w) }
            if j < h - 1 { stack.append(cell + w) }
        }
        let filled = outside.map { !$0 }
        guard var loop = traceLoop(filled, w: w, h: h) else { return [] }
        loop = loop.map { PlanPoint(x: originX + $0.x * r, y: originY + $0.y * r) }
        var simple = douglasPeucker(loop, epsilon: 1.5 * r)
        simple = snapToWalls(simple, walls: rooms.flatMap { room in edges(of: room.plan, room: 0).filter { $0.kind != .door && $0.kind != .opening }.map { $0.moved(room.pose) } },
                             tolerance: r + 0.03)
        return cleaned(simple)
    }

    /// Расширение (`grow`) или сужение квадратом (2·radius + 1) клеток: построчно, затем по столбцам.
    private static func morph(_ grid: [Bool], w: Int, h: Int, radius: Int, grow: Bool) -> [Bool] {
        func pass(_ input: [Bool], horizontal: Bool) -> [Bool] {
            var out = input
            let lines = horizontal ? h : w, length = horizontal ? w : h
            var prefix = [Int](repeating: 0, count: length + 1)
            for line in 0..<lines {
                for t in 0..<length {
                    let idx = horizontal ? line * w + t : t * w + line
                    prefix[t + 1] = prefix[t] + (input[idx] ? 1 : 0)
                }
                for t in 0..<length {
                    let lo = max(0, t - radius), hi = min(length - 1, t + radius)
                    let count = prefix[hi + 1] - prefix[lo]
                    let idx = horizontal ? line * w + t : t * w + line
                    // У края сетки сужение не съедает: за краем — как внутри (поля сетки пустые и так).
                    out[idx] = grow ? count > 0 : count == hi - lo + 1
                }
            }
            return out
        }
        return pass(pass(grid, horizontal: true), horizontal: false)
    }

    /// Самый длинный замкнутый обход границы заполненных клеток (вершины — углы клеток, в клетках).
    private static func traceLoop(_ grid: [Bool], w: Int, h: Int) -> [PlanPoint]? {
        func at(_ i: Int, _ j: Int) -> Bool { i >= 0 && j >= 0 && i < w && j < h && grid[j * w + i] }
        // Рёбра границы: заполненная клетка справа по ходу (y вниз — обход по часовой на экране).
        var next: [Int: [Int]] = [:]
        let stride = w + 1
        func key(_ x: Int, _ y: Int) -> Int { y * stride + x }
        for j in 0..<h {
            for i in 0..<w where grid[j * w + i] {
                if !at(i, j - 1) { next[key(i, j), default: []].append(key(i + 1, j)) }
                if !at(i + 1, j) { next[key(i + 1, j), default: []].append(key(i + 1, j + 1)) }
                if !at(i, j + 1) { next[key(i + 1, j + 1), default: []].append(key(i, j + 1)) }
                if !at(i - 1, j) { next[key(i, j + 1), default: []].append(key(i, j)) }
            }
        }
        var best: [PlanPoint]?
        var bestArea = 0.0
        // Старт — крайний верхне‑левый угол (мин. x + y), а не первый ключ словаря: порядок ключей в Swift
        // случаен от запуска к запуску, и с середины стороны упрощение давало лишний угол («контур 7»).
        while let start = next.keys.filter({ !(next[$0]?.isEmpty ?? true) })
            .min(by: { ($0 % stride + $0 / stride, $0) < ($1 % stride + $1 / stride, $1) }) {
            var loop: [PlanPoint] = []
            var current = start
            var previous: (Int, Int)?
            var guardCount = 0
            repeat {
                let x = current % stride, y = current / stride
                loop.append(PlanPoint(x: Double(x), y: Double(y)))
                guard var outs = next[current], !outs.isEmpty else { break }
                var pick = 0
                if outs.count > 1, let previous {
                    // На диагональном стыке — поворот направо (обход не перескакивает к соседней клетке).
                    let dIn = (x - previous.0, y - previous.1)
                    pick = outs.indices.max { a, b in
                        func turn(_ o: Int) -> Int {
                            let d = (o % stride - x, o / stride - y)
                            return dIn.0 * d.1 - dIn.1 * d.0
                        }
                        return turn(outs[a]) < turn(outs[b])
                    } ?? 0
                }
                let target = outs.remove(at: pick)
                next[current] = outs
                previous = (x, y)
                current = target
                guardCount += 1
            } while current != start && guardCount < 4_000_000
            if loop.count >= 4 {
                let area = abs(PlanMath.signedArea2(loop))
                if area > bestArea { bestArea = area; best = loop }
            }
        }
        return best
    }

    /// Упрощение ломаной (замкнутой): точки ближе `epsilon` к прямой убираются.
    static func douglasPeucker(_ loop: [PlanPoint], epsilon: Double) -> [PlanPoint] {
        guard loop.count > 4 else { return loop }
        // Начинаем с самой далёкой от первой точки пары — замкнутый контур режем на две ломаные.
        let far = loop.indices.max { loop[$0].distance(to: loop[0]) < loop[$1].distance(to: loop[0]) } ?? loop.count / 2
        func simplify(_ points: [PlanPoint]) -> [PlanPoint] {
            guard points.count > 2, let a = points.first, let b = points.last else { return points }
            var index = 0, distance = 0.0
            for i in 1..<(points.count - 1) {
                let d = PlanMath.distance(points[i], toSegment: a, b)
                if d > distance { distance = d; index = i }
            }
            if distance <= epsilon { return [a, b] }
            let left = simplify(Array(points[0...index]))
            let right = simplify(Array(points[index...]))
            return Array(left.dropLast()) + right
        }
        let first = simplify(Array(loop[0...far]))
        let second = simplify(Array(loop[far...]) + [loop[0]])
        return Array(first.dropLast()) + Array(second.dropLast())
    }

    /// Стороны контура — точно на линии стен комнат рядом (контур из сетки ошибается на полклетки).
    private static func snapToWalls(_ polygon: [PlanPoint], walls: [Edge], tolerance: Double) -> [PlanPoint] {
        let n = polygon.count
        guard n >= 3 else { return polygon }
        var lines: [(p: PlanPoint, u: PlanPoint)] = []
        for i in 0..<n {
            let a = polygon[i], b = polygon[(i + 1) % n]
            let l = a.distance(to: b)
            var u = l > 1e-9 ? (b - a) * (1 / l) : PlanPoint(x: 1, y: 0)
            var p = a
            var bestOverlap = 0.0
            for wall in walls {
                guard abs(wall.dir.cross(u)) < 0.035 else { continue }
                let m = (a + b) * 0.5
                guard abs((m - wall.a).cross(wall.dir)) < tolerance + 0.02 * l else { continue }
                let w0 = (wall.a - a).dot(u), w1 = (wall.b - a).dot(u)
                let overlap = min(l, max(w0, w1)) - max(0, min(w0, w1))
                if overlap > bestOverlap + 1e-9 {
                    bestOverlap = overlap
                    p = wall.a
                    u = wall.dir.dot(u) >= 0 ? wall.dir : wall.dir * -1
                }
            }
            lines.append((p, u))
        }
        var result: [PlanPoint] = []
        for i in 0..<n {
            let l0 = lines[(i + n - 1) % n], l1 = lines[i]
            let denom = l0.u.cross(l1.u)
            if abs(denom) < 0.05 {
                // Почти параллельны (ступенька): точка на второй линии напротив исходной вершины.
                let q = polygon[i]
                result.append(l1.p + l1.u * (q - l1.p).dot(l1.u))
            } else {
                let t = (l1.p - l0.p).cross(l1.u) / denom
                result.append(l0.p + l0.u * t)
            }
        }
        return result
    }

    /// Без повторов, без вершин на прямой и без крошечных сторон.
    static func cleaned(_ polygon: [PlanPoint]) -> [PlanPoint] {
        var points = polygon
        var changed = true
        while changed && points.count > 3 {
            changed = false
            for i in points.indices {
                let n = points.count
                let a = points[(i + n - 1) % n], b = points[i], c = points[(i + 1) % n]
                let short = a.distance(to: b) < 0.04
                let ab = b - a, bc = c - b
                let straight = ab.length > 1e-9 && bc.length > 1e-9 && abs(ab.cross(bc)) / (ab.length * bc.length) < 0.01 && ab.dot(bc) > 0
                if short || straight {
                    points.remove(at: i)
                    changed = true
                    break
                }
            }
        }
        return points
    }

    /// Контур, сдвинутый наружу на `d` (стороны параллельны, углы — пересечения).
    static func offset(_ polygon: [PlanPoint], by d: Double) -> [PlanPoint] {
        let n = polygon.count
        guard n >= 3 else { return polygon }
        // Экран y вниз: при обходе по часовой (площадь > 0) наружу — (dy, −dx).
        let sign = PlanMath.signedArea2(polygon) > 0 ? 1.0 : -1.0
        func line(_ i: Int) -> (p: PlanPoint, u: PlanPoint) {
            let a = polygon[i], b = polygon[(i + 1) % n]
            let l = max(1e-9, a.distance(to: b))
            let u = (b - a) * (1 / l)
            let out = PlanPoint(x: u.y, y: -u.x) * sign
            return (a + out * d, u)
        }
        return (0..<n).map { i in
            let l0 = line((i + n - 1) % n), l1 = line(i)
            let denom = l0.u.cross(l1.u)
            if abs(denom) < 1e-6 { return l1.p }
            let t = (l1.p - l0.p).cross(l1.u) / denom
            return l0.p + l0.u * t
        }
    }

    // MARK: Ручная привязка (палец двигает комнату)

    struct Snap {
        var pose: PlanPlacement
        /// Комната встала к соседу.
        var snapped = false
        /// Дверь совпала с дверью соседа.
        var door = false
    }

    /// Поза комнаты рядом с соседями: если её стена почти напротив стены соседа — встаёт точно через перегородку,
    /// с прямым углом, а вдоль — по двери, по краю стены или по стене поперёк.
    static func snap(_ room: Room, pose: PlanPlacement, among others: [Room], options: Options = Options(), reach: Double = 0.35) -> Snap {
        let mine = edges(of: room.plan, room: 0)
        let theirs = others.filter { $0.level == room.level && $0.id != room.id }.flatMap { other in
            edges(of: other.plan, room: 1).map { $0.moved(other.pose) }
        }
        guard !theirs.isEmpty else { return Snap(pose: pose) }
        let pivot = room.plan.outline.isEmpty ? PlanPoint(x: 0, y: 0) : room.plan.outline.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(room.plan.outline.count))
        var best: (pose: PlanPlacement, cost: Double, u: PlanPoint)?
        for e in mine where e.kind != .window && e.length > 0.4 {
            let g = e.moved(pose)
            for f in theirs where f.kind != .window && f.length > 0.4 {
                let cross = g.dir.cross(f.dir)
                guard abs(cross) < sin(8 * .pi / 180), g.inward.dot(f.inward) < -0.9 else { continue }
                let gap = (g.mid - f.a).dot(f.inward * -1)
                guard abs(gap - options.partition) < reach else { continue }
                let along = (g.mid - f.a).dot(f.dir)
                let half = g.length / 2
                guard along > -half + 0.2, along < f.length + half - 0.2 else { continue }
                // Довернуть до точного «напротив», затем придвинуть.
                let target = f.inward * -1
                let turn = remainder(atan2(target.y, target.x) - atan2(g.inward.y, g.inward.x), 2 * .pi)
                var p = turned(pose, by: turn, around: pose.apply(pivot))
                let g2 = e.moved(p)
                let shift = target * ((f.a + target * options.partition - g2.mid).dot(target))
                p.x += shift.x; p.y += shift.y
                let cost = shift.length + abs(turn) * 2
                if cost < (best?.cost ?? .infinity) { best = (p, cost, f.dir) }
            }
        }
        guard var snapped = best else { return Snap(pose: pose) }
        // Вдоль стены: дверь к двери, иначе край к краю / к поперечной стене (до 25 см).
        let u = snapped.u
        let moved = mine.map { $0.moved(snapped.pose) }
        var slide: Double?
        var door = false
        var smallest = 0.3
        for g in moved where g.isPassage {
            for f in theirs where f.isPassage && abs(g.dir.cross(f.dir)) < 0.05 && g.inward.dot(f.inward) < -0.9 {
                let expected = f.mid + f.inward * (-options.partition)
                let d = expected - g.mid
                guard abs(d.cross(u)) < 0.08 else { continue }
                let s = d.dot(u)
                if abs(s) < 0.45 && abs(s) < abs(slide ?? .infinity) { slide = s; door = true }
            }
        }
        if !door {
            let myEnds = moved.filter { $0.kind == .wall }.flatMap { [$0.a, $0.b] }
            let ends = theirs.filter { $0.kind == .wall }.flatMap { [$0.a, $0.b] }
            for p in myEnds {
                for q in ends {
                    let d = q - p
                    let s = d.dot(u)
                    // Край к краю (на одной линии) или через перегородку от поперечной стены.
                    for value in [s, s - options.partition, s + options.partition] where abs(value) < smallest {
                        guard abs(d.cross(u)) < 1.5 else { continue }
                        smallest = abs(value)
                        slide = value
                    }
                }
            }
            // Лучший вариант из «край к краю» и «через перегородку» — тот, что ставит больше общей стены.
            if let s = slide {
                var trial = snapped.pose
                trial.x += u.x * s; trial.y += u.y * s
                let before = contact(moved, theirs, gap: options.partition).shared
                let after = contact(mine.map { $0.moved(trial) }, theirs, gap: options.partition).shared
                if after + 0.05 < before { slide = nil }
            }
        }
        if let s = slide {
            snapped.pose.x += u.x * s
            snapped.pose.y += u.y * s
        }
        return Snap(pose: snapped.pose, snapped: true, door: door)
    }

    /// Стыки комнат этажа для подсветки: общие стены и совпавшие двери, пересечения.
    struct Report {
        var spans: [(PlanPoint, PlanPoint)] = []
        var doorPoints: [PlanPoint] = []
        var doors = 0
        var shared = 0.0
        var overlapping: Set<UUID> = []
        /// Комнаты без единого стыка.
        var alone: Set<UUID> = []
    }

    static func report(_ rooms: [Room], level: Int, options: Options = Options()) -> Report {
        var r = Report()
        let floor = rooms.filter { $0.level == level }
        let all = floor.map { room in edges(of: room.plan, room: 0).map { $0.moved(room.pose) } }
        for i in floor.indices {
            var touched = false
            for j in floor.indices where j != i {
                let c = contact(all[i], all[j], gap: options.partition, keepSpans: i < j)
                if c.shared > 0.1 || c.doors > 0 { touched = true }
                guard i < j else { continue }
                r.spans += c.spans
                r.doorPoints += c.doorPoints
                r.doors += c.doors
                r.shared += c.shared
                if overlap([floor[i].outline], with: [floor[j].outline]) > 0.3 {
                    r.overlapping.insert(floor[i].id)
                    r.overlapping.insert(floor[j].id)
                }
            }
            if !touched && floor.count > 1 { r.alone.insert(floor[i].id) }
        }
        return r
    }

    // MARK: Снаружи: фасад, окна, крыша

    enum RoofKind: String, Codable, CaseIterable, Identifiable {
        case gable, hip, flat
        var id: String { rawValue }
        var title: String {
            switch self {
            case .gable: return "Двускатная"
            case .hip: return "Вальмовая"
            case .flat: return "Плоская"
            }
        }
        var defaultPitch: Double {
            switch self {
            case .gable: return 35
            case .hip: return 30
            case .flat: return 3
            }
        }
        var pitchRange: ClosedRange<Double> { self == .flat ? 1...5 : 15...50 }
    }

    enum FacadeMaterial: String, Codable, CaseIterable, Identifiable {
        case plaster, brick, siding, wood
        var id: String { rawValue }
        var title: String {
            switch self {
            case .plaster: return "Штукатурка"
            case .brick: return "Кирпич"
            case .siding: return "Сайдинг"
            case .wood: return "Дерево"
            }
        }
        /// Слово для макета дома (по нему двойник выбирает отделку).
        var word: String {
            switch self {
            case .plaster: return "штукатурка"
            case .brick: return "кирпич"
            case .siding: return "сайдинг"
            case .wood: return "брус"
            }
        }
        var hex: String {
            switch self {
            case .plaster: return "#ECE7DF"
            case .brick: return "#A4553B"
            case .siding: return "#C9D3D8"
            case .wood: return "#B98B5E"
            }
        }
    }

    enum RoofCovering: String, Codable, CaseIterable, Identifiable {
        case metalTile, softTile, seam, profiled
        var id: String { rawValue }
        var title: String {
            switch self {
            case .metalTile: return "Металлочерепица"
            case .softTile: return "Гибкая черепица"
            case .seam: return "Фальцевая кровля"
            case .profiled: return "Профнастил"
            }
        }
        var word: String {
            switch self {
            case .metalTile: return "металлочерепица"
            case .softTile: return "гибкая черепица"
            case .seam: return "фальцевая кровля"
            case .profiled: return "профнастил"
            }
        }
    }

    /// Окно или дверь на наружной стене.
    struct Opening: Equatable {
        /// Сторона наружного контура.
        var wall: Int
        /// Середина вдоль стороны от её начала, м.
        var along: Double
        /// Низ от земли, м.
        var bottom: Double
        var width: Double
        var height: Double
        var isDoor: Bool
        var level: Int
        /// Середина на плане (на фасаде).
        var center: PlanPoint
    }

    struct Roof: Equatable {
        var kind: RoofKind
        var pitch: Double
        /// Свес, м.
        var overhang: Double
        /// Конёк от земли, м (у плоской — верх парапета).
        var ridge: Double
        /// Скаты по уклону со свесами, м².
        var area: Double
        /// Фронтоны (стена выше карниза), м².
        var gables: Double
        /// Вдоль конька и поперёк, м.
        var length: Double
        var span: Double
    }

    struct Exterior {
        /// Внутренние грани наружных стен.
        var inner: [PlanPoint]
        /// Фасад — наружный контур.
        var outer: [PlanPoint]
        var floors: [Floor]
        var openings: [Opening]
        /// Карниз от земли, м.
        var eave: Double
        /// Направление длинной стороны дома, рад.
        var axis: Double
        /// Длина и ширина дома по осям, м.
        var length: Double
        var width: Double

        var footprintArea: Double { abs(PlanMath.signedArea2(outer)) / 2 }
        var perimeter: Double { outer.indices.reduce(0) { $0 + outer[$1].distance(to: outer[($1 + 1) % outer.count]) } }
        var openingsArea: Double { openings.reduce(0) { $0 + $1.width * $1.height } }
        var windows: Int { openings.filter { !$0.isDoor }.count }
        var doors: Int { openings.filter(\.isDoor).count }

        /// Стены фасада без проёмов, м² (с фронтонами крыши).
        func facadeArea(_ roof: Roof) -> Double { max(0, perimeter * eave + roof.gables - openingsArea) }

        func roof(_ kind: RoofKind, pitch: Double? = nil, overhang: Double = 0.5) -> Roof {
            let p = min(kind.pitchRange.upperBound, max(kind.pitchRange.lowerBound, pitch ?? kind.defaultPitch))
            let rad = p * .pi / 180
            let plan = footprintArea + perimeter * overhang + 4 * overhang * overhang
            switch kind {
            case .flat:
                return Roof(kind: kind, pitch: p, overhang: 0, ridge: eave + 0.3, area: footprintArea, gables: 0, length: length, span: width)
            case .gable:
                let rise = width / 2 * tan(rad)
                return Roof(kind: kind, pitch: p, overhang: overhang, ridge: eave + rise, area: plan / cos(rad), gables: width * rise,
                            length: length, span: width)
            case .hip:
                let rise = width / 2 * tan(rad)
                return Roof(kind: kind, pitch: p, overhang: overhang, ridge: eave + rise, area: plan / cos(rad), gables: 0, length: length, span: width)
            }
        }
    }

    /// Этаж, по которому стоят наружные стены: самый большой по площади (при равенстве — нижний).
    static func mainLevel(_ rooms: [Room]) -> Int {
        let levels = Array(Set(rooms.map(\.level))).sorted()
        let area = { (level: Int) in rooms.filter { $0.level == level }.reduce(0) { $0 + $1.area } }
        return levels.max { area($0) + 0.5 < area($1) } ?? 0
    }

    /// Дом снаружи по комнатам: контур с наружными стенами (по главному этажу; выступы и террасы других этажей
    /// макет не показывает), этажи, окна и двери на фасаде.
    static func exterior(_ rooms: [Room], options: Options = Options()) -> Exterior? {
        let main = mainLevel(rooms)
        let inner = footprint(rooms.filter { $0.level == main }, options: options)
        guard inner.count >= 3 else { return nil }
        let outer = offset(inner, by: options.exterior)
        let floorList = floors(rooms)
        let top = floorList.last
        let eave = options.plinth + (top.map { $0.elevation + $0.height } ?? 2.7) + slab
        // Оси дома — по самой длинной стороне.
        var axis = 0.0, longest = 0.0
        for i in outer.indices {
            let a = outer[i], b = outer[(i + 1) % outer.count]
            if a.distance(to: b) > longest { longest = a.distance(to: b); axis = atan2(b.y - a.y, b.x - a.x) }
        }
        let u = PlanPoint(x: cos(axis), y: sin(axis)), v = PlanPoint(x: -u.y, y: u.x)
        let us = outer.map { $0.dot(u) }, vs = outer.map { $0.dot(v) }
        var length = (us.max() ?? 0) - (us.min() ?? 0), width = (vs.max() ?? 0) - (vs.min() ?? 0)
        if width > length {
            swap(&length, &width)
            axis += .pi / 2
        }
        // Окна и двери: проём комнаты на стене, которая лежит на внутренней грани наружной стены.
        var openings: [Opening] = []
        let n = inner.count
        for room in rooms {
            let elevation = options.plinth + (floorList.first { $0.level == room.level }?.elevation ?? 0)
            for s in room.plan.segments where s.kind != .wall {
                let a = room.pose.apply(s.start), b = room.pose.apply(s.end)
                let m = (a + b) * 0.5
                let l = a.distance(to: b)
                guard l > 0.3 else { continue }
                var hit: (wall: Int, along: Double)?
                for i in 0..<n {
                    let p = inner[i], q = inner[(i + 1) % n]
                    let el = p.distance(to: q)
                    guard el > 0.1 else { continue }
                    let d = (q - p) * (1 / el)
                    guard abs(d.cross((b - a) * (1 / l))) < 0.06, abs((m - p).cross(d)) < 0.12 else { continue }
                    let t = (m - p).dot(d)
                    guard t > -0.05, t < el + 0.05 else { continue }
                    hit = (i, t)
                    break
                }
                guard let hit else { continue }
                let door = s.kind == .door || s.kind == .opening
                let op = outer[hit.wall], oq = outer[(hit.wall + 1) % n]
                let od = oq - op, ol = max(1e-9, od.length)
                let du = od * (1 / ol)
                let along = (m - op).dot(du)
                let sill = s.elevation ?? (door ? 0 : 0.85)
                let height = min(s.height, max(0.4, room.plan.ceilingHeight - sill))
                let center = op + du * along
                // Одна дверь — один проём (её видят обе комнаты у входа).
                if openings.contains(where: { $0.wall == hit.wall && abs($0.along - along) < 0.3 && $0.level == room.level }) { continue }
                openings.append(Opening(wall: hit.wall, along: along, bottom: elevation + sill, width: l, height: height, isDoor: door,
                                        level: room.level, center: center))
            }
        }
        return Exterior(inner: inner, outer: outer, floors: floorList, openings: openings, eave: eave, axis: axis, length: length, width: width)
    }

    /// Макет дома (как у обмера с улицы): двойник, студия «Снаружи», ведомость фасада и кровли.
    static func houseResult(_ ext: Exterior, roof kind: RoofKind, pitch: Double? = nil, facade: FacadeMaterial = .plaster,
                            covering: RoofCovering = .metalTile, color: String = "графит") -> HouseResult {
        let roof = ext.roof(kind, pitch: pitch)
        var r = HouseResult()
        let corners = ext.outer.map { [$0.x, $0.y] }
        let shape = ext.outer.count == 4 ? "rectangle" : ext.outer.count == 6 ? "L" : "complex"
        r.footprint = HouseResult.Footprint(gableWidth: HouseMeasure(value: ext.width, source: "extrapolated", sigma: nil, note: "по сканам комнат"),
                                            length: HouseMeasure(value: ext.length, source: "extrapolated", sigma: nil, note: "по сканам комнат"),
                                            polygon: HouseResult.Polygon(corners: corners, area: ext.footprintArea, perimeter: ext.perimeter, sides: nil, shape: shape),
                                            corners: corners, axisDeg: ext.axis * 180 / .pi)
        r.eaveHeight = HouseMeasure(value: ext.eave, source: "extrapolated", sigma: nil, note: "этажи по сканам + перекрытия")
        var hr = HouseResult.Roof()
        hr.type = kind.rawValue
        hr.ridgeHeight = kind == .flat ? nil : HouseMeasure(value: roof.ridge, source: "assumption", sigma: nil, note: nil)
        hr.pitchDeg = HouseMeasure(value: roof.pitch, source: "assumption", sigma: nil, note: nil)
        hr.symmetric = true
        hr.overhangEave = HouseMeasure(value: roof.overhang, source: "assumption", sigma: nil, note: nil)
        hr.overhangGable = HouseMeasure(value: roof.overhang * 0.8, source: "assumption", sigma: nil, note: nil)
        hr.byPhoto = HouseResult.ByPhoto(facade: facade.word, roofTypeRu: kind.title.lowercased(), covering: covering.word, color: color, details: nil, hidden: nil)
        r.roof = hr
        r.groundY = 0
        r.openings = ext.openings.map { o in
            HouseResult.Opening(kind: o.isDoor ? "door" : "window", width: o.width, height: o.height, sill: o.bottom, area: o.width * o.height,
                                frames: 0, source: "rooms", center: [o.center.x, o.bottom + o.height / 2, o.center.y])
        }
        r.openingsSummary = HouseResult.OpeningsSummary(windows: ext.windows, doors: ext.doors, area: ext.openingsArea)
        return r
    }

    // MARK: Скан с улицы → к комнатам

    struct ScanFit: Equatable {
        /// Переводит координаты скана с улицы (x, z мира) в координаты дома.
        var pose: PlanPlacement
        /// Совпадение контуров 0…1 (пересечение / объединение).
        var match: Double
        /// Толщина наружных стен по разнице контуров, м.
        var wallThickness: Double
        /// Средний разброс сторон после совмещения, м.
        var deviation: Double
    }

    /// Совместить контур дома со скана с улицы с внутренним контуром из комнат: поворот по сторонам, сдвиг по
    /// стенам; заодно — толщина наружных стен. Окна и двери скана (`scanOpenings`, x и z мира) против проёмов комнат
    /// (`openings`) решают, когда контур симметричный (прямоугольник встаёт и задом наперёд).
    static func fitScan(_ scan: [PlanPoint], toInner inner: [PlanPoint], scanOpenings: [PlanPoint] = [], openings: [PlanPoint] = []) -> ScanFit? {
        guard scan.count >= 3, inner.count >= 3 else { return nil }
        let scanArea = abs(PlanMath.signedArea2(scan)) / 2, innerArea = abs(PlanMath.signedArea2(inner)) / 2
        let innerPerimeter = inner.indices.reduce(0) { $0 + inner[$1].distance(to: inner[($1 + 1) % inner.count]) }
        // Наружный контур = внутренний + стена t: A_out ≈ A_in + P·t + 4t².
        let delta = max(0, scanArea - innerArea)
        var t = (-innerPerimeter + (innerPerimeter * innerPerimeter + 16 * delta).squareRoot()) / 8
        t = min(0.9, max(0.05, t))
        let target = offset(inner, by: t)
        func angleOfLongest(_ p: [PlanPoint]) -> Double {
            var best = (l: 0.0, a: 0.0)
            for i in p.indices {
                let a = p[i], b = p[(i + 1) % p.count]
                if a.distance(to: b) > best.l { best = (a.distance(to: b), atan2(b.y - a.y, b.x - a.x)) }
            }
            return best.a
        }
        func centroid(_ p: [PlanPoint]) -> PlanPoint {
            let s = samplePoints(p, step: 0.2)
            guard !s.isEmpty else { return p.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(p.count)) }
            return s.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(s.count))
        }
        let base = angleOfLongest(target) - angleOfLongest(scan)
        let cScan = centroid(scan), cTarget = centroid(target)
        let targetSamples = samplePoints(target, step: 0.2)
        var best: (fit: ScanFit, score: Double)?
        for quarter in 0..<4 {
            let angle = normalized(base + Double(quarter) * .pi / 2)
            let rc = rotate(cScan, angle)
            var pose = PlanPlacement(x: cTarget.x - rc.x, y: cTarget.y - rc.y, rotation: angle)
            // Уточнить сдвиг: стороны скана к ближайшим параллельным сторонам контура.
            for _ in 0..<4 {
                let moved = scan.map(pose.apply)
                var sum = PlanPoint(x: 0, y: 0), weight = 0.0
                for i in moved.indices {
                    let a = moved[i], b = moved[(i + 1) % moved.count]
                    let l = a.distance(to: b)
                    guard l > 0.3 else { continue }
                    let u = (b - a) * (1 / l), m = (a + b) * 0.5
                    var nearest: (d: Double, v: PlanPoint)?
                    for j in target.indices {
                        let p = target[j], q = target[(j + 1) % target.count]
                        let tl = p.distance(to: q)
                        guard tl > 0.3 else { continue }
                        let tu = (q - p) * (1 / tl)
                        guard abs(u.cross(tu)) < 0.1 else { continue }
                        let normal = PlanPoint(x: -tu.y, y: tu.x)
                        let d = (p - m).dot(normal)
                        if abs(d) < abs(nearest?.d ?? 1.5) { nearest = (d, normal * d) }
                    }
                    if let nearest { sum = sum + nearest.v * l; weight += l }
                }
                guard weight > 0 else { break }
                let step = sum * (1 / weight)
                pose.x += step.x; pose.y += step.y
                if step.length < 0.002 { break }
            }
            let moved = scan.map(pose.apply)
            let inBoth = targetSamples.filter { PlanMath.contains(moved, $0) }.count
            let scanSamples = Double(samplePoints(moved, step: 0.2).count)
            let union = Double(targetSamples.count) + scanSamples - Double(inBoth)
            let match = union > 0 ? Double(inBoth) / union : 0
            // Разброс: средняя даль вершин скана до контура.
            let distances: [Double] = moved.map { p in
                target.indices.map { PlanMath.distance(p, toSegment: target[$0], target[($0 + 1) % target.count]) }.min() ?? 0
            }
            let deviation: Double = distances.reduce(0, +) / Double(moved.count)
            var score = match
            if !scanOpenings.isEmpty, !openings.isEmpty {
                let hits = scanOpenings.filter { o in openings.contains { pose.apply(o).distance(to: $0) < 0.7 } }.count
                score += 0.05 * Double(hits) / Double(scanOpenings.count)
            }
            if score > (best?.score ?? -1) + 1e-6 {
                best = (ScanFit(pose: pose, match: match, wallThickness: t, deviation: deviation), score)
            }
        }
        return best?.fit
    }

    /// Окна и двери скана с улицы на плане (x, z мира).
    static func scanOpenings(_ result: HouseResult) -> [PlanPoint] {
        (result.openings ?? []).compactMap { o in
            guard let c = o.center, c.count >= 3 else { return nil }
            return PlanPoint(x: c[0], y: c[2])
        }
    }

    /// Контур скана с улицы (углы мира [x, z]).
    static func scanOutline(_ result: HouseResult) -> [PlanPoint] {
        (result.footprint?.polygon?.corners ?? result.footprint?.corners ?? []).compactMap { $0.count >= 2 ? PlanPoint(x: $0[0], y: $0[1]) : nil }
    }

    /// Комнаты — в координаты скана с улицы (тогда его макет, рельеф и окна остаются как есть).
    static func rooms(_ rooms: [Room], into fit: ScanFit) -> [Room] {
        let back = inverse(fit.pose)
        return rooms.map { var r = $0; r.pose = compose(back, r.pose); return r }
    }

    // MARK: Координаты общего плана

    /// Как `ApartmentLayout` поворачивает и сдвигает дом (самая длинная стена — по x, угол — в нуле): дом → план.
    static func layoutTransform(_ plans: [FloorPlan]) -> PlanPlacement {
        let scanned = plans.map { room -> FloorPlan in
            let p = room.placement ?? .identity
            return room.moved(turn: p.rotation, shift: PlanPoint(x: p.x, y: p.y))
        }
        let longest = scanned.flatMap(\.walls).max { $0.length < $1.length }
        let angle = longest.map { -atan2($0.end.y - $0.start.y, $0.end.x - $0.start.x) } ?? 0
        let turned = scanned.map { $0.moved(turn: angle, shift: PlanPoint(x: 0, y: 0)) }
        let boxes = turned.map(\.bounds)
        let minX = boxes.map(\.minX).min() ?? 0, minY = boxes.map(\.minY).min() ?? 0
        return PlanPlacement(x: -minX, y: -minY, rotation: angle)
    }
}

// MARK: - Ход мастера «Дом из комнат» (сохраняется с объектом)

struct HouseAssemblyProgress: Codable, Equatable {
    /// Пройденные шаги 1…4.
    var done: Set<Int> = []
    var roof: HouseAssembly.RoofKind = .gable
    var pitch: Double = 35
    var facade: HouseAssembly.FacadeMaterial = .plaster
    var covering: HouseAssembly.RoofCovering = .metalTile
    var options = HouseAssembly.Options()
    /// Комнаты объекта, которые в дом не входят (балкон соседней квартиры, гараж отдельно).
    var excluded: Set<UUID> = []
    /// Фасад со скана с улицы (id скана на сервере) — иначе по комнатам.
    var scanID: String?
    /// Квартира‑дом, в которую собраны комнаты.
    var apartmentID: UUID?
    /// Комнаты дома, которым не нашлось стыка: они ещё ждут, когда их поставят.
    var loose: Set<UUID> = []
    var updatedAt = Date()

    init() {}

    /// Первый непройденный шаг (1…4).
    var current: Int { (1...4).first { !done.contains($0) } ?? 4 }
    var share: Double { Double(done.count) / 4 }

    private enum CodingKeys: String, CodingKey { case done, roof, pitch, facade, covering, options, excluded, scanID, apartmentID, loose, updatedAt }

    /// Мягкое чтение: новые поля не ломают сохранённый ход.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        done = (try? c.decode(Set<Int>.self, forKey: .done)) ?? []
        roof = (try? c.decode(HouseAssembly.RoofKind.self, forKey: .roof)) ?? .gable
        pitch = (try? c.decode(Double.self, forKey: .pitch)) ?? roof.defaultPitch
        facade = (try? c.decode(HouseAssembly.FacadeMaterial.self, forKey: .facade)) ?? .plaster
        covering = (try? c.decode(HouseAssembly.RoofCovering.self, forKey: .covering)) ?? .metalTile
        options = (try? c.decode(HouseAssembly.Options.self, forKey: .options)) ?? HouseAssembly.Options()
        excluded = (try? c.decode(Set<UUID>.self, forKey: .excluded)) ?? []
        scanID = try? c.decode(String.self, forKey: .scanID)
        apartmentID = try? c.decode(UUID.self, forKey: .apartmentID)
        loose = (try? c.decode(Set<UUID>.self, forKey: .loose)) ?? []
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? Date()
    }
}

// MARK: - Пример: «Дом в соснах», снятый по комнатам

enum HouseAssemblyDemo {
    /// Комнаты примера, как будто каждую сняли отдельно (свой поворот и сдвиг). `assembled` — уже на своих местах.
    static func rooms(assembled: Bool) -> [HouseAssembly.Room] {
        DemoVilla.rooms().enumerated().map { index, truth in
            let angle = Double((index * 37) % 360) * .pi / 180 + 0.3
            let shift = PlanPoint(x: Double((index * 13) % 17) - 8, y: Double((index * 7) % 11) - 5)
            var moved = truth.moved(turn: angle, shift: shift)
            moved.placement = nil
            var plan = FloorPlanBuilder.normalize(moved)
            let back = HouseAssembly.compose(HouseAssembly.inverse(PlanPlacement(x: shift.x, y: shift.y, rotation: angle)), plan.placement ?? .identity)
            plan.placement = nil
            plan.apartmentID = nil
            plan.apartmentName = nil
            return HouseAssembly.Room(plan: plan, level: truth.level ?? 0, pose: assembled ? back : .identity)
        }
    }
}
