import Foundation

// MARK: - Выгрузка чертежей: настройки (стандарт, стадия, набор), данные штампа из профиля, файлы PDF / DXF / IFC
// Только Foundation — вызывается и экраном просмотра, и прежними кнопками «Чертежи» / «DXF», работает вне главного потока.

struct DrawingExportSettings: Codable, Equatable {
    /// nil — по стране и языку устройства.
    var standard: DrawingStandardKind? = nil
    /// Стадия для штампа: «П», «Р» (РФ) — пусто, пока не выбрана.
    var stage = "Р"
    /// Шифр (обозначение) объекта для графы 1; пусто — только марка раздела.
    var code = ""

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

enum DrawingExport {
    /// Данные штампа: объект и адрес, организация и исполнитель из профиля КП — только заполненное.
    static func info(object: String, address: String, settings: DrawingExportSettings = .load(), defaults: UserDefaults = .standard, now: Date = Date()) -> DTitleInfo {
        var info = DTitleInfo()
        info.object = object
        info.address = address
        info.code = settings.code
        info.stage = settings.stage
        if let data = defaults.data(forKey: "proposal.profile.v1"), let profile = try? JSONDecoder().decode(ProposalProfile.self, from: data) {
            info.organization = profile.company
            info.author = profile.signerName
        }
        let c = Calendar(identifier: .gregorian).dateComponents([.month, .year], from: now)
        info.date = String(format: "%02d.%02d", c.month ?? 1, (c.year ?? 2000) % 100)
        return info
    }

    struct Files { var pdf: URL; var dxf: URL?; var ifc: URL?; var sheets: Int }

    /// Инженерные сети для листов — тот же расчёт, что на экране «Инженерные сети»: все комнаты объекта, ручные правки
    /// (перенесённые точки, место щита) и настройки схемы этого объекта.
    @MainActor static func engineering(_ store: AppStore) -> DrawingEngineeringInput {
        let saved = EngineeringSettings.load(store.activeProjectID)
        return DrawingEngineeringInput(plans: store.floorPlans, kind: store.objectKind, options: saved.options, edits: saved.edits)
    }

    /// Надписи модели (группы щита, спецификация, нормы) на языке листа — из каталога строк приложения.
    static func useAppCatalog() { _ = catalog }
    private static let catalog: Void = {
        var found: [DrawingLanguage: Bundle] = [:]
        for (language, code) in [(DrawingLanguage.en, "en"), (.es, "es"), (.zh, "zh-Hans")] {
            if let path = Bundle.main.path(forResource: code, ofType: "lproj"), let bundle = Bundle(path: path) { found[language] = bundle }
        }
        let bundles = found
        DrawingCatalog.shared.use { key, language in
            guard let bundle = bundles[language] else { return nil }
            let missing = "\u{1}"
            let value = bundle.localizedString(forKey: key, value: missing, table: "Localizable")
            return value == missing ? nil : value
        }
    }()

    /// Листы набора (без записи файлов) — для просмотра по шагам: сначала первый лист, потом весь комплект.
    static func sheets(project: DrawingProject, std: DrawingStandard, audience: DrawingAudience = .full, sections: Set<String>? = nil,
                       hidden: Set<DLayer> = []) -> [DSheet] {
        useAppCatalog()
        var set = DrawingSet(std: std, project: project, audience: audience)
        set.sections = sections
        set.hidden = hidden
        return set.sheets()
    }

    /// «Дом в соснах» или «Дом в соснах — Электрику»: объект из штампа (иначе имя проекта) и адресат комплекта.
    static func baseName(_ project: DrawingProject, audience: DrawingAudience) -> String {
        let object = project.info.object.isEmpty ? project.name : project.info.object
        var base = fileName(object)
        if audience != .full { base += " — " + audience.title }
        return base
    }

    /// PDF из готовых листов: «Чертежи — Дом в соснах.pdf»; `suffix` — для промежуточного файла (первый лист).
    static func pdf(_ sheets: [DSheet], project: DrawingProject, std: DrawingStandard, audience: DrawingAudience = .full, suffix: String = "") throws -> URL {
        let base = baseName(project, audience: audience)
        let url = ExportFiles.url("Чертежи — \(base)\(suffix).pdf")
        var writer = DrawingPDFWriter(standard: std)
        writer.title = project.info.object.isEmpty ? project.name : project.info.object
        writer.author = project.info.organization.isEmpty ? project.info.author : project.info.organization
        try writer.data(sheets).write(to: url, options: .atomic)
        return url
    }

    /// Файлы набора: PDF (всегда), DXF и IFC — по запросу. Имена — понятные: «Чертежи — Дом в соснах — Электрику.pdf».
    static func write(project: DrawingProject, std: DrawingStandard, audience: DrawingAudience = .full, sections: Set<String>? = nil,
                      hidden: Set<DLayer> = [], dxf: Bool = false, ifc: Bool = false) throws -> Files {
        let sheets = Self.sheets(project: project, std: std, audience: audience, sections: sections, hidden: hidden)
        let base = baseName(project, audience: audience)
        let pdfURL = try Self.pdf(sheets, project: project, std: std, audience: audience)
        var files = Files(pdf: pdfURL, dxf: nil, ifc: nil, sheets: sheets.count)
        if dxf {
            let url = ExportFiles.url("Чертежи — \(base).dxf")
            try DrawingDXFWriter(standard: std).data(sheets).write(to: url, options: .atomic)
            files.dxf = url
        }
        if ifc {
            let url = ExportFiles.url("Модель — \(base).ifc")
            try DrawingIFCWriter(project: project).data().write(to: url, options: .atomic)
            files.ifc = url
        }
        return files
    }

    /// «Дом 5/2», «ул. Ленина 3:1» — без символов, которые ломают имя файла.
    static func fileName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|")
        let clean = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "объект" : String(clean.prefix(80))
    }
}
