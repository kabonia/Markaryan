import Foundation

// MARK: - «Инженерные сети» объекта: вся квартира или дом сразу — силовая сеть и свет, слаботочка, ХВС и ГВС,
// канализация, отопление, вентиляция, газ. Схема‑ориентир по нормам РФ: у каждого правила — документ и пункт,
// а где пункт не подтверждён по тексту нормы — правило помечено «рекомендация», а не «норма».
// Только Foundation: план считается в фоне (`Engineering.plan`), правила проверяются тестами на Linux
// (Tests/Engineering). Вода и канализация комнаты — прежний `MEPPlumbing` (он же в слое студии и «Стене под плиткой»).
// Координаты — метры плана объекта (как «Квартира целиком»: комнаты скана на своих местах, остальные — в ряд), z —
// высота от чистого пола своего этажа.

/// Слой плана инженерных сетей: чипы экрана, слои DXF, листы PDF.
enum EngLayer: String, CaseIterable, Codable, Hashable, Identifiable {
    case power, lighting, lowVoltage, coldWater, hotWater, sewer, heating, ventilation, gas

    var id: String { rawValue }

    /// Полное название обычными словами (ключ каталога строк).
    var title: String {
        switch self {
        case .power: return "Розетки и силовые линии"
        case .lighting: return "Освещение"
        case .lowVoltage: return "Интернет, ТВ и домофон"
        case .coldWater: return "Холодная вода"
        case .hotWater: return "Горячая вода"
        case .sewer: return "Канализация"
        case .heating: return "Отопление"
        case .ventilation: return "Вентиляция"
        case .gas: return "Газ"
        }
    }

    /// Подпись кнопки (ключ каталога строк): слова, которыми говорит хозяин, — без «ХВС», «ГВС» и «слаботочки».
    var chip: String {
        switch self {
        case .power: return "Розетки"
        case .lighting: return "Свет"
        case .lowVoltage: return "Интернет и ТВ"
        case .coldWater: return "Холодная вода"
        case .hotWater: return "Горячая вода"
        case .sewer: return "Слив"
        case .heating: return "Отопление"
        case .ventilation: return "Вентиляция"
        case .gas: return "Газ"
        }
    }

    /// Строка списка: название первым, обозначение с чертежей — вторым («Горячая вода · Т3»). Обозначения российские:
    /// в схемах по нормам других стран их нет.
    func label(_ standard: EngStandard) -> String {
        standard == .ru ? ScreenText.tr(title) + " · " + mark : ScreenText.tr(title)
    }

    /// Обозначение сети на чертежах: В1, Т3, К1 — ГОСТ 21.601; Т1/Т2 — подача и обратка отопления; ЭМ/ЭО — силовая
    /// сеть и освещение; СС — сети связи; Г — газопровод.
    var mark: String {
        switch self {
        case .power: return "ЭМ"
        case .lighting: return "ЭО"
        case .lowVoltage: return "СС"
        case .coldWater: return "В1"
        case .hotWater: return "Т3"
        case .sewer: return "К1"
        case .heating: return "Т1/Т2"
        case .ventilation: return "В"
        case .gas: return "Г"
        }
    }

    var section: EngSection {
        switch self {
        case .power, .lighting: return .electric
        case .lowVoltage: return .lowVoltage
        case .coldWater, .hotWater, .sewer: return .plumbing
        case .heating, .ventilation: return .hvac
        case .gas: return .gas
        }
    }

    var symbol: String {
        switch self {
        case .power: return "bolt.fill"
        case .lighting: return "lightbulb.fill"
        case .lowVoltage: return "wifi"
        case .coldWater: return "drop.fill"
        case .hotWater: return "drop.fill"
        case .sewer: return "arrow.down.right.circle.fill"
        case .heating: return "thermometer.medium"
        case .ventilation: return "wind"
        case .gas: return "flame.fill"
        }
    }

    /// Слой DXF: латиница с кодом раздела (EL — ЭЛ, SS — СС, VK — ВК, OV — ОВ, GS — ГС) — читается любым CAD.
    var dxfLayer: String {
        switch self {
        case .power: return "EL-POWER"
        case .lighting: return "EL-LIGHT"
        case .lowVoltage: return "SS-LOWVOLT"
        case .coldWater: return "VK-V1"
        case .hotWater: return "VK-T3"
        case .sewer: return "VK-K1"
        case .heating: return "OV-HEAT"
        case .ventilation: return "OV-VENT"
        case .gas: return "GS-GAS"
        }
    }

    /// Цвет слоя DXF (индекс AutoCAD).
    var dxfColor: Int {
        switch self {
        case .power: return 1
        case .lighting: return 2
        case .lowVoltage: return 6
        case .coldWater: return 5
        case .hotWater: return 30
        case .sewer: return 8
        case .heating: return 10
        case .ventilation: return 4
        case .gas: return 40
        }
    }

    /// Электрика: кабель, по нему — щит, группы и автоматы.
    var isElectric: Bool { self == .power || self == .lighting }
    /// Трубы воды, канализации, отопления и газа (для отступов кабеля).
    var isPipe: Bool { [.coldWater, .hotWater, .sewer, .heating, .gas].contains(self) }
}

