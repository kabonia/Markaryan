import Foundation

// MARK: - Объект для чертежей: этажи, помещения, стены, проёмы, дом снаружи, крыша, инженерия
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).
// Источники: комната (`FloorPlan`), квартира и дом из скана или студии (`Apartment` → `ApartmentLayout` по этажам,
// `HouseStack` — отметки этажей и лестницы, `HouseAssembly.exterior` — наружный контур, проёмы фасада, крыша).
// Координаты плана — метры (x вправо, y вниз = юг); на чертеже — мм, y вверх (север вверху листа).

struct DrawingProject {
    enum Kind: String { case room, apartment, house }

    struct Room {
        let id: UUID
        /// Номер помещения: квартира — 1, 2…; дом — 101, 102… (этаж и номер, как в ГОСТ 21.501).
        var number: String
        var name: String
        var kind: RoomKind
        /// План в координатах этажа.
        var plan: FloorPlan
        var proposal: DesignProposal?
        var area: Double { plan.netFloorArea }
        var label: PlanPoint
    }

    struct Level {
        var index: Int
        var title: String
        /// Отметка чистого пола от ±0,000, м.
        var elevation: Double
        /// Высота этажа «пол — потолок» (наибольшая), м.
        var height: Double
        var rooms: [Room]
        var bodies: [WallBody]
        /// Двери, которые рисуются полотном (без повторов у соседних комнат).
        var doorIDs: Set<UUID>
        var bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double)
    }

    /// Дом снаружи: наружный контур (фасад), окна и двери фасада, карниз, крыша, цоколь, отделка.
    struct House {
        var outer: [PlanPoint]
        var inner: [PlanPoint]
        var openings: [HouseAssembly.Opening]
        var eave: Double
        var roof: HouseAssembly.Roof
        /// Направление конька, рад (вдоль длинной стороны дома).
        var axis: Double
        var plinth: Double
        var exterior: Double
        var facade: String
        var covering: String
    }

    var kind: Kind
    var name: String
    var info: DTitleInfo
    var levels: [Level]
    var stairs: [HouseStack.Stair]
    var house: House?
    /// Откуда план: скан (обмерный план есть) или нарисован.
    var scanned: Bool
    var engineering: DrawingEngineeringSource?

    var allRooms: [Room] { levels.flatMap(\.rooms) }
    var totalArea: Double { allRooms.reduce(0) { $0 + $1.area } }

    /// Помещение — жилое (для ТЭП «жилая площадь»).
    static func isLiving(_ k: RoomKind) -> Bool { [.bedroom, .kids, .living, .office].contains(k) }
    var livingArea: Double { allRooms.filter { Self.isLiving($0.kind) }.reduce(0) { $0 + $1.area } }

    // MARK: Сборка

    /// Одна комната.
    init(room plan: FloorPlan, proposal: DesignProposal?, info: DTitleInfo) {
        let placed = proposal?.placed(in: plan)
        var p = plan
        if let placed { p.proposals = [placed] }
        let kind = RoomKind.detect(plan: plan, proposal: placed)
        let body = WallBody(plan: p)
        let room = Room(id: p.id, number: "1", name: p.name, kind: kind, plan: p, proposal: placed, label: Self.labelPoint(p))
        let b = p.bounds
        levels = [Level(index: 0, title: "", elevation: 0, height: p.ceilingHeight, rooms: [room], bodies: [body],
                        doorIDs: Set(p.doors.map(\.id)), bounds: b)]
        self.kind = .room
        name = p.name
        self.info = info
        stairs = []
        house = nil
        scanned = p.source == .lidar
        engineering = DrawingAppEngineering(levels: levels)
    }

    /// Квартира или дом из комнат (`Apartment`): этажи по `level`, отметки по `HouseStack`.
    init(apartment: Apartment, house isHouse: Bool, info: DTitleInfo, settings: HouseAssemblyProgress? = nil) {
        kind = isHouse ? .house : .apartment
        name = apartment.name
        self.info = info
        let levelNumbers = apartment.levels
        let full = ApartmentLayout(apartment)
        let stack = HouseStack(rooms: full.rooms.map { room in (level: apartment.rooms.first { $0.id == room.id }?.level ?? 0, plan: room.plan) })
        let exteriorThickness = isHouse ? (settings?.options.exterior ?? HouseAssembly.Options().exterior) : WallBody.standardThickness
        var built: [Level] = []
        for (li, level) in levelNumbers.enumerated() {
            let layout = levelNumbers.count > 1 ? ApartmentLayout(apartment, level: level) : full
            let floor = stack.floor(level)
            var rooms: [Room] = []
            for (index, r) in layout.rooms.enumerated() {
                let proposal = r.plan.proposals.last
                let kind = RoomKind.detect(plan: r.plan, proposal: proposal)
                let number = isHouse ? "\(li + 1)\(String(format: "%02d", index + 1))" : "\(index + 1)"
                rooms.append(Room(id: r.id, number: number, name: r.name, kind: kind, plan: r.plan, proposal: proposal, label: r.labelPoint))
            }
            let bodies = layout.wallBodies(thickness: exteriorThickness)
            let doors = Set(layout.doors.map(\.door.id))
            let title = levelNumbers.count > 1 || isHouse ? "\(li + 1)" : ""
            built.append(Level(index: li, title: title, elevation: floor?.elevation ?? 0,
                               height: floor?.height ?? (rooms.map(\.plan.ceilingHeight).max() ?? 2.7),
                               rooms: rooms, bodies: bodies, doorIDs: doors, bounds: layout.bounds))
        }
        levels = built
        stairs = stack.stairs
        scanned = apartment.rooms.contains { $0.source == .lidar } && !isHouse
        if isHouse {
            let options = settings?.options ?? HouseAssembly.Options()
            let asm = built.flatMap { lvl in lvl.rooms.map { HouseAssembly.Room(plan: $0.plan, level: levelNumbers[lvl.index], pose: .identity) } }
            if let ext = HouseAssembly.exterior(asm, options: options) {
                let roofKind = settings?.roof ?? .gable
                let roof = ext.roof(roofKind, pitch: settings?.pitch)
                house = House(outer: ext.outer, inner: ext.inner, openings: ext.openings, eave: ext.eave, roof: roof, axis: ext.axis,
                              plinth: options.plinth, exterior: options.exterior,
                              facade: (settings?.facade ?? .plaster).title, covering: (settings?.covering ?? .metalTile).title)
            }
        }
        engineering = DrawingAppEngineering(levels: built)
    }

    /// Квартира одним этажом из готовой раскладки (`ApartmentLayout`) — как её показывает приложение.
    init(layout: ApartmentLayout, name: String, info: DTitleInfo) {
        kind = .apartment
        self.name = name
        self.info = info
        let rooms = layout.rooms.map { r -> Room in
            let proposal = r.plan.proposals.last
            return Room(id: r.id, number: "\(r.number)", name: r.name, kind: RoomKind.detect(plan: r.plan, proposal: proposal), plan: r.plan,
                        proposal: proposal, label: r.labelPoint)
        }
        let level = Level(index: 0, title: "", elevation: 0, height: rooms.map(\.plan.ceilingHeight).max() ?? 2.7, rooms: rooms,
                          bodies: layout.wallBodies(), doorIDs: Set(layout.doors.map(\.door.id)), bounds: layout.bounds)
        levels = [level]
        stairs = []
        house = nil
        scanned = layout.rooms.contains { $0.plan.source == .lidar }
        engineering = DrawingAppEngineering(levels: levels)
    }

    static func labelPoint(_ plan: FloorPlan) -> PlanPoint {
        let b = plan.bounds
        let middle = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        return plan.contains(middle) ? middle : (plan.outline.first ?? middle)
    }

    // MARK: Проёмы и марки (ГОСТ 21.501: двери — номер в кружке, окна — ОК‑1…)

    struct OpeningType: Equatable {
        var mark: String
        var isDoor: Bool
        var isWindow: Bool
        var width: Double
        var height: Double
        var sill: Double?
        var title: String
        var count: Int
        var ids: [UUID]
    }

    /// Ведомость проёмов по всему объекту: одинаковые по виду и размеру — одна марка.
    func openingTypes(_ std: DrawingStandard) -> [OpeningType] {
        var types: [OpeningType] = []
        var seen: [String: UUID] = [:]
        for level in levels {
            for room in level.rooms {
                for seg in room.plan.segments where seg.kind != .wall {
                    // Дверь между двумя комнатами есть у обеих — считаем один раз (по середине).
                    let mid = (seg.start + seg.end) * 0.5
                    let key = "\(level.index):\(Int((mid.x * 10).rounded())):\(Int((mid.y * 10).rounded()))"
                    if seen[key] != nil { continue }
                    seen[key] = seg.id
                    let isDoor = seg.kind == .door
                    let isWindow = seg.kind == .window
                    let w = (seg.length * 100).rounded() / 100
                    let h = (seg.height * 100).rounded() / 100
                    let sill = isWindow ? ((seg.elevation ?? 0.85) * 100).rounded() / 100 : nil
                    let title: String
                    title = std.openingTitle(seg)
                    if let i = types.firstIndex(where: { $0.isDoor == isDoor && $0.isWindow == isWindow && abs($0.width - w) < 0.015 && abs($0.height - h) < 0.015 && $0.title == title && $0.sill == sill }) {
                        types[i].count += 1
                        types[i].ids.append(seg.id)
                    } else {
                        types.append(OpeningType(mark: "", isDoor: isDoor, isWindow: isWindow, width: w, height: h, sill: sill, title: title, count: 1, ids: [seg.id]))
                    }
                }
            }
        }
        var windowN = 0, doorN = 0, openN = 0
        for i in types.indices {
            if types[i].isWindow { windowN += 1; types[i].mark = std.windowMark(windowN) }
            else if types[i].isDoor { doorN += 1; types[i].mark = std.doorMark(doorN) }
            else { openN += 1; types[i].mark = std.openingMark(openN) }
        }
        return types
    }
}

