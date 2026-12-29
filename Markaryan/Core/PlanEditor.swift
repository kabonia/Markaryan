import Foundation

/// Corrections of a plan after the scan: wall lengths, the ceiling, doors and windows, square corners, columns and
/// the check against a tape measure. Every edit carries along what stands on the plan — doors, windows, scanned
/// objects, columns and pilasters, the furniture and zones of every concept — and is refused when the outline would
/// cross itself.
enum PlanEditor {
    enum EditError: LocalizedError, Equatable {
        case noWall
        case value(String)
        case outline
        case opening(String)

        var errorDescription: String? {
            switch self {
            case .noWall: return "Такой стены нет на плане."
            case .value(let text), .opening(let text): return text
            case .outline: return "После такой правки стены пересекутся. Возьмите значение поменьше."
            }
        }
    }

    /// Перевод сообщений с размерами: приложение подставляет каталог строк при запуске (ядро собирается и без него).
    static var translate: (String) -> String = { $0 }

    /// An opening as the editor shows it: on which numbered wall, where and how big.
    struct OpeningSpec: Equatable {
        var kind: PlanSegment.Kind
        /// `PlanWalls` number.
        var wall: Int
        /// Metres from the start of the wall (walls run clockwise on the plan).
        var from: Double
        var width: Double
        var height: Double
        /// Windows: metres from the floor to the bottom of the window.
        var sill: Double
        /// Doors: the leaf hangs at the far end of the opening (the door opens the other way).
        var hingeAtEnd = false
        /// Тип окна (только у окна) и тип двери (только у двери с полотном). nil при правке размеров — тип остаётся прежним.
        var window: WindowSpec? = nil
        var door: DoorSpec? = nil

        static func door(wall: Int, from: Double) -> OpeningSpec { OpeningSpec(kind: .door, wall: wall, from: from, width: 0.8, height: 2.1, sill: 0) }
        static func window(wall: Int, from: Double) -> OpeningSpec { OpeningSpec(kind: .window, wall: wall, from: from, width: 1.2, height: 1.5, sill: 0.85) }
    }

    // MARK: Wall length

    /// Gives wall `number` a new length. The part of the room beyond the end of the wall moves along it, so the walls
    /// parallel to it grow or shrink with it and right angles stay right. Doors and windows keep their distance to the
    /// nearer corner of their wall; furniture, scanned objects and columns beyond the middle of the wall move with the far part.
    static func setWallLength(_ plan: FloorPlan, wall number: Int, to length: Double) throws -> FloorPlan {
        guard let side = PlanWalls.numbered(plan).first(where: { $0.number == number }) else { throw EditError.noWall }
        guard length.isFinite, length >= 0.3, length <= 50 else { throw EditError.value("Длина стены — от 0,3 до 50 м.") }
        let delta = length - side.length
        guard abs(delta) >= 0.0005 else { return plan }
        let direction = side.direction, shift = direction * delta
        // Corners at the end of the wall (scanned walls rarely meet exactly) and beyond it move.
        let endLine = side.end.dot(direction) - min(0.15, side.length / 3)
        let middleLine = (side.start.dot(direction) + side.end.dot(direction)) / 2
        func corner(_ p: PlanPoint) -> PlanPoint { p.dot(direction) >= endLine ? p + shift : p }
        func item(_ p: PlanPoint) -> PlanPoint { p.dot(direction) > middleLine ? p + shift : p }

        var edited = plan
        edited.floorPolygon = plan.floorPolygon.map(corner)
        var walls: [UUID: PlanSegment] = [:]
        edited.segments = plan.segments.map { segment in
            guard segment.kind == .wall else { return segment }
            var wall = segment
            wall.start = corner(segment.start); wall.end = corner(segment.end)
            walls[wall.id] = wall
            return wall
        }
        try checkNoFlips(old: plan.walls.map { ($0.start, $0.end) }, new: plan.walls.compactMap { walls[$0.id].map { ($0.start, $0.end) } })
        try checkNoFlips(old: edges(plan.floorPolygon), new: edges(edited.floorPolygon))
        guard isValidOutline(edited) else { throw EditError.outline }

        edited.segments = try edited.segments.map { segment in
            guard segment.kind != .wall else { return segment }
            return try carried(segment, from: plan, to: walls, otherwise: item)
        }
        edited.objects = plan.objects.map { object in var o = object; o.center = item(object.center); return o }
        edited.columns = plan.columns.map { column in var c = column; c.center = item(column.center); return c }
        // Детали со скана (короба, ниши, радиаторы…) — как колонны: за серединой стены едут с дальней частью.
        edited.features = plan.features.map { $0.mapped { item($0) } }
        edited.proposals = plan.proposals.map { proposal in
            var p = proposal
            p.furniture = proposal.furniture.map { furniture in
                var f = furniture
                let moved = item(PlanPoint(x: f.x, y: f.y)); f.x = moved.x; f.y = moved.y
                return f
            }
            p.zones = proposal.zones.map { zone in
                var z = zone
                let moved = item(PlanPoint(x: z.x, y: z.y)); z.x = moved.x; z.y = moved.y
                return z
            }
            return p
        }
        edited.editedAt = Date()
        return edited
    }

    // MARK: Ceiling

    /// New ceiling height for the room and its full-height walls (a knee wall under an attic slope or a half wall stays
    /// lower, a gable stays taller: `FloorPlan.wallHeight`); doors and windows that would reach it are made lower.
    static func setCeilingHeight(_ plan: FloorPlan, to height: Double) throws -> FloorPlan {
        guard height.isFinite, height >= 1.8, height <= 8 else { throw EditError.value("Высота потолка — от 1,8 до 8 м.") }
        var edited = plan
        let full = plan.fullWallHeight
        edited.ceilingHeight = height
        edited.segments = plan.segments.map { segment in
            var s = segment
            switch s.kind {
            case .wall:
                // Стены во всю высоту — до потолка; полустенка и стена под скатом мансарды остаются низкими, фронтон — высоким.
                s.height = FloorPlan.wallHeight(s.height, full: full, ceiling: height)
            case .door, .opening:
                s.height = min(s.height, height - 0.05)
            case .window:
                if let sill = s.elevation, sill > height - 0.4 { s.elevation = max(0, height - 0.4) }
                let sill = s.elevation ?? 0.85
                s.height = max(0.3, min(s.height, height - 0.05 - sill))
            }
            return s
        }
        edited.editedAt = Date()
        return edited
    }

