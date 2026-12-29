import Foundation

// MARK: - «Не выбьет ли»: что включить вместе и выдержит ли линия
//
// Автомат держит свой номинал: 16 А при 230 В — 3,7 кВт. Немного больше он терпит, но недолго, в полтора раза больше — выбьет за
// минуты. Мощность приборов — обычная для бытовой техники; своя написана на приборе. Чистый Foundation (Tests/Engineering).

struct HomeAppliance: Identifiable, Hashable {
    let id: String
    /// Русский ключ.
    let title: String
    let kilowatts: Double
    /// На какой линии он стоит по схеме.
    let duty: EngCircuit.Duty
    let symbol: String

    static let all: [HomeAppliance] = [
        HomeAppliance(id: "oven", title: "Духовка", kilowatts: 3.2, duty: .oven, symbol: "oven.fill"),
        HomeAppliance(id: "hob", title: "Варочная панель", kilowatts: 6.5, duty: .hob, symbol: "cooktop.fill"),
        HomeAppliance(id: "kettle", title: "Чайник", kilowatts: 2.2, duty: .kitchen, symbol: "cup.and.saucer.fill"),
        HomeAppliance(id: "dishwasher", title: "Посудомойка", kilowatts: 2.0, duty: .dishwasher, symbol: "dishwasher.fill"),
        HomeAppliance(id: "washer", title: "Стиралка", kilowatts: 2.2, duty: .washer, symbol: "washer.fill"),
        HomeAppliance(id: "microwave", title: "Микроволновка", kilowatts: 1.3, duty: .kitchen, symbol: "microwave.fill"),
        HomeAppliance(id: "boiler", title: "Водонагреватель", kilowatts: 2.0, duty: .boiler, symbol: "drop.degreesign.fill"),
        HomeAppliance(id: "ac", title: "Кондиционер", kilowatts: 1.2, duty: .airConditioner, symbol: "air.conditioner.horizontal.fill"),
        HomeAppliance(id: "heater", title: "Обогреватель", kilowatts: 2.0, duty: .sockets, symbol: "heater.vertical.fill"),
        HomeAppliance(id: "iron", title: "Утюг", kilowatts: 2.2, duty: .sockets, symbol: "tshirt.fill"),
        HomeAppliance(id: "hairdryer", title: "Фен", kilowatts: 1.8, duty: .bathroom, symbol: "wind"),
        HomeAppliance(id: "vacuum", title: "Пылесос", kilowatts: 1.6, duty: .sockets, symbol: "fan.fill")
    ]
}

struct LineLoad: Equatable {
    /// Как разведено: по схеме приложения — у мощных приборов свои линии; в старой квартире — всё на одной.
    enum Wiring: Equatable, Hashable {
        case scheme
        case single(Int)
    }

    enum State: Int, Comparable {
        case fine, edge, trips
        static func < (a: State, b: State) -> Bool { a.rawValue < b.rawValue }

        /// Автомат номиналом `limit` долго держит на 13 % больше; дальше — отключит.
        static func of(_ used: Double, _ limit: Double) -> State {
            guard limit > 0 else { return .fine }
            let share = used / limit
            return share <= 1 + 1e-9 ? .fine : share <= 1.13 ? .edge : .trips
        }
    }

    struct Line: Equatable, Identifiable {
        /// Номер линии щита; 0 — единственная линия; −1 — вводной автомат.
        let id: Int
        let breaker: Int
        /// Сколько держит, кВт.
        let limit: Double
        let appliances: [HomeAppliance]
        var used: Double { appliances.reduce(0) { $0 + $1.kilowatts } }
        var state: State { State.of(used, limit) }
    }

    /// Линии, где что‑то включено: перегруженная — первой.
    let lines: [Line]
    /// Вводной автомат: всё вместе; nil — про щит ничего не знаем.
    let main: Line?

    var state: State { max(lines.map(\.state).max() ?? .fine, main?.state ?? .fine) }
    /// Где беда: линия, а если линии держат — ввод.
    var worst: Line? {
        let list = lines + (main.map { [$0] } ?? [])
        return list.filter { $0.state != .fine }.max { ($0.state, $0.used / max($0.limit, 0.1)) < ($1.state, $1.used / max($1.limit, 0.1)) }
    }

    static func kilowatts(breaker: Int, voltage: Double = 230) -> Double { Double(breaker) * voltage / 1000 }

    /// `standard` — нормы страны, когда щитка ещё нет: в США в розетке 120 В.
    init(_ appliances: [HomeAppliance], wiring: Wiring, panel: EngPanel?, standard: EngStandard = .ru) {
        guard !appliances.isEmpty else { lines = []; main = nil; return }
        let voltage = panel?.circuits.first?.voltage ?? 230
        if case .single(let breaker) = wiring {
            lines = [Line(id: 0, breaker: breaker, limit: Self.kilowatts(breaker: breaker, voltage: EngRules(panel?.standard ?? standard).voltage), appliances: appliances)]
            main = nil
            return
        }
        guard let panel else { lines = []; main = nil; return }
        var bags: [Int: [HomeAppliance]] = [:]
        // Сначала крупные: у них свои линии, остальные делят розетки поровну.
        for item in appliances.sorted(by: { $0.kilowatts > $1.kilowatts }) {
            guard let circuit = Self.circuit(for: item, panel, bags) else { continue }
            bags[circuit.number, default: []].append(item)
        }
        lines = bags.keys.sorted().compactMap { number in
            guard let circuit = panel.circuits.first(where: { $0.number == number }), let items = bags[number] else { return nil }
            return Line(id: number, breaker: circuit.breaker, limit: Self.kilowatts(breaker: circuit.breaker, voltage: circuit.voltage), appliances: items)
        }.sorted { ($0.state.rawValue, $0.used) > ($1.state.rawValue, $1.used) }
        let whole = Self.kilowatts(breaker: panel.mainBreaker, voltage: panel.phases == 3 ? 230 : max(voltage, 230)) * (panel.phases == 3 ? 3 : 1)
        main = Line(id: -1, breaker: panel.mainBreaker, limit: min(whole, panel.allowedPower > 0 ? panel.allowedPower : whole), appliances: appliances)
    }

    /// Линия прибора на щите: своя, иначе — кухонная или розеточная, где сейчас меньше.
    private static func circuit(for item: HomeAppliance, _ panel: EngPanel, _ bags: [Int: [HomeAppliance]]) -> EngCircuit? {
        let kitchen: Set<EngCircuit.Duty> = [.oven, .hob, .dishwasher, .kitchen]
        let order: [EngCircuit.Duty] = [item.duty, kitchen.contains(item.duty) ? .kitchen : .sockets, .sockets, .kitchen, .bathroom]
        for duty in order {
            let same = panel.circuits.filter { $0.duty == duty }
            if let free = same.min(by: { load($0, bags) < load($1, bags) }) { return free }
        }
        return nil
    }

    private static func load(_ circuit: EngCircuit, _ bags: [Int: [HomeAppliance]]) -> Double { (bags[circuit.number] ?? []).reduce(0) { $0 + $1.kilowatts } }

    /// Что убрать с линии, чтобы она держала: самый маленький прибор, которого хватит; один не спасает — самый мощный.
    static func relief(_ line: Line) -> HomeAppliance? {
        guard line.state != .fine, line.appliances.count > 1 else { return nil }
        let enough = line.appliances.filter { line.used - $0.kilowatts <= line.limit + 1e-9 }
        return enough.min { $0.kilowatts < $1.kilowatts } ?? line.appliances.max { $0.kilowatts < $1.kilowatts }
    }
}
