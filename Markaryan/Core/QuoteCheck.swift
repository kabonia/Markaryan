import Foundation

// MARK: - Проверка сметы мастера: прочитанная смета против цен города. Чтение и поиск цен — два отдельных платных шага,
// поэтому каждый сохраняется сразу: прочитали — уже на диске, нашли цены — дописали. Сервер ищет цены не больше чем
// по 40 позициям за раз: сначала сверяем самые дорогие, остальные честно числятся «не сверяли», а не «цену не нашли».
// Запросы и хранение — SavedResults+App.swift. Только Foundation (Tests/SavedResults).

struct QuoteLine: Codable, Hashable {
    var name: String
    /// work или material.
    var kind: String
    var unit: String
    var quantity: Double
    /// За единицу; у скидки — с минусом, 0 — в смете цены нет («включено», «по договорённости»).
    var price: Double
    /// Вид работы по‑русски («плитка», «стяжка»): по нему считаем объёмы, на каком бы языке ни была смета. nil — прежняя проверка.
    var what: String?

    /// Одна и та же работа в двух комнатах — одна цена рынка.
    var key: String { FoundPrices.key(name, unit) }
    var total: Double { quantity * price }

    init(name: String, kind: String, unit: String, quantity: Double, price: Double, what: String? = nil) {
        self.what = what
        self.name = name
        self.kind = kind
        self.unit = unit
        self.quantity = quantity
        self.price = price
    }

    private enum CodingKeys: String, CodingKey { case name, kind, unit, quantity, price, what }

    /// Ответ ИИ не всегда строгий: число строкой, пропущенное количество. Прочитанная строка не должна теряться.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let title = ((try? c.decode(String.self, forKey: .name)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "line without name") }
        name = title
        kind = (try? c.decode(String.self, forKey: .kind)) == "work" ? "work" : "material"
        unit = ((try? c.decode(String.self, forKey: .unit)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = LooseNumber.read(c, .quantity, signed: true) ?? 1, each = LooseNumber.read(c, .price, signed: true) ?? 0
        // Скидку пишут и минусом у количества: «−1 × 10 000» — минус остаётся у цены, иначе она прибавится к итогу.
        quantity = abs(amount)
        price = amount < 0 ? -abs(each) : each
        what = try? c.decode(String.self, forKey: .what)
    }
}

/// Смета, прочитанная с фото или PDF.
struct QuoteReading: Codable, Hashable {
    var contractor: String?
    var total: Double?
    var lines: [QuoteLine]
    var possiblyMissing: [String]?
    /// Вид каждой забытой работы по‑русски, в том же порядке: по нему цена.
    var missingWorks: [String]?
    var notes: String?
    /// На сколько рублей «Итого» сметы больше своих строк (меньше — с минусом); nil — сошлось или сверять нечего.
    var mismatch: Double?
    /// Номера строк, которые второе чтение увидело иначе.
    var differs: [Int]?
    /// Ответ оборвался: конца сметы нет.
    var truncated: Bool?

    init(contractor: String? = nil, total: Double? = nil, lines: [QuoteLine], possiblyMissing: [String]? = nil, missingWorks: [String]? = nil, notes: String? = nil, truncated: Bool? = nil) {
        self.missingWorks = missingWorks
        self.truncated = truncated
        self.contractor = contractor
        self.total = total
        self.lines = lines
        self.possiblyMissing = possiblyMissing
        self.notes = notes
    }