/// Раздел проекта (лист PDF, группа слоёв).
enum EngSection: String, CaseIterable, Hashable {
    case electric, lowVoltage, plumbing, hvac, gas

    /// Название раздела на листах чертежей (ключ каталога строк); на экранах — `name`.
    var title: String {
        switch self {
        case .electric: return "Электрика"
        case .lowVoltage: return "Слаботочные сети"
        case .plumbing: return "Водопровод и канализация"
        case .hvac: return "Отопление и вентиляция"
        case .gas: return "Газоснабжение"
        }
    }

    /// Марка раздела: ЭЛ, СС, ВК, ОВ, ГС.
    var code: String {
        switch self {
        case .electric: return "ЭЛ"
        case .lowVoltage: return "СС"
        case .plumbing: return "ВК"
        case .hvac: return "ОВ"
        case .gas: return "ГС"
        }
    }

    /// Название для экранов обычными словами (ключ каталога строк); `title` — для листов чертежей, его не меняем.
    var name: String {
        switch self {
        case .electric: return "Электрика"
        case .lowVoltage: return "Интернет, ТВ и домофон"
        case .plumbing: return "Вода и канализация"
        case .hvac: return "Отопление и вентиляция"
        case .gas: return "Газ"
        }
    }

    /// Заголовок списка: «Электрика · ЭЛ»; по нормам других стран — без российской марки.
    func label(_ standard: EngStandard) -> String {
        standard == .ru ? ScreenText.tr(name) + " · " + code : ScreenText.tr(name)
    }

    var layers: [EngLayer] { EngLayer.allCases.filter { $0.section == self } }
}

// MARK: - Нормы

/// Правило и его источник. `clause` — только подтверждённый пункт; нет — ссылка на документ целиком.
/// `recommendation` — практика или укрупнённый расчёт: так показываем честно, а не «по норме».
struct EngNorm: Hashable {
    enum Status: String, Hashable { case norm, recommendation }

    let id: String
    /// «ПУЭ‑7», «СП 30.13330.2020», «Практика монтажа».
    let document: String
    /// «п. 2.1.57»; nil — пункт не указываем.
    let clause: String?
    let status: Status
    /// Что требует правило (ключ каталога строк).
    let rule: String

    /// «ПУЭ‑7, п. 2.1.57» или «ГОСТ Р 50571.7.701».
    var source: String { clause.map { document + ", " + $0 } ?? document }
}

