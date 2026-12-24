import Foundation

// MARK: - Запрос цен до отправки и после ответов
//
// «Сравнить цены мастеров» уходил с одного касания: что в нём, человек не видел. Теперь сначала — что увидят мастера и что
// не войдёт. Только Foundation: проверяется тестами (Tests/Works); сеть и хранение — Tenders.swift.

struct TenderLineDraft {
    var name: String
    var unit: String
    var quantity: Double
    var market: Double? = nil
}

struct TenderDraft {
    struct Line: Identifiable {
        /// Место строки в смете.
        var id: Int
        var line: TenderLineDraft
        /// Галочка: отправлять ли эту работу мастерам.
        var on = true
    }

    /// Больше строк сервер в запрос не берёт.
    static let maxLines = 80

    var title: String
    var about: String
    /// Город без адреса; nil — не выбран, и мастера увидят запрос без города.
    var city: String?
    /// Строки, которые можно отправить: с названием и объёмом.
    var lines: [Line]
    /// Строк сметы без объёма или без названия: мастеру нечего в них оценить.
    let empty: Int

    init(title: String, about: String = "", city: String?, lines source: [TenderLineDraft]) {
        self.title = title
        self.about = about
        self.city = city
        lines = Self.sendable(source).enumerated().map { Line(id: $0.offset, line: $0.element) }
        empty = source.count - lines.count
    }

    /// Уйдут мастерам.
    var sent: [TenderLineDraft] { Array(chosen.prefix(Self.maxLines)) }
    /// Отмечены, но сверх предела — в запрос не войдут.
    var left: [TenderLineDraft] { Array(chosen.dropFirst(Self.maxLines)) }

    private var chosen: [TenderLineDraft] { lines.filter(\.on).map(\.line) }

    /// Строки, которые уйдут в запрос: объём округлён до сотых, нулевые и безымянные — прочь (иначе сервер их отбросит).
    static func sendable(_ lines: [TenderLineDraft]) -> [TenderLineDraft] {
        lines.compactMap { line in
            var l = line
            l.name = l.name.trimmingCharacters(in: .whitespacesAndNewlines)
            l.quantity = l.quantity.isFinite ? (l.quantity * 100).rounded() / 100 : 0
            return l.quantity > 0 && !l.name.isEmpty ? l : nil
        }
    }
}

extension ContractOption {
    /// Работа из сметы объекта — строкой запроса: что, где и сколько. `market` — цена работы за единицу по смете: с ней сравнит
    /// хозяин, мастеру её не показываем.
    var priceLine: TenderLineDraft {
        let count = quantity ?? 0
        let name = place.isEmpty ? title.tr : title.tr + " · " + place
        return TenderLineDraft(name: name, unit: unit.tr, quantity: count, market: count > 0 && labor > 0 ? labor / count : nil)
    }
}

// MARK: - Что в ответах нового

/// Предложения мастера могут не только добавиться, но и поменяться: новая цена — снова новость. Поэтому помним не число, а
/// время последнего увиденного. Время сервер пишет одинаково (UTC, до миллисекунд) — строки сравниваются как есть.
enum TenderNews {
    /// Сколько предложений человек уже видел.
    static func seen(_ dates: [String], upTo mark: String?) -> Int {
        guard let mark, !mark.isEmpty else { return 0 }
        return dates.filter { $0 <= mark }.count
    }

    /// Отметка «видел всё, что пришло».
    static func mark(_ dates: [String]) -> String? { dates.max() }
}

/// Последний ответ сервера: без сети видно, кто что предложил и когда это пришло.
struct TenderCache<Item: Codable>: Codable {
    var at: Date
    var tenders: [Item]

    init(at: Date, tenders: [Item]) {
        self.at = at
        self.tenders = tenders
    }

    private enum CodingKeys: String, CodingKey { case at, tenders }

    /// Одна запись, которую эта версия не поняла, не стирает остальные.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = (try? c.decode(Date.self, forKey: .at)) ?? .distantPast
        tenders = ((try? c.decode([Loose].self, forKey: .tenders)) ?? []).compactMap(\.item)
    }

    private struct Loose: Decodable {
        let item: Item?
        init(from decoder: Decoder) throws { item = try? Item(from: decoder) }
    }
}