    // MARK: Doors and windows

    /// Where an opening is on its wall, as the editor shows it; nil when it lies on no wall.
    static func spec(of id: UUID, in plan: FloorPlan) -> OpeningSpec? {
        for wall in PlanWalls.numbered(plan) {
            guard let opening = (wall.doors + wall.windows).first(where: { $0.segment.id == id }) else { continue }
            let segment = opening.segment
            let hingeAtEnd = segment.kind != .window && wall.project(segment.start).along > wall.project(segment.end).along
            // Millimetres are enough for the editor.
            func mm(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
            return OpeningSpec(kind: segment.kind, wall: wall.number, from: mm(opening.from), width: mm(opening.to - opening.from),
                               height: mm(segment.height), sill: segment.kind == .window ? mm(segment.elevation ?? 0.85) : 0, hingeAtEnd: hingeAtEnd,
                               window: segment.kind == .window ? segment.window : nil, door: segment.kind == .door ? segment.door : nil)
        }
        return nil
    }

    /// Adds a door, an opening without a door or a window (plans from the AR contour have none of them).
    static func addOpening(_ plan: FloorPlan, _ spec: OpeningSpec) throws -> (plan: FloorPlan, id: UUID) {
        let segment = try opening(spec, id: UUID(), in: plan, ignoring: nil)
        var edited = plan
        edited.segments.append(segment)
        // Стена 1 — с входом: новая дверь может им стать, и номера стен сдвинутся (детали, мебель и замеры — за своей).
        edited = renumbered(edited, from: plan)
        edited.editedAt = Date()
        return (edited, segment.id)
    }

    static func updateOpening(_ plan: FloorPlan, id: UUID, to spec: OpeningSpec) throws -> FloorPlan {
        guard let index = plan.segments.firstIndex(where: { $0.id == id && $0.kind != .wall }) else { throw EditError.opening("Этого проёма уже нет на плане.") }
        let old = plan.segments[index]
        var segment = try opening(spec, id: id, in: plan, ignoring: id)
        // Правка размеров или места не стирает тип: форма без типа оставляет тип прежнего окна или двери того же вида.
        if segment.kind == .window, segment.window == nil, old.kind == .window { segment.window = old.window }
        if segment.kind == .door, segment.door == nil, old.kind == .door { segment.door = old.door }
        // Куда открывалась дверь на скане — тоже её свойство (петли «Створка ⇄» переносит, сторону — нет).
        if segment.kind == .door, old.kind == .door { segment.scanOpensOut = old.scanOpensOut }
        var edited = plan
        edited.segments[index] = segment
        edited = renumbered(edited, from: plan)
        edited.editedAt = Date()
        return edited
    }

    // MARK: Тип окна или двери

    /// Тип проёма без проверок геометрии: окну — только тип окна, двери с полотном — только тип двери, проёму — ничего.
    /// nil снимает тип. Проёма нет — план не меняется.
    static func setType(_ plan: FloorPlan, id: UUID, window: WindowSpec?, door: DoorSpec?) -> FloorPlan {
        guard let index = plan.segments.firstIndex(where: { $0.id == id && $0.kind != .wall }) else { return plan }
        var edited = plan
        let kind = plan.segments[index].kind
        edited.segments[index].window = kind == .window ? window : nil
        edited.segments[index].door = kind == .door ? door : nil
        edited.editedAt = Date()
        return edited
    }

    /// «Применить ко всем окнам»: тип окна всем окнам плана (`onlyUntyped` — только окнам без типа). Створки
    /// раскладываются по ширине каждого окна (`WindowSpec.typicalSashes`) с тем же видом открывания, что в образце.
    static func applyWindowType(_ plan: FloorPlan, _ spec: WindowSpec, onlyUntyped: Bool) -> FloorPlan {
        let opener = spec.sashes.first(where: \.opens) ?? .tiltTurn
        var edited = plan
        var changed = false
        for index in edited.segments.indices where edited.segments[index].kind == .window {
            if onlyUntyped && edited.segments[index].window != nil { continue }
            var typed = spec
            typed.sashes = WindowSpec.typicalSashes(width: edited.segments[index].length, opener: opener)
            if edited.segments[index].isFloorWindow { typed.sill = false }
            edited.segments[index].window = typed
            changed = true
        }
        if changed { edited.editedAt = Date() }
        return edited
    }

    /// «Применить ко всем межкомнатным дверям»: только двери с полотном без типа или межкомнатного вида
    /// (входную, балконную, раздвижную и пенал не трогает). Проём шире 1,3 м получает две створки.
    /// Образец не межкомнатного вида ничего не меняет.
    static func applyDoorType(_ plan: FloorPlan, _ spec: DoorSpec, onlyUntyped: Bool) -> FloorPlan {
        guard spec.kind == .interior else { return plan }
        var edited = plan
        var changed = false
        for index in edited.segments.indices where edited.segments[index].isDoorLeaf {
            let current = edited.segments[index].door
            if let current, onlyUntyped || current.kind != .interior { continue }
            var typed = spec
            typed.leaves = edited.segments[index].length > 1.3 ? 2 : 1
            edited.segments[index].door = typed
            changed = true
        }
        if changed { edited.editedAt = Date() }
        return edited
    }

    // MARK: Лишнее со скана

    /// Убрать стену (лишняя со скана или её больше нет): её двери и окна уходят вместе с ней, пол остаётся.
    static func removeWall(_ plan: FloorPlan, number: Int) throws -> FloorPlan {
        guard let side = PlanWalls.numbered(plan).first(where: { $0.number == number }) else { throw EditError.noWall }
        guard plan.walls.count > 1 else { throw EditError.value("Это единственная стена — удалите весь план.") }
        let gone = Set([side.segment.id] + (side.doors + side.windows).map(\.segment.id))
        var edited = plan
        edited.segments.removeAll { gone.contains($0.id) }
        // Номера остальных стен могут сдвинуться: детали и мебель «у стены N» остаются у своей стены.
        edited = renumbered(edited, from: plan)
        edited.editedAt = Date()
        return edited
    }

    /// Убрать предмет, который нашёл сканер (мебель, техника), — например, если его вывезут.
    static func removeObject(_ plan: FloorPlan, id: UUID) -> FloorPlan {
        var edited = plan
        edited.objects.removeAll { $0.id == id }
        edited.editedAt = Date()
        return edited
    }

    static func removeOpening(_ plan: FloorPlan, id: UUID) -> FloorPlan {
        var edited = plan
        edited.segments.removeAll { $0.id == id && $0.kind != .wall }
        edited = renumbered(edited, from: plan)
        edited.editedAt = Date()
        return edited
    }

    private static func opening(_ spec: OpeningSpec, id: UUID, in plan: FloorPlan, ignoring: UUID?) throws -> PlanSegment {
        guard spec.kind != .wall else { throw EditError.opening("Выберите дверь, проём или окно.") }
        guard let wall = PlanWalls.numbered(plan).first(where: { $0.number == spec.wall }) else { throw EditError.noWall }
        let name = spec.kind == .window ? "Окно" : (spec.kind == .door ? "Дверь" : "Проём")
        guard [spec.from, spec.width, spec.height, spec.sill].allSatisfy(\.isFinite) else { throw EditError.value("Введите размеры числами.") }
        guard spec.width >= 0.3, spec.width <= 6 else { throw EditError.opening("Ширина — от 0,3 до 6 м.") }
        guard spec.from >= -0.001, spec.from + spec.width <= wall.length + 0.001 else {
            throw EditError.opening(String(format: translate("%@ выходит за стену %lld: её длина %@ м."), translate(name), wall.number, meters(wall.length)))
        }
        let top = spec.kind == .window ? spec.sill + spec.height : spec.height
        guard spec.height >= 0.3, top <= plan.ceilingHeight + 0.001, spec.sill >= 0 else {
            if spec.kind == .window, spec.sill > 0.001 {
                throw EditError.opening(String(format: translate("Окно не помещается: подоконник %@ + высота %@ = %@ м, а потолок %@ м. Уменьшите подоконник или включите «Окно в пол»."),
                                               meters(spec.sill), meters(spec.height), meters(top), meters(plan.ceilingHeight)))
            }
            throw EditError.opening(String(format: translate("%@ не помещается по высоте: потолок %@ м."), translate(name), meters(plan.ceilingHeight)))
        }
        let from = max(0, spec.from), to = min(wall.length, spec.from + spec.width)
        for other in wall.doors + wall.windows where other.segment.id != ignoring {
            if min(to, other.to) - max(from, other.from) > 0.01 {
                throw EditError.opening(String(format: translate("%@ заходит на другой проём этой стены (%@–%@ м от начала)."), translate(name), meters(other.from), meters(other.to)))
            }
        }
        let a = wall.point(from), b = wall.point(to)
        let hingeAtEnd = spec.kind != .window && spec.hingeAtEnd
        return PlanSegment(id: id, kind: spec.kind, start: hingeAtEnd ? b : a, end: hingeAtEnd ? a : b, height: spec.height,
                           elevation: spec.kind == .window ? spec.sill : 0,
                           window: spec.kind == .window ? spec.window : nil, door: spec.kind == .door ? spec.door : nil)
    }

    // MARK: Square corners

    /// Squares corners that are a few degrees off: every outline edge within `tolerance` degrees of the plan axes is
    /// turned onto the axis, the corners are recomputed, and walls, doors, windows, objects, columns and furniture
    /// follow their nearest edge. Returns the plan and how many corners moved (0 — the corners were already square).
    static func straightened(_ plan: FloorPlan, tolerance: Double = 12) throws -> (plan: FloorPlan, corners: Int) {
        guard plan.floorPolygon.count >= 3 else { throw EditError.value("В этом плане нет контура пола — выпрямлять нечего.") }
        // Edges whose ends are nearly in line are one edge.
        var old = plan.floorPolygon
        var merged = true
        while merged && old.count > 3 {
            merged = false
            for i in old.indices {
                let a = old[(i + old.count - 1) % old.count], b = old[i], c = old[(i + 1) % old.count]
                let ab = b - a, bc = c - b
                guard ab.length > 1e-9, bc.length > 1e-9 else { old.remove(at: i); merged = true; break }
                if abs(ab.cross(bc)) / (ab.length * bc.length) < sin(2 * .pi / 180), ab.dot(bc) > 0 { old.remove(at: i); merged = true; break }
            }
        }
        let limit = tolerance * .pi / 180
        let lines: [(point: PlanPoint, direction: PlanPoint)] = old.indices.map { i in
            let a = old[i], b = old[(i + 1) % old.count]
            let angle = atan2(b.y - a.y, b.x - a.x)
            let axis = (angle / (.pi / 2)).rounded() * (.pi / 2)
            let turned = abs(angle - axis) <= limit ? axis : angle
            return ((a + b) * 0.5, PlanPoint(x: cos(turned), y: sin(turned)))
        }
        var corners: [PlanPoint] = []
        for i in old.indices {
            let previous = lines[(i + old.count - 1) % old.count], next = lines[i]
            let denominator = previous.direction.cross(next.direction)
            guard abs(denominator) > 1e-6 else { corners.append(old[i]); continue }
            let t = (next.point - previous.point).cross(next.direction) / denominator
            corners.append(previous.point + previous.direction * t)
        }
        let moved = zip(old, corners).filter { $0.distance(to: $1) > 0.005 }.count
        guard moved > 0 || old.count != plan.floorPolygon.count else { return (plan, 0) }
        guard zip(old, corners).allSatisfy({ $0.distance(to: $1) < 0.4 }), PlanMath.isSimple(corners),
              abs(abs(PlanMath.signedArea2(corners)) - abs(PlanMath.signedArea2(old))) <= abs(PlanMath.signedArea2(old)) * 0.1 else {
            throw EditError.value("Не удалось выпрямить: углы этого плана слишком далеки от прямых.")
        }

        // Everything follows its nearest edge: the same distance along it and from it, turned with it.
        let oldEdges = old.indices.map { (old[$0], old[($0 + 1) % old.count]) }
        let newEdges = corners.indices.map { (corners[$0], corners[($0 + 1) % corners.count]) }
        func nearest(_ p: PlanPoint) -> Int {
            oldEdges.indices.min { PlanMath.distance(p, toSegment: oldEdges[$0].0, oldEdges[$0].1) < PlanMath.distance(p, toSegment: oldEdges[$1].0, oldEdges[$1].1) } ?? 0
        }
        func frame(_ edge: (PlanPoint, PlanPoint)) -> (origin: PlanPoint, x: PlanPoint, y: PlanPoint, length: Double) {
            let d = edge.1 - edge.0, length = max(1e-9, d.length)
            let x = d * (1 / length)
            return (edge.0, x, PlanPoint(x: -x.y, y: x.x), length)
        }
        func map(_ p: PlanPoint, edge index: Int) -> PlanPoint {
            let from = frame(oldEdges[index]), to = frame(newEdges[index])
            let along = (p - from.origin).dot(from.x) / from.length, across = (p - from.origin).dot(from.y)
            return to.origin + to.x * (along * to.length) + to.y * across
        }
        func map(_ p: PlanPoint) -> PlanPoint { map(p, edge: nearest(p)) }
        func turn(_ p: PlanPoint) -> Double {
            let index = nearest(p)
            let a = oldEdges[index].1 - oldEdges[index].0, b = newEdges[index].1 - newEdges[index].0
            return atan2(a.cross(b), a.dot(b))
        }

        var edited = plan
        edited.floorPolygon = corners
        edited.segments = plan.segments.map { segment in
            var s = segment
            s.start = map(segment.start); s.end = map(segment.end)
            return s
        }
        edited.objects = plan.objects.map { object in
            var o = object
            o.rotation += turn(object.center); o.center = map(object.center)
            return o
        }
        edited.columns = plan.columns.map { column in
            var c = column
            c.rotation += turn(column.center); c.center = map(column.center)
            return c
        }
        edited.features = plan.features.map { feature in
            feature.mapped({ map($0) }, turn: feature.center.map { turn($0) } ?? 0)
        }
        // Геометрия по скану: начала карт — вместе с планом (поворот — как у середины комнаты).
        let middle = PlanPoint(x: (plan.bounds.minX + plan.bounds.maxX) / 2, y: (plan.bounds.minY + plan.bounds.maxY) / 2)
        edited.survey = plan.survey?.mapped({ map($0) }, turn: turn(middle))
        edited.proposals = plan.proposals.map { proposal in
            var p = proposal
            p.furniture = proposal.furniture.map { furniture in
                var f = furniture
                let center = PlanPoint(x: f.x, y: f.y), moved = map(center)
                f.rotation = FurnitureEditor.normalized(f.rotation + turn(center) * 180 / .pi)
                f.x = moved.x; f.y = moved.y
                return f
            }
            p.zones = proposal.zones.map { zone in
                var z = zone
                let moved = map(PlanPoint(x: z.x, y: z.y)); z.x = moved.x; z.y = moved.y
                return z
            }
            return p
        }
        edited.editedAt = Date()
        return (edited, max(moved, plan.floorPolygon.count - old.count))
    }

    // MARK: Helpers

    /// The opening after its wall changed: the same distance to the nearer corner of the wall, kept on the wall.
    private static func carried(_ opening: PlanSegment, from plan: FloorPlan, to walls: [UUID: PlanSegment], otherwise move: (PlanPoint) -> PlanPoint) throws -> PlanSegment {
        var result = opening
        let host = plan.walls.filter { wall in
            [opening.start, opening.end].allSatisfy { PlanMath.distance($0, toSegment: wall.start, wall.end) < 0.25 }
        }.min { a, b in
            PlanMath.distance((opening.start + opening.end) * 0.5, toSegment: a.start, a.end) < PlanMath.distance((opening.start + opening.end) * 0.5, toSegment: b.start, b.end)
        }
        guard let host, let new = walls[host.id], host.length > 1e-6, new.length > 1e-6 else {
            let mid = (opening.start + opening.end) * 0.5, shift = move(mid) - mid
            result.start = opening.start + shift; result.end = opening.end + shift
            return result
        }
        let u = (host.end - host.start) * (1 / host.length), n = PlanPoint(x: -u.y, y: u.x)
        let u2 = (new.end - new.start) * (1 / new.length), n2 = PlanPoint(x: -u2.y, y: u2.x)
        var a0 = (opening.start - host.start).dot(u), a1 = (opening.end - host.start).dot(u)
        let o0 = (opening.start - host.start).dot(n), o1 = (opening.end - host.start).dot(n)
        if (a0 + a1) / 2 > host.length / 2 {
            // Keeps its distance to the end of the wall.
            a0 += new.length - host.length; a1 += new.length - host.length
        }
        let low = min(a0, a1), high = max(a0, a1)
        guard high - low <= new.length + 1e-6 else {
            throw EditError.opening(String(format: translate("Проём шириной %@ м не помещается на стене длиной %@ м."), meters(high - low), meters(new.length)))
        }
        let slide = low < 0 ? -low : (high > new.length ? new.length - high : 0)
        a0 += slide; a1 += slide
        result.start = new.start + u2 * a0 + n2 * o0
        result.end = new.start + u2 * a1 + n2 * o1
        return result
    }

    private static func edges(_ polygon: [PlanPoint]) -> [(PlanPoint, PlanPoint)] {
        polygon.count >= 3 ? polygon.indices.map { (polygon[$0], polygon[($0 + 1) % polygon.count]) } : []
    }

    /// Lines keep their direction and some length: a wall shortened past its other end would turn inside out.
    private static func checkNoFlips(old: [(PlanPoint, PlanPoint)], new: [(PlanPoint, PlanPoint)]) throws {
        for (before, after) in zip(old, new) where before.0 != after.0 || before.1 != after.1 {
            let a = before.1 - before.0, b = after.1 - after.0
            if a.length < 1e-6 { continue }
            if b.length < min(0.05, a.length / 2) || a.dot(b) <= 0 { throw EditError.outline }
        }
    }

    private static func isValidOutline(_ plan: FloorPlan) -> Bool {
        guard plan.floorPolygon.count >= 3 else { return true }
        return PlanMath.isSimple(plan.floorPolygon) && plan.area >= 0.5
    }

    /// A size typed by hand: «3,42», «3.42 м», centimetres «342» or «342 см», millimetres «3420 мм»; nil when it is no number.
    static func parseMeters(_ text: String) -> Double? {
        let lower = text.lowercased()
        let digits = String(lower.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." })
        guard !digits.isEmpty, let value = Double(digits), value.isFinite else { return nil }
        if lower.contains("мм") || lower.contains("mm") { return value / 1000 }
        if lower.contains("см") || lower.contains("cm") { return value / 100 }
        // Число с запятой — всегда метры: «40,00» из формы не должно стать 0,4 м.
        if digits.contains(".") { return value }
        if value > 3000 { return value / 1000 }
        if value > 50 { return value / 100 }
        return value
    }

    static func meters(_ value: Double) -> String {
        String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",")
    }
}

// MARK: - Колонны, пилоны и сверка с рулеткой

extension PlanEditor {
    /// Самая тонкая и самая толстая колонна, которую можно поставить на план, м (в каждую сторону).
    static let columnSizes: ClosedRange<Double> = 0.05...2

