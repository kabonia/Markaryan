import Foundation

// MARK: - «Сравнить магазины»: где дешевле купить то, что осталось в «Закупке»
//
// Цена товара в магазине приходит из четырёх мест: поиск по городу, своя цена с сайта или ценника, чеки объекта и цена,
// которая уже стоит у позиции. Здесь — как по ним честно выбрать:
//   • магазин узнаём по адресу сайта и по имени: «Леруа Мерлен» и lemanapro.ru — одно и то же;
//   • фасовки приводим к тому, что действительно придётся купить: 118 кг клея — это 5 мешков по 25 кг или 4 по 30;
//   • магазины сравниваем на одном и том же наборе позиций, «нет цены» — не ноль;
//   • ещё один магазин советуем, только если он сбережёт больше, чем стоит поездка;
//   • мало данных — не советуем, а говорим, чего не хватает.
// Сами цены — Core/ShopPrices.swift, поиск и запись — Core/ShopCompare+App.swift, экран — Views/ShopCompareView.swift.
// Только Foundation: проверяется на Linux (Tests/ShopCompare).

enum ShopRules {
    /// Цена старше — «проверьте».
    static let freshDays = 14
    /// Цена за единицу отличается от обычной во столько раз — ошибка в фасовке, а не находка: в расчёт не берём.
    static let oddFactor = 5.0
    /// «В одном магазине» выбираем из тех, у кого почти столько же позиций, сколько у самого полного.
    static let nearlyFull = 0.8
    /// Ради меньшей выгоды лишний магазин не добавляем: 1 % суммы, но не меньше 500 ₽.
    static let tripShare = 0.01
    static let tripFloor = 500.0
    /// Больше позиций за один поиск сервер не берёт (`BillingCenter.priceItemsLimit`).
    static let searchLimit = 40

    static func isStale(_ date: Date, now: Date) -> Bool { now.timeIntervalSince(date) > Double(freshDays) * 86_400 }
}

// MARK: - Магазин по адресу сайта и по имени

enum ShopNames {
    private struct Chain {
        let shop: Shop
        let sites: [String]
        /// Имена и прежние названия: ищем целыми словами («Леруа Мерлен Краснодар»).
        let names: [String]
        /// Короткие — только если название целиком такое («ОБИ», «WB»).
        var short: [String] = []

        init(_ id: String, _ title: String, sites: [String], names: [String], short: [String] = []) {
            self.shop = Shop(id: id, title: title)
            self.sites = sites
            self.names = names
            self.short = short
        }
    }

    /// Сети. Номера и имена первых восьми — как у ссылок «Где купить» (`StoreSearchLink.builtIn`).
    private static let chains: [Chain] = [
        Chain("lemanapro", "Лемана ПРО", sites: ["lemanapro.ru", "leroymerlin.ru"], names: ["лемана", "lemana", "леруа", "leroy merlin"]),
        Chain("petrovich", "Петрович", sites: ["petrovich.ru"], names: ["петрович", "petrovich"]),
        Chain("vseinstrumenti", "ВсеИнструменты.ру", sites: ["vseinstrumenti.ru"], names: ["всеинструменты", "все инструменты", "vseinstrumenti"]),
        Chain("domlenta", "DOM Лента", sites: ["obi.ru"], names: ["дом лента", "dom лента", "dom lenta"], short: ["оби", "obi"]),
        Chain("yandexmarket", "Яндекс Маркет", sites: ["market.yandex.ru"], names: ["яндекс маркет", "yandex market"], short: ["маркет"]),
        Chain("ozon", "Ozon", sites: ["ozon.ru"], names: ["ozon", "озон"]),
        Chain("wildberries", "Wildberries", sites: ["wildberries.ru", "wb.ru"], names: ["wildberries", "вайлдберриз", "вайлдбериз"], short: ["wb", "вб"]),
        Chain("avito", "Авито", sites: ["avito.ru"], names: ["авито", "avito"]),
        Chain("saturn", "Сатурн", sites: ["saturn.net"], names: ["сатурн"]),
        Chain("baucenter", "Бауцентр", sites: ["baucenter.ru"], names: ["бауцентр", "baucenter"]),
        Chain("maxidom", "Максидом", sites: ["maxidom.ru"], names: ["максидом", "maxidom"]),
        Chain("stroylandiya", "Стройландия", sites: ["stroylandiya.ru"], names: ["стройландия", "stroylandiya"]),
        Chain("megastroy", "Мегастрой", sites: ["megastroy.com"], names: ["мегастрой"]),
        Chain("sdvor", "Строительный двор", sites: ["sdvor.com"], names: ["строительный двор"]),
        Chain("akson", "Аксон", sites: ["akson.ru"], names: ["аксон"]),
    ]

    /// Поисковики — не магазины; на площадках у каждого продавца свой адрес.
    private static let engines: Set<String> = ["yandex.ru", "ya.ru", "google.com", "google.ru", "bing.com", "duckduckgo.com"]
    private static let platforms: Set<String> = ["satom.ru", "tiu.ru", "pulscen.ru", "blizko.ru", "all.biz", "deal.by"]
    private static let secondLevel: Set<String> = ["com.ru", "msk.ru", "spb.ru", "org.ru", "net.ru"]
    private static let noise: Set<String> = ["ооо", "ип", "ао", "магазин", "интернет", "гипермаркет", "официальный", "сайт", "сеть", "ru", "ру", "рф", "com",
                                             "www", "https", "http"]

    /// Магазин: сначала по адресу страницы, потом по имени. `known` — уже известные в этом списке: «Строй‑С», вписанный руками,
    /// и ugstroys.ru из поиска — один магазин. nil — ни имени, ни адреса.
    static func shop(_ title: String, url: String? = nil, known: [Shop] = []) -> Shop? {
        let host = site(url), name = normalized(title)
        if let host, let chain = chains.first(where: { $0.sites.contains { host == $0 || host.hasSuffix("." + $0) } }) { return chain.shop }
        if let chain = chains.first(where: { $0.short.contains(name) || $0.names.contains { holds(name, $0) } }) { return chain.shop }
        let shown = clean(title)
        if let host {
            let id = root(host)
            return known.first { $0.id == id } ?? Shop(id: id, title: shown.isEmpty ? id : shown)
        }
        guard !name.isEmpty else { return nil }
        return known.first { normalized($0.title) == name } ?? Shop(id: name, title: shown)
    }

    /// Адрес сайта сети — чтобы сервер сначала посмотрел там, где цены уже есть; nil — у магазина нет своего сайта.
    static func siteToAsk(_ shop: Shop) -> String? {
        if let chain = chains.first(where: { $0.shop.id == shop.id }) { return chain.sites.first }
        return shop.id.contains(".") && !shop.id.contains(" ") ? shop.id : nil
    }

