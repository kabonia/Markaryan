import Foundation

// MARK: - «Электрика и трубы»: что показать, что уточнить и как прочитать знаки
// Чистая логика экрана без рисования: кнопки «показать только это», вопросы «где это на самом деле», расшифровка знаков,
// «от угла и от пола» для мастера. Проверяется тестами на Linux (Tests/Engineering).

// MARK: Что показать

/// Кнопка над планом: оставляет на нём только выбранное. Сочетания («вода и электрика») — переключателями слоёв.
enum EngView: String, CaseIterable, Identifiable {
    case electric, water, heating, ventilation, lowVoltage, gas, all

    var id: String { rawValue }

    /// Ключ каталога строк.
    var title: String {
        switch self {
        case .electric: return "Электрика"
        case .water: return "Вода и слив"
        case .heating: return "Отопление"
        case .ventilation: return "Вентиляция"
        case .lowVoltage: return "Интернет и ТВ"
        case .gas: return "Газ"
        case .all: return "Всё"
        }
    }

    var layers: Set<EngLayer> {
        switch self {
        case .electric: return [.power, .lighting]
        case .water: return [.coldWater, .hotWater, .sewer]
        case .heating: return [.heating]
        case .ventilation: return [.ventilation]
        case .lowVoltage: return [.lowVoltage]
        case .gas: return [.gas]
        case .all: return Set(EngLayer.allCases)
        }
    }

    /// Кнопки для этого плана: только то, что на нём есть; «Всё» — когда есть из чего выбирать.
    static func options(_ plan: EngineeringPlan) -> [EngView] {
        let present = Set(plan.layers)
        let found = allCases.filter { $0 != .all && !$0.layers.isDisjoint(with: present) }
        return found.count > 1 ? found + [.all] : found
    }

    /// С чего открывать: электрика, а если её нет — первое, что есть.
    static func first(_ plan: EngineeringPlan) -> EngView { options(plan).first ?? .electric }

    /// Кнопка, в которой живёт слой: замечание о трубе открывает «Вода и слив».
    static func containing(_ layer: EngLayer) -> EngView { allCases.first { $0.layers.contains(layer) } ?? .all }

    /// Какая кнопка нажата при таком наборе слоёв; nil — своё сочетание из переключателей.
    static func selected(_ visible: Set<EngLayer>, in plan: EngineeringPlan) -> EngView? {
        let present = Set(plan.layers)
        let shown = visible.intersection(present)
        guard !shown.isEmpty else { return nil }
        return options(plan).first { $0.layers.intersection(present) == shown }
    }
}

// MARK: Что уточнить

/// Вопрос «где это на самом деле»: место или мощность приложение приняло само. Ответили — вопрос исчезает.
struct EngQuestion: Identifiable, Equatable {
    enum Kind: String, CaseIterable {
        case panel, sewerRiser, power, gasRiser, boiler, heatingRiser, vent, unlinkedRoom

        /// Код допущения модели.
        static func of(_ code: String) -> Kind? {
            switch code {
            case "panelAssumed": return .panel
            case "riserAssumed": return .sewerRiser
            case "powerAssumed": return .power
            case "gasAssumed": return .gasRiser
            case "boilerAssumed": return .boiler
            case "heatingRiserAssumed": return .heatingRiser
            case "ventAssumed": return .vent
            case "roomUnlinked": return .unlinkedRoom
            default: return nil   // высоту врезки в стояк уточнит сантехник: она на его листах
            }
        }
    }

    /// Что сделать по нажатию: показать точку и передвинуть её, ввести мощность, поправить план комнаты.
    enum Action: Equatable { case move, enterPower, fixPlan }

    let kind: Kind
    /// Точки плана (`EngDevice.id`): их показать, передвинуть или подтвердить; у мощности и комнаты без двери — пусто.
    let devices: [String]
    /// Места по порядку: где показать (этаж и точка плана).
    let places: [Place]

    struct Place: Equatable {
        let level: Int
        let at: PlanPoint?
    }

    var id: String { kind.rawValue }
    var count: Int { max(1, max(devices.count, places.count)) }

