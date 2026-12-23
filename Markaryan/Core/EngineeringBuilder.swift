import Foundation

// MARK: - Инженерные сети: комнаты объекта, трассы между комнатами, электрика, слаботочка и щит.
// Точки розеток, выключателей и света — прежний `ElectricPlanner` каждой комнаты (он не меняется); здесь они
// собираются в группы щита всего объекта и соединяются трассами: от щита вверх в зону 150 мм под потолком, вдоль стен,
// в соседнюю комнату — сквозь стену над дверью, к точке — строго вертикально. Свет одной группы — шлейфом.

// MARK: Комнаты объекта

enum EngLayout {
    /// Комнаты объекта в координатах объекта: квартира со скана — как стоят на самом деле (как «Квартира целиком»:
    /// самая длинная стена по оси x, начало в углу), остальные комнаты — в ряд справа с зазором 0,8 м.
    static func rooms(_ plans: [FloorPlan]) -> [EngRoom] {
        let prepared = plans.sorted { $0.createdAt < $1.createdAt }.map(prepare)
        var out: [EngRoom] = []
        var placed = Set<UUID>()
        if let apartment = Apartment.group(prepared).max(by: { $0.rooms.count < $1.rooms.count }), apartment.rooms.count > 1 {
            // Шаг 1: комната на своём месте в скане; шаг 2: поворот всей квартиры; шаг 3: сдвиг к началу.
            let first = apartment.rooms.map { room -> (plan: FloorPlan, turn: Double, shift: PlanPoint) in
                let placement = room.placement ?? .identity
                let shift = PlanPoint(x: placement.x, y: placement.y)
                return (room.moved(turn: placement.rotation, shift: shift), placement.rotation, shift)
            }
            let longest = first.flatMap { $0.plan.walls }.max { $0.length < $1.length }
            let angle = longest.map { -atan2($0.end.y - $0.start.y, $0.end.x - $0.start.x) } ?? 0
            let turned = first.map { $0.plan.moved(turn: angle, shift: PlanPoint(x: 0, y: 0)) }
            let boxes = turned.map(\.bounds)
            let minX = boxes.map(\.minX).min() ?? 0, minY = boxes.map(\.minY).min() ?? 0
            let corner = PlanPoint(x: -minX, y: -minY)
            for (index, room) in apartment.rooms.enumerated() {
                let plan = turned[index].moved(turn: 0, shift: corner)
                let c = cos(angle), s = sin(angle)
                let s1 = first[index].shift
                let shift = PlanPoint(x: s1.x * c - s1.y * s + corner.x, y: s1.x * s + s1.y * c + corner.y)
                out.append(make(original: room, plan: plan, turn: first[index].turn + angle, shift: shift))
                placed.insert(room.id)
            }
        }
        var cursor = out.flatMap(\.outline).map(\.x).max().map { $0 + 0.8 } ?? 0
        for plan in prepared where !placed.contains(plan.id) && plan.outline.count >= 3 {
            let b = plan.bounds
            guard b.maxX - b.minX > 0.3, b.maxY - b.minY > 0.3 else { continue }
            let shift = PlanPoint(x: cursor - b.minX, y: -b.minY)
            out.append(make(original: plan, plan: plan.moved(turn: 0, shift: shift), turn: 0, shift: shift))
            cursor += (b.maxX - b.minX) + 0.8
        }
        return out
    }

    /// Только выбранный вариант дизайна, уже вписанный в комнату (как на чертежах и в смете).
    static func prepare(_ plan: FloorPlan) -> FloorPlan {
        var copy = plan
        copy.proposals = plan.chosenProposal.map { [$0.placed(in: plan)] } ?? []
        return copy
    }

    private static func make(original: FloorPlan, plan: FloorPlan, turn: Double, shift: PlanPoint) -> EngRoom {
        let kind = RoomKind.detect(plan: original, proposal: original.chosenProposal)
        return EngRoom(id: original.id, name: original.name, kind: kind, level: original.level ?? 0, plan: plan,
                       furniture: plan.chosenProposal?.furniture ?? [], turn: turn, shift: shift, label: labelPoint(plan))
    }

    /// Точка для подписи комнаты: середина, если она внутри и не у стены, иначе — самая далёкая от стен точка сетки.
    static func labelPoint(_ plan: FloorPlan) -> PlanPoint {
        let outline = plan.outline
        let b = plan.bounds
        let middle = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        func clearance(_ p: PlanPoint) -> Double {
            outline.indices.map { PlanMath.distance(p, toSegment: outline[$0], outline[($0 + 1) % outline.count]) }.min() ?? 0
        }
        if PlanMath.contains(outline, middle), clearance(middle) > 0.5 { return middle }
        var best = (point: middle, clearance: -1.0)
        for i in 0...12 {
            for j in 0...12 {
                let p = PlanPoint(x: b.minX + (b.maxX - b.minX) * Double(i) / 12, y: b.minY + (b.maxY - b.minY) * Double(j) / 12)
                guard PlanMath.contains(outline, p) else { continue }
                let value = clearance(p)
                if value > best.clearance { best = (p, value) }
            }
        }
        return best.point
    }
}

// MARK: Трассы между комнатами

/// Путь по этажу: вдоль стен своей комнаты, в соседнюю — через стену у двери (кабель — над проёмом, трубы в стяжке —
/// под порогом). Комнаты связаны дверями и проёмами, которые видны из обеих комнат.
struct EngRouter {
    struct Link {
        let a: Int
        let b: Int
        /// Середина проёма на контуре комнаты `a` и на контуре комнаты `b`.
        let pointA: PlanPoint
        let pointB: PlanPoint
        /// Верх проёма от пола, м.
        let top: Double
    }

    let rooms: [EngRoom]
    let links: [Link]
    /// Стояки и вертикальные трубы по комнатам (индекс комнаты → точки): кабель обходит их другой стороной комнаты.
    var obstacles: [Int: [PlanPoint]] = [:]
    /// Двери, которые не ведут в другую комнату этого плана (вход, балкон, двор).
    let outerDoors: [(room: Int, door: PlanSegment)]
    /// Длина пути вдоль стен между концами связей одной комнаты (индексы — концы: 2k — в `a`, 2k+1 — в `b`).
    private let between: [[Double]]

    init(rooms: [EngRoom]) {
        self.rooms = rooms
        var links: [Link] = []
        var linked = Set<UUID>()
        for i in rooms.indices {
            for j in rooms.indices where j > i {
                for door in rooms[i].plan.doors {
                    let mid = (door.start + door.end) * 0.5
                    let candidates = rooms[j].plan.doors.filter { !linked.contains($0.id) }
                    guard let other = candidates.min(by: { (($0.start + $0.end) * 0.5).distance(to: mid) < (($1.start + $1.end) * 0.5).distance(to: mid) }) else { continue }
                    let otherMid = (other.start + other.end) * 0.5
                    guard otherMid.distance(to: mid) < 0.6, !linked.contains(door.id) else { continue }
                    linked.insert(door.id)
                    linked.insert(other.id)
                    links.append(Link(a: i, b: j, pointA: MEPGeometry.project(mid, on: rooms[i].outline).point,
                                      pointB: MEPGeometry.project(otherMid, on: rooms[j].outline).point,
                                      top: min(door.height + (door.elevation ?? 0), other.height + (other.elevation ?? 0))))
                }
            }
        }
        self.links = links
        var outer: [(room: Int, door: PlanSegment)] = []
        for (index, room) in rooms.enumerated() {
            for door in room.plan.doors where !linked.contains(door.id) && door.kind == .door { outer.append((index, door)) }
        }
        outerDoors = outer
        var ends: [(room: Int, point: PlanPoint)] = []
        for link in links { ends.append((link.a, link.pointA)); ends.append((link.b, link.pointB)) }
        var costs = Array(repeating: Array(repeating: Double.infinity, count: ends.count), count: ends.count)
        for p in ends.indices {
            for q in ends.indices where ends[p].room == ends[q].room {
                costs[p][q] = p == q ? 0 : MEPGeometry.length(MEPGeometry.alongWalls(from: ends[p].point, to: ends[q].point, outline: rooms[ends[p].room].outline))
            }
        }
        between = costs
    }

    func index(of id: UUID?) -> Int? { id.flatMap { id in rooms.firstIndex { $0.id == id } } }