// MARK: - Инженерия: простой протокол‑источник
// Чертежам нужны точки (розетка, выключатель, светильник, щит, вывод воды, стояк, радиатор, решётка), трассы
// (система, сечение или диаметр, высота, уклон) и группы щита. Модель «Инженерных сетей» подключается, реализовав его.

enum DrawingSystem: String, CaseIterable {
    case power, lighting, lowVoltage, coldWater, hotWater, hotWaterReturn, sewer, heating, heatingFloor, ventilation
    var section: String {
        switch self {
        case .power, .lighting, .lowVoltage: return "EOM"
        case .coldWater, .hotWater, .hotWaterReturn, .sewer: return "VK"
        case .heating, .heatingFloor, .ventilation: return "OV"
        }
    }
    var layer: DLayer {
        switch self {
        case .power: return .powerWire
        case .lighting: return .lightingWire
        case .lowVoltage: return .lowVoltage
        case .coldWater: return .waterCold
        case .hotWater: return .waterHot
        case .hotWaterReturn: return .waterHotReturn
        case .sewer: return .sewer
        case .heating: return .heating
        case .heatingFloor: return .heatingFloor
        case .ventilation: return .ventilation
        }
    }
    /// Обозначение трубопровода ГОСТ 21.205 / кабеля.
    var code: String {
        switch self {
        case .coldWater: return "В1"
        case .hotWater: return "Т3"
        case .hotWaterReturn: return "Т4"
        case .sewer: return "К1"
        case .heating: return "Т1"
        case .heatingFloor: return "Т1.1"
        default: return ""
        }
    }
}