/// Правила, на которые опирается схема. Пункты сверены с текстом норм; где пункт не подтверждён — без пункта
/// или «рекомендация».
enum EngNorms {
    // Электрика
    static let pipeParallel = EngNorm(id: "pue-2.1.57", document: "ПУЭ‑7", clause: "п. 2.1.57", status: .norm,
                                      rule: "Кабель вдоль трубы — не ближе 100 мм, вдоль газопровода — не ближе 400 мм.")
    static let pipeCrossing = EngNorm(id: "pue-2.1.56", document: "ПУЭ‑7", clause: "п. 2.1.56", status: .norm,
                                      rule: "Кабель пересекает трубу не ближе 50 мм, газопровод — 100 мм; ближе 250 мм — защита кабеля на 250 мм в обе стороны.")
    static let gasDevices = EngNorm(id: "pue-7.1.50", document: "ПУЭ‑7", clause: "п. 7.1.50", status: .norm,
                                    rule: "Розетки, выключатели и другие элементы электроустановки — не ближе 0,5 м к газопроводу.")
    static let socketRCD = EngNorm(id: "pue-7.1.79", document: "ПУЭ‑7", clause: "п. 7.1.79", status: .norm,
                                   rule: "Розеточные группы — через УЗО с током срабатывания не более 30 мА.")
    static let bathZones = EngNorm(id: "gost-701-zones", document: "ГОСТ Р 50571.7.701", clause: nil, status: .norm,
                                   rule: "Зона 0 — внутри ванны или поддона, зона 1 — над ними до 2,25 м, зона 2 — ещё 0,6 м вокруг. Розетки и выключатели — только вне зон 0–2.")
    static let bathIP = EngNorm(id: "gost-701-ip", document: "ГОСТ Р 50571.7.701", clause: nil, status: .norm,
                                rule: "Оборудование в зонах 1 и 2 — не ниже IPX4, в зоне 0 — IPX7.")
    static let bathRCD = EngNorm(id: "gost-701-rcd", document: "ГОСТ Р 50571.7.701", clause: nil, status: .norm,
                                 rule: "Все цепи ванной комнаты — через УЗО с током срабатывания не более 30 мА.")
    static let breakerCable = EngNorm(id: "pue-1.3", document: "ПУЭ‑7, гл. 1.3; ГОСТ Р 50571.4.43", clause: nil, status: .norm,
                                      rule: "Автомат защищает кабель: его номинал не больше длительно допустимого тока кабеля.")
    static let cableSizes = EngNorm(id: "practice-sections", document: "Практика монтажа", clause: nil, status: .recommendation,
                                    rule: "Медь: свет — 3×1,5 мм² и автомат 10 А, розетки — 3×2,5 мм² и 16 А, варочная панель — 3×6 мм² и 32 А.")
    static let wiringZones = EngNorm(id: "practice-zones", document: "Практика монтажа", clause: nil, status: .recommendation,
                                     rule: "Скрытые трассы — только вертикально и горизонтально: горизонтальные — в полосе 150 мм под потолком, вертикальные — не ближе 100 мм к углам и проёмам.")
    static let dedicatedLines = EngNorm(id: "practice-dedicated", document: "Практика монтажа", clause: nil, status: .recommendation,
                                        rule: "Варочная панель, духовой шкаф, посудомоечная и стиральная машины, водонагреватель, кондиционер, тёплый пол — каждый на своей линии.")
    static let wetAppliances = EngNorm(id: "practice-wet-rcd", document: "Практика монтажа; ПУЭ‑7, п. 7.1.79", clause: nil, status: .recommendation,
                                       rule: "Стиральная и посудомоечная машины, водонагреватель — через дифавтомат 30 мА на своей линии.")
    static let panelPlace = EngNorm(id: "practice-panel", document: "Практика монтажа", clause: nil, status: .recommendation,
                                    rule: "Квартирный щит — у входа, на высоте 1,4–1,7 м, со свободным доступом; запас 20 % места на будущие группы.")
    static let lowVoltage = EngNorm(id: "practice-lv", document: "Практика монтажа", clause: nil, status: .recommendation,
                                    rule: "Слаботочные кабели — своей трассой, не ближе 50 мм к силовым, пересечение — под прямым углом; к каждой розетке — свой кабель от слаботочного щита.")
    static let groupSize = EngNorm(id: "practice-group-size", document: "Практика монтажа", clause: nil, status: .recommendation,
                                   rule: "На одну розеточную группу — не больше 10 розеток, на одно УЗО — не больше трёх групп.")
    // Вода и канализация
    static let sewerSlope = EngNorm(id: "sp30-17.3", document: "СП 30.13330.2020", clause: "п. 17.3", status: .norm,
                                    rule: "Поэтажные трубы канализации Ø40–50 мм — с уклоном 0,03, Ø75–110 мм — 0,02.")
    static let riserProperty = EngNorm(id: "zhk-36", document: "ЖК РФ, ст. 36; ПП РФ № 491", clause: "п. 5", status: .norm,
                                       rule: "Стояки и ответвления до первого крана — общее имущество дома: перенос — только с согласованием.")
    static let collector = EngNorm(id: "practice-collector", document: "Практика монтажа", clause: nil, status: .recommendation,
                                   rule: "Коллекторная разводка: к каждому прибору — своя труба без соединений в стене; холодная ниже горячей, у смесителя горячая слева.")
    static let sinkReach = EngNorm(id: "practice-sink", document: "Практика монтажа", clause: nil, status: .recommendation,
                                   rule: "Мойку — не дальше 3 м от стояка: длинная труба Ø50 чаще засоряется.")
    // Отопление и вентиляция
    static let radiators = EngNorm(id: "sp60-radiators", document: "СП 60.13330.2020", clause: nil, status: .recommendation,
                                   rule: "Отопительные приборы — как правило, под окнами, в местах, доступных для осмотра и очистки.")
    static let heatPower = EngNorm(id: "practice-heat", document: "Укрупнённый расчёт", clause: nil, status: .recommendation,
                                   rule: "Мощность радиаторов — около 100 Вт на 1 м² при потолке 2,7 м; точно — по расчёту теплопотерь.")
    static let floorHeating = EngNorm(id: "practice-floor-heating", document: "ГОСТ Р 50571.7.701; практика монтажа", clause: nil, status: .recommendation,
                                      rule: "Электрический тёплый пол в санузле — на своей линии через дифавтомат 30 мА, с терморегулятором и датчиком в полу.")
    static let ventRates = EngNorm(id: "sp54-vent", document: "СП 54.13330.2022; СП 60.13330.2020", clause: nil, status: .norm,
                                   rule: "Вытяжка: кухня с электроплитой — 60 м³/ч, с газовой — 90 м³/ч; ванная — 25 м³/ч, уборная — 25 м³/ч, совмещённый санузел — 50 м³/ч.")
    static let ventSupply = EngNorm(id: "sp54-supply", document: "СП 54.13330.2022; СП 60.13330.2020", clause: nil, status: .recommendation,
                                    rule: "Приток в жилые комнаты — около 3 м³/ч на 1 м² площади: через окна в режиме проветривания или приточные клапаны.")
    // Газ
    static let gasWorks = EngNorm(id: "pp-410", document: "ПП РФ № 410", clause: nil, status: .norm,
                                  rule: "Газовое оборудование и трубы переносит и подключает только газовая служба; газопровод не зашивают глухо.")

    static let all: [EngNorm] = [pipeParallel, pipeCrossing, gasDevices, socketRCD, bathZones, bathIP, bathRCD, breakerCable, cableSizes,
                                 wiringZones, dedicatedLines, wetAppliances, panelPlace, lowVoltage, groupSize, sewerSlope, riserProperty,
                                 collector, sinkReach, radiators, heatPower, floorHeating, ventRates, ventSupply, gasWorks]

