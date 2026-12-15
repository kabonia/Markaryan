import Foundation

// MARK: - Инженерные сети для чертежей
// Простой вид модели для листов ЭОМ, ВК, ОВ (сессия «Чертежи как у архитектора», протокол `DrawingEngineeringSource`):
// точки, трассы, группы щита и ввод. Типы свои, а поля и значения (`rawValue`) — те же, что у `DrawingMEPPoint`,
// `DrawingMEPRun`, `DrawingCircuit` и `DrawingSystem`, плюс подробности, которых там нет (вид точки модели, диаметр,
// сечение, длина, «в стяжке», полюса, УЗО). Связка при слиянии — обёртка «поле в поле»:
//
//     struct DrawingPlanEngineering: DrawingEngineeringSource {
//         let plan: EngineeringPlan
//         func points(level: Int) -> [DrawingMEPPoint] { plan.sheetPoints(level: level).map { … } }
//         func runs(level: Int) -> [DrawingMEPRun] { plan.sheetRuns(level: level).map { … } }
//         func circuits() -> [DrawingCircuit] { plan.sheetCircuits().map { … } }
//         var inlet: String { plan.sheetInlet }
//     }

/// Система трассы или точки — как `DrawingSystem`, плюс газ.
enum EngSheetSystem: String, CaseIterable {
    case power, lighting, lowVoltage, coldWater, hotWater, hotWaterReturn, sewer, heating, heatingFloor, ventilation, gas

    init(_ layer: EngLayer) {
        switch layer {
        case .power: self = .power
        case .lighting: self = .lighting
        case .lowVoltage: self = .lowVoltage
        case .coldWater: self = .coldWater
        case .hotWater: self = .hotWater
        case .sewer: self = .sewer
        case .heating: self = .heating
        case .ventilation: self = .ventilation
        case .gas: self = .gas
        }
    }

    /// Обозначение трубопровода (ГОСТ 21.205): В1, Т3, Т4, К1, Т1, Т1.1, Г; кабели и воздуховоды — пусто.
    var code: String {
        switch self {
        case .coldWater: return "В1"
        case .hotWater: return "Т3"
        case .hotWaterReturn: return "Т4"
        case .sewer: return "К1"
        case .heating: return "Т1"
        case .heatingFloor: return "Т1.1"
        case .gas: return "Г"
        case .power, .lighting, .lowVoltage, .ventilation: return ""
        }
    }
}

/// Вид точки — как `DrawingMEPPoint.Kind`.
enum EngSheetPointKind: String, CaseIterable {
    case socket, doubleSocket, wetSocket, powerOutlet, dataSocket, switchOne, switchTwo, ceilingLight, downlight, wallLight
    case panel, junctionBox, waterOutlet, drainOutlet, riser, radiator, grille, valve

    /// Точка модели в знак листа; nil — точки на листе нет (тёплый пол — площадь, а не точка).
    init?(_ kind: EngDevice.Kind) {
        switch kind {
        case .socket, .acSocket: self = .socket
        case .doubleSocket, .tvBlock: self = .doubleSocket
        case .wetSocket: self = .wetSocket
        case .powerSocket: self = .powerOutlet
        case .rj45, .tvOutlet, .intercom, .alarmSensor, .doorContact: self = .dataSocket
        case .switchOne, .thermostat: self = .switchOne
        case .switchTwo: self = .switchTwo
        case .ceilingLight, .pendant: self = .ceilingLight
        case .wallLight: self = .wallLight
        case .panel, .lowPanel: self = .panel
        case .cableRiser: self = .junctionBox
        case .coldOutlet, .hotOutlet: self = .waterOutlet
        case .drainOutlet: self = .drainOutlet
        case .sewerRiser, .waterRiser, .heatingRiser, .gasRiser: self = .riser
        case .radiator, .towelRail: self = .radiator
        case .exhaust, .hood, .supplyValve, .fan: self = .grille
        case .collector, .heatingCollector, .boiler, .gasStove: self = .valve
        case .floorHeating: return nil
        }
    }
}

/// Точка на листе.
struct EngSheetPoint {
    var kind: EngSheetPointKind
    var level: Int
    var at: PlanPoint
    /// Куда «смотрит» знак (от стены в помещение), единичный вектор; nil — на потолке или в полу.
    var facing: PlanPoint?
    /// Высота установки от чистого пола, м.
    var height: Double
    /// Подпись: назначение или обозначение («у дивана», «ЩК», «Ст К1‑1», «1,2 кВт», «L=60 м³/ч»).
    var label: String
    /// Номер группы щита.
    var circuit: Int?
    var system: EngSheetSystem?
    /// Подробности модели: вид точки (свои знаки — терморегулятор, котёл, датчики), id, комната, допущение.
    var detail: EngDevice.Kind
    var id: String
    var roomID: UUID?
    var assumed: Bool
}

/// Трасса на листе.
struct EngSheetRun {
    var system: EngSheetSystem
    var level: Int
    /// Точки трассы: план и высота от пола этажа, м.
    var path: [(PlanPoint, Double)]
    /// «ВВГнг(А)‑LS 3×2,5», «Ø20», «Ø110», «PEX 16×2,0».
    var size: String
    var circuit: Int?
    /// Уклон по ходу стока, доли.
    var slope: Double?
    var target: String
    /// Диаметр трубы, мм; сечение жилы, мм² (кабель группы); длина, м; в стяжке пола; подача и обратка парой.
    var diameter: Int?
    var section: Double?
    var length: Double
    var inFloor: Bool
    var paired: Bool
    var id: String
}