struct DrawingMEPPoint {
    enum Kind: String {
        case socket, doubleSocket, wetSocket, powerOutlet, dataSocket, switchOne, switchTwo, ceilingLight, downlight, wallLight
        case panel, junctionBox, waterOutlet, drainOutlet, riser, radiator, grille, valve
    }
    var kind: Kind
    var level: Int
    var at: PlanPoint
    /// Куда «смотрит» знак (от стены в помещение), единичный вектор; nil — на потолке.
    var facing: PlanPoint?
    /// Высота установки от чистого пола, м.
    var height: Double
    var label: String
    var circuit: Int?
    var system: DrawingSystem?
    /// Помещение (для схем по узлам и подписей групп по комнатам).
    var room: UUID? = nil
}

struct DrawingMEPRun {
    var system: DrawingSystem
    var level: Int
    /// Точки трассы: план и высота от пола этажа, м.
    var path: [(PlanPoint, Double)]
    /// «ВВГнг(А)-LS 3×2,5», «Ø20», «Ø110».
    var size: String
    var circuit: Int?
    var slope: Double?
    var target: String
    var room: UUID? = nil
    /// Где на трассе прибор и где стояк (коллектор): у воды прибор в конце, у ветки канализации — в начале
    /// (сток идёт от прибора), магистраль канализации заканчивается у стояка.
    enum End { case start, end, none }
    var fixtureAt: End = .end
    var riserAt: End = .start
}

