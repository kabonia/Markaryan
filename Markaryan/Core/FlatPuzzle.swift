import Foundation

// MARK: - Вся квартира: комнаты сами встают на места, и видно, какой не хватает
// Комнаты сняли по одной — у каждой свои координаты. Дверь к двери, стена к стене их сводит `HouseAssembly.assemble` (он же собирает
// дом); здесь — можно ли этому верить без вопросов и где на плане осталась дыра. Чистый Foundation, Tests/FlatPuzzle.

enum FlatPuzzle {
    /// Собранная квартира до сохранения.
    struct Result {
        let rooms: [HouseAssembly.Room]
        /// Стыка не нашли: стоят рядом, их ставят пальцем.
        let loose: Set<UUID>
        /// Двери, которые совпали с дверью соседа.
        let doors: Int
        let shared: Double

        var joined: Int { rooms.count - loose.count }
        /// Встали все и держатся друг за друга: на каждую следующую комнату — совпавшая дверь или не меньше метра общей стены.
        var isSure: Bool { loose.isEmpty && rooms.count > 1 && (doors >= rooms.count - 1 || doors > 0 && shared >= Double(rooms.count - 1)) }
    }

    /// Какие комнаты ещё не сведены: по этому набору решаем один раз, и отменённое не собираем заново.
    static func key(_ plans: [FloorPlan]) -> String {
        plans.map { $0.id.uuidString + ($0.apartmentID?.uuidString.prefix(8) ?? "-") + "\(Int(($0.area * 100).rounded()))" }.sorted().joined(separator: "|")
    }

    /// Снятые вместе уже стоят верно; остальные — по одной или другим сканом — встают к ним. nil — сводить нечего.
    static func solve(_ plans: [FloorPlan]) -> Result? {
        let real = plans.filter { $0.outline.count >= 3 && $0.area > 0.5 }
        guard real.count > 1, Set(real.map { $0.apartmentID ?? $0.id }).count > 1 else { return nil }
        let done = HouseAssembly.assemble(HouseAssembly.rooms(from: real))
        return Result(rooms: done.rooms, loose: done.loose, doors: done.doors, shared: done.shared)
    }

    // MARK: Дыра на плане

    /// Пустое место между комнатами.
    struct Gap: Identifiable, Equatable {
        /// Держится, пока соседи на местах: «здесь ничего нет» помним по нему.
        let id: String
        let level: Int
        /// Контур в координатах квартиры (как `placement` комнат).
        let outline: [PlanPoint]
        let area: Double
        /// Русское имя: «Коридор», «Кладовка»… — догадка, так и говорим.
        let guess: String
        /// Комнаты вокруг.
        let neighbours: [UUID]
        /// Двери соседей, которые ведут сюда: у новой комнаты они уже есть.
        let doors: [PlanSegment]

        static func == (a: Gap, b: Gap) -> Bool { a.id == b.id && a.outline == b.outline && a.guess == b.guess }
    }

