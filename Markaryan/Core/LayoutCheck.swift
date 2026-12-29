import Foundation

/// A problem in a furniture layout, in words the client understands.
struct LayoutIssue: Hashable {
    /// `column` — предмет заходит на колонну или пилон (их не сдвинуть: двигать надо предмет).
    enum Kind: String { case outside, overlap, door, front, passage, window, column }
    let kind: Kind
    /// Фраза каталога переводов и что стоит на местах «%@»: имена предметов, метры («0,7»).
    let phrase: String
    var values: [String] = []
    /// Indices of the items it is about (in the list that was checked), so an editor can mark them.
    var items: [Int] = []

    /// Фраза по‑русски целиком; на экране — её перевод (`text`).
    var message: String {
        values.reduce(phrase) { text, value in text.range(of: "%@").map { text.replacingCharacters(in: $0, with: value) } ?? text }
    }

    /// Замечания проверки и расстановки (`LayoutEngine`) — фразы каталога.
    static let phrases = [
        "«%@» выходит за стену", "«%@» заходит на пилон — сдвиньте его", "«%@» заходит на колонну — сдвиньте его",
        "«%@» заходит на «%@» — раздвиньте их", "«%@» стоит там, где открывается дверь или проходят люди, — сдвиньте его",
        "Перед «%@» меньше %@ м свободного места", "От входа нет прохода шириной %@ м", "К «%@» нет прохода шириной %@ м", "«%@» закрывает окно",
        "«%@» уменьшен до %@ м по ширине, чтобы поместиться", "«%@» частично закрывает окно — другого места нет",
        "Не поместилось: «%@» — уменьшите размер или уберите другой предмет", "Не поместилось (необязательно): «%@»",
        "Не поставлено: «%@» — нет места для «%@»", "Убрано: «%@» — мест хранения в комнате уже достаточно",
        "Убрано: «%@» — кухня и кухонная техника только на кухне или в кухне‑гостиной", "Убрано: «%@» — не для помещения «%@»"
    ]

    /// Замечание, сохранённое с дизайном готовой фразой (`DesignProposal.layoutNotes`), — снова фраза каталога и что в неё
    /// подставлено. nil — фраза не отсюда.
    static func split(_ message: String) -> (phrase: String, values: [String])? {
        for phrase in phrases {
            let parts = phrase.components(separatedBy: "%@")
            guard message.hasPrefix(parts[0]) else { continue }
            var rest = message.dropFirst(parts[0].count), values: [String] = []
            for (index, part) in parts.enumerated().dropFirst() {
                // Конец фразы — с конца: в имени предмета бывают свои кавычки.
                guard let range = rest.range(of: part, options: index == parts.count - 1 ? [.backwards, .anchored] : []) else { break }
                values.append(String(rest[..<range.lowerBound]))
                rest = rest[range.upperBound...]
            }
            if values.count == parts.count - 1, rest.isEmpty { return (phrase, values) }
        }
        return nil
    }
}

/// Free space a piece of equipment needs in front of it to be used (metres).
enum LayoutRules {
    /// Narrowest passage people can walk through.
    static let passage = 0.7
    /// Gap between the back of an item and the wall line: the scanned line is the inner face of the wall
    /// (`WallBody` draws the wall outward), so only the skirting and a little air.
    static let wallGap = 0.03

    static func frontClearance(_ item: DesignFurniture) -> Double {
        switch item.model {
        case "kitchen": return 0.9
        case "appliance": return 0.7
        case "storage": return item.estimatedHeight >= 1.5 && item.depth >= 0.45 ? 0.7 : 0
        case "desk": return 0.6
        case "sink", "toilet", "shower", "washer": return 0.6
        case "bathtub": return 0.5
        case "stairs": return 0.8
        default: return 0
        }
    }

    /// Chairs, plants and similar small things are moved by hand: they do not close a passage.
    static func isMovable(_ item: DesignFurniture) -> Bool { ["chair", "plant", "floorlamp"].contains(item.model) }