    /// Новая колонна. Проверяет: центр внутри контура комнаты, размеры 0,05…2 м, не пересекает другую колонну.
    /// attached == true — прижимает к ближайшей стене (snapToWall). Возвращает план с `editedAt = Date()`.
    static func addColumn(_ plan: FloorPlan, _ column: PlanColumn) throws -> FloorPlan {
        var fresh = column
        if plan.columns.contains(where: { $0.id == fresh.id }) { fresh.id = UUID() }
        let placed = try checkedColumn(fresh, in: plan)
        var edited = plan
        edited.columns.append(placed)
        edited.editedAt = Date()
        return edited
    }

    /// Та же проверка; колонну ищет по id (нет — EditError.value(...)).
    static func updateColumn(_ plan: FloorPlan, _ column: PlanColumn) throws -> FloorPlan {
        guard let index = plan.columns.firstIndex(where: { $0.id == column.id }) else {
            if column.attached { throw EditError.value("Этого пилона уже нет на плане.") }
            throw EditError.value("Этой колонны уже нет на плане.")
        }
        let placed = try checkedColumn(column, in: plan)
        var edited = plan
        edited.columns[index] = placed
        edited.editedAt = Date()
        return edited
    }

    static func removeColumn(_ plan: FloorPlan, id: UUID) -> FloorPlan {
        var edited = plan
        edited.columns.removeAll { $0.id == id }
        edited.editedAt = Date()
        return edited
    }

