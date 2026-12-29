import Foundation

// MARK: - 3D‑прогулка по квартире: стены, через которые не пройти, комнаты, кинематографичный тур.
// Только Foundation — проверяется тестами. Координаты — метры плана (x вправо, y вниз), как у FloorPlan.

/// Где стоит глаз и куда смотрит: yaw 0 — вдоль +x, π/2 — вдоль +y (вниз по плану); pitch — вверх (+) / вниз (−).
struct WalkPose: Equatable {
    var x: Double
    var y: Double
    var yaw: Double
    var pitch: Double = -0.04
    var point: PlanPoint { PlanPoint(x: x, y: y) }
    var direction: PlanPoint { PlanPoint(x: cos(yaw), y: sin(yaw)) }
}

struct WalkRoom {
    let id: UUID
    let name: String
    let plan: FloorPlan
    /// Точка внутри комнаты для подписи и для взгляда (середина Г‑образной комнаты бывает снаружи).
    let label: PlanPoint
    var area: Double { plan.area }
}

/// Кадр тура: камера плавно идёт от `from` к `to` внутри одной комнаты, взгляд медленно скользит.
struct WalkShot {
    let room: Int
    let from: WalkPose
    let to: WalkPose
    let duration: Double
}

struct WalkMap {
    private(set) var rooms: [WalkRoom]
    /// Стены и окна — сквозь них не пройти. Двери и проёмы открыты. Дом добавляет ограждения проёмов лестниц (`addBlockers`).
    var blockers: [(PlanPoint, PlanPoint)]
    /// Двери и проёмы каждой комнаты.
    let doors: [[PlanSegment]]
    let bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double)
    /// Половина «ширины плеч»: ближе к стене не подойти.
    static let radius = 0.22
    static let eye = 1.55

    init(rooms: [WalkRoom]) {
        self.rooms = rooms
        blockers = rooms.flatMap { WalkMap.solidParts(of: $0.plan) }
        doors = rooms.map { $0.plan.doors }
        let boxes = rooms.map(\.plan.bounds)
        bounds = (boxes.map(\.minX).min() ?? 0, boxes.map(\.minY).min() ?? 0, boxes.map(\.maxX).max() ?? 1, boxes.map(\.maxY).max() ?? 1)
    }

    /// Стены без дверей и проёмов: скан даёт стену целиком, а дверь лежит поверх неё — вырезаем, чтобы пройти.
    /// Колонны и пилоны стоят от пола до потолка: их стороны держат так же, как стены.
    static func solidParts(of plan: FloorPlan) -> [(PlanPoint, PlanPoint)] {
        var out: [(PlanPoint, PlanPoint)] = []
        let passages = plan.segments.filter { $0.kind == .door || $0.kind == .opening }
        for wall in plan.segments where wall.kind == .wall || wall.kind == .window {
            let d = wall.end - wall.start, length = d.length
            guard length > 1e-6 else { continue }
            guard wall.kind == .wall else { out.append((wall.start, wall.end)); continue }
            let u = d * (1 / length)
            var cuts: [(Double, Double)] = []
            for door in passages {
                let a = door.start - wall.start, b = door.end - wall.start
                guard abs(a.cross(u)) < 0.15, abs(b.cross(u)) < 0.15 else { continue }
                let s0 = max(0, min(a.dot(u), b.dot(u)) - 0.02), s1 = min(length, max(a.dot(u), b.dot(u)) + 0.02)
                if s1 > s0 { cuts.append((s0, s1)) }
            }
            var cursor = 0.0
            for cut in cuts.sorted(by: { $0.0 < $1.0 }) {
                if cut.0 > cursor + 0.01 { out.append((wall.start + u * cursor, wall.start + u * cut.0)) }
                cursor = max(cursor, cut.1)
            }
            if length > cursor + 0.01 { out.append((wall.start + u * cursor, wall.end)) }
        }
        // Сквозь колонну или пилон не пройти.
        for column in plan.columns {
            out.append(contentsOf: column.edges)
        }
        return out
    }

    /// Ещё преграды: ограждение проёма над лестницей, перила — сквозь них не пройти, как сквозь стену.
    mutating func addBlockers(_ segments: [(PlanPoint, PlanPoint)]) {
        blockers += segments.filter { $0.0.distance(to: $0.1) > 1e-6 }
    }

    /// Та же комната с другой отделкой: стены и проёмы прежние, маршрут и преграды не меняются.
    mutating func refinish(_ room: Int, plan: FloorPlan) {
        guard rooms.indices.contains(room), rooms[room].id == plan.id else { return }
        let old = rooms[room]
        rooms[room] = WalkRoom(id: old.id, name: old.name, plan: plan, label: old.label)
    }

    // MARK: Ходьба

    func room(at p: PlanPoint) -> Int? { rooms.firstIndex { $0.plan.contains(p) } }

    func clearance(_ p: PlanPoint) -> Double {
        blockers.reduce(Double.infinity) { min($0, PlanMath.distance(p, toSegment: $1.0, $1.1)) }
    }

    private func crosses(_ p: PlanPoint, _ q: PlanPoint) -> Bool {
        blockers.contains { PlanMath.segmentsCross(p, q, $0.0, $0.1) }
    }

    /// Шаг с учётом стен: упёрлись — скользим вдоль стены; к стене ближе `radius` не подходим, но от неё отойти можно всегда.
    func move(from p: PlanPoint, by d: PlanPoint, radius: Double = WalkMap.radius) -> PlanPoint {
        guard d.length > 1e-9 else { return p }
        let here = clearance(p)
        func ok(_ q: PlanPoint) -> Bool {
            guard !crosses(p, q) else { return false }
            let c = clearance(q)
            return c >= radius || c > here + 1e-6
        }
        var candidates = [p + d]
        // Скольжение вдоль ближайшей стены (и для косых стен), затем — по осям.
        if let wall = blockers.min(by: { PlanMath.distance(p + d, toSegment: $0.0, $0.1) < PlanMath.distance(p + d, toSegment: $1.0, $1.1) }) {
            let t = wall.1 - wall.0
            if t.length > 1e-9 {
                let u = t * (1 / t.length)
                candidates.append(p + u * d.dot(u))
            }
        }
        candidates += [PlanPoint(x: p.x + d.x, y: p.y), PlanPoint(x: p.x, y: p.y + d.y)]
        for q in candidates where q.distance(to: p) > 1e-9 && ok(q) { return q }
        return p
    }

    /// Можно ли пройти от p к q по прямой (для перехода по карте — иначе переносимся с затемнением).
    func clearPath(_ p: PlanPoint, _ q: PlanPoint) -> Bool { !crosses(p, q) }

    // MARK: Тур

    /// Комнаты, соединённые дверью или проёмом.
    func neighbours(of i: Int) -> [(room: Int, door: PlanSegment)] {
        var out: [(room: Int, door: PlanSegment)] = []
        for door in doors[i] {
            let m = (door.start + door.end) * 0.5
            for j in rooms.indices where j != i && !out.contains(where: { $0.room == j }) {
                let outline = rooms[j].plan.outline
                let near = outline.indices.contains { PlanMath.distance(m, toSegment: outline[$0], outline[($0 + 1) % outline.count]) < 0.45 }
                if near { out.append((j, door)) }
            }
        }
        return out
    }

    /// Дверь наружу (на лестницу, в тамбур): не ведёт ни в одну из снятых комнат.
    func entrance(of i: Int) -> PlanSegment? {
        let inner = Set(neighbours(of: i).map(\.door.id))
        return doors[i].first { !inner.contains($0.id) && $0.kind == .door } ?? doors[i].first { !inner.contains($0.id) }
    }

    /// Порядок комнат: от входа, дальше — в соседнюю через дверь, ближайшую по пути.
    func tourOrder() -> [(room: Int, door: PlanSegment?)] {
        guard !rooms.isEmpty else { return [] }
        let start = rooms.indices.first { entrance(of: $0) != nil } ?? 0
        var order: [(room: Int, door: PlanSegment?)] = [(start, entrance(of: start))]
        var visited: Set<Int> = [start]
        while visited.count < rooms.count {
            guard let last = order.last?.room else { break }
            // Сначала соседи текущей комнаты, затем соседи любой пройденной, затем просто ближайшая.
            let fromLast = neighbours(of: last).filter { !visited.contains($0.room) }
            let fromAny = order.flatMap { step in neighbours(of: step.room).filter { !visited.contains($0.room) } }
            let pool = fromLast.isEmpty ? fromAny : fromLast
            let next: (room: Int, door: PlanSegment?)
            if let best = pool.min(by: { rooms[$0.room].label.distance(to: rooms[last].label) < rooms[$1.room].label.distance(to: rooms[last].label) }) {
                next = (best.room, best.door)
            } else {
                let rest = rooms.indices.filter { !visited.contains($0) }
                let nearest = rest.min { rooms[$0].label.distance(to: rooms[last].label) < rooms[$1].label.distance(to: rooms[last].label) }!
                next = (nearest, nil)
            }
            order.append(next)
            visited.insert(next.room)
        }
        return order
    }

    /// Кадры тура: в каждой комнате — от входа к середине с медленной панорамой; одна комната — два ракурса.
    func tour() -> [WalkShot] { shots(pastDoor: false) }

    private func shots(pastDoor: Bool) -> [WalkShot] {
        var shots = tourOrder().map { shot(room: $0.room, door: $0.door, corner: 0, pastDoor: pastDoor) }
        if rooms.count == 1 { shots.append(shot(room: 0, door: nil, corner: 1)) }
        return shots
    }

    /// Тур для показа: после входа — комнаты, ради которых идут смотреть, служебные (`last`) — в конце. Кадр начинается за
    /// распахнутой дверью, а не рядом с ней: полотно закрывало бы полкомнаты.
    func showing(last: (WalkRoom) -> Bool) -> [WalkShot] {
        let all = shots(pastDoor: true), rest = all.dropFirst()
        return Array(all.prefix(1)) + rest.filter { !last(rooms[$0.room]) } + rest.filter { last(rooms[$0.room]) }
    }

    /// Точка в углу комнаты, откуда видно больше всего: углы габарита, сдвинутые к середине.
    private func corner(_ i: Int, index: Int) -> PlanPoint {
        let room = rooms[i], b = room.plan.bounds, c = room.label
        let corners = [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
        let shrunk = corners.map { $0 + (c - $0) * 0.22 }.filter { room.plan.contains($0) && clearance($0) >= WalkMap.radius }
        let ordered = shrunk.sorted { $0.distance(to: c) > $1.distance(to: c) }
        guard !ordered.isEmpty else { return c }
        // Второй ракурс — из противоположного угла.
        if index == 0 { return ordered[0] }
        return ordered.max { $0.distance(to: ordered[0]) < $1.distance(to: ordered[0]) } ?? ordered[0]
    }

    func shot(room i: Int, door: PlanSegment?, corner index: Int, pastDoor: Bool = false) -> WalkShot {
        let room = rooms[i], center = room.label
        var start = corner(i, index: index)
        if let door, index == 0 {
            let m = (door.start + door.end) * 0.5
            var n = PlanPoint(x: -(door.end.y - door.start.y), y: door.end.x - door.start.x)
            n = n * (1 / max(1e-9, n.length))
            if !room.plan.contains(m + n * 0.3) { n = n * -1 }
            func free(_ p: PlanPoint) -> Bool { room.plan.contains(p) && clearance(p) >= WalkMap.radius * 0.9 }
            let atDoor = m + n * 0.6, past = m + n * 1.05
            if pastDoor, free(past), past.distance(to: center) > 1.2 { start = past } else if free(atDoor) { start = atDoor }
        }
        let toCenter = center - start, distance = toCenter.length
        let base = distance > 0.2 ? atan2(toCenter.y, toCenter.x) : 0
        let pan = min(0.55, 0.28 + distance * 0.05)
        var end = start
        if distance > 1.2 {
            let candidate = start + toCenter * min(0.55, (distance - 1.0) / distance)
            if clearPath(start, candidate), clearance(candidate) >= WalkMap.radius { end = candidate }
        }
        return WalkShot(room: i,
                        from: WalkPose(x: start.x, y: start.y, yaw: base - pan, pitch: -0.06),
                        to: WalkPose(x: end.x, y: end.y, yaw: base + pan, pitch: -0.03),
                        duration: min(9, max(5, 4 + room.area / 5)))
    }

    static func smooth(_ t: Double) -> Double { let x = min(max(t, 0), 1); return x * x * (3 - 2 * x) }

    /// Положение камеры внутри кадра в момент t (секунды от начала кадра).
    static func pose(_ shot: WalkShot, at t: Double) -> WalkPose {
        let u = smooth(t / shot.duration)
        let turn = remainder(shot.to.yaw - shot.from.yaw, 2 * .pi)
        return WalkPose(x: shot.from.x + (shot.to.x - shot.from.x) * u,
                        y: shot.from.y + (shot.to.y - shot.from.y) * u,
                        yaw: shot.from.yaw + turn * u,
                        pitch: shot.from.pitch + (shot.to.pitch - shot.from.pitch) * u)
    }

    /// Весь тур подряд: какой кадр идёт, где камера и насколько затемнить (переход между комнатами — через затемнение).
    static func tourFrame(_ shots: [WalkShot], at time: Double, fade: Double = 0.45) -> (shot: Int, pose: WalkPose, dark: Double)? {
        guard !shots.isEmpty else { return nil }
        var t = max(0, time)
        for (index, shot) in shots.enumerated() {
            if t <= shot.duration || index == shots.count - 1 {
                let local = min(t, shot.duration)
                let fromStart = local, toEnd = shot.duration - local
                var dark = 0.0
                if index > 0, fromStart < fade { dark = 1 - fromStart / fade }
                if index < shots.count - 1, toEnd < fade { dark = max(dark, 1 - toEnd / fade) }
                if index == 0, fromStart < fade { dark = max(dark, 1 - fromStart / fade) }
                return (index, pose(shot, at: local), dark)
            }
            t -= shot.duration
        }
        return nil
    }

    static func duration(_ shots: [WalkShot]) -> Double { shots.reduce(0) { $0 + $1.duration } }
}
