import Foundation

extension FloorPlan {
    /// The same room turned by `turn` radians (x towards y — clockwise on screen) about the origin, then moved by
    /// `shift`. Walls, openings, the floor, scanned objects and the furniture of every concept go with it, and
    /// `placement` still maps the room back to the scan.
    func moved(turn: Double, shift: PlanPoint) -> FloorPlan {
        let c = cos(turn), s = sin(turn)
        func move(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * c - p.y * s + shift.x, y: p.x * s + p.y * c + shift.y) }
        let quarter = abs(remainder(turn, .pi / 2)) < 1e-9
        let odd = quarter && Int((turn / (.pi / 2)).rounded()) % 2 != 0
        var plan = self
        plan.segments = segments.map { var segment = $0; segment.start = move(segment.start); segment.end = move(segment.end); return segment }
        plan.floorPolygon = floorPolygon.map(move)
        plan.objects = objects.map { var object = $0; object.center = move(object.center); object.rotation += turn; return object }
        plan.columns = columns.map { $0.moved(turn: turn, shift: shift) }
        plan.features = features.map { $0.mapped(move, turn: turn) }
        plan.survey = survey?.mapped(move, turn: turn)
        plan.scan3D = scan3D?.moved(turn: turn, shift: shift)
        plan.proposals = proposals.map { proposal in
            var moved = proposal
            moved.furniture = proposal.furniture.map { item in
                var f = item
                let p = move(PlanPoint(x: f.x, y: f.y))
                f.x = p.x; f.y = p.y
                f.rotation = FurnitureEditor.normalized(f.rotation + turn * 180 / .pi)
                return f
            }
            // Zones are rectangles along the axes: they survive quarter turns only.
            moved.zones = quarter ? proposal.zones.map { zone in
                var z = zone
                let p = move(PlanPoint(x: z.x, y: z.y))
                z.x = p.x; z.y = p.y
                if odd { swap(&z.width, &z.depth) }
                return z
            } : []
            return moved
        }
        plan.placement = (placement ?? .identity).undoing(rotation: turn, thenShift: shift)
        return plan
    }
}

/// Rooms scanned in one go share the scan's coordinates (each room's `placement`), so they make one plan.
struct Apartment: Identifiable {
    let id: UUID
    var name: String
    /// In scan order.
    var rooms: [FloorPlan]
    var area: Double { rooms.reduce(0) { $0 + $1.area } }

    /// Этажи, на которых есть комнаты (0 — первый).
    var levels: [Int] { Array(Set(rooms.map { $0.level ?? 0 })).sorted() }

    /// Только комнаты одного этажа (прогулка по этажу).
    func onLevel(_ level: Int) -> Apartment {
        Apartment(id: id, name: name, rooms: rooms.filter { ($0.level ?? 0) == level })
    }

    /// Apartments among the plans, in the order of their first rooms; rooms without an apartment are left out.
    static func group(_ plans: [FloorPlan]) -> [Apartment] {
        var order: [UUID] = []
        var rooms: [UUID: [FloorPlan]] = [:]
        for plan in plans {
            guard let id = plan.apartmentID else { continue }
            if rooms[id] == nil { order.append(id) }
            rooms[id, default: []].append(plan)
        }
        return order.map { id in
            let sorted = (rooms[id] ?? []).sorted { $0.createdAt < $1.createdAt }
            return Apartment(id: id, name: sorted.compactMap(\.apartmentName).first ?? "Квартира", rooms: sorted)
        }
    }

    var layout: ApartmentLayout { ApartmentLayout(self) }
}

/// Every room of an apartment in the apartment's own coordinates: the scan's frame turned so the longest wall runs
/// along x and moved to the origin — the way a single room is normalised.
struct ApartmentLayout {
    struct Room: Identifiable {
        /// The id of the room's own plan.
        let id: UUID
        let number: Int
        let name: String
        /// The room in apartment coordinates.
        let plan: FloorPlan
        var area: Double { plan.area }

        /// A point well inside the room for its number and name (the middle of an L is outside it).
        var labelPoint: PlanPoint {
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

    let rooms: [Room]
    let bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double)

    private init(rooms: [Room], bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double)) {
        self.rooms = rooms
        self.bounds = bounds
    }