struct DrawingCircuit {
    var number: Int
    var title: String
    var breaker: String
    /// «УЗО 30 мА» / «АВДТ C16 30 мА»; пусто — без УЗО.
    var rcd: String
    var cable: String
    /// Мощность, кВт (оценка), длина кабеля, м.
    var power: Double
    var length: Double
}

protocol DrawingEngineeringSource {
    func points(level: Int) -> [DrawingMEPPoint]
    func runs(level: Int) -> [DrawingMEPRun]
    func circuits() -> [DrawingCircuit]
    /// Вводная часть щита: «ВРУ/ввод 1×40 А», УЗО вводное — для однолинейной схемы.
    var inlet: String { get }
}

/// Инженерия из того, что уже есть в приложении: точки `ElectricPlanner` (по мебели и нормам) и трассы `MEPRoom`
/// (электрика от щита, вода и канализация к приборам), группы — сведены в один щит объекта.
struct DrawingAppEngineering: DrawingEngineeringSource {
    private var byLevel: [Int: ([DrawingMEPPoint], [DrawingMEPRun])] = [:]
    private var groups: [DrawingCircuit] = []
    /// Расчётная мощность с коэффициентом спроса 0,6; больше 15 кВт — трёхфазный ввод (СП 256.1325800, табл. 7.1 — ориентир).
    var inlet: String {
        let p = groups.reduce(0) { $0 + $1.power } * 0.6
        let phase = p > 15 ? "3ф 400 В" : "1ф 230 В"
        return "\(phase), Рр ≈ " + String(format: "%.1f", p).replacingOccurrences(of: ".", with: ",") + " кВт"
    }