    /// Правило для замечания `MEPPlumbing` и `MEPChecks` по его коду.
    static func forCode(_ code: String) -> EngNorm? {
        switch code {
        case "slopeLow", "uphill", "podium": return sewerSlope
        case "riserMoved", "towelRiser": return riserProperty
        case "sinkFar": return sinkReach
        case "pipeClearance", "gasClearance": return pipeParallel
        case "pipeCrossing", "gasCrossing", "cableProtection", "cableHeat": return pipeCrossing
        case "pipeDoor", "awayFromWall": return collector
        case "gasUntouched": return gasWorks
        default: return nil
        }
    }
}

// MARK: - Точки и трассы

/// Точка сети: розетка, выключатель, светильник, вывод воды, радиатор, решётка, щит, стояк, коллектор…
struct EngDevice: Identifiable, Hashable {
    enum Kind: String, CaseIterable, Hashable {
        // Электрика
        case socket, doubleSocket, wetSocket, powerSocket, tvBlock, acSocket
        case switchOne, switchTwo, ceilingLight, pendant, wallLight, fan
        case thermostat, floorHeating
        case panel, cableRiser
        // Слаботочка
        case lowPanel, rj45, tvOutlet, intercom, alarmSensor, doorContact
        // Вода и канализация
        case coldOutlet, hotOutlet, drainOutlet, sewerRiser, waterRiser, collector
        // Отопление и вентиляция
        case radiator, towelRail, heatingRiser, boiler, heatingCollector
        case exhaust, hood, supplyValve
        // Газ
        case gasRiser, gasStove

        /// Название (ключ каталога строк).
        var title: String {
            switch self {
            case .socket: return "Розетка с заземлением"
            case .doubleSocket: return "Розетка двойная с заземлением"
            case .wetSocket: return "Розетка с заземлением IP44, с крышкой"
            case .powerSocket: return "Силовая розетка 32 А"
            case .tvBlock: return "ТВ‑блок: 2 розетки, ТВ, интернет"
            case .acSocket: return "Розетка под кондиционер"
            case .switchOne: return "Выключатель одноклавишный"
            case .switchTwo: return "Выключатель двухклавишный"
            case .ceilingLight: return "Светильник потолочный"
            case .pendant: return "Светильник подвесной"
            case .wallLight: return "Светильник настенный"
            case .fan: return "Вытяжной вентилятор"
            case .thermostat: return "Терморегулятор тёплого пола"
            case .floorHeating: return "Электрический тёплый пол"
            case .panel: return "Квартирный щит"
            case .cableRiser: return "Подъём кабелей на этаж"
            case .lowPanel: return "Слаботочный щит"
            case .rj45: return "Розетка интернета RJ45"
            case .tvOutlet: return "Розетка ТВ"
            case .intercom: return "Трубка домофона"
            case .alarmSensor: return "Датчик движения"
            case .doorContact: return "Датчик открытия двери"
            case .coldOutlet: return "Вывод холодной воды"
            case .hotOutlet: return "Вывод горячей воды"
            case .drainOutlet: return "Выпуск канализации"
            case .sewerRiser: return "Стояк канализации"
            case .waterRiser: return "Стояк водоснабжения"
            case .collector: return "Коллектор ХВС и ГВС"
            case .radiator: return "Радиатор"
            case .towelRail: return "Полотенцесушитель"
            case .heatingRiser: return "Стояк отопления"
            case .boiler: return "Котёл отопления"
            case .heatingCollector: return "Коллектор отопления"
            case .exhaust: return "Вытяжная решётка"
            case .hood: return "Кухонная вытяжка"
            case .supplyValve: return "Приточный клапан"
            case .gasRiser: return "Газовый стояк"
            case .gasStove: return "Газовая плита"
            }
        }

        var layer: EngLayer {
            switch self {
            case .socket, .doubleSocket, .wetSocket, .powerSocket, .tvBlock, .acSocket, .thermostat, .floorHeating, .panel, .cableRiser: return .power
            case .switchOne, .switchTwo, .ceilingLight, .pendant, .wallLight, .fan: return .lighting
            case .lowPanel, .rj45, .tvOutlet, .intercom, .alarmSensor, .doorContact: return .lowVoltage
            case .coldOutlet, .waterRiser, .collector: return .coldWater
            case .hotOutlet: return .hotWater
            case .drainOutlet, .sewerRiser: return .sewer
            case .radiator, .towelRail, .heatingRiser, .boiler, .heatingCollector: return .heating
            case .exhaust, .hood, .supplyValve: return .ventilation
            case .gasRiser, .gasStove: return .gas
            }
        }

        var isSocket: Bool { [.socket, .doubleSocket, .wetSocket, .powerSocket, .tvBlock, .acSocket].contains(self) }
        var isSwitch: Bool { self == .switchOne || self == .switchTwo || self == .thermostat }
        var isLight: Bool { self == .ceilingLight || self == .pendant || self == .wallLight }
        /// Монтажная коробка в стене: розетки, выключатели, бра, терморегулятор, слаботочные розетки.
        var isWallBox: Bool { isSocket || isSwitch || self == .wallLight || self == .rj45 || self == .tvOutlet || self == .intercom }
    }

