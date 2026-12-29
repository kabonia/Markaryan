import Foundation

// MARK: - Дорога до магазинов и «Вы рядом»
//
// Разделить список на два магазина выгодно, только если экономия больше дороги. Расстояние — по прямой между точками карты с
// поправкой на улицы, цена километра — бензин и износ легковой машины: приблизительно, так на экране и пишем. Только Foundation:
// проверяется Tests/ShopCompare.

struct ShopRoads: Codable, Equatable, Sendable {
    struct Point: Codable, Equatable, Sendable {
        var latitude: Double
        var longitude: Double
    }

    /// Откуда едем и куда везём: объект, а без адреса — центр города.
    var home: Point
    /// Ближайший филиал магазина: номер магазина → точка.
    var shops: [String: Point] = [:]
    /// Карта отвечала, но филиала рядом нет (интернет‑магазин): больше не спрашиваем.
    var none: Set<String> = []
    var at = Date()

    /// Улицы длиннее прямой.
    static let bend = 1.3
    /// ₽ за километр: бензин и износ.
    static let perKm = 12.0

    static func km(_ a: Point, _ b: Point) -> Double {
        let shift = NearRadar.offset(from: (a.latitude, a.longitude), to: (b.latitude, b.longitude))
        return (shift.east * shift.east + shift.north * shift.north).squareRoot() / 1_000 * bend
    }

    /// Самый короткий круг «объект — магазины — объект» и порядок объезда; nil — где‑то филиала не нашли.
    func trip(_ ids: [String]) -> (km: Double, order: [String])? {
        // Интернет‑магазин везёт сам: в круг он не входит.
        let ids = ids.filter { !none.contains($0) }
        let points = ids.compactMap { id in shops[id].map { (id: id, at: $0) } }
        guard points.count == ids.count, !points.isEmpty else { return points.isEmpty && ids.isEmpty ? (0, []) : nil }
        // Больше пяти магазинов за день не объезжают: дальше — просто к ближайшему.
        if points.count > 5 { return nearest(points) }
        var best = Double.infinity, order: [String] = []
        func walk(_ left: [(id: String, at: Point)], _ from: Point, _ way: Double, _ done: [String]) {
            guard way < best else { return }
            if left.isEmpty {
                let whole = way + Self.km(from, home)
                if whole < best { best = whole; order = done }
                return
            }
            for (i, next) in left.enumerated() {
                var rest = left
                rest.remove(at: i)
                walk(rest, next.at, way + Self.km(from, next.at), done + [next.id])
            }
        }
        walk(points, home, 0, [])
        return (best, order)
    }

    private func nearest(_ points: [(id: String, at: Point)]) -> (km: Double, order: [String]) {
        var left = points, from = home, way = 0.0, order: [String] = []
        while let i = left.indices.min(by: { Self.km(from, left[$0].at) < Self.km(from, left[$1].at) }) {
            let next = left.remove(at: i)
            way += Self.km(from, next.at)
            from = next.at
            order.append(next.id)
        }
        return (way + Self.km(from, home), order)
    }

    /// Сколько стоит съездить; куда везёт доставка, туда не едем. nil — расстояния не знаем.
    func cost(_ plan: ShopPlan) -> (km: Double, money: Double)? {
        trip(plan.parts.filter { $0.delivery <= 0 }.map(\.id)).map { ($0.km, ($0.km * Self.perKm / 10).rounded() * 10) }
    }

    /// «За лишний магазин» для выбора набора: круг до него отдельно.
    func detour(_ shop: String) -> Double? { shops[shop].map { Self.km(home, $0) * 2 * Self.perKm } }
}

extension ShopAdvice {
    /// Дорога в этом совете: сколько ехать в один магазин и в несколько и что остаётся от экономии.
    struct Way: Equatable, Sendable {
        let oneKm: Double
        let manyKm: Double
        let one: Double
        let many: Double
        /// Выгода нескольких магазинов за вычетом лишней дороги.
        let net: Double
    }

    func way(_ roads: ShopRoads?) -> Way? {
        guard let roads, let one, let many, let same, let short = roads.cost(one.plan), let long = roads.cost(many) else { return nil }
        return Way(oneKm: short.km, manyKm: long.km, one: short.money, many: long.money, net: same.saving - max(0, long.money - short.money))
    }

    /// На сколько выбранный магазин дешевле остальных на том же наборе: от ближайшего соперника до самого дорогого. nil — сравнить
    /// не с кем или разницы нет.
    var lead: (from: Double, to: Double, next: Shop)? {
        guard let one, one.rivals > 0 else { return nil }
        let rivals = scores.compactMap { score in score.common.map { (shop: score.shop, sum: $0) } }
        guard let own = rivals.first(where: { $0.shop.id == one.shop.id })?.sum else { return nil }
        let others = rivals.filter { $0.shop.id != one.shop.id }.sorted { $0.sum < $1.sum }
        guard let next = others.first, let last = others.last, next.sum - own >= 1 else { return nil }
        return (next.sum - own, last.sum - own, next.shop)
    }
}

// MARK: - «Вы рядом, зайдите»

/// Место, у которого стоит напомнить: магазин и что в нём взять.
struct ShopNearby: Equatable, Sendable {
    var id: String
    var title: String
    var latitude: Double
    var longitude: Double
    /// Номер сети (`Shop.id`), если узнали: тогда говорим о её ценах и о том, что решили купить именно здесь.
    var shop: String?

    /// iOS следит не больше чем за двадцатью местами; нам хватает ближайших.
    static let limit = 8
    static let radius = 250.0

    /// Что сказать у этого магазина: заголовок и строка «Затирка — 640 ₽, клей — 1 900 ₽ и ещё 2». nil — брать здесь нечего.
    func words(_ list: ShoppingList, week: ShoppingWeek?, city: String?, now: Date = Date(), tr: (String) -> String) -> (title: String, body: String)? {
        let soon = list.nowStages(week)
        let open = list.items.filter { $0.status == .needed }
        func isHere(_ item: ShoppingItem) -> Bool {
            item.storeName.map { ShopNames.shop($0, url: item.productURL)?.id == shop && shop != nil } ?? false
        }
        let own = open.filter(isHere)
        // Решили купить именно здесь — это; иначе — то, что нужно сейчас и ещё не закреплено за другим магазином.
        let here = own.isEmpty ? open.filter { soon.contains($0.stage) && ($0.storeName ?? "").isEmpty } : own
        guard !here.isEmpty else { return nil }
        let words = here.prefix(3).map { item -> String in
            let price = shop.flatMap { id in ShopTable.trusted(item, in: list, city: city, now: now).first { $0.shop.id == id } }
            let need = item.remainingCount(reserve: list.reserve)
            let sum = price.map { $0.perUnit * (item.package?.size ?? 1) * need } ?? item.plannedPrice.map { $0 * need }
            return tr(item.name) + (sum.map { " — " + ShoppingText.money($0) } ?? "")
        }
        var body = words.joined(separator: ", ")
        if here.count > words.count { body += " " + String(format: tr("и ещё %lld"), here.count - words.count) }
        return (String(format: tr("Вы рядом: %@"), title), body)
    }
}
