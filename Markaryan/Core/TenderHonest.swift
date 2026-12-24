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
