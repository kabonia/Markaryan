import Foundation

// MARK: - «Вернуть лишнее»: купили больше, чем нужно

struct Leftover: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    /// Сколько лишних упаковок или штук.
    let count: Double
    let text: String
    /// Сколько за это вернут, ₽; nil — цены не знаем.
    let money: Double?
    let store: String
    /// До какого дня обычно принимают: 14 дней со дня покупки.
    let until: Date?

    /// Что можно отвезти обратно: целые упаковки сверх расчёта. Отрезное и смеси‑расходники, купленные ровно, не считаем.
    static func list(_ items: [ShoppingItem], reserve: Double, now: Date = Date(), calendar: Calendar = .current) -> [Leftover] {
        items.compactMap { item in
            let extra = (item.boughtCount - need(item, reserve: reserve)).rounded(.down)
            guard item.boughtCount > 0, extra >= 1, !isCut(item) else { return nil }
            let price = item.actualPrice ?? item.plannedPrice
            let until = item.boughtAt.flatMap { calendar.date(byAdding: .day, value: 14, to: calendar.startOfDay(for: $0)) }
            if let until, until < calendar.startOfDay(for: now) { return nil }
            return Leftover(id: item.id, name: item.name, count: extra, text: item.countText(extra), money: price.map { $0 * extra }, store: item.storeName ?? "", until: until)
        }
        .sorted { ($0.until ?? .distantFuture, $1.money ?? 0) < ($1.until ?? .distantFuture, $0.money ?? 0) }
    }

    static func total(_ list: [Leftover]) -> Double { list.reduce(0) { $0 + ($1.money ?? 0) } }

    /// Сколько нужно по расчёту; ручное количество — это уже решение человека, лишнего там нет.
    private static func need(_ item: ShoppingItem, reserve: Double) -> Double {
        guard item.manualCount == nil, !item.custom else { return item.boughtCount }
        return item.buyCount(reserve: reserve)
    }

    /// Отрезанное от рулона или бухты обратно не берут.
    private static func isCut(_ item: ShoppingItem) -> Bool { item.package == nil && item.unit == "м" }
}
