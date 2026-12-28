import SwiftUI

#if DEBUG
/// Примеры «Сравнить магазины» для снимков экрана: маршруты «shops…» (ScreenshotRoutes). Цены придуманы.
extension ShopCompareDemo {
    static func make(_ route: String) -> ShopCompareDemo {
        let now = Date()
        let state = route.dropFirst("shops-".count)
        var demo = ShopCompareDemo(list: ShoppingList.sample(now: now))
        func id(_ prefix: String) -> UUID { demo.list.items.first { $0.name.hasPrefix(prefix) }?.id ?? UUID() }
        switch state {
        case "empty": demo.list = ShoppingList(projectKey: "demo", title: "Квартира на Лесной")
        case "bought": for item in demo.list.items { demo.list.setStatus(.bought, of: item.id) }
        case "city": demo.city = nil
        case "start": break
        case "busy": demo.state = .running(items: 11, since: now.addingTimeInterval(-40))
        case "error": demo.state = .failed(.init(text: "Нет связи с интернетом. Проверьте связь и нажмите «Повторить».".tr))
        case "credits": demo.state = .failed(.init(text: "На балансе 2 кредита, а поиску нужно до 9.", needsTopUp: true))
        case "few": demo.fill(now, items: 3)
        case "old": demo.fill(now.addingTimeInterval(-20 * 86_400))
        default: demo.fill(now.addingTimeInterval(-86_400))
        }
        // Дорога: Краснодар, объект и три магазина вокруг.
        demo.roads = ShopRoads(home: .init(latitude: 45.035, longitude: 38.975), shops: ["lemanapro": .init(latitude: 45.09, longitude: 38.90), "petrovich": .init(latitude: 45.05, longitude: 39.03), "saturn": .init(latitude: 45.02, longitude: 39.07)])
        switch state {
        case "found": demo.state = .found(.init(priced: 10, asked: 11))
        case "item": demo.sheet = .item(id("Плиточный клей"), entering: false)
        case "price": demo.sheet = .item(id("Плиточный клей"), entering: true)
        case "shop": demo.sheet = .shop("lemanapro")
        case "info": demo.sheet = .info
        case "ask":
            demo.money = ObjectMoney(receipts: [ReceiptRecord(photoID: nil, total: 1_140, date: now.addingTimeInterval(-6 * 86_400), storeName: "Стройбаза")])
            demo.lines = [ShopReceiptLine(name: "Клей монтажный 25 кг", count: 2, unit: "шт", sum: 1_140)]
        case "done":
            let table = ShopTable.make(demo.list, city: demo.city), advice = ShopAdvice.make(table)
            demo.list.choose((advice.many ?? advice.one?.plan)?.picks ?? [:])
        default: break
        }
        return demo
    }

    /// Цены четырёх магазинов; `items` — только у первых позиций.
    private mutating func fill(_ seen: Date, items: Int = .max) {
        let prices: [(name: String, size: Double, by: [String: Double])] = [
            ("Керамогранит", 1, ["lemanapro": 1_650, "petrovich": 1_590]),
            ("Плиточный клей", 25, ["lemanapro": 489, "petrovich": 455, "saturn": 440]),
            ("Затирка", 2, ["lemanapro": 2_190, "petrovich": 2_350, "vseinstrumenti": 2_090]),
            ("Смеситель", 1, ["lemanapro": 6_990, "saturn": 7_400, "vseinstrumenti": 6_290]),
            ("Гофра", 1, ["lemanapro": 390, "saturn": 350, "vseinstrumenti": 410]),
            ("Краска", 9, ["lemanapro": 5_490, "petrovich": 5_890, "saturn": 5_290]),
            ("Ламинат", 1, ["lemanapro": 1_090, "petrovich": 990]),
            ("Подложка", 10, ["lemanapro": 790, "petrovich": 690]),
            ("Плинтус", 2.5, ["lemanapro": 540, "petrovich": 495]),
            ("Розетка", 1, ["lemanapro": 320, "saturn": 289, "vseinstrumenti": 265]),
        ]
        var known: [String] = []
        let titles = ["lemanapro": "Лемана ПРО", "petrovich": "Петрович", "saturn": "Сатурн", "vseinstrumenti": "ВсеИнструменты.ру"]
        for line in prices.prefix(items) {
            guard let item = list.items.first(where: { $0.name.hasPrefix(line.name) }) else { continue }
            known.append(item.key)
            for (id, price) in line.by {
                let own = id == "petrovich" && line.name == "Плинтус", receipt = id == "saturn" && line.name == "Плиточный клей"
                list.shops.put(ShopPrice(item: item.key, shop: Shop(id: id, title: titles[id] ?? id), price: price, size: line.size,
                                         product: receipt || own ? "" : item.name, url: receipt || own ? nil : "https://example.com/p", analog: id == "saturn" && line.name == "Краска",
                                         source: receipt ? .receipt : own ? .own : .search, seen: seen, city: city))
            }
        }
        list.shops.mark(items == .max ? list.items.map(\.key) : known, city: city ?? "", now: seen)
    }
}
#endif