/// Группа щита на листе однолинейной схемы.
struct EngSheetCircuit {
    var number: Int
    /// «Кухня — розетки», «C2 — розетки» (по‑русски; части — ниже, для подписи на языке листа).
    var title: String
    /// «C16», «20 A»; у двухполюсного — «… 2P».
    var breaker: String
    /// «УЗО 1: 40 А, 30 мА, тип A», «АВДТ C16 30 мА», «GFCI»; пусто — без защиты от утечки.
    var rcd: String
    var cable: String
    /// Мощность, кВт (оценка), длина кабеля, м.
    var power: Double
    var length: Double
    // Подробности.
    var label: String
    var place: String?
    var floor: Int?
    var part: Int?
    var section: Double
    var phase: Int
    var poles: Int
    var voltage: Double
    /// Номер группового УЗО; ток утечки дифавтомата или GFCI, мА; AFCI (США).
    var rcdNumber: Int?
    var leakage: Int?
    var afci: Bool
}

extension EngineeringPlan {
    /// Точки этажа для листа: обозначения стояков нумеруются по системе («Ст К1‑1», «Ст В1‑1»…).
    func sheetPoints(level: Int) -> [EngSheetPoint] {
        var counters: [String: Int] = [:]
        var out: [EngSheetPoint] = []
        for device in devices(level: level) {
            guard let kind = EngSheetPointKind(device.kind) else { continue }
            var label = device.purpose
            switch device.kind {
            case .sewerRiser, .waterRiser, .heatingRiser, .gasRiser:
                let mark: String
                switch device.kind {
                case .sewerRiser: mark = "К1"
                case .waterRiser: mark = device.detail == "ГВС" ? "Т3" : "В1"
                case .heatingRiser: mark = "Т1"
                default: mark = "Г"
                }
                counters[mark, default: 0] += 1
                label = "Ст \(mark)‑\(counters[mark] ?? 1)"
            case .panel: label = "ЩК"
            case .lowPanel: label = "ЩС"
            case .radiator: label = device.value.map { EngRules.decimal(($0 / 100).rounded() / 10) + " кВт" } ?? label
            case .exhaust, .supplyValve: label = device.value.map { "L=\(Int($0.rounded())) м³/ч" } ?? label
            default: break
            }
            out.append(EngSheetPoint(kind: kind, level: level, at: device.position, facing: device.onCeiling ? nil : device.facing, height: device.height,
                                     label: label, circuit: device.circuit, system: EngSheetSystem(device.layer), detail: device.kind, id: device.id,
                                     roomID: device.roomID, assumed: device.assumed))
        }
        return out
    }

    /// Трассы этажа для листа.
    func sheetRuns(level: Int) -> [EngSheetRun] {
        runs(level: level).map { run in
            EngSheetRun(system: EngSheetSystem(run.layer), level: level, path: run.nodes.map { ($0.plan, $0.z) }, size: run.size,
                        circuit: run.circuit, slope: run.slope, target: run.target, diameter: run.diameter,
                        section: circuit(run.circuit)?.section, length: run.length, inFloor: run.inFloor, paired: run.paired, id: run.id)
        }
    }

    /// Группы щита для однолинейной схемы: аппарат, защита от утечки, кабель, мощность и длина по трассам.
    func sheetCircuits() -> [EngSheetCircuit] {
        guard let panel else { return [] }
        var lengths: [Int: Double] = [:]
        for run in runs where run.layer.isElectric {
            if let number = run.circuit { lengths[number, default: 0] += run.length }
        }
        return panel.circuits.map { circuit in
            var rcd = ""
            var rcdNumber: Int?
            var leakage: Int?
            switch circuit.protection {
            case .breaker: break
            case .rcd(let number):
                rcdNumber = number
                if let device = panel.rcds.first(where: { $0.number == number }) {
                    leakage = device.leakage
                    rcd = "УЗО \(number): \(device.rating) А, \(device.leakage) мА, тип \(device.type)"
                }
            case .differential(let mA):
                leakage = mA
                rcd = circuit.gfci ? "GFCI" : "АВДТ \(circuit.breakerTitle) \(mA) мА"
            }
            if circuit.afci { rcd = rcd.isEmpty ? "AFCI" : "AFCI/" + rcd }
            return EngSheetCircuit(number: circuit.number, title: circuit.title, breaker: circuit.breakerTitle + (circuit.poles == 2 ? " 2P" : ""),
                                   rcd: rcd, cable: circuit.cable, power: circuit.power, length: lengths[circuit.number] ?? 0,
                                   label: circuit.label, place: circuit.place, floor: circuit.floor, part: circuit.part, section: circuit.section,
                                   phase: circuit.phase, poles: circuit.poles, voltage: circuit.voltage, rcdNumber: rcdNumber, leakage: leakage,
                                   afci: circuit.afci)
        }
    }

    /// Ввод для однолинейной схемы: «1ф 230 В, Р = 10 кВт, вводной 2P C50, реле напряжения».
    var sheetInlet: String {
        guard let panel else { return "" }
        let supply: String
        switch (standard, panel.phases) {
        case (.us, _): supply = "120/240 В"
        case (_, 3): supply = "3ф 400 В"
        default: supply = "1ф 230 В"
        }
        var parts = [supply, "Р = " + EngRules.decimal(panel.allowedPower) + " кВт", "вводной " + panel.mainTitle]
        if panel.voltageRelay { parts.append("реле напряжения") }
        return parts.joined(separator: ", ")
    }
}