    /// Путь вдоль стен одной комнаты: короче, но не мимо стояка (ближе 15 см), если другой стороной можно.
    func walls(from start: PlanPoint, to end: PlanPoint, room k: Int, avoid: Bool) -> [PlanPoint] {
        let outline = rooms[k].outline
        let paths = MEPGeometry.wallPaths(from: start, to: end, outline: outline)
        guard paths.count == 2 else { return paths.first ?? [start, end] }
        let shorter = MEPGeometry.length(paths[0]) <= MEPGeometry.length(paths[1]) ? 0 : 1
        guard avoid, let points = obstacles[k], !points.isEmpty else { return paths[shorter] }
        func blocked(_ path: [PlanPoint]) -> Bool {
            zip(path, path.dropFirst()).contains { a, b in
                points.contains { MEPGeometry.distance($0, toSegment: a, b) < 0.15 && $0.distance(to: start) > 0.2 && $0.distance(to: end) > 0.2 }
            }
        }
        if blocked(paths[shorter]) && !blocked(paths[1 - shorter]) { return paths[1 - shorter] }
        return paths[shorter]
    }

    /// Путь от точки комнаты `a` до точки комнаты `b`: точки поворота на плане (концы — проекции на стены).
    /// `avoid` — обходить стояки (кабель); трубам в стяжке — не нужно. nil — комнаты не связаны дверями.
    func path(from start: PlanPoint, in a: Int, to end: PlanPoint, in b: Int, avoid: Bool = true) -> [PlanPoint]? {
        guard rooms.indices.contains(a), rooms.indices.contains(b) else { return nil }
        if a == b { return self.walls(from: start, to: end, room: a, avoid: avoid) }
        // Узлы: 0 — начало, 1…2L — концы связей, последний — конец.
        let count = links.count * 2 + 2
        let last = count - 1
        func room(_ k: Int) -> Int {
            if k == 0 { return a }
            if k == last { return b }
            let link = links[(k - 1) / 2]
            return (k - 1) % 2 == 0 ? link.a : link.b
        }
        func point(_ k: Int) -> PlanPoint {
            if k == 0 { return start }
            if k == last { return end }
            let link = links[(k - 1) / 2]
            return (k - 1) % 2 == 0 ? link.pointA : link.pointB
        }
        func cost(_ p: Int, _ q: Int) -> Double {
            if p > 0 && p < last && q > 0 && q < last { return between[p - 1][q - 1] }
            return MEPGeometry.length(MEPGeometry.alongWalls(from: point(p), to: point(q), outline: rooms[room(p)].outline))
        }
        var distance = Array(repeating: Double.infinity, count: count)
        var previous = Array(repeating: -1, count: count)
        var done = Array(repeating: false, count: count)
        distance[0] = 0
        while true {
            var current = -1
            for k in 0..<count where !done[k] && distance[k] < .infinity && (current < 0 || distance[k] < distance[current]) { current = k }
            guard current >= 0 else { break }
            if current == last { break }
            done[current] = true
            var next: [(Int, Double)] = []
            if current > 0 && current < last {
                let partner = (current - 1) % 2 == 0 ? current + 1 : current - 1
                let link = links[(current - 1) / 2]
                next.append((partner, link.pointA.distance(to: link.pointB)))
            }
            for k in 0..<count where k != current && !done[k] && room(k) == room(current) {
                next.append((k, cost(current, k)))
            }
            for (k, cost) in next where distance[current] + cost < distance[k] {
                distance[k] = distance[current] + cost
                previous[k] = current
            }
        }
        guard distance[last] < .infinity else { return nil }
        var chain = [last]
        while let head = chain.first, head != 0 {
            let back = previous[head]
            guard back >= 0 else { return nil }
            chain.insert(back, at: 0)
        }
        var points: [PlanPoint] = []
        for k in 1..<chain.count {
            let p = chain[k - 1], q = chain[k]
            if room(p) != room(q) {
                if points.isEmpty { points.append(point(p)) }
                points.append(point(q))
            } else {
                let piece = self.walls(from: point(p), to: point(q), room: room(p), avoid: avoid)
                points += points.isEmpty ? piece : Array(piece.dropFirst())
            }
        }
        return MEPGeometry.dedupe(points)
    }
}

// MARK: Геометрия стен

enum EngWalls {
    /// Сторона контура, ближайшая к точке: начало, единичное направление и внутренняя нормаль (в комнату).
    static func side(at p: PlanPoint, in room: EngRoom) -> (start: PlanPoint, end: PlanPoint, direction: PlanPoint, inward: PlanPoint, t: Double)? {
        let outline = room.outline
        guard outline.count >= 3 else { return nil }
        let hit = MEPGeometry.project(p, on: outline)
        let a = outline[hit.side], b = outline[(hit.side + 1) % outline.count]
        let length = a.distance(to: b)
        guard length > 1e-6 else { return nil }
        let direction = (b - a) * (1 / length)
        var inward = PlanPoint(x: -direction.y, y: direction.x)
        let middle = (a + b) * 0.5
        if !room.contains(middle + inward * 0.05) { inward = inward * -1 }
        return (a, b, direction, inward, hit.t * length)
    }

    /// Точка на той же стене в `offset` метрах вдоль неё (в пределах стены, не в проёме); nil — места нет.
    static func along(_ p: PlanPoint, by offset: Double, in room: EngRoom, avoid extra: [PlanPoint] = []) -> PlanPoint? {
        guard let wall = EngWalls.side(at: p, in: room) else { return nil }
        let length = wall.start.distance(to: wall.end)
        for sign in [1.0, -1.0] {
            let t = wall.t + offset * sign
            guard t >= 0.15, t <= length - 0.15 else { continue }
            let q = wall.start + wall.direction * t
            let openings = room.plan.doors + room.plan.windows
            if openings.contains(where: { MEPGeometry.distance(q, toSegment: $0.start, $0.end) < 0.12 }) { continue }
            if extra.contains(where: { $0.distance(to: q) < 0.1 }) { continue }
            return q
        }
        return nil
    }
}

// MARK: - Электрика и слаботочка

enum EngElectric {
    static let lightCable = "ВВГнг(А)‑LS 3×1,5"
    static let socketCable = "ВВГнг(А)‑LS 3×2,5"
    static let powerCable = "ВВГнг(А)‑LS 3×6"
    static let utp = "UTP cat.5e"
    static let coax = "RG‑6 (75 Ом)"
    static let signal = "КСПВ 4×0,5"
    /// Высота щита (практика: низ 1,4–1,7 м, середина ~1,6 м).
    static let panelHeight = MEPNorms.panelHeight
    /// Зона горизонтальных трасс под потолком (рекомендация), слаботочка — на 100 мм ниже силовой.
    static let zone = MEPNorms.cableZone
    static let lowZone = MEPNorms.cableZone + 0.1
    /// Розеток на группу и групп на одно УЗО (рекомендация).
    static let socketsPerGroup = 10
    static let groupsPerRCD = 3
    /// Светильников на группу освещения (рекомендация).
    static let lightsPerGroup = 20

    /// Длительно допустимый ток медного трёхжильного кабеля при скрытой прокладке, А — по ПУЭ, табл. 1.3.4
    /// (один трёхжильный в трубе), с округлением вниз.
    static func ampacity(_ section: Double) -> Int {
        switch section {
        case ..<1.6: return 15
        case ..<2.6: return 21
        case ..<4.1: return 27
        case ..<6.1: return 34
        case ..<10.1: return 50
        default: return 70
        }
    }

    static func cable(_ section: Double) -> String {
        section < 2 ? lightCable : (section < 4 ? socketCable : powerCable)
    }

    /// Ближайший типовой номинал не меньше `current`, А.
    static func standard(_ current: Double, ratings: [Int] = [16, 20, 25, 32, 40, 50, 63, 80, 100]) -> Int {
        ratings.first { Double($0) >= current - 1e-9 } ?? (ratings.last ?? 100)
    }

    /// Назначение группы по названию группы `ElectricPlanner` (названия — константы планировщика).
    static func duty(circuitTitle title: String, room: EngRoom) -> EngCircuit.Duty {
        switch title {
        case "Освещение": return .lighting
        case "Розетки санузла IP44": return .bathroom
        case "Кухня: рабочая зона": return .kitchen
        case "Варочная панель": return .hob
        case "Духовой шкаф": return .oven
        case "Посудомоечная машина": return .dishwasher
        case "Стиральная машина": return .washer
        case "Водонагреватель": return .boiler
        default:
            if room.wet { return .bathroom }
            return room.kind == .kitchen ? .kitchen : .sockets
        }
    }