    /// Имя без кавычек, форм и «интернет‑магазина»: «ООО „Строй‑С“» → «строй с».
    static func normalized(_ title: String) -> String {
        let words = withoutBrackets(title).lowercased().replacingOccurrences(of: "ё", with: "е")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let clean = words.filter { !noise.contains($0) }
        return (clean.isEmpty ? words : clean).joined(separator: " ")
    }

    /// «https://krasnodar.lemanapro.ru/catalogue/…» → «krasnodar.lemanapro.ru»; поисковик или не адрес — nil.
    static func site(_ url: String?) -> String? {
        guard var text = url?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !text.isEmpty else { return nil }
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        var host = String(text.prefix { !"/?#: ".contains($0) })
        if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard host.contains("."), !host.hasPrefix("."), !host.hasSuffix("."), !engines.contains(host) else { return nil }
        return host
    }

    /// Сайт без города в начале: «krd.tesser.ru» → «tesser.ru».
    private static func root(_ host: String) -> String {
        let parts = host.split(separator: ".").map(String.init)
        guard parts.count > 2 else { return host }
        let two = parts.suffix(2).joined(separator: ".")
        if platforms.contains(two) { return host }
        return secondLevel.contains(two) ? parts.suffix(3).joined(separator: ".") : two
    }

    private static func holds(_ text: String, _ name: String) -> Bool { " \(text) ".contains(" \(name) ") }

    private static func withoutBrackets(_ text: String) -> String {
        guard let open = text.firstIndex(of: "("), open > text.startIndex else { return text }
        return String(text[..<open])
    }

    /// Имя для экрана: без скобок и кавычек, не длиннее строки.
    private static func clean(_ title: String) -> String {
        let text = withoutBrackets(title).filter { !"«»\"„“”".contains($0) }.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return text.count > 40 ? String(text.prefix(39)).trimmingCharacters(in: .whitespaces) + "…" : text
    }
}

// MARK: - Сколько ещё купить и что предлагает магазин

/// Позиция, которую ещё нужно купить: сколько, в какой единице и какими упаковками считает список.
struct ShopNeed: Identifiable, Equatable, Sendable {
    let id: UUID
    let key: String
    /// Русский ключ названия — как у позиции.
    let name: String
    /// Единица, к которой приводим фасовки: кг, л, м², м, шт.
    let unit: String
    /// Сколько ещё нужно в этой единице — без округления до мешков списка: у магазина фасовка может быть другой.
    let amount: Double
    let pack: ShoppingPackage?
    /// Подпись упаковки, размер которой не разобрали («рулон»): тогда единица — сама упаковка.
    let packLabel: String?
    /// Цена, которая уже стоит у позиции, — за упаковку или единицу.
    let listPrice: Double?
    let storeName: String?

    /// nil — покупать нечего.
    init?(_ item: ShoppingItem, reserve: Double) {
        let rest = item.remainingCount(reserve: reserve)
        guard item.status != .bought, rest > 1e-9 else { return nil }
        id = item.id
        key = item.key
        name = item.name
        listPrice = item.plannedPrice.flatMap { $0 > 0 ? $0 : nil }
        storeName = item.storeName.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        if let package = item.package, package.size > 0 {
            pack = package
            packLabel = nil
            unit = package.unit
            // Количество, заданное руками, — это упаковки списка.
            let extra = item.takesListReserve ? 1 + min(max(reserve, 0), 1) : 1
            let need = (item.manualCount.map { $0 * package.size } ?? item.quantity * extra) - item.boughtCount * package.size
            amount = need > 1e-9 ? need : rest * package.size
        } else {
            pack = nil
            packLabel = item.fixedPacks == nil ? nil : (item.packLabel ?? "")
            unit = item.fixedPacks == nil ? item.unit : "уп"
            amount = rest
        }
    }

    /// Цена списка за одну единицу — ещё один голос, когда проверяем, не перепутана ли фасовка.
    var listPerUnit: Double? { listPrice.map { $0 / (pack?.size ?? 1) } }

    /// Как покупать по этой цене: какими упаковками, сколько их и сколько выйдет.
    func offer(_ price: ShopPrice, odd: Bool = false, now: Date) -> ShopOffer {
        // Размер упаковки списка неизвестен («рулон») — считаем упаковками.
        var size = packLabel == nil ? price.size : 1, each = price.price
        // Цена названа за килограмм или метр, а продают мешком и коробкой: берём упаковку списка.
        if size == 1, let pack { size = pack.size; each *= pack.size }
        let package: ShoppingPackage?
        if let pack, abs(pack.size - size) < 1e-6 { package = pack }
        else { package = size == 1 ? nil : ShoppingPackage(kind: pack?.kind ?? Self.kind(unit), size: size, unit: unit) }
        let whole = max(1, (amount / size - 1e-6).rounded(.up))
        let count = package == nil && !ShoppingUnits.isCountable(unit) ? amount : whole
        return ShopOffer(price: price, package: package, each: each, count: count, total: count * each,
                         stale: ShopRules.isStale(price.seen, now: now), odd: odd)
    }

    /// Чем продают, если в списке упаковки нет: кабель — бухтой, саморезы — упаковкой.
    private static func kind(_ unit: String) -> ShoppingPackKind {
        switch unit {
        case "кг": return .bag
        case "л": return .canister
        case "м²": return .box
        case "м": return .coil
        default: return .pack
        }
    }
}

/// Предложение магазина на всю нужную позицию.
struct ShopOffer: Identifiable, Equatable, Sendable {
    let price: ShopPrice
    /// Фасовка, которой продаёт магазин; nil — поштучно или на развес.
    let package: ShoppingPackage?
    /// Почём одна упаковка или единица и сколько их взять.
    let each: Double
    let count: Double
    let total: Double
    /// Цене больше двух недель.
    let stale: Bool
    /// Слишком непохожа на остальные: скорее всего, перепутана фасовка. В сравнение не идёт.
    let odd: Bool

    var id: String { price.id }
    var shop: Shop { price.shop }
}

// MARK: - Чеки объекта: где и почём уже брали

/// Строка чека: что, сколько и на какую сумму.
struct ShopReceiptLine: Equatable, Sendable {
    var name: String
    /// nil — количество не разобрали: почём одна штука, не узнать.
    var count: Double?
    /// «шт», «кг», «м» — как напечатано; пусто — не сказано.
    var unit = ""
    var sum: Double

    var each: Double? { count.flatMap { $0 > 0 && sum > 0 ? sum / $0 : nil } }
}

extension ReceiptRecord {
    /// Товары чека: есть, когда чек прочитал ИИ. Пусто — читали только QR, и почём брали, узнаём по всей покупке.
    var shopLines: [ShopReceiptLine] {
        items.map { ShopReceiptLine(name: $0.name, count: $0.count, unit: $0.unit, sum: $0.sum) }
    }
}