    init(levels: [DrawingProject.Level]) {
        // Группы щита на весь объект: освещение и розетки — по этажам, мокрые зоны — с УЗО, мощные — отдельными линиями.
        var groupIndex: [String: Int] = [:]
        var groups: [DrawingCircuit] = []
        func group(_ key: String, _ title: String, breaker: String, rcd: String, cable: String) -> Int {
            if let i = groupIndex[key] { return groups[i].number }
            groups.append(DrawingCircuit(number: groups.count + 1, title: title, breaker: breaker, rcd: rcd, cable: cable, power: 0, length: 0))
            groupIndex[key] = groups.count - 1
            return groups.count
        }
        var result: [Int: ([DrawingMEPPoint], [DrawingMEPRun])] = [:]
        for level in levels {
            var points: [DrawingMEPPoint] = []
            var runs: [DrawingMEPRun] = []
            let floorTag = levels.count > 1 ? " \(level.index + 1) эт." : ""
            for room in level.rooms {
                let plan = room.plan
                let furniture = room.proposal?.furniture ?? []
                let electric = ElectricPlanner.plan(for: plan, proposal: room.proposal, room: room.kind)
                // Сведение групп комнаты в группы щита.
                var map: [Int: Int] = [:]
                for c in electric.circuits {
                    let t = c.title.lowercased()
                    let wet = room.kind == .bathroom
                    let dedicated = ["плит", "духов", "стирал", "посудом", "водонагр", "бойлер", "кондиц", "варочн", "сушил"].contains { t.contains($0) }
                    let isLight = t.contains("освещ") || t.contains("свет")
                    let key: String, title: String, breaker: String, rcd: String
                    if isLight { key = "L\(level.index)"; title = "Освещение" + floorTag; breaker = "C10"; rcd = "" }
                    else if dedicated {
                        key = "D\(room.id)\(c.number)"; title = c.title + " (" + room.name + ")"
                        // «C16 + УЗО 30 мА» у планировщика — аппарат и УЗО уже в строке.
                        let parts = c.breaker.components(separatedBy: " + ")
                        breaker = parts.first ?? c.breaker
                        rcd = parts.count > 1 ? parts[1] : "УЗО 30 мА"
                    }
                    else if wet { key = "W\(level.index)"; title = "Розетки санузлов" + floorTag; breaker = "C16"; rcd = "УЗО 10 мА" }
                    else if room.kind == .kitchen { key = "K\(room.id)"; title = "Розетки кухни (" + room.name + ")"; breaker = "C16"; rcd = "УЗО 30 мА" }
                    else { key = "S\(level.index)\(groupIndex.keys.filter { $0.hasPrefix("S\(level.index)") }.count / 1)"; title = "Розетки" + floorTag; breaker = "C16"; rcd = "УЗО 30 мА" }
                    let k = isLight || wet || dedicated || room.kind == .kitchen ? key : "S\(level.index)"
                    map[c.number] = group(k, title, breaker: breaker, rcd: rcd, cable: c.cable)
                }
                for p in electric.points {
                    let kind: DrawingMEPPoint.Kind
                    switch p.kind {
                    case .socket: kind = .socket
                    case .doubleSocket, .tvBlock: kind = .doubleSocket
                    case .wetSocket: kind = .wetSocket
                    case .powerSocket: kind = .powerOutlet
                    case .switchOne: kind = .switchOne
                    case .switchTwo: kind = .switchTwo
                    case .ceilingLight, .pendant: kind = .ceilingLight
                    case .wallLight: kind = .wallLight
                    }
                    let g = map[p.circuit]
                    points.append(DrawingMEPPoint(kind: kind, level: level.index, at: p.position, facing: p.wall == nil ? nil : p.facing,
                                                  height: p.height, label: p.purpose, circuit: g, system: p.kind.isLight || p.kind.isSwitch ? .lighting : .power, room: room.id))
                    if let g { groups[g - 1].power += p.kind == .powerSocket ? 3.5 : p.kind.isLight ? 0.012 : p.kind.isSocket ? 0.3 : 0 }
                }
                let mep = MEPRoom.plan(plan: plan, electric: electric, furniture: furniture, room: room.kind)
                for run in mep.runs {
                    let system: DrawingSystem
                    switch run.system {
                    case .power: system = .power
                    case .lighting: system = .lighting
                    case .coldWater: system = .coldWater
                    case .hotWater: system = .hotWater
                    case .sewer: system = .sewer
                    }
                    let g = run.circuit.flatMap { map[$0] }
                    if let g { groups[g - 1].length += run.length }
                    var r = DrawingMEPRun(system: system, level: level.index, path: run.nodes.map { ($0.plan, $0.z) }, size: run.size,
                                          circuit: g, slope: run.slope, target: run.target, room: room.id)
                    if run.id.hasPrefix("sewer-main") { r.fixtureAt = .none; r.riserAt = run.id.hasSuffix("-1") ? .end : .none }
                    else if run.id.hasPrefix("sewer-") { r.fixtureAt = .start; r.riserAt = .none }
                    runs.append(r)
                }
                for outlet in mep.outlets {
                    let system: DrawingSystem = outlet.system == .sewer ? .sewer : outlet.system == .hotWater ? .hotWater : .coldWater
                    points.append(DrawingMEPPoint(kind: system == .sewer ? .drainOutlet : .waterOutlet, level: level.index, at: outlet.at.plan, facing: nil,
                                                  height: outlet.at.z, label: outlet.target + " Ø\(outlet.diameter)", circuit: nil, system: system, room: room.id))
                }
                for a in mep.assumptions where a.code.lowercased().contains("riser") {
                    points.append(DrawingMEPPoint(kind: .riser, level: level.index, at: a.at.plan, facing: nil, height: 0, label: "Ст", circuit: nil, system: .sewer, room: room.id))
                }
                // Распаечная коробка у входа в помещение (куда приходят линии из щита).
                if let start = mep.runs.first(where: { $0.system == .power || $0.system == .lighting })?.nodes.first {
                    points.append(DrawingMEPPoint(kind: .junctionBox, level: level.index, at: start.plan, facing: nil, height: start.z, label: "", circuit: nil, system: .power))
                }
            }
            result[level.index] = (points, runs)
        }
        // Щит — у входной двери первого этажа (в прихожей/холле), как допущение «уточнить».
        if let first = levels.first {
            let hall = first.rooms.first { $0.kind == .hall } ?? first.rooms.first
            if let hall, let door = hall.plan.doors.first {
                let d = door.end - door.start
                let len = max(1e-6, d.length)
                let p = door.start - d * (0.35 / len)
                var pts = result[first.index]?.0 ?? []
                let inward = PlanPoint(x: -d.y / len, y: d.x / len)
                let facing = hall.plan.contains(p + inward * 0.3) ? inward : inward * -1
                pts.append(DrawingMEPPoint(kind: .panel, level: first.index, at: p, facing: facing, height: 1.7, label: "ЩК", circuit: nil, system: .power))
                result[first.index]?.0 = pts
            }
        }
        byLevel = result
        self.groups = groups
    }