    /// Sides people must be able to reach (local directions of the item); empty — no access needed.
    static func accessSides(_ item: DesignFurniture) -> [PlanPoint] {
        let front = PlanPoint(x: 0, y: 1), back = PlanPoint(x: 0, y: -1), left = PlanPoint(x: -1, y: 0), right = PlanPoint(x: 1, y: 0)
        let n = item.name.lowercased()
        switch item.model {
        case "chair", "plant", "decor", "tv", "floorlamp": return []
        case "bed", "sofa": return [left, right, front]
        case "table": return [front, back, left, right]
        case "storage" where item.estimatedHeight < 1.2 && (n.contains("тумб") || n.contains("комод") || n.contains("полк")) && item.width <= 0.7: return []
        default: return item.blocksFloor ? [front] : []
        }
    }
}

/// Everything about the room that layout checks need, computed once per plan.
struct LayoutSpace {
    let plan: FloorPlan
    let outline: [PlanPoint]
    let walls: [WallSide]
    /// Every wall line (including short fragments) as segments.
    let wallLines: [(PlanPoint, PlanPoint)]
    /// Where a door leaf swings (a quarter circle) or people walk through an opening (a rectangle); convex polygons.
    let doorZones: [[PlanPoint]]
    /// Points just inside every door; the first is the entrance.
    let entrances: [PlanPoint]

    private let step: Double
    private let originX: Double, originY: Double
    private let columns: Int, rows: Int
    /// Cell centres inside the room with their distance to the nearest wall, column or pilaster (nil — outside the room).
    private let wallClearance: [Double?]

    init(plan: FloorPlan) {
        self.plan = plan
        var outline = plan.outline
        if PlanMath.signedArea2(outline) < 0 { outline.reverse() }
        self.outline = outline
        walls = PlanWalls.numbered(plan)
        var lines = plan.walls.map { ($0.start, $0.end) }
        for i in outline.indices { lines.append((outline[i], outline[(i + 1) % outline.count])) }
        wallLines = lines

        var zones: [[PlanPoint]] = []
        var inside: [PlanPoint] = []
        for door in plan.doors {
            let width = max(0.4, door.length)
            let along = (door.end - door.start) * (1 / max(1e-9, door.length))
            let swing = plan.doorSwing(door)
            let normal = (swing.leaf - swing.hinge) * (1 / max(1e-9, swing.leaf.distance(to: swing.hinge)))
            let middle = (door.start + door.end) * 0.5
            /// Створка: четверть круга от петли — из закрытого положения (вдоль стены) в открытое (в комнату).
            func leaf(_ hinge: PlanPoint, toward closed: PlanPoint, radius: Double) -> [PlanPoint] {
                let start = atan2(closed.y - hinge.y, closed.x - hinge.x)
                var sweep = atan2(normal.y, normal.x) - start
                if sweep > .pi { sweep -= 2 * .pi } else if sweep < -.pi { sweep += 2 * .pi }
                return [hinge] + (0...8).map { step in
                    let angle = start + sweep * Double(step) / 8
                    return hinge + PlanPoint(x: cos(angle), y: sin(angle)) * radius
                }
            }
            // Раздвижная, пенал или дверь наружу (по типу или по скану) не машут створкой в комнате — мебель может стоять рядом.
            let spec = door.door
            let noSwing = spec?.kind == .sliding || spec?.kind == .pocket || door.opensOutward
            let swings = door.kind == .door && !noSwing && door.length <= 1.9
            let leaves = spec.map { $0.leaves >= 2 ? 2 : 1 } ?? (door.length <= 1.3 ? 1 : 2)
            if swings && leaves == 1 {
                // Обычная дверь: створка не шире 1 м (скан мог захватить и наличник).
                let latch = swing.hinge.distance(to: door.start) < 1e-6 ? door.end : door.start
                zones.append(leaf(swing.hinge, toward: latch, radius: min(1.0, width)))
            } else if swings {
                // Двустворчатая: две створки по половине ширины.
                zones.append(leaf(door.start, toward: middle, radius: width / 2))
                zones.append(leaf(door.end, toward: middle, radius: width / 2))
            } else {
                // Проём, раздвижная, пенал, дверь наружу или «дверь» шире 1,9 м: створок в комнате нет —
                // свободна только полоса прохода перед ней.
                zones.append(PlanRect(center: middle + normal * 0.3, width: width, depth: 0.6, rotation: atan2(along.y, along.x)).corners)
            }
            inside.append(middle + normal * 0.45)
        }
        doorZones = zones
        entrances = inside

        let b = plan.bounds
        let area = max(1, plan.area)
        step = max(0.05, (area / 20_000).squareRoot())
        originX = b.minX; originY = b.minY
        columns = max(1, Int(((b.maxX - b.minX) / step).rounded(.up)))
        rows = max(1, Int(((b.maxY - b.minY) / step).rounded(.up)))
        var clearance: [Double?] = Array(repeating: nil, count: columns * rows)
        // Колонны и пилоны стоят от пола до потолка, как стены: проход меряется и до них, а на самой колонне его нет (0).
        let pillars = plan.columns
        for row in 0..<rows {
            for column in 0..<columns {
                let p = PlanPoint(x: b.minX + (Double(column) + 0.5) * step, y: b.minY + (Double(row) + 0.5) * step)
                guard PlanMath.contains(outline, p) else { continue }
                var nearest: Double = lines.map { PlanMath.distance(p, toSegment: $0.0, $0.1) }.min() ?? .infinity
                for pillar in pillars { nearest = min(nearest, pillar.distance(to: p)) }
                clearance[row * columns + column] = nearest
            }
        }
        wallClearance = clearance
    }