    /// Пилон к стене: поворот по ближайшей стене, задняя сторона (−y колонны) — на внутренней линии стены, ось +y — в комнату.
    /// Вдоль стены колонна остаётся, где была, но не выходит за её концы.
    static func snapToWall(_ column: PlanColumn, in plan: FloorPlan) -> PlanColumn {
        let walls = PlanWalls.numbered(plan)
        func gap(_ wall: WallSide) -> Double { PlanMath.distance(column.center, toSegment: wall.start, wall.end) }
        guard let wall = walls.min(by: { gap($0) < gap($1) }) else { return column }
        var snapped = column
        if snapped.shape == .round { snapped.depth = snapped.width }
        let half = snapped.width / 2
        let along = wall.project(column.center).along
        let position = wall.length >= snapped.width ? min(max(along, half), wall.length - half) : wall.length / 2
        // Ось +y колонны (PlanRect.axisY = (−sin r, cos r)) смотрит в комнату, ось x — вдоль стены.
        snapped.rotation = atan2(-wall.normal.x, wall.normal.y)
        snapped.center = wall.point(position, offset: snapped.depth / 2)
        snapped.attached = true
        return snapped
    }

    /// Сверка с рулеткой: стена номер `wall` (PlanWalls.numbered) на самом деле `measured` м. Если разница не больше 5 % —
    /// весь план масштабируется вокруг центра своих границ (стены, проёмы — длины тоже, контур пола, предметы, колонны,
    /// мебель и зоны всех концепций; высоты не меняются; placement не трогать). Больше 5 % — EditError.value с советом
    /// «Похоже, скан ошибся именно на этой стене — поправьте её длину» (для этого есть setWallLength).
    /// Мебель меняет только место (размеры у неё каталожные); предмет у стены так и остаётся у неё вплотную.
    /// `limit` — сколько можно подогнать: у скана 5 %, у плана по фото или рисунку больше — там неточен сам масштаб.
    static func calibrated(_ plan: FloorPlan, wall number: Int, measured: Double, limit: Double = 0.05) throws -> (plan: FloorPlan, factor: Double) {
        let numbered = PlanWalls.numbered(plan)
        guard let side = numbered.first(where: { $0.number == number }) else { throw EditError.noWall }
        guard measured.isFinite, measured >= 0.3, measured <= 50 else { throw EditError.value("Длина стены — от 0,3 до 50 м.") }
        let factor = measured / max(1e-9, side.length)
        guard abs(factor - 1) <= limit + 1e-9 else {
            throw EditError.value("Рулетка и скан расходятся больше, чем на 5 %. Похоже, скан ошибся именно на этой стене — поправьте её длину.")
        }
        // Совпало до долей миллиметра — план и так точный.
        guard abs(factor - 1) >= 1e-6 else { return (plan, 1) }

        let b = plan.bounds
        let middle = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        func scaled(_ point: PlanPoint) -> PlanPoint { middle + (point - middle) * factor }
        /// Новая середина предмета мебели. Размер у него каталожный и не растёт вместе с комнатой, поэтому предмет у стены
        /// (зазор до 10 см) едет так, чтобы на место по рулетке встала его сторона у стены, — иначе кровать ушла бы
        /// в стену или отошла от неё. Остальные предметы просто едут вместе с комнатой.
        func placedCenter(_ footprint: PlanRect) -> PlanPoint {
            var moved = scaled(footprint.center)
            let corners = footprint.corners
            for wall in numbered {
                let offsets: [Double] = corners.map { wall.project($0).offset }
                let alongs: [Double] = corners.map { wall.project($0).along }
                let back = offsets.min() ?? 0
                let from = alongs.min() ?? 0
                let to = alongs.max() ?? 0
                guard back > -0.05, back < 0.1, to > 0.05, from < wall.length - 0.05 else { continue }
                let half = wall.project(footprint.center).offset - back
                moved = moved + wall.normal * ((1 - factor) * half)
            }
            return moved
        }

        var edited = plan
        edited.segments = plan.segments.map { segment in
            var s = segment
            s.start = scaled(segment.start); s.end = scaled(segment.end)
            return s
        }
        edited.floorPolygon = plan.floorPolygon.map(scaled)
        edited.objects = plan.objects.map { object in
            var o = object
            o.center = scaled(object.center)
            o.width = object.width * factor; o.depth = object.depth * factor
            return o
        }
        edited.columns = plan.columns.map { column in
            var c = column
            c.center = scaled(column.center)
            c.width = column.width * factor; c.depth = column.depth * factor
            return c
        }
        // Детали со скана — как колонны: место и размеры в плане вместе с комнатой (высоты не меняются).
        edited.features = plan.features.map { $0.mapped({ scaled($0) }, scale: factor) }
        edited.survey = plan.survey?.mapped({ scaled($0) }, scale: factor)
        edited.proposals = plan.proposals.map { proposal in
            var p = proposal
            // Мебель — только место: размеры у неё каталожные, рулетка их не меняет.
            p.furniture = proposal.furniture.map { furniture in
                var f = furniture
                let moved = placedCenter(furniture.footprint)
                f.x = moved.x; f.y = moved.y
                return f
            }
            p.zones = proposal.zones.map { zone in
                var z = zone
                let moved = scaled(PlanPoint(x: z.x, y: z.y)); z.x = moved.x; z.y = moved.y
                z.width = zone.width * factor; z.depth = zone.depth * factor
                return z
            }
            return p
        }
        edited.editedAt = Date()
        return (edited, factor)
    }