    /// Номер — по назначению: «у дивана», второй «у окна». Новая вещь в комнате чужих номеров не сдвигает.
    let id: String
    let kind: Kind
    let roomID: UUID?
    let level: Int
    var position: PlanPoint
    /// Высота центра от чистого пола, м.
    var height: Double
    /// Куда смотрит (от стены в комнату); nil — на потолке или неважно.
    var facing: PlanPoint?
    /// Назначение («у дивана», «Унитаз»).
    var purpose: String
    /// Номер группы щита (электрика).
    var circuit: Int? = nil
    /// Мощность, Вт (радиатор, тёплый пол) или расход, м³/ч (вытяжка, приток) — по виду точки.
    var value: Double? = nil
    /// Пояснение: «7 секций», «IP44», «Ø50».
    var detail: String = ""
    /// Можно перетащить пальцем: розетки, выключатели, свет, слаботочка, радиаторы, щит, а ещё стояки, решётка вытяжки
    /// и котёл — пока их место приняло приложение, а не отметил человек или скан.
    var movable = false
    /// Место принято приложением — уточнить по месту.
    var assumed = false
    /// Перенесена вручную.
    var moved = false
    /// На стене: номер стены комнаты по `PlanWalls.numbered`; nil — на потолке, в полу или не у стены.
    var wall: Int? = nil
    /// Номер прежних версий — вид и порядок в комнате: по нему находится перенос, записанный до обновления.
    var was: String? = nil

    var layer: EngLayer { kind.layer }
    var onCeiling: Bool { wall == nil && (kind == .ceilingLight || kind == .pendant) }
    var node: MEPNode { MEPNode(position, z: height) }
}

/// Трасса: ломаная в пространстве от источника (щит, коллектор, стояк, котёл) до точки.
struct EngRun: Identifiable {
    let id: String
    let layer: EngLayer
    /// Комната точки, к которой идёт трасса.
    let roomID: UUID?
    let level: Int
    var nodes: [MEPNode]
    /// Как в названии товара: «ВВГнг(А)‑LS 3×2,5», «Ø20», «UTP cat.5e».
    let size: String
    /// Что питает или подключает.
    let target: String
    var circuit: Int? = nil
    /// Уклон по ходу стока, доли (канализация).
    var slope: Double? = nil
    /// Диаметр трубы, мм; nil — кабель.
    var diameter: Int? = nil
    /// Труба в полу (в стяжке) — так идут подводки от коллектора в другие комнаты и лучевое отопление.
    var inFloor = false
    /// Две трубы рядом (подача и обратка отопления): в спецификации — длина × 2.
    var paired = false
    /// Длина вне плана этажа (подъём через перекрытие к щиту), м.
    var extra: Double = 0

    var length: Double { zip(nodes, nodes.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } + extra }
    /// Длина материала: у пары труб — обе.
    var materialLength: Double { length * (paired ? 2 : 1) }
}

/// Замечание проверки по нормам: что не так, где и на какое правило опирается.
struct EngIssue: Identifiable, Hashable {
    let id: String
    var severity: MEPSeverity
    /// Код для тестов и подсветки: "bathZone", "noRCD", "slopeLow", "diagonal", "cornerClearance"…
    let code: String
    /// Текст человеку (ключ каталога строк).
    let message: String
    let layer: EngLayer
    let roomID: UUID?
    let level: Int
    var at: MEPNode?
    var norm: EngNorm?
    /// Число к замечанию (уклон — доля, расстояние — метры); nil — без числа.
    var value: Double? = nil
    /// Точка или трасса, к которой относится (для перехода на плане).
    var target: String? = nil
    /// Подробность без перевода: группа щита, комната, номинал («C16 · 1,5 мм²»).
    var detail: String = ""

    static func == (a: EngIssue, b: EngIssue) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Допущение («щит у входной двери — уточните»): на плане — значок «уточнить».
struct EngAssumption: Hashable {
    let code: String
    let message: String
    let layer: EngLayer
    let level: Int
    var at: PlanPoint?
    /// Точка плана, место которой принято (`EngDevice.id`): её можно показать, передвинуть или подтвердить.
    var target: String? = nil
}

// MARK: - Щит

/// Группа щита: что питает, автомат, кабель, защита от утечки.
struct EngCircuit: Identifiable, Hashable {
    enum Duty: String, CaseIterable, Hashable {
        case lighting, sockets, kitchen, bathroom, hob, oven, dishwasher, washer, boiler, airConditioner, floorHeating

        /// Своя линия под мощный прибор.
        var dedicated: Bool { [.hob, .oven, .dishwasher, .washer, .boiler, .airConditioner, .floorHeating].contains(self) }
        /// Мокрая зона или техника с водой: дифавтомат 30 мА.
        var wet: Bool { [.bathroom, .dishwasher, .washer, .boiler, .floorHeating].contains(self) }
    }

    enum Protection: Hashable {
        /// Только автомат (освещение сухих комнат).
        case breaker
        /// Автомат за групповым УЗО (номер УЗО).
        case rcd(Int)
        /// Дифавтомат: автомат и УЗО в одном корпусе, ток утечки, мА.
        case differential(Int)
    }