    private enum CodingKeys: String, CodingKey { case contractor, total, lines, possiblyMissing, missingWorks, notes, truncated, mismatch, differs }
    private struct Soft: Decodable {
        let line: QuoteLine?
        init(from decoder: Decoder) throws { line = try? QuoteLine(from: decoder) }
    }
    /// Забытая работа: название и вид; в прежних записях — просто строка.
    private struct Missing: Decodable {
        var name = "", what = ""
        private enum Keys: String, CodingKey { case name, what }
        init(from decoder: Decoder) throws {
            if let c = try? decoder.container(keyedBy: Keys.self) {
                name = (try? c.decode(String.self, forKey: .name)) ?? ""
                what = (try? c.decode(String.self, forKey: .what)) ?? ""
            } else { name = try decoder.singleValueContainer().decode(String.self) }
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            (try? c.decode(String.self, forKey: key))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        contractor = text(.contractor).flatMap { $0.isEmpty ? nil : $0 }
        total = LooseNumber.read(c, .total).flatMap { $0 > 0 ? $0 : nil }
        let read = ((try? c.decode([Soft].self, forKey: .lines)) ?? []).map(\.line)
        lines = read.compactMap { $0 }
        mismatch = LooseNumber.read(c, .mismatch, signed: true)
        // Номера — по строкам ответа, а нечитаемые из них выброшены.
        let kept = read.indices.filter { read[$0] != nil }
        differs = (try? c.decode([Int].self, forKey: .differs))?.compactMap { kept.firstIndex(of: $0) }
        let missing = (try? c.decode([Missing].self, forKey: .possiblyMissing))?.filter { !$0.name.isEmpty }
        possiblyMissing = missing?.map(\.name)
        missingWorks = (try? c.decode([String].self, forKey: .missingWorks)) ?? missing?.map(\.what)
        notes = text(.notes)
        truncated = try? c.decode(Bool.self, forKey: .truncated)
    }

    // MARK: Запрос

    /// Больше снимков за раз ИИ не читает.
    static let maxPages = 4
    /// Знаков из файла Excel или Word: сотни строк сметы.
    static let maxWords = 60_000

    static let system = """
    Ты — опытный сметчик. На фото — смета или коммерческое предложение подрядчика (ремонт, стройка). Перепиши каждую строку:
    название работы или материала, вид (work/material), единицу (м², м, шт, м³, т, компл.), количество и цену за единицу в рублях.
    Если указана только сумма — цена = сумма / количество. Скидку пиши отдельной строкой с отрицательной ценой. Цены в строке нет
    («включено», «по договорённости») — ставь 0. Итоги разделов строками не пиши. Итог сметы — в total, название фирмы — в contractor.
    В possiblyMissing перечисли 3–8 обычных для такого объёма работ позиций, которых нет в смете (грунтовка, вывоз мусора, расходники, демонтаж…).
    what — вид работы из списка схемы, всегда по‑русски; не подходит ни один — «другое».
    Ничего не выдумывай: нечитаемую строку пропусти. Ответ — на языке пользователя.
    """