    // MARK: Single item

    /// The footprint stays inside the room, no wall line crosses it, and it does not stand on a column or a pilaster
    /// (standing right against one is fine).
    func isInside(_ rect: PlanRect) -> Bool {
        guard isInsideWalls(rect) else { return false }
        return columnUnder(rect.grown(by: -0.005)) == nil
    }

    /// Only the walls: the footprint stays inside the room and no wall line crosses it (columns are not looked at).
    func isInsideWalls(_ rect: PlanRect) -> Bool {
        let core = rect.grown(by: -0.005)
        guard PlanMath.polygon(outline, contains: core) else { return false }
        return !plan.walls.contains { core.crosses($0.start, $0.end) }
    }

    /// The column or pilaster the rectangle stands on (only touching it does not count).
    func columnUnder(_ rect: PlanRect) -> PlanColumn? {
        plan.columns.first { LayoutSpace.overlaps($0, rect) }
    }

    /// Interiors overlap: a round column by its circle, a box one by its turned rectangle.
    static func overlaps(_ column: PlanColumn, _ rect: PlanRect) -> Bool {
        if column.shape == .round { return rect.distance(to: column.center) < column.width / 2 - 1e-9 }
        return column.rect.overlaps(rect)
    }

    /// The item stands where a door leaf swings or where people walk in.
    func blocksDoor(_ item: DesignFurniture) -> Bool {
        guard !item.isCeiling, !item.isFlat else { return false }
        let core = item.footprint.grown(by: -0.01).corners
        return doorZones.contains { PlanMath.convexOverlap($0, core) }
    }

    /// Tall item with its back to a window.
    func blocksWindow(_ item: DesignFurniture) -> Bool {
        guard item.blocksFloor, item.estimatedHeight >= 1.2 else { return false }
        let corners = item.footprint.corners
        for wall in walls where !wall.windows.isEmpty {
            let projected = corners.map { wall.project($0) }
            guard (projected.map(\.offset).min() ?? 0) < 0.35 else { continue }
            let from = (projected.map(\.along).min() ?? 0), to = (projected.map(\.along).max() ?? 0)
            if wall.windows.contains(where: { min(to, $0.to) - max(from, $0.from) > 0.1 }) { return true }
        }
        return false
    }

    /// Free area the item needs in front of it (nil when it needs none).
    func frontZone(of item: DesignFurniture) -> PlanRect? {
        let depth = LayoutRules.frontClearance(item)
        guard depth > 0 else { return nil }
        let rect = item.footprint
        return PlanRect(center: rect.center + rect.axisY * (item.depth / 2 + depth / 2), width: max(0.5, item.width * 0.9), depth: depth, rotation: rect.rotation)
    }

    // MARK: Passages

    struct Reach {
        /// Nobody can walk in from the entrance.
        var entranceBlocked = false
        /// Indices of items people cannot reach through passages of `LayoutRules.passage`.
        var unreachable: [Int] = []
    }