enum ShopHistory {
    /// Что говорят чеки: цены, в которых уверены, и похожие строки — о них надо спросить: «это тот же товар?».
    struct Known: Equatable, Sendable {
        var prices: [ShopPrice] = []
        var questions: [ShopPrice] = []
    }

    static func read(_ list: ShoppingList, _ money: ObjectMoney, known: [Shop] = [],
                     lines: (ReceiptRecord) -> [ShopReceiptLine] = { $0.shopLines }) -> Known {
        var found: [String: ShopPrice] = [:], asked: [String: ShopPrice] = [:]
        func keep(_ price: ShopPrice, sure: Bool = true) {
            // «Нет, это другой товар» и убранная цена: снова — только из более нового чека.
            guard price.isSane, !list.shops.isRemoved(price) else { return }
            if sure { if price.seen >= found[price.id]?.seen ?? .distantPast { found[price.id] = price } }
            else if price.seen >= asked[price.id]?.seen ?? .distantPast { asked[price.id] = price }
        }
        let receipts = Dictionary(money.receipts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in list.items where item.boughtCount > 1e-9 {
            let size = item.package?.size ?? 1
            let records = item.purchaseID.map { number in money.spends.filter { $0.purchaseID == number } } ?? []
            let receipt = records.compactMap(\.receiptID).compactMap { receipts[$0] }.first
            guard let paid = receipt.map({ price(of: item, receipt: $0, in: list) }) ?? item.actualPrice else { continue }
            let seen = receipt.map { $0.date ?? $0.createdAt } ?? item.boughtAt ?? item.addedAt
            let onReceipt = receipt.flatMap { check in [check.storeName, records.first { !$0.payee.isEmpty }?.payee ?? ""].first { !$0.isEmpty } }
            if let onReceipt, let shop = ShopNames.shop(onReceipt, known: known) {
                keep(ShopPrice(item: item.key, shop: shop, price: paid, size: size, source: .receipt, seen: seen))
            } else if let shop = ShopNames.shop(item.storeName ?? "", url: item.productURL, known: known) {
                // Чека нет или магазин на нём не назван — где брали, знает сама позиция.
                keep(ShopPrice(item: item.key, shop: shop, price: paid, size: size, source: .paid, seen: seen))
            }
        }
        // Строки чека — точная цена, даже если покупку в закупке не отмечали.
        for receipt in money.receipts where receipt.total > 0 {
            guard let shop = ShopNames.shop(receipt.storeName, known: known) else { continue }
            for line in lines(receipt) {
                guard let paid = line.each else { continue }
                func written(_ item: ShoppingItem) -> (price: ShopPrice, sure: Bool) {
                    let pack = packing(of: line, for: item)
                    let price = ShopPrice(item: item.key, shop: shop, price: paid, size: pack.size, product: line.name, source: .receipt,
                                          seen: receipt.date ?? receipt.createdAt)
                    return (price, pack.sure || looksRight(price, item))
                }
                switch match(line.name, in: list) {
                case .sure(let item):
                    let one = written(item)
                    keep(one.price, sure: one.sure)
                case .maybe(let items):
                    // Уже ответили «да» — строка занята; «нет» — спросим о следующей похожей позиции.
                    guard !list.shops.prices.contains(where: { $0.source == .receipt && $0.shop.id == shop.id && $0.product == line.name }),
                          let next = items.map({ written($0).price }).first(where: { !list.shops.isRemoved($0) }) else { continue }
                    keep(next, sure: false)
                case .none: continue
                }
            }
        }
        let answered = Set(found.keys).union(list.shops.prices.map(\.id))
        return Known(prices: found.values.sorted { $0.id < $1.id },
                     questions: asked.values.filter { !answered.contains($0.id) }.sorted { ($1.seen, $0.id) < ($0.seen, $1.id) })
    }

    /// Почём взяли по чеку: вписанный факт, вся сумма чека за один товар или цена списка, если чек с ней сошёлся.
    private static func price(of item: ShoppingItem, receipt: ReceiptRecord, in list: ShoppingList) -> Double? {
        if let actual = item.actualPrice, actual > 0 { return actual }
        let together = list.items.filter { $0.purchaseID == item.purchaseID && $0.boughtCount > 1e-9 }
        if together.count == 1 { return receipt.total / (item.recordedCount ?? item.boughtCount) }
        let planned = together.reduce(0) { $0 + ($1.effectivePrice ?? 0) * ($1.recordedCount ?? $1.boughtCount) }
        guard let price = item.plannedPrice, planned > 0, abs(planned - receipt.total) <= receipt.total * 0.05 else { return nil }
        return price
    }

    // MARK: Строка чека → позиция

    enum Match: Equatable {
        case sure(ShoppingItem)
        /// Похоже, но не наверняка: самые похожие первыми.
        case maybe([ShoppingItem])
        case none
    }

    /// Какая это позиция закупки: «Клей плит. CM11 25кг» → «Плиточный клей». Числа (3×2,5) обязаны совпасть; похожих две или
    /// общее только одно слово — не решаем сами: чужая цена хуже, чем никакой.
    static func match(_ line: String, in list: ShoppingList) -> Match {
        let words = stems(line), digits = numbers(line)
        let scored = list.items.compactMap { item -> (item: ShoppingItem, share: Double)? in
            let name = ShoppingClassifier.baseName(item.name), need = stems(name)
            guard !need.isEmpty, numbers(name).isSubset(of: digits) else { return nil }
            return (item, Double(need.filter { words.contains($0) }.count) / Double(need.count))
        }
        guard let top = scored.map(\.share).max(), top > 0 else { return .none }
        let best = scored.filter { $0.share >= top - 1e-9 }
        if top >= 0.6, best.count == 1 { return .sure(best[0].item) }
        // Спрашиваем только о товаре из того же отдела: «Плитка» — это не «Плиточный клей».
        let section = ShoppingClassifier.section(for: line)
        let similar = scored.filter { $0.share >= 0.3 && $0.item.section == section }.enumerated()
            .sorted { ($1.element.share, $0.offset) < ($0.element.share, $1.offset) }.map(\.element.item)
        return similar.isEmpty ? .none : .maybe(similar)
    }

    /// Сколько единиц позиции в том, что пробито одной штукой: «45 м» — цена за метр, «мешок 25 кг» — за 25 кг. Не сказано —
    /// считаем упаковкой списка, но без уверенности.
    private static func packing(of line: ShopReceiptLine, for item: ShoppingItem) -> (size: Double, sure: Bool) {
        let unit = item.package?.unit ?? item.unit
        if unit != "шт", !line.unit.isEmpty, ShoppingUnits.normalize(line.unit) == unit { return (1, true) }
        if let size = packSize(in: line.name, unit: unit) { return (size, true) }
        return unit == "шт" ? (1, true) : (item.package?.size ?? 1, false)
    }

    /// Фасовку угадали верно, если цена за единицу похожа на ту, что стоит в списке.
    private static func looksRight(_ price: ShopPrice, _ item: ShoppingItem) -> Bool {
        guard let listed = item.plannedPrice.map({ $0 / (item.package?.size ?? 1) }), listed > 0 else { return false }
        return price.perUnit < listed * 2.5 && price.perUnit > listed / 2.5
    }

    private static let small: Set<String> = ["для", "под", "при", "над", "без", "или", "цвет"]

    /// Начала слов: на чеке их режут («штукатурка гипс.»), поэтому хватает четырёх букв.
    private static func stems(_ text: String) -> Set<String> {
        let words = ShoppingClassifier.normalized(text).split { !$0.isLetter }.map(String.init)
        return Set(words.filter { $0.count >= 3 && !small.contains($0) }.map { String($0.prefix(4)) })
    }

    /// Числа названия: «3×2,5» → 3 и 2.5; «25кг» → 25.
    private static func numbers(_ text: String) -> Set<String> {
        let plain = text.replacingOccurrences(of: ",", with: ".")
        return Set(plain.split { !($0.isNumber && $0.isASCII) && $0 != "." }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }.filter { !$0.isEmpty })
    }