    /// Один этаж в координатах всей квартиры: этажи совпадают друг над другом, рамка — общая.
    init(_ apartment: Apartment, level: Int) {
        let full = ApartmentLayout(apartment)
        let ids = Set(apartment.rooms.filter { ($0.level ?? 0) == level }.map(\.id))
        let picked = full.rooms.filter { ids.contains($0.id) }
        self.init(rooms: picked.enumerated().map { index, room in Room(id: room.id, number: index + 1, name: room.name, plan: room.plan) },
                  bounds: full.bounds)
    }

    var width: Double { bounds.maxX - bounds.minX }
    var depth: Double { bounds.maxY - bounds.minY }
    var area: Double { rooms.reduce(0) { $0 + $1.area } }

    init(_ apartment: Apartment) {
        let scanned = apartment.rooms.map { room -> FloorPlan in
            let placement = room.placement ?? .identity
            return room.moved(turn: placement.rotation, shift: PlanPoint(x: placement.x, y: placement.y))
        }
        let longest = scanned.flatMap(\.walls).max { $0.length < $1.length }
        let angle = longest.map { -atan2($0.end.y - $0.start.y, $0.end.x - $0.start.x) } ?? 0
        let turned = scanned.map { $0.moved(turn: angle, shift: PlanPoint(x: 0, y: 0)) }
        let boxes = turned.map(\.bounds)
        let minX = boxes.map(\.minX).min() ?? 0, minY = boxes.map(\.minY).min() ?? 0
        let maxX = boxes.map(\.maxX).max() ?? 1, maxY = boxes.map(\.maxY).max() ?? 1
        let shift = PlanPoint(x: -minX, y: -minY)
        rooms = turned.enumerated().map { index, plan in
            Room(id: apartment.rooms[index].id, number: index + 1, name: apartment.rooms[index].name, plan: plan.moved(turn: 0, shift: shift))
        }
        bounds = (0, 0, maxX - minX, maxY - minY)
    }

    /// Walls of every room; between two rooms each fills half of the real partition.
    func wallBodies(thickness: Double = WallBody.standardThickness, cut: Set<PlanSegment.Kind> = [.door, .opening, .window]) -> [WallBody] {
        let outlines = rooms.map { WallBody.outline(of: $0.plan) }
        return rooms.indices.map { index in
            WallBody(plan: rooms[index].plan, thickness: thickness, cut: cut, neighbours: outlines.enumerated().filter { $0.offset != index }.map(\.element))
        }
    }

    /// The room under a point (a finger on the plan).
    func room(at point: PlanPoint) -> Room? { rooms.first { $0.plan.contains(point) } }

    /// Doors and openings once each: a door between two rooms is seen from both; the first room keeps it.
    var doors: [(room: Int, door: PlanSegment)] {
        var result: [(room: Int, door: PlanSegment)] = []
        for (index, room) in rooms.enumerated() {
            for door in room.plan.doors {
                let middle = (door.start + door.end) * 0.5
                let seen = result.contains { other in
                    other.room != index && ((other.door.start + other.door.end) * 0.5).distance(to: middle) < 0.4
                }
                if !seen { result.append((index, door)) }
            }
        }
        return result
    }
}

// MARK: - Окна и двери: цены (ориентир) и двери, общие для двух комнат

/// Строка цены окна или двери: изделие, комплектация или работа. Ставки — ₽ за единицу, уже с региональным коэффициентом.
/// `code` стабильный (по нему строки складываются и человек задаёт свою цену), `title` — по-русски, на экране через `.tr`.
struct OpeningPriceLine: Hashable, Identifiable {
    var id: String { code }
    var code: String
    var title: String
    /// "м²" | "шт" | "м.п."
    var unit: String
    var quantity: Double
    /// ₽ за единицу: материалы и изделие.
    var materialRate: Double
    /// ₽ за единицу: работа.
    var laborRate: Double
    /// "Окна" | "Двери"
    var group: String
    var material: Double { quantity * materialRate }
    var labor: Double { quantity * laborRate }
    var total: Double { material + labor }
}

/// Каталог цен окон и дверей: ориентир по крупным городам на 2026 год (Москва, Петербург, Сочи), без скидок и акций.
/// Окно: изделие за м² (профиль и стеклопакет, все створки глухие) + фурнитура открывающихся створок, монтаж по ГОСТ 30971
/// с монтажным комплектом, подоконник, откосы, отлив, сетки. Дверь: полотно с коробкой, наличники, доборы, фурнитура,
/// механизм, порог и установка. Считаются только проёмы с выбранным типом — без типа цена неизвестна в разы.
enum OpeningCatalog {
    static let priceNote = "Цены окон и дверей — ориентир по крупным городам, 2026. Укажите свою цену, если есть счёт."
    static let windowsGroup = "Окна"
    static let doorsGroup = "Двери"