    /// Half of the narrowest passage (a little less, for the 5 cm grid).
    static let walkRadius = LayoutRules.passage / 2 - 0.025

    /// Cells where a 0.7 m wide person fits, given only the walls (and the columns and pilasters, which stay as they are).
    var emptyRoomMap: [Bool] { wallClearance.map { ($0 ?? 0) >= LayoutSpace.walkRadius } }

    /// Marks the cells a solid item takes from the passages (closer than half a passage to its footprint).
    func block(_ map: inout [Bool], with rect: PlanRect) {
        let radius = LayoutSpace.walkRadius
        let corners = rect.grown(by: radius).corners
        let c0 = max(0, Int((((corners.map(\.x).min() ?? 0) - originX) / step).rounded(.down))), c1 = min(columns - 1, Int((((corners.map(\.x).max() ?? 0) - originX) / step).rounded(.down)))
        let r0 = max(0, Int((((corners.map(\.y).min() ?? 0) - originY) / step).rounded(.down))), r1 = min(rows - 1, Int((((corners.map(\.y).max() ?? 0) - originY) / step).rounded(.down)))
        guard c0 <= c1, r0 <= r1 else { return }
        for row in r0...r1 {
            for column in c0...c1 {
                let index = row * columns + column
                if map[index] && rect.distance(to: cellCenter(index)) < radius { map[index] = false }
            }
        }
    }

    /// Passage map for these items (only solid ones block: chairs and plants are moved by hand).
    func walkableMap(_ furniture: [DesignFurniture]) -> [Bool] {
        var map = emptyRoomMap
        for item in furniture where item.blocksFloor && !LayoutRules.isMovable(item) { block(&map, with: item.footprint) }
        return map
    }

    /// Flood fill from the entrance through every place where a 0.7 m wide person fits.
    func reach(_ furniture: [DesignFurniture]) -> Reach { reach(furniture, walkable: walkableMap(furniture)) }

    /// Same, on a passage map that already has the items blocked (the layout engine keeps one up to date).
    func reach(_ furniture: [DesignFurniture], walkable: [Bool]) -> Reach {
        let radius = LayoutSpace.walkRadius
        func cells(near point: PlanPoint, within distance: Double) -> [Int] {
            let reachCells = Int((distance / step).rounded(.up))
            let column = Int(((point.x - originX) / step).rounded(.down)), row = Int(((point.y - originY) / step).rounded(.down))
            let rowRange = (max(0, row - reachCells), min(rows - 1, row + reachCells))
            let columnRange = (max(0, column - reachCells), min(columns - 1, column + reachCells))
            guard rowRange.0 <= rowRange.1, columnRange.0 <= columnRange.1 else { return [] }
            var found: [Int] = []
            for r in rowRange.0...rowRange.1 {
                for c in columnRange.0...columnRange.1 {
                    let index = r * columns + c
                    if walkable[index] && cellCenter(index).distance(to: point) <= distance { found.append(index) }
                }
            }
            return found
        }

        var result = Reach()
        var start = entrances.flatMap { cells(near: $0, within: 0.3) }
        if entrances.isEmpty {
            // AR contours have no doors: start from the most open place of the room.
            if let best = walkable.indices.filter({ walkable[$0] }).max(by: { (wallClearance[$0] ?? 0) < (wallClearance[$1] ?? 0) }) { start = [best] }
        }
        guard !start.isEmpty else {
            result.entranceBlocked = true
            result.unreachable = furniture.indices.filter { !LayoutRules.accessSides(furniture[$0]).isEmpty }
            return result
        }
        var reached = [Bool](repeating: false, count: columns * rows)
        var queue = start
        for index in start { reached[index] = true }
        var head = 0
        while head < queue.count {
            let index = queue[head]; head += 1
            let row = index / columns, column = index % columns
            for dr in -1...1 {
                for dc in -1...1 where dr != 0 || dc != 0 {
                    let r = row + dr, c = column + dc
                    guard r >= 0, r < rows, c >= 0, c < columns else { continue }
                    let next = r * columns + c
                    if walkable[next] && !reached[next] { reached[next] = true; queue.append(next) }
                }
            }
        }
        for (index, item) in furniture.enumerated() {
            let sides = LayoutRules.accessSides(item)
            guard !sides.isEmpty else { continue }
            let rect = item.footprint
            let ok = sides.contains { side in
                let extent = side.x != 0 ? item.width / 2 : item.depth / 2
                let direction = rect.axisX * side.x + rect.axisY * side.y
                let point = rect.center + direction * (extent + radius)
                return cells(near: point, within: step * 2.5).contains { reached[$0] }
            }
            if !ok { result.unreachable.append(index) }
        }
        return result
    }

