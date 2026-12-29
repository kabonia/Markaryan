import Foundation

// MARK: - Погода и график: дождь, ветер и мороз против работ на улице
// Прогноз знаем на несколько дней: предлагаем перенести, только если работа попадает на плохой день, а дальше в прогнозе есть
// сухое окно. Окна нет — так и говорим. Проверка — Tests/Works.

struct WorkWeather: Equatable {
    /// День прогноза: осадки мм, вероятность %, ветер км/ч, ночной минимум °C.
    struct Day: Equatable {
        var date: Date
        var rain: Double
        var chance: Double
        var wind: Double
        var low: Double
    }

    enum Reason: String, Equatable, Codable {
        case rain, wind, frost

        /// Русский ключ: «%@ — день недели или «завтра»: «В четверг дождь».
        var title: String {
            switch self {
            case .rain: return "%@: дождь"
            case .wind: return "%@: сильный ветер"
            case .frost: return "%@: мороз"
            }
        }
    }

    struct Advice: Equatable, Codable, Identifiable {
        var work: UUID
        var title: String
        /// День, который мешает.
        var bad: Date
        var reason: Reason
        /// Когда начать; nil — в прогнозе хорошего дня нет или работа уже идёт: укрыть.
        var to: Date?
        /// На сколько дней перенести.
        var days: Int
        var id: String { Self.key(work, reason) + String(Int(bad.timeIntervalSince1970)) }

        fileprivate static func key(_ work: UUID, _ reason: Reason) -> String { work.uuidString + "-" + reason.rawValue + "-" }
    }

    private static let outdoor = ["фасад", "кровл", "крыш", "бетон", "фундамент", "отмостк", "забор", "террас", "дорожк", "сайдинг", "кладк", "газон", "озеленен", "брусчатк", "септик", "транше",
                                  "facade", "façade", "roof", "concrete", "foundation", "fence", "terrace", "deck", "path", "paving", "siding", "masonry", "lawn",
                                  "fachada", "tejado", "cubierta", "hormig", "cimiento", "valla", "terraza", "césped"]
    /// Китайские слова пробелами не разделены: ищем внутри строки.
    private static let outdoorSigns = ["立面", "外墙", "屋顶", "混凝土", "地基", "围栏", "露台"]
    /// «Навеска дверей» и «навесные шкафы» — не навес.
    private static let shed: Set<String> = ["навес", "навеса", "навесу", "навесом", "навесе", "навесы", "навесов"]
    /// Внутри дома погода не мешает, даже если в названии есть «бетон».
    private static let indoor = ["внутр", "комнат", "санузел", "ванн", "кухн", "бетоноконтакт", "гостин", "спальн", "детск", "прихож", "коридор", "кабинет", "кладов", "туалет", "штроб", "резк", "сверлен",
                                 "indoor", "interior", "bath", "kitchen", "bedroom", "living", "hallway", "baño", "cocina", "dormitorio", "salón", "室内", "卫生间", "厨房", "卧室", "客厅"]
    /// Работа, которой мешает ветер.
    private static let high = ["фасад", "кровл", "крыш", "сайдинг", "facade", "façade", "roof", "siding", "fachada", "tejado"]
    private static let highSigns = ["立面", "外墙", "屋顶"]
    /// Мороз портит раствор, клей и краску; забор, крышу и траншею — нет.
    private static let wet = ["фасад", "бетон", "фундамент", "отмостк", "кладк", "штукатур", "стяжк", "краск", "покрас", "окраск", "плитк", "брусчатк", "facade", "façade", "concrete", "foundation", "masonry", "plaster",
                              "paint", "tile", "tiling", "paving", "fachada", "hormig", "cimiento", "enluc", "pint", "azulej"]
    private static let wetSigns = ["立面", "外墙", "混凝土", "地基", "刷漆", "抹灰", "贴砖"]

    static func isOutdoor(_ item: WorkItem) -> Bool {
        guard item.kind == .work, item.status != .done else { return false }
        let text = plain(item.title + " " + item.place)
        guard !indoor.contains(where: { text.contains($0) }) else { return false }
        return words(text).contains(where: shed.contains) || has(text, outdoor, outdoorSigns)
    }

    /// По началу слова: «кладка» — на улице, «укладка» и «прокладка» — нет.
    private static func has(_ text: String, _ stems: [String], _ signs: [String]) -> Bool {
        words(text).contains { word in stems.contains { word.hasPrefix($0) } } || signs.contains { text.contains($0) }
    }
    private static func words(_ text: String) -> [String] { text.split { !$0.isLetter }.map(String.init) }

    /// Почему в этот день на улице не работают.
    static func trouble(_ day: Day, for item: WorkItem) -> Reason? {
        if day.rain >= 1 && day.chance >= 45 || day.rain >= 5 || day.chance >= 75 { return .rain }
        if day.wind >= 40, has(plain(item.title), high, highSigns) { return .wind }
        return day.low < 0 && has(plain(item.title), wet, wetSigns) ? .frost : nil
    }

    /// На «Оставить» молчим неделю: та же помеха той же работе.
    private static func isLeft(_ work: UUID, _ reason: Reason, _ day: Date, _ skip: Set<String>) -> Bool {
        let key = Advice.key(work, reason)
        return skip.contains { $0.hasPrefix(key) && day.timeIntervalSince1970 < (Double($0.dropFirst(key.count)) ?? 0) + 7 * 86_400 }
    }

    /// Ближайшая работа, которой помешает погода: сначала самое раннее. `skip` — советы, на которые ответили «Оставить» (`Advice.id`).
    static func advice(_ items: [WorkItem], _ forecast: [Day], skip: Set<String> = [], now: Date = Date(), calendar: Calendar = .current) -> Advice? {
        let today = calendar.startOfDay(for: now)
        let days = forecast.map { (day: calendar.startOfDay(for: $0.date), sky: $0) }.filter { $0.day >= today }.sorted { $0.day < $1.day }
        guard let last = days.last?.day else { return nil }
        for item in items.filter({ isOutdoor($0) }).sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            let start = calendar.startOfDay(for: item.start), end = calendar.startOfDay(for: item.end)
            func trouble(from first: Date, to final: Date) -> (day: Date, reason: Reason)? {
                for one in days where one.day >= first && one.day <= final {
                    if let reason = Self.trouble(one.sky, for: item), !isLeft(item.id, reason, one.day, skip) { return (one.day, reason) }
                }
                return nil
            }
            guard let hit = trouble(from: max(start, today), to: end) else { continue }
            let length = calendar.dateComponents([.day], from: start, to: end).day ?? 0
            var advice = Advice(work: item.id, title: item.title, bad: hit.day, reason: hit.reason, to: nil, days: 0)
            // Начатую не двигаем: её укрывают.
            if item.status == .waiting {
                var shift = 1
                while let day = calendar.date(byAdding: .day, value: shift, to: start), day <= last {
                    let final = calendar.date(byAdding: .day, value: length, to: day) ?? day
                    if day >= today, trouble(from: day, to: final) == nil { (advice.to, advice.days) = (day, shift); break }
                    shift += 1
                }
            }
            return advice
        }
        return nil
    }

    private static func plain(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "ё", with: "е") }
}
