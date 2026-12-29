import Foundation

// MARK: - Цены закупки по магазинам: что узнали, где и когда
//
// Цена приходит из поиска по городу, с сайта магазина (вписал человек), из чека объекта или уже стоит у позиции. Всё, что
// узнали, лежит в самом списке закупки (`ShoppingList.shops`): уходит в копию объекта и супругу, открывается без новой оплаты.
// Списки двух телефонов сходятся по отметке `saved`; убранное руками обратно не приходит. Как по этим ценам выбрать магазин —
// Core/ShopCompare.swift. Только Foundation (Tests/ShopCompare).

/// Магазин: постоянный номер (сеть или адрес сайта) и имя, как его показывать.
struct Shop: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
}

/// Цена товара в одном магазине: сколько просят за упаковку или единицу, что это за товар, откуда и когда узнали.
struct ShopPrice: Codable, Equatable, Identifiable, Sendable {
    enum Source: String, Codable, CaseIterable, Sendable {
        /// Поиск по городу: цена со страницы магазина.
        case search
        /// Человек посмотрел сам: на сайте или на ценнике.
        case own
        /// Чек объекта: столько заплатили в этом магазине.
        case receipt
        /// Уже покупали, чека нет: магазин и цена — из самой позиции закупки.
        case paid
        /// Цена, которая уже стоит у позиции закупки.
        case list
    }

    /// Ключ позиции (`ShoppingItem.key`): номера позиций у двух телефонов бывают разные, ключ — один.
    var item: String
    var shop: Shop
    /// ₽ за `size` единиц позиции: за мешок, бухту, штуку.
    var price: Double
    /// Сколько единиц позиции в том, что стоит эту цену: мешок 25 кг — 25, бухта 100 м — 100, цена за 1 м² — 1.
    var size: Double
    /// Товар, чья это цена: «Ceresit CM 11 Pro, 25 кг».
    var product: String
    var url: String?
    /// Не тот же товар, что в других магазинах, а близкий по назначению.
    var analog: Bool
    var source: Source
    /// Когда цену видели.
    var seen: Date
    /// Когда записали или вернули после «Отменить»: по этой отметке сходятся два телефона.
    var saved: Date
    /// Город поиска; у своих цен и чеков — nil.
    var city: String?

    init(item: String, shop: Shop, price: Double, size: Double = 1, product: String = "", url: String? = nil, analog: Bool = false,
         source: Source, seen: Date, saved: Date? = nil, city: String? = nil) {
        self.item = item
        self.shop = shop
        self.price = price
        self.size = size
        self.product = product
        self.url = url
        self.analog = analog
        self.source = source
        self.seen = seen
        self.saved = saved ?? seen
        self.city = city
    }

    /// Одна цена на товар, магазин и источник: новая заменяет прежнюю.
    var id: String { Self.id(item: item, shop: shop.id, source: source) }
    static func id(item: String, shop: String, source: Source) -> String { "\(source.rawValue)|\(shop)|\(item)" }

    /// Цена за одну единицу позиции: по ней сравнивают разные фасовки.
    var perUnit: Double { price / size }

    /// Число из чужого ответа или поля ввода: не деньги — не записываем.
    var isSane: Bool { price.isFinite && price > 0 && price < 1e9 && size.isFinite && size > 0 && size < 1e6 && !item.isEmpty && !shop.id.isEmpty }

    private enum CodingKeys: String, CodingKey { case item, shop, price, size, product, url, analog, source, seen, saved, city }

    // Поле за полем: новая версия добавит поля — эта прочитает то, что знает.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        item = try c.decode(String.self, forKey: .item)
        shop = try c.decode(Shop.self, forKey: .shop)
        price = try c.decode(Double.self, forKey: .price)
        size = (try? c.decodeIfPresent(Double.self, forKey: .size)) ?? 1
        product = (try? c.decodeIfPresent(String.self, forKey: .product)) ?? ""
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? nil
        analog = (try? c.decodeIfPresent(Bool.self, forKey: .analog)) ?? false
        source = (try? c.decode(Source.self, forKey: .source)) ?? .search
        seen = (try? c.decodeIfPresent(Date.self, forKey: .seen)) ?? .distantPast
        saved = (try? c.decodeIfPresent(Date.self, forKey: .saved)) ?? seen
        city = (try? c.decodeIfPresent(String.self, forKey: .city)) ?? nil
    }
}

/// Все цены списка закупки по магазинам, доставка и что уже искали.
struct ShopPriceBook: Codable, Equatable, Sendable {
    /// Когда позицию искали и в каком городе. Искали и не нашли — тоже ответ: второй раз платить не предлагаем.
    struct Mark: Codable, Equatable, Sendable {
        var at: Date
        var city: String
    }

    /// Сколько стоит доставка; 0 — убрали.
    struct Delivery: Codable, Equatable, Sendable {
        var price: Double
        var at: Date
    }

    /// По порядку номеров: одинаковые книги двух телефонов равны.
    private(set) var prices: [ShopPrice] = []
    private(set) var searched: [String: Mark] = [:]
    private(set) var delivery: [String: Delivery] = [:]
    /// Убранное руками: номер цены → когда.
    private(set) var removed: [String: Date] = [:]

    /// Где лежит незаконченный поиск цен этого списка (`ShopTicket`): удалили объект — уходит вместе со списком.
    static let ticketPrefix = "shops.ticket."

    /// Столько помним убранное и найденное: дальше цена никому не нужна.
    static let keepRemoved: TimeInterval = 90 * 86_400
    static let keepFound: TimeInterval = 180 * 86_400
    static let limit = 2_000

    init() {}

