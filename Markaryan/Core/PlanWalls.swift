import Foundation

/// A wall as the layout sees it: numbered, oriented clockwise on screen, with the side that faces the room
/// and the doors and windows that lie on it.
struct WallSide {
    struct Opening {
        /// Metres from `start` along the wall.
        let from: Double
        let to: Double
        let segment: PlanSegment
        var middle: Double { (from + to) / 2 }
    }

    /// 1, 2, 3… clockwise on screen, starting from the wall with the entrance door.
    let number: Int
    let segment: PlanSegment
    let start: PlanPoint
    let end: PlanPoint
    /// Unit vector from `start` to `end`.
    let direction: PlanPoint
    /// Unit vector into the room.
    let normal: PlanPoint
    let length: Double
    var doors: [Opening] = []
    var windows: [Opening] = []
    /// Сторона перегородки внутри комнаты (у перегородки две стороны — два номера, после стен по контуру).
    var isPartition = false

    /// Point on the wall `distance` metres from its start, moved `offset` metres into the room.
    func point(_ distance: Double, offset: Double = 0) -> PlanPoint { start + direction * distance + normal * offset }
    /// Position of a point along the wall (metres from `start`) and its distance from the wall line (positive inside).
    func project(_ point: PlanPoint) -> (along: Double, offset: Double) { ((point - start).dot(direction), (point - start).dot(normal)) }
    /// Rotation (degrees) of an item whose back is against this wall and whose front faces the room.
    var itemRotation: Double { atan2(-normal.x, normal.y) * 180 / .pi }
}

enum PlanWalls {
    /// Walls shorter than this are scan fragments, not places for furniture.
    static let minimumLength = 0.3

