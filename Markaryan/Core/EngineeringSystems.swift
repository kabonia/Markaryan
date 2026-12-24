import Foundation

// MARK: - Инженерные сети: вода и канализация, отопление, вентиляция, газ.
// Вода и канализация каждой мокрой комнаты — прежний `MEPPlumbing` (коллектор у стояка, выводы по паспортам приборов,
// уклоны по СП 30.13330.2020, п. 17.3). Мокрая комната без своего стояка воды получает подводку от коллектора
// в полу (в стяжке, без соединений). Отопление — радиаторы под окнами, мощность — укрупнённо (рекомендация).

enum EngPlumbing {
    struct Build {
        var devices: [EngDevice] = []
        var runs: [EngRun] = []
        var issues: [EngIssue] = []
        var assumptions: [EngAssumption] = []
        /// Стояк канализации мокрой комнаты (у него — вытяжка санузла).
        var risers: [UUID: PlanPoint] = [:]
    }

    /// Глубина труб в стяжке, м (ниже чистого пола).
    static let screed = -0.03

    static func fixtures(_ room: EngRoom) -> [MEPFixture] { MEPPlumbing.fixtures(room.furniture, room: room.kind) }

    static func layer(_ system: MEPSystem) -> EngLayer {
        switch system {
        case .power: return .power
        case .lighting: return .lighting
        case .coldWater: return .coldWater
        case .hotWater: return .hotWater
        case .sewer: return .sewer
        }
    }

    /// Стояк воды комнаты (деталь «ХВС», «ГВС», «водопровод»).
    static func hasWaterRiser(_ room: EngRoom) -> Bool {
        room.plan.features.contains { f in
            (f.kind == .riser || f.kind == .pipe) && f.center != nil && MEPPlumbing.isWater(f.title) && !MEPPlumbing.isGas(f.title) && !MEPPlumbing.isHeating(f.title)
        }
    }

    static func sewerRiserID(_ room: EngRoom) -> String { "\(room.id.uuidString)-sewerRiser" }

    /// Где стояк канализации на самом деле — по правке человека; nil — не правил или стояк отмечен на плане (его двигают
    /// в деталях помещения, а не в схеме).
    static func movedRiser(_ room: EngRoom, _ edits: EngineeringEdits) -> PlanPoint? {
        guard MEPPlumbing.sewerRisers(room.plan).isEmpty, let target = edits.target(sewerRiserID(room), in: room) else { return nil }
        return MEPGeometry.project(target, on: room.outline).point
    }