    /// Фасовка из названия товара: «Ceresit CM 11, 25 кг» для позиции в килограммах — 25.
    static func packSize(in text: String, unit: String) -> Double? {
        let names: [String]
        switch ShoppingUnits.normalize(unit) {
        case "кг": names = ["кг"]
        case "л": names = ["л", "литров", "литр"]
        case "м²": names = ["м2", "м²", "кв.м"]
        case "м": names = ["м", "метров"]
        case "шт": names = ["шт"]
        default: return nil
        }
        let plain = text.lowercased().replacingOccurrences(of: ",", with: ".")
        var digits = "", found: Double?
        var rest = Substring(plain)
        while let c = rest.first {
            rest = rest.dropFirst()
            if c.isNumber && c.isASCII || c == "." && !digits.isEmpty { digits.append(c); continue }
            guard !digits.isEmpty else { continue }
            let word = (c == " " || c == "\u{00a0}" ? rest.drop { $0 == " " } : Substring(String(c) + rest))
            if let value = Double(digits), value > 0, names.contains(where: { ends(word, after: $0) }) { found = value }
            digits = ""
        }
        return found
    }

    /// После «25» стоит именно «кг», а не «кгс»; «м» — не «мм» и не «м2».
    private static func ends(_ text: Substring, after unit: String) -> Bool {
        guard text.hasPrefix(unit) else { return false }
        guard let next = text.dropFirst(unit.count).first else { return true }
        return !next.isLetter && !next.isNumber && next != "²"
    }
}

// MARK: - Таблица: позиции и цены магазинов

