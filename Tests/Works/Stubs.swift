import Foundation

// В приложении это L10n.swift: перевод из каталога, язык интерфейса и единицы. Для тестов — русский и метры.
extension String {
    var tr: String { self }
    var trNumbers: String { self }
}
enum AppLanguage { static var isRussian = true }
enum Units { static var imperial = false }
