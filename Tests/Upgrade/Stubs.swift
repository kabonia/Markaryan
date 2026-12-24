import Foundation

// Чем приложение пользуется помимо данных: перевод строк, единицы, голос. Проверке важно одно — что записи читаются.

extension String {
    var tr: String { self }
    var trNumbers: String { self }
}

enum AppLanguage {
    static var isRussian = true
    static let code = "ru"
}

enum Units { static var imperial = false }
enum HumanVoice { static var voiceSetting = "female" }
enum AssistantNumber { static func parse(_ text: String) -> Double? { Double(text) } }