    func points(level: Int) -> [DrawingMEPPoint] { byLevel[level]?.0 ?? [] }
    func runs(level: Int) -> [DrawingMEPRun] { byLevel[level]?.1 ?? [] }
    func circuits() -> [DrawingCircuit] { groups }
}

// MARK: - Знак двери на плане

/// Условное обозначение двери на плане — одно для экрана (`FloorPlanCanvas`), студии и чертежей.
/// Распашная — створка и дуга открывания (в комнату или, если выбрано, наружу); две створки — от обоих краёв.
/// Раздвижная — полотно вдоль стены со стороны комнаты и стрелка; пенал — полотно штрихом внутри стены.
/// «Дверь» без типа шире 1,9 м — портал: знака нет (её рисуют пунктиром, как проём).
enum DoorGlyph {
    enum Stroke { case leaf, heavyLeaf, swing, slide, arrow, pocket }

    struct Part {
        let points: [PlanPoint]
        let stroke: Stroke
    }

    static func parts(_ gap: WallBody.Gap) -> [Part] {
        let opening = gap.opening
        guard opening.kind == .door else { return [] }
        let span = gap.innerStart.distance(to: gap.innerEnd)
        guard span > 0.05 else { return [] }
        let spec = opening.door
        // Петли — у начала двери (как в 3D); «Створка ⇄» переносит их, у раздвижной — сторону, куда едет полотно.
        let hingeAtStart = gap.innerStart.distance(to: opening.start) <= gap.innerEnd.distance(to: opening.start)
        let a = hingeAtStart ? gap.innerStart : gap.innerEnd
        let b = hingeAtStart ? gap.innerEnd : gap.innerStart
        let along = (b - a) * (1 / span)
        let inward = gap.outward * -1
        let leaves = spec.map { $0.leaves >= 2 ? 2 : 1 } ?? (span > 1.3 ? 2 : 1)
        switch spec?.kind {
        case .sliding?:
            return sliding(a: a, b: b, along: along, inward: inward, span: span, leaves: leaves)
        case .pocket?:
            return pocket(gap, a: a, b: b, along: along, inward: inward, span: span, leaves: leaves)
        default:
            if spec == nil && span > 1.9 { return [] }
            let out = spec?.opensOut ?? false
            let direction = out ? gap.outward : inward
            let shift = out ? gap.outward * gap.thickness : PlanPoint(x: 0, y: 0)
            let heavy = spec?.kind == .entrance
            if leaves == 2 {
                return swing(hinge: a + shift, along: along, direction: direction, length: span / 2, heavy: heavy)
                    + swing(hinge: b + shift, along: along * -1, direction: direction, length: span / 2, heavy: heavy)
            }
            // Без типа створка не шире 1 м (скан мог захватить наличник); с выбранным типом — во весь проём.
            let length = spec == nil ? min(1.0, span) : span
            return swing(hinge: a + shift, along: along, direction: direction, length: length, heavy: heavy)
        }
    }

