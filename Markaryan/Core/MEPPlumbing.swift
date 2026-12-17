import Foundation

// MARK: - Вода и канализация: выводы под приборы, ХВС и ГВС от коллектора у стояка, канализация к стояку с уклоном.
// Вода — коллекторная разводка: к каждому выводу своя труба от коллектора у стояка (без соединений в стене), вдоль стен
// у пола, холодная ниже горячей; у смесителя горячая слева, холодная справа (если стоять лицом к прибору).
// Канализация — общая труба вдоль стен к стояку, приборы сливают в неё сверху: от стояка до унитаза Ø110, дальше Ø50,
// уклон по диаметру (СП 30.13330.2020, п. 17.3). Не хватает высоты — подиум (предупреждение с высотой подъёма).
// Трубы у пола обходят дверь (и окно до пола) с другой стороны комнаты. Стояк в квартире — общее имущество дома:
// перенос — переустройство с согласованием.

/// Прибор с подводкой воды или канализации — из предмета дизайна.
struct MEPFixture: Equatable {
    enum Kind: String, CaseIterable {
        case toilet, bidet, washbasin, kitchenSink, bathtub, shower, washer, dishwasher, boiler
    }

    var kind: Kind
    /// Название предмета («Унитаз подвесной на инсталляции»); у мойки в гарнитуре — «Мойка».
    var name: String
    /// Точка за прибором для выводов воды и для слива (у длинной ванны слив — у торца ближе к стояку).
    var water: PlanPoint
    var drainPoint: PlanPoint
    /// Куда смотрит прибор (от стены в комнату), единичный вектор.
    var front: PlanPoint
    /// Высоты выводов от чистого пола, м; nil — вывод не нужен. Слив ниже нуля — трап в полу.
    var cold: Double?
    var hot: Double?
    var drain: Double?
    /// Диаметр выпуска канализации, мм.
    var drainDiameter: Int
}

enum MEPPlumbing {
    /// Название общей трубы канализации (ключ каталога строк).
    static let mainTitle = "Общая труба к стояку"
    /// Мойка в кухонном гарнитуре (ключ каталога строк).
    static let sinkTitle = "Мойка"

    /// Типовые выводы прибора: высоты, м (как в чертежах выводов, СП 73.13330.2016 и паспорта приборов) и диаметр слива.
    /// nil — прибору не нужны ни вода, ни канализация (зеркало, шкаф, электрический полотенцесушитель).
    static func spec(model: String, name: String, room: RoomKind?) -> (kind: MEPFixture.Kind, cold: Double?, hot: Double?, drain: Double?, diameter: Int)? {
        let n = name.lowercased()
        func has(_ parts: String...) -> Bool { parts.contains { n.contains($0) } }
        switch model {
        case "toilet":
            if has("биде", "bidet") && !has("унитаз", "toilet") { return (.bidet, 0.25, 0.25, 0.2, 50) }
            // Напольный (компакт) — выпуск низко; по умолчанию подвесной на инсталляции, как ставит дизайн.
            if has("напольн", "компакт", "floor") { return (.toilet, 0.2, nil, 0.18, 110) }
            return (.toilet, 0.75, nil, 0.23, 110)
        case "sink":
            return room == .kitchen ? (.kitchenSink, 0.55, 0.55, 0.45, 50) : (.washbasin, 0.55, 0.55, 0.55, 50)
        case "kitchen":
            // Без воды — модуль, названный так с первого слова: остров, верхние шкафы, пенал, колонна, плита.
            // «Гарнитур с верхними шкафами» и «кухня с колонной техники» — гарнитур с мойкой.
            if has("мойк", "sink") { return (.kitchenSink, 0.55, 0.55, 0.45, 50) }
            let modules = ["кухонный остров", "остров", "island", "kitchen island", "верхн", "навесн", "пенал", "колонн", "шкаф",
                           "плит", "варочн", "духов", "stove", "oven", "cooktop"]
            if modules.contains(where: { n.hasPrefix($0) }) { return nil }
            return (.kitchenSink, 0.55, 0.55, 0.45, 50)
        case "bathtub":
            return (.bathtub, 0.8, 0.8, 0.1, 50)
        case "shower":
            // Трап в полу — слив ниже чистого пола; поддон — сифон над полом.
            return (.shower, 1.2, 1.2, has("трап", "drain") ? -0.07 : 0.1, 50)
        case "washer":
            if has("сушильн", "dryer") && !has("стирал", "washing", "washer") { return nil }
            return (.washer, 0.6, nil, 0.6, 50)
        case "appliance":
            return has("посудомо", "dishwasher") ? (.dishwasher, 0.45, nil, 0.45, 50) : nil
        case "boiler":
            return (.boiler, 1.3, 1.3, nil, 50)
        default:
            return nil
        }
    }