struct ShopTable: Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        let need: ShopNeed
        /// По одной на магазин, дешёвые первыми, сомнительные в конце.
        let offers: [ShopOffer]
        /// Когда искали в этом городе; nil — ещё не искали.
        let searched: Date?

        var id: UUID { need.id }
        /// Лучшая цена, которой можно верить.
        var best: ShopOffer? { offers.first { !$0.odd } }
        /// Магазины, цены которых идут в сравнение.
        var shops: Int { offers.filter { !$0.odd }.count }
        func offer(in shop: String) -> ShopOffer? { offers.first { $0.shop.id == shop && !$0.odd } }
    }

    var rows: [Row] = []
    /// Доставка: номер магазина → ₽.
    var delivery: [String: Double] = [:]
    /// Строки чеков, похожие на то, что ещё купить: «это тот же товар?». Не больше трёх за раз.
    var questions: [ShopPrice] = []

    /// Собрать всё, что известно о ценах на этот список. `city` — цены поиска другого города не берём.
    static func make(_ list: ShoppingList, money: ObjectMoney = ObjectMoney(), city: String?, now: Date = Date(),
                     lines: (ReceiptRecord) -> [ShopReceiptLine] = { $0.shopLines }) -> ShopTable {
        let place = city.map(normalizedCity)
        let known = list.shops.prices.map(\.shop)
        var byItem: [String: [ShopPrice]] = [:]
        let history = ShopHistory.read(list, money, known: known, lines: lines)
        for price in saved(list, city: city) + history.prices { byItem[price.item, default: []].append(price) }
        let needs = list.queue().filter { $0.id != "bought" }.flatMap(\.items)
        let rows = needs.compactMap { item -> Row? in
            guard let need = ShopNeed(item, reserve: list.reserve) else { return nil }
            let prices = withListPrice(byItem[item.key] ?? [], of: item, need: need, known: known)
            let mark = list.shops.searched[item.key].flatMap { normalizedCity($0.city) == place ? $0.at : nil }
            return Row(need: need, offers: offers(prices, for: need, now: now), searched: mark)
        }
        let shops = Set(rows.flatMap { $0.offers.map(\.shop.id) })
        var delivery: [String: Double] = [:]
        for shop in shops { delivery[shop] = list.shops.deliveryPrice(shop) }
        let needed = Set(rows.map(\.need.key))
        return ShopTable(rows: rows, delivery: delivery, questions: Array(history.questions.filter { needed.contains($0.item) }.prefix(3)))
    }

    static func normalizedCity(_ city: String) -> String { ShoppingClassifier.normalized(city) }

    /// Цены позиции, которым можно верить, — по одной на магазин, дешёвые первыми: этого города, свежие, без перепутанной фасовки.
    static func trusted(_ item: ShoppingItem, in list: ShoppingList, city: String?, now: Date = Date()) -> [ShopPrice] {
        guard let need = ShopNeed(item, reserve: list.reserve) else { return [] }
        return offers(saved(list, city: city).filter { $0.item == item.key }, for: need, now: now).filter { !$0.odd && !$0.stale }.map(\.price)
    }

    /// Цены поиска — только этого города; свои, из чеков и из списка — все.
    private static func saved(_ list: ShoppingList, city: String?) -> [ShopPrice] {
        let place = city.map(normalizedCity)
        return list.shops.prices.filter { $0.source != .search || ($0.city.map(normalizedCity) == place && place != nil) }
    }

    /// Цена, которая стоит у позиции с выбранным магазином. Такая же уже есть у этого магазина — она оттуда и взята; другая —
    /// её вписал человек.
    private static func withListPrice(_ prices: [ShopPrice], of item: ShoppingItem, need: ShopNeed, known: [Shop]) -> [ShopPrice] {
        guard let planned = need.listPrice, let name = need.storeName, let shop = ShopNames.shop(name, url: item.productURL, known: known) else { return prices }
        let price = ShopPrice(item: item.key, shop: shop, price: planned, size: need.pack?.size ?? 1, url: item.productURL, source: .list,
                              seen: item.needAt ?? item.addedAt)
        let same = prices.contains { $0.shop.id == shop.id && abs($0.perUnit - price.perUnit) <= price.perUnit * 0.005 }
        return same ? prices : prices + [price]
    }

    private static func offers(_ prices: [ShopPrice], for need: ShopNeed, now: Date) -> [ShopOffer] {
        var byShop: [String: ShopPrice] = [:]
        for price in prices where price.isSane {
            if let other = byShop[price.shop.id], !isBetter(price, than: other, now: now) { continue }
            byShop[price.shop.id] = price
        }
        let chosen = Array(byShop.values)
        let odd = oddOnes(chosen, need: need)
        return chosen.map { need.offer($0, odd: odd.contains($0.id), now: now) }
            .sorted { ($0.odd ? 1 : 0, $0.total, $0.shop.title) < ($1.odd ? 1 : 0, $1.total, $1.shop.title) }
    }

    /// Магазину — одна цена: свежая своя и по которой уже брали важнее найденной и стоящей в списке, из равных — более новая.
    private static func isBetter(_ a: ShopPrice, than b: ShopPrice, now: Date) -> Bool {
        func rank(_ price: ShopPrice) -> Int {
            if ShopRules.isStale(price.seen, now: now) { return 0 }
            return price.source == .search || price.source == .list ? 1 : 2
        }
        return rank(a) != rank(b) ? rank(a) > rank(b) : (a.seen, a.id) > (b.seen, b.id)
    }

    /// Найденные цены, у которых, похоже, перепутана фасовка: бухта вместо метра. Своим ценам и чекам верим.
    private static func oddOnes(_ prices: [ShopPrice], need: ShopNeed) -> Set<String> {
        let votes = (prices.map(\.perUnit) + [need.listPerUnit].compactMap { $0 }).sorted()
        guard votes.count > 1 else { return [] }
        let usual: Double
        if votes.count > 2 {
            usual = votes[votes.count / 2]
        } else if let own = prices.first(where: { $0.source != .search })?.perUnit ?? need.listPerUnit {
            usual = own
        } else {
            // Две найденные цены: одна точно ошибочна, а какая — не узнать.
            return votes[1] > votes[0] * ShopRules.oddFactor ? Set(prices.map(\.id)) : []
        }
        return Set(prices.filter { price in
            price.source == .search && (price.perUnit > usual * ShopRules.oddFactor || price.perUnit < usual / ShopRules.oddFactor)
        }.map(\.id))
    }

    // MARK: Что ещё искать

    var priced: [Row] { rows.filter { $0.best != nil } }
    var withoutPrice: [Row] { rows.filter { $0.best == nil } }
    /// Ещё не искали, а сравнивать не с чем: меньше двух магазинов с ценой. Только их и берёт «Найти цены».
    var toFind: [Row] { rows.filter { $0.searched == nil && $0.shops < 2 } }
    /// Искали, а магазинов с ценой всё равно меньше двух: дальше — только вписать самому.
    var searchedInVain: [Row] { rows.filter { $0.searched != nil && $0.best == nil } }
    /// Искали больше двух недель назад, и свежих цен с тех пор не появилось.
    func toRefresh(now: Date = Date()) -> [Row] {
        rows.filter { row in row.searched.map { ShopRules.isStale($0, now: now) } == true && row.offers.allSatisfy(\.stale) }
    }

    /// Магазины, цены которых идут в сравнение.
    var shops: [Shop] {
        var seen = Set<String>()
        return rows.flatMap { row in row.offers.filter { !$0.odd }.map(\.shop) }.filter { seen.insert($0.id).inserted }
    }

    // MARK: Наборы

    /// Всё, что есть в этом магазине.
    func plan(in shop: String) -> ShopPlan {
        var picks: [UUID: ShopOffer] = [:]
        for row in rows { picks[row.id] = row.offer(in: shop) }
        return ShopPlan(picks, delivery: delivery)
    }

    /// Каждая позиция — где она дешевле всего среди этих магазинов.
    func plan(across shops: Set<String>) -> ShopPlan {
        var picks: [UUID: ShopOffer] = [:]
        for row in rows { picks[row.id] = row.offers.first { !$0.odd && shops.contains($0.shop.id) } }
        return ShopPlan(picks, delivery: delivery)
    }
}

// MARK: - Набор покупок

/// Что где купить и сколько это стоит.
struct ShopPlan: Equatable, Sendable {
    struct Part: Identifiable, Equatable, Sendable {
        let shop: Shop
        let items: Int
        let goods: Double
        let delivery: Double
        var id: String { shop.id }
        var total: Double { goods + delivery }
    }

    let picks: [UUID: ShopOffer]
    /// Магазины: где больше позиций — первыми.
    let parts: [Part]

    init(_ picks: [UUID: ShopOffer], delivery: [String: Double] = [:]) {
        self.picks = picks
        parts = Dictionary(grouping: picks.values, by: \.shop.id).values.map { offers in
            Part(shop: offers[0].shop, items: offers.count, goods: offers.reduce(0) { $0 + $1.total }, delivery: delivery[offers[0].shop.id] ?? 0)
        }.sorted { ($1.items, $1.goods, $0.shop.title) < ($0.items, $0.goods, $1.shop.title) }
    }

    var items: Int { picks.count }
    var goods: Double { parts.reduce(0) { $0 + $1.goods } }
    var delivery: Double { parts.reduce(0) { $0 + $1.delivery } }
    var total: Double { goods + delivery }
    /// Сколько цен старше двух недель.
    var stale: Int { picks.values.filter(\.stale).count }

    /// Сколько стоят в этом наборе только эти позиции — с доставкой из магазинов, где они куплены.
    func total(for ids: Set<UUID>) -> Double {
        let part = picks.filter { ids.contains($0.key) }
        let used = Set(part.values.map(\.shop.id))
        let goods = part.values.reduce(0.0) { $0 + $1.total }
        let delivery = parts.filter { used.contains($0.id) }.reduce(0.0) { $0 + $1.delivery }
        return goods + delivery
    }
}

/// Магазин в списке: сколько позиций есть, на какую сумму и сколько стоит общий с другими набор.
struct ShopScore: Identifiable, Equatable, Sendable {
    let shop: Shop
    let items: Int
    let goods: Double
    let delivery: Double
    /// Те же позиции, что у остальных сравниваемых, с доставкой; nil — в сравнении одного магазина не участвует.
    let common: Double?

    var id: String { shop.id }
    var total: Double { goods + delivery }
}

// MARK: - Совет