    var action: Action {
        switch kind {
        case .power: return .enterPower
        case .unlinkedRoom: return .fixPlan
        default: return .move
        }
    }

    /// Что уточнить (ключ каталога строк).
    var title: String {
        switch kind {
        case .panel: return "Щиток"
        case .sewerRiser: return "Стояк канализации"
        case .power: return "Мощность по договору"
        case .gasRiser: return "Газовая труба"
        case .boiler: return "Котёл"
        case .heatingRiser: return "Стояк отопления"
        case .vent: return "Вентиляция"
        case .unlinkedRoom: return "Комната без двери"
        }
    }

    /// Почему спрашиваем (ключ каталога строк; у мощности — с «%@»).
    var detail: String {
        switch kind {
        case .panel: return "Поставили у входной двери. Он там?"
        case .sewerRiser: return "Поставили в ближнем углу. Где он на самом деле?"
        case .power: return "Взяли обычную — %@ кВт. Точная — в договоре на электричество."
        case .gasRiser: return "Поставили у плиты. Где она на самом деле?"
        case .boiler: return "Поставили у свободной стены. Он там?"
        case .heatingRiser: return "Поставили у окна. Где он на самом деле?"
        case .vent: return "Решётку поставили у плиты или стояка. Она там?"
        case .unlinkedRoom: return "На плане она не соединена с другими. Добавьте дверь — провода посчитаются точнее."
        }
    }

    /// «Стояк отопления · 3» — уже переведено.
    var heading: String { count > 1 ? ScreenText.tr(title) + " · \(count)" : ScreenText.tr(title) }

    /// Пояснение для экрана — уже переведено.
    func text(_ plan: EngineeringPlan) -> String {
        guard kind == .power else { return ScreenText.tr(detail) }
        return ScreenText.fill(detail, ScreenText.number(plan.panel?.allowedPower ?? 0))
    }
}

enum EngClarify {
    /// Вопросы к человеку — сначала самые важные; одинаковые (три стояка отопления) — одной строкой.
    static func questions(_ plan: EngineeringPlan) -> [EngQuestion] {
        guard !plan.isEmpty else { return [] }
        return EngQuestion.Kind.allCases.compactMap { kind in
            let found = plan.assumptions.filter { EngQuestion.Kind.of($0.code) == kind }
            guard !found.isEmpty else { return nil }
            return EngQuestion(kind: kind, devices: found.compactMap(\.target), places: found.map { EngQuestion.Place(level: $0.level, at: $0.at) })
        }
    }

    /// «Уточните 3 места» — по строкам, а не по точкам: три стояка отопления — один вопрос. Уже переведено; нечего
    /// уточнять — nil.
    static func headline(_ questions: [EngQuestion]) -> String? {
        guard !questions.isEmpty else { return nil }
        return ScreenText.count(questions.count, "Уточните %@ место", "Уточните %@ места", "Уточните %@ мест")
    }
}

// MARK: Знаки на плане

/// Строка «Что на плане»: знак и слово. `sample` — точка, чей знак нарисовать.
struct EngSign: Identifiable, Equatable {
    let sample: EngDevice.Kind
    /// Ключ каталога строк.
    let title: String
    let count: Int
    var id: String { title }
}

enum EngLegend {
    /// Одинаковые знаки — одним словом: у обычной, влагозащищённой розетки и розетки под кондиционер рисунок один.
    static func word(_ kind: EngDevice.Kind) -> String {
        switch kind {
        case .socket, .wetSocket, .acSocket: return "розетка"
        case .doubleSocket, .tvBlock: return "двойная розетка"
        case .powerSocket: return "розетка для плиты"
        case .switchOne, .switchTwo: return "выключатель"
        case .thermostat: return "регулятор тёплого пола"
        case .ceilingLight, .pendant, .wallLight: return "свет"
        case .fan, .exhaust, .supplyValve, .hood: return "вентиляция"
        case .floorHeating: return "тёплый пол"
        case .panel: return "щиток"
        case .cableRiser: return "подъём кабелей на этаж"
        case .lowPanel: return "щиток интернета и ТВ"
        case .rj45: return "интернет"
        case .tvOutlet: return "телевизор"
        case .intercom: return "домофон"
        case .alarmSensor, .doorContact: return "датчик сигнализации"
        case .coldOutlet, .hotOutlet: return "вывод воды"
        case .drainOutlet: return "слив"
        case .sewerRiser, .waterRiser, .heatingRiser, .gasRiser: return "стояк"
        case .collector, .heatingCollector: return "коллектор"
        case .radiator: return "радиатор"
        case .towelRail: return "полотенцесушитель"
        case .boiler: return "котёл"
        case .gasStove: return "газовая плита"
        }
    }

