import Foundation
import PDFKit

// MARK: - Файлы чертежей: данные штампа из профиля, листы набора, PDF / DXF / IFC
// Вызывается и экраном просмотра, и «Отправить»; работает вне главного потока. Настройки листов и имена файлов —
// `DrawingSettings.swift` (проверяются тестами).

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

    struct Files {
        var pdf: URL
        var dxf: URL?
        var ifc: URL?
        var sheets: Int
        /// Список листов этого PDF: названия, страницы, с какого открыть (`DrawingIndex`).
        var index = DrawingIndex([], levels: 1)
        /// Линейка по листу и квартира над листом — для экрана; в файл не идут.
        var live = DrawingLive([], floors: [])
        /// Отпечатки листов: по ним видно, что поменялось после отправки мастерам.
        var prints: [DrawingPrinted] = []
    }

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

    /// Те же листы по разделам: закрыли экран — после текущего раздела сборка останавливается, а не идёт до конца.
    static func build(project: DrawingProject, std: DrawingStandard, audience: DrawingAudience = .full, sections: Set<String>? = nil,
                      hidden: Set<DLayer> = []) throws -> [DSheet] {
        useAppCatalog()
        // Инженерные сети считаются один раз на все разделы.
        let ready = project.withEngineering(std)
        var out: [DSheet] = []
        for section in DrawingSection.allCases.map(\.rawValue) where sections?.contains(section) ?? true {
            try Task.checkCancellation()
            out += sheets(project: ready, std: std, audience: audience, sections: [section], hidden: hidden)
        }
        try Task.checkCancellation()
        return out
    }

    /// Имя объекта в файле — из штампа, а без него — имя проекта.
    private static func object(_ project: DrawingProject) -> String { project.info.object.isEmpty ? project.name : project.info.object }

    /// PDF из готовых листов: «Чертежи — Дом в соснах — электрику.pdf»; `suffix` — для промежуточного файла (первый лист).
    /// Листов нет — ошибка со словами, что сделать (`DrawingEmptySet`), а не пустой файл.
    static func pdf(_ sheets: [DSheet], project: DrawingProject, std: DrawingStandard, audience: DrawingAudience = .full, suffix: String = "") throws -> URL {
        guard !sheets.isEmpty else { throw DrawingEmptySet(audience: audience) }
        let url = ExportFiles.url(DrawingFileName.set(object: object(project), audience: audience) + suffix + ".pdf")
        var writer = DrawingPDFWriter(standard: std)
        writer.title = object(project)
        writer.author = project.info.organization.isEmpty ? project.info.author : project.info.organization
        try writer.data(sheets).write(to: url, options: .atomic)
        return url
    }

    /// Отпечатки готовых листов — в том же порядке, что `DrawingIndex`.
    static func prints(_ sheets: [DSheet], levels: Int) -> [DrawingPrinted] {
        zip(DrawingIndex(sheets, levels: levels).entries, sheets).map { DrawingPrinted(entry: $0, print: DrawingPrint.of($1)) }
    }

    /// Листы одному мастеру: весь его набор или (`only`) поменявшиеся — номера листов как в полном наборе этого мастера.
    /// `had` — листы, что у него уже есть: на новых напишем, какой прежний лист они заменяют.
    static func handout(_ project: DrawingProject, std: DrawingStandard, audience: DrawingAudience, only: Set<String>?, had: DrawingHandout.Sent? = nil) throws -> URL {
        let sheets = try build(project: project, std: std, audience: audience)
        guard let only else { return try pdf(sheets, project: project, std: std, audience: audience) }
        let entries = DrawingIndex(sheets, levels: project.levels.count).entries
        let fresh = zip(entries, sheets).filter { only.contains($0.0.id) }.map { entry, sheet in
            guard let had, had.sheets[entry.id] != nil else { return sheet }
            return DrawingHandout.replacing(sheet, since: had.date)
        }
        return try pdf(fresh, project: project, std: std, audience: audience, suffix: " — " + "новые листы".tr)
    }

    /// «Отправить этот лист»: одна страница готового комплекта отдельным файлом — «План розеток, 1 этаж — Дом в соснах.pdf».
    static func sheet(_ entry: DrawingSheetEntry, of pdf: URL, object: String) throws -> URL {
        guard let whole = PDFDocument(url: pdf), let page = whole.page(at: entry.page) else { throw CocoaError(.fileReadCorruptFile) }
        let single = PDFDocument()
        single.insert(page, at: 0)
        let url = ExportFiles.url(DrawingFileName.sheet(entry, object: object) + ".pdf")
        // Страница рисуется из своего документа: он нужен, пока файл не записан.
        guard withExtendedLifetime(whole, { single.write(to: url) }) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }

    /// Бесплатная модель для архитектора: «Модель — Дом в соснах.ifc» — без сборки листов.
    static func ifc(project: DrawingProject) throws -> URL {
        let url = ExportFiles.url(DrawingFileName.model(object: object(project)) + ".ifc")
        try DrawingIFCWriter(project: project).data().write(to: url, options: .atomic)
        return url
    }

    /// Файлы набора: PDF (всегда), DXF и IFC — по запросу. Имена — понятные: «Чертежи — Дом в соснах — электрику.pdf».
    static func write(project: DrawingProject, std: DrawingStandard, audience: DrawingAudience = .full, sections: Set<String>? = nil,
                      hidden: Set<DLayer> = [], dxf: Bool = false, ifc: Bool = false) throws -> Files {
        let sheets = try build(project: project, std: std, audience: audience, sections: sections, hidden: hidden)
        let pdfURL = try Self.pdf(sheets, project: project, std: std, audience: audience)
        var files = Files(pdf: pdfURL, dxf: nil, ifc: nil, sheets: sheets.count, index: DrawingIndex(sheets, levels: project.levels.count))
        if dxf {
            try Task.checkCancellation()
            let url = ExportFiles.url(DrawingFileName.set(object: object(project), audience: audience) + ".dxf")
            try DrawingDXFWriter(standard: std).data(sheets).write(to: url, options: .atomic)
            files.dxf = url
        }
        if ifc {
            files.ifc = try Self.ifc(project: project)
        }
        return files
    }
}
