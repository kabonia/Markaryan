import Foundation

// MARK: - Улица в 3D‑прогулке: участок вокруг дома, терраса у входа, точки осмотра, ходьба снаружи и маршрут «изнутри — наружу».
// Только Foundation — проверяется тестами. Координаты — метры плана (x вправо, y вниз), как у WalkMap.

/// Остановки маршрута и быстрые переходы: в дом, к входной двери, на крыльцо, на террасу, к фасаду, во двор.
enum WalkStop: String, CaseIterable, Identifiable {
    case inside, door, porch, terrace, facade, yard
    var id: String { rawValue }
}

/// Участок вокруг дома: где выход, куда смотрит фасад, где терраса, забор и калитка.
struct WalkSite {
    /// Входная дверь (не ведёт в другую комнату). nil — двери наружу нет: на улицу только переходом.
    let door: PlanSegment?
    /// Комната с выходом.
    let room: Int
    /// Середина выхода на внутренней линии стены.
    let center: PlanPoint
    /// Из дома наружу (единичный вектор).
    let out: PlanPoint
    /// Вдоль фасада (единичный вектор).
    let along: PlanPoint
    /// Ширина выхода, м.
    let doorWidth: Double
    /// Габарит дома по внутренним линиям стен.
    let house: (minX: Double, minY: Double, maxX: Double, maxY: Double)
    /// Участок: по этой линии стоит забор.
    let plot: (minX: Double, minY: Double, maxX: Double, maxY: Double)
    /// Терраса: у стены (−вдоль), у стены (+вдоль), дальний (+вдоль), дальний (−вдоль).
    let terrace: [PlanPoint]
    /// От двери до забора по прямой, м.
    let frontReach: Double
    /// Дом вдоль фасада относительно середины выхода: от и до, м.
    let sideMin: Double
    let sideMax: Double
    /// Ворота гаражей (`WalkSite.garageDoors(in:)`), кроме самого выхода: закрыты — через них не пройти.
    let garageDoors: [PlanSegment]

    /// Толщина наружной стены в 3D (как у WallBody.standardThickness).
    static let wallThickness = 0.15
    /// Снаружи к стене дома ближе не подойти: толщина стены и «плечи».
    static let standoff = 0.5
    /// От забора — не ближе.
    static let fenceInset = 0.6