struct ShopAdvice: Equatable, Sendable {
    /// Почему советовать рано.
    enum Gap: Equatable, Sendable {
        case nothingToBuy
        case noPrices
        /// Цены есть только у одного магазина.
        case oneShop(Shop, items: Int)
        /// Цены есть меньше чем у половины списка.
        case fewPrices(Int)
    }

    /// Один магазин для всего списка.
    struct One: Equatable, Sendable {
        let plan: ShopPlan
        /// Со сколькими магазинами сравнили и на скольких общих позициях; `rivals == 0` — столько позиций нет больше ни у кого.
        let rivals: Int
        let common: Int
        var shop: Shop { plan.parts[0].shop }
    }

    /// На одних и тех же позициях: сколько их и на сколько набор дешевле одного магазина (минус — дороже).
    struct Same: Equatable, Sendable {
        let items: Int
        let saving: Double
    }

    /// Позиций в списке — «14 из 18».
    let count: Int
    let gap: Gap?
    let one: One?
    /// Самая полная корзина одного магазина — когда её мало, чтобы советовать один магазин.
    let fullest: Int
    /// Несколько магазинов; nil — разъезжать не стоит.
    let many: ShopPlan?
    /// `many` — самые низкие цены из всех; иначе магазины ради мелкой выгоды в него не вошли.
    let lowest: Bool
    let same: Same?
    /// Ради меньшей выгоды лишний магазин не добавляли.
    let trip: Double
    let scores: [ShopScore]
    /// На скольких одинаковых позициях сравнили магазины (`ShopScore.common`); 0 — сравнивать не с чем.
    let shared: Int

    /// `roads` — где магазины: лишний магазин берём, только если он окупает ещё и дорогу.
    static func make(_ table: ShopTable, roads: ShopRoads? = nil) -> ShopAdvice {
        let count = table.rows.count, shops = table.shops, priced = table.priced
        let coverage = Dictionary(uniqueKeysWithValues: shops.map { shop in (shop.id, Set(priced.filter { $0.offer(in: shop.id) != nil }.map(\.id))) })
        let fullest = coverage.values.map(\.count).max() ?? 0
        func empty(_ gap: Gap, scores: [ShopScore] = []) -> ShopAdvice {
            ShopAdvice(count: count, gap: gap, one: nil, fullest: fullest, many: nil, lowest: false, same: nil, trip: 0, scores: scores, shared: 0)
        }
        guard count > 0 else { return empty(.nothingToBuy) }
        guard !priced.isEmpty else { return empty(.noPrices) }

        let rivals = Rivals(table, shops: shops, coverage: coverage, fullest: fullest)
        let scores = Self.scores(table, shops: shops, rivals: rivals)
        if shops.count == 1 { return empty(.oneShop(shops[0], items: priced.count), scores: scores) }
        if priced.count * 2 < count { return empty(.fewPrices(priced.count), scores: scores) }

        let lowestGoods = priced.reduce(0) { $0 + ($1.best?.total ?? 0) }
        let trip = max(ShopRules.tripFloor, (lowestGoods * ShopRules.tripShare / 50).rounded() * 50)
        let set = ShopChooser(table, shops: shops, trip: trip, roads: roads).best()
        let across = table.plan(across: set)
        let many = across.parts.count > 1 ? across : nil

        // Один магазин советуем, когда в нём есть хотя бы треть списка.
        var one: One?
        if fullest * 3 >= count, fullest >= min(2, count) {
            // Всё выгоднее взять в одном месте — это оно и есть; иначе — самый дешёвый на общем наборе.
            let winner = many == nil ? across.parts[0].shop.id : rivals.winner
            one = One(plan: table.plan(in: winner), rivals: rivals.ids.contains(winner) ? rivals.ids.count - 1 : 0, common: rivals.common.count)
        }
        var same: Same?
        if let one, let many {
            let ids = Set(one.plan.picks.keys)
            same = Same(items: ids.count, saving: one.plan.total - many.total(for: ids))
        }
        return ShopAdvice(count: count, gap: nil, one: one, fullest: fullest, many: many, lowest: across.goods <= lowestGoods + 1, same: same,
                          trip: trip, scores: scores, shared: rivals.ids.count > 1 ? rivals.common.count : 0)
    }

    /// Магазины, у которых есть почти весь список, и позиции, общие для всех них.
    private struct Rivals {
        let ids: [String]
        let common: Set<UUID>
        /// Общий набор в каждом из них, с доставкой.
        let totals: [String: Double]
        let winner: String

        init(_ table: ShopTable, shops: [Shop], coverage: [String: Set<UUID>], fullest: Int) {
            func size(_ id: String) -> Int { coverage[id]?.count ?? 0 }
            func shared(_ ids: [String]) -> Set<UUID> { ids.dropFirst().reduce(coverage[ids[0]] ?? []) { $0.intersection(coverage[$1] ?? []) } }
            // Полные первыми; при равенстве — по номеру, чтобы ответ не прыгал от показа к показу.
            var left = shops.map(\.id).filter { Double(size($0)) >= Double(fullest) * ShopRules.nearlyFull && size($0) > 0 }
                .sorted { (size($1), $0) < (size($0), $1) }
            // Общих позиций мало — сравнение ничего не скажет: самый неполный выходит.
            let enough = max(min(2, table.rows.count), (fullest + 1) / 2)
            while left.count > 1, shared(left).count < enough { left.removeLast() }
            let same = left.isEmpty ? [] : shared(left)
            var sums: [String: Double] = [:]
            for id in left {
                let goods = table.rows.filter { same.contains($0.id) }.reduce(0) { $0 + ($1.offer(in: id)?.total ?? 0) }
                sums[id] = goods + (table.delivery[id] ?? 0)
            }
            // Почти поровну (полпроцента) — важнее, где больше позиций.
            let least = sums.values.min() ?? 0
            let cheapest = left.first { (sums[$0] ?? .infinity) <= least * 1.005 + 1 }
            ids = left
            common = same
            totals = sums
            winner = cheapest ?? shops.first?.id ?? ""
        }
    }

    /// Сначала сравниваемые, дешёвые первыми; потом остальные — где больше позиций.
    private static func scores(_ table: ShopTable, shops: [Shop], rivals: Rivals) -> [ShopScore] {
        shops.map { shop in
            let plan = table.plan(in: shop.id)
            return ShopScore(shop: shop, items: plan.items, goods: plan.goods, delivery: table.delivery[shop.id] ?? 0,
                             common: rivals.ids.count > 1 ? rivals.totals[shop.id] : nil)
        }.sorted { a, b in
            switch (a.common, b.common) {
            case let (x?, y?): return (x, b.items, a.shop.title) < (y, a.items, b.shop.title)
            case (_?, nil): return true
            case (nil, _?): return false
            default: return (b.items, a.goods, a.shop.title) < (a.items, b.goods, b.shop.title)
            }
        }
    }
}