    let number: Int
    /// Что питает (ключ каталога строк): «розетки», «Свет — комнаты», «Варочная панель».
    let label: String
    /// Комната — для групп одной комнаты («Кухня» + «розетки»); nil — группа без комнаты.
    let place: String?
    /// Номер этажа (с 1) — когда этажей несколько.
    let floor: Int?
    /// Часть большой группы (1, 2…); nil — группа целиком.
    let part: Int?
    let duty: Duty
    /// Номинал автомата, А.
    let breaker: Int
    /// Характеристика: «C».
    let curve: String
    /// Сечение жилы, мм².
    let section: Double
    let cable: String
    var protection: Protection
    /// Установленная мощность, кВт (ориентир для схемы).
    var power: Double
    /// Фаза L1–L3 (трёхфазный ввод); 1 — однофазный.
    var phase: Int = 1
    var rooms: [UUID] = []
    /// Точек в группе.
    var points: Int = 0
    let level: Int
    /// Полюсов автомата: 1, в США для 240 В — 2.
    var poles = 1
    /// США: автомат AFCI (защита от дугового пробоя, NEC 210.12).
    var afci = false
    /// Напряжение группы, В (США: 120 или 240).
    var voltage: Double = 230

    var id: Int { number }
    /// «Кухня — розетки», «Свет — комнаты · этаж 2» (по‑русски — для чертежей и схемы щита).
    var title: String {
        var base = place.map { $0 + " — " + label } ?? label
        if let part { base += " \(part)" }
        return floor.map { base + " · этаж \($0)" } ?? base
    }
    var layer: EngLayer { duty == .lighting ? .lighting : .power }
    /// «C16»; без характеристики (США) — «20 A».
    var breakerTitle: String { curve.isEmpty ? "\(breaker) A" : "\(curve)\(breaker)" }
    /// Коэффициент мощности: нагревательные приёмники (духовой шкаф, варочная панель, водонагреватель, тёплый пол) —
    /// активная нагрузка, cos φ = 1; остальные группы — 0,95.
    var powerFactor: Double {
        switch duty {
        case .oven, .hob, .boiler, .floorHeating: return 1
        default: return 0.95
        }
    }
    /// Расчётный ток, А.
    var current: Double { power * 1000 / (voltage * powerFactor) }
    /// США: автомат GFCI (дифференциальная защита 4–6 мА).
    var gfci: Bool {
        if case .differential(let mA) = protection { return mA <= 6 }
        return false
    }
    var hasRCD: Bool {
        if case .breaker = protection { return false }
        return true
    }
    /// Модулей DIN: автомат 1P — 1, дифавтомат 1P+N — 2; в США — мест в щите по полюсам.
    var modules: Int {
        if case .differential = protection, !gfci { return max(2, poles) }
        return poles
    }
}

/// Групповое УЗО.
struct EngRCD: Identifiable, Hashable {
    let number: Int
    /// Номинальный ток, А.
    let rating: Int
    /// Ток утечки, мА.
    let leakage: Int
    /// Тип по форме тока: A — для техники с электроникой.
    let type: String
    var circuits: [Int]
    var phase: Int = 1
    var id: Int { number }
    var modules: Int { 2 }
    var title: String { "\(rating) А · \(leakage) мА · тип \(type)" }
}

struct EngPanel: Hashable {
    var position: PlanPoint
    var level: Int
    var roomID: UUID?
    var assumed: Bool
    /// 1 или 3 фазы.
    var phases: Int
    /// Разрешённая мощность, кВт, и принята ли она приложением (нет ТУ).
    var allowedPower: Double
    var powerAssumed: Bool
    /// Вводной автомат, А.
    var mainBreaker: Int
    var voltageRelay: Bool
    var rcds: [EngRCD]
    var circuits: [EngCircuit]
    /// Набор норм: от него — размеры корпуса (модули DIN или места щита США).
    var standard: EngStandard = .ru

    /// Полюсов у вводного: 2 (L+N) или 4 (3L+N).
    var mainPoles: Int { phases == 3 ? 4 : 2 }
    /// «2P C50» — с характеристикой; в США у автоматов её нет: «2P 100 A».
    var mainTitle: String { standard == .us ? "\(mainPoles)P \(mainBreaker) A" : "\(mainPoles)P C\(mainBreaker)" }
    /// Модулей DIN занято.
    var modules: Int {
        mainPoles + (voltageRelay ? (phases == 3 ? 4 : 2) : 0) + rcds.reduce(0) { $0 + $1.modules } + circuits.reduce(0) { $0 + $1.modules }
    }
    /// Корпус щита: ближайший типовой размер с запасом 20 %.
    var enclosure: Int { EngPanel.enclosure(for: modules, sizes: EngRules(standard).enclosures) }
    var reserve: Int { enclosure - modules }

    static let sizes = [12, 18, 24, 36, 48, 54, 72, 96]

    static func enclosure(for modules: Int, sizes: [Int] = EngPanel.sizes) -> Int {
        // 20 % корпуса свободно — то же правило, что у проверки щита.
        let need = Int((Double(modules) / 0.8).rounded(.up))
        return sizes.first { $0 >= need } ?? (sizes.last ?? 96)
    }