    /// Колонна, готовая встать на план: круглая — с равными сторонами, пилон — у стены, внутри комнаты, не на соседке.
    /// Ошибки называют её так, как человек её видит: «колонна» или «пилон».
    private static func checkedColumn(_ column: PlanColumn, in plan: FloorPlan) throws -> PlanColumn {
        var checked = column
        if checked.shape == .round { checked.depth = checked.width }
        let pilaster = checked.attached
        let numbers: [Double] = [checked.center.x, checked.center.y, checked.width, checked.depth, checked.rotation]
        guard numbers.allSatisfy(\.isFinite) else { throw EditError.value("Введите размеры числами.") }
        func fits(_ size: Double) -> Bool { size >= columnSizes.lowerBound - 1e-9 && size <= columnSizes.upperBound + 1e-9 }
        guard fits(checked.width), fits(checked.depth) else {
            if pilaster { throw EditError.value("Размер пилона — от 5 см до 2 м в каждую сторону.") }
            throw EditError.value("Размер колонны — от 5 см до 2 м в каждую сторону.")
        }
        if pilaster { checked = snapToWall(checked, in: plan) }
        guard plan.contains(checked.center) else {
            if pilaster { throw EditError.value("Пилон оказался за стенами — поставьте его у стены внутри комнаты.") }
            throw EditError.value("Колонна оказалась за стенами — поставьте её внутри комнаты.")
        }
        let footprint = checked.footprint
        let id = checked.id
        if plan.columns.contains(where: { $0.id != id && PlanMath.convexOverlap($0.footprint, footprint) }) {
            if pilaster { throw EditError.value("Пилон заходит на соседнюю колонну — сдвиньте его вдоль стены или сделайте поменьше.") }
            throw EditError.value("Колонна заходит на соседнюю — сдвиньте её или сделайте поменьше.")
        }
        return checked
    }
}

extension PlanMath {
    /// No two edges of the closed polygon cross or touch, except neighbours at their shared corner.
    static func isSimple(_ polygon: [PlanPoint]) -> Bool {
        let n = polygon.count
        guard n >= 3 else { return false }
        for i in 0..<n {
            let a = polygon[i], b = polygon[(i + 1) % n]
            if a.distance(to: b) < 1e-9 { return false }
            for j in (i + 1)..<n {
                let adjacent = j == i + 1 || (i == 0 && j == n - 1)
                let c = polygon[j], d = polygon[(j + 1) % n]
                if adjacent {
                    // Neighbours must not fold back onto each other.
                    let shared = j == i + 1 ? b : a
                    let first = j == i + 1 ? a : b, second = j == i + 1 ? d : c
                    let u = first - shared, v = second - shared
                    if abs(u.cross(v)) < 1e-9 * max(1, u.length * v.length), u.dot(v) > 0 { return false }
                    continue
                }
                if segmentsCross(a, b, c, d) { return false }
                if distance(c, toSegment: a, b) < 1e-6 || distance(d, toSegment: a, b) < 1e-6
                    || distance(a, toSegment: c, d) < 1e-6 || distance(b, toSegment: c, d) < 1e-6 { return false }
            }
        }
        return true
    }
}

// MARK: - Перегородки: новая стена внутри комнаты

extension PlanEditor {
    /// Перегородка поперёк комнаты — прямая стена от контура до контура (голосом: «раздели комнату пополам», «добавь стену»).
    /// axis — куда идёт стена: "x" — вдоль оси x плана (горизонтальная), "y" — вдоль y, "along" — вдоль длинной стороны,
    /// "across" или nil — поперёк длинной стороны (делит длину комнаты на две части).
    /// at — где: доля 0…1 поперёк стены от меньшей координаты; больше 1 — метры от того же края. Высота — потолок комнаты.
    /// Не ставит стену ближе 30 см к краю, вплотную к двери или окну и поверх существующей стены.
    static func partition(_ plan: FloorPlan, axis: String?, at: Double) throws -> (plan: FloorPlan, id: UUID) {
        let line = try partitionLine(plan, axis: axis, at: at)
        return try placeWall(plan, from: line.from, to: line.to)
    }