// MARK: - Какие магазины взять вместе

/// Набор магазинов с самой низкой общей ценой: товары, доставка и «поездка» за каждый следующий магазин. Позиция покупается там,
/// где она дешевле среди выбранных; что есть хоть где‑то, должно быть куплено.
struct ShopChooser {
    private let shops: [String]
    /// [позиция][магазин]; нет цены — бесконечность.
    private let costs: [[Double]]
    private let fee: [Double]
    /// Позиция без магазина хуже любой переплаты.
    private static let missing = 1e12

    init(_ table: ShopTable, shops: [Shop], trip: Double, roads: ShopRoads? = nil) {
        self.shops = shops.map(\.id)
        costs = table.priced.map { row in shops.map { row.offer(in: $0.id)?.total ?? .infinity } }
        fee = shops.map { shop in
            let delivery = table.delivery[shop.id] ?? 0
            return delivery + max(trip, delivery > 0 ? 0 : roads?.detour(shop.id) ?? 0)
        }
    }

    /// Прямой ввод — для проверки перебором.
    init(costs: [[Double]], fee: [Double]) {
        self.shops = fee.indices.map(String.init)
        self.costs = costs
        self.fee = fee
    }

    func best() -> Set<String> { Set(solve().map { shops[$0] }) }

    /// Цена набора.
    func price(_ set: Set<Int>) -> Double {
        var sum = set.reduce(0) { $0 + fee[$1] }
        for row in costs {
            var least = Double.infinity
            for shop in set where row[shop] < least { least = row[shop] }
            sum += least.isFinite ? least : Self.missing
        }
        return sum
    }

    /// Улучшаем набор по одному шагу — добавить, убрать, заменить, — начиная с самых дешёвых цен и с каждого из полных магазинов.
    func solve() -> Set<Int> {
        guard !fee.isEmpty, !costs.isEmpty else { return [] }
        let cheapest = Set(costs.compactMap { row in row.indices.min { row[$0] < row[$1] } })
        let covered = fee.indices.map { shop in costs.filter { $0[shop].isFinite }.count }
        let full = fee.indices.sorted { a, b in (covered[b], a) < (covered[a], b) }
        var best = cheapest, least = Double.infinity
        for start in [cheapest] + full.prefix(12).map({ [$0] }) {
            let found = improved(start), sum = price(found)
            // Поровну — берём тот, где магазинов меньше.
            if sum < least - 0.5 || (sum < least + 0.5 && found.count < best.count) { best = found; least = min(sum, least) }
        }
        return best
    }

    private func improved(_ start: Set<Int>) -> Set<Int> {
        var set = start, sum = price(start)
        while true {
            var next: Set<Int>?, least = sum - 0.5
            func attempt(_ other: Set<Int>) {
                let value = price(other)
                if value < least { least = value; next = other }
            }
            for shop in fee.indices {
                if set.contains(shop) {
                    if set.count > 1 { attempt(set.subtracting([shop])) }
                    continue
                }
                attempt(set.union([shop]))
                for old in set { attempt(set.subtracting([old]).union([shop])) }
            }
            guard let next else { return set }
            set = next
            sum = least
        }
    }
}

// MARK: - Поиск цен по городу

/// Позиция для поиска — ровно то, что уходит на сервер: название, упаковка, единица и количество.
struct ShopAsk: Codable, Equatable, Sendable {
    /// Ключи позиций закупки; на сервер не уходят.
    var keys: [String]
    var name: String
    var pack: String
    var unit: String
    var quantity: Double

    /// Одинаковое ищем один раз: «Керамогранит 600×600 — пол» и «— стены» продаются одной коробкой.
    static func all(_ needs: [ShopNeed]) -> [ShopAsk] {
        var out: [ShopAsk] = []
        for ask in needs.map(ShopAsk.init) {
            if let index = out.firstIndex(where: { ($0.name.lowercased(), $0.pack, $0.unit) == (ask.name.lowercased(), ask.pack, ask.unit) }) {
                out[index].keys += ask.keys
                out[index].quantity += ask.quantity
            } else {
                out.append(ask)
            }
        }
        return out
    }

    init(_ need: ShopNeed) {
        keys = [need.key]
        name = Self.plain(need.name)
        if let package = need.pack {
            pack = [package.kind.title, Self.number(package.size), package.unit].joined(separator: " ")
        } else {
            pack = need.packLabel ?? ""
        }
        unit = need.unit
        quantity = (need.amount * 100).rounded() / 100
    }

    var body: [String: Any] { ["name": name, "kind": "material", "amount": pack, "unit": unit, "quantity": quantity] }

    /// Название без поверхности и пояснений в скобках: «Керамогранит 600×600 — пол» → «Керамогранит 600×600».
    static func plain(_ name: String) -> String {
        var base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for mark in [" — ", " ("] { if let cut = base.range(of: mark), cut.lowerBound > base.startIndex { base = String(base[..<cut.lowerBound]) } }
        return String(base.prefix(120))
    }

    /// Число для сервера: точка, без разделителей и лишних нулей, на любом языке приложения.
    private static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String((value * 1000).rounded() / 1000)
    }
}

/// Ответ сервера. Новый называет магазин, товар, фасовку и цену на странице; прежний — только ссылку и цену за единицу.
struct ShopSearchAnswer: Decodable, Sendable {
    struct Row: Decodable, Sendable {
        var name: String
        var sources: [Source]
        /// До этой позиции поиск не дошёл — это не «цен нет», её можно поискать ещё раз.
        var failed: Bool
        /// Когда сервер нашёл эти цены: из общей памяти они бывают недельной давности.
        var at: Date?