    private enum CodingKeys: String, CodingKey { case prices, searched, delivery, removed }

    private struct Tolerant: Decodable {
        let value: ShopPrice?
        init(from decoder: Decoder) throws { value = try? ShopPrice(from: decoder) }
    }

    /// Одна испорченная цена не уносит остальные: за них заплачено.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let all = ((try? c.decodeIfPresent([Tolerant].self, forKey: .prices)) ?? nil)?.compactMap(\.value) ?? []
        searched = ((try? c.decodeIfPresent([String: Mark].self, forKey: .searched)) ?? nil) ?? [:]
        delivery = ((try? c.decodeIfPresent([String: Delivery].self, forKey: .delivery)) ?? nil) ?? [:]
        removed = ((try? c.decodeIfPresent([String: Date].self, forKey: .removed)) ?? nil) ?? [:]
        for price in all { put(price) }
    }

    var isEmpty: Bool { prices.isEmpty && searched.isEmpty && delivery.isEmpty }

    // MARK: Правки

    /// Записать цену: новая заменяет прежнюю того же магазина и источника.
    mutating func put(_ price: ShopPrice) {
        guard price.isSane else { return }
        if let gone = removed[price.id] {
            guard price.saved > gone else { return }
            removed[price.id] = nil
        }
        // Место по номеру: список всегда в одном порядке.
        var low = 0, high = prices.count
        while low < high {
            let middle = (low + high) / 2
            if prices[middle].id < price.id { low = middle + 1 } else { high = middle }
        }
        if low < prices.count, prices[low].id == price.id {
            if price.saved >= prices[low].saved { prices[low] = price }
        } else {
            prices.insert(price, at: low)
        }
    }

    /// Убрать цену: и записанную, и посчитанную по чеку — та появится снова, только когда купят ещё раз. Возвращает записанную.
    @discardableResult
    mutating func remove(_ id: String, now: Date = Date()) -> ShopPrice? {
        removed[id] = now
        guard let index = prices.firstIndex(where: { $0.id == id }) else { return nil }
        return prices.remove(at: index)
    }

    /// Вместо товара взяли замену: прежние цены к ней не относятся.
    mutating func forget(_ item: String, now: Date = Date()) {
        for price in prices where price.item == item { remove(price.id, now: now) }
        searched[item] = nil
    }

    /// Эту цену убрали и новее с тех пор не появилось.
    func isRemoved(_ price: ShopPrice) -> Bool { removed[price.id].map { $0 >= price.seen } ?? false }

    /// Вернуть убранное («Отменить»): отметка новее удаления, и второй телефон тоже вернёт цену.
    mutating func restore(_ price: ShopPrice, now: Date = Date()) {
        var back = price
        back.saved = max(now, (removed[price.id] ?? .distantPast).addingTimeInterval(1))
        put(back)
    }

    /// Доставка из магазина; nil или 0 — не указана.
    mutating func setDelivery(_ price: Double?, shop: String, now: Date = Date()) {
        let value = price.flatMap { $0.isFinite && $0 > 0 && $0 < 1e7 ? $0 : nil } ?? 0
        guard value > 0 || delivery[shop] != nil else { return }
        delivery[shop] = Delivery(price: value, at: now)
    }

    func deliveryPrice(_ shop: String) -> Double? { delivery[shop].flatMap { $0.price > 0 ? $0.price : nil } }

    /// Эти позиции искали: и найденные, и те, на которые цен не нашлось.
    mutating func mark(_ items: [String], city: String, now: Date = Date()) {
        for item in items { searched[item] = Mark(at: now, city: city) }
    }

    /// Копия объекта: у комнат новые номера, а они входят в ключ плитки и обоев.
    mutating func renameItems(_ rename: (String) -> String) {
        let old = self
        self = ShopPriceBook()
        delivery = old.delivery
        for (item, mark) in old.searched { searched[rename(item)] = mark }
        for price in old.prices {
            var next = price
            next.item = rename(price.item)
            put(next)
        }
    }

    /// Цены только этих позиций: материалы комнаты переезжают в другой объект — за поиск второй раз не платят.
    func only(_ items: Set<String>) -> ShopPriceBook {
        var out = ShopPriceBook()
        out.searched = searched.filter { items.contains($0.key) }
        for price in prices where items.contains(price.item) { out.put(price) }
        return out
    }

    /// Прочь отжившее: давно убранное, найденное полгода назад и всё сверх предела (самое старое).
    mutating func tidy(now: Date = Date()) {
        removed = removed.filter { now.timeIntervalSince($0.value) < Self.keepRemoved }
        prices.removeAll { $0.source == .search && now.timeIntervalSince($0.seen) > Self.keepFound }
        guard prices.count > Self.limit else { return }
        let kept = Set(prices.sorted { $0.seen > $1.seen }.prefix(Self.limit).map(\.id))
        prices.removeAll { !kept.contains($0.id) }
    }

    // MARK: Два телефона

    /// Книги двух телефонов — в одну: у каждой цены более поздняя запись, убранное позже записи уходит.
    static func merged(_ a: ShopPriceBook, _ b: ShopPriceBook, now: Date = Date()) -> ShopPriceBook {
        guard a != b else { return a }
        var out = ShopPriceBook()
        out.removed = a.removed.merging(b.removed) { max($0, $1) }
        for price in a.prices + b.prices { out.put(price) }
        out.searched = a.searched.merging(b.searched) { $0.at >= $1.at ? $0 : $1 }
        out.delivery = a.delivery.merging(b.delivery) { $0.at >= $1.at ? $0 : $1 }
        out.tidy(now: now)
        return out
    }
}
