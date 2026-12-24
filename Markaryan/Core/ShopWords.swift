import Foundation

// MARK: - «Сравнить магазины»: слова
//
// Сколько взять, почём, откуда цена и когда её видели, кому что купить. Одни и те же слова на экране, в сообщении и в ответе
// Ники. Только Foundation: проверяется на Linux (Tests/ShopCompare).

enum ShopWords {
    private static func t(_ key: String) -> String { ShoppingText.t(key) }

    /// «1 позиция», «14 позиций».
    static func items(_ n: Int) -> String {
        if ShoppingText.isRussian { return "\(n) " + ShoppingText.plural(n, "позиция", "позиции", "позиций") }
        return n == 1 ? t("1 позиция") : String(format: t("%lld позиций"), n)
    }

    /// «14 из 18 позиций».
    static func items(_ n: Int, of count: Int) -> String {
        if ShoppingText.isRussian { return "\(n) из \(count) " + ShoppingText.plural(count, "позиции", "позиций", "позиций") }
        return String(format: t("%lld из %lld позиций"), n, count)
    }

    /// «4 магазина».
    static func shops(_ n: Int) -> String {
        if ShoppingText.isRussian { return "\(n) " + ShoppingText.plural(n, "магазин", "магазина", "магазинов") }
        return n == 1 ? t("1 магазин") : String(format: t("%lld магазинов"), n)
    }

    /// Деньги: целыми рублями, а мелочь (саморез за 1,2 ₽) — с копейками. Знак ₽ от числа не отрывается, как и у крупных сумм.
    static func money(_ value: Double) -> String {
        guard value < 100, abs(value - value.rounded()) >= 0.005 else { return ShoppingText.money(value) }
        return ShoppingText.number(value) + "\u{00A0}" + CalculationEngine.currencySymbol
    }

    /// За что цена: «за мешок 25 кг», «за м», а размер упаковки неизвестен — «за упаковку».
    static func per(_ package: ShoppingPackage?, unit: String) -> String {
        guard ShoppingText.isRussian else { return "/ " + (package?.label ?? t(unit == "уп" ? "упаковка" : unit)) }
        guard let package else { return "за " + (unit == "уп" ? "упаковку" : unit) }
        let words = ["за", package.kind.forms.accusative, ShoppingText.number(package.size), package.unit]
        return words.joined(separator: " ")
    }

    /// «489 ₽ за мешок 25 кг», «98 ₽ за м».
    static func each(_ value: Double, _ package: ShoppingPackage?, unit: String) -> String { money(value) + " " + per(package, unit: unit) }

    static func each(_ offer: ShopOffer, _ need: ShopNeed) -> String { each(offer.each, offer.package, unit: need.unit) }

    /// «5 мешков по 25 кг», «45 м» — сколько взять в этом магазине.
    static func count(_ offer: ShopOffer, _ need: ShopNeed) -> String {
        ShoppingItem(key: need.key, name: need.name, unit: need.unit, quantity: need.amount, package: offer.package, stage: .tools, section: .building)
            .countText(offer.count)
    }

    /// «нужно 118 кг».
    static func need(_ need: ShopNeed) -> String { String(format: t("нужно %@"), ShoppingText.quantity(need.amount) + " " + t(need.unit)) }

    /// Откуда цена и когда её видели: «с сайта, 22 декабря».
    static func source(_ price: ShopPrice) -> String {
        let key: String
        switch price.source {
        case .search: key = "с сайта, %@"
        case .own: key = "вписали вы, %@"
        case .receipt: key = "из чека, %@"
        case .paid: key = "уже брали, %@"
        case .list: return t("стоит в закупке")
        }
        return String(format: t(key), ShoppingList.dayText(price.seen))
    }

    /// Кому что купить — сообщением: по магазинам, с количеством и ценой.
    static func message(_ list: ShoppingList, _ table: ShopTable, _ plan: ShopPlan) -> String {
        var lines = [String(format: t("Закупка: %@"), list.title)]
        for part in plan.parts {
            let have = items(part.items), sum = money(part.total)
            lines.append("")
            lines.append("\(part.shop.title) — \(have), \(sum)")
            for row in table.rows {
                guard let offer = plan.picks[row.id], offer.shop.id == part.id else { continue }
                let name = t(row.need.name), take = count(offer, row.need), price = money(offer.total)
                lines.append("• \(name) — \(take), \(price)")
            }
            if part.delivery > 0 { lines.append("• " + String(format: t("доставка — %@"), money(part.delivery))) }
        }
        let rest = table.rows.filter { plan.picks[$0.id] == nil }
        if !rest.isEmpty {
            lines.append("")
            lines.append(t("Без цены:"))
            for row in rest { lines.append("• \(t(row.need.name)) — \(need(row.need))") }
        }
        if plan.parts.count > 1 {
            lines.append("")
            lines.append(String(format: t("Всего %@"), money(plan.total)))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Незаконченный поиск

/// Поиск, за который могли заплатить, а ответа ещё нет: приложение закрыли или пропала связь. Тот же запрос с тем же ключом
/// сервер отдаёт без второй оплаты.
struct ShopTicket: Codable, Equatable, Sendable {
    var city: String
    var asks: [ShopAsk]
    /// Сайты, где цены этого списка уже есть: там ищем первыми.
    var prefer: [String] = []
    var at: Date
    /// Не вышло, и человек это видел: сам поиск больше не начинается — только по кнопке.
    var failed = false

    /// Сколько позиций закупки ищем: одинаковые товары — одним запросом.
    var items: Int { asks.reduce(0) { $0 + $1.keys.count } }

    /// Столько сервер помнит готовый ответ, с запасом на дорогу.
    static let life: TimeInterval = 28 * 60

    /// Продолжить без вопросов: приложение закрыли, пока шёл поиск.
    func resumes(now: Date = Date()) -> Bool { !failed && now.timeIntervalSince(at) < Self.life }

    /// Ключ запроса: у того же списка в том же городе — тот же.
    func key(_ project: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in ([project, city] + asks.flatMap { [$0.name, $0.pack, $0.unit, String($0.quantity)] }).joined(separator: "|").utf8 {
            hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
        }
        return "shops-" + String(hash, radix: 36)
    }
}

extension ShopTable {
    /// Сайты магазинов, где цены уже есть, — у кого больше позиций, те первыми: найдём остальное там же, и будет что сравнить.
    var sitesToAsk: [String] {
        shops.map { shop in (shop, rows.filter { $0.offer(in: shop.id) != nil }.count) }
            .sorted { ($1.1, $0.0.id) < ($0.1, $1.0.id) }
            .compactMap { ShopNames.siteToAsk($0.0) }.prefix(8).map { $0 }
    }
}