    /// Цены одного окна или двери. `wallThickness` — толщина стены в проёме, м (0 — неизвестна): от 45 см откосы
    /// и подоконник глубже и дороже. `factor` умножает все ставки (региональный коэффициент; 1 — крупный город).
    static func lines(for segment: PlanSegment, wallThickness: Double, factor: Double) -> [OpeningPriceLine] {
        let k = factor.isFinite && factor > 0 ? factor : 1
        let wall = wallThickness.isFinite ? max(0, wallThickness) : 0
        var raw: [OpeningPriceLine] = []
        switch segment.kind {
        case .window:
            if let spec = segment.window { raw = windowLines(spec, width: segment.length, height: segment.height, floor: segment.isFloorWindow, wall: wall) }
        case .door:
            if let spec = segment.door { raw = doorLines(spec, width: segment.length, height: segment.height, wall: wall) }
        case .wall, .opening:
            break
        }
        return ordered(merged(raw)).map { line in
            var scaled = line
            scaled.materialRate = line.materialRate * k
            scaled.laborRate = line.laborRate * k
            return scaled
        }
    }

    /// Все окна и двери объекта одним списком: одинаковые позиции сложены по `code`, дверь между двумя комнатами
    /// (`OpeningTwins`) — один раз, с типом той стороны, где он выбран, и с толщиной перегородки по скану.
    static func lines(for plans: [FloorPlan], factor: Double) -> [OpeningPriceLine] {
        list(OpeningTwins.once(in: plans).flatMap { lines(for: plans[$0.place.plan].segments[$0.place.segment], wallThickness: $0.thickness, factor: factor) })
    }

    /// Строки разных окон и дверей — одним списком: одинаковые сложены, по порядку.
    static func list(_ lines: [OpeningPriceLine]) -> [OpeningPriceLine] { ordered(merged(lines)) }

    /// Строки с одним кодом складываются; ставка — средняя по количеству (итог не меняется).
    static func merged(_ lines: [OpeningPriceLine]) -> [OpeningPriceLine] {
        var order: [String] = []
        var byCode: [String: OpeningPriceLine] = [:]
        for line in lines {
            guard var known = byCode[line.code] else {
                order.append(line.code)
                byCode[line.code] = line
                continue
            }
            let quantity = known.quantity + line.quantity
            let material = known.material + line.material, labor = known.labor + line.labor
            if quantity > 1e-12 {
                known.materialRate = material / quantity
                known.laborRate = labor / quantity
            }
            known.quantity = quantity
            byCode[line.code] = known
        }
        return order.compactMap { byCode[$0] }
    }

    /// Окна, потом двери; в каждой группе — изделия, их части, комплектация, затем работы.
    private static func ordered(_ lines: [OpeningPriceLine]) -> [OpeningPriceLine] {
        func rank(_ code: String) -> Int {
            let parts: [(prefix: String, rank: Int)] = [
                ("win.install", 4), ("door.install", 4), ("win.own.install", 4), ("door.own.install", 4),
                ("win.sash.", 1), ("win.laminate", 1), ("door.leaf2.", 1), ("door.oversize", 1), ("door.hardware", 1),
                ("door.mech.", 1), ("door.balcony.fittings", 1),
                ("win.sill", 2), ("win.slopes", 2), ("win.ebb", 2), ("win.net", 2),
                ("door.trim", 2), ("door.ext.", 2), ("door.entrance.slopes", 2), ("door.threshold", 2),
            ]
            return parts.first { code.hasPrefix($0.prefix) }?.rank ?? 0
        }
        return lines.enumerated().sorted { a, b in
            let groupA = a.element.group == windowsGroup ? 0 : 1, groupB = b.element.group == windowsGroup ? 0 : 1
            if groupA != groupB { return groupA < groupB }
            let rankA = rank(a.element.code), rankB = rank(b.element.code)
            if rankA != rankB { return rankA < rankB }
            return a.offset < b.offset
        }.map(\.element)
    }

    // MARK: Окна