    /// Точки электрики всех комнат (без групп щита): из `ElectricPlanner`, плюс кондиционеры и тёплый пол.
    /// `duties` — назначение каждой точки для групп щита, `wet` — точки санузлов (и выключатель санузла снаружи).
    static func devices(rooms: [EngRoom], options: EngineeringOptions, gas: Bool)
        -> (devices: [EngDevice], duties: [String: EngCircuit.Duty], wet: Set<String>) {
        var devices: [EngDevice] = []
        var duties: [String: EngCircuit.Duty] = [:]
        var wet = Set<String>()
        for room in rooms {
            let electric = ElectricPlanner.plan(for: room.plan, proposal: room.plan.chosenProposal, room: room.kind)
            var counters: [String: Int] = [:]
            let prefix = room.id.uuidString
            for point in electric.points {
                // Сетка споточников через 1,2 м — заготовка экрана комнаты; общий свет схемы — свой, ниже.
                if point.kind == .ceilingLight && point.purpose == "общий свет" { continue }
                var kind = EngDevice.Kind(rawValue: point.kind.rawValue) ?? .socket
                let title = electric.circuits.first { $0.number == point.circuit }?.title ?? ""
                var role = EngElectric.duty(circuitTitle: title, room: room)
                var purpose = point.purpose
                // Газовая плита: силовая линия 32 А не нужна — розетка для розжига на кухонной группе.
                if gas && role == .hob {
                    kind = .socket
                    role = .kitchen
                    purpose = "розжиг газовой плиты"
                }
                if point.kind.isLight || point.kind.isSwitch { role = .lighting }
                let n = counters[kind.rawValue, default: 0] + 1
                counters[kind.rawValue] = n
                var device = EngDevice(id: "\(prefix)-\(kind.rawValue)-\(n)", kind: kind, roomID: room.id, level: room.level,
                                       position: point.position, height: point.height, facing: point.wall == nil ? nil : point.facing,
                                       purpose: purpose, movable: true, wall: point.wall)
                if kind == .wetSocket { device.detail = "IP44" }
                // Выключатель санузла снаружи у двери — на стене соседней комнаты: трасса идёт оттуда.
                if point.kind.isSwitch, let neighbour = outside(point.position, facing: point.facing, from: room, rooms: rooms) {
                    device = EngDevice(id: device.id, kind: kind, roomID: neighbour.id, level: room.level,
                                       position: MEPGeometry.project(point.position, on: neighbour.outline).point, height: point.height,
                                       facing: point.facing, purpose: purpose, movable: true, wall: point.wall)
                }
                // Точка на стене не в проёме: у двери рядом может начинаться окно в пол — сдвиг к ближайшему месту стены.
                if !device.onCeiling, let host = rooms.first(where: { $0.id == device.roomID }) {
                    device.position = clearOfOpenings(device.position, in: host)
                }
                devices.append(device)
                duties[device.id] = role
                if room.wet { wet.insert(device.id) }
            }
            // Общий свет: по назначению и площади комнаты (люстра или 2–6 светильников рядами).
            let general = generalLights(room: room)
            for (index, spot) in general.enumerated() {
                let id = "\(prefix)-light-\(index + 1)"
                devices.append(EngDevice(id: id, kind: .ceilingLight, roomID: room.id, level: room.level, position: spot, height: room.ceiling,
                                         purpose: general.count == 1 ? "основной свет" : "общий свет", movable: true))
                duties[id] = .lighting
                if room.wet { wet.insert(id) }
            }
            // Кондиционер: из дизайна («кондиционер», «сплит»), или подготовка трассы в жилых комнатах.
            let units = room.furniture.filter { item in
                let n = item.name.lowercased()
                return item.model == "ac" || ["кондиционер", "сплит", "air conditioner"].contains { n.contains($0) }
            }
            var acSpots: [PlanPoint] = units.map { PlanPoint(x: $0.x, y: $0.y) }
            if acSpots.isEmpty && options.airConditioners && room.living, let window = room.plan.windows.max(by: { $0.length < $1.length }) {
                // Внутренний блок — на стене с окном, сбоку от окна.
                acSpots = [window.end + (window.end - window.start) * (0.35 / max(window.length, 0.01))]
            }
            for (index, spot) in acSpots.enumerated() {
                let wallPoint = MEPGeometry.project(spot, on: room.outline).point
                let id = "\(prefix)-acSocket-\(index + 1)"
                devices.append(EngDevice(id: id, kind: .acSocket, roomID: room.id, level: room.level, position: wallPoint,
                                         height: max(1.8, room.ceiling - 0.35), facing: EngWalls.side(at: wallPoint, in: room)?.inward,
                                         purpose: "кондиционер", value: 1000, movable: true))
                duties[id] = .airConditioner
            }
            // Электрический тёплый пол в санузле: мат и терморегулятор у выключателя.
            if options.floorHeating && room.wet {
                let area = heatedArea(room)
                guard area >= 1 else { continue }
                let mat = EngDevice(id: "\(prefix)-floorHeating-1", kind: .floorHeating, roomID: room.id, level: room.level, position: room.label,
                                    height: 0, purpose: "тёплый пол", value: area * 150,
                                    detail: String(format: "≈ %.1f м² · %ld Вт", area, Int((area * 150).rounded())).replacingOccurrences(of: ".", with: ","))
                devices.append(mat)
                duties[mat.id] = .floorHeating
                let switchSpot = devices.last(where: { candidate in
                    candidate.kind.isSwitch && duties[candidate.id] == .lighting && room.plan.doors.contains(where: { door in
                        MEPGeometry.distance(candidate.position, toSegment: door.start, door.end) < 0.6 })
                })
                var spot: PlanPoint?
                var host = room
                if let switchSpot, let hostRoom = rooms.first(where: { $0.id == switchSpot.roomID }) {
                    host = hostRoom
                    spot = EngWalls.along(switchSpot.position, by: 0.12, in: hostRoom, avoid: [switchSpot.position])
                }
                if spot == nil, let door = room.plan.doors.first {
                    spot = EngWalls.along(MEPGeometry.project((door.start + door.end) * 0.5, on: room.outline).point, by: door.length / 2 + 0.3, in: room)
                    host = room
                }
                if let spot {
                    let thermostat = EngDevice(id: "\(prefix)-thermostat-1", kind: .thermostat, roomID: host.id, level: room.level, position: spot,
                                               height: ElectricPlanner.switchHeight, facing: EngWalls.side(at: spot, in: host)?.inward,
                                               purpose: "тёплый пол", movable: true)
                    devices.append(thermostat)
                    duties[thermostat.id] = .floorHeating
                    wet.insert(thermostat.id)
                }
                wet.insert(mat.id)
            }
        }
        return (devices, duties, wet)
    }

    /// Комната, которую греет точка тёплого пола: у мата — своя, у терморегулятора — комната его мата
    /// (сам терморегулятор обычно снаружи санузла, у выключателя за дверью).
    static func heatedRoom(of device: EngDevice, in devices: [EngDevice]) -> UUID? {
        guard device.kind == .thermostat else { return device.roomID }
        let matID = device.id.replacingOccurrences(of: "-thermostat-", with: "-floorHeating-")
        return devices.first { $0.id == matID && $0.kind == .floorHeating }?.roomID ?? device.roomID
    }