        private enum CodingKeys: String, CodingKey { case name, sources, failed, at }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? c.decode(String.self, forKey: .name)) ?? ""
            sources = ((try? c.decodeIfPresent([ShoppingTolerant<Source>].self, forKey: .sources)) ?? nil)?.compactMap(\.value) ?? []
            failed = (try? c.decodeIfPresent(Bool.self, forKey: .failed)) ?? false
            at = ((try? c.decodeIfPresent(String.self, forKey: .at)) ?? nil).flatMap { ISO8601DateFormatter().date(from: $0) }
        }
    }

    struct Source: Decodable, Sendable {
        var title: String?
        var url: String?
        /// За единицу позиции.
        var price: Double?
        var shop: String?
        /// Цена на странице и сколько единиц позиции за неё дают.
        var pagePrice: Double?
        var size: Double?
        var analog: Bool?
    }

    var items: [Row]

    /// Что вышло из поиска: цены, позиции, которые проверили (и не нашли — тоже), и до скольких поиск не дошёл.
    struct Found: Equatable, Sendable {
        var prices: [ShopPrice] = []
        var searched: [String] = []
        var skipped = 0
    }

    /// Цены по позициям запроса: у каждого магазина одна — самая выгодная за единицу.
    func found(for asks: [ShopAsk], known: [Shop] = [], city: String, now: Date = Date()) -> Found {
        var out = Found(), best: [String: ShopPrice] = [:]
        for (index, ask) in asks.enumerated() {
            // Сервер отвечает по порядку запроса; сбился — ищем по названию.
            let row = items.indices.contains(index) && (items.count == asks.count || items[index].name == ask.name) ? items[index] : items.first { $0.name == ask.name }
            guard let row, !row.failed else { out.skipped += ask.keys.count; continue }
            out.searched += ask.keys
            for source in row.sources {
                guard let shop = ShopNames.shop(source.shop ?? "", url: source.url, known: known) else { continue }
                let page = source.pagePrice.flatMap { price in source.size.map { (price, $0) } }
                guard let (price, size) = page ?? source.price.map({ ($0, 1) }) else { continue }
                for key in ask.keys {
                    let found = ShopPrice(item: key, shop: shop, price: price, size: size, product: source.title ?? "", url: source.url,
                                          analog: source.analog ?? false, source: .search, seen: min(row.at ?? now, now), saved: now, city: city)
                    guard found.isSane, found.perUnit < best[found.id]?.perUnit ?? .infinity else { continue }
                    best[found.id] = found
                }
            }
        }
        out.prices = best.values.sorted { $0.id < $1.id }
        return out
    }
}

// MARK: - «Купить здесь» и «Разложить по магазинам»

/// Что стояло у позиции до выбора и что поставили — для «Отменить».
struct ShopChoiceUndo: Equatable, Sendable {
    struct Fields: Equatable, Sendable {
        var storeName: String?
        var plannedPrice: Double?
        var actualPrice: Double?
        var productURL: String?
        var article: String?
        var package: ShoppingPackage?
        var manualCount: Double?

        init(_ item: ShoppingItem) {
            storeName = item.storeName
            plannedPrice = item.plannedPrice
            actualPrice = item.actualPrice
            productURL = item.productURL
            article = item.article
            package = item.package
            manualCount = item.manualCount
        }
    }

    var id: UUID
    var before: Fields
    var after: Fields
}

extension ShoppingList {
    /// Поставить позициям магазин, цену и ссылку; у магазина другая фасовка — и её: иначе сумма списка не сойдётся с выбором.
    @discardableResult
    mutating func choose(_ picks: [UUID: ShopOffer], now: Date = Date()) -> [ShopChoiceUndo] {
        var done: [ShopChoiceUndo] = []
        for index in items.indices {
            guard let offer = picks[items[index].id], items[index].status != .bought else { continue }
            let before = ShopChoiceUndo.Fields(items[index])
            if items[index].boughtCount > 1e-9 { rememberPaid(items[index], instead: offer.shop, now: now) }
            items[index].take(offer)
            let after = ShopChoiceUndo.Fields(items[index])
            if before != after { done.append(ShopChoiceUndo(id: items[index].id, before: before, after: after)) }
        }
        if !done.isEmpty { updatedAt = now }
        return done
    }

    /// Часть уже купили в другом магазине, а остальное берём здесь: прежняя цена остаётся за тем магазином, а не переходит к новому.
    private mutating func rememberPaid(_ item: ShoppingItem, instead shop: Shop, now: Date) {
        let old = ShopNames.shop(item.storeName ?? "", url: item.productURL, known: shops.prices.map(\.shop) + [shop])
        guard old?.id != shop.id else { return }
        if let old, let paid = item.actualPrice {
            shops.put(ShopPrice(item: item.key, shop: old, price: paid, size: item.package?.size ?? 1, source: .paid, seen: item.boughtAt ?? item.addedAt, saved: now))
        }
        shops.remove(ShopPrice.id(item: item.key, shop: shop.id, source: .paid), now: now)
    }

    /// «Отменить»: вернуть то, что с тех пор не правили.
    mutating func undo(_ choices: [ShopChoiceUndo], now: Date = Date()) {
        for choice in choices {
            guard let index = items.firstIndex(where: { $0.id == choice.id }) else { continue }
            let current = ShopChoiceUndo.Fields(items[index])
            func back<T: Equatable>(_ field: KeyPath<ShopChoiceUndo.Fields, T>, _ target: WritableKeyPath<ShoppingItem, T>) {
                if current[keyPath: field] == choice.after[keyPath: field] { items[index][keyPath: target] = choice.before[keyPath: field] }
            }
            back(\.storeName, \.storeName)
            back(\.plannedPrice, \.plannedPrice)
            back(\.actualPrice, \.actualPrice)
            back(\.productURL, \.productURL)
            back(\.article, \.article)
            back(\.package, \.package)
            back(\.manualCount, \.manualCount)
        }
        updatedAt = now
    }

    /// Этот набор уже разложен: у каждой позиции — тот же магазин и та же цена.
    func isChosen(_ plan: ShopPlan) -> Bool {
        !plan.picks.isEmpty && plan.picks.allSatisfy { id, offer in item(id).map { $0.isTaken(offer) } ?? false }
    }
}

extension ShoppingItem {
    /// Эту цену и выбрали.
    func isTaken(_ offer: ShopOffer) -> Bool {
        guard let name = storeName, let planned = plannedPrice, ShopNames.shop(name, url: productURL, known: [offer.shop])?.id == offer.shop.id else { return false }
        let each = boughtCount > 1e-9 ? offer.each * (package?.size ?? 1) / (offer.package?.size ?? 1) : offer.each
        return abs(planned - each) < 0.01 + each * 1e-6
    }

    fileprivate mutating func take(_ offer: ShopOffer) {
        let sameShop = storeName.map { ShopNames.shop($0, url: productURL, known: [offer.shop])?.id == offer.shop.id } ?? false
        if boughtCount > 1e-9 {
            // Часть уже куплена: её цена — факт, и новая не меняет «Потрачено». Фасовка остаётся: в ней посчитано купленное.
            if actualPrice == nil { actualPrice = plannedPrice }
            plannedPrice = offer.each * (package?.size ?? 1) / (offer.package?.size ?? 1)
        } else {
            if let next = offer.package, next != package {
                // «5 мешков», заданные руками, — это 125 кг, а не 5 мешков любого размера.
                if let manual = manualCount { manualCount = max(1, (manual * (package?.size ?? 1) / next.size - 1e-6).rounded(.up)) }
                package = next
            }
            plannedPrice = offer.each
            // Ещё ничего не куплено: прежний «факт» закрыл бы собой новую цену.
            actualPrice = nil
        }
        storeName = offer.shop.title
        if !sameShop { article = nil }
        productURL = offer.price.url ?? (sameShop ? productURL : nil)
    }
}
