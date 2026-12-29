import Foundation

// MARK: - Цены мастеров по‑честному: дешёвая смета часто дешёвая потому, что в ней не всё
// К цене добавляем работы, которые мастер не посчитал: по обычной цене у других мастеров, а нет её — по вашей смете.

extension Tender {
    struct Honest: Identifiable, Equatable {
        let bid: TenderBid
        /// Что мастер не посчитал — названия работ.
        let gaps: [String]
        /// Во сколько обойдётся забытое; что оценить нечем, сюда не вошло (`unknown`).
        let added: Double
        let unknown: Int
        var id: String { bid.id }
        var total: Double { bid.total + added }
        var isFull: Bool { gaps.isEmpty }
    }

    func honest(_ bid: TenderBid) -> Honest {
        var gaps: [String] = [], added = 0.0, unknown = 0
        for (position, line) in lines.enumerated() where price(bid, at: position) == nil {
            gaps.append(line.name)
            let usual = medianPrice(at: position) ?? line.market
            if let usual, usual > 0 { added += usual * line.quantity } else { unknown += 1 }
        }
        return Honest(bid: bid, gaps: gaps, added: added, unknown: unknown)
    }

    /// Дешёвые сверху — уже с забытыми работами; при равной цене сначала полная.
    var honestBids: [Honest] {
        bids.map(honest).sorted { ($0.total, $0.gaps.count, $0.bid.at) < ($1.total, $1.gaps.count, $1.bid.at) }
    }

    // MARK: Почему он дороже

    /// Одно дело мастера против остальных: «Электрика — дороже на 22 %».
    struct Reason: Identifiable, Equatable {
        /// Специальность или, если она в запросе одна, сама работа.
        let title: String
        let own: Double
        /// Сколько за то же просят остальные (середина их цен) или стоит по смете.
        let usual: Double
        var id: String { title }
        var gap: Double { own - usual }
        var percent: Int { usual > 0 ? Int(min(9_999, max(-100, ((own / usual - 1) * 100).rounded()))) : 0 }
        /// До пяти процентов — «как у всех».
        var isSame: Bool { abs(percent) <= 5 }
        /// О какой сумме просить: посередине между своей и обычной, круглая.
        var wish: Double {
            let middle = (own + usual) / 2, step: Double = middle >= 50_000 ? 1_000 : middle >= 5_000 ? 500 : 100
            let round = (middle / step).rounded() * step
            return round < own ? round : usual.rounded()
        }
    }

    /// Где мастер дороже и где дешевле других. `group` — к какому делу отнести работу. Цена мастера одна на весь запрос — сравниваем со
    /// сметой. Считаем только работы, которые назвал и он, и тот, с кем сравниваем. Самая большая разница — первой.
    func reasons(_ bid: TenderBid, group: (String) -> String) -> [Reason] {
        var sums: [String: (own: Double, usual: Double)] = [:], order: [String] = [], works: [Reason] = []
        for (position, line) in lines.enumerated() {
            guard let own = price(bid, at: position), own > 0 else { continue }
            let others = bids.filter { $0.id != bid.id }.compactMap { price($0, at: position) }.filter { $0 > 0 }.sorted()
            let middle = others.isEmpty ? nil : others.count % 2 == 1 ? others[others.count / 2] : (others[others.count / 2 - 1] + others[others.count / 2]) / 2
            guard let usual = middle ?? line.market, usual > 0 else { continue }
            let name = group(line.name), now = sums[name] ?? (0, 0)
            if sums[name] == nil { order.append(name) }
            sums[name] = (now.own + own * line.quantity, now.usual + usual * line.quantity)
            if !works.contains(where: { $0.title == line.name }) { works.append(Reason(title: line.name, own: own * line.quantity, usual: usual * line.quantity)) }
        }
        let list = order.count > 1 ? order.compactMap { name in sums[name].map { Reason(title: name, own: $0.own, usual: $0.usual) } } : works
        return list.sorted { $0.isSame != $1.isSame ? !$0.isSame : abs($0.gap) > abs($1.gap) }
    }

    /// О чём договариваться: самое большое «дороже».
    static func deal(_ reasons: [Reason]) -> Reason? { reasons.filter { !$0.isSame && $0.gap > 0 }.max { $0.gap < $1.gap } }

    enum Verdict: Equatable {
        /// Сравнивать не с кем.
        case single
        /// Самая низкая цена — у того, кто забыл работы; с ними дешевле другой.
        case trap(cheap: Honest, better: Honest)
        /// Дешевле всех и на самом деле.
        case best(Honest, spread: Double)
    }

    var verdict: Verdict {
        let list = honestBids
        guard list.count > 1, let first = list.first, let last = list.last else { return .single }
        if let cheap = bids.min(by: { $0.total < $1.total }), cheap.id != first.id, let row = list.first(where: { $0.id == cheap.id }), !row.isFull {
            return .trap(cheap: row, better: first)
        }
        return .best(first, spread: last.total - first.total)
    }
}
