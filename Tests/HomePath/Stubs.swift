import Foundation

// Перевод, единицы и короткая сумма в приложении живут рядом с экранами (SwiftUI) — здесь их простая замена: строки
// остаются русскими.
extension String {
    var tr: String { self }
    var trNumbers: String { self }
}

enum Units {
    static var imperial = false
    static func area(_ value: Double, digits: Int = 1) -> String { "\(Int(value.rounded())) м²" }
}

enum AppLanguage { static var isRussian = true }