    /// `door` — какую наружную дверь считать выходом; nil или такой уже нет — выбираем сами.
    init?(map: WalkMap, door own: UUID? = nil) {
        guard !map.rooms.isEmpty else { return nil }
        // Выход: дверь, которая не ведёт в другую комнату (не ворота гаража — они закрыты); двери нет — середина
        // самой длинной наружной стены. Других дверей наружу нет, только ворота — выходим через них, они открыты.
        let gates = WalkSite.garageDoors(in: map)
        let gateIDs = Set(gates.map(\.id))
        var found: (room: Int, door: PlanSegment?, a: PlanPoint, z: PlanPoint)?
        for index in map.rooms.indices where own != nil && found == nil {
            found = map.doors[index].first { $0.id == own }.map { (index, $0, $0.start, $0.end) }
        }
        for index in map.rooms.indices where found == nil {
            let inner = Set(map.neighbours(of: index).map(\.door.id))
            let outer = map.doors[index].filter { !inner.contains($0.id) && !gateIDs.contains($0.id) }
            if let entrance = outer.first(where: { $0.kind == .door }) ?? outer.first {
                found = (index, entrance, entrance.start, entrance.end)
                break
            }
        }
        if found == nil {
            for index in map.rooms.indices {
                if let entrance = map.entrance(of: index) {
                    found = (index, entrance, entrance.start, entrance.end)
                    break
                }
            }
        }
        if found == nil {
            var best = 0.0
            for (index, room) in map.rooms.enumerated() {
                for part in WalkMap.solidParts(of: room.plan) {
                    let length = part.0.distance(to: part.1)
                    guard length > best, length > 0.5 else { continue }
                    let middle = (part.0 + part.1) * 0.5
                    let unit = (part.1 - part.0) * (1 / length)
                    var side = PlanPoint(x: -unit.y, y: unit.x)
                    if room.plan.contains(middle + side * 0.3) { side = side * -1 }
                    guard map.room(at: middle + side * 0.6) == nil else { continue }
                    best = length
                    found = (index, nil, part.0, part.1)
                }
            }
        }
        guard let exit = found else { return nil }
        let span = exit.z - exit.a
        let length = max(1e-9, span.length)
        let tangent = span * (1 / length)
        let middle = (exit.a + exit.z) * 0.5
        var normal = PlanPoint(x: -tangent.y, y: tangent.x)
        if map.rooms[exit.room].plan.contains(middle + normal * 0.3) { normal = normal * -1 }
        let side = PlanPoint(x: normal.y, y: -normal.x)
        door = exit.door
        room = exit.room
        garageDoors = gates.filter { $0.id != exit.door?.id }
        center = middle
        out = normal
        along = side
        doorWidth = exit.door == nil ? 0.9 : min(max(length, 0.7), 2.4)
        let b = map.bounds
        house = b

        // Участок: вокруг дома — 7 м, перед входом — ещё 6 м.
        var p = (minX: b.minX - 7, minY: b.minY - 7, maxX: b.maxX + 7, maxY: b.maxY + 7)
        if normal.x > 0.3 { p.maxX += 6 * normal.x } else if normal.x < -0.3 { p.minX += 6 * normal.x }
        if normal.y > 0.3 { p.maxY += 6 * normal.y } else if normal.y < -0.3 { p.minY += 6 * normal.y }
        plot = p

        var reach = Double.infinity
        if normal.x > 1e-6 { reach = min(reach, (p.maxX - middle.x) / normal.x) } else if normal.x < -1e-6 { reach = min(reach, (p.minX - middle.x) / normal.x) }
        if normal.y > 1e-6 { reach = min(reach, (p.maxY - middle.y) / normal.y) } else if normal.y < -1e-6 { reach = min(reach, (p.minY - middle.y) / normal.y) }
        frontReach = reach.isFinite ? max(6, reach) : 12

        // Дом вдоль фасада: проекции углов габарита.
        let corners = [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
        let offsets = corners.map { ($0 - middle).dot(side) }
        sideMin = offsets.min() ?? -3
        sideMax = offsets.max() ?? 3

        // Терраса у входа; во внутреннем углу дома — сдвигаем или сужаем, чтобы не заходила в комнаты.
        let thickness = WalkSite.wallThickness
        func deck(_ shift: Double, _ width: Double, _ depth: Double) -> [PlanPoint] {
            let base = middle + side * shift + normal * thickness
            let left = base - side * (width / 2), right = base + side * (width / 2)
            return [left, right, right + normal * depth, left + normal * depth]
        }
        func free(_ quad: [PlanPoint]) -> Bool {
            for u in [0.0, 0.25, 0.5, 0.75, 1.0] {
                for v in [0.2, 0.4, 0.6, 0.8, 1.0] {
                    let near = quad[0] + (quad[1] - quad[0]) * u
                    let far = quad[3] + (quad[2] - quad[3]) * u
                    let q = near + (far - near) * v
                    if map.room(at: q) != nil || map.clearance(q) < 0.3 { return false }
                }
            }
            return true
        }
        let options: [(shift: Double, width: Double, depth: Double)] = [
            (0, 5.2, 3.6), (1.3, 5.2, 3.6), (-1.3, 5.2, 3.6), (0, 3.8, 3.2), (1.0, 3.8, 3.2), (-1.0, 3.8, 3.2), (0, 2.8, 2.6),
        ]
        var chosen = deck(0, max(1.8, length + 0.8), 2.2)
        for option in options {
            let quad = deck(option.shift, option.width, option.depth)
            if free(quad) { chosen = quad; break }
        }
        terrace = chosen
    }

    // MARK: Ворота гаража

    /// Наружная дверь — ворота гаража: шире 1,9 м в комнате «Гараж»; шире 2,3 м — в складе, мастерской или
    /// комнате, чей тип не понять ни по имени, ни по мебели. Снаружи у них закрытое секционное полотно и въезд,
    /// а не распахнутая створка. Широкая дверь гостиной, кухни, спальни и раздвижная, балконная или в пенал —
    /// выход на террасу, не ворота.
    static func isGarageDoor(_ door: PlanSegment, room: WalkRoom) -> Bool {
        guard door.kind == .door else { return false }
        if let kind = door.door?.kind, kind == .sliding || kind == .balcony || kind == .pocket { return false }
        let width = door.length
        let roomKind = RoomKind.fromScan(room.plan) ?? RoomKind.keyword(room.name)
        if roomKind == .garage { return width >= 1.9 }
        return width >= 2.3 && (roomKind == nil || roomKind == .warehouse)
    }

    /// Все ворота гаражей плана: двери‑ворота, по одну сторону которых нет ни одной комнаты.
    static func garageDoors(in map: WalkMap) -> [PlanSegment] {
        var out: [PlanSegment] = []
        for (index, room) in map.rooms.enumerated() {
            for door in map.doors[index] where isGarageDoor(door, room: room) {
                let length = door.length
                guard length > 1e-6 else { continue }
                let middle = (door.start + door.end) * 0.5
                let unit = (door.end - door.start) * (1 / length)
                let normal = PlanPoint(x: -unit.y, y: unit.x)
                guard map.room(at: middle + normal * 0.45) == nil || map.room(at: middle - normal * 0.45) == nil else { continue }
                out.append(door)
            }
        }
        return out
    }

    /// Двери на улицу: не ведут в другую комнату и не ворота гаража.
    static func exits(in map: WalkMap) -> [PlanSegment] {
        let gates = Set(garageDoors(in: map).map(\.id))
        return map.rooms.indices.flatMap { index -> [PlanSegment] in
            let inner = Set(map.neighbours(of: index).map(\.door.id))
            return map.doors[index].filter { $0.kind == .door && !inner.contains($0.id) && !gates.contains($0.id) }
        }
    }

    // MARK: Размеры

    var terraceWidth: Double { terrace[0].distance(to: terrace[1]) }
    var terraceDepth: Double { terrace[0].distance(to: terrace[3]) }
    var terraceCenter: PlanPoint { (terrace[0] + terrace[1] + terrace[2] + terrace[3]) * 0.25 }
    var houseCenter: PlanPoint { PlanPoint(x: (house.minX + house.maxX) / 2, y: (house.minY + house.maxY) / 2) }
    /// Калитка: на линии забора напротив входа.
    var gate: PlanPoint { center + out * frontReach }
    /// Откуда смотреть на фасад: дом виден целиком, но не дальше забора.
    var facadeDistance: Double {
        let width = sideMax - sideMin
        return min(frontReach - 1.6, max(7.5, width * 0.8 + 2))
    }

    // MARK: Где мы

    func contains(_ p: PlanPoint, inset: Double = WalkSite.fenceInset) -> Bool {
        p.x >= plot.minX + inset && p.x <= plot.maxX - inset && p.y >= plot.minY + inset && p.y <= plot.maxY - inset
    }

    func clamped(_ p: PlanPoint, inset: Double = WalkSite.fenceInset + 0.2) -> PlanPoint {
        PlanPoint(x: min(max(p.x, plot.minX + inset), plot.maxX - inset), y: min(max(p.y, plot.minY + inset), plot.maxY - inset))
    }

    func onTerrace(_ p: PlanPoint) -> Bool { PlanMath.contains(terrace, p) }

    /// Точно на улице: не в комнате и не в щели между комнатами (перегородка, дверной проём внутри дома).
    func isStreet(_ p: PlanPoint, map: WalkMap) -> Bool {
        guard map.room(at: p) == nil else { return false }
        for room in map.rooms {
            let outline = room.plan.outline
            for index in outline.indices {
                if PlanMath.distance(p, toSegment: outline[index], outline[(index + 1) % outline.count]) < 0.35 { return false }
            }
        }
        return true
    }

    /// В дверном проёме (в толщине стены и рядом): здесь к стене можно ближе — иначе не выйти.
    func inPassage(_ q: PlanPoint, map: WalkMap) -> Bool {
        let closed = Set(garageDoors.map(\.id))
        for doors in map.doors {
            for item in doors where !closed.contains(item.id) {
                let d = item.end - item.start
                let length = d.length
                guard length > 0.45 else { continue }
                let unit = d * (1 / length)
                let s = (q - item.start).dot(unit)
                let off = abs((q - item.start).cross(unit))
                let edge = min(0.2, length * 0.22)
                if s > edge, s < length - edge, off < WalkSite.standoff + 0.06 { return true }
            }
        }
        return false
    }

    // MARK: Ходьба

    /// Шаг с учётом стен, как WalkMap.move, плюс улица: снаружи к стене дома не ближе её толщины, за забор не выйти,
    /// через дверной проём — свободно в обе стороны.
    func move(in map: WalkMap, from p: PlanPoint, by d: PlanPoint) -> PlanPoint {
        guard d.length > 1e-9 else { return p }
        let here = map.clearance(p)
        let wasInPlot = contains(p)
        func ok(_ q: PlanPoint) -> Bool {
            guard map.clearPath(p, q) else { return false }
            // Закрытые ворота гаража — как стена: насквозь не пройти и ближе стены не подойти (отойти — можно).
            for gate in garageDoors {
                if PlanMath.segmentsCross(p, q, gate.start, gate.end) { return false }
                let gap = PlanMath.distance(q, toSegment: gate.start, gate.end)
                let limit = map.room(at: q) != nil ? WalkMap.radius : WalkSite.standoff
                if gap < limit && gap < PlanMath.distance(p, toSegment: gate.start, gate.end) - 1e-9 { return false }
            }
            if wasInPlot && !contains(q) { return false }
            let c = map.clearance(q)
            if map.room(at: q) != nil { return c >= WalkMap.radius || c > here + 1e-6 }
            if inPassage(q, map: map) { return true }
            return c >= WalkSite.standoff || c > here + 1e-6
        }
        var candidates = [p + d]
        let aim = p + d
        if let wall = map.blockers.min(by: { PlanMath.distance(aim, toSegment: $0.0, $0.1) < PlanMath.distance(aim, toSegment: $1.0, $1.1) }) {
            let t = wall.1 - wall.0
            if t.length > 1e-9 {
                let unit = t * (1 / t.length)
                candidates.append(p + unit * d.dot(unit))
            }
        }
        candidates.append(PlanPoint(x: p.x + d.x, y: p.y))
        candidates.append(PlanPoint(x: p.x, y: p.y + d.y))
        for q in candidates where q.distance(to: p) > 1e-9 && ok(q) { return q }
        return p
    }

    /// Можно ли встать в эту точку улицы (для перехода касанием): на участке и не в стене.
    func standable(_ p: PlanPoint, map: WalkMap) -> Bool {
        guard map.room(at: p) == nil, contains(p) else { return false }
        guard garageDoors.allSatisfy({ PlanMath.distance(p, toSegment: $0.start, $0.end) >= WalkSite.standoff }) else { return false }
        return map.clearance(p) >= WalkSite.standoff || inPassage(p, map: map)
    }

    // MARK: Остановки

    private func yaw(from p: PlanPoint, to q: PlanPoint, fallback: Double) -> Double {
        let d = q - p
        return d.length > 0.05 ? atan2(d.y, d.x) : fallback
    }

    /// Где встать и куда смотреть на остановке.
    func pose(_ stop: WalkStop, map: WalkMap) -> WalkPose {
        let outYaw = atan2(out.y, out.x)
        switch stop {
        case .inside:
            // Самая большая комната: из её середины — к выходу.
            let index = map.rooms.indices.max { map.rooms[$0].area < map.rooms[$1].area } ?? room
            let p = map.rooms[index].label
            return WalkPose(x: p.x, y: p.y, yaw: yaw(from: p, to: center, fallback: outYaw), pitch: -0.04)
        case .door:
            // Перед выходом внутри комнаты, лицом к двери.
            var p = center - out * 1.1
            if !map.rooms[room].plan.contains(p) || map.clearance(p) < WalkMap.radius { p = center - out * 0.55 }
            if !map.rooms[room].plan.contains(p) { p = map.rooms[room].label }
            return WalkPose(x: p.x, y: p.y, yaw: yaw(from: p, to: center, fallback: outYaw), pitch: -0.02)
        case .porch:
            // Сразу за дверью, лицом во двор.
            let p = center + out * (WalkSite.wallThickness + 1.3)
            return WalkPose(x: p.x, y: p.y, yaw: outYaw, pitch: -0.02)
        case .terrace:
            // У дальнего края террасы, вполоборота к дому: видно и мебель, и вход.
            let p = terrace[3] + (terrace[1] - terrace[3]) * 0.2
            let target = terrace[0] + (terrace[1] - terrace[0]) * 0.65
            return WalkPose(x: p.x, y: p.y, yaw: yaw(from: p, to: target, fallback: outYaw + .pi), pitch: -0.03)
        case .facade:
            let p = clamped(center + out * facadeDistance)
            return WalkPose(x: p.x, y: p.y, yaw: yaw(from: p, to: center, fallback: outYaw + .pi), pitch: 0.07)
        case .yard:
            // Из угла участка: дом, терраса и двор в одном кадре.
            let wide = sideMax + 3.5 <= -sideMin + 3.5 ? sideMax + 3.5 : sideMin - 3.5
            let p = clamped(center + out * (frontReach - 2.2) + along * wide)
            return WalkPose(x: p.x, y: p.y, yaw: yaw(from: p, to: houseCenter, fallback: outYaw + .pi), pitch: 0.05)
        }
    }

    /// Точки съёмки улицы для «Живого рендера 360°»: перед фасадом, сбоку у террасы и за домом.
    func renderSpots(map: WalkMap) -> [PlanPoint] {
        let front = clamped(center + out * min(frontReach - 2, 7))
        let width = sideMax - sideMin
        let sideShift = (sideMax + sideMin) / 2 + (width / 2 + 3.5)
        let diagonal = clamped(center + out * 3.2 + along * sideShift)
        let depth = max(house.maxX - house.minX, house.maxY - house.minY)
        let back = clamped(center - out * (depth + 3.5) + along * ((sideMax + sideMin) / 2 - (width / 2 + 2)))
        return [front, diagonal, back].filter { map.room(at: $0) == nil && map.clearance($0) >= WalkSite.standoff }
    }
}

// MARK: - Маршрут «изнутри — наружу»

/// Шаги маршрута для новичка: осмотреться, подойти к двери, выйти, терраса, фасад, двор.
enum WalkGoal: Int, CaseIterable, Identifiable {
    case look, door, exit, terrace, facade, yard
    var id: Int { rawValue }

