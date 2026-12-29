import Foundation

// MARK: - «Найти такую же»: похожие вещи в магазинах
// Ответ сервера — строка поиска цен с карточками товаров: название, ссылка, цена, у нового сервера ещё магазин и размеры.
// Прежний сервер размеров не знает — тогда их просто нет, выдумывать не будем. Только Foundation — Tests/Pile.

struct SimilarGood: Codable, Equatable, Hashable, Identifiable, Sendable {
    var title: String
    var url: String
    var price: Double
    var shop: String?
    /// Сантиметры — как написал магазин.
    var width: Double?
    var depth: Double?
    var height: Double?

    var id: String { url }

    /// «80 × 76 × 82 см»; чего магазин не написал — того нет.
    var size: String? {
        let sides = [width, depth, height].compactMap { $0 }
        guard sides.count >= 2 else { return nil }
        return sides.map { ScreenText.number($0, digits: 1) }.joined(separator: " × ") + " " + ScreenText.tr("см")
    }

    /// Магазин словом: как назвал сервер или по адресу ссылки.
    var shopName: String {
        if let shop, !shop.isEmpty { return shop }
        let host = URL(string: url)?.host ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

enum SimilarGoods {
    /// Ответ `v1/ai/price-estimate` → товары: сначала ближе по размеру к своей вещи, без размеров — после них.
    static func read(_ data: Data, like box: (length: Double, width: Double, height: Double)? = nil) -> [SimilarGood] {
        struct Answer: Decodable {
            struct Row: Decodable { let sources: [Soft]? }
            struct Soft: Decodable {
                let good: SimilarGood?
                init(from decoder: Decoder) throws { good = try? SimilarGood(from: decoder) }
            }
            let items: [Row]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        var seen = Set<String>()
        let goods = answer.items.flatMap { $0.sources ?? [] }.compactMap(\.good).filter {
            $0.price > 0 && !$0.title.isEmpty && ($0.url.hasPrefix("https://") || $0.url.hasPrefix("http://")) && seen.insert($0.url).inserted
        }
        guard let box else { return goods }
        return goods.enumerated().sorted { a, b in
            let p = gap(a.element, box), q = gap(b.element, box)
            return p != q ? p < q : a.offset < b.offset
        }.map(\.element)
    }

    /// Когда магазины смотрели на самом деле: список сервер помнит неделю.
    static func date(_ data: Data) -> Date? {
        struct Answer: Decodable { let updatedAt: String }
        return (try? JSONDecoder().decode(Answer.self, from: data)).flatMap { ISO8601DateFormatter().date(from: $0.updatedAt) }
    }

    /// На сколько товар другого размера, см: самая большая разница по сторонам. Длина и ширина у магазина бывают местами.
    static func gap(_ good: SimilarGood, _ box: (length: Double, width: Double, height: Double)) -> Double {
        guard let width = good.width, let depth = good.depth else { return .infinity }
        let sides = [width, depth].sorted(by: >), own = [box.length * 100, box.width * 100].sorted(by: >)
        let flat = max(abs(sides[0] - own[0]), abs(sides[1] - own[1]))
        return max(flat, good.height.map { abs($0 - box.height * 100) } ?? 0).rounded()
    }

    /// Размер для запроса: «82 × 78 × 74 см».
    static func words(_ box: (length: Double, width: Double, height: Double)) -> String {
        [box.length, box.width, box.height].map { String(Int(($0 * 100).rounded())) }.joined(separator: " × ") + " см"
    }

    /// Тело запроса: одна вещь; `similar` прежний сервер не заметит и ответит обычным поиском цены. `again` — искать заново, а не
    /// отдавать найденное на этой неделе.
    static func request(name: String, size: String, city: String, again: Bool = false) -> [String: Any] {
        var body: [String: Any] = ["name": "similar_goods", "city": city, "similar": true,
                                   "items": [["name": String(name.prefix(200)), "amount": size, "unit": "шт", "quantity": 1, "kind": "material"] as [String: Any]]]
        if again { body["again"] = true }
        return body
    }
}