    /// Установленная мощность групп, кВт.
    var installed: Double { circuits.reduce(0) { $0 + $1.power } }
}

// MARK: - Спецификация

/// Строка спецификации: раздел, наименование, единица, количество (с запасом).
struct EngSpecLine: Identifiable, Hashable {
    let section: EngSection
    /// Группа внутри раздела: «Кабель», «Щит», «Трубы», «Фитинги»… (ключ каталога строк).
    let group: String
    /// Наименование (ключ каталога строк): «Кабель», «Автомат 1P», «Труба канализационная ПП».
    let name: String
    /// Марка или размер без перевода: «ВВГнг(А)‑LS 3×2,5», «C16», «Ø50», «24 модуля».
    var variant: String = ""
    let unit: String
    var quantity: Double
    /// Пояснение: «с запасом 15 %», «по группам щита».
    var note: String = ""
    var id: String { section.rawValue + "|" + group + "|" + name + "|" + variant }
    /// «Кабель ВВГнг(А)‑LS 3×2,5».
    var title: String { variant.isEmpty ? name : name + " " + variant }
}

// MARK: - Комнаты объекта

/// Комната в координатах объекта: план с мебелью последней концепции и как он получен из своей системы координат.
struct EngRoom: Identifiable {
    let id: UUID
    let name: String
    let kind: RoomKind
    let level: Int
    /// Комната в координатах объекта (стены, проёмы, детали скана и мебель концепции).
    let plan: FloorPlan
    let furniture: [DesignFurniture]
    /// Своя система координат комнаты → объект: p' = поворот(turn)·p + shift (как `FloorPlan.moved`).
    let turn: Double
    let shift: PlanPoint
    let label: PlanPoint

    var outline: [PlanPoint] { plan.outline }
    var ceiling: Double { plan.ceilingHeight }
    /// Санузел, ванная, душевая.
    var wet: Bool { kind == .bathroom }
    var hasKitchenUnit: Bool { furniture.contains { $0.model == "kitchen" } }
    var isKitchen: Bool { kind == .kitchen || hasKitchenUnit }
    /// Жилая: спальня, детская, кабинет, гостиная.
    var living: Bool { [.bedroom, .kids, .office, .living].contains(kind) }

    func toObject(_ p: PlanPoint) -> PlanPoint {
        let c = cos(turn), s = sin(turn)
        return PlanPoint(x: p.x * c - p.y * s + shift.x, y: p.x * s + p.y * c + shift.y)
    }

    func toLocal(_ p: PlanPoint) -> PlanPoint {
        let c = cos(turn), s = sin(turn)
        let dx = p.x - shift.x, dy = p.y - shift.y
        return PlanPoint(x: dx * c + dy * s, y: -dx * s + dy * c)
    }

    func contains(_ p: PlanPoint) -> Bool { PlanMath.contains(outline, p) }
}

// MARK: - Вход, правки, результат

/// Что включить в схему (настройки экрана, хранятся у объекта).
struct EngineeringOptions: Codable, Hashable {
    /// Электрический тёплый пол в санузлах.
    var floorHeating = true
    /// Розетки под кондиционеры в жилых комнатах (подготовка трассы), даже если кондиционера нет в дизайне.
    var airConditioners = false
    /// Охранная сигнализация: датчик движения в прихожей и датчик открытия входной двери. Сначала выключена: датчики
    /// попадают в закупку, а нужны они немногим.
    var alarm = false
    /// Есть ли в доме газ: nil — судим по плану (газовая труба, газовая плита), иначе — ответ человека.
    var gas: Bool? = nil
    /// Разрешённая мощность, кВт (из ТУ); nil — типовая: квартира 10 кВт с электроплитой и 7 кВт без неё, дом — 15 кВт.
    var allowedPower: Double? = nil
    /// Нормы страны; nil — по региону объекта и языку.
    var standard: EngStandard? = nil

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        floorHeating = (try? c.decode(Bool.self, forKey: .floorHeating)) ?? true
        airConditioners = (try? c.decode(Bool.self, forKey: .airConditioners)) ?? false
        alarm = (try? c.decode(Bool.self, forKey: .alarm)) ?? false
        gas = try? c.decode(Bool.self, forKey: .gas)
        allowedPower = try? c.decode(Double.self, forKey: .allowedPower)
        standard = try? c.decode(EngStandard.self, forKey: .standard)
    }

    private enum CodingKeys: String, CodingKey { case floorHeating, airConditioners, alarm, gas, allowedPower, standard }
}

/// Ручные правки: перенесённые точки (id точки → место на плане объекта) и место щита.
struct EngineeringEdits: Codable, Hashable {
    var moved: [String: PlanPoint] = [:]
    var panel: PlanPoint? = nil
    /// То же в координатах своей комнаты: комнату объекта добавили или удалили — точка остаётся на своей стене.
    /// `moved` и `panel` — старые сохранения.
    var local: [String: PlanPoint] = [:]
    var panelLocal: PlanPoint? = nil
    var panelRoom: UUID? = nil

    var isEmpty: Bool { moved.isEmpty && panel == nil && local.isEmpty && panelLocal == nil }

