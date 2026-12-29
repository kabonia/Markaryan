// Перевод строк для проверки без приложения: каталог Localizable.xcstrings читаем сами, язык задаёт тест. Нет перевода или
// подстановки (%@, %lld) в нём другие — строка попадает в `badStrings`.
import Foundation

enum AppLanguage {
    nonisolated(unsafe) static var code = "ru"
    static var isRussian: Bool { code.hasPrefix("ru") }
}

nonisolated(unsafe) var badStrings: Set<String> = []

/// Перевод строки; у слов об устройстве — «iPhone» или «iPad» — берём телефонный.
func unit(_ language: Any?) -> String? {
    let entry = language as? [String: Any]
    let phone = ((entry?["variations"] as? [String: Any])?["device"] as? [String: Any])?["other"] as? [String: Any]
    return ((entry?["stringUnit"] ?? phone?["stringUnit"]) as? [String: Any])?["value"] as? String
}

let catalog: [String: [String: String]] = {
    let url = URL(fileURLWithPath: "Markaryan/Localizable.xcstrings")
    let json = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    let strings = json?["strings"] as? [String: Any] ?? [:]
    return strings.mapValues { value in
        let languages = (value as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
        return languages.compactMapValues { unit($0) }
    }
}()

/// Подстановки строки по порядку: «%1$@» и «%@» — одно и то же.
func placeholders(_ text: String) -> [String] {
    let pattern = try! NSRegularExpression(pattern: "%(?:[0-9]+\\$)?(@|lld|d|%)")
    let whole = NSRange(text.startIndex..., in: text)
    return pattern.matches(in: text, range: whole).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }.filter { $0 != "%" }.sorted()
}

extension String {
    var tr: String {
        if AppLanguage.isRussian { return self }
        guard let value = catalog[self]?[AppLanguage.code] else { badStrings.insert("нет \(AppLanguage.code): \(self)"); return self }
        if placeholders(value) != placeholders(self) { badStrings.insert("подстановки \(AppLanguage.code): \(self) → \(value)") }
        return value
    }
}