    private static func windowLines(_ s: WindowSpec, width: Double, height: Double, floor: Bool, wall: Double) -> [OpeningPriceLine] {
        let w = max(0, width), h = max(0, height), area = w * h
        guard area > 0.01 else { return [] }
        let deep = wall >= 0.45
        var lines: [OpeningPriceLine] = []
        func add(_ code: String, _ title: String, _ unit: String, _ quantity: Double, _ material: Double, _ labor: Double) {
            guard quantity > 1e-9 else { return }
            lines.append(OpeningPriceLine(code: code, title: title, unit: unit, quantity: quantity, materialRate: material, laborRate: labor, group: windowsGroup))
        }
        add("win.\(s.profile.rawValue).\(s.glazing.rawValue)", windowTitle(s.profile, s.glazing), "м²", area, windowRate(s.profile, s.glazing), 0)
        for sash in WindowSash.allCases where sash.opens {
            let count = s.sashes.filter { $0 == sash }.count
            add("win.sash.\(sash.rawValue).\(s.profile.rawValue)", sashTitle(sash), "шт", Double(count), sashRate(sash, s.profile), 0)
        }
        // Ламинация ПВХ снаружи — примерно +20 % к профилю; алюминий, сталь и дерево красят в любой RAL без доплаты.
        if s.profile == .pvc && s.isColoredOutside { add("win.laminate", "Ламинация профиля снаружи", "м²", area, 1_500, 0) }
        if area > 3 || s.profile.isHeavy {
            add("win.install.heavy", "Монтаж крупного или тяжёлого окна по ГОСТ 30971 (пена, ПСУЛ, пароизоляция)", "м²", area, 750, 3_500)
        } else {
            add("win.install", "Монтаж окна по ГОСТ 30971 (пена, ПСУЛ, пароизоляция)", "м²", area, 650, 2_200)
        }
        // Подоконник на 10 см длиннее проёма (по 5 см заходит в откосы); у окна в пол его нет.
        if s.sill && !floor {
            if deep {
                add("win.sill.deep", "Подоконник ПВХ 400 мм с установкой", "м.п.", w + 0.1, 1_750, 1_100)
            } else {
                add("win.sill", "Подоконник ПВХ 300 мм с установкой", "м.п.", w + 0.1, 1_300, 1_000)
            }
        }
        // Откосы: две стороны и верх.
        if s.slopes {
            if deep {
                add("win.slopes.deep", "Откосы из сэндвич‑панели ПВХ, глубокие, с установкой", "м.п.", 2 * h + w, 1_050, 1_550)
            } else {
                add("win.slopes", "Откосы из сэндвич‑панели ПВХ с установкой", "м.п.", 2 * h + w, 800, 1_200)
            }
        }
        if s.ebb { add("win.ebb", "Отлив оцинкованный с полимерным покрытием", "м.п.", w + 0.05, 600, 500) }
        if s.mosquitoNet { add("win.net", "Москитная сетка", "шт", Double(s.openingSashes), 1_500, 0) }
        return lines
    }

    /// Изделие за м², все створки глухие, ₽: профиль со стеклопакетом. Стекло — около 75 % площади окна.
    static func windowRate(_ profile: WindowProfile, _ glazing: WindowGlazing) -> Double {
        let base: Double   // с двухкамерным стеклопакетом
        switch profile {
        case .pvc: base = 7_500
        case .aluminiumWarm: base = 26_000
        case .aluminiumCold: base = 6_000
        case .wood: base = 24_000
        case .woodAluminium: base = 46_000
        case .steel: base = 38_000
        }
        let glass: Double  // разница к двухкамерному на м² окна
        switch glazing {
        case .single: glass = -1_350
        case .double: glass = -525
        case .doubleEnergy: glass = 150
        case .triple: glass = 0
        }
        return max(1_000, base + glass)
    }

    /// Фурнитура и рама одной открывающейся створки, ₽.
    static func sashRate(_ sash: WindowSash, _ profile: WindowProfile) -> Double {
        switch sash {
        case .fixed:
            return 0
        case .turn:
            switch profile {
            case .pvc: return 4_500
            case .aluminiumCold: return 3_000
            case .aluminiumWarm: return 10_000
            case .wood, .woodAluminium: return 7_000
            case .steel: return 12_000
            }
        case .tiltTurn:
            switch profile {
            case .pvc: return 6_000
            case .aluminiumCold: return 4_500
            case .aluminiumWarm: return 12_000
            case .wood, .woodAluminium: return 9_000
            case .steel: return 14_000
            }
        case .tilt:
            switch profile {
            case .pvc: return 4_000
            case .aluminiumCold: return 3_000
            case .aluminiumWarm: return 8_000
            case .wood, .woodAluminium: return 6_000
            case .steel: return 10_000
            }
        case .slide:
            switch profile {
            case .pvc: return 15_000
            case .aluminiumCold: return 2_000
            case .aluminiumWarm: return 60_000
            case .wood: return 60_000
            case .woodAluminium, .steel: return 70_000
            }
        }
    }

