import Foundation

// MARK: - «Кто сколько внёс»: кто платил и сколько

struct Contribution: Identifiable, Equatable {
    /// Имя того, кто платил; пусто — «вы».
    let name: String
    let sum: Double
    let share: Double
    var id: String { name }
}

enum Contributions {
    /// Кто платил — по записям трат; больше внёс — первым. Возвраты уменьшают вклад того же человека. `me` — своё имя в общем
    /// объекте: записанное им и без имени — это «вы».
    static func list(_ spends: [SpendRecord], me: String = "") -> [Contribution] {
        var sums: [String: Double] = [:]
        for spend in spends {
            let name = spend.payer.trimmingCharacters(in: .whitespacesAndNewlines)
            sums[name == me ? "" : name, default: 0] += spend.amount
        }
        let total = sums.values.reduce(0) { $0 + max(0, $1) }
        guard total > 0 else { return [] }
        return sums.filter { $0.value > 0.5 }.map { Contribution(name: $0.key, sum: $0.value, share: $0.value / total) }
            .sorted { ($0.sum, $1.name) > ($1.sum, $0.name) }
    }

    /// Доли целыми процентами, в сумме ровно 100: недостающее — тем, у кого отброшено больше.
    static func percents(_ people: [Contribution]) -> [String: Int] {
        let exact = people.map { max(0, $0.share) * 100 }
        var out = exact.map { Int($0.rounded(.down)) }
        let left = Int(exact.reduce(0, +).rounded()) - out.reduce(0, +)
        for index in exact.indices.sorted(by: { exact[$0] - exact[$0].rounded(.down) > exact[$1] - exact[$1].rounded(.down) }).prefix(max(0, left)) { out[index] += 1 }
        return Dictionary(zip(people.map(\.name), out), uniquingKeysWith: { a, _ in a })
    }

    struct Transfer: Equatable {
        let from: String
        let to: String
        let sum: Double
    }

    /// «Поровну»: кто кому переводит, чтобы вклад стал одинаковым. Переводов — как можно меньше.
    static func even(_ people: [Contribution]) -> [Transfer] {
        guard people.count > 1 else { return [] }
        let part = people.reduce(0) { $0 + $1.sum } / Double(people.count)
        var owes = people.filter { $0.sum < part - 0.5 }.map { ($0.name, part - $0.sum) }.sorted { $0.1 > $1.1 }
        var gets = people.filter { $0.sum > part + 0.5 }.map { ($0.name, $0.sum - part) }.sorted { $0.1 > $1.1 }
        var out: [Transfer] = []
        while let debtor = owes.first, let lender = gets.first {
            let sum = min(debtor.1, lender.1)
            out.append(Transfer(from: debtor.0, to: lender.0, sum: sum.rounded()))
            owes[0].1 -= sum
            gets[0].1 -= sum
            if owes[0].1 < 0.5 { owes.removeFirst() }
            if gets[0].1 < 0.5 { gets.removeFirst() }
        }
        return out
    }
}