    /// Дыры этажа, большие первыми. Меньше метра — шахта или толстая стена, а не комната.
    static func gaps(_ rooms: [HouseAssembly.Room], level: Int, options: HouseAssembly.Options = HouseAssembly.Options()) -> [Gap] {
        let floor = rooms.filter { $0.level == level && $0.outline.count >= 3 }
        guard floor.count > 1 else { return [] }
        let step = 0.1
        let all = HouseAssembly.box(floor.flatMap(\.outline), pad: 0.6)
        let w = Int(((all.maxX - all.minX) / step).rounded(.up)), h = Int(((all.maxY - all.minY) / step).rounded(.up))
        guard w > 4, h > 4, w * h < 2_000_000 else { return [] }
        func point(_ i: Int, _ j: Int) -> PlanPoint { PlanPoint(x: all.minX + (Double(i) + 0.5) * step, y: all.minY + (Double(j) + 0.5) * step) }
        // Занято: комната и перегородка вокруг неё.
        var taken = [Bool](repeating: false, count: w * h)
        let wall = options.partition + 0.03
        for room in floor {
            let outline = room.outline, box = HouseAssembly.box(outline, pad: wall)
            for j in max(0, Int((box.minY - all.minY) / step))...min(h - 1, Int((box.maxY - all.minY) / step)) {
                for i in max(0, Int((box.minX - all.minX) / step))...min(w - 1, Int((box.maxX - all.minX) / step)) where !taken[j * w + i] {
                    let p = point(i, j)
                    if PlanMath.contains(outline, p) { taken[j * w + i] = true; continue }
                    taken[j * w + i] = outline.indices.contains { PlanMath.distance(p, toSegment: outline[$0], outline[($0 + 1) % outline.count]) <= wall }
                }
            }
        }
        // Внутри — то, что закрыто комнатами хотя бы с трёх сторон, или узкий проход между двумя: коридор бывает во всю квартиру,
        // от наружной стены до наружной.
        let far = w + h
        var left = [Int](repeating: far, count: w * h), right = left, up = left, down = left
        for j in 0..<h {
            for i in 0..<w {
                let at = j * w + i
                left[at] = taken[at] ? 0 : i > 0 ? min(far, left[at - 1] + 1) : far
                up[at] = taken[at] ? 0 : j > 0 ? min(far, up[at - w] + 1) : far
            }
        }
        for j in (0..<h).reversed() {
            for i in (0..<w).reversed() {
                let at = j * w + i
                right[at] = taken[at] ? 0 : i < w - 1 ? min(far, right[at + 1] + 1) : far
                down[at] = taken[at] ? 0 : j < h - 1 ? min(far, down[at + w] + 1) : far
            }
        }
        let pass = Int(2.5 / step)
        var free = [Bool](repeating: false, count: w * h), closed = free
        for at in free.indices where !taken[at] {
            closed[at] = [left[at], right[at], up[at], down[at]].filter { $0 < far }.count >= 3
            free[at] = closed[at] || left[at] + right[at] <= pass || up[at] + down[at] <= pass
        }
        var out: [Gap] = [], seen = [Bool](repeating: false, count: w * h)
        for start in free.indices where free[start] && !seen[start] {
            var cells: [Int] = [], stack = [start]
            seen[start] = true
            while let cell = stack.popLast() {
                cells.append(cell)
                let i = cell % w, j = cell / w
                for next in [i > 0 ? cell - 1 : -1, i < w - 1 ? cell + 1 : -1, j > 0 ? cell - w : -1, j < h - 1 ? cell + w : -1] where next >= 0 && free[next] && !seen[next] {
                    seen[next] = true
                    stack.append(next)
                }
            }
            guard let gap = gap(cells, w: w, step: step, origin: PlanPoint(x: all.minX, y: all.minY), floor: floor, level: level) else { continue }
            // Проход, открытый с двух концов, — коридор, только если в него ведут двери: между домом и гаражом комнаты нет.
            if cells.filter({ closed[$0] }).count * 2 < cells.count, gap.doors.count < 2 { continue }
            out.append(gap)
        }
        return out.sorted { $0.area > $1.area }
    }