    static func build(rooms: [EngRoom], kind: ProjectKind?, routers: [Int: EngRouter], edits: EngineeringEdits = EngineeringEdits()) -> Build {
        var out = Build()
        /// Трассы комнаты: стояк — там, где указал человек, иначе — как раньше.
        func routes(_ room: EngRoom, water: PlanPoint? = nil) -> MEPPlan {
            MEPPlumbing.routes(plan: room.plan, furniture: room.furniture, room: room.kind, kind: kind, riser: movedRiser(room, edits), water: water)
        }
        for level in Array(Set(rooms.map(\.level))).sorted() {
            let wet = rooms.filter { $0.level == level && !fixtures($0).isEmpty }
            guard let fallback = wet.first else { continue }
            // Ввод воды этажа: комната со стояком воды, иначе санузел с унитазом, иначе первая мокрая.
            let source = wet.first(where: hasWaterRiser) ?? wet.first { room in fixtures(room).contains { $0.kind == .toilet } } ?? fallback
            let main = routes(source)
            add(main, room: source, riser: movedRiser(source, edits), into: &out)
            let collector = main.runs.first { $0.system == .coldWater }?.nodes.first?.plan
            if let collector {
                out.devices.append(EngDevice(id: "pl-collector-\(level)", kind: .collector, roomID: source.id, level: level, position: collector,
                                             height: 0.5, purpose: "коллектор ХВС и ГВС", detail: "краны, фильтр, редуктор, счётчики"))
            }
            for f in source.plan.features where (f.kind == .riser || f.kind == .pipe) && MEPPlumbing.isWater(f.title)
                && !MEPPlumbing.isGas(f.title) && !MEPPlumbing.isHeating(f.title) {
                guard let center = f.center else { continue }
                out.devices.append(EngDevice(id: "pl-water-\(f.id.uuidString)", kind: .waterRiser, roomID: source.id, level: level,
                                             position: center, height: 0, purpose: f.title ?? "стояк воды", detail: MEPPlumbing.isHot(f.title) ? "ГВС" : "ХВС"))
            }
            for room in wet where room.id != source.id {
                let list = fixtures(room)
                // Свой стояк воды — от него, как в комнате; иначе — подводка в полу от коллектора.
                guard !hasWaterRiser(room), let collector, let router = routers[level], let a = router.index(of: source.id),
                      let b = router.index(of: room.id), let lead = list.first(where: { $0.kind == .kitchenSink }) ?? list.first(where: { $0.cold != nil }) else {
                    add(routes(room), room: room, riser: movedRiser(room, edits), into: &out)
                    continue
                }
                let entry = MEPGeometry.project(lead.water, on: room.outline).point
                guard let path = router.path(from: collector, in: a, to: entry, in: b, avoid: false) else {
                    add(routes(room), room: room, riser: movedRiser(room, edits), into: &out)
                    continue
                }
                let local = routes(room, water: entry)
                add(local, room: room, riser: movedRiser(room, edits), into: &out)
                let hot = local.runs.contains { $0.system == .hotWater }
                for (system, band) in [(MEPSystem.coldWater, MEPNorms.coldBand), (MEPSystem.hotWater, MEPNorms.hotBand)] where system == .coldWater || hot {
                    var nodes = [MEPNode(collector, z: band), MEPNode(collector, z: screed)]
                    nodes += path.map { MEPNode($0, z: screed) }
                    nodes += [MEPNode(entry, z: screed), MEPNode(entry, z: band)]
                    var run = EngRun(id: "pl-main-\(system.rawValue)-\(room.id.uuidString)", layer: layer(system), roomID: room.id, level: level,
                                     nodes: MEPGeometry.dedupe(nodes), size: "Ø20", target: "Подводка от коллектора", diameter: 20)
                    run.inFloor = true
                    out.runs.append(run)
                }
            }
        }
        return out
    }

    /// Трассы, выводы, замечания и допущения комнаты — в план объекта; стояк канализации — точкой (`moved` — на месте,
    /// которое указал человек).
    static func add(_ plan: MEPPlan, room: EngRoom, riser moved: PlanPoint? = nil, into out: inout Build) {
        let prefix = room.id.uuidString
        for run in plan.runs {
            out.runs.append(EngRun(id: "\(prefix)-\(run.id)", layer: layer(run.system), roomID: room.id, level: room.level, nodes: run.nodes,
                                   size: run.size, target: run.target, slope: run.slope, diameter: run.diameter))
        }
        for (k, outlet) in plan.outlets.enumerated() {
            let kind: EngDevice.Kind
            switch outlet.system {
            case .hotWater: kind = .hotOutlet
            case .sewer: kind = .drainOutlet
            default: kind = .coldOutlet
            }
            out.devices.append(EngDevice(id: "\(prefix)-outlet-\(k + 1)", kind: kind, roomID: room.id, level: room.level, position: outlet.at.plan,
                                         height: outlet.at.z, purpose: outlet.target, detail: "Ø\(outlet.diameter)"))
        }
        for (k, issue) in plan.issues.enumerated() {
            out.issues.append(EngIssue(id: "\(prefix)-pl-\(issue.code)-\(k)", severity: issue.severity, code: issue.code, message: issue.message,
                                       layer: layer(issue.system), roomID: room.id, level: room.level, at: issue.at,
                                       norm: EngNorms.forCode(issue.code), value: issue.value))
        }
        for assumption in plan.assumptions {
            out.assumptions.append(EngAssumption(code: assumption.code, message: assumption.message, layer: .sewer, level: room.level, at: assumption.at.plan,
                                                 target: assumption.code == "riserAssumed" ? sewerRiserID(room) : nil))
        }
        let list = fixtures(room)
        if !list.isEmpty {
            let found = MEPPlumbing.riser(for: room.plan, fixtures: list)
            let point = moved ?? found.point
            out.risers[room.id] = point
            let big = list.contains { $0.drainDiameter >= 75 }
            out.devices.append(EngDevice(id: sewerRiserID(room), kind: .sewerRiser, roomID: room.id, level: room.level, position: point,
                                         height: 0, purpose: "стояк канализации", detail: big ? "Ø110" : "Ø50–110", movable: found.assumed,
                                         assumed: found.assumed && moved == nil, moved: moved != nil))
        }
    }
}