    /// К какой остановке вести «Проводите меня» для этого шага.
    var stop: WalkStop {
        switch self {
        case .look: return .inside
        case .door: return .door
        case .exit: return .porch
        case .terrace: return .terrace
        case .facade: return .facade
        case .yard: return .yard
        }
    }

    /// Шаг пройден? `turned` — сколько всего повернули взгляд (рад), `walked` — сколько прошли (м) с начала шага.
    static func reached(_ goal: WalkGoal, pose: WalkPose, site: WalkSite, map: WalkMap, turned: Double, walked: Double) -> Bool {
        let p = pose.point
        let outside = site.isStreet(p, map: map)
        let forward = (p - site.center).dot(site.out)
        let sideways = (p - site.center).dot(site.along)
        switch goal {
        case .look:
            return turned > 1.2 || walked > 1.2 || outside
        case .door:
            return outside || (map.room(at: p) == site.room && p.distance(to: site.center) < 1.6)
        case .exit:
            return outside && forward > WalkSite.wallThickness + 0.45
        case .terrace:
            // Прошли по террасе и оглянулись на дом.
            return outside && forward > min(1.8, site.terraceDepth * 0.6) && pose.direction.dot(site.out) < -0.3
        case .facade:
            guard outside, forward > min(5.5, site.facadeDistance * 0.7) else { return false }
            let toHouse = site.center - p
            let length = max(1e-9, toHouse.length)
            return pose.direction.dot(toHouse * (1 / length)) > 0.55
        case .yard:
            guard outside else { return false }
            return sideways > site.sideMax + 1.5 || sideways < site.sideMin - 1.5 || forward < -1
        }
    }

    /// Первый непройденный шаг после `done` шагов; nil — маршрут пройден.
    static func next(after done: Int) -> WalkGoal? { WalkGoal(rawValue: done) }
}