    private static func swing(hinge: PlanPoint, along: PlanPoint, direction: PlanPoint, length: Double, heavy: Bool) -> [Part] {
        let leaf = Part(points: [hinge, hinge + direction * length], stroke: heavy ? .heavyLeaf : .leaf)
        let arc = Part(points: (0...16).map { step -> PlanPoint in
            let angle = Double(step) / 16 * Double.pi / 2
            return hinge + (along * cos(angle) + direction * sin(angle)) * length
        }, stroke: .swing)
        return [leaf, arc]
    }

    private static func sliding(a: PlanPoint, b: PlanPoint, along: PlanPoint, inward: PlanPoint, span: Double, leaves: Int) -> [Part] {
        let offset = inward * 0.05, overlap = along * 0.04, arrowLine = inward * 0.16
        if leaves == 2 {
            let mid = a + along * (span / 2)
            let reach = min(0.3, span * 0.2)
            return [Part(points: [a - overlap + offset, mid - along * 0.01 + offset], stroke: .slide),
                    Part(points: [mid + along * 0.01 + offset, b + overlap + offset], stroke: .slide)]
                + arrow(from: mid - along * 0.04 + arrowLine, to: mid - along * (0.04 + reach) + arrowLine, side: inward)
                + arrow(from: mid + along * 0.04 + arrowLine, to: mid + along * (0.04 + reach) + arrowLine, side: inward)
        }
        let mid = a + along * (span / 2)
        return [Part(points: [a - overlap + offset, b + overlap + offset], stroke: .slide)]
            + arrow(from: mid + along * 0.15 + arrowLine, to: mid - along * min(0.35, span * 0.3) + arrowLine, side: inward)
    }

    private static func pocket(_ gap: WallBody.Gap, a: PlanPoint, b: PlanPoint, along: PlanPoint, inward: PlanPoint, span: Double, leaves: Int) -> [Part] {
        let middle = gap.outward * (gap.thickness / 2), arrowLine = inward * 0.16
        let mid = a + along * (span / 2)
        if leaves == 2 {
            let half = span / 2
            return [Part(points: [a + middle + along * 0.03, a + middle - along * half], stroke: .pocket),
                    Part(points: [b + middle - along * 0.03, b + middle + along * half], stroke: .pocket)]
                + arrow(from: mid + arrowLine, to: mid - along * min(0.3, half * 0.6) + arrowLine, side: inward)
                + arrow(from: mid + arrowLine, to: mid + along * min(0.3, half * 0.6) + arrowLine, side: inward)
        }
        return [Part(points: [a + middle + along * 0.03, a + middle - along * span], stroke: .pocket)]
            + arrow(from: mid + along * 0.15 + arrowLine, to: mid - along * min(0.35, span * 0.3) + arrowLine, side: inward)
    }

    /// Стрелка: черта и два «уса» у конца.
    private static func arrow(from start: PlanPoint, to end: PlanPoint, side: PlanPoint) -> [Part] {
        let length = start.distance(to: end)
        guard length > 0.02 else { return [] }
        let back = (start - end) * (min(0.08, length * 0.4) / length)
        let wing = side * 0.045
        return [Part(points: [start, end], stroke: .arrow),
                Part(points: [end + back + wing, end, end + back - wing], stroke: .arrow)]
    }
}
