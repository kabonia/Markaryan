import Foundation

// В приложении это L10n.swift: перевод из каталога и язык интерфейса. Здесь каталог — тот же Localizable.xcstrings, поэтому
// договор проверяется на всех четырёх языках так, как его увидит человек.
enum AppLanguage {
    nonisolated(unsafe) static var code = "ru"
    static var isRussian: Bool { code.hasPrefix("ru") }
}

enum Units { static var imperial: Bool { false } }

enum Catalog {
    /// Русская строка → язык → перевод.
    static let table: [String: [String: String]] = {
        struct File: Decodable {
            struct Entry: Decodable { var localizations: [String: Localization]? }
            /// У слов об устройстве — «iPhone» или «iPad» — свой перевод на каждое.
            struct Localization: Decodable { var stringUnit: Unit?; var variations: [String: [String: Form]]? }
            struct Form: Decodable { var stringUnit: Unit }
            struct Unit: Decodable { var value: String }
            var strings: [String: Entry]
        }
        let data = try! Data(contentsOf: URL(fileURLWithPath: "Markaryan/Localizable.xcstrings"))
        let file = try! JSONDecoder().decode(File.self, from: data)
        return file.strings.mapValues { ($0.localizations ?? [:]).compactMapValues { ($0.stringUnit ?? $0.variations?["device"]?["other"]?.stringUnit)?.value } }
    }()
    /// Чего не нашли в каталоге — видно в проверке переводов.
    nonisolated(unsafe) static var missing = Set<String>()
}

extension String {
    var tr: String {
        guard !AppLanguage.isRussian else { return self }
        if let value = Catalog.table[self]?[AppLanguage.code] { return value }
        // Уже переведённое (составное название платежа) второй раз не ищем.
        if range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil { Catalog.missing.insert(self) }
        return self
    }
    var trNumbers: String { tr }
}
