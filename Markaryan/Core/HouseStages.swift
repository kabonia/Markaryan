import Foundation

// MARK: - Стройка по этапам: сколько стоит каждый, сколько недель и когда платить
// Разделы сметы дома → четыре этапа, которые видно на рисунке. Срок — по цене работ: день мастера и бригада; чистый Foundation
// (Tests/BuildSketch). Рисует Views/HouseGrowth.swift, «Сколько нужно сейчас» — Views/MoneyTimelineCard.swift.

/// Что уже построено.
enum HouseStage: Int, CaseIterable, Identifiable, Comparable {
    case foundation, walls, roof, finish
    var id: Int { rawValue }
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// Русский ключ.
    var title: String {
        switch self {
        case .foundation: return "Фундамент"
        case .walls: return "Стены"
        case .roof: return "Крыша и окна"
        case .finish: return "Отделка"
        }
    }

    /// Этап по названию раздела сметы; nil — раздел на весь дом (техника, доставка): делится по этапам.
    static func of(section: String) -> HouseStage? {
        let s = section.lowercased()
        func has(_ parts: String...) -> Bool { parts.contains { s.contains($0) } }
        if has("техник", "доставк", "логист", "прочее", "свои работы") { return nil }
        if has("подготов", "земл", "фундам", "основан", "сва") { return .foundation }
        // «Окна, двери» и «Кровля» — раньше стен: «Перекрытия и покрытия» и «Стены» — коробка.
        if has("кровл", "крыш", "окн", "двер", "ворот", "проём", "проем") { return .roof }
        if has("фасад", "отделк", "пол", "потол", "отоплен", "вентил", "вод", "канализ", "электр", "инженер", "слаботоч", "благоустр", "сантех") { return .finish }
        if has("стен", "перегород", "перекрыт", "каркас", "кладк", "коробк", "несущ") { return .walls }
        return .finish
    }
}

/// Раздел сметы: работа и всё вместе.
struct StageSection: Equatable {
    var title: String
    var works: Double
    var total: Double
}

struct BuildStage: Identifiable, Equatable {
    /// Русский ключ.
    var title: String
    var sum: Double
    /// Недель на этап — с ожиданием, пока бетон наберёт прочность, а штукатурка высохнет.
    var weeks: Int
    var stage: HouseStage?
    var id: String { title }
}

enum BuildStages {
    /// Дом строят вчетвером, квартиру — вдвоём.
    static let houseCrew = 4.0
    static let flatCrew = 2.0

    /// Разделы дома → этапы. Техника, доставка, резерв и налог — в каждом этапе по его доле, поэтому этапы складываются ровно в итог.
    static func house(_ sections: [StageSection], total: Double, dayRate: Double) -> [BuildStage] {
        var sums: [HouseStage: (works: Double, total: Double)] = [:]
        for section in sections {
            guard let stage = HouseStage.of(section: section.title) else { continue }
            sums[stage, default: (0, 0)].works += section.works
            sums[stage, default: (0, 0)].total += section.total
        }
        let known = sums.values.reduce(0) { $0 + $1.total }
        guard known > 0, total > 0 else { return [] }
        return HouseStage.allCases.compactMap { stage in
            guard let sum = sums[stage], sum.total > 0 else { return nil }
            return BuildStage(title: stage.title, sum: sum.total / known * total, weeks: weeks(works: sum.works, dayRate: dayRate, crew: houseCrew, wait: stage == .foundation ? 10 : 0), stage: stage)
        }
    }

    /// Недель: стоимость работ ÷ день мастера ÷ бригада, пять дней в неделе, и сколько дней ждать после.
    static func weeks(works: Double, dayRate: Double, crew: Double, wait: Int) -> Int {
        let days = max(0, works) / max(1, dayRate) / max(1, crew)
        return max(1, Int((days / 5 + Double(wait) / 7 - 0.001).rounded(.up)))
    }

    /// Смета дома, если в ней есть и фундамент, и крыша или стены; иначе — ремонт.
    static func isHouse(_ sections: [StageSection]) -> Bool {
        let stages = Set(sections.compactMap { HouseStage.of(section: $0.title) })
        return stages.contains(.foundation) && (stages.contains(.walls) || stages.contains(.roof))
    }

    /// Ремонт: разделы по ходу работ — как в графике (`SmetaStage`), одинаковые этапы вместе.
    static func repair(_ parts: [(title: String, order: Int, works: Double, total: Double, wait: Int)], total: Double, dayRate: Double) -> [BuildStage] {
        let known = parts.reduce(0) { $0 + $1.total }
        guard known > 0, total > 0 else { return [] }
        var out: [(order: Int, stage: BuildStage, works: Double, wait: Int)] = []
        for part in parts where part.total > 0 {
            if let index = out.firstIndex(where: { $0.stage.title == part.title }) {
                out[index].stage.sum += part.total
                out[index].works += part.works
                out[index].wait = max(out[index].wait, part.wait)
            } else {
                out.append((part.order, BuildStage(title: part.title, sum: part.total, weeks: 1), part.works, part.wait))
            }
        }
        return out.sorted { $0.order < $1.order }.map { item in
            var stage = item.stage
            stage.sum = stage.sum / known * total
            stage.weeks = weeks(works: item.works, dayRate: dayRate, crew: flatCrew, wait: item.wait)
            return stage
        }
    }
}