    private func cellCenter(_ index: Int) -> PlanPoint {
        PlanPoint(x: originX + (Double(index % columns) + 0.5) * step, y: originY + (Double(index / columns) + 0.5) * step)
    }
}

/// Checks a finished layout: inside the walls, off the columns and pilasters, no overlaps, doors open, room to use every item,
/// passages ≥ 0.7 m (measured around the columns too).
enum LayoutCheck {
    static func issues(plan: FloorPlan, furniture: [DesignFurniture]) -> [LayoutIssue] {
        let space = LayoutSpace(plan: plan)
        return issues(space: space, furniture: furniture)
    }

    static func issues(space: LayoutSpace, furniture: [DesignFurniture]) -> [LayoutIssue] {
        var issues: [LayoutIssue] = []
        let floor = furniture.indices.filter { furniture[$0].blocksFloor }
        for i in floor {
            let footprint = furniture[i].footprint
            if !space.isInsideWalls(footprint) {
                issues.append(LayoutIssue(kind: .outside, phrase: "«%@» выходит за стену", values: [furniture[i].name], items: [i]))
            } else if let column = space.columnUnder(footprint.grown(by: -0.03)) {
                // Колонну и пилон не сдвинуть — сдвинуть надо предмет; вплотную (до 3 см) — не ошибка, как у предметов между собой.
                let phrase = column.attached ? "«%@» заходит на пилон — сдвиньте его" : "«%@» заходит на колонну — сдвиньте его"
                issues.append(LayoutIssue(kind: .column, phrase: phrase, values: [furniture[i].name], items: [i]))
            }
        }
        // Вплотную (до 3 см) — не ошибка: предметы у стены и рядом друг с другом встают впритык.
        for (n, i) in floor.enumerated() {
            for j in floor[(n + 1)...] where furniture[i].footprint.grown(by: -0.03).overlaps(furniture[j].footprint.grown(by: -0.03)) {
                issues.append(LayoutIssue(kind: .overlap, phrase: "«%@» заходит на «%@» — раздвиньте их", values: [furniture[i].name, furniture[j].name], items: [i, j]))
            }
        }
        for i in furniture.indices where space.blocksDoor(furniture[i]) {
            issues.append(LayoutIssue(kind: .door, phrase: "«%@» стоит там, где открывается дверь или проходят люди, — сдвиньте его", values: [furniture[i].name], items: [i]))
        }
        for i in floor {
            let item = furniture[i]
            guard let zone = space.frontZone(of: item) else { continue }
            let core = zone.grown(by: -0.01)
            let blockers = floor.filter { j in j != i && furniture[j] != item && !LayoutRules.isMovable(furniture[j]) && furniture[j].footprint.overlaps(core) }
            if !space.isInside(zone) || !blockers.isEmpty {
                issues.append(LayoutIssue(kind: .front, phrase: "Перед «%@» меньше %@ м свободного места", values: [item.name, format(LayoutRules.frontClearance(item))], items: [i] + blockers))
            }
        }
        let reach = space.reach(furniture)
        if reach.entranceBlocked {
            issues.append(LayoutIssue(kind: .passage, phrase: "От входа нет прохода шириной %@ м", values: [format(LayoutRules.passage)]))
        } else {
            for index in reach.unreachable {
                issues.append(LayoutIssue(kind: .passage, phrase: "К «%@» нет прохода шириной %@ м", values: [furniture[index].name, format(LayoutRules.passage)], items: [index]))
            }
        }
        for i in floor where space.blocksWindow(furniture[i]) {
            issues.append(LayoutIssue(kind: .window, phrase: "«%@» закрывает окно", values: [furniture[i].name], items: [i]))
        }
        return issues
    }

    private static func format(_ value: Double) -> String { String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",") }
}