    static func windowTitle(_ profile: WindowProfile, _ glazing: WindowGlazing) -> String {
        let noun: String
        switch profile {
        case .pvc: noun = "Окно ПВХ"
        case .aluminiumWarm: noun = "Окно из тёплого алюминия"
        case .aluminiumCold: noun = "Окно из холодного алюминия"
        case .wood: noun = "Деревянное окно (евробрус)"
        case .woodAluminium: noun = "Дерево‑алюминиевое окно"
        case .steel: noun = "Стальное окно"
        }
        let glass: String
        switch glazing {
        case .single: glass = "одинарное стекло"
        case .double: glass = "однокамерный стеклопакет"
        case .doubleEnergy: glass = "однокамерный энергосберегающий стеклопакет"
        case .triple: glass = "двухкамерный стеклопакет"
        }
        return noun + ", " + glass
    }

    private static func sashTitle(_ sash: WindowSash) -> String {
        switch sash {
        case .fixed: return "Глухая створка"
        case .turn: return "Створка поворотная"
        case .tiltTurn: return "Створка поворотно‑откидная"
        case .tilt: return "Створка откидная (фрамуга)"
        case .slide: return "Створка раздвижная"
        }
    }

    // MARK: Двери

    private static func doorLines(_ s: DoorSpec, width: Double, height: Double, wall: Double) -> [OpeningPriceLine] {
        let leaves = max(1, min(2, s.leaves))
        let kind = s.kind, material = s.material
        var lines: [OpeningPriceLine] = []
        func add(_ code: String, _ title: String, _ unit: String, _ quantity: Double, _ materialRate: Double, _ labor: Double) {
            guard quantity > 1e-9 else { return }
            lines.append(OpeningPriceLine(code: code, title: title, unit: unit, quantity: quantity, materialRate: materialRate, laborRate: labor, group: doorsGroup))
        }

        if kind == .balcony {
            // Балконная дверь — как окно: изделие за м², фурнитура поворотно‑откидной створки с ручкой с двух сторон, монтаж по ГОСТ.
            let area = max(0.5, max(0, width) * max(0, height))
            let family = balconyFamily(material)
            add("door.balcony.\(family)", balconyTitle(family), "м²", area, balconyRate(family), 0)
            add("door.balcony.fittings.\(family)", "Фурнитура балконной двери (поворотно‑откидная, ручка с двух сторон)", "шт", Double(leaves), balconyFittings(family), 0)
            add("door.install.balcony", "Монтаж балконной двери по ГОСТ 30971 (пена, ПСУЛ, пароизоляция)", "м²", area, 650, 2_200)
            return lines
        }

        // Полотно с коробкой; вторая створка — без второй коробки.
        let set = doorSetRate(kind, material)
        add("door.\(kind.rawValue).\(material.rawValue)", doorTitle(kind, material), "шт", 1, set, 0)
        if leaves >= 2 { add("door.leaf2.\(kind.rawValue).\(material.rawValue)", "Вторая створка (полотно)", "шт", 1, set * (kind == .entrance ? 0.6 : 0.85), 0) }
        // Нестандартное полотно: шире 900 мм — +10 %, выше 2000 мм — +15 %, выше 2200 мм — на заказ, +40 %.
        let leafWidth = max(0, width) / Double(leaves) - 0.075, leafHeight = max(0, height) - 0.07
        let tall = leafHeight > 2.25 ? 0.4 : (leafHeight > 2.05 ? 0.15 : 0)
        let wide = leafWidth > 0.93 ? 0.1 : 0
        if tall + wide > 0 { add("door.oversize", "Надбавка за нестандартный размер полотна", "шт", 1, set * Double(leaves) * (tall + wide), 0) }

        if kind == .entrance {
            if s.trimBothSides { add("door.entrance.slopes", "Откосы и наличник входной двери изнутри (МДФ)", "шт", 1, 3_000, 3_500) }
        } else {
            add("door.trim.\(material.rawValue)", "Наличники (комплект на сторону)", "шт", s.trimBothSides ? 2 : 1, trimRate(material), 0)
        }
        let planks = s.extensionPlanks
        if planks > 0 {
            add("door.ext.\(material.rawValue)", "Доборы", "шт", Double(planks), extensionRate(material), 0)
            add("door.install.ext", "Установка доборов", "шт", 1, 0, 1_200)
        }
        switch kind {
        case .interior:
            if material == .glass {
                add("door.hardware.glass", "Фурнитура стеклянной двери", "шт", Double(leaves), 8_000, 0)
            } else {
                add("door.hardware", "Фурнитура: ручка, защёлка, петли", "шт", Double(leaves), 5_000, 0)
            }
        case .sliding, .pocket:
            add("door.hardware.sliding", "Ручки и стопоры раздвижной двери", "шт", Double(leaves), 2_500, 0)
        case .entrance, .balcony:
            break   // замки и ручки — в комплекте двери
        }
        switch kind {
        case .sliding: add("door.mech.sliding", "Раздвижной механизм (по стене)", "шт", Double(leaves), 8_000, 0)
        case .pocket: add("door.mech.pocket", "Пенал (кассета) для двери в стене", "шт", Double(leaves), 35_000, 0)
        case .interior, .entrance, .balcony: break
        }
        if s.threshold && kind != .entrance { add("door.threshold", "Порог", "шт", 1, 1_200, 400) }

        switch kind {
        case .interior:
            if material == .glass {
                add("door.install.glass", "Установка стеклянной двери", "шт", Double(leaves), 0, 7_000)
            } else if leaves >= 2 {
                add("door.install.interior2", "Установка двустворчатой межкомнатной двери", "шт", 1, 0, 8_000)
            } else {
                add("door.install.interior", "Установка межкомнатной двери", "шт", 1, 0, 4_500)
            }
        case .sliding: add("door.install.sliding", "Установка раздвижной двери", "шт", Double(leaves), 0, 6_000)
        case .pocket: add("door.install.pocket", "Установка двери‑пенала", "шт", Double(leaves), 0, 15_000)
        case .entrance:
            if leaves >= 2 {
                add("door.install.entrance2", "Установка двустворчатой входной двери", "шт", 1, 0, 8_000)
            } else {
                add("door.install.entrance", "Установка входной двери", "шт", 1, 0, 5_500)
            }
        case .balcony: break
        }
        return lines
    }