    /// Приборы комнаты. Мойка в длинном гарнитуре и слив длинной ванны — у торца ближе к стояку: по длине трубы
    /// (`cost` — длина трубы до точки) или, без неё, по прямой до стояка `toward`.
    static func fixtures(_ furniture: [DesignFurniture], room: RoomKind?, toward riser: PlanPoint? = nil,
                         cost: ((PlanPoint) -> Double)? = nil) -> [MEPFixture] {
        var distance = cost
        if distance == nil, let riser { distance = { $0.distance(to: riser) } }
        var out: [MEPFixture] = []
        var units: [DesignFurniture] = []
        for item in furniture {
            let model = item.model
            guard let s = spec(model: model, name: item.name, room: room) else { continue }
            if model == "kitchen" { units.append(item); continue }
            let rect = item.footprint
            let back = rect.center - rect.axisY * (item.depth / 2)
            var drain = back
            if s.kind == .bathtub, item.width >= 1.2, let distance {
                drain = nearer(back, along: rect.axisX, by: item.width / 2 - 0.2, cost: distance)
            }
            out.append(MEPFixture(kind: s.kind, name: item.name, water: back, drainPoint: drain, front: rect.axisY,
                                  cold: s.cold, hot: s.hot, drain: s.drain, drainDiameter: s.diameter))
        }
        // Мойка в гарнитуре — одна: в предмете с «мойкой» в названии, иначе в самом длинном; отдельная «Мойка» важнее.
        let named = { (item: DesignFurniture) in ["мойк", "sink"].contains { item.name.lowercased().contains($0) } }
        if !out.contains(where: { $0.kind == .kitchenSink }),
           let unit = units.max(by: { (named($0) ? 100.0 : 0) + $0.width < (named($1) ? 100.0 : 0) + $1.width }),
           let s = spec(model: "kitchen", name: unit.name, room: room) {
            let rect = unit.footprint
            var back = rect.center - rect.axisY * (unit.depth / 2)
            // В длинном гарнитуре мойку ставят ближе к стояку: 0,4 м от торца (середина шкафа под мойку).
            if unit.width > 1.2, let distance { back = nearer(back, along: rect.axisX, by: unit.width / 2 - 0.4, cost: distance) }
            out.append(MEPFixture(kind: .kitchenSink, name: sinkTitle, water: back, drainPoint: back, front: rect.axisY,
                                  cold: s.cold, hot: s.hot, drain: s.drain, drainDiameter: s.diameter))
        }
        return out
    }

    private static func nearer(_ p: PlanPoint, along axis: PlanPoint, by offset: Double, cost: (PlanPoint) -> Double) -> PlanPoint {
        let a = p + axis * offset, b = p - axis * offset
        return cost(a) <= cost(b) ? a : b
    }

    /// Стояки канализации плана: деталь «стояк» с центром — не газ, не вода и не отопление.
    static func sewerRisers(_ plan: FloorPlan) -> [PlanFeature] {
        plan.features.filter { $0.kind == .riser && $0.center != nil && !isGas($0.title) && !isWater($0.title) && !isHeating($0.title) }
    }