    /// Перегородка, как `partition`, но конец не упирается в дверь или окно: если на этом месте до проёма меньше 15 см,
    /// стена встаёт на ближайшее место, где проём не мешает (шаг 5 см в обе стороны, не дальше `reach` м и не ближе 30 см
    /// к стене — ни к наружной, ни к другой перегородке). Свободного места рядом нет — как `partition` (та же ошибка). `shift` — сдвиг, метры (0 — на месте).
    static func partitionClear(_ plan: FloorPlan, axis: String?, at: Double, reach: Double = 1.5) throws -> (plan: FloorPlan, id: UUID, shift: Double) {
        let line = try partitionLine(plan, axis: axis, at: at)
        let openings = plan.doors + plan.windows
        func clear(_ line: PartitionLine) -> Bool {
            openings.allSatisfy { o in [line.from, line.to].allSatisfy { PlanMath.distance($0, toSegment: o.start, o.end) >= 0.15 - 1e-9 } }
        }
        /// Оба конца у одной стены (ближе 30 см) — новая встала бы вплотную вдоль неё.
        func besideWall(_ line: PartitionLine) -> Bool {
            plan.walls.contains { w in
                PlanMath.distance(line.from, toSegment: w.start, w.end) < 0.3 && PlanMath.distance(line.to, toSegment: w.start, w.end) < 0.3
            }
        }
        if !clear(line), reach > 0 {
            for k in 1...max(1, Int((reach / 0.05).rounded())) {
                for sign in [1.0, -1.0] {
                    let offset = line.offset + sign * Double(k) * 0.05
                    guard let moved = try? partitionLine(plan, alongX: line.alongX, offset: offset), clear(moved), !besideWall(moved),
                          let placed = try? placeWall(plan, from: moved.from, to: moved.to) else { continue }
                    return (placed.plan, placed.id, offset - line.offset)
                }
            }
        }
        let placed = try placeWall(plan, from: line.from, to: line.to)
        return (placed.plan, placed.id, 0)
    }