    /// Полотно с коробкой (у входной — дверной блок с замками), ₽ за дверь стандартного размера.
    static func doorSetRate(_ kind: DoorKind, _ material: DoorMaterial) -> Double {
        if kind == .entrance {
            switch material {
            case .steel: return 30_000          // класс 2, порошковое напыление
            case .laminate: return 34_000       // панель МДФ внутри
            case .ecoVeneer: return 38_000
            case .pvc: return 36_000
            case .enamel: return 45_000
            case .veneer: return 50_000
            case .steelThermo: return 62_000    // для дома: терморазрыв, без инея на полотне
            case .aluminium: return 75_000
            case .solidWood: return 80_000
            case .glass: return 80_000
            }
        }
        switch material {
        case .laminate: return 5_200
        case .ecoVeneer: return 9_800
        case .pvc: return 9_000
        case .steel: return 15_000
        case .enamel: return 16_500
        case .veneer: return 21_500
        case .glass: return 24_000
        case .solidWood: return 27_000
        case .aluminium, .steelThermo: return 30_000
        }
    }

    /// Наличники на одну сторону (2,5 шт.), ₽.
    private static func trimRate(_ material: DoorMaterial) -> Double {
        switch material {
        case .laminate: return 750
        case .pvc: return 900
        case .ecoVeneer, .glass, .steel, .steelThermo: return 1_250
        case .enamel, .aluminium: return 2_000
        case .veneer: return 2_500
        case .solidWood: return 3_000
        }
    }

    /// Добор 100 × 2070 мм, ₽ за планку.
    private static func extensionRate(_ material: DoorMaterial) -> Double {
        switch material {
        case .laminate: return 600
        case .ecoVeneer, .pvc: return 900
        case .enamel, .glass, .aluminium, .steel, .steelThermo: return 1_500
        case .veneer: return 1_800
        case .solidWood: return 2_000
        }
    }

    private static func balconyFamily(_ material: DoorMaterial) -> String {
        switch material {
        case .aluminium, .glass: return "aluminium"
        case .solidWood, .veneer: return "wood"
        case .steel, .steelThermo: return "steel"
        case .pvc, .laminate, .ecoVeneer, .enamel: return "pvc"
        }
    }