    /// Стояк канализации: деталь плана «стояк» (не газ, не отопление и не вода), ближайшая к унитазу (или к раковине, мойке).
    /// Нет — допущение: угол комнаты ближе всего к этому прибору, не у двери («уточните»).
    static func riser(for plan: FloorPlan, fixtures: [MEPFixture]) -> (point: PlanPoint, assumed: Bool, feature: UUID?) {
        let anchor = (fixtures.first { $0.kind == .toilet } ?? fixtures.first { [.washbasin, .kitchenSink].contains($0.kind) } ?? fixtures.first)?.drainPoint
        let risers = sewerRisers(plan)
        let target = anchor ?? plan.outline.first ?? PlanPoint(x: 0, y: 0)
        if let best = risers.min(by: { $0.center!.distance(to: target) < $1.center!.distance(to: target) }), let center = best.center {
            return (center, false, best.id)
        }
        let free = plan.outline.filter { c in !plan.doors.contains { MEPGeometry.distance(c, toSegment: $0.start, $0.end) < 0.3 } }
        let corner = (free.isEmpty ? plan.outline : free).min { $0.distance(to: target) < $1.distance(to: target) } ?? target
        return (corner, true, nil)
    }

    /// Стояк воды для коллектора: холодной — «ХВС» («вода»), горячей — «ГВС», ближайший к стояку канализации; своего нет —
    /// другой стояк воды, нет и его — nil (коллектор у стояка канализации).
    static func waterRiser(_ plan: FloorPlan, near point: PlanPoint, hot: Bool = false) -> PlanPoint? {
        let water = plan.features.filter { ($0.kind == .riser || $0.kind == .pipe) && $0.center != nil
            && isWater($0.title) && !isGas($0.title) && !isHeating($0.title) }
        let own = water.filter { isHot($0.title) == hot }
        return (own.isEmpty ? water : own).compactMap(\.center).min { $0.distance(to: point) < $1.distance(to: point) }
    }

    /// Горячая вода: «ГВС», «горячая».
    static func isHot(_ title: String?) -> Bool { contains(title, ["гвс", "горяч", "hot"]) }

    static func isGas(_ title: String?) -> Bool { contains(title, ["газ", "gas"]) }
    static func isHeating(_ title: String?) -> Bool { contains(title, ["отоплен", "радиатор", "heating"]) }
    /// Стояк воды: «ХВС», «ГВС», «водопровод» — но не «водоотведение» (это канализация).
    static func isWater(_ title: String?) -> Bool {
        contains(title, ["хвс", "гвс", "вод", "холодн", "горяч", "water"]) && !contains(title, ["отвед", "канал", "sewer", "фан"])
    }
    private static func contains(_ title: String?, _ words: [String]) -> Bool {
        let t = (title ?? "").lowercased()
        return words.contains { t.contains($0) }
    }

    /// Путь трубы у пола вдоль стен: короткий, если он не идёт через дверь; иначе — в обход с другой стороны комнаты.
    /// `forward` — по ходу контура (для общей трубы канализации приборы одного направления сливают в одну трубу).
    static func floorPath(from: PlanPoint, to: PlanPoint, plan: FloorPlan) -> (path: [PlanPoint], forward: Bool) {
        let paths = MEPGeometry.wallPaths(from: from, to: to, outline: plan.outline)
        guard paths.count == 2 else { return (paths.first ?? [from, to], true) }
        // Препятствия у пола: двери и окна с подоконником ниже труб (французское окно).
        let openings = plan.doors + plan.windows.filter { ($0.elevation ?? 0.85) < MEPNorms.hotBand + 0.05 }
        func blocked(_ path: [PlanPoint]) -> Bool {
            zip(path, path.dropFirst()).contains { a, b in
                openings.contains { MEPGeometry.crosses(a, b, $0.start, $0.end) || MEPChecks.alongDoor(a, b, $0) }
            }
        }
        let forward = paths[0], backward = paths[1]
        let shorterForward = MEPGeometry.length(forward) <= MEPGeometry.length(backward)
        switch (blocked(forward), blocked(backward)) {
        case (false, true): return (forward, true)
        case (true, false): return (backward, false)
        default: return shorterForward ? (forward, true) : (backward, false)
        }
    }

