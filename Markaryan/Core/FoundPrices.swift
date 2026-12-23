import Foundation

// MARK: - Найденные за кредиты цены города: живут дольше экрана и не покупаются дважды. Цена — за единицу: количество
// поменялось — сумма пересчитывается сама и бесплатно, искать нужно только новые позиции. Ими пользуются проверка сметы
// мастера (QuoteCheck.swift), материалы комнаты и калькуляторы; подойдут любому списку «название, единица, количество».
// Строка рынка MarketEstimateRow описана у сметы (Views/MarketEstimateView.swift). Только Foundation (Tests/SavedResults).

/// Позиция, цену которой ищем: название и единица — ровно как уходят на сервер.
struct PriceAsk: Codable, Hashable {
    var name: String
    /// work или material.
    var kind: String
    var unit: String
    var quantity: Double

    var key: String { FoundPrices.key(name, unit) }

    init(name: String, kind: String, unit: String, quantity: Double) {
        self.name = name
        self.kind = kind
        self.unit = unit
        self.quantity = quantity
    }

    /// Материал комнаты: что продают упаковками — в упаковках («Клей (мешок 25 кг)», 4 шт), остальное — в своих единицах.
    init(material name: String, unit: String, quantity: Double, packs: Int?, pack: String?) {
        if let packs, let pack, !pack.isEmpty {
            self.init(name: "\(name) (\(pack))", kind: "material", unit: "шт", quantity: Double(packs))
        } else {
            self.init(name: name, kind: "material", unit: unit, quantity: quantity)
        }
    }

    /// Позиция из тела запроса, который уже ушёл.
    init?(request item: [String: Any]) {
        guard let name = item["name"] as? String, !name.isEmpty else { return nil }
        let quantity = item["quantity"] as? Double ?? (item["quantity"] as? NSNumber)?.doubleValue ?? 0
        self.init(name: name, kind: item["kind"] as? String ?? "material", unit: item["unit"] as? String ?? "", quantity: quantity)
    }

    /// Материалы расчёта: «Плитка: Мешки клея» — без названия калькулятора поиск не поймёт, о чём речь.
    static func calculator(_ kind: CalculationKind, _ result: CalculationResult) -> [PriceAsk] {
        result.purchasableLines(for: kind).map {
            PriceAsk(name: "\(kind.title): \($0.label)", kind: "material", unit: $0.unit, quantity: ($0.value * 10).rounded() / 10)
        }
    }
}

struct FoundPrices: Codable, Hashable {
    /// Столько позиций сервер ищет за один раз (BillingCenter.priceItemsLimit).
    static let batch = 40

    /// Ответ на одну позицию.
    struct Entry: Codable, Hashable {
        /// Строка рынка; не нашли — с `missing`.
        var row: MarketEstimateRow
        /// Когда нашли эту цену.
        var at: Date
        /// Когда искали в последний раз. Новая попытка цену не нашла — прежняя остаётся, но эта позиция уже не «самая старая».
        var tried: Date?
        var lastTry: Date { max(at, tried ?? at) }
    }

    /// Город этих цен.
    var city: String
    /// Ключ позиции → ответ; ключа нет — позицию ещё не искали.
    private(set) var entries: [String: Entry] = [:]

    init(city: String) { self.city = city }

    private enum CodingKeys: String, CodingKey { case city, entries }
    private struct Soft: Decodable {
        let entry: Entry?
        init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
    }

