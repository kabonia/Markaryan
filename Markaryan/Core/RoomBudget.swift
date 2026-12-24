import Foundation

// MARK: - «Уложиться в сумму»: пол, стены и уровень ремонта под ваши деньги
// Считаем настоящей сметой каждый вариант и берём самый дорогой из тех, что входят в сумму. Мебель и свои материалы
// остаются: их выбрал человек. Плитку в мокрой комнате на дерево не меняем.

enum RoomBudget {
    /// Ступеней отделки: от простой к дорогой.
    static let steps = 4

    /// Вариант: ступень отделки (nil — как сейчас) и уровень ремонта (nil — как сейчас).
    struct Choice: Hashable {
        var step: Int?
        var tier: WorkTier?
        static let now = Choice(step: nil, tier: nil)
    }

    struct Option: Equatable {
        var choice: Choice
        var total: Double
    }

    private static func isTile(_ pattern: String) -> Bool { pattern.hasPrefix("tile") || pattern == "marble" }

    /// Пол ступени: в комнате с плиткой — плитка, в остальных — дерево. Свой материал не трогаем.
    static func floor(_ step: Int, now: String) -> String? {
        guard !now.hasPrefix("user-") else { return nil }
        let row = isTile(now) ? ["tile-white", "tile-checker", "tile-azulejo", "marble"] : ["oak-light", "oak", "walnut", "loft"]
        return row[min(max(step, 0), row.count - 1)]
    }

    /// Стены ступени: пусто — краска, nil — оставить. Крашеные остаются крашеными; рейки и кирпич на простых ступенях — краска.
    static func walls(_ step: Int, now: String) -> String? {
        guard !now.isEmpty, !now.hasPrefix("user-") else { return nil }
        if isTile(now) { return ["tile-square", "tile-metro", "tile-metro", "tile-marble"][min(max(step, 0), 3)] }
        return step < 2 ? "" : nil
    }

    /// Дизайн с отделкой этой ступени — для расчёта: цвет и названия ставит студия.
    static func design(_ proposal: DesignProposal, step: Int?) -> DesignProposal {
        guard let step else { return proposal }
        var out = proposal
        if let floor = floor(step, now: proposal.floor.pattern) { out.floor.pattern = floor }
        if let walls = walls(step, now: proposal.walls.pattern) { out.walls.pattern = walls }
        return out
    }

    /// Что сравнить: все ступени со всеми уровнями. Уровень «как в дизайне» и «Обычный» стоят одинаково — второй раз не считаем.
    static func choices(tier now: WorkTier?, canChangeTier: Bool) -> [Choice] {
        let plain = now ?? .standard
        let tiers: [WorkTier?] = canChangeTier ? [nil] + WorkTier.allCases.filter { $0 != plain }.map(Optional.some) : [nil]
        return tiers.flatMap { tier in ([nil] + (0..<steps).map(Optional.some)).map { Choice(step: $0, tier: tier) } }
    }

    /// Самый дорогой из тех, что входят в сумму. Нынешний и так почти на всю сумму — ничего не меняем.
    /// Не входит ни один — самый дешёвый.
    static func pick(_ options: [Option], under sum: Double) -> Option? {
        let fits = options.filter { $0.total <= sum + 0.5 }
        guard let best = fits.max(by: { ($0.total, order($0.choice)) < ($1.total, order($1.choice)) }) else {
            return options.min { ($0.total, -order($0.choice)) < ($1.total, -order($1.choice)) }
        }
        if let now = fits.first(where: { $0.choice == .now }), best.total - now.total < sum * 0.03 { return now }
        return best
    }

    /// При равной цене — меньше перемен.
    private static func order(_ choice: Choice) -> Int { (choice.step == nil ? 2 : 0) + (choice.tier == nil ? 1 : 0) }

    /// Границы ползунка: от самого дешёвого до самого дорогого, до ровных тысяч.
    static func range(_ options: [Option]) -> ClosedRange<Double>? {
        guard let low = options.map(\.total).min(), let high = options.map(\.total).max(), high > low else { return nil }
        let step = 1_000.0
        return (low / step).rounded(.up) * step...max((high / step).rounded(.up) * step, (low / step).rounded(.up) * step + step)
    }
}