    /// The room for the AI: numbered walls with their doors and windows and the fixtures the scan found — no coordinates,
    /// because the AI only says which wall or corner, and the layout engine does the geometry.
    static func aiDescription(_ plan: FloorPlan) -> String {
        let walls = numbered(plan)
        func r(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        let wallItems: [[String: Any]] = walls.map { wall in
            var item: [String: Any] = ["number": wall.number, "length": r(wall.length)]
            if !wall.doors.isEmpty {
                item["doors"] = wall.doors.map { ["type": doorType($0.segment), "from": r($0.from), "to": r($0.to)] as [String: Any] }
            }
            if wall.isPartition { item["partition"] = true }
            if !wall.windows.isEmpty {
                item["windows"] = wall.windows.map { window -> [String: Any] in
                    var value: [String: Any] = ["from": r(window.from), "to": r(window.to), "height": r(window.segment.height)]
                    if let sill = window.segment.elevation { value["sill"] = r(sill) }
                    return value
                }
            }
            return item
        }
        let objects: [[String: Any]] = plan.objects.map { object in
            let nearest = walls.min { PlanMath.distance(object.center, toSegment: $0.start, $0.end) < PlanMath.distance(object.center, toSegment: $1.start, $1.end) }
            return ["name": object.name, "nearWall": nearest?.number ?? 0]
        }
        var payload: [String: Any] = [
            "units": "метры",
            "floorArea": r(plan.area),
            "ceilingHeight": r(plan.ceilingHeight),
            "size": "\(r(plan.width)) × \(r(plan.depth))",
            "walls": wallItems,
            "wallNumbering": "по часовой стрелке на плане, стена 1 — с входной дверью (без дверей — верхняя); from/to — метры от начала стены по ходу нумерации",
            "scannedObjects": objects
        ]
        if walls.contains(where: \.isPartition) {
            payload["partitionsNote"] = "Стены с partition: true — стороны перегородки внутри комнаты (у перегородки две стороны, у каждой свой номер, они идут после стен по контуру). Мебель можно ставить к любой стороне; перегородку не убирают и не двигают, сквозь неё не проходят — только через дверь или проём в ней."
        }
        // Колонны и пилоны — часть здания: ИИ ставит мебель вокруг них. Ключи — только когда они есть (без колонн описание прежнее).
        if !plan.columns.isEmpty {
            payload["columns"] = plan.columns.map { columnDescription($0, walls: walls) }
            payload["columnsNote"] = "Колонны и пилоны — несущие части здания, их нельзя убрать или сдвинуть: мебель ставится вокруг них и не заходит на них. Пилон стоит у стены и делит её на два отрезка — поперёк пилона мебель не ставится. nearWall — ближайшая стена, from/to — метры по этой стене, где колонна начинается и кончается, distanceFromWall — отступ колонны от стены в метрах."
        }
        // Детали помещения (короба, уступы, ниши, балки, ступени…) — тоже только когда они есть. Названия — по виду детали,
        // свои подписи и заметки человека в описание не идут.
        let details = plan.features.filter(\.countsInEstimate).compactMap { featureDescription($0, walls: walls) }
        if !details.isEmpty {
            payload["details"] = details
            payload["detailsNote"] = "Детали помещения по скану — часть стен, потолка и пола, их нельзя убрать или сдвинуть. Короба, выступы и стояки у стены занимают её отрезок from–to: мебель ставится рядом, а не на них и не сквозь них. На уступ (полку у стены) мебель не ставится, на него можно поставить декор. Ниша — углубление в стене (можно встроить полки или шкаф). Балки, поперечины и короба на потолке опускают потолок до bottom (метры от пола): высокие шкафы под ними ниже bottom. Скат потолка — наклонный потолок: у нижнего края высота bottom, к другому краю выше; высокие шкафы — не под скатом. Ступень и подиум — перепад пола: мебель не ставится на их край. Арка — скруглённый верх проёма. nearWall — ближайшая стена, from/to — метры по ней, distanceFromWall — отступ от стены."
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    /// Деталь для ИИ: вид («короб», «балка»), размер в сантиметрах, ближайшая стена и где по ней деталь начинается
    /// и кончается, отступ от стены; у деталей потолка — высота низа, у деталей пола и уступов — высота.
    /// Погонные (плинтус, карниз, рейки) и мелочи (розетки, светильники) мебели не мешают — их нет.
    private static func featureDescription(_ feature: PlanFeature, walls: [WallSide]) -> [String: Any]? {
        func r(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        func cm(_ value: Double?) -> Int? { value.flatMap { $0.isFinite && $0 > 0 ? Int(($0 * 100).rounded()) : nil } }
        switch feature.kind {
        case .box, .protrusion, .ledge, .niche, .radiatorBox, .tileLedge, .radiator, .beam, .crossbar, .ceilingBox, .ceilingLevel,
             .slopedCeiling, .step, .podium, .pipe, .riser, .arch, .windowSill:
            break
        default:
            return nil
        }
        var item: [String: Any] = ["type": feature.kind.title.lowercased()]
        let size: [Int]
        switch feature.kind {
        case .beam, .crossbar, .ceilingBox:
            size = [cm(feature.length ?? feature.width), cm(feature.depth), cm(feature.height)].compactMap { $0 }
        case .pipe, .riser:
            size = [cm(feature.width)].compactMap { $0 }
        case .niche, .arch:
            size = [cm(feature.width), cm(feature.height)].compactMap { $0 }
        default:
            size = [cm(feature.width), cm(feature.depth), cm(feature.height)].compactMap { $0 }
        }
        if !size.isEmpty {
            item["size"] = (feature.kind == .pipe || feature.kind == .riser ? "⌀" : "") + size.map(String.init).joined(separator: "×") + " см"
        }
        switch feature.kind {
        case .beam, .crossbar, .ceilingBox, .ceilingLevel, .slopedCeiling:
            // У ската — высота нижнего края: под ним высокая мебель не встанет.
            if let bottom = feature.bottom { item["bottom"] = r(bottom) }
        case .ledge, .tileLedge, .radiatorBox, .step, .podium, .windowSill:
            if let top = feature.top { item["height"] = r(top) }
        case .arch:
            if let spring = feature.bottom { item["springHeight"] = r(spring) }
        default:
            break
        }
        let wall = feature.wall.flatMap { number in walls.first { $0.number == number } }
            ?? feature.center.flatMap { center in walls.min { PlanMath.distance(center, toSegment: $0.start, $0.end) < PlanMath.distance(center, toSegment: $1.start, $1.end) } }
        if let wall {
            item["nearWall"] = wall.number
            if let rect = feature.planRect {
                let projected = rect.corners.map { wall.project($0) }
                let from = max(0, projected.map(\.along).min() ?? 0), to = min(wall.length, projected.map(\.along).max() ?? 0)
                if to > from {
                    item["from"] = r(from)
                    item["to"] = r(to)
                }
                let gap = projected.map(\.offset).min() ?? 0
                if gap > 0.05 { item["distanceFromWall"] = r(gap) }
            }
        }
        return item
    }

    /// Дверь для ИИ: у раздвижной, пенала и двери наружу створка не заходит в комнату — место у двери можно занять.
    /// Без выбранного типа — как раньше: «дверь» или «проём без двери».
    static func doorType(_ segment: PlanSegment) -> String {
        guard segment.kind == .door else { return "проём без двери" }
        guard let spec = segment.door else { return "дверь" }
        switch spec.kind {
        case .sliding: return "раздвижная дверь (полотно едет вдоль стены, створка в комнату не открывается)"
        case .pocket: return "дверь‑пенал (полотно уходит в стену, створка в комнату не открывается)"
        case .entrance: return spec.opensOut ? "входная дверь (открывается наружу)" : "входная дверь"
        case .balcony: return spec.opensOut ? "балконная дверь (открывается наружу)" : "балконная дверь"
        case .interior: return spec.opensOut ? "дверь (открывается наружу, из комнаты)" : "дверь"
        }
    }

    /// Колонна для ИИ: «колонна» или «пилон», размер в сантиметрах («40×40 см», «⌀30 см»), ближайшая стена,
    /// где по ней колонна начинается и кончается (метры от начала стены по ходу нумерации) и как далеко от неё стоит.
    private static func columnDescription(_ column: PlanColumn, walls: [WallSide]) -> [String: Any] {
        func r(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        let width = Int((column.width * 100).rounded()), depth = Int((column.depth * 100).rounded())
        let size = column.shape == .round ? "⌀\(width) см" : "\(width)×\(depth) см"
        var item: [String: Any] = ["type": column.attached ? "пилон" : "колонна", "size": size]
        let footprint = column.footprint
        func gap(_ wall: WallSide) -> Double {
            footprint.map { PlanMath.distance($0, toSegment: wall.start, wall.end) }.min() ?? .infinity
        }
        guard let wall = walls.min(by: { gap($0) < gap($1) }) else { return item }
        let projected = footprint.map { wall.project($0) }
        let from = projected.map(\.along).min() ?? 0, to = projected.map(\.along).max() ?? 0
        item["nearWall"] = wall.number
        item["from"] = r(max(0, min(wall.length, from)))
        item["to"] = r(max(0, min(wall.length, to)))
        item["distanceFromWall"] = r(max(0, projected.map(\.offset).min() ?? 0))
        return item
    }

    /// Walls numbered clockwise on screen from the entrance (the first door, or the top wall when there is no door).
    /// Перегородки (стены внутри контура, `FloorPlan.partitions`) нумеруются после стен по контуру, чтобы их номера
    /// не сдвигались: каждая — двумя сторонами (сначала та, что смотрит вверх или влево на плане), по порядку сверху вниз
    /// и слева направо. Без перегородок — как раньше.
    static func numbered(_ plan: FloorPlan) -> [WallSide] {
        let inner = plan.partitions.filter { $0.length >= minimumLength }
        let innerIDs = Set(inner.map(\.id))
        let walls = plan.walls.filter { $0.length >= minimumLength && !innerIDs.contains($0.id) }
        guard !walls.isEmpty else { return [] }
        let b = plan.bounds
        let center = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)

        // Orient every wall so that the room is on its right when walking from start to end (clockwise on screen).
        var sides: [(segment: PlanSegment, start: PlanPoint, end: PlanPoint, normal: PlanPoint)] = []
        for wall in walls {
            let d = wall.end - wall.start
            let unit = d * (1 / max(1e-9, d.length))
            var normal = PlanPoint(x: -unit.y, y: unit.x)
            let mid = (wall.start + wall.end) * 0.5
            if plan.contains(mid + normal * 0.2) {
                // keep
            } else if plan.contains(mid - normal * 0.2) {
                normal = normal * -1
            } else if (center - mid).dot(normal) < 0 {
                normal = normal * -1
            }
            let clockwise = PlanPoint(x: normal.y, y: -normal.x)
            let forward = (wall.end - wall.start).dot(clockwise) >= 0
            sides.append((wall, forward ? wall.start : wall.end, forward ? wall.end : wall.start, normal))
        }

        // Order along the outline, clockwise on screen.
        var outline = plan.floorPolygon.count >= 3 ? plan.floorPolygon : []
        if PlanMath.signedArea2(outline) < 0 { outline.reverse() }
        func key(_ point: PlanPoint) -> Double {
            guard outline.count >= 3 else {
                let angle = atan2(point.y - center.y, point.x - center.x)
                return angle < 0 ? angle + 2 * .pi : angle
            }
            var best = (distance: Double.infinity, position: 0.0)
            var walked = 0.0
            for i in outline.indices {
                let a = outline[i], c = outline[(i + 1) % outline.count]
                let edge = c - a, edgeLength = edge.length
                if edgeLength > 1e-9 {
                    let t = max(0, min(1, (point - a).dot(edge) / (edgeLength * edgeLength)))
                    let distance = point.distance(to: a + edge * t)
                    if distance < best.distance - 1e-9 { best = (distance, walked + t * edgeLength) }
                }
                walked += edgeLength
            }
            return best.position
        }
        sides.sort { key(($0.start + $0.end) * 0.5) < key(($1.start + $1.end) * 0.5) }

        // Doors and windows that lie on each wall.
        func openings(_ segments: [PlanSegment], on side: (segment: PlanSegment, start: PlanPoint, end: PlanPoint, normal: PlanPoint)) -> [WallSide.Opening] {
            let direction = (side.end - side.start) * (1 / max(1e-9, side.segment.length))
            return segments.compactMap { opening in
                let a = (opening.start - side.start), c = (opening.end - side.start)
                guard abs(a.dot(side.normal)) < 0.25, abs(c.dot(side.normal)) < 0.25 else { return nil }
                let from = max(0, min(a.dot(direction), c.dot(direction))), to = min(side.segment.length, max(a.dot(direction), c.dot(direction)))
                return to - from > 0.1 ? WallSide.Opening(from: from, to: to, segment: opening) : nil
            }.sorted { $0.from < $1.from }
        }

        // Wall 1 is the wall with the entrance; without doors — the top wall. A door in a partition is not the entrance.
        let innerOpenings = inner.isEmpty ? [] : Set(plan.partitionOpenings.map(\.id))
        let outer = plan.doors.filter { !innerOpenings.contains($0.id) }
        let entrance = outer.first { $0.kind == .door } ?? outer.first
        var first = 0
        if let entrance {
            let mid = (entrance.start + entrance.end) * 0.5
            first = sides.indices.min { PlanMath.distance(mid, toSegment: sides[$0].start, sides[$0].end) < PlanMath.distance(mid, toSegment: sides[$1].start, sides[$1].end) } ?? 0
        } else {
            first = sides.indices.min { a, c in
                let ma = (sides[a].start + sides[a].end) * 0.5, mc = (sides[c].start + sides[c].end) * 0.5
                return abs(ma.y - mc.y) > 0.05 ? ma.y < mc.y : ma.x < mc.x
            } ?? 0
        }
        let ordered = Array(sides[first...] + sides[..<first])
        var result = ordered.enumerated().map { index, side in
            WallSide(number: index + 1, segment: side.segment, start: side.start, end: side.end,
                     direction: (side.end - side.start) * (1 / max(1e-9, side.segment.length)), normal: side.normal, length: side.segment.length,
                     doors: openings(plan.doors, on: side), windows: openings(plan.windows, on: side))
        }
        guard !inner.isEmpty else { return result }

        // Перегородки: сверху вниз, слева направо; у каждой две стороны, стена идёт слева направо, если смотреть с её стороны.
        let sorted = inner.sorted { a, c in
            let ma = (a.start + a.end) * 0.5, mc = (c.start + c.end) * 0.5
            return abs(ma.y - mc.y) > 0.05 ? ma.y < mc.y : ma.x < mc.x
        }
        for wall in sorted {
            let d = (wall.end - wall.start) * (1 / max(1e-9, wall.length))
            var up = PlanPoint(x: -d.y, y: d.x)
            if up.y > 1e-9 || (abs(up.y) <= 1e-9 && up.x > 0) { up = up * -1 }
            for normal in [up, up * -1] {
                let clockwise = PlanPoint(x: normal.y, y: -normal.x)
                let forward = (wall.end - wall.start).dot(clockwise) >= 0
                let side = (segment: wall, start: forward ? wall.start : wall.end, end: forward ? wall.end : wall.start, normal: normal)
                result.append(WallSide(number: result.count + 1, segment: wall, start: side.start, end: side.end, direction: clockwise,
                                       normal: normal, length: wall.length, doors: openings(plan.doors, on: side),
                                       windows: openings(plan.windows, on: side), isPartition: true))
            }
        }
        return result
    }
}