    /// Одна нечитаемая строка не стоит остальных: за них заплачено.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        city = (try? c.decode(String.self, forKey: .city)) ?? ""
        entries = ((try? c.decode([String: Soft].self, forKey: .entries)) ?? [:]).compactMapValues(\.entry)
    }

    static func key(_ name: String, _ unit: String) -> String { plain(name) + "|" + plain(unit) }
    private static func plain(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// Цены этого города? Пустой город — ещё ничего не искали.
    func isFor(_ other: String) -> Bool { Self.plain(city) == Self.plain(other) }

    // MARK: Чтение

    func entry(_ item: PriceAsk) -> Entry? { entries[item.key] }

    /// Строка рынка для позиции — с её нынешними названием и количеством.
    func row(_ item: PriceAsk) -> MarketEstimateRow? {
        guard var row = entries[item.key]?.row else { return nil }
        row.name = item.name
        row.quantity = item.quantity
        return row
    }

    /// «Цены от 12 мая»: дата самой старой из найденных цен; ни одной не нашли — когда искали. nil — ещё не искали.
    func since(_ items: [PriceAsk]? = nil) -> Date? {
        let found: [Entry] = items.map { list in list.compactMap { entries[$0.key] } } ?? Array(entries.values)
        return found.filter(\.row.hasPrice).map(\.at).min() ?? found.map(\.at).min()
    }

    /// Когда искали в последний раз — место в списке «Мои файлы».
    var touched: Date? { entries.values.map(\.lastTry).max() }

    // MARK: Ответ сервера

    /// Строки ответа идут в порядке запроса; пришло другое число — сверяем по названию. Другой город — прежние цены
    /// уходят: смешивать города нельзя. Новая попытка цену не нашла — остаётся прежняя.
    mutating func merge(_ asked: [PriceAsk], _ found: [MarketEstimateRow], city newCity: String, at date: Date = Date()) {
        if !isFor(newCity) { entries = [:] }
        city = newCity
        for (index, item) in asked.enumerated() {
            let answer: MarketEstimateRow? = found.count == asked.count ? found[index] : found.first { Self.sameName($0.name, item.name) }
            var row = answer ?? Self.none(item)
            if !row.hasPrice, var old = entries[item.key], old.row.hasPrice {
                old.tried = date
                entries[item.key] = old
                continue
            }
            row.kind = item.kind
            if (row.unit ?? "").isEmpty { row.unit = item.unit }
            entries[item.key] = Entry(row: row, at: date, tried: nil)
        }
    }

    // MARK: Что искать

    /// Чего ещё не искали: одинаковые позиции — один раз (количества складываются), в прежнем порядке.
    func missing(in items: [PriceAsk]) -> [PriceAsk] { Self.unique(items).filter { entries[$0.key] == nil } }

    /// Что обновить одним запросом: сначала то, чего не искали, потом самые старые цены; при равных — в порядке списка.
    func oldest(in items: [PriceAsk], limit: Int = FoundPrices.batch) -> [PriceAsk] {
        let dated = Self.unique(items).enumerated().map { (place: $0.offset, item: $0.element, at: entries[$0.element.key]?.lastTry ?? .distantPast) }
        return dated.sorted { $0.at != $1.at ? $0.at < $1.at : $0.place < $1.place }.prefix(max(0, limit)).map(\.item)
    }

    /// Одинаковые позиции — одной строкой: за одну и ту же цену не платят дважды.
    static func unique(_ items: [PriceAsk]) -> [PriceAsk] {
        var out: [PriceAsk] = []
        var place: [String: Int] = [:]
        for item in items {
            if let index = place[item.key] {
                out[index].quantity += item.quantity
            } else {
                place[item.key] = out.count
                out.append(item)
            }
        }
        return out
    }

    /// Ключ платного запроса: тот же город, те же позиции, те же прежние цены — тот же ключ, и повтор после обрыва связи
    /// или закрытия приложения сервер отдаёт без второй оплаты. Цены дописали — следующий поиск уже новый.
    /// `owner` — чьи цены (`SavedResults.request`).
    static func requestKey(_ owner: String, city: String, asks: [PriceAsk], after prices: FoundPrices?) -> String {
        let last = prices?.touched.flatMap { Int64(exactly: ($0.timeIntervalSince1970 * 1000).rounded(.down)) } ?? 0
        return owner + ":" + String(hash(([plain(city), String(last)] + asks.map(\.key)).joined(separator: "\n")), radix: 36)
    }

    /// Одинаков на всех запусках приложения — в отличие от `hashValue`.
    fileprivate static func hash(_ text: String) -> UInt64 {
        text.utf8.reduce(1469598103934665603) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }

    private static func none(_ item: PriceAsk) -> MarketEstimateRow {
        MarketEstimateRow(name: item.name, kind: item.kind, unit: item.unit, quantity: item.quantity, low: nil, typical: nil,
                          high: nil, example: nil, sources: nil, missing: true)
    }

    /// Сервер укорачивает длинные названия — сравниваем по началу.
    private static func sameName(_ a: String, _ b: String) -> Bool {
        let x = plain(a), y = plain(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return x == y || (x.count >= 18 && y.hasPrefix(x)) || (y.count >= 18 && x.hasPrefix(y))
    }
}

// MARK: - Цены материалов: комнаты или калькулятора

/// У комнаты живут вместе с ней: набор работ можно менять, купленные цены остаются. У калькулятора — одни на все его
/// расчёты: другие размеры дают другую сумму, а платить снова не нужно.
struct MaterialPriceRecord: SavedRecord, Hashable {
    static let savedKind = SavedResultKind.prices
    var kind = SavedResultKind.prices
    /// Комната; у калькулятора — `owner(calculator:)`.
    var id: UUID
    /// Название комнаты или калькулятора (русский ключ).
    var title: String
    /// Вид калькулятора (`CalculationKind`); nil — комната.
    var calculator: String?
    var prices: FoundPrices

    init(id: UUID, title: String, calculator: String? = nil, prices: FoundPrices) {
        self.id = id
        self.title = title
        self.calculator = calculator
        self.prices = prices
    }

    init(calculator kind: CalculationKind, prices: FoundPrices) {
        self.init(id: Self.owner(calculator: kind), title: kind.title, calculator: kind.rawValue, prices: prices)
    }

    /// Новая запись по номеру хозяина: калькулятор узнаём, название комнаты знает сама комната.
    init(owner id: UUID, city: String) {
        let kind = CalculationKind.allCases.first { Self.owner(calculator: $0) == id }
        self.init(id: id, title: kind?.title ?? "", calculator: kind?.rawValue, prices: FoundPrices(city: city))
    }

    /// Номер записи калькулятора: у одного вида — всегда один и тот же.
    static func owner(calculator kind: CalculationKind) -> UUID {
        let digits = String(String(FoundPrices.hash(kind.rawValue), radix: 16).suffix(12))
        let tail = String(repeating: "0", count: 12 - digits.count) + digits
        return UUID(uuidString: "CA1C0000-0000-4000-8000-" + tail) ?? UUID()
    }

    /// Хозяина у цен нет: они переезжают в другой объект и удаляются вместе с комнатой.
    var object: UUID? { nil }
    var isDraft: Bool { false }

    private enum CodingKeys: String, CodingKey { case kind, id, title, calculator, prices }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), title: (try? c.decode(String.self, forKey: .title)) ?? "",
                  calculator: try? c.decode(String.self, forKey: .calculator), prices: try c.decode(FoundPrices.self, forKey: .prices))
    }
}

