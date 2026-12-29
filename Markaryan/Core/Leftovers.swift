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
    /// Сколько осталось, человек может вписать сам (`ShoppingItem.leftover`); 0 — оставил себе, о таком не напоминаем.
    static func list(_ items: [ShoppingItem], reserve: Double, now: Date = Date(), calendar: Calendar = .current) -> [Leftover] {
        items.compactMap { item in
            let extra = min(item.boughtCount, item.leftover ?? item.boughtCount - need(item, reserve: reserve)).rounded(.down)
            guard item.boughtCount > 0, extra >= 1, !isCut(item) else { return nil }
            let price = item.actualPrice ?? item.plannedPrice
            let until = item.boughtAt.flatMap { calendar.date(byAdding: .day, value: 14, to: calendar.startOfDay(for: $0)) }
            if let until, until < calendar.startOfDay(for: now) { return nil }
            return Leftover(id: item.id, name: item.name, count: extra, text: item.countText(extra), money: price.map { $0 * extra }, store: item.storeName ?? "", until: until)
        }
        .sorted { ($0.until ?? .distantFuture, $1.money ?? 0) < ($1.until ?? .distantFuture, $0.money ?? 0) }
    }

    static func total(_ list: [Leftover]) -> Double { list.reduce(0) { $0 + ($1.money ?? 0) } }

    /// Напомнить за три дня до конца срока, в 11:00; меньше трёх дней — завтра в 11:00, но не позже последнего дня. nil — поздно
    /// или срока не знаем. Одно напоминание на день: лишнее из одной покупки возвращают одной поездкой.
    struct Notice: Equatable {
        let date: Date
        let until: Date
        let items: [Leftover]
    }

    static func notices(_ list: [Leftover], now: Date = Date(), calendar: Calendar = .current) -> [Notice] {
        Dictionary(grouping: list.filter { $0.until != nil }, by: { $0.until ?? now }).compactMap { until, items in
            func at11(_ day: Date) -> Date? { calendar.date(bySettingHour: 11, minute: 0, second: 0, of: day) }
            guard let last = at11(until) else { return nil }
            let early = calendar.date(byAdding: .day, value: -3, to: until).flatMap(at11)
            let next = calendar.nextDate(after: now, matching: DateComponents(hour: 11, minute: 0, second: 0), matchingPolicy: .nextTime)
            guard let date = early.flatMap({ $0 > now ? $0 : nil }) ?? next, date <= last else { return nil }
            return Notice(date: date, until: until, items: items.sorted { ($0.money ?? 0, $1.name) > ($1.money ?? 0, $0.name) })
        }
        .sorted { $0.date < $1.date }
    }

    /// Сколько нужно по расчёту; ручное количество — это уже решение человека, лишнего там нет.
    private static func need(_ item: ShoppingItem, reserve: Double) -> Double {
        guard item.manualCount == nil, !item.custom else { return item.boughtCount }
        return item.buyCount(reserve: reserve)
    }

    /// Отрезанное от рулона или бухты обратно не берут.
    private static func isCut(_ item: ShoppingItem) -> Bool { item.package == nil && item.unit == "м" }
}

extension ShoppingList {
    /// «Вернул»: купленного стало меньше, а деньги уходят из «Потрачено» — поправка к той покупке, которой товар записан.
    mutating func giveBack(_ id: UUID, count: Double, now: Date = Date()) -> [Correction] {
        guard let index = items.firstIndex(where: { $0.id == id }), count > 0 else { return [] }
        let gone = min(count, items[index].boughtCount)
        var rest = gone, out: [Correction] = [], list = items[index].recorded
        // Возвращают последнее купленное.
        for at in list.indices.reversed() where rest > 1e-9 {
            guard let purchase = list[at].purchase, list[at].count > 1e-9 else { continue }
            let part = min(rest, list[at].count), money = SpendBook.rounded(list[at].amount * part / list[at].count)
            list[at] = ShoppingRecorded(purchase: purchase, count: list[at].count - part, amount: list[at].amount - money, at: now)
            if money >= 0.5 { out.append(Correction(purchase: purchase, name: items[index].name, stage: items[index].stage, delta: -money)) }
            rest -= part
        }
        items[index].setRecorded(list)
        items[index].boughtCount -= gone
        items[index].leftover = max(0, (items[index].leftover ?? gone) - gone)
        updatedAt = now
        return out
    }

    /// «Осталось лишних: 3» — вписал человек; 0 — «оставлю себе».
    mutating func setLeftover(_ count: Double?, of id: UUID, now: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].leftover = count.map { min(max(0, $0), items[index].boughtCount) }
        updatedAt = now
    }
}