    /// Перенести точку комнаты `room` (`point` — на плане объекта). `was` — прежний номер точки (`EngDevice.was`).
    mutating func move(_ id: String, was: String? = nil, to point: PlanPoint, in room: EngRoom) {
        reset(id, was: was)
        local[id] = room.toLocal(point)
    }
    mutating func movePanel(to point: PlanPoint, in room: EngRoom) {
        panel = nil
        panelLocal = room.toLocal(point)
        panelRoom = room.id
    }
    /// «Да, он здесь»: место поставило приложение, человек его подтвердил — дальше оно не сдвинется и не под вопросом.
    mutating func confirm(_ device: EngDevice, in room: EngRoom) {
        if device.kind == .panel { movePanel(to: device.position, in: room) } else { move(device.id, was: device.was, to: device.position, in: room) }
    }
    mutating func reset(_ id: String, was: String? = nil) {
        for id in [id, was].compactMap({ $0 }) { moved[id] = nil; local[id] = nil }
    }
    mutating func resetPanel() { panel = nil; panelLocal = nil; panelRoom = nil }
    /// Переносы прежних версий — под нынешние номера, пока комната такая же: добавят мебель, и прежний порядок сдвинется.
    mutating func renamed(for devices: [EngDevice]) -> Bool {
        let before = self
        for device in devices {
            guard let was = device.was else { continue }
            if let point = local.removeValue(forKey: was), local[device.id] == nil { local[device.id] = point }
            if let point = moved.removeValue(forKey: was), local[device.id] == nil, moved[device.id] == nil { moved[device.id] = point }
        }
        return self != before
    }
    /// Место точки на плане объекта; nil — не переносили.
    func target(_ id: String, in room: EngRoom) -> PlanPoint? { local[id].map(room.toObject) ?? moved[id] }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        moved = (try? c.decode([String: PlanPoint].self, forKey: .moved)) ?? [:]
        panel = try? c.decode(PlanPoint.self, forKey: .panel)
        local = (try? c.decode([String: PlanPoint].self, forKey: .local)) ?? [:]
        panelLocal = try? c.decode(PlanPoint.self, forKey: .panelLocal)
        panelRoom = try? c.decode(UUID.self, forKey: .panelRoom)
    }

    private enum CodingKeys: String, CodingKey { case moved, panel, local, panelLocal, panelRoom }
}

struct EngineeringInput {
    /// Комнаты объекта — как в приложении (каждая в своих координатах).
    var plans: [FloorPlan]
    /// Квартира, дом или помещение; nil — неизвестно (считаем квартирой).
    var kind: ProjectKind?
    var options = EngineeringOptions()
    var edits = EngineeringEdits()
    /// Нормы, по которым строить и проверять (экран выбирает по настройке, региону объекта и языку).
    var standard: EngStandard = .ru
}

/// Инженерные сети объекта целиком.
struct EngineeringPlan {
    var rooms: [EngRoom] = []
    var levels: [Int] = [0]
    var devices: [EngDevice] = []
    var runs: [EngRun] = []
    var panel: EngPanel?
    var issues: [EngIssue] = []
    var assumptions: [EngAssumption] = []
    var spec: [EngSpecLine] = []
    var kind: ProjectKind = .apartment
    var hasGas = false
    /// Набор норм, по которому построена и проверена схема.
    var standard: EngStandard = .ru

    var rules: EngRules { EngRules(standard) }

    /// Для схемы по нормам другой страны — без ссылки на нормы РФ.
    var disclaimer: String { Self.disclaimer(for: standard) }
    static func disclaimer(for standard: EngStandard) -> String {
        standard == .ru ? Self.disclaimer : "Схема‑ориентир по выбранным нормам. Электромонтаж — специалист с допуском, газ — только газовая служба."
    }
    static let disclaimer = "Схема‑ориентир по нормам РФ. Электромонтаж — специалист с допуском, газ — только газовая служба."

    var isEmpty: Bool { rooms.isEmpty }
    /// Слои, в которых что‑то есть.
    var layers: [EngLayer] { EngLayer.allCases.filter { layer in runs.contains { $0.layer == layer } || devices.contains { $0.layer == layer } } }

    func rooms(level: Int) -> [EngRoom] { rooms.filter { $0.level == level } }
    func devices(level: Int) -> [EngDevice] { devices.filter { $0.level == level } }
    func runs(level: Int) -> [EngRun] { runs.filter { $0.level == level } }
    func room(_ id: UUID?) -> EngRoom? { id.flatMap { id in rooms.first { $0.id == id } } }
    func device(_ id: String) -> EngDevice? { devices.first { $0.id == id } }
    func run(_ id: String) -> EngRun? { runs.first { $0.id == id } }
    func circuit(_ number: Int?) -> EngCircuit? { number.flatMap { n in panel?.circuits.first { $0.number == n } } }

    /// Длина по сечению или диаметру, м (без запаса).
    var lengthBySize: [String: Double] { runs.reduce(into: [:]) { $0[$1.size, default: 0] += $1.materialLength } }
    var errors: [EngIssue] { issues.filter { $0.severity == .error } }

    /// Рамка плана этажа (или всего объекта), м.
    func bounds(level: Int? = nil) -> (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        let picked = level.map { rooms(level: $0) } ?? rooms
        let points = picked.flatMap { $0.outline } + (level.map { devices(level: $0) } ?? devices).map(\.position)
        guard let first = points.first else { return (0, 0, 1, 1) }
        var b = (minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)
        for p in points {
            b.minX = min(b.minX, p.x); b.minY = min(b.minY, p.y)
            b.maxX = max(b.maxX, p.x); b.maxY = max(b.maxY, p.y)
        }
        return b
    }
}