/// Нынешний список материалов против купленных цен.
struct MaterialPriceFit {
    /// Строки с ценами (или с пометкой «не нашли») — по нынешним количествам.
    let rows: [MarketEstimateRow]
    /// Новые материалы: их цен ещё не искали.
    let missing: [PriceAsk]
    let city: String
    /// «Цены от 12 мая» — самая старая из показанных.
    let since: Date?

    init(_ prices: FoundPrices, items: [PriceAsk]) {
        let items = FoundPrices.unique(items.filter { $0.quantity > 0 })
        rows = items.compactMap { prices.row($0) }
        missing = prices.missing(in: items)
        city = prices.city
        since = rows.isEmpty ? nil : prices.since(items)
    }

    var total: Double { rows.reduce(0) { $0 + $1.total } }
    var low: Double { rows.reduce(0) { $0 + $1.totalLow } }
    var high: Double { rows.reduce(0) { $0 + $1.totalHigh } }
    /// Сколько материалов без цены: искали и не нашли.
    var notFound: Int { rows.filter { !$0.hasPrice }.count }

    /// Тем же видом, что ответ сервера, — для закупки и отправки.
    var estimate: MarketEstimate {
        MarketEstimate(city: city, updatedAt: since.map { ISO8601DateFormatter().string(from: $0) } ?? "", items: rows)
    }
}