// MARK: - «Сколько нужно сейчас»

/// Большая сумма по времени: этап за этапом, и сколько приготовить на ближайший месяц.
struct MoneyTimeline: Equatable {
    struct Row: Identifiable, Equatable {
        /// Русский ключ.
        let title: String
        let sum: Double
        let start: Date
        let weeks: Int
        var id: String { title }
    }

    let rows: [Row]
    /// Сколько уйдёт в первый месяц стройки — по дням этапов, которые в него попали.
    let near: Double
    let start: Date
    let end: Date

    init?(_ stages: [BuildStage], start: Date, calendar: Calendar = Calendar(identifier: .gregorian)) {
        guard !stages.isEmpty else { return nil }
        let begin = calendar.startOfDay(for: start)
        let month = calendar.date(byAdding: .month, value: 1, to: begin) ?? begin
        var cursor = begin, rows: [Row] = [], near = 0.0
        for stage in stages {
            let next = calendar.date(byAdding: .day, value: stage.weeks * 7, to: cursor) ?? cursor
            rows.append(Row(title: stage.title, sum: stage.sum, start: cursor, weeks: stage.weeks))
            if cursor < month {
                // Материал этапа покупают к его началу, работу — по ходу: за начатый этап платят не меньше половины.
                let long = next.timeIntervalSince(cursor), inside = min(next, month).timeIntervalSince(cursor)
                near += stage.sum * max(0.5, long > 0 ? inside / long : 1)
            }
            cursor = next
        }
        self.rows = rows
        self.near = near
        self.start = begin
        end = cursor
    }

    /// Те же этапы работами графика: друг за другом, без дней внахлёст. Названия — `title` на языке человека.
    func works(calendar: Calendar = Calendar(identifier: .gregorian), title: (String) -> String) -> [(title: String, start: Date, end: Date, source: String)] {
        rows.map { row in
            (title(row.title), row.start, calendar.date(byAdding: .day, value: row.weeks * 7 - 1, to: row.start) ?? row.start, "estimate-" + row.title)
        }
    }

    /// Месяцев от начала до конца, не меньше одного.
    var months: Int { max(1, Int((end.timeIntervalSince(start) / 86_400 / 30.4).rounded(.up))) }
    /// Всё уходит за первый месяц — делить нечего.
    var isShort: Bool { rows.count < 2 || months < 2 }
}

// MARK: - Из чего строить: цена, срок, тепло зимой

struct WallFacts: Identifiable, Equatable {
    /// Ключ `HouseOptions.walls`.
    let id: String
    /// Дом целиком и сами стены с перекрытиями, ₽.
    let total: Double
    let walls: Double
    let weeks: Int
    /// Отопление за зиму, ₽.
    let heat: Double
}

/// Тепло дома за отопительный сезон — теми же формулами, что энергоаудит обмеренного дома: стены, окна, потолок, пол, воздух.
/// Оценка для сравнения стен между собой, а не счёт.
enum HouseHeat {
    /// Теплопроводность кладки в работе (влажная, со швами), Вт/(м·°C).
    private static let lambda: [String: Double] = ["gasblock": 0.15, "foam": 0.2, "polystyrene": 0.14, "keramzit": 0.38, "arbolit": 0.17, "brick": 0.7, "ceramic": 0.19, "timber": 0.18, "log": 0.2]

    /// Сопротивление стены, м²·°C/Вт. `insulation` — утеплитель на фасаде, мм.
    static func wall(_ kind: String, thickness mm: Int, insulation: Int = 0) -> Double {
        let m = Double(mm) / 1_000, more = Double(insulation) / 1_000 / 0.042
        switch kind {
        // Несъёмная опалубка: бетон 150 мм, остальное — пенополистирол; панель и каркас — почти один утеплитель.
        case "icf": return max(0.05, m - 0.15) / 0.04 + 0.23 + more
        case "sip": return max(0.05, m - 0.024) / 0.041 + 0.2 + more
        case "frame": return m / 0.047 + 0.25 + more
        default: return m / (lambda[kind] ?? 0.2) + 0.16 + more
        }
    }

    /// `gsop` — градусо‑сутки города; `gas` — газ или электричество. Тарифы — обычные, как в энергоаудите.
    static func season(length: Double, width: Double, heights: [Double], wall r: Double, warmRoof: Bool, gsop: Double, gas: Bool,
                       gasPrice: Double = 8.5, electricityPrice: Double = 6.5) -> Double {
        let floors = Double(heights.count), spot = length * width, tall = heights.reduce(0, +)
        guard spot > 0, tall > 0, r > 0 else { return 0 }
        let windows = spot * floors * 0.14, walls = max(0, 2 * (length + width) * tall - windows - 2.1)
        func kWh(_ area: Double, _ r: Double) -> Double { area / r * gsop * 24 / 1_000 }
        let shell = kWh(walls, r) + kWh(windows, 0.55) + kWh(spot, warmRoof ? 5 : 1.5) + kWh(spot, 3.2) * 0.6
        let air = 0.34 * 0.5 * spot * tall * 0.85 * gsop * 24 / 1_000
        let heat = shell + air
        return gas ? heat / 0.92 / 9.3 * gasPrice : heat * electricityPrice
    }
}