// MARK: - Отопление

enum EngHeating {
    struct Build {
        var devices: [EngDevice] = []
        var runs: [EngRun] = []
        var assumptions: [EngAssumption] = []
    }

    /// Укрупнённо: 100 Вт на 1 м² при потолке 2,7 м (рекомендация, точно — по теплопотерям).
    static let wattsPerSquareMeter = 100.0
    /// Секция биметаллического радиатора 500 мм — около 180 Вт (рекомендация: по паспорту радиатора).
    static let sectionWatts = 180.0
    /// Подводки к радиатору: подача сверху, обратка снизу.
    static let supplyHeight = 0.6
    static let returnHeight = 0.1

    /// Место радиатора у стены: середина, длина, внутрипольный конвектор (у окна в пол).
    struct Spot {
        let center: PlanPoint
        let width: Double
        let floor: Bool
    }

    /// Сколько тепла нужно комнате, Вт.
    static func demand(_ room: EngRoom) -> Double { room.plan.netFloorArea * wattsPerSquareMeter * max(1, room.ceiling / 2.7) }

    static func sections(_ watts: Double) -> Int { max(4, Int((watts / sectionWatts).rounded(.up))) }

    /// Отапливаемая комната с окнами (санузел — полотенцесушитель и тёплый пол, гараж и склад — по месту).
    static func heated(_ room: EngRoom) -> Bool {
        !room.wet && ![.garage, .warehouse].contains(room.kind) && !room.plan.windows.isEmpty
    }