    /// Знаки, которые видны сейчас: открытый этаж и включённые слои. Порядок — как в модели.
    static func signs(_ plan: EngineeringPlan, level: Int, layers: Set<EngLayer>) -> [EngSign] {
        let shown = plan.devices(level: level).filter { layers.contains($0.layer) }
        var out: [EngSign] = []
        for kind in EngDevice.Kind.allCases {
            let count = shown.filter { $0.kind == kind }.count
            guard count > 0 else { continue }
            let title = word(kind)
            if let index = out.firstIndex(where: { $0.title == title }) {
                out[index] = EngSign(sample: out[index].sample, title: title, count: out[index].count + count)
            } else {
                out.append(EngSign(sample: kind, title: title, count: count))
            }
        }
        return out
    }

    /// Есть ли на плане «?» — места, которые приложение приняло само (подпись «? — место примерное»).
    static func hasAssumed(_ plan: EngineeringPlan, level: Int, layers: Set<EngLayer>) -> Bool {
        plan.devices(level: level).contains { $0.assumed && layers.contains($0.layer) }
    }
}

// MARK: Где точка: от угла и от пола

/// Место точки на стене — первое, что нужно мастеру: от какого угла мерить и сколько.
struct EngSpot: Equatable {
    /// Сторона контура комнаты: по ней экраны пишут букву стены.
    let side: Int
    /// Угол, от которого мерить (координаты плана объекта), — отметить его на плане.
    let corner: PlanPoint
    let fromCorner: Double
    /// Угол слева от точки, если встать лицом к стене.
    let left: Bool
    let fromFloor: Double

    /// «От левого угла» или «От правого угла» (ключ каталога строк).
    var cornerTitle: String { left ? "От левого угла" : "От правого угла" }
}

extension EngineeringPlan {
    /// Где на стене стоит точка; nil — на потолке, в полу или не у стены.
    func spot(_ device: EngDevice) -> EngSpot? {
        guard !device.onCeiling, device.kind != .floorHeating, let room = room(device.roomID) else { return nil }
        return EngWalls.spot(device.position, height: device.height, in: room)
    }

    /// Светильник на потолке: расстояния до двух ближайших стен разных направлений, м; nil — точка не на потолке.
    func ceilingGaps(_ device: EngDevice) -> (first: Double, second: Double)? {
        guard device.onCeiling, let room = room(device.roomID) else { return nil }
        let p = device.position
        let outline = room.outline
        let sides = outline.indices.compactMap { i -> (gap: Double, direction: PlanPoint)? in
            let a = outline[i], b = outline[(i + 1) % outline.count]
            let length = a.distance(to: b)
            guard length > 0.3 else { return nil }
            return (MEPGeometry.distance(p, toSegment: a, b), (b - a) * (1 / length))
        }.sorted { $0.gap < $1.gap }
        guard let first = sides.first, let second = sides.first(where: { abs($0.direction.cross(first.direction)) > 0.5 }) else { return nil }
        return (first.gap, second.gap)
    }
}

extension EngWalls {
    /// Точка стоит дальше от стены — это не точка на стене.
    static let reach = 0.25

