import Foundation

// MARK: - Как платим: доли этапов тянут пальцем
// Граница между двумя этапами двигает только их: одному прибавили, у другого убавили. Вместе всегда 100 %.

enum PaymentSplit {
    /// Шаг и самая маленькая доля, %.
    static let step = 5.0

    /// Передвинуть границу после этапа `border` на `percent` вправо (меньше нуля — влево).
    static func moving(_ stages: [PaymentStage], border: Int, by percent: Double) -> [PaymentStage] {
        guard stages.indices.contains(border), stages.indices.contains(border + 1) else { return stages }
        let steps = (percent / step).rounded() * step
        let left = stages[border].percent, right = stages[border + 1].percent
        let shift = min(max(steps, min(0, step - left)), max(0, right - step))
        guard abs(shift) > 0.01 else { return stages }
        var out = stages
        out[border].percent = left + shift
        out[border + 1].percent = right - shift
        return out
    }

    /// Удержание не тянут: оно считается от последнего этапа.
    static func borders(_ stages: [PaymentStage]) -> [Int] {
        guard stages.count > 1 else { return [] }
        return (0..<(stages.count - 1)).filter { !stages[$0].isRetention && !stages[$0 + 1].isRetention }
    }

    enum Advice: Equatable {
        /// Аванс больше 40 %.
        case bigAdvance(Int)
        /// После приёмки остаётся меньше 10 %.
        case smallFinal(Int)
        case good

        /// Ключи каталога строк.
        var title: String {
            switch self {
            case .bigAdvance: return "Большой аванс"
            case .smallFinal: return "Мало остаётся на конец"
            case .good: return "Хороший график"
            }
        }

        var detail: String {
            switch self {
            case .bigAdvance: return "Если мастер пропадёт, вернуть деньги трудно. Обычно платят до 30 %"
            case .smallFinal: return "Оставьте хотя бы 10 %: отдадите, когда всё примете"
            case .good: return "Деньги идут за сделанным, а последние — после приёмки"
            }
        }
    }

    static func advice(_ stages: [PaymentStage]) -> Advice {
        guard let first = stages.first, stages.count > 1 else { return .bigAdvance(100) }
        if first.percent > 40.01 { return .bigAdvance(Int(first.percent.rounded())) }
        // Удержание и последний обычный этап отдают после приёмки вместе.
        let final = stages.filter(\.isRetention).reduce(0) { $0 + $1.percent } + (stages.last { !$0.isRetention }?.percent ?? 0)
        return final < 9.99 ? .smallFinal(Int(final.rounded())) : .good
    }
}