    private static func balconyTitle(_ family: String) -> String {
        switch family {
        case "aluminium": return "Балконная дверь из тёплого алюминия"
        case "wood": return "Балконная дверь деревянная (евробрус)"
        case "steel": return "Балконная дверь стальная"
        default: return "Балконная дверь ПВХ"
        }
    }

    /// Балконная дверь за м², ₽: как окно того же профиля, но крепче (×1,15).
    private static func balconyRate(_ family: String) -> Double {
        switch family {
        case "aluminium": return 30_000
        case "wood": return 28_000
        case "steel": return 44_000
        default: return 8_600
        }
    }

    private static func balconyFittings(_ family: String) -> Double {
        switch family {
        case "aluminium": return 13_200
        case "wood": return 10_200
        case "steel": return 15_200
        default: return 7_200
        }
    }

    static func doorTitle(_ kind: DoorKind, _ material: DoorMaterial) -> String {
        let noun: String
        switch kind {
        case .interior: noun = "Межкомнатная дверь"
        case .entrance: noun = "Входная дверь"
        case .balcony: noun = "Балконная дверь"
        case .sliding: noun = "Раздвижная дверь"
        case .pocket: noun = "Дверь‑пенал"
        }
        let what: String
        if kind == .entrance {
            switch material {
            case .steel: what = "металл, порошковое напыление"
            case .laminate: what = "панель МДФ, ламинат"
            case .ecoVeneer: what = "панель МДФ, экошпон"
            case .veneer: what = "панель МДФ, шпон"
            case .enamel: what = "панель МДФ, эмаль"
            case .steelThermo: what = "металл с терморазрывом"
            case .pvc: what = "ПВХ"
            case .aluminium: what = "тёплый алюминий"
            case .solidWood: what = "массив"
            case .glass: what = "стекло в алюминиевой раме"
            }
        } else {
            switch material {
            case .laminate: what = "ламинат"
            case .ecoVeneer: what = "экошпон"
            case .veneer: what = "шпон"
            case .solidWood: what = "массив"
            case .enamel: what = "эмаль"
            case .glass: what = "стекло"
            case .steel: what = "металл"
            case .steelThermo: what = "металл с терморазрывом"
            case .pvc: what = "ПВХ"
            case .aluminium: what = "алюминий со стеклом"
            }
        }
        return noun + ", " + what
    }
}

/// Дверь (или проём) между двумя комнатами одной квартиры видна из обеих: в смете и счёте она одна.
/// Совпадают двери и проёмы комнат с одним `apartmentID` и этажом: середины в координатах скана ближе 0,4 м
/// (как в `ApartmentLayout.doors`), а сами проёмы почти параллельны.
enum OpeningTwins {
    /// Проём в списке планов: номер плана и номер отрезка в нём.
    struct Place: Hashable {
        let plan: Int
        let segment: Int
    }
    struct Match {
        /// Из комнаты, отсканированной раньше (она «оставляет» дверь себе).
        let first: Place
        let second: Place
        /// Толщина перегородки по скану, м: расстояние между двумя сторонами проёма (0,05–0,45; иначе nil).
        let thickness: Double?
    }

    /// Окна, двери и проёмы, каждый — один раз: общая дверь двух комнат — той стороной, где вписана своя цена или выбран тип.
    /// С толщиной стены по скану, м.
    static func once(in plans: [FloorPlan]) -> [(place: Place, thickness: Double)] {
        /// Что человек сказал об этой стороне: своя цена важнее типа, при равных — первая комната.
        func said(_ place: Place) -> Int {
            let segment = plans[place.plan].segments[place.segment]
            return segment.ownPrice != nil ? 2 : segment.window != nil || segment.door != nil ? 1 : 0
        }
        var skip = Set<Place>()
        var thickness: [Place: Double] = [:]
        for match in matches(in: plans) {
            skip.insert(said(match.second) > said(match.first) ? match.first : match.second)
            if let wall = match.thickness { thickness[match.first] = wall; thickness[match.second] = wall }
        }
        var out: [(place: Place, thickness: Double)] = []
        for (p, plan) in plans.enumerated() {
            for (s, segment) in plan.segments.enumerated() where segment.kind != .wall {
                let place = Place(plan: p, segment: s)
                if !skip.contains(place) { out.append((place, thickness[place] ?? 0)) }
            }
        }
        return out
    }