    /// От ближайшего угла вдоль стены и от пола. Стена, разбитая сканом на куски по одной линии, — одна стена.
    static func spot(_ p: PlanPoint, height: Double, in room: EngRoom) -> EngSpot? {
        let outline = room.outline
        let n = outline.count
        guard n >= 3 else { return nil }
        let hit = MEPGeometry.project(p, on: outline)
        guard hit.point.distance(to: p) < reach else { return nil }
        func direction(_ k: Int) -> PlanPoint? {
            let a = outline[((k % n) + n) % n], b = outline[(((k + 1) % n) + n) % n]
            let length = a.distance(to: b)
            return length > 1e-6 ? (b - a) * (1 / length) : nil
        }
        guard let along = direction(hit.side) else { return nil }
        /// Соседний кусок идёт дальше по той же прямой — угла между ними нет (поворот меньше 10°).
        func straight(_ k: Int) -> Bool { direction(k).map { $0.dot(along) > 0.985 } ?? true }
        var first = hit.side, last = hit.side
        while last - first < n - 1, straight(first - 1) { first -= 1 }
        while last - first < n - 1, straight(last + 1) { last += 1 }
        let start = outline[((first % n) + n) % n], end = outline[(((last + 1) % n) + n) % n]
        let toStart = start.distance(to: hit.point), toEnd = end.distance(to: hit.point)
        let nearStart = toStart <= toEnd
        // Лицом к стене: взгляд — от комнаты к стене; слева — поворот взгляда на четверть против часовой (y плана — вниз).
        var inward = PlanPoint(x: -along.y, y: along.x)
        if !room.contains((outline[hit.side] + outline[(hit.side + 1) % n]) * 0.5 + inward * 0.05) { inward = inward * -1 }
        let look = inward * -1
        let leftward = PlanPoint(x: look.y, y: -look.x)
        let corner = nearStart ? start : end
        return EngSpot(side: hit.side, corner: corner, fromCorner: min(toStart, toEnd), left: (corner - hit.point).dot(leftward) >= 0, fromFloor: height)
    }
}

// MARK: Подпись комнаты

extension EngRoom {
    /// Сколько места у подписи высотой `height` метров: имя стоит серединой на точке подписи, поэтому считаем от неё до
    /// ближней стены и удваиваем (точка Г‑образной комнаты — не посередине). Помещается — подписываем, нет — подпись не
    /// налезет на соседнюю комнату.
    func labelSpan(height: Double) -> Double {
        let half = max(0, height) / 2
        return [label.y - half, label.y, label.y + half].map(chord).min() ?? 0
    }

    /// Место для подписи на горизонтали `y`: в обе стороны от её середины до стен.
    private func chord(_ y: Double) -> Double {
        let points = outline
        var xs: [Double] = []
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            guard (a.y > y) != (b.y > y) else { continue }
            xs.append(a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y))
        }
        xs.sort()
        guard let left = xs.last(where: { $0 <= label.x }), let right = xs.first(where: { $0 > label.x }) else { return 0 }
        return 2 * min(label.x - left, right - label.x)
    }
}

// MARK: - Чей стояк

/// Что в стояке, добавленном вручную. Схема узнаёт это по названию детали: без вопроса любой стояк считался канализацией,
/// и у кухни с газовой трубой не проверялись отступы розеток.
enum RiserPurpose: String, CaseIterable, Identifiable {
    case sewer, water, heating, gas

    var id: String { rawValue }

    /// Ключ каталога строк.
    var title: String {
        switch self {
        case .sewer: return "Канализация"
        case .water: return "Вода"
        case .heating: return "Отопление"
        case .gas: return "Газ"
        }
    }

    /// Название детали — по нему стояк узнаёт схема сетей (ключ каталога строк).
    var featureTitle: String {
        switch self {
        case .sewer: return "Стояк канализации"
        case .water: return "Стояк водоснабжения"
        case .heating: return "Стояк отопления"
        case .gas: return "Газовый стояк"
        }
    }

    /// Что в стояке сейчас: по названию, без него — канализация, как считает схема. nil — это не стояк и не труба.
    static func of(_ f: PlanFeature) -> RiserPurpose? {
        guard f.kind == .riser || f.kind == .pipe else { return nil }
        if MEPPlumbing.isGas(f.title) { return .gas }
        if MEPPlumbing.isHeating(f.title) { return .heating }
        if MEPPlumbing.isWater(f.title) { return .water }
        return f.kind == .riser ? .sewer : nil
    }
}
