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
        var id: String { work.uuidString + "-" + String(Int(bad.timeIntervalSince1970)) }
    }

    private static let outdoor = ["фасад", "кровл", "крыш", "бетон", "фундамент", "отмостк", "забор", "террас", "дорожк", "сайдинг", "кладк", "газон", "озеленен", "брусчатк", "септик", "транше",
                                  "facade", "façade", "roof", "concrete", "foundation", "fence", "terrace", "deck", "path", "paving", "siding", "masonry", "lawn",
                                  "fachada", "tejado", "cubierta", "hormig", "cimiento", "valla", "terraza", "césped"]
    /// Китайские слова пробелами не разделены: ищем внутри строки.
    private static let outdoorSigns = ["立面", "外墙", "屋顶", "混凝土", "地基", "围栏", "露台"]
    /// «Навеска дверей» и «навесные шкафы» — не навес.
    private static let shed: Set<String> = ["навес", "навеса", "навесу", "навесом", "навесе", "навесы", "навесов"]
    /// Внутри дома погода не мешает, даже если в названии есть «бетон».
    private static let indoor = ["внутр", "комнат", "санузел", "ванн", "кухн", "бетоноконтакт", "гостин", "спальн", "детск", "прихож", "коридор", "кабинет", "кладов", "туалет", "штроб",
                                 "indoor", "interior", "bath", "kitchen", "bedroom", "living", "hallway", "baño", "cocina", "dormitorio", "salón", "室内", "卫生间", "厨房", "卧室", "客厅"]
    /// Работа, которой мешает ветер.
    private static let high = ["фасад", "кровл", "крыш", "сайдинг", "facade", "roof", "siding", "fachada", "tejado", "立面", "外墙", "屋顶"]

    static func isOutdoor(_ item: WorkItem) -> Bool {
        guard item.kind == .work, item.status != .done else { return false }
        let text = plain(item.title + " " + item.place)
        guard !indoor.contains(where: { text.contains($0) }) else { return false }
        // По началу слова: «кладка» — на улице, «укладка» и «прокладка» — нет.
        let words = text.split { !$0.isLetter }.map(String.init)
        return words.contains { word in shed.contains(word) || outdoor.contains { word.hasPrefix($0) } } || outdoorSigns.contains { text.contains($0) }
    }

    /// Почему в этот день на улице не работают.
    static func trouble(_ day: Day, for item: WorkItem) -> Reason? {
        if day.rain >= 1 && day.chance >= 45 || day.rain >= 5 || day.chance >= 75 { return .rain }
        if day.wind >= 40, high.contains(where: { plain(item.title).contains($0) }) { return .wind }
        return day.low < 0 ? .frost : nil
    }

    /// Ближайшая работа, которой помешает погода: сначала самое раннее. `skip` — советы, на которые ответили «Оставить» (`Advice.id`).
    static func advice(_ items: [WorkItem], _ forecast: [Day], skip: Set<String> = [], now: Date = Date(), calendar: Calendar = .current) -> Advice? {
        let today = calendar.startOfDay(for: now)
        let days = forecast.map { (day: calendar.startOfDay(for: $0.date), sky: $0) }.filter { $0.day >= today }.sorted { $0.day < $1.day }
        guard let last = days.last?.day else { return nil }
        for item in items.filter({ isOutdoor($0) }).sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            let start = calendar.startOfDay(for: item.start), end = calendar.startOfDay(for: item.end)
            func trouble(from first: Date, to final: Date) -> (day: Date, reason: Reason)? {
                for one in days where one.day >= first && one.day <= final { if let reason = Self.trouble(one.sky, for: item) { return (one.day, reason) } }
                return nil
            }
            guard let hit = trouble(from: max(start, today), to: end) else { continue }
            let length = calendar.dateComponents([.day], from: start, to: end).day ?? 0
            var advice = Advice(work: item.id, title: item.title, bad: hit.day, reason: hit.reason, to: nil, days: 0)
            guard !skip.contains(advice.id) else { continue }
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