    /// Вода и канализация комнаты. `riser` — свой стояк (перетащили в слое), `inlet` — измеренная высота врезки в стояк;
    /// `kind` — тип объекта: в квартире и помещении стояк не переносят, nil — спросить (пока как квартира);
    /// `water` — куда приходит вода, если не от своего стояка (подводка от коллектора другой комнаты).
    static func routes(plan: FloorPlan, furniture: [DesignFurniture], room: RoomKind? = nil, kind: ProjectKind? = nil,
                       riser custom: PlanPoint? = nil, inlet customInlet: Double? = nil, water customWater: PlanPoint? = nil) -> MEPPlan {
        let outline = plan.outline
        let roomKind = room ?? RoomKind.fromScan(plan)
        let first = fixtures(furniture, room: roomKind)
        guard outline.count >= 3, !first.isEmpty else { return MEPPlan() }
        let found = riser(for: plan, fixtures: first)
        // Свой стояк в сечении отмеченного или у стены напротив него — это он же: берём отмеченный, без замечаний.
        let stacks = sewerRisers(plan)
        let snapped = custom.flatMap { c in
            stacks.first { f in
                let reach = (f.width ?? 0.11) / 2 + 0.1
                return c.distance(to: f.center!) <= reach || c.distance(to: MEPGeometry.project(f.center!, on: outline).point) <= reach
            }?.center
        }
        let riserPoint = snapped ?? custom ?? found.point
        let sewerStart = MEPGeometry.project(riserPoint, on: outline).point
        let all = fixtures(furniture, room: roomKind, toward: riserPoint, cost: {
            MEPGeometry.length(floorPath(from: sewerStart, to: MEPGeometry.project($0, on: outline).point, plan: plan).path)
        })
        let inlet = customInlet ?? MEPNorms.riserInlet
        let strict = kind != .house
        let coldStart = MEPGeometry.project(customWater ?? waterRiser(plan, near: riserPoint) ?? riserPoint, on: outline).point
        let hotStart = MEPGeometry.project(customWater ?? waterRiser(plan, near: riserPoint, hot: true) ?? riserPoint, on: outline).point
        var result = MEPPlan()

        if custom == nil && found.assumed {
            result.assumptions.append(MEPAssumption(code: "riserAssumed", message: "Стояк поставлен в ближайшем углу — уточните, где он на самом деле.",
                                                    at: MEPNode(sewerStart, z: 0)))
        }
        if customInlet == nil && all.contains(where: { $0.drain != nil }) {
            result.assumptions.append(MEPAssumption(code: "riserInlet", message: "Высота врезки в стояк принята типовой — уточните по месту.",
                                                    at: MEPNode(sewerStart, z: inlet), value: inlet))
        }
        if kind == nil {
            result.assumptions.append(MEPAssumption(code: "projectKindUnknown",
                                                    message: "Это квартира или частный дом? Пока считаем квартирой: стояки — общее имущество, их не переносим.",
                                                    at: MEPNode(sewerStart, z: 0)))
        }
        if let custom, snapped == nil, let distance = stacks.compactMap(\.center).map({ custom.distance(to: $0) }).min() {
            result.issues.append(strict
                ? MEPIssue(severity: .error, code: "riserMoved",
                           message: "Стояк — общее имущество дома: перенос — это переустройство, нужны согласие собственников и согласование переустройства (ЖК РФ, ст. 26, 36, 40; ПП РФ № 491, п. 5).",
                           system: .sewer, at: MEPNode(custom, z: 0), value: distance)
                : MEPIssue(severity: .note, code: "riserMoved", message: "Стояк перенесён — проверьте уклоны и оставьте доступ к ревизии.",
                           system: .sewer, at: MEPNode(custom, z: 0), value: distance))
        }

        // Канализация: приборы одного направления от стояка сливают в общую трубу вдоль стен.
        struct Drain { let index: Int; let fixture: MEPFixture; let wall: PlanPoint; let path: [PlanPoint]; let forward: Bool; let s: Double }
        var drains: [Drain] = []
        for (index, fixture) in all.enumerated() where fixture.drain != nil {
            let wall = MEPGeometry.project(fixture.drainPoint, on: outline).point
            let route = floorPath(from: sewerStart, to: wall, plan: plan)
            drains.append(Drain(index: index, fixture: fixture, wall: wall, path: route.path, forward: route.forward, s: MEPGeometry.length(route.path)))
        }
        for forward in [true, false] {
            let group = drains.filter { $0.forward == forward }.sorted { $0.s < $1.s }
            guard let farthest = group.last else { continue }
            // Ø110 от стояка до дальнего унитаза (по нему идёт и его сток), дальше Ø50; уклон по диаметру участка.
            let big = group.filter { $0.fixture.drainDiameter >= 75 }.map(\.s).max()
            let toilet = big ?? 0
            func z(_ s: Double) -> Double { inlet + MEPNorms.slope(110) * min(s, toilet) + MEPNorms.slope(50) * max(0, s - toilet) }
            var pieces: [(from: Double, to: Double, diameter: Int)] = []
            if let big, big > 0.001 { pieces.append((0, big, 110)) }
            if farthest.s > toilet + 0.001 { pieces.append((toilet, farthest.s, 50)) }
            for (k, piece) in pieces.enumerated() {
                // Узлы — по ходу стока: от дальнего прибора к стояку.
                let nodes = MEPGeometry.slice(farthest.path, from: piece.from, to: piece.to).map { MEPNode($0.point, z: z($0.s)) }
                result.runs.append(MEPRun(id: "sewer-main-\(forward ? 1 : 2)-\(k + 1)", system: .sewer, size: "Ø\(piece.diameter)",
                                          nodes: MEPGeometry.dedupe(Array(nodes.reversed())), target: mainTitle,
                                          slope: MEPNorms.slope(piece.diameter), diameter: piece.diameter))
            }
            for drain in group {
                guard let height = drain.fixture.drain else { continue }
                let tee = z(drain.s)
                let outlet = MEPNode(drain.wall, z: max(height, tee))
                if tee - height > MEPNorms.podiumTolerance {
                    result.issues.append(MEPIssue(severity: .warning, code: "podium",
                                                  message: "Не хватает высоты для уклона: поднимите прибор на подиум или поставьте ближе к стояку.",
                                                  system: .sewer, at: outlet, value: tee - height))
                }
                result.outlets.append(MEPOutlet(system: .sewer, target: drain.fixture.name, at: outlet, diameter: drain.fixture.drainDiameter))
                if outlet.z - tee > 0.001 {
                    let d = drain.fixture.drainDiameter
                    result.runs.append(MEPRun(id: "sewer-\(drain.index + 1)", system: .sewer, size: "Ø\(d)",
                                              nodes: [outlet, MEPNode(drain.wall, z: tee)], target: drain.fixture.name, diameter: d))
                }
                if drain.fixture.kind == .kitchenSink && drain.s > MEPNorms.sinkReach {
                    result.issues.append(MEPIssue(severity: .note, code: "sinkFar",
                                                  message: "Мойка дальше 3 м от стояка: длинная труба Ø50 чаще засоряется — лучше ближе (практика).",
                                                  system: .sewer, at: outlet, value: drain.s))
                }
            }
        }

        // Вода: к каждому выводу своя труба от коллектора; холодная в полосе ниже горячей; горячая слева.
        for (index, fixture) in all.enumerated() {
            let left = PlanPoint(x: -fixture.front.y, y: fixture.front.x)
            let pair = fixture.cold != nil && fixture.hot != nil
            // Один вывод воды почти на высоте слива (стиральная машина, напольный унитаз) — на 15 см правее слива.
            let aside = !pair && fixture.cold.flatMap { c in fixture.drain.map { abs(c - $0) < 0.3 } } == true
            for (system, height, side) in [(MEPSystem.coldWater, fixture.cold, -1.0), (.hotWater, fixture.hot, 1.0)] {
                guard let height else { continue }
                let shift = pair ? side * MEPNorms.outletSpacing / 2 : aside ? -MEPNorms.outletSpacing : 0
                let point = MEPGeometry.project(fixture.water + left * shift, on: outline).point
                let band = system == .coldWater ? MEPNorms.coldBand : MEPNorms.hotBand
                var nodes = floorPath(from: system == .coldWater ? coldStart : hotStart, to: point, plan: plan).path.map { MEPNode($0, z: band) }
                nodes.append(MEPNode(point, z: height))
                result.runs.append(MEPRun(id: "\(system == .coldWater ? "cold" : "hot")-\(index + 1)", system: system, size: "Ø20",
                                          nodes: MEPGeometry.dedupe(nodes), target: fixture.name, diameter: 20))
                result.outlets.append(MEPOutlet(system: system, target: fixture.name, at: MEPNode(point, z: height), diameter: 20))
            }
            if MEPGeometry.project(fixture.water, on: outline).point.distance(to: fixture.water) > 0.3 {
                result.issues.append(MEPIssue(severity: .note, code: "awayFromWall", message: "Прибор стоит не у стены: трубы к нему пойдут в полу — уточните на месте.",
                                              system: fixture.drain != nil ? .sewer : .coldWater, at: MEPNode(fixture.water, z: 0)))
            }
        }
        // Водяной полотенцесушитель в квартире — часть стояка ГВС.
        if strict {
            for item in furniture where item.model == "towel" && !["электр", "electric"].contains(where: { item.name.lowercased().contains($0) }) {
                let back = item.footprint.center - item.footprint.axisY * (item.depth / 2)
                result.issues.append(MEPIssue(severity: .note, code: "towelRiser",
                                              message: "Водяной полотенцесушитель — на стояке ГВС: перенос — переустройство, только с согласованием (ЖК РФ, ст. 26). Электрический — без этих ограничений.",
                                              system: .hotWater, at: MEPNode(back, z: 0.9)))
            }
        }
        result.issues = MEPChecks.dedupe(result.issues + MEPChecks.plumbing(result.runs, plan: plan))
        return result
    }
}

/// Схема комнаты целиком: электрика, вода, канализация и проверка «кабель — труба».
enum MEPRoom {
    static func plan(plan: FloorPlan, electric: ElectricPlan?, furniture: [DesignFurniture], room: RoomKind? = nil, kind: ProjectKind? = nil,
                     panel: PlanPoint? = nil, riser: PlanPoint? = nil, inlet: Double? = nil) -> MEPPlan {
        let power = electric.map { MEPElectric.routes(plan: plan, electric: $0, furniture: furniture, panel: panel) } ?? MEPPlan()
        let water = MEPPlumbing.routes(plan: plan, furniture: furniture, room: room, kind: kind, riser: riser, inlet: inlet)
        var result = power + water
        var issues = result.issues + MEPChecks.cables(power.runs, pipes: water.runs)
        if let gas = MEPChecks.pipes(plan).first(where: \.gas) {
            issues.append(MEPIssue(severity: .note, code: "gasUntouched",
                                   message: "Газовую трубу не переносим и не зашиваем глухо: работы с газом — только газовая служба (ПП РФ № 410).",
                                   system: .power, at: MEPNode(gas.center, z: 0)))
        }
        result.issues = MEPChecks.dedupe(issues)
        return result
    }
}