    /// Общий свет комнаты по назначению и площади (рекомендация; освещённость — СП 52.13330, EN 12464‑1, IES, GB 50034):
    /// жилая комната до 16 м² — одна люстра, до 30 м² — два светильника, до 45 м² — четыре, больше — шесть; санузел —
    /// 1, 2 или 4; прихожая и коридор — один на ~8 м²; гараж, кладовая, техпомещение — один на ~12 м². Ряды — вдоль
    /// длинной стороны, точки — внутри контура (в Г‑образной комнате лишние отбрасываются).
    static func generalLights(room: EngRoom) -> [PlanPoint] {
        let outline = room.outline
        guard outline.count >= 3 else { return [] }
        let area = room.plan.area
        guard area > 0.5 else { return [] }
        var count: Int
        switch room.kind {
        case .bathroom: count = area <= 6 ? 1 : (area <= 12 ? 2 : 4)
        case .hall: count = Int((area / 8).rounded(.up))
        case .garage, .warehouse, .other, .shop: count = Int((area / 12).rounded(.up))
        default: count = area <= 16 ? 1 : (area <= 30 ? 2 : (area <= 45 ? 4 : 6))
        }
        count = min(6, max(1, count))
        if count == 5 { count = 4 }
        let xs = outline.map(\.x), ys = outline.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return [] }
        let wide = maxX - minX >= maxY - minY
        let rows = count >= 4 ? 2 : 1
        let cols = count / rows
        var out: [PlanPoint] = []
        for r in 0..<rows {
            for c in 0..<cols {
                let u = (Double(c) + 0.5) / Double(cols), v = (Double(r) + 0.5) / Double(rows)
                let p = wide ? PlanPoint(x: minX + (maxX - minX) * u, y: minY + (maxY - minY) * v)
                             : PlanPoint(x: minX + (maxX - minX) * v, y: minY + (maxY - minY) * u)
                let gap = MEPGeometry.project(p, on: outline).point.distance(to: p)
                if room.contains(p) && gap >= 0.4 { out.append(p) }
            }
        }
        return out.isEmpty ? [room.label] : out
    }

    /// Высота горизонтальных трасс этажа: 150 мм под потолком (`below` — отступ от потолка); если верх двери или окна
    /// этажа выше этой зоны, трасса идёт над проёмами — у потолка (`raised` — отступ от потолка для такого этажа).
    static func routeHeight(ceiling: Double, rooms: [EngRoom], below: Double, raised: Double) -> Double {
        let base: Double = ceiling - below
        var top: Double = 0
        for room in rooms {
            for door in room.plan.doors {
                let bottom: Double = door.elevation ?? 0
                top = max(top, bottom + door.height)
            }
            for window in room.plan.windows {
                let sill: Double = window.elevation ?? 0.85
                top = max(top, sill + window.height)
            }
        }
        return top > base - 0.05 - 1e-9 ? ceiling - raised : base
    }

    /// Точка на стене вне дверей и окон (не ближе 12 см к проёму): ближайшее свободное место той же стены.
    static func clearOfOpenings(_ p: PlanPoint, in room: EngRoom) -> PlanPoint {
        let openings = room.plan.doors + room.plan.windows
        guard openings.contains(where: { MEPGeometry.distance(p, toSegment: $0.start, $0.end) < 0.12 }) else { return p }
        for step in stride(from: 0.1, through: 3.0, by: 0.05) {
            if let q = EngWalls.along(p, by: step, in: room) { return q }
        }
        return p
    }

    /// Соседняя комната, на стене которой стоит точка «снаружи у двери».
    static func outside(_ p: PlanPoint, facing: PlanPoint, from room: EngRoom, rooms: [EngRoom]) -> EngRoom? {
        guard !room.contains(p) else { return nil }
        let probe = p + facing * 0.12
        return rooms.first { $0.id != room.id && $0.level == room.level && ($0.contains(probe) || $0.contains(p)) }
    }

    /// Площадь под тёплый пол, м²: пол без ванны, душа, унитаза, тумб и стиральной машины, без полосы у стен.
    static func heatedArea(_ room: EngRoom) -> Double {
        let fixed = room.furniture.filter { ["bathtub", "shower", "toilet", "sink", "washer", "storage"].contains($0.model) }
            .reduce(0) { $0 + $1.width * $1.depth }
        return max(0, room.plan.netFloorArea - fixed - room.plan.perimeter * 0.05)
    }

    // MARK: Щит

    /// Место щита: правка человека, деталь «щит» на плане или у входной двери (допущение).
    static func panelSpot(rooms: [EngRoom], routers: [Int: EngRouter], edits: EngineeringEdits) -> (point: PlanPoint, room: EngRoom, assumed: Bool)? {
        guard let firstLevel = rooms.map(\.level).min() else { return nil }
        // Щит переносили: его комната и место в ней; комнаты больше нет — место по умолчанию.
        if let local = edits.panelLocal, let host = rooms.first(where: { $0.id == edits.panelRoom }) {
            return (MEPGeometry.project(host.toObject(local), on: host.outline).point, host, false)
        }
        if let custom = edits.panel {
            let host = rooms.first { $0.contains(custom) }
                ?? rooms.min { MEPGeometry.project(custom, on: $0.outline).point.distance(to: custom) < MEPGeometry.project(custom, on: $1.outline).point.distance(to: custom) }
            if let host { return (MEPGeometry.project(custom, on: host.outline).point, host, false) }
        }
        for room in rooms {
            if let marked = room.plan.features.first(where: { f in
                f.center != nil && ["щит", "panel", "board"].contains { (f.title ?? "").lowercased().contains($0) }
            }), let center = marked.center {
                return (MEPGeometry.project(center, on: room.outline).point, room, false)
            }
        }
        // Входная дверь: дверь первого этажа, которая не ведёт в другую комнату; прихожая — первой.
        let router = routers[firstLevel]
        let outer = (router?.outerDoors ?? []).map { (room: router!.rooms[$0.room], door: $0.door) }
        let entrance = outer.first { $0.room.kind == .hall } ?? outer.first
        if let entrance {
            let door = entrance.door
            let dir = door.end - door.start
            let length = max(dir.length, 1e-6)
            let others = entrance.room.plan.doors.filter { $0.id != door.id } + entrance.room.plan.windows
            for p in [door.start - dir * (0.3 / length), door.end + dir * (0.3 / length)] {
                let point = MEPGeometry.project(p, on: entrance.room.outline).point
                if others.contains(where: { MEPGeometry.distance(point, toSegment: $0.start, $0.end) < 0.2 }) { continue }
                return (point, entrance.room, true)
            }
        }
        guard let room = rooms.first(where: { $0.level == firstLevel }), let corner = room.outline.first else { return nil }
        let point = EngWalls.along(corner, by: 0.4, in: room) ?? corner
        return (point, room, true)
    }

    /// Группы щита, УЗО и вводной: освещение сухих комнат (по этажам, до 20 светильников), свет санузлов
    /// (дифавтомат), розетки по комнатам (до 10 на группу, УЗО на 3 группы), кухня, санузел, отдельные линии.
    static func panel(devices: inout [EngDevice], duties: [String: EngCircuit.Duty], wet: Set<String>, rooms: [EngRoom], kind: ProjectKind,
                      options: EngineeringOptions, spot: (point: PlanPoint, room: EngRoom, assumed: Bool), rules: EngRules = EngRules(.ru)) -> EngPanel {
        struct Group {
            var key: String
            var label: String
            var place: String?
            var part: Int?
            var duty: EngCircuit.Duty
            var level: Int
            var ids: [String]
            var wet: Bool
        }
        let roomByID = Dictionary(rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var groups: [Group] = []
        func add(_ key: String, _ label: String, _ place: String?, _ duty: EngCircuit.Duty, level: Int, wet: Bool, _ id: String) {
            if let index = groups.firstIndex(where: { $0.key == key }) {
                groups[index].ids.append(id)
            } else {
                groups.append(Group(key: key, label: label, place: place, part: nil, duty: duty, level: level, ids: [id], wet: wet))
            }
        }
        let levels = Set(rooms.map(\.level)).count > 1
        for device in devices {
            guard let duty = duties[device.id] else { continue }
            let room = roomByID[device.roomID ?? UUID()]
            // Санузел: свет и вентилятор — по комнате санузла (выключатель снаружи — его же группа).
            let wetHome = wet.contains(device.id)
            let name = room?.name ?? ""
            let roomKey = device.roomID?.uuidString ?? ""
            // Испания, REBT ITC‑BT‑25: цепи C1–C9 на всё жильё (по этажам), а не по комнатам.
            if let spanish = rules.spanishLabel(duty) {
                let groupDuty: EngCircuit.Duty
                switch spanish.key {
                case "c3": groupDuty = .hob
                case "c4": groupDuty = .washer
                case "c5": groupDuty = .bathroom
                default: groupDuty = duty
                }
                add(spanish.key + "-\(device.level)", spanish.label, nil, groupDuty, level: device.level,
                    wet: wetHome || groupDuty == .bathroom || groupDuty == .washer, device.id)
                continue
            }
            switch duty {
            case .lighting:
                if wetHome {
                    add("light-wet-\(device.level)", "Санузлы — свет и вентиляция", nil, .lighting, level: device.level, wet: true, device.id)
                } else {
                    add("light-\(device.level)", "Свет — комнаты", nil, .lighting, level: device.level, wet: false, device.id)
                }
            case .sockets:
                if room?.kind == .hall {
                    add("sock-hall-\(device.level)", "Прихожая и коридор — розетки", nil, .sockets, level: device.level, wet: false, device.id)
                } else {
                    add("sock-" + roomKey, "розетки", name, .sockets, level: device.level, wet: false, device.id)
                }
            case .kitchen: add("kitchen-" + roomKey, "розетки", name, .kitchen, level: device.level, wet: false, device.id)
            case .bathroom: add("bath-" + roomKey, "розетки", name, .bathroom, level: device.level, wet: true, device.id)
            case .hob: add("hob-" + device.id, "Варочная панель", nil, .hob, level: device.level, wet: false, device.id)
            case .oven: add("oven-" + device.id, "Духовой шкаф", nil, .oven, level: device.level, wet: false, device.id)
            case .dishwasher: add("dish-" + device.id, "Посудомоечная машина", nil, .dishwasher, level: device.level, wet: true, device.id)
            case .washer: add("wash-" + device.id, "Стиральная машина", nil, .washer, level: device.level, wet: true, device.id)
            case .boiler: add("boiler-" + device.id, "Водонагреватель", nil, .boiler, level: device.level, wet: true, device.id)
            case .airConditioner: add("ac-" + device.id, "кондиционер", name, .airConditioner, level: device.level, wet: false, device.id)
            case .floorHeating:
                // Терморегулятор стоит снаружи у двери санузла (на стене прихожей), но линия одна — по комнате мата.
                let heated = heatedRoom(of: device, in: devices)
                add("floor-" + (heated?.uuidString ?? roomKey), "тёплый пол", heated.flatMap { roomByID[$0]?.name } ?? name, .floorHeating,
                    level: device.level, wet: true, device.id)
            }
        }
        // Большие группы — на части (по нормам страны: свет — до 20, в Испании C1 — до 30; розетки — до 10, C2 — до 20,
        // C5 — до 6). США: розетки столешницы кухни — не меньше двух групп 20 А (NEC 210.11(C)(1)).
        var split: [Group] = []
        for group in groups {
            let spanishWet = rules.standard == .es && group.duty == .bathroom
            let limit: Int
            if group.duty == .lighting { limit = rules.lightsPerGroup }
            else if spanishWet { limit = rules.wetSocketsPerGroup }
            else if group.duty == .sockets || group.duty == .kitchen { limit = rules.socketsPerGroup }
            else { limit = Int.max }
            let counted = group.ids.filter { id in
                guard let d = devices.first(where: { $0.id == id }) else { return false }
                return group.duty == .lighting ? d.kind.isLight : d.kind.isSocket
            }.count
            let minimum = rules.standard == .us && group.duty == .kitchen && counted >= 2 ? 2 : 1
            guard counted > limit || minimum > 1 else { split.append(group); continue }
            let parts = max(minimum, Int((Double(counted) / Double(limit)).rounded(.up)))
            let size = Int((Double(group.ids.count) / Double(parts)).rounded(.up))
            for part in 0..<parts {
                let slice = Array(group.ids.dropFirst(part * size).prefix(size))
                guard !slice.isEmpty else { continue }
                var piece = group
                piece.key = group.key + "-\(part + 1)"
                piece.part = part + 1
                piece.ids = slice
                split.append(piece)
            }
        }
        // Порядок групп: свет, розетки комнат, кухня, санузлы, отдельные линии.
        let order: [EngCircuit.Duty] = [.lighting, .sockets, .kitchen, .bathroom, .hob, .oven, .dishwasher, .washer, .boiler, .airConditioner, .floorHeating]
        split.sort { (order.firstIndex(of: $0.duty) ?? 99, $0.level, $0.key) < (order.firstIndex(of: $1.duty) ?? 99, $1.level, $1.key) }

        let phases = rules.phases(house: kind == .house)
        let electricHob = devices.contains { $0.kind == .powerSocket }
        let heavy = devices.contains { $0.kind == .floorHeating || $0.kind == .acSocket }
        let allowed = options.allowedPower ?? rules.allowedPower(house: kind == .house, electricHob: electricHob, heavy: heavy)
        let main = rules.mainBreaker(allowed, phases: phases)
        let rcdRating = [40, 63, 80, 100].first { $0 >= main } ?? 100

        var circuits: [EngCircuit] = []
        var rcds: [EngRCD] = []
        var pending: [Int] = []
        for (index, group) in split.enumerated() {
            let number = index + 1
            let line = rules.line(group.duty)
            let points = group.ids.count
            let lights = group.ids.filter { id in devices.first { $0.id == id }?.kind.isLight ?? false }.count
            let power: Double
            switch group.duty {
            case .lighting: power = max(0.1, Double(lights) * 0.03 + (group.wet ? 0.03 : 0))
            case .sockets: power = group.key.hasPrefix("sock-hall") ? 1.0 : 1.5
            case .kitchen: power = 3.0
            case .bathroom: power = 2.0
            case .hob: power = 7.0
            case .oven: power = 3.5
            case .dishwasher, .washer: power = 2.2
            case .boiler: power = 2.0
            case .airConditioner: power = 1.0
            case .floorHeating: power = group.ids.compactMap { id in devices.first { $0.id == id }?.value }.reduce(0, +) / 1000
            }
            var load = power
            // Испания: расчётная мощность цепей по ITC‑BT‑25; США: розетки столешницы — 1 500 ВА на группу (NEC 220.52).
            if let spanish = rules.spanishPower(String(group.key.prefix(2))), group.duty != .floorHeating { load = spanish }
            if rules.standard == .us && group.duty == .kitchen { load = 1.5 }
            let protection: EngCircuit.Protection
            switch rules.guardFor(group.duty, wet: group.wet) {
            case .none: protection = .breaker
            case .rcbo(let leakage): protection = .differential(leakage)
            case .groupRCD:
                // За групповым УЗО (номер ставим ниже).
                protection = .rcd(0)
                pending.append(number)
            }
            let floorNumber: Int? = levels && group.place == nil ? group.level + 1 : nil
            var circuit = EngCircuit(number: number, label: group.label, place: group.place, floor: floorNumber, part: group.part, duty: group.duty,
                                     breaker: line.breaker, curve: line.curve, section: line.section, cable: line.cable, protection: protection,
                                     power: max(load, 0.05), level: group.level)
            circuit.poles = line.poles
            circuit.voltage = line.voltage
            circuit.afci = rules.afci(group.duty)
            circuit.points = points
            // Комнаты группы — в порядке точек (без Set: порядок одинаковый при каждом расчёте).
            var seenRooms = Set<UUID>()
            circuit.rooms = group.ids.compactMap { id in devices.first { $0.id == id }?.roomID }.filter { seenRooms.insert($0).inserted }
            circuits.append(circuit)
            for id in group.ids {
                if let k = devices.firstIndex(where: { $0.id == id }) { devices[k].circuit = number }
            }
        }
        // Групповые УЗО: по три группы на одно.
        var chunk: [Int] = []
        func flush() {
            guard !chunk.isEmpty else { return }
            let number = rcds.count + 1
            rcds.append(EngRCD(number: number, rating: rcdRating, leakage: 30, type: "A", circuits: chunk))
            for n in chunk { if let k = circuits.firstIndex(where: { $0.number == n }) { circuits[k].protection = .rcd(number) } }
            chunk = []
        }
        for number in pending {
            chunk.append(number)
            if chunk.count == rules.groupsPerRCD { flush() }
        }
        flush()
        // Три фазы: группы и УЗО со своими группами — на наименее загруженную фазу, крупные первыми.
        if phases == 3 {
            var load = [1: 0.0, 2: 0.0, 3: 0.0]
            struct Unit { var circuits: [Int]; var rcd: Int?; var power: Double }
            var units: [Unit] = rcds.map { rcd in
                Unit(circuits: rcd.circuits, rcd: rcd.number, power: rcd.circuits.compactMap { n in circuits.first { $0.number == n }?.power }.reduce(0, +))
            }
            for circuit in circuits where !rcds.contains(where: { $0.circuits.contains(circuit.number) }) {
                units.append(Unit(circuits: [circuit.number], rcd: nil, power: circuit.power))
            }
            for unit in units.sorted(by: { $0.power > $1.power }) {
                // Наименее загруженная фаза (при равенстве — с меньшим номером).
                var phase = 1
                var least = Double.infinity
                for candidate in [1, 2, 3] {
                    let value: Double = load[candidate] ?? 0
                    if value < least { least = value; phase = candidate }
                }
                load[phase, default: 0] += unit.power
                for n in unit.circuits { if let k = circuits.firstIndex(where: { $0.number == n }) { circuits[k].phase = phase } }
                if let r = unit.rcd, let k = rcds.firstIndex(where: { $0.number == r }) { rcds[k].phase = phase }
            }
        }
        return EngPanel(position: spot.point, level: spot.room.level, roomID: spot.room.id, assumed: spot.assumed, phases: phases,
                        allowedPower: allowed, powerAssumed: options.allowedPower == nil, mainBreaker: main, voltageRelay: rules.voltageRelay,
                        rcds: rcds, circuits: circuits, standard: rules.standard)
    }

    // MARK: Трассы

    /// Трасса одной группы шлейфом: от щита (или подъёма на этаж) к ближайшей комнате, в комнате — от ближней точки
    /// к следующей; свет на потолке одной комнаты — по потолку, параллельно стенам.
    static func routes(for circuit: EngCircuit, devices: [EngDevice], panel: EngPanel, router: EngRouter, rooms: [EngRoom],
                       riser: EngDevice?, panelCeiling: Double, assumptions: inout [EngAssumption], gas: [EngRun] = [], pipes: [EngRun] = []) -> [EngRun] {
        let members = devices.filter { $0.circuit == circuit.number }
        guard let first = members.first else { return [] }
        let level = first.level
        let storey = rooms.filter { $0.level == level }
        let ceiling = storey.map(\.ceiling).min() ?? 2.7
        let zone = EngElectric.routeHeight(ceiling: ceiling, rooms: storey, below: EngElectric.zone, raised: 0)
        // Откуда: щит или подъём кабелей на этом этаже.
        let start: MEPNode
        let startRoom: Int?
        let extra: Double
        if level == panel.level {
            start = MEPNode(panel.position, z: panelHeight)
            startRoom = router.index(of: panel.roomID)
            extra = 0
        } else if let riser {
            start = MEPNode(riser.position, z: zone)
            startRoom = router.index(of: riser.roomID)
            // Вверх от щита через перекрытие и до зоны этого этажа.
            extra = max(0, panelCeiling - panelHeight) + 0.3 + zone
        } else {
            start = MEPNode(first.position, z: zone)
            startRoom = router.index(of: first.roomID)
            extra = 0
        }
        // Мат тёплого пола подключают от терморегулятора — в полу, не от потолка.
        let chain = members.filter { $0.kind != .floorHeating }
        // Порядок: комнаты по удалённости от начала, в комнате — ближайший сосед.
        func reach(_ d: EngDevice) -> Double {
            guard let a = startRoom, let b = router.index(of: d.roomID),
                  let path = router.path(from: start.plan, in: a, to: target(d, router: router), in: b) else { return .infinity }
            return MEPGeometry.length(path)
        }
        var byRoom: [UUID: [EngDevice]] = [:]
        for d in chain { byRoom[d.roomID ?? UUID(), default: []].append(d) }
        var reachOf: [UUID: Double] = [:]
        for (id, list) in byRoom { reachOf[id] = list.map(reach).min() ?? .infinity }
        let roomOrder = byRoom.keys.sorted { a, b in
            let ra = reachOf[a] ?? .infinity, rb = reachOf[b] ?? .infinity
            return ra == rb ? a.uuidString < b.uuidString : ra < rb
        }
        var ordered: [EngDevice] = []
        var cursor = start.plan
        for id in roomOrder {
            var left = byRoom[id] ?? []
            while !left.isEmpty {
                let k = left.indices.min { left[$0].position.distance(to: cursor) < left[$1].position.distance(to: cursor) } ?? 0
                let next = left.remove(at: k)
                ordered.append(next)
                cursor = next.position
            }
        }
        // Газ (ПУЭ 2.1.56–2.1.57): кабель не ближе 10 см при пересечении и 40 см вдоль газовой трубы. Прибор, к которому
        // спуск с потолка прошёл бы через газовую трубу (розетки столешницы под трубой), питается снизу: спуск у входа в
        // комнату, дальше — в стяжке пола до прибора; следующий такой прибор — по полу от предыдущего.
        var gasPipes: [(a: MEPNode, b: MEPNode, radius: Double)] = gas.filter { $0.level == level }.flatMap { run in
            zip(run.nodes, run.nodes.dropFirst()).map { (a: $0.0, b: $0.1, radius: Double(run.diameter ?? 20) / 2000) }
        }
        for room in storey {
            for pipe in MEPChecks.pipes(room.plan) where pipe.gas {
                gasPipes.append((a: MEPNode(pipe.center, z: 0), b: MEPNode(pipe.center, z: room.ceiling), radius: pipe.radius))
            }
        }
        func hitsGas(_ nodes: [MEPNode]) -> Bool {
            guard !gasPipes.isEmpty else { return false }
            for (a, b) in zip(nodes, nodes.dropFirst()) {
                for pipe in gasPipes {
                    let gap = MEPGeometry.distance(a, b, to: pipe.a, pipe.b).distance - pipe.radius - MEPNorms.cableRadius
                    let limit = MEPGeometry.parallel(a, b, pipe.a, pipe.b) ? MEPNorms.gasClearance : MEPNorms.gasCrossing
                    if gap < limit + 0.02 { return true }
                }
            }
            return false
        }
        let screed = -0.03
        // Трубы воды и отопления этажа (в плане): спуск кабеля — не на их линии; в полу кабель идёт в 30 см от стены
        // (трубы стяжки идут вдоль стен), к прибору подходит поперёк — одно пересечение с трубой у стены.
        var pipeLines: [(PlanPoint, PlanPoint)] = []
        for run in pipes where run.level == level {
            for (a, b) in zip(run.nodes, run.nodes.dropFirst()) { pipeLines.append((a.plan, b.plan)) }
        }
        func pipeGap(_ p: PlanPoint) -> Double { pipeLines.map { MEPGeometry.distance(p, toSegment: $0.0, $0.1) }.min() ?? .infinity }
        func inside(_ p: PlanPoint, _ room: EngRoom) -> PlanPoint {
            guard let side = EngWalls.side(at: p, in: room) else { return p }
            let q = p + side.inward * 0.3
            return room.contains(q) ? q : p
        }
        var floorAt: (point: PlanPoint, room: EngRoom)?
        var runs: [EngRun] = []
        var from = start
        var fromCeiling = false
        var fromRoom = startRoom
        for (index, device) in ordered.enumerated() {
            guard let deviceRoom = router.index(of: device.roomID) else { continue }
            // Следующий прибор под газовой трубой — по полу от предыдущего, что питался снизу.
            if !device.onCeiling, let floor = floorAt, !gasPipes.isEmpty {
                let direct = MEPGeometry.dedupe([MEPNode(device.position, z: zone), MEPNode(device.position, z: device.height)])
                let here = router.rooms[deviceRoom]
                let under = MEPGeometry.dedupe([MEPNode(floor.point, z: screed), MEPNode(inside(floor.point, floor.room), z: screed),
                                                MEPNode(inside(device.position, here), z: screed), MEPNode(device.position, z: screed),
                                                MEPNode(device.position, z: device.height)])
                if hitsGas(direct) && !hitsGas(under) {
                    var run = EngRun(id: "el-\(circuit.number)-\(index + 1)", layer: circuit.layer, roomID: device.roomID, level: level,
                                     nodes: under, size: circuit.cable, target: device.purpose, circuit: circuit.number)
                    run.inFloor = true
                    runs.append(run)
                    floorAt = (device.position, here)
                    continue
                }
            }
            var nodes: [MEPNode] = []
            var runExtra = index == 0 ? extra : 0
            if let a = fromRoom, let piece = EngElectric.hop(from: from, fromCeiling: fromCeiling, fromRoom: a, to: device, deviceRoom: deviceRoom,
                                                             router: router, zone: zone) {
                nodes = piece
            } else {
                // Комната не связана дверями с остальными: ввод у её двери, путь до него — по месту.
                let room = router.rooms[deviceRoom]
                let entry = room.plan.doors.first.map { MEPGeometry.project(($0.start + $0.end) * 0.5, on: room.outline).point } ?? room.outline[0]
                nodes = EngElectric.hop(from: MEPNode(entry, z: zone), fromCeiling: false, fromRoom: deviceRoom, to: device, deviceRoom: deviceRoom,
                                        router: router, zone: zone) ?? []
                runExtra += from.plan.distance(to: entry) * 1.3
                if !assumptions.contains(where: { $0.code == "roomUnlinked" && $0.at == entry }) {
                    assumptions.append(EngAssumption(code: "roomUnlinked", message: "Комната не связана с остальными дверью на плане: трассу до неё уточните по месту.",
                                                     layer: circuit.layer, level: level, at: entry))
                }
            }
            guard nodes.count >= 2 else { continue }
            if !device.onCeiling && hitsGas(nodes) {
                // Питание снизу: спуск у входа в комнату (не в проёме и не у угла), дальше — в стяжке пола до прибора.
                let room = router.rooms[deviceRoom]
                func inRoom(_ n: MEPNode) -> Bool { room.contains(n.plan) || MEPGeometry.project(n.plan, on: room.outline).point.distance(to: n.plan) < 0.05 }
                let k = nodes.indices.first { i in nodes[i...].allSatisfy(inRoom) } ?? 0
                let entry = nodes[k].plan
                var fed = false
                let spots = [0.6, 1.0, 1.5, 2.0, 2.5, 3.0, 0.3].compactMap { EngWalls.along(entry, by: $0, in: room) }
                let clearSpots: [PlanPoint] = spots.filter { pipeGap($0) >= MEPNorms.pipeClearance }
                let nearSpots: [PlanPoint] = spots.filter { pipeGap($0) < MEPNorms.pipeClearance }
                for q in clearSpots + nearSpots {
                    let down = MEPGeometry.dedupe(Array(nodes[...k]) + [MEPNode(q, z: zone), MEPNode(q, z: screed)])
                    let under = MEPGeometry.dedupe([MEPNode(q, z: screed), MEPNode(inside(q, room), z: screed), MEPNode(inside(device.position, room), z: screed),
                                                    MEPNode(device.position, z: screed), MEPNode(device.position, z: device.height)])
                    guard down.count >= 2, !hitsGas(down), !hitsGas(under) else { continue }
                    runs.append(EngRun(id: "el-\(circuit.number)-\(index + 1)", layer: circuit.layer, roomID: device.roomID, level: level, nodes: down,
                                       size: circuit.cable, target: device.purpose, circuit: circuit.number, extra: runExtra))
                    var floorRun = EngRun(id: "el-\(circuit.number)-\(index + 1)-floor", layer: circuit.layer, roomID: device.roomID, level: level,
                                          nodes: under, size: circuit.cable, target: device.purpose, circuit: circuit.number)
                    floorRun.inFloor = true
                    runs.append(floorRun)
                    floorAt = (device.position, room)
                    from = MEPNode(q, z: zone)
                    fromCeiling = false
                    fromRoom = deviceRoom
                    fed = true
                    break
                }
                if fed { continue }
            }
            runs.append(EngRun(id: "el-\(circuit.number)-\(index + 1)", layer: device.layer == .lighting ? .lighting : circuit.layer, roomID: device.roomID,
                               level: level, nodes: nodes, size: circuit.cable, target: device.purpose, circuit: circuit.number, extra: runExtra))
            fromCeiling = device.onCeiling
            from = fromCeiling ? MEPNode(device.position, z: router.rooms[deviceRoom].ceiling) : MEPNode(device.position, z: zone)
            fromRoom = deviceRoom
        }
        // Тёплый пол: от своего терморегулятора вниз и в полу к мату (в Испании все маты — на одной цепи C8).
        let thermostats = members.filter { $0.kind == .thermostat }
        for (index, mat) in members.filter({ $0.kind == .floorHeating }).enumerated() {
            let own = mat.id.replacingOccurrences(of: "-floorHeating-", with: "-thermostat-")
            guard let thermostat = thermostats.first(where: { $0.id == own }) ?? thermostats.first else { continue }
            let nodes = MEPGeometry.dedupe([thermostat.node, MEPNode(thermostat.position, z: 0), MEPNode(mat.position, z: 0)])
            guard nodes.count >= 2 else { continue }
            var run = EngRun(id: "el-\(circuit.number)-mat" + (index == 0 ? "" : "-\(index + 1)"), layer: .power, roomID: mat.roomID, level: level,
                             nodes: nodes, size: circuit.cable, target: mat.purpose, circuit: circuit.number)
            run.inFloor = true
            runs.append(run)
        }
        return runs
    }

    /// Куда подходит трасса на стене: к точке на стене — она сама, к свету на потолке — ближайшая стена.
    static func target(_ device: EngDevice, router: EngRouter) -> PlanPoint {
        guard device.onCeiling, let k = router.index(of: device.roomID) else { return device.position }
        return MEPGeometry.project(device.position, on: router.rooms[k].outline).point
    }

    /// Один участок шлейфа: от предыдущей точки (щит, точка на стене — из зоны над ней, свет — с потолка) к следующей.
    static func hop(from: MEPNode, fromCeiling: Bool, fromRoom: Int, to device: EngDevice, deviceRoom: Int, router: EngRouter, zone: Double) -> [MEPNode]? {
        let rooms = router.rooms
        var nodes: [MEPNode] = [from]
        var wall = from.plan
        if fromCeiling {
            if fromRoom == deviceRoom && device.onCeiling {
                // Свет к свету одной комнаты — по потолку, Г‑образно вдоль осей.
                for p in ceilingPath(from.plan, device.position, room: rooms[fromRoom]).dropFirst() { nodes.append(MEPNode(p, z: from.z)) }
                return MEPGeometry.dedupe(nodes)
            }
            wall = MEPGeometry.project(from.plan, on: rooms[fromRoom].outline).point
            nodes.append(MEPNode(wall, z: from.z))
            nodes.append(MEPNode(wall, z: zone))
        } else {
            nodes.append(MEPNode(from.plan, z: zone))
        }
        let end = target(device, router: router)
        guard let path = router.path(from: wall, in: fromRoom, to: end, in: deviceRoom) else { return nil }
        for p in path { nodes.append(MEPNode(p, z: zone)) }
        if device.onCeiling {
            let ceiling = rooms[deviceRoom].ceiling
            nodes.append(MEPNode(end, z: ceiling))
            nodes.append(MEPNode(device.position, z: ceiling))
        } else {
            nodes.append(MEPNode(device.position, z: zone))
            nodes.append(MEPNode(device.position, z: device.height))
        }
        return MEPGeometry.dedupe(nodes)
    }

    /// По потолку от точки к точке: сначала вдоль x, потом вдоль y (или наоборот, если угол вне комнаты).
    static func ceilingPath(_ a: PlanPoint, _ b: PlanPoint, room: EngRoom) -> [PlanPoint] {
        if abs(a.x - b.x) < 1e-6 || abs(a.y - b.y) < 1e-6 { return [a, b] }
        let first = PlanPoint(x: b.x, y: a.y), second = PlanPoint(x: a.x, y: b.y)
        if room.contains(first) { return [a, first, b] }
        if room.contains(second) { return [a, second, b] }
        return [a, b]
    }

    // MARK: Слаботочка

    /// Слаботочный щит у квартирного, розетки интернета и ТВ у телевизора, рабочего стола и в жилых комнатах,
    /// домофон у входа, сигнализация (по выбору).
    static func lowVoltage(devices power: [EngDevice], rooms: [EngRoom], panel: EngPanel, router: EngRouter?, options: EngineeringOptions) -> [EngDevice] {
        var out: [EngDevice] = []
        guard let panelRoom = rooms.first(where: { $0.id == panel.roomID }) else { return out }
        let taken = power.map(\.position)
        let lowSpot = EngWalls.along(panel.position, by: 0.45, in: panelRoom, avoid: taken) ?? panel.position
        out.append(EngDevice(id: "lv-panel", kind: .lowPanel, roomID: panelRoom.id, level: panelRoom.level, position: lowSpot,
                             height: EngElectric.panelHeight, facing: EngWalls.side(at: lowSpot, in: panelRoom)?.inward,
                             purpose: "роутер, кросс, блок питания", movable: false))
        var withInternet = Set<UUID>()
        func beside(_ device: EngDevice, room: EngRoom) -> PlanPoint {
            EngWalls.along(device.position, by: 0.15, in: room, avoid: taken + out.map(\.position)) ?? device.position
        }
        for room in rooms {
            let prefix = room.id.uuidString
            let mine = power.filter { $0.roomID == room.id }
            var n = 0
            func add(_ kind: EngDevice.Kind, at p: PlanPoint, height: Double, purpose: String) {
                n += 1
                out.append(EngDevice(id: "lv-\(prefix)-\(kind.rawValue)-\(n)", kind: kind, roomID: room.id, level: room.level, position: p,
                                     height: height, facing: EngWalls.side(at: p, in: room)?.inward, purpose: purpose, movable: true))
            }
            for tv in mine where tv.kind == .tvBlock {
                let p = beside(tv, room: room)
                add(.tvOutlet, at: p, height: tv.height, purpose: "у телевизора")
                add(.rj45, at: EngWalls.along(p, by: 0.12, in: room, avoid: taken + out.map(\.position)) ?? p, height: tv.height, purpose: "у телевизора")
                withInternet.insert(room.id)
            }
            for desk in mine where desk.purpose == "над рабочим столом" {
                add(.rj45, at: beside(desk, room: room), height: desk.height, purpose: "у рабочего стола")
                withInternet.insert(room.id)
            }
            if room.living && !withInternet.contains(room.id), let socket = mine.first(where: { $0.kind == .socket || $0.kind == .doubleSocket }) {
                add(.rj45, at: beside(socket, room: room), height: socket.height, purpose: "интернет в комнате")
            }
        }
        // Домофон и сигнализация — у входной двери.
        if let router, let entrance = router.outerDoors.first(where: { router.rooms[$0.room].kind == .hall }) ?? router.outerDoors.first {
            let room = router.rooms[entrance.room]
            let door = entrance.door
            let middle = MEPGeometry.project((door.start + door.end) * 0.5, on: room.outline).point
            if let spot = EngWalls.along(middle, by: door.length / 2 + 0.35, in: room, avoid: taken + out.map(\.position)) {
                out.append(EngDevice(id: "lv-intercom", kind: .intercom, roomID: room.id, level: room.level, position: spot, height: 1.5,
                                     facing: EngWalls.side(at: spot, in: room)?.inward, purpose: "у входной двери", movable: true))
            }
            if options.alarm {
                let top = door.height + (door.elevation ?? 0) + 0.05
                // Датчик открытия — над проёмом у края, провод подходит по стене сбоку от проёма (не ближе 100 мм).
                let along = door.end - door.start
                // У края проёма, где стена (не окно в пол рядом с дверью), и не ближе 8 см к силовым точкам: провод датчика
                // не идёт рядом с силовым спуском (слаботочка — не ближе 50 мм к силовому кабелю).
                let unit: PlanPoint = along * (1 / max(door.length, 0.01))
                var edges: [PlanPoint] = []
                for offset in [0.12, 0.25, 0.4] {
                    edges.append(MEPGeometry.project(door.end + unit * offset, on: room.outline).point)
                    edges.append(MEPGeometry.project(door.start - unit * offset, on: room.outline).point)
                }
                let openings = room.plan.doors.filter { $0.id != door.id } + room.plan.windows
                func onWall(_ e: PlanPoint) -> Bool { !openings.contains { MEPGeometry.distance(e, toSegment: $0.start, $0.end) < 0.12 } }
                func free(_ e: PlanPoint) -> Bool {
                    let byPower = taken.contains { $0.distance(to: e) < 0.08 } || panel.position.distance(to: e) < 0.2
                    return onWall(e) && !byPower
                }
                let edge = edges.first(where: free) ?? edges.first(where: onWall) ?? edges[0]
                // Не выше зоны слаботочки: при двери почти до потолка датчик — на высоте трассы, без спуска рядом с силовым.
                let storey = rooms.filter { $0.level == room.level }
                let lowCeiling: Double = storey.map(\.ceiling).min() ?? room.ceiling
                let lowZone = EngElectric.routeHeight(ceiling: lowCeiling, rooms: storey, below: EngElectric.lowZone, raised: 0.05)
                out.append(EngDevice(id: "lv-door", kind: .doorContact, roomID: room.id, level: room.level, position: edge,
                                     height: min(top, lowZone, room.ceiling - 0.05), purpose: "входная дверь", movable: false))
                // Датчик движения — в углу прихожей напротив входа, под потолком.
                let far = room.outline.max { $0.distance(to: middle) < $1.distance(to: middle) } ?? middle
                let spot = EngWalls.along(far, by: 0.2, in: room) ?? far
                out.append(EngDevice(id: "lv-motion", kind: .alarmSensor, roomID: room.id, level: room.level, position: spot,
                                     height: room.ceiling - 0.15, facing: EngWalls.side(at: spot, in: room)?.inward, purpose: "прихожая", movable: true))
            }
        }
        return out
    }

    /// Слаботочка — звездой: к каждой точке свой кабель от слаботочного щита (или от подъёма на этаж).
    static func lowRoutes(devices lv: [EngDevice], panel: EngDevice, routers: [Int: EngRouter], risers: [Int: EngDevice], rooms: [EngRoom],
                          panelLevel: Int, panelCeiling: Double) -> [EngRun] {
        var runs: [EngRun] = []
        for device in lv where device.kind != .lowPanel {
            guard let router = routers[device.level], let b = router.index(of: device.roomID) else { continue }
            let storey = rooms.filter { $0.level == device.level }
            let ceiling = storey.map(\.ceiling).min() ?? 2.7
            // Слаботочка — на 50 мм ниже силовой (ПУЭ 2.1.16 и практика: не ближе 50 мм к силовому кабелю).
            let zone = EngElectric.routeHeight(ceiling: ceiling, rooms: storey, below: EngElectric.lowZone, raised: 0.05)
            var start = MEPNode(panel.position, z: panel.height)
            var startRoom = router.index(of: panel.roomID)
            var extra = 0.0
            if device.level != panelLevel, let riser = risers[device.level] {
                start = MEPNode(riser.position, z: zone)
                startRoom = router.index(of: riser.roomID)
                extra = max(0, panelCeiling - EngElectric.panelHeight) + 0.3 + zone
            }
            guard let a = startRoom, let nodes = hop(from: start, fromCeiling: false, fromRoom: a, to: device, deviceRoom: b, router: router, zone: zone) else { continue }
            let size: String
            switch device.kind {
            case .rj45: size = utp
            case .tvOutlet: size = coax
            default: size = signal
            }
            runs.append(EngRun(id: "lv-\(device.id)", layer: .lowVoltage, roomID: device.roomID, level: device.level, nodes: nodes, size: size,
                               target: device.kind.title, extra: extra))
        }
        return runs
    }
}