    static var schema: [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(#"""
        {"type":"object","properties":{
          "contractor":{"type":"string"},
          "total":{"type":"number"},
          "lines":{"type":"array","items":{"type":"object","properties":{
            "name":{"type":"string"},"kind":{"type":"string","enum":["work","material"]},
            "unit":{"type":"string"},"quantity":{"type":"number"},"price":{"type":"number"},
            "what":{"type":"string","enum":["плитка","ламинат","стяжка","наливной пол","штукатурка","шпаклёвка","покраска","обои","потолок","затирка","демонтаж","другое"]}},
            "required":["name","kind","unit","quantity","price","what"]}},
          "possiblyMissing":{"type":"array","items":{"type":"object","properties":{
            "name":{"type":"string"},
            "what":{"type":"string","enum":["вывоз мусора","уборка","гидроизоляция","грунтовка","шпаклёвка","затирка","подложка","демпферная лента","плинтус","электрощит","стяжка","наливной пол","штукатурка","демонтаж","защита пола","доставка и подъём","расходники","другое"]}},
            "required":["name","what"]}},
          "notes":{"type":"string"}},"required":["lines","possiblyMissing"]}
        """#.utf8))) as? [String: Any] ?? [:]
    }
}

/// Перевод, деньги и дата для текстов ядра — даёт приложение (`ResultText.app`), в тестах — свои.
struct ResultText {
    var tr: (String) -> String
    var money: (Double) -> String
    var date: (Date) -> String
}

/// Вердикт по строке: цена мастера против рынка города.
struct QuoteVerdict: Identifiable {
    enum Level: Equatable {
        case over, fair, cheap
        /// Цены разошлись в разы: скорее всего это другая работа, другая единица или в цену входит что-то ещё. Не переплата, а вопрос.
        case odd
        /// Искали — цену не нашли.
        case unknown
        /// Ещё не сверяли.
        case skipped
        /// Сверять нечего: в самой смете у строки нет цены или это скидка.
        case blank
    }

    /// Номер строки в смете.
    let id: Int
    let line: QuoteLine
    let market: MarketEstimateRow?

    /// Обычная цена за единицу.
    var marketUnit: Double? { (market?.hasPrice == true) ? market?.typical : nil }

    var level: Level {
        guard line.price > 0 else { return .blank }
        guard let market else { return .skipped }
        guard let typical = marketUnit, typical > 0 else { return .unknown }
        let high = market.high ?? typical * 1.2, low = market.low ?? typical * 0.85
        if line.price > high * Self.beyond { return .odd }
        if line.price > high * 1.1 { return .over }
        if line.price < low * 0.75 { return .cheap }
        return .fair
    }

    /// Во столько раз дороже самой высокой цены города так не берут — сравнили не то с тем.
    static let beyond = 3.0

    /// Сколько переплата по строке против обычной цены рынка.
    var overpay: Double { level == .over ? max(0, (line.price - (marketUnit ?? line.price)) * line.quantity) : 0 }

    /// О какой цене разумно попросить: посередине между обычной и верхней ценой города, круглая. Совсем обычную просить тоже можно, но
    /// на середину соглашаются чаще. nil — просить не о чем.
    var offer: Double? {
        guard level == .over, let typical = marketUnit else { return nil }
        let middle = (typical + min(market?.high ?? typical * 1.2, line.price)) / 2
        let step: Double = middle >= 3_000 ? 100 : middle >= 1_000 ? 50 : middle >= 100 ? 10 : 1
        let round = (middle / step).rounded() * step
        return round < line.price && round >= typical ? round : typical.rounded()
    }

    /// Самая низкая цена, которую нашли в городе: рядом с обычной она — «хорошая». nil — не нашли или она почти обычная.
    var goodUnit: Double? {
        guard let typical = marketUnit, let low = market?.low, low > 0, low < typical * 0.97 else { return nil }
        return low
    }

    /// На сколько процентов цена мастера выше (или ниже) обычной.
    var percent: Int {
        guard let typical = marketUnit, typical > 0 else { return 0 }
        return Int(min(9_999, max(-100, ((line.price / typical - 1) * 100).rounded())))
    }

    /// Ярлык строки словами.
    func label(_ text: ResultText) -> String {
        switch level {
        case .over: return String(format: text.tr("дороже на %lld %%"), percent)
        case .fair: return text.tr("цена обычная")
        case .cheap: return text.tr("подозрительно дёшево")
        case .odd: return text.tr("в разы дороже — уточните")
        case .unknown: return text.tr("не нашли цену")
        case .skipped: return text.tr("не сверяли")
        case .blank: return text.tr(line.price < 0 ? "скидка" : "цены в смете нет")
        }
    }
}

/// Проверка сметы целиком: страницы, прочитанное и цены. Лежит в SavedResults/quote/<id>/.
struct QuoteCheckRecord: SavedRecord, Hashable {
    static let savedKind = SavedResultKind.quote
    var kind = SavedResultKind.quote
    var id: UUID
    var createdAt: Date
    var object: UUID?
    /// nil — страницы выбраны, а смету ещё не прочитали.
    var reading: QuoteReading?
    /// nil — цены города ещё не искали.
    var prices: FoundPrices?
    /// Снимки страниц в папке проверки.
    var pages: [String]
    /// Текст сметы из Excel или Word; прочитали — больше не нужен.
    var words: String?
    /// Который раз читаем: см. `SavedResults.request`.
    var attempt: Int

    init(id: UUID = UUID(), createdAt: Date = Date(), object: UUID? = nil, reading: QuoteReading? = nil, prices: FoundPrices? = nil,
         pages: [String] = [], attempt: Int = 0) {
        self.id = id
        self.createdAt = createdAt
        self.object = object
        self.reading = reading
        self.prices = prices
        self.pages = pages
        self.attempt = attempt
    }

    private enum CodingKeys: String, CodingKey { case kind, id, createdAt, object, reading, prices, pages, words, attempt }

    /// Обязателен только номер: запись прежней или будущей версии открывается с тем, что в ней есть.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), createdAt: (try? c.decode(Date.self, forKey: .createdAt)) ?? .distantPast,
                  object: try? c.decode(UUID.self, forKey: .object), reading: try? c.decode(QuoteReading.self, forKey: .reading),
                  prices: try? c.decode(FoundPrices.self, forKey: .prices), pages: (try? c.decode([String].self, forKey: .pages)) ?? [],
                  attempt: (try? c.decode(Int.self, forKey: .attempt)) ?? 0)
        words = try? c.decode(String.self, forKey: .words)
    }

    var isDraft: Bool { reading == nil }
    var lines: [QuoteLine] { reading?.lines ?? [] }

    // MARK: Вывод

    /// Строки сметы и как о каждой спросить рынок. «Плинтус, м» бывает и материалом, и работой, а цены у них разные: работу
    /// тогда так и называем, иначе её сравнили бы с ценой материала.
    private var items: [(line: QuoteLine, ask: PriceAsk)] {
        let goods = Set(lines.filter { $0.kind != "work" }.map(\.key))
        return lines.map { line in
            let name = line.kind == "work" && goods.contains(line.key) ? line.name + " — работа" : line.name
            return (line, PriceAsk(name: name, kind: line.kind, unit: line.unit, quantity: line.quantity))
        }
    }

    var verdicts: [QuoteVerdict] {
        items.enumerated().map { QuoteVerdict(id: $0.offset, line: $0.element.line, market: prices?.entries[$0.element.ask.key]?.row) }
    }

    /// Сначала завышенные (по размеру переплаты), потом подозрительно дешёвые и непохожие, остальное — как в смете.
    var ranked: [QuoteVerdict] {
        func rank(_ v: QuoteVerdict) -> Int {
            switch v.level {
            case .over: return 0
            case .cheap: return 1
            case .odd: return 2
            case .fair: return 3
            case .unknown: return 4
            case .skipped: return 5
            case .blank: return 6
            }
        }
        return verdicts.sorted {
            let a = rank($0), b = rank($1)
            if a != b { return a < b }
            return $0.overpay != $1.overpay ? $0.overpay > $1.overpay : $0.id < $1.id
        }
    }

    private var linesTotal: Double { max(0, lines.reduce(0) { $0 + $1.total }) }

    /// Итог сметы: какой в ней написан. Меньше половины суммы строк — прочитан не тот итог (раздел, аванс): берём строки.
    var quoteTotal: Double {
        guard let total = reading?.total, total >= linesTotal / 2 else { return linesTotal }
        return total
    }

    /// На сколько рублей строки не сходятся с «Итого»; nil — сошлись. Разница ровно в налог — не ошибка: его пишут только в итоге.
    var gap: Double? {
        guard let gap = reading?.mismatch, abs(gap) >= 1, linesTotal > 0 else { return nil }
        return [5, 7, 9, 10, 13, 20, 21, 22].contains { abs(gap / linesTotal * 100 - $0) < 0.05 } ? nil : gap
    }

    /// Строки, которые при этом стоит проверить.
    var doubtful: Set<Int> { gap == nil ? [] : Set(reading?.differs ?? []) }

    /// Похоже, прочитали не всё (русский ключ): ответ оборвался или строки не дотягивают до «Итого» в самой смете.
    var partial: String? {
        guard let reading, linesTotal > 0 else { return nil }
        // Забытые работы ИИ пишет последними и всегда: нет их — ответ оборвался на строках.
        if reading.truncated == true || reading.possiblyMissing == nil { return "Прочитали не всё. Проверьте смету по одной странице." }
        guard gap == nil, let total = reading.total, linesTotal < total * 0.98 else { return nil }
        // Налог сверху бывает только в «Итого», отдельной строкой его не пишут.
        let more = total / linesTotal - 1
        guard ![5, 7, 9, 10, 13, 20, 21, 22].contains(where: { abs(more * 100 - $0) <= 1 }) else { return nil }
        return "Строк вышло меньше, чем «Итого» в смете. Все ли страницы на снимках?"
    }

    /// Переплата по завышенным строкам, до рубля.
    var exactOverpay: Double { verdicts.reduce(0) { $0 + $1.overpay } }

    /// Переплата для человека: цены рынка примерные, поэтому круглая — 123 456 → 123 000.
    var overpay: Double {
        let exact = exactOverpay
        let step: Double = exact >= 100_000 ? 1_000 : exact >= 10_000 ? 100 : exact >= 1_000 ? 10 : 1
        return (exact / step).rounded() * step
    }

    /// Та же смета, если завышенные строки сделать по обычной цене. `quoteTotal` − `overpay` — цифры на экране сходятся.
    var usualTotal: Double { max(0, quoteTotal - overpay) }

    func count(_ level: QuoteVerdict.Level) -> Int { verdicts.filter { $0.level == level }.count }
    /// Строки, которым нашлась цена рынка.
    var comparedCount: Int { count(.over) + count(.fair) + count(.cheap) }

    /// Чем кончилась проверка.
    enum Outcome: Equatable {
        /// Смету ещё не прочитали: связь пропала, приложение закрыли.
        case unread
        /// Прочитали, а цены ещё не искали.
        case unchecked
        case over(Double)
        /// Переплаты не видно; `all` — сверили всё, и цены нашлись хотя бы для половины суммы: иначе «цены обычные» — слишком
        /// смело.
        case fair(all: Bool)
        /// Ни одной цены рынка не нашлось.
        case nothing
        /// В самой смете нет ни одной цены за единицу — искать нечего.
        case noPrices
    }

    var outcome: Outcome {
        guard reading != nil else { return .unread }
        let all = askCount, left = waiting.count
        if all == 0 { return .noPrices }
        if left == all { return .unchecked }
        if overpay > 0 { return .over(overpay) }
        return comparedCount == 0 ? .nothing : .fair(all: left == 0 && checkedShare >= 0.5 && count(.odd) == 0)
    }

    /// Чья смета: фирма из сметы или «Смета мастера».
    func title(_ text: ResultText) -> String { reading?.contractor ?? text.tr("Смета мастера") }

    /// Вывод одной строкой: первым и крупно на экране, второй строкой — в списке проверок.
    func headline(_ text: ResultText) -> String {
        switch outcome {
        case .unread: return text.tr("Смету ещё не прочитали")
        case .unchecked: return text.tr("Цены ещё не сверяли")
        case .over(let sum): return String(format: text.tr("Переплата ≈ %@"), text.money(sum))
        case .fair(let all): return text.tr(all ? "Цены обычные — переплаты не нашли" : "Пока переплаты не видно")
        case .nothing: return text.tr("Цен по этим строкам не нашли — сравнить не с чем")
        case .noPrices: return text.tr("В смете нет цен — сверять нечего")
        }
    }

    /// Сколько сверили: «Сверили 40 из 100 позиций — это 92 % суммы сметы». Позиция, которой цену не нашли, не сверена.
    /// nil — сверять ещё не начинали, ни одной цены не нашли или сверили всё.
    func progress(_ text: ResultText) -> String? {
        let all = asks, found = all.filter { prices?.entry($0)?.row.hasPrice == true }.count
        guard found > 0, found < all.count else { return nil }
        return String(format: text.tr("Сверили %lld из %lld позиций — это %lld %% суммы сметы"), found, all.count, Int((checkedShare * 100).rounded(.down)))
    }

    // MARK: Что ещё сверить

    /// Все позиции с ценой — одинаковые одной строкой, самые дорогие первыми: на них и бывает переплата.
    private var asks: [PriceAsk] {
        let priced = items.filter { $0.line.price > 0 }
        var sums: [String: Double] = [:]
        for item in priced { sums[item.ask.key, default: 0] += item.line.total }
        return FoundPrices.unique(priced.map(\.ask))
            .enumerated().sorted { a, b in
                let x = sums[a.element.key] ?? 0, y = sums[b.element.key] ?? 0
                return x != y ? x > y : a.offset < b.offset
            }
            .map(\.element)
    }

    /// Разных позиций с ценой в смете.
    var askCount: Int { asks.count }
    /// Позиции, которых ещё не сверяли.
    var waiting: [PriceAsk] { prices.map { $0.missing(in: asks) } ?? asks }

    /// Что искать следующим запросом: сервер берёт не больше `FoundPrices.batch` позиций. Другой город — всё сначала.
    func nextBatch(city: String? = nil, limit: Int = FoundPrices.batch) -> [PriceAsk] {
        if let city, let prices, !prices.isFor(city) { return Array(asks.prefix(limit)) }
        return Array(waiting.prefix(limit))
    }

    /// «Обновить цены»: самые старые, среди них — самые дорогие.
    func refreshBatch(city: String? = nil, limit: Int = FoundPrices.batch) -> [PriceAsk] {
        guard let prices, city.map(prices.isFor) ?? true else { return nextBatch(city: city, limit: limit) }
        return prices.oldest(in: asks, limit: limit)
    }

    /// Дописать найденное.
    mutating func merge(_ asked: [PriceAsk], _ found: MarketEstimate, at date: Date = Date()) {
        var all = prices ?? FoundPrices(city: found.city)
        all.merge(asked, found.items, city: found.city, at: date)
        prices = all
    }

    /// Доля суммы сметы, которой нашлась цена рынка, 0…1.
    var checkedShare: Double {
        let priced = verdicts.filter { $0.level != .blank }
        let all = priced.reduce(0) { $0 + $1.line.total }
        guard all > 0 else { return 0 }
        return priced.reduce(0) { $0 + ($1.marketUnit == nil ? 0 : $1.line.total) } / all
    }

    /// Ключ чтения: повтор после обрыва связи или закрытия приложения сервер отдаёт без второй оплаты.
    var readKey: String { SavedResults.request(.quote, id, attempt: attempt) }

    /// Все проверки, свежие первыми.
    static func all() -> [QuoteCheckRecord] { SavedResults.list(QuoteCheckRecord.self).sorted { $0.createdAt > $1.createdAt } }

    // MARK: Лист и письмо

    /// Строки листа, как у мастера. Смета длинная — сначала только те, о которых есть что сказать.
    func sheet(all: Bool, limit: Int = 12) -> [QuoteVerdict] {
        let rows = verdicts
        guard !all, rows.count > limit else { return rows }
        let doubtful = doubtful
        let loud = rows.filter { [.over, .cheap, .odd].contains($0.level) || doubtful.contains($0.id) }
        return Array((loud.isEmpty ? rows : loud).prefix(limit))
    }

    /// Похоже на одно и то же, посчитанное дважды: «Грунтовка стен» и «Грунтовка под штукатурку» на те же 46 м² по той же цене.
    /// Одинаковое название — это, скорее, две комнаты, поэтому его не трогаем. Только вопрос, в переплату не идёт.
    var doubles: [(QuoteLine, QuoteLine)] {
        func stem(_ name: String) -> String? {
            guard let word = name.lowercased().split(whereSeparator: { !$0.isLetter }).first, word.count >= 6 else { return nil }
            return String(word.prefix(6))
        }
        var out: [(QuoteLine, QuoteLine)] = [], used: Set<Int> = []
        for (i, a) in lines.enumerated() where a.price > 0 && !used.contains(i) {
            guard let head = stem(a.name) else { continue }
            for j in lines.indices.dropFirst(i + 1) where !used.contains(j) {
                let b = lines[j]
                guard b.kind == a.kind, b.unit == a.unit, b.price == a.price, b.quantity == a.quantity, b.key != a.key, stem(b.name) == head else { continue }
                out.append((a, b))
                used.formUnion([i, j])
                break
            }
        }
        return out
    }

    /// Каким тоном писать мастеру.
    enum Tone: String, CaseIterable { case plain, soft, short }

    /// Письмо мастеру: о какой цене просим, что похоже на повтор, что входит в дешёвую цену, что забыли. Коротко — только главное, без
    /// списка. nil — спрашивать не о чем.
    func letter(_ text: ResultText, tone: Tone = .plain) -> String? {
        let tr = text.tr, all = ranked, brief = tone == .short
        var asks: [String] = []
        for verdict in all.filter({ $0.level == .over }).prefix(brief ? 3 : 6) {
            let unit = verdict.line.unit.isEmpty ? "" : "/" + verdict.line.unit
            let his = text.money(verdict.line.price) + unit, usual = text.money(verdict.marketUnit ?? 0) + unit
            let wish = text.money(verdict.offer ?? verdict.marketUnit ?? 0)
            let words: String
            switch tone {
            case .plain: words = "%@: у вас %@, по городу около %@. Сделаем по %@?"
            case .soft: words = "%@: у вас %@, в городе встречается около %@. Получится по %@?"
            case .short: words = "%@: у вас %@, по городу %@. Сделаем по %@?"
            }
            asks.append(String(format: tr(words), verdict.line.name, his, usual, wish))
        }
        if !brief {
            for pair in doubles.prefix(3) { asks.append(String(format: tr("«%@» и «%@» — это не одно и то же дважды?"), pair.0.name, pair.1.name)) }
        }
        let odd = all.filter { $0.level == .cheap || $0.level == .odd }
        for verdict in odd.prefix(brief ? 1 : 4) { asks.append(String(format: tr("%@: что входит в эту цену?"), verdict.line.name)) }
        if let missing = reading?.possiblyMissing, !missing.isEmpty {
            let list = missing.prefix(brief ? 3 : 5).map { $0.prefix(1).lowercased() + $0.dropFirst() }.joined(separator: ", ")
            asks.append(String(format: tr("Входит ли это в цену: %@?"), list))
        }
        if asks.isEmpty, brief, let pair = doubles.first { asks.append(String(format: tr("«%@» и «%@» — это не одно и то же дважды?"), pair.0.name, pair.1.name)) }
        guard !asks.isEmpty else { return nil }
        if brief { return ([tr("Здравствуйте! По смете:")] + asks + [tr("Спасибо!")]).joined(separator: "\n") }
        let soft = tone == .soft
        let hello = tr(soft ? "Здравствуйте! Спасибо за подробную смету. Подскажите, пожалуйста:" : "Здравствуйте! По смете есть вопросы.")
        let bye = tr(soft ? "Хочется работать с вами, поэтому уточняем заранее. Спасибо!" : "Ответьте, пожалуйста, и договоримся о начале.")
        return ([hello] + asks.enumerated().map { "\($0.offset + 1). " + $0.element } + [bye]).joined(separator: "\n")
    }

    // MARK: Разбор текстом

    /// Письмо мастеру: итог, завышенные строки со ссылками на цены, что уточнить и что забыли.
    func report(_ text: ResultText) -> String {
        let tr = text.tr, all = ranked
        var out = [tr("Проверка сметы") + (reading?.contractor.map { " · " + $0 } ?? "")]
        if case .over = outcome {
            let city = prices.map(\.city).flatMap { $0.isEmpty ? nil : " (" + $0 + ")" } ?? ""
            out.append(String(format: tr("В смете %@, обычно %@"), text.money(quoteTotal), text.money(usualTotal)) + city)
        } else {
            out.append(String(format: tr("В смете %@"), text.money(quoteTotal)))
        }
        out.append(headline(text))
        if let progress = progress(text) { out.append(progress) }

        func section(_ title: String, _ level: QuoteVerdict.Level, link: Bool) {
            let rows = all.filter { $0.level == level }
            guard !rows.isEmpty else { return }
            out += ["", tr(title)]
            for v in rows {
                let price: String = text.money(v.line.price) + (v.line.unit.isEmpty ? "" : "/" + v.line.unit)
                let usual: String = String(format: tr("обычно %@"), text.money(v.marketUnit ?? 0))
                out.append("• \(v.line.name): \(price), \(usual) (\(v.label(text)))")
                if link, let url = v.market?.sources?.first(where: { !$0.url.isEmpty })?.url { out.append("  " + url) }
            }
        }
        section("Дороже обычного", .over, link: true)
        section("Подозрительно дёшево — что входит в цену?", .cheap, link: false)
        section("В разы дороже — это та же работа?", .odd, link: false)
        if let missing = reading?.possiblyMissing, !missing.isEmpty {
            out += ["", tr("Возможно, забыли")] + missing.map { "• " + $0 }
        }
        if let since = prices?.since() {
            out += ["", String(format: tr("Обычная цена — по предложениям магазинов и мастеров города, %@."), text.date(since))]
        }
        return out.joined(separator: "\n")
    }
}