    private static func gap(_ cells: [Int], w: Int, step: Double, origin: PlanPoint, floor: [HouseAssembly.Room], level: Int) -> Gap? {
        guard Double(cells.count) * step * step >= 1 else { return nil }
        let inside = Set(cells)
        // Самый большой прямоугольник, который целиком помещается в дыру: комната‑догадка ровная, а не лесенкой.
        let columns = cells.map { $0 % w }, rows = cells.map { $0 / w }
        guard let left = columns.min(), let right = columns.max(), let top = rows.min(), let bottom = rows.max() else { return nil }
        var best: (i0: Int, j0: Int, i1: Int, j1: Int, area: Int) = (0, 0, 0, 0, 0)
        var heights = [Int](repeating: 0, count: right - left + 2)
        for j in top...bottom {
            for i in left...right { heights[i - left] = inside.contains(j * w + i) ? heights[i - left] + 1 : 0 }
            var stack: [(at: Int, height: Int)] = []
            for i in 0..<heights.count {
                var from = i
                while let last = stack.last, last.height >= heights[i] {
                    stack.removeLast()
                    let area = last.height * (i - last.at)
                    if area > best.area { best = (last.at + left, j - last.height + 1, i - 1 + left, j, area) }
                    from = last.at
                }
                stack.append((from, heights[i]))
            }
        }
        let x0 = origin.x + Double(best.i0) * step, x1 = origin.x + Double(best.i1 + 1) * step
        let y0 = origin.y + Double(best.j0) * step, y1 = origin.y + Double(best.j1 + 1) * step
        let width = x1 - x0, depth = y1 - y0, area = width * depth
        // Уже 60 см — не войти, в две ладони — не комната.
        guard min(width, depth) >= 0.6, area >= 1 else { return nil }
        let outline = [PlanPoint(x: x0, y: y0), PlanPoint(x: x1, y: y0), PlanPoint(x: x1, y: y1), PlanPoint(x: x0, y: y1)]
        let around = floor.filter { room in
            let own = room.outline
            return outline.indices.contains { side in
                let middle = (outline[side] + outline[(side + 1) % 4]) * 0.5
                return own.indices.contains { PlanMath.distance(middle, toSegment: own[$0], own[($0 + 1) % own.count]) < 0.45 }
            } || own.contains { corner in outline.indices.contains { PlanMath.distance(corner, toSegment: outline[$0], outline[($0 + 1) % 4]) < 0.3 } }
        }
        let id = "\(level):" + around.map(\.id.uuidString).sorted().map { String($0.prefix(4)) }.joined() + ":\(Int(area.rounded()))"
        return Gap(id: id, level: level, outline: outline, area: area, guess: guess(width: width, depth: depth, around: around, floor: floor), neighbours: around.map(\.id),
                   doors: around.flatMap { doors(of: $0, into: outline) })
    }

    /// Двери комнаты, которые выходят на сторону дыры, — уже на этой стороне.
    private static func doors(of room: HouseAssembly.Room, into outline: [PlanPoint]) -> [PlanSegment] {
        room.plan.doors.compactMap { door in
            let a = room.pose.apply(door.start), b = room.pose.apply(door.end)
            for side in outline.indices {
                let from = outline[side], to = outline[(side + 1) % outline.count], length = from.distance(to: to)
                let along = (to - from) * (1 / max(1e-6, length))
                guard length > 0.7, PlanMath.distance((a + b) * 0.5, toSegment: from, to) < 0.45, abs((b - a).dot(along)) > 0.9 * a.distance(to: b) else { continue }
                let first = (a - from).dot(along), second = (b - from).dot(along)
                let low = max(0.02, min(first, second)), high = min(length - 0.02, max(first, second))
                guard high - low >= 0.5 else { continue }
                var own = PlanSegment(kind: door.kind, start: from + along * low, end: from + along * high, height: door.height)
                own.elevation = 0
                return own
            }
            return nil
        }
    }

    /// Что это может быть: узкое и длинное или между четырьмя комнатами — коридор, дальше — чего в квартире ещё нет.
    private static func guess(width: Double, depth: Double, around: [HouseAssembly.Room], floor: [HouseAssembly.Room]) -> String {
        let area = width * depth, long = max(width, depth) / max(0.01, min(width, depth))
        func has(_ parts: [String]) -> Bool { floor.contains { room in parts.contains { room.name.lowercased().contains($0) } } }
        let hall = has(["корид", "прихож", "холл", "hall", "corridor", "pasillo", "走廊"])
        if !hall, long >= 2 && area >= 2 || around.count >= 4 { return "Коридор" }
        let wet = has(["сануз", "туалет", "ванн", "душ", "bath", "toilet", "baño", "卫生", "浴室"])
        if !wet, area >= 1.5, area <= 9 { return "Санузел" }
        if area < 4.5 { return "Кладовка" }
        return hall ? "Комната" : "Коридор"
    }