// MARK: - Розетки вдоль стен (США, NEC 210.52(A))

extension EngElectric {
    /// Розетка общего назначения для правила NEC 210.52: обычная, двойная, ТВ‑блок, под кондиционер.
    static func isReceptacle(_ kind: EngDevice.Kind) -> Bool {
        [.socket, .doubleSocket, .tvBlock, .acSocket].contains(kind)
    }

    /// Куда добавить розетки вдоль стен комнаты, чтобы от любой точки стены до розетки было не больше `spacing`:
    /// расстояние — по периметру, с поворотом за угол; дверные проёмы делят стену на участки; участки короче 0,6 м —
    /// без розетки. Пусто — розеток хватает.
    static func receptacleGaps(room: EngRoom, receptacles: [PlanPoint], spacing: Double) -> [PlanPoint] {
        let outline = room.outline
        let count = outline.count
        guard count >= 3, spacing > 0 else { return [] }
        var starts: [Double] = []
        var total = 0.0
        for index in 0..<count {
            starts.append(total)
            total += outline[index].distance(to: outline[(index + 1) % count])
        }
        guard total > 0.5 else { return [] }
        func arc(_ p: PlanPoint) -> Double {
            let hit = MEPGeometry.project(p, on: outline)
            return starts[hit.side] + outline[hit.side].distance(to: hit.point)
        }
        func point(_ s: Double) -> PlanPoint {
            var x = s.truncatingRemainder(dividingBy: total)
            if x < 0 { x += total }
            var side = 0
            for k in 0..<count where starts[k] <= x + 1e-9 { side = k }
            let a = outline[side], b = outline[(side + 1) % count]
            let length = max(a.distance(to: b), 1e-9)
            return a + (b - a) * min(1, max(0, (x - starts[side]) / length))
        }
        // Проёмы на периметре.
        var doors: [(start: Double, end: Double)] = []
        for door in room.plan.doors {
            var a = arc(door.start), b = arc(door.end)
            if a > b { swap(&a, &b) }
            if b - a > total / 2 { (a, b) = (b, a + total) }
            doors.append((a - 0.02, b + 0.02))
        }
        doors.sort { $0.start < $1.start }
        // Участки стены между проёмами (по кругу); без проёмов — весь контур.
        var spaces: [(start: Double, end: Double)] = []
        if doors.isEmpty {
            spaces = [(0, total)]
        } else {
            for (k, door) in doors.enumerated() {
                let next = k + 1 < doors.count ? doors[k + 1].start : doors[0].start + total
                if next - door.end > 0.01 { spaces.append((door.end, next)) }
            }
        }
        // Куда новую розетку не ставить: под окном (спуск кабеля из зоны под потолком прошёл бы через проём) и ближе
        // 100 мм к углу или краю окна — как в проверке трасс.
        let clear = EngChecks.cornerGap + 0.02
        var blocked: [(start: Double, end: Double)] = starts.map { (start: $0 - clear, end: $0 + clear) } + [(start: total - clear, end: total + clear)]
        for window in room.plan.windows {
            var a = arc(window.start), b = arc(window.end)
            if a > b { swap(&a, &b) }
            if b - a > total / 2 { (a, b) = (b, a + total) }
            blocked.append((start: a - clear, end: b + clear))
        }
        func blocker(_ x: Double) -> (start: Double, end: Double)? {
            for shift in [-total, 0, total] {
                if let hit = blocked.first(where: { x + shift > $0.start && x + shift < $0.end }) { return (start: hit.start - shift, end: hit.end - shift) }
            }
            return nil
        }
        let marks = receptacles.map(arc)
        var out: [PlanPoint] = []
        for space in spaces where space.end - space.start >= EngRules.shortWall - 1e-9 {
            var inside: [Double] = []
            for mark in marks {
                for shift in [-total, 0, total] where mark + shift >= space.start - 1e-6 && mark + shift <= space.end + 1e-6 {
                    inside.append(mark + shift)
                }
            }
            let margin = min(0.15, (space.end - space.start) / 2)
            var cursor = space.start
            while cursor < space.end - 1e-6 {
                // Розетка, что покрывает `cursor` и дальше всех продвигает покрытие.
                if let reach = inside.filter({ abs($0 - cursor) <= spacing + 1e-6 }).max(), reach + spacing > cursor + 1e-6 {
                    cursor = reach + spacing
                    continue
                }
                // Как можно дальше, но не дальше `spacing` от `cursor`; под окном или у угла — назад, к курсору (не меньше
                // чем на 0,3 м впереди прежнего покрытия, чтобы обход шёл вперёд). Свободного места нет — остаётся как есть.
                let farthest = min(max(cursor + spacing, space.start + margin), space.end - margin)
                let lowest = max(cursor - spacing + 0.3, space.start + margin)
                var place = farthest
                var candidate = farthest
                while let hit = blocker(candidate) {
                    candidate = hit.start - 0.01
                    if candidate < lowest { break }
                }
                if candidate >= lowest && blocker(candidate) == nil { place = candidate }
                inside.append(place)
                out.append(point(place))
                cursor = place + spacing
            }
        }
        return out
    }
}
