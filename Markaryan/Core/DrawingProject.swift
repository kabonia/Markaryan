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
        /// Вид отделки и покрытия (для цвета и рисунка на фасадах).
        var facadeKind: HouseAssembly.FacadeMaterial = .plaster
        var coveringKind: HouseAssembly.RoofCovering = .metalTile
    }

    var kind: Kind
    var name: String
    var info: DTitleInfo
    var levels: [Level]
    var stairs: [HouseStack.Stair]
    var house: House?
    /// Откуда план: скан (обмерный план есть) или нарисован.
    var scanned: Bool
    /// Инженерные сети для листов; nil — посчитать по `engineeringInput` под стандарт листов (`DrawingSet`).
    var engineering: DrawingEngineeringSource?
    /// Как считать инженерные сети: комнаты, правки и настройки экрана «Инженерные сети».
    var engineeringInput: DrawingEngineeringInput?

    var allRooms: [Room] { levels.flatMap(\.rooms) }
    var totalArea: Double { allRooms.reduce(0) { $0 + $1.area } }

    /// Помещение — жилое (для ТЭП «жилая площадь»).
    static func isLiving(_ k: RoomKind) -> Bool { [.bedroom, .kids, .living, .office].contains(k) }
    var livingArea: Double { allRooms.filter { Self.isLiving($0.kind) }.reduce(0) { $0 + $1.area } }

    // MARK: Сборка

    /// Одна комната. `engineering` — комнаты объекта, правки и настройки экрана «Инженерные сети»; nil — по самой комнате.
    init(room plan: FloorPlan, proposal: DesignProposal?, info: DTitleInfo, engineering input: DrawingEngineeringInput? = nil) {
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
        engineering = nil
        // Модель берёт последнюю концепцию комнаты — та, что на чертеже, становится последней.
        var own = plan
        if let original = proposal {
            own.proposals.removeAll { $0.id == original.id }
            own.proposals.append(original)
        }
        engineeringInput = input ?? DrawingEngineeringInput(plans: [own], kind: nil)
    }

    /// Квартира или дом из комнат (`Apartment`): этажи по `level`, отметки по `HouseStack`.
    init(apartment: Apartment, house isHouse: Bool, info: DTitleInfo, settings: HouseAssemblyProgress? = nil, engineering input: DrawingEngineeringInput? = nil) {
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
                let proposal = r.plan.chosenProposal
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
                              facade: (settings?.facade ?? .plaster).title, covering: (settings?.covering ?? .metalTile).title,
                              facadeKind: settings?.facade ?? .plaster, coveringKind: settings?.covering ?? .metalTile)
            }
        }
        engineering = nil
        engineeringInput = input ?? DrawingEngineeringInput(plans: apartment.rooms.map { room in
            var plan = room
            if plan.apartmentID == nil { plan.apartmentID = apartment.id }
            return plan
        }, kind: isHouse ? .house : .apartment)
    }

    /// Квартира одним этажом из готовой раскладки (`ApartmentLayout`) — как её показывает приложение.
    init(layout: ApartmentLayout, name: String, info: DTitleInfo, engineering input: DrawingEngineeringInput? = nil) {
        kind = .apartment
        self.name = name
        self.info = info
        let rooms = layout.rooms.map { r -> Room in
            let proposal = r.plan.chosenProposal
            return Room(id: r.id, number: "\(r.number)", name: r.name, kind: RoomKind.detect(plan: r.plan, proposal: proposal), plan: r.plan,
                        proposal: proposal, label: r.labelPoint)
        }
        let level = Level(index: 0, title: "", elevation: 0, height: rooms.map(\.plan.ceilingHeight).max() ?? 2.7, rooms: rooms,
                          bodies: layout.wallBodies(), doorIDs: Set(layout.doors.map(\.door.id)), bounds: layout.bounds)
        levels = [level]
        stairs = []
        house = nil
        scanned = layout.rooms.contains { $0.plan.source == .lidar }
        engineering = nil
        let group = UUID()
        engineeringInput = input ?? DrawingEngineeringInput(plans: layout.rooms.map { room in
            var plan = room.plan
            if plan.apartmentID == nil { plan.apartmentID = group }
            return plan
        }, kind: .apartment)
    }

    static func labelPoint(_ plan: FloorPlan) -> PlanPoint {
        let b = plan.bounds
        let middle = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        return plan.contains(middle) ? middle : EngLayout.labelPoint(plan)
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

// MARK: - Инженерия на листах: точки, трассы, щит
// Чертежам нужны точки (розетка, выключатель, светильник, щит, вывод воды, стояк, радиатор, решётка), трассы
// (система, сечение или диаметр, высота, уклон), группы щита, УЗО, спецификация, нормы и допущения. Источник один —
// модель «Инженерных сетей» (`Engineering.plan`, обёртка `DrawingPlanEngineering` в DrawingEngineering.swift).

enum DrawingSystem: String, CaseIterable {
    case power, lighting, lowVoltage, coldWater, hotWater, hotWaterReturn, sewer, heating, heatingReturn, heatingFloor, ventilation
    var section: String {
        switch self {
        case .power, .lighting, .lowVoltage: return "EOM"
        case .coldWater, .hotWater, .hotWaterReturn, .sewer: return "VK"
        case .heating, .heatingReturn, .heatingFloor, .ventilation: return "OV"
        }
    }
    var layer: DLayer {
        switch self {
        case .power: return .powerWire
        case .lighting: return .lightingWire
        case .lowVoltage: return .lowVoltageWire
        case .coldWater: return .waterCold
        case .hotWater: return .waterHot
        case .hotWaterReturn: return .waterHotReturn
        case .sewer: return .sewer
        case .heating: return .heating
        case .heatingReturn: return .heatingReturn
        case .heatingFloor: return .heatingFloor
        case .ventilation: return .ventilation
        }
    }
    /// Обозначение трубопровода ГОСТ 21.205: В1, Т3, Т4, К1, Т1 (подача), Т2 (обратка), Т1.1; кабели и воздуховоды — пусто.
    var code: String {
        switch self {
        case .coldWater: return "В1"
        case .hotWater: return "Т3"
        case .hotWaterReturn: return "Т4"
        case .sewer: return "К1"
        case .heating: return "Т1"
        case .heatingReturn: return "Т2"
        case .heatingFloor: return "Т1.1"
        default: return ""
        }
    }
}

struct DrawingMEPPoint {
    enum Kind: String, CaseIterable {
        // Силовая сеть и освещение
        case socket, doubleSocket, wetSocket, powerOutlet, switchOne, switchTwo, thermostat, heatingMat
        case ceilingLight, downlight, wallLight, fan, panel, junctionBox, cableRiser
        // Слаботочные сети
        case lowPanel, dataSocket, tvOutlet, intercom, motionSensor, doorContact
        // Водопровод и канализация
        case waterOutlet, drainOutlet, riser, valve, collector
        // Отопление и вентиляция
        case radiator, towelRail, heatingRiser, heatingCollector, boiler, grille, hood, supplyValve
    }
    var kind: Kind
    var level: Int
    var at: PlanPoint
    /// Куда «смотрит» знак (от стены в помещение), единичный вектор; nil — на потолке.
    var facing: PlanPoint?
    /// Высота установки от чистого пола, м.
    var height: Double
    /// Подпись: назначение или обозначение («у дивана», «ЩК», «Ст К1‑1», «1,2 кВт», «L=60 м³/ч»).
    var label: String
    var circuit: Int?
    var system: DrawingSystem?
    /// Помещение (для схем по узлам и подписей групп по комнатам).
    var room: UUID? = nil
    /// Пояснение модели без перевода: «Ø50», «7 секций», «≈ 3,2 м² · 480 Вт».
    var detail: String = ""
    /// Мощность, Вт (радиатор, тёплый пол) или расход, м³/ч (вытяжка, приток).
    var value: Double? = nil
    /// Место принято условно — уточнить по месту.
    var assumed = false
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
    /// Подача и обратка рядом (Т1 и Т2 лучевой разводки) — на плане две линии.
    var paired = false
    /// Труба в стяжке пола.
    var inFloor = false
}

struct DrawingCircuit {
    var number: Int
    /// «Кухня — розетки» (по‑русски, как в модели); на листе — из частей ниже, на языке листа.
    var title: String
    var breaker: String
    /// «УЗО 1: 40 А, 30 мА, тип A» / «АВДТ C16 30 мА» / «GFCI»; пусто — без защиты от утечки.
    var rcd: String
    var cable: String
    /// Мощность, кВт (оценка), длина кабеля, м.
    var power: Double
    var length: Double
    /// Что питает (ключ каталога строк), помещение, этаж, часть большой группы.
    var label: String = ""
    var place: String? = nil
    var floor: Int? = nil
    var part: Int? = nil
    /// Коэффициент мощности — как в расчёте группы.
    var powerFactor: Double = 0.95
    /// Фаза L1–L3 (1 — однофазный ввод), полюса, напряжение, В.
    var phase = 1
    var poles = 1
    var voltage = 230.0
    /// Номер группового УЗО; ток утечки дифавтомата (или УЗО), мА; AFCI/GFCI (США).
    var rcdNumber: Int? = nil
    var leakage: Int? = nil
    var afci = false
    var gfci = false
    /// Освещение (на плане сети освещения) или силовая.
    var lighting = false
}

/// Групповое УЗО щита: номинал, ток утечки, тип, группы за ним.
struct DrawingRCD {
    var number: Int
    var rating: Int
    var leakage: Int
    var type: String
    var circuits: [Int]
    var phase = 1
}

/// Щит: ввод, вводной аппарат, реле напряжения, корпус.
struct DrawingPanel {
    var phases: Int
    /// Разрешённая мощность, кВт, и принята ли она типовой (нет ТУ).
    var allowedPower: Double
    var powerAssumed: Bool
    /// «2P C50».
    var main: String
    var voltageRelay: Bool
    /// Корпус: модулей DIN (мест щита США), занято, запас.
    var enclosure: Int
    var modules: Int
    /// Щит поставлен условно (у входной двери).
    var assumed: Bool
    /// США: щит на «места» по полюсам, а не на модули DIN.
    var spaces = false
}

/// Строка спецификации модели: раздел («EOM», «VK», «OV»), группа, наименование, марка, ед., кол., примечание.
struct DrawingSpecLine {
    var section: String
    /// Часть раздела: «Электрика», «Слаботочные сети» (ключ каталога строк).
    var part: String = ""
    var group: String
    var name: String
    var variant: String
    var unit: String
    var quantity: Double
    var note: String
}

/// Правило, по которому построена схема: документ и пункт, требование, норма или рекомендация.
struct DrawingNormLine {
    var source: String
    var rule: String
    var recommendation: Bool
}

protocol DrawingEngineeringSource {
    func points(level: Int) -> [DrawingMEPPoint]
    func runs(level: Int) -> [DrawingMEPRun]
    func circuits() -> [DrawingCircuit]
    /// Ввод для однолинейной схемы: «1ф 230 В, Р = 10 кВт, вводной 2P C50, реле напряжения».
    var inlet: String { get }
    func rcds() -> [DrawingRCD]
    var panel: DrawingPanel? { get }
    /// Спецификация раздела ("EOM", "VK", "OV").
    func spec(_ section: String) -> [DrawingSpecLine]
    /// Нормы раздела, по которым построена и проверена схема.
    func norms(_ section: String) -> [DrawingNormLine]
    /// Допущения («щит у входной двери — уточните») и замечания проверки по нормам — тексты модели (ключи каталога).
    func assumptions(_ section: String) -> [String]
    func issues(_ section: String) -> [String]
    /// Набор норм: «Россия — ПУЭ, СП, ГОСТ Р» (ключ каталога строк).
    var normsTitle: String { get }
    /// Сокращённо: «ПУЭ», «NEC», «IEC».
    var normsShort: String { get }
}

extension DrawingEngineeringSource {
    func rcds() -> [DrawingRCD] { [] }
    var panel: DrawingPanel? { nil }
    func spec(_ section: String) -> [DrawingSpecLine] { [] }
    func norms(_ section: String) -> [DrawingNormLine] { [] }
    func assumptions(_ section: String) -> [String] { [] }
    func issues(_ section: String) -> [String] { [] }
    var normsTitle: String { "" }
    var normsShort: String { "" }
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
