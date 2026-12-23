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

/// Слои, которые можно выключить на всех листах (как слои в CAD). `title` — ключ каталога строк.
enum DrawingLayerGroup: String, CaseIterable, Identifiable {
    case dimensions, axes, furniture, marks, hatch
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dimensions: return "Размеры"
        case .axes: return "Оси"
        case .furniture: return "Мебель"
        case .marks: return "Марки и номера"
        case .hatch: return "Штриховка"
        }
    }
    var layers: Set<DLayer> {
        switch self {
        case .dimensions: return [.dimension]
        case .axes: return [.axis, .axisBubble]
        case .furniture: return [.furniture, .kitchen, .equipment]
        case .marks: return [.mark, .roomTag]
        case .hatch: return [.wallHatch, .floorFinish, .groundHatch]
        }
    }
}

/// «Настроить листы»: оформление, разделы и что скрыть — всё, от чего меняется сам комплект.
struct DrawingSheetOptions: Equatable {
    var settings = DrawingExportSettings()
    /// Разделы, которые оставили; nil — все, какие есть в наборе.
    var sections: Set<String>? = nil
    var hidden: Set<DrawingLayerGroup> = []

    var hiddenLayers: Set<DLayer> { hidden.reduce(into: Set<DLayer>()) { $0.formUnion($1.layers) } }

    /// Разделы этого набора. Оставили только сети, а выбрали плиточника — его листы, а не пустой комплект.
    func chosen(_ audience: DrawingAudience) -> Set<DrawingSection> {
        let own = audience.sections
        let kept = own.filter { sections?.contains($0.rawValue) ?? true }
        return kept.isEmpty ? own : kept
    }

    /// В каком порядке собирать: первым — раздел открытого листа, чтобы он сразу был на экране.
    func order(_ audience: DrawingAudience, first: DrawingSection?) -> [String] {
        let chosen = chosen(audience)
        let list = DrawingSection.allCases.filter(chosen.contains)
        guard let first, chosen.contains(first) else { return list.map(\.rawValue) }
        return ([first] + list.filter { $0 != first }).map(\.rawValue)
    }

    /// Раздел вкл./выкл.; последний не выключается (пустой комплект никому не нужен) — тогда false.
    mutating func toggle(_ section: DrawingSection, in audience: DrawingAudience) -> Bool {
        var chosen = chosen(audience)
        if chosen.contains(section) {
            guard chosen.count > 1 else { return false }
            chosen.remove(section)
        } else {
            chosen.insert(section)
        }
        sections = chosen == audience.sections ? nil : Set(chosen.map(\.rawValue))
        return true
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