    /// Комнату сняли для пустого места `outline`: встаёт в него дверь к двери. Не сошлось — серединой по месту и той стороной, где стены
    /// ближе к соседям и ни в кого не въехали.
    static func pose(of plan: FloorPlan, for outline: [PlanPoint], level: Int, among home: [FloorPlan]) -> PlanPlacement {
        let room = HouseAssembly.Room(plan: plan, level: level, pose: .identity)
        let floor = HouseAssembly.rooms(from: home).filter { $0.level == level }
        let place = abs(PlanMath.signedArea2(outline)) / 2
        let all = HouseAssembly.assemble(floor + [room])
        if !all.loose.contains(room.id), let was = floor.first, let now = all.rooms.first(where: { $0.id == was.id }), let new = all.rooms.first(where: { $0.id == room.id }) {
            // Квартира остаётся, где стояла, — двигаем только новую комнату.
            let pose = HouseAssembly.compose(HouseAssembly.compose(was.pose, HouseAssembly.inverse(now.pose)), new.pose)
            if HouseAssembly.overlap([plan.outline.map(pose.apply)], with: [outline]) * 2 > place { return pose }
        }
        func middle(_ points: [PlanPoint]) -> PlanPoint { points.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(max(1, points.count))) }
        func turn(_ edges: [HouseAssembly.Edge]) -> Double {
            edges.filter { $0.kind == .wall }.max { $0.length < $1.length }.map { atan2($0.dir.y, $0.dir.x) } ?? 0
        }
        let mine = HouseAssembly.edges(of: plan, room: 0), theirs = floor.flatMap { other in HouseAssembly.edges(of: other.plan, room: 1).map { $0.moved(other.pose) } }
        let own = middle(plan.outline), goal = middle(outline), lean = turn(theirs) - turn(mine)
        var best = (pose: PlanPlacement.identity, score: -Double.infinity)
        for side in 0..<4 {
            let angle = HouseAssembly.normalized(lean + Double(side) * .pi / 2), at = goal - HouseAssembly.rotate(own, angle)
            let pose = HouseAssembly.snap(room, pose: PlanPlacement(x: at.x, y: at.y, rotation: angle), among: floor).pose
            let near = HouseAssembly.contact(mine.map { $0.moved(pose) }, theirs, gap: HouseAssembly.Options().partition)
            let score = Double(near.doors) * 2 + near.shared - 4 * HouseAssembly.overlap([plan.outline.map(pose.apply)], with: floor.map(\.outline))
            if score > best.score { best = (pose, score) }
        }
        return best.pose
    }

    /// Комната прямо по дыре — в координатах квартиры: стены и двери — по соседям. Размеры прикинули: `measured(.sketch)`.
    static func room(_ gap: Gap, name: String, ceiling: Double) -> FloorPlan {
        // Дыра начинается за перегородкой соседа, поэтому контур — это и есть внутренние стены.
        let outline = gap.outline
        var segments = outline.indices.map { PlanSegment(kind: .wall, start: outline[$0], end: outline[($0 + 1) % outline.count], height: ceiling) }
        if !gap.doors.isEmpty {
            segments += gap.doors.map { door in
                var own = door
                own.height = min(door.height, ceiling - 0.05)
                return own
            }
        } else if let side = outline.indices.min(by: { outline[$0].distance(to: outline[($0 + 1) % 4]) < outline[$1].distance(to: outline[($1 + 1) % 4]) }) {
            // Соседи про эту комнату не знают: дверь — посередине короткой стены, её потом двигают.
            let a = outline[side], b = outline[(side + 1) % 4], length = a.distance(to: b)
            let width = min(0.8, length - 0.1), along = (b - a) * (1 / length)
            var door = PlanSegment(kind: .door, start: a + along * ((length - width) / 2), end: a + along * ((length + width) / 2), height: min(2.05, ceiling - 0.05))
            door.elevation = 0
            segments.append(door)
        }
        var plan = FloorPlan(name: name, source: .contour, segments: segments, objects: [], floorPolygon: outline, ceilingHeight: ceiling, modelFilename: nil)
        plan.placement = .identity
        plan.level = gap.level == 0 ? nil : gap.level
        return plan
    }
}