    static func build(rooms: [EngRoom], kind: ProjectKind, routers: [Int: EngRouter], edits: EngineeringEdits = EngineeringEdits()) -> Build {
        var out = Build()
        let house = kind == .house
        /// Место точки по правке человека — на стене её комнаты.
        func moved(_ id: String, _ room: EngRoom) -> PlanPoint? {
            edits.target(id, in: room).map { MEPGeometry.project($0, on: room.outline).point }
        }
        // Дом: котёл в котельной (или кухне, или прихожей первого этажа), у него — коллектор отопления.
        var collectors: [Int: (point: PlanPoint, room: EngRoom)] = [:]
        if house, let base = rooms.map(\.level).min() {
            let ground = rooms.filter { $0.level == base }
            let words = ["котельн", "топочн", "бойлерн", "техническ", "техпом"]
            let boilerRoom = ground.first { room in words.contains { room.name.lowercased().contains($0) } }
                ?? ground.first(where: \.isKitchen) ?? ground.first { $0.kind == .hall } ?? ground.first
            if let room = boilerRoom, let side = boilerSide(room) {
                // Номер — с комнатой: котельной назвали другую — прежняя правка к ней не относится, место спросим снова.
                let boilerID = "\(room.id.uuidString)-boiler"
                let own = moved(boilerID, room)
                let spot = own ?? side.start + side.direction * (side.length / 2)
                out.devices.append(EngDevice(id: boilerID, kind: .boiler, roomID: room.id, level: room.level, position: spot, height: 1.2,
                                             facing: own.flatMap { EngWalls.side(at: $0, in: room)?.inward } ?? side.inward, purpose: "котёл отопления",
                                             movable: true, assumed: own == nil, moved: own != nil))
                let collector = EngWalls.along(spot, by: 0.6, in: room) ?? spot
                collectors[room.level] = (collector, room)
                out.devices.append(EngDevice(id: "ov-collector-\(room.level)", kind: .heatingCollector, roomID: room.id, level: room.level,
                                             position: collector, height: 0.5, purpose: "коллектор отопления", assumed: true))
                if own == nil {
                    out.assumptions.append(EngAssumption(code: "boilerAssumed", message: "Котёл поставлен в котельной или на кухне — уточните место и тип котла.",
                                                         layer: .heating, level: room.level, at: spot, target: boilerID))
                }
                // Этажи выше — коллектор над котлом (стояки в одном месте).
                for level in Set(rooms.map(\.level)).sorted() where level != room.level {
                    let storey = rooms.filter { $0.level == level }
                    guard let host = storey.min(by: { MEPGeometry.project(spot, on: $0.outline).point.distance(to: spot)
                        < MEPGeometry.project(spot, on: $1.outline).point.distance(to: spot) }) else { continue }
                    let point = MEPGeometry.project(spot, on: host.outline).point
                    collectors[level] = (point, host)
                    out.devices.append(EngDevice(id: "ov-collector-\(level)", kind: .heatingCollector, roomID: host.id, level: level,
                                                 position: point, height: 0.5, purpose: "коллектор отопления этажа", assumed: true))
                }
            }
        }
        for room in rooms {
            let prefix = room.id.uuidString
            // Полотенцесушитель из дизайна.
            for (k, item) in room.furniture.filter({ $0.model == "towel" }).enumerated() {
                let back = item.footprint.center - item.footprint.axisY * (item.depth / 2)
                let electric = ["электр", "electric"].contains { item.name.lowercased().contains($0) }
                out.devices.append(EngDevice(id: "\(prefix)-towel-\(k + 1)", kind: .towelRail, roomID: room.id, level: room.level,
                                             position: MEPGeometry.project(back, on: room.outline).point, height: 0.9, purpose: item.name,
                                             detail: electric ? "электрический" : "водяной"))
            }
            guard heated(room) else { continue }
            let scanned = room.plan.features.filter { $0.kind == .radiator && $0.center != nil }
            var spots: [Spot] = []
            if !scanned.isEmpty {
                for f in scanned {
                    guard let center = f.center else { continue }
                    spots.append(Spot(center: MEPGeometry.project(center, on: room.outline).point, width: max(0.4, f.width ?? 0.8), floor: false))
                }
            } else {
                for window in room.plan.windows where window.length >= 0.4 {
                    let middle = (window.start + window.end) * 0.5
                    spots.append(Spot(center: MEPGeometry.project(middle, on: room.outline).point, width: min(2.0, max(0.4, window.length * 0.7)),
                                      floor: window.isFloorWindow))
                }
            }
            guard !spots.isEmpty else { continue }
            let total = demand(room)
            let widths = spots.map(\.width).reduce(0, +)
            let risers = room.plan.features.filter { ($0.kind == .riser || $0.kind == .pipe) && $0.center != nil && MEPPlumbing.isHeating($0.title) }
                .compactMap(\.center).map { MEPGeometry.project($0, on: room.outline).point }
            // Стояки у окон: где их поставило бы приложение и где они на самом деле (правка человека).
            var placedRisers: [(guess: PlanPoint, moved: PlanPoint?)] = []
            for (k, planned) in spots.enumerated() {
                let id = "\(prefix)-radiator-\(k + 1)"
                let own = moved(id, room)
                let spot = own.map { Spot(center: $0, width: planned.width, floor: planned.floor) } ?? planned
                let watts = total * spot.width / max(widths, 0.01)
                guard let side = EngWalls.side(at: spot.center, in: room) else { continue }
                let position = spot.center + side.inward * 0.06
                let count = sections(watts)
                let detail = spot.floor
                    ? String(format: "внутрипольный конвектор · ≈ %ld Вт", Int(watts.rounded()))
                    : String(format: "%ld секций · ≈ %ld Вт", count, Int(watts.rounded()))
                out.devices.append(EngDevice(id: id, kind: .radiator, roomID: room.id, level: room.level, position: position,
                                             height: spot.floor ? 0 : 0.35, facing: side.inward, purpose: room.name, value: watts,
                                             detail: detail, movable: true, moved: own != nil))
                if house {
                    guard let collector = collectors[room.level], let router = routers[room.level], let a = router.index(of: collector.room.id),
                          let b = router.index(of: room.id), let path = router.path(from: collector.point, in: a, to: spot.center, in: b, avoid: false) else { continue }
                    var nodes = [MEPNode(collector.point, z: 0.5), MEPNode(collector.point, z: -0.05)]
                    nodes += path.map { MEPNode($0, z: -0.05) }
                    nodes += [MEPNode(spot.center, z: -0.05), MEPNode(spot.center, z: returnHeight)]
                    var run = EngRun(id: "\(prefix)-heat-\(k + 1)", layer: .heating, roomID: room.id, level: room.level,
                                     nodes: MEPGeometry.dedupe(nodes), size: "PEX 16×2,0", target: "Радиатор", diameter: 16)
                    run.inFloor = true
                    run.paired = true
                    out.runs.append(run)
                } else {
                    // Квартира: подводки от стояка у окна (стояк — общее имущество, его не переносят).
                    let riser: PlanPoint
                    if let found = risers.min(by: { $0.distance(to: spot.center) < $1.distance(to: spot.center) }) {
                        riser = found
                    } else {
                        let end = side.start.distance(to: spot.center) <= side.end.distance(to: spot.center) ? side.start : side.end
                        let toward = (spot.center - end) * (1 / max(end.distance(to: spot.center), 1e-6))
                        let guess = end + toward * 0.12
                        if let same = placedRisers.first(where: { $0.guess.distance(to: guess) < 0.3 }) {
                            riser = same.moved ?? guess
                        } else {
                            // Номер — по батарее: одну передвинули, и её стояк слился с соседним — у остальных место то же.
                            let riserID = "\(prefix)-heatRiser-\(k + 1)"
                            let actual = moved(riserID, room)
                            riser = actual ?? guess
                            placedRisers.append((guess, actual))
                            out.devices.append(EngDevice(id: riserID, kind: .heatingRiser, roomID: room.id, level: room.level, position: riser, height: 0,
                                                         purpose: "стояк отопления", movable: true, assumed: actual == nil, moved: actual != nil))
                            if actual == nil {
                                out.assumptions.append(EngAssumption(code: "heatingRiserAssumed",
                                                                     message: "Стояк отопления поставлен у окна — уточните, где он на самом деле.",
                                                                     layer: .heating, level: room.level, at: riser, target: riserID))
                            }
                        }
                    }
                    let near = spot.center + side.direction * (spot.width / 2 * ((riser - spot.center).dot(side.direction) >= 0 ? 1 : -1))
                    for (suffix, z) in [("s", supplyHeight), ("r", returnHeight)] {
                        let path = MEPGeometry.alongWalls(from: riser, to: near, outline: room.outline)
                        let nodes = MEPGeometry.dedupe(path.map { MEPNode($0, z: z) })
                        guard nodes.count >= 2 else { continue }
                        out.runs.append(EngRun(id: "\(prefix)-heat-\(k + 1)-\(suffix)", layer: .heating, roomID: room.id, level: room.level,
                                               nodes: nodes, size: "Ø20", target: suffix == "s" ? "Подача отопления" : "Обратка отопления", diameter: 20))
                    }
                }
            }
        }
        return out
    }