    /// Линия перегородки от контура до контура: `alongX` — идёт вдоль x; `offset` — метры от меньшей координаты поперёк.
    private struct PartitionLine {
        var from: PlanPoint, to: PlanPoint, alongX: Bool, offset: Double
    }

    private static func partitionLine(_ plan: FloorPlan, axis: String?, at: Double) throws -> PartitionLine {
        let outline = plan.outline
        guard outline.count >= 3 else { throw EditError.value("В этом плане нет контура пола — перегородку ставить некуда.") }
        guard at.isFinite, at > 0 else { throw EditError.value("Место перегородки — доля от 0 до 1 или метры от края.") }
        let xs = outline.map(\.x), ys = outline.map(\.y)
        let spanX = (xs.max() ?? 0) - (xs.min() ?? 0), spanY = (ys.max() ?? 0) - (ys.min() ?? 0)
        // true — стена идёт вдоль x (y постоянный), false — вдоль y (x постоянный).
        let alongX: Bool
        switch axis?.lowercased() {
        case "x": alongX = true
        case "y": alongX = false
        case "along": alongX = spanX >= spanY
        default: alongX = spanX < spanY
        }
        let span = alongX ? spanY : spanX
        return try partitionLine(plan, alongX: alongX, offset: at > 1 ? at : at * span)
    }

    private static func partitionLine(_ plan: FloorPlan, alongX: Bool, offset: Double) throws -> PartitionLine {
        let outline = plan.outline
        let xs = outline.map(\.x), ys = outline.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0, minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        let span = alongX ? maxY - minY : maxX - minX
        guard offset >= 0.3 - 1e-9, span - offset >= 0.3 - 1e-9 else {
            throw EditError.value("Перегородка слишком близко к стене — нужно хотя бы 30 см до неё.")
        }
        let origin = alongX ? PlanPoint(x: minX - 1, y: minY + offset) : PlanPoint(x: minX + offset, y: minY - 1)
        let direction = alongX ? PlanPoint(x: 1, y: 0) : PlanPoint(x: 0, y: 1)
        let inside = insideIntervals(outline, origin: origin, direction: direction)
        guard let longest = inside.max(by: { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }) else {
            throw EditError.value("Здесь перегородку не поставить: линия не проходит через комнату.")
        }
        return PartitionLine(from: origin + direction * longest.lowerBound, to: origin + direction * longest.upperBound, alongX: alongX, offset: offset)
    }

    /// Стена от точки до точки (метры плана). Концы за контуром обрезаются по нему, конец ближе 15 см к контуру
    /// дотягивается до него; стена, которая выходит из комнаты и снова входит, не ставится. Высота — потолок комнаты.
    static func addWall(_ plan: FloorPlan, from: PlanPoint, to: PlanPoint) throws -> (plan: FloorPlan, id: UUID) {
        guard [from.x, from.y, to.x, to.y].allSatisfy(\.isFinite) else { throw EditError.value("Введите размеры числами.") }
        let length = from.distance(to: to)
        guard length >= 0.3 else { throw EditError.value("Стена короче 30 см — так её не поставить.") }
        let outline = plan.outline
        guard outline.count >= 3 else { return try placeWall(plan, from: from, to: to) }
        let direction = (to - from) * (1 / length)
        let inside = insideIntervals(outline, origin: from, direction: direction)
        let middle = length / 2
        guard let host = inside.first(where: { $0.lowerBound <= middle && middle <= $0.upperBound }) else {
            throw EditError.value("Стена выходит за контур комнаты.")
        }
        // Вышла из комнаты и вошла снова (через нишу или выступ Г‑образной комнаты) — это уже не одна стена.
        if inside.contains(where: { $0 != host && $0.upperBound > 0.01 && $0.lowerBound < length - 0.01 }) {
            throw EditError.value("Стена выходит за контур комнаты.")
        }
        let snap = 0.15
        let low = host.lowerBound > 0 || -host.lowerBound <= snap ? host.lowerBound : 0
        let high = host.upperBound < length || host.upperBound - length <= snap ? host.upperBound : length
        return try placeWall(plan, from: from + direction * low, to: from + direction * high)
    }