    /// Пары id отрезков: одна и та же дверь, увиденная из двух комнат. Первый — из комнаты, что раньше в списке.
    static func pairs(in plans: [FloorPlan]) -> [(UUID, UUID)] {
        matches(in: plans).map { (plans[$0.first.plan].segments[$0.first.segment].id, plans[$0.second.plan].segments[$0.second.segment].id) }
    }

    /// Вторая сторона двери: план и отрезок; nil — дверь видна только из одной комнаты.
    static func twin(of segmentID: UUID, in plans: [FloorPlan]) -> (planID: UUID, segmentID: UUID)? {
        for match in matches(in: plans) {
            let a = plans[match.first.plan], b = plans[match.second.plan]
            if a.segments[match.first.segment].id == segmentID { return (b.id, b.segments[match.second.segment].id) }
            if b.segments[match.second.segment].id == segmentID { return (a.id, a.segments[match.first.segment].id) }
        }
        return nil
    }

    /// Толщина стены в проёме по скану, м (есть только у двери между двумя отсканированными комнатами).
    static func wallThickness(of segmentID: UUID, in plans: [FloorPlan]) -> Double? {
        for match in matches(in: plans) {
            let ids = [plans[match.first.plan].segments[match.first.segment].id, plans[match.second.plan].segments[match.second.segment].id]
            if ids.contains(segmentID) { return match.thickness }
        }
        return nil
    }

    /// Похоже на входную: дверь с полотном без второй стороны в квартире хотя бы из двух комнат на этаже.
    /// Только подсказка — вид двери сам не меняется.
    static func entranceCandidates(in plans: [FloorPlan]) -> Set<UUID> {
        var rooms: [String: Int] = [:]
        for plan in plans { if let key = groupKey(plan) { rooms[key, default: 0] += 1 } }
        let paired = Set(matches(in: plans).flatMap { [$0.first, $0.second] })
        var result = Set<UUID>()
        for (p, plan) in plans.enumerated() {
            guard let key = groupKey(plan), (rooms[key] ?? 0) >= 2 else { continue }
            for (s, segment) in plan.segments.enumerated() where segment.isDoorLeaf && !paired.contains(Place(plan: p, segment: s)) {
                result.insert(segment.id)
            }
        }
        return result
    }

    static func matches(in plans: [FloorPlan]) -> [Match] {
        struct Item {
            let place: Place
            let key: String
            let middle: PlanPoint
            let normal: PlanPoint
        }
        var items: [Item] = []
        for (p, plan) in plans.enumerated() {
            guard let key = groupKey(plan) else { continue }
            let placement = plan.placement ?? .identity
            for (s, segment) in plan.segments.enumerated() where segment.kind == .door || segment.kind == .opening {
                let a = placement.apply(segment.start), b = placement.apply(segment.end)
                let along = b - a, length = along.length
                guard length > 1e-6 else { continue }
                items.append(Item(place: Place(plan: p, segment: s), key: key, middle: (a + b) * 0.5,
                                  normal: PlanPoint(x: -along.y / length, y: along.x / length)))
            }
        }
        var candidates: [(i: Int, j: Int, distance: Double)] = []
        for i in items.indices {
            for j in items.indices where j > i {
                let x = items[i], y = items[j]
                guard x.place.plan != y.place.plan, x.key == y.key, abs(x.normal.dot(y.normal)) > 0.85 else { continue }
                let distance = x.middle.distance(to: y.middle)
                if distance < 0.4 { candidates.append((i, j, distance)) }
            }
        }
        candidates.sort { $0.distance < $1.distance }
        var used = Set<Int>()
        var result: [Match] = []
        for candidate in candidates where !used.contains(candidate.i) && !used.contains(candidate.j) {
            used.insert(candidate.i)
            used.insert(candidate.j)
            // Элементы идут по порядку планов, так что i — из комнаты раньше в списке.
            let x = items[candidate.i], y = items[candidate.j]
            let across = abs((y.middle - x.middle).dot(x.normal))
            result.append(Match(first: x.place, second: y.place, thickness: across >= 0.05 && across <= 0.45 ? across : nil))
        }
        return result.sorted { ($0.first.plan, $0.first.segment) < ($1.first.plan, $1.first.segment) }
    }

    /// Комнаты одной квартиры и одного этажа лежат в общих координатах скана; отдельная комната — ни с кем.
    private static func groupKey(_ plan: FloorPlan) -> String? {
        guard let apartment = plan.apartmentID else { return nil }
        return "\(apartment.uuidString)|\(plan.level ?? 0)"
    }
}