    /// Стена под котёл: самая длинная без окон и дверей (если такой нет — самая длинная).
    static func boilerSide(_ room: EngRoom) -> (start: PlanPoint, direction: PlanPoint, inward: PlanPoint, length: Double)? {
        let outline = room.outline
        guard outline.count >= 3 else { return nil }
        let openings = room.plan.doors + room.plan.windows
        func length(_ k: Int) -> Double { outline[k].distance(to: outline[(k + 1) % outline.count]) }
        func free(_ k: Int) -> Bool {
            let a = outline[k], b = outline[(k + 1) % outline.count]
            return !openings.contains { MEPGeometry.distance(($0.start + $0.end) * 0.5, toSegment: a, b) < 0.1 }
        }
        let sides = outline.indices.filter { length($0) > 0.6 }
        guard let k = sides.max(by: { (free($0) ? 1 : 0, length($0)) < (free($1) ? 1 : 0, length($1)) }) else { return nil }
        let a = outline[k], b = outline[(k + 1) % outline.count]
        let size = length(k)
        let direction = (b - a) * (1 / size)
        var inward = PlanPoint(x: -direction.y, y: direction.x)
        if !room.contains((a + b) * 0.5 + inward * 0.05) { inward = inward * -1 }
        return (a, direction, inward, size)
    }
}

// MARK: - Вентиляция

enum EngVent {
    struct Build {
        var devices: [EngDevice] = []
        var runs: [EngRun] = []
        var assumptions: [EngAssumption] = []
    }

