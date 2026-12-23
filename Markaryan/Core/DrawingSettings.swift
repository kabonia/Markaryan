import Foundation

// MARK: - Настройки оформления листов и имена файлов чертежей
// Чистая логика, проверяется тестами на Linux (Tests/Drawings); сами файлы пишет `DrawingExport`.

struct DrawingExportSettings: Codable, Equatable {
    /// nil — по стране и языку устройства.
    var standard: DrawingStandardKind? = nil
    /// Стадия для штампа: «П», «Р» (РФ). Сначала не указана: стадия есть у официального проекта, а здесь — заготовка.
    var stage = ""
    /// Шифр (обозначение) объекта для графы 1; пусто — только марка раздела.
    var code = ""

    init(standard: DrawingStandardKind? = nil, stage: String = "", code: String = "") {
        self.standard = standard
        self.stage = stage
        self.code = code
    }

    /// Мягкое чтение: одно незнакомое значение не сбрасывает остальные. Сохранённая раньше стадия «Р» остаётся.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        standard = try? c.decode(DrawingStandardKind.self, forKey: .standard)
        stage = (try? c.decode(String.self, forKey: .stage)) ?? ""
        code = (try? c.decode(String.self, forKey: .code)) ?? ""
    }

    private static let key = "drawings.export.v1"

    static func load(_ defaults: UserDefaults = .standard) -> DrawingExportSettings {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(DrawingExportSettings.self, from: $0) } ?? DrawingExportSettings()
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// Стандарт с учётом выбора «Авто»: страна устройства, затем язык.
    func resolvedStandard(country: String? = Locale.current.region?.identifier, language: String = Locale.preferredLanguages.first ?? "ru") -> DrawingStandard {
        let kind = standard ?? DrawingStandardKind.automatic(countryCode: country, language: language)
        let lang: DrawingLanguage = language.hasPrefix("es") ? .es : .en
        return DrawingStandard(kind, language: kind == .iso ? lang : nil)
    }
}

/// Имена файлов — понятные и на языке приложения: мастер видит, что внутри и для кого.
enum DrawingFileName {
    /// «Дом в соснах — электрику»: объект и для кого набор.
    static func base(object: String, audience: DrawingAudience) -> String {
        let suffix = audience.fileSuffix
        return clean(object) + (suffix.isEmpty ? "" : " — " + clean(ScreenText.tr(suffix)))
    }

    /// «Чертежи — Дом в соснах — электрику».
    static func set(object: String, audience: DrawingAudience) -> String {
        ScreenText.tr("Чертежи") + " — " + base(object: object, audience: audience)
    }

    /// Один лист: «План розеток, 1 этаж — Дом в соснах».
    static func sheet(_ entry: DrawingSheetEntry, object: String) -> String { clean(entry.title) + " — " + clean(object) }

    /// Модель для программ: «Модель — Дом в соснах».
    static func model(object: String) -> String { ScreenText.tr("Модель") + " — " + clean(object) }

    /// «Дом 5/2», «ул. Ленина 3:1» — без символов, которые ломают имя файла.
    static func clean(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.newlines)
        let clean = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? ScreenText.tr("объект") : String(clean.prefix(80))
    }
}