    /// Номера стен после правки, которая добавила или убрала стену, дверь или проём (стена 1 — с входом): детали со
    /// скана, мебель «у стены N» и замеры остаются у той же стены (по сегменту и стороне), у убранной — без номера.
    static func renumbered(_ edited: FloorPlan, from original: FloorPlan) -> FloorPlan {
        // Сторона стены: у перегородки две стороны на одном сегменте, у каждой свой номер.
        func key(_ side: WallSide) -> String {
            "\(side.segment.id)" + ((side.segment.end - side.segment.start).cross(side.normal) > 0 ? "+" : "-")
        }
        let before = Dictionary(PlanWalls.numbered(original).map { ($0.number, key($0)) }, uniquingKeysWith: { a, _ in a })
        let after = Dictionary(PlanWalls.numbered(edited).map { (key($0), $0.number) }, uniquingKeysWith: { a, _ in a })
        func map(_ number: Int?) -> Int? {
            guard let number, let id = before[number] else { return number }
            return after[id]
        }
        var plan = edited
        plan.features = edited.features.map { feature in
            var f = feature
            f.wall = map(feature.wall)
            return f
        }
        // Замеры убранной стены — тоже убрать: иначе её номер останется и у следующей стены (две «стены 2»).
        let gone = Set(before.compactMap { after[$0.value] == nil ? $0.key : nil })
        plan.survey = edited.survey?.removingWalls(gone).renumbered { map($0) }
        plan.proposals = edited.proposals.map { proposal in
            var p = proposal
            p.furniture = proposal.furniture.map { furniture in
                var f = furniture
                f.wall = map(furniture.wall)
                return f
            }
            return p
        }
        return plan
    }

    /// План правят (черновик снят с `original`), а в хранилище тем временем дописались детали и замеры скана — их ищет
    /// ИИ уже после сохранения скана (`stored`). Черновик сохраняется поверх, поэтому новые детали (каких не было в
    /// `original`) и замеры, если они появились или сменились, переносятся в него — в номера его стен (у убранных
    /// стен — без номера, их замеры — долой).
    static func carryingLateScan(_ draft: FloorPlan, original: FloorPlan, stored: FloorPlan) -> FloorPlan {
        var out = draft
        let known = Set(original.features.map(\.id))
        let added = stored.features.filter { !known.contains($0.id) }
        let surveyChanged = stored.survey != original.survey
        if !added.isEmpty || surveyChanged {
            var late = draft
            late.features = added
            late.survey = stored.survey
            late.proposals = []
            late = renumbered(late, from: stored)
            out.features = PlanFeatures.merge(draft.features, adding: late.features)
            if surveyChanged { out.survey = late.survey }
        }
        // Высоту потолка уточняет тот же замер; поправили её в черновике — остаётся правка.
        if stored.ceilingHeight != original.ceilingHeight, draft.ceilingHeight == original.ceilingHeight {
            out = out.withScannedCeiling(stored.ceilingHeight)
        }
        // 3D‑модель комнаты собралась — сколько в ней снято и предметов; не собралась — ссылки на неё больше нет.
        if let folder = original.scan3D?.folder, draft.scan3D?.folder == folder {
            if let model = stored.scan3D {
                if model.folder == folder { out.scan3D?.seen = model.seen; out.scan3D?.items = model.items }
            } else {
                out.scan3D = nil
            }
        }
        return out
    }

    /// Проверенная новая стена: длина 0,3…50 м, концы не упираются в дверь или окно, не поверх другой стены.
    private static func placeWall(_ plan: FloorPlan, from: PlanPoint, to: PlanPoint) throws -> (plan: FloorPlan, id: UUID) {
        let length = from.distance(to: to)
        guard length >= 0.3 - 1e-9 else { throw EditError.value("Стена короче 30 см — так её не поставить.") }
        guard length <= 50 else { throw EditError.value("Длина стены — от 0,3 до 50 м.") }
        for opening in plan.doors + plan.windows {
            if [from, to].contains(where: { PlanMath.distance($0, toSegment: opening.start, opening.end) < 0.05 }) {
                throw EditError.value("Новая стена упирается в дверь или окно — поставьте её чуть в стороне.")
            }
        }
        for wall in plan.walls {
            let onWall = [from, to].allSatisfy { PlanMath.distance($0, toSegment: wall.start, wall.end) < 0.05 }
            let underNew = [wall.start, wall.end].allSatisfy { PlanMath.distance($0, toSegment: from, to) < 0.05 }
            if onWall || underNew { throw EditError.value("Здесь уже есть стена.") }
        }
        let wall = PlanSegment(kind: .wall, start: from, end: to, height: plan.ceilingHeight)
        var edited = plan
        edited.segments.append(wall)
        edited = renumbered(edited, from: plan)
        edited.editedAt = Date()
        return (edited, wall.id)
    }

    /// Отрезки прямой `origin + direction * t` внутри многоугольника (t — в единицах direction), по возрастанию.
    /// Касание вершины не делит отрезок; соседние отрезки, сходящиеся в точке, сливаются.
    static func insideIntervals(_ polygon: [PlanPoint], origin: PlanPoint, direction: PlanPoint) -> [ClosedRange<Double>] {
        guard polygon.count >= 3, direction.length > 1e-12 else { return [] }
        var hits: [Double] = []
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            // Со знаком: по какую сторону прямой лежит вершина (0 считается «по одну сторону» — правило полуоткрытого ребра).
            let da = direction.cross(a - origin), db = direction.cross(b - origin)
            guard (da > 0) != (db > 0) else { continue }
            let edge = b - a
            let denominator = direction.cross(edge)
            guard abs(denominator) > 1e-12 else { continue }
            let t = (a - origin).cross(edge) / denominator
            hits.append(t)
        }
        hits.sort()
        var out: [ClosedRange<Double>] = []
        for k in stride(from: 0, to: hits.count - 1, by: 1) {
            let t0 = hits[k], t1 = hits[k + 1]
            guard t1 - t0 > 1e-9 else { continue }
            let mid = origin + direction * ((t0 + t1) / 2)
            guard PlanMath.contains(polygon, mid) else { continue }
            if let last = out.last, abs(last.upperBound - t0) < 1e-9 {
                out[out.count - 1] = last.lowerBound...t1
            } else {
                out.append(t0...t1)
            }
        }
        return out
    }
}