    /// Расход вытяжки, м³/ч (СП 54.13330.2022; СП 60.13330.2020).
    static func exhaustRate(_ room: EngRoom, gas: Bool, rules: EngRules = EngRules(.ru)) -> Double {
        let list = room.furniture.map(\.model)
        let toilet = list.contains("toilet")
        let bath = list.contains("bathtub") || list.contains("shower")
        return rules.exhaust(kitchen: room.isKitchen, gas: gas, combined: toilet && bath)
    }

    /// Задняя кромка кухонного гарнитура посередине — там варочная панель и вытяжка.
    static func hobPoint(_ room: EngRoom) -> PlanPoint? {
        guard let unit = room.furniture.filter({ $0.model == "kitchen" }).max(by: { $0.width < $1.width }) else { return nil }
        let rect = unit.footprint
        return MEPGeometry.project(rect.center - rect.axisY * (unit.depth / 2), on: room.outline).point
    }

    /// Место у угла, ближайшего к `anchor`, в 15 см от угла по стене.
    static func corner(near anchor: PlanPoint, in room: EngRoom) -> PlanPoint {
        let vertex = room.outline.min { $0.distance(to: anchor) < $1.distance(to: anchor) } ?? anchor
        let toward = anchor - vertex
        let length = toward.length
        guard length > 0.2 else { return EngWalls.along(vertex, by: 0.15, in: room) ?? vertex }
        return MEPGeometry.project(vertex + toward * (0.15 / length), on: room.outline).point
    }

    static func build(rooms: [EngRoom], risers: [UUID: PlanPoint], gas: Bool, rules: EngRules = EngRules(.ru),
                      edits: EngineeringEdits = EngineeringEdits()) -> Build {
        var out = Build()
        for room in rooms {
            let prefix = room.id.uuidString
            let feature = room.plan.features.first { $0.kind == .vent && $0.center != nil }?.center
            if room.isKitchen || room.wet {
                let hob = room.isKitchen ? hobPoint(room) : nil
                let anchor = hob ?? risers[room.id] ?? room.label
                // Решётку, которой нет на плане, человек мог передвинуть туда, где вентканал на самом деле.
                let own = feature == nil ? edits.target("\(prefix)-exhaust", in: room) : nil
                let spot = (feature ?? own).map { MEPGeometry.project($0, on: room.outline).point } ?? corner(near: anchor, in: room)
                let known = feature != nil || own != nil
                let height = room.ceiling - 0.2
                let rate = exhaustRate(room, gas: gas, rules: rules)
                out.devices.append(EngDevice(id: "\(prefix)-exhaust", kind: .exhaust, roomID: room.id, level: room.level, position: spot, height: height,
                                             facing: EngWalls.side(at: spot, in: room)?.inward, purpose: room.name, value: rate,
                                             detail: String(format: "%ld м³/ч", Int(rate)), movable: feature == nil, assumed: !known, moved: own != nil))
                if !known {
                    out.assumptions.append(EngAssumption(code: "ventAssumed", message: "Вентканал не отмечен на плане — решётка поставлена у стояка или плиты, уточните.",
                                                         layer: .ventilation, level: room.level, at: spot, target: "\(prefix)-exhaust"))
                }
                if room.wet {
                    out.devices.append(EngDevice(id: "\(prefix)-fan", kind: .fan, roomID: room.id, level: room.level, position: spot, height: height,
                                                 facing: EngWalls.side(at: spot, in: room)?.inward, purpose: "вентилятор с обратным клапаном"))
                }
                if let hob {
                    let top = room.ceiling - 0.35
                    out.devices.append(EngDevice(id: "\(prefix)-hood", kind: .hood, roomID: room.id, level: room.level, position: hob, height: 1.7,
                                                 facing: EngWalls.side(at: hob, in: room)?.inward, purpose: "над варочной панелью"))
                    var nodes = [MEPNode(hob, z: 1.7), MEPNode(hob, z: top)]
                    nodes += MEPGeometry.alongWalls(from: hob, to: spot, outline: room.outline).map { MEPNode($0, z: top) }
                    nodes += [MEPNode(spot, z: top), MEPNode(spot, z: height)]
                    let clean = MEPGeometry.dedupe(nodes)
                    if clean.count >= 2 {
                        out.runs.append(EngRun(id: "\(prefix)-duct", layer: .ventilation, roomID: room.id, level: room.level, nodes: clean,
                                               size: "Воздуховод Ø125", target: "Вытяжка кухни", diameter: 125))
                    }
                }
            } else if room.living, let window = room.plan.windows.max(by: { $0.length < $1.length }) {
                let edge = MEPGeometry.project(window.end, on: room.outline).point
                let spot = EngWalls.along(edge, by: 0.3, in: room) ?? edge
                let rate = 3 * room.plan.netFloorArea
                out.devices.append(EngDevice(id: "\(prefix)-supply", kind: .supplyValve, roomID: room.id, level: room.level, position: spot,
                                             height: min(2.1, room.ceiling - 0.4), facing: EngWalls.side(at: spot, in: room)?.inward, purpose: room.name,
                                             value: rate, detail: String(format: "≈ %ld м³/ч", Int(rate.rounded()))))
            }
        }
        return out
    }
}

// MARK: - Газ

enum EngGas {
    /// Газ есть: на плане отмечена газовая труба или стояк, или в дизайне газовая плита.
    static func detect(_ rooms: [EngRoom]) -> Bool {
        rooms.contains { room in
            room.plan.features.contains { ($0.kind == .pipe || $0.kind == .riser) && MEPPlumbing.isGas($0.title) }
                || room.furniture.contains { item in ["газов", "gas stove", "gas hob"].contains { item.name.lowercased().contains($0) } }
        }
    }

    static func build(rooms: [EngRoom], edits: EngineeringEdits = EngineeringEdits()) -> (devices: [EngDevice], runs: [EngRun], assumptions: [EngAssumption]) {
        var devices: [EngDevice] = []
        var runs: [EngRun] = []
        var assumptions: [EngAssumption] = []
        for room in rooms where room.isKitchen {
            let prefix = room.id.uuidString
            let hob = EngVent.hobPoint(room)
            let marked = room.plan.features.first { ($0.kind == .pipe || $0.kind == .riser) && $0.center != nil && MEPPlumbing.isGas($0.title) }?.center
            let own = marked == nil ? edits.target("\(prefix)-gasRiser", in: room) : nil
            let riser = (marked ?? own).map { MEPGeometry.project($0, on: room.outline).point } ?? EngVent.corner(near: hob ?? room.label, in: room)
            let known = marked != nil || own != nil
            devices.append(EngDevice(id: "\(prefix)-gasRiser", kind: .gasRiser, roomID: room.id, level: room.level, position: riser, height: 0,
                                     purpose: "газовый стояк", movable: marked == nil, assumed: !known, moved: own != nil))
            if !known {
                assumptions.append(EngAssumption(code: "gasAssumed", message: "Газовый стояк поставлен у плиты — уточните; переносит его только газовая служба.",
                                                 layer: .gas, level: room.level, at: riser, target: "\(prefix)-gasRiser"))
            }
            let stove = hob ?? MEPGeometry.project(room.label, on: room.outline).point
            devices.append(EngDevice(id: "\(prefix)-gasStove", kind: .gasStove, roomID: room.id, level: room.level, position: stove, height: 0.85,
                                     facing: EngWalls.side(at: stove, in: room)?.inward, purpose: "плита"))
            // Опуск к крану — сбоку от плиты, со стороны стояка.
            let drop = EngWalls.along(stove, by: 0.35, in: room, avoid: []) ?? stove
            var nodes = [MEPNode(riser, z: 2.0)]
            nodes += MEPGeometry.alongWalls(from: riser, to: drop, outline: room.outline).map { MEPNode($0, z: 2.0) }
            nodes += [MEPNode(drop, z: 2.0), MEPNode(drop, z: 0.75)]
            let clean = MEPGeometry.dedupe(nodes)
            if clean.count >= 2 {
                runs.append(EngRun(id: "\(prefix)-gas", layer: .gas, roomID: room.id, level: room.level, nodes: clean, size: "Труба стальная Ø20",
                                   target: "Газовая плита", diameter: 20))
            }
        }
        return (devices, runs, assumptions)
    }
}
