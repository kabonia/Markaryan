import Foundation

// MARK: - Список листов: у каждого — понятное имя, и нужный находится по названию
// В комплекте дома больше пятидесяти листов. На листах — надписи по стандарту («План розеточной сети 1 этажа», «POWER
// PLAN»), на экране — обычные слова на языке приложения: «План розеток, 1 этаж · 5 из 56». Ещё здесь — с какого листа
// открыть, как вернуться к тому же листу после пересборки и на какой бумаге печатать.
// Чистая логика, проверяется тестами на Linux (Tests/Drawings).

/// Лист в списке.
struct DrawingSheetEntry: Identifiable, Hashable {
    /// Номер страницы в PDF, с нуля.
    let page: Int
    let section: DrawingSection
    /// Ключ вида листа (`DSheet.kind`).
    let kind: String
    /// Этаж (0 — первый); nil — лист не про один этаж или этаж всего один.
    let level: Int?
    /// Помещение, разрез, сторона фасада, система труб (`DSheet.place`).
    let place: String
    /// Одинаковые листы подряд (спецификация на два листа): какой по счёту, с единицы.
    let part: Int
    /// Формат бумаги: «A3».
    let paper: String

    /// Устойчивый ключ: тот же лист после пересборки комплекта.
    var id: String { [section.rawValue, kind, level.map(String.init) ?? "", place, String(part)].joined(separator: "|") }

    /// «План розеток, 1 этаж» — уже переведено.
    var title: String {
        var parts = [ScreenText.tr(base)]
        switch kind {
        case "section": parts = [ScreenText.fill("Разрез %@", place)]
        case "facade": parts = [ScreenText.sentence(ScreenText.list(place.map { ScreenText.tr(Self.facade($0)) }))]
        case "vk-axon": parts = [ScreenText.tr(place == "sewer" ? "Схема труб канализации" : "Схема труб воды")]
        default:
            if !place.isEmpty { parts.append(ScreenText.tr(place)) }
        }
        if let level { parts.append(ScreenText.fill("%@ этаж", String(level + 1))) }
        let name = parts.dropFirst().reduce(parts[0]) { ScreenText.fill("%@, %@", $0, $1) }
        return part > 1 ? name + " (\(part))" : name
    }

    /// Вид листа обычными словами (ключ каталога строк).
    var base: String {
        switch kind {
        case "general": return "Общие данные"
        case "survey": return "Обмерный план"
        case "mount": return "План перегородок"
        case "plan": return "План с размерами"
        case "section": return "Разрез"
        case "facade": return "Фасад"
        case "roof": return "План крыши"
        case "furniture": return "План мебели"
        case "floor": return "План полов"
        case "ceiling": return "План потолков"
        case "tile": return "Раскладка плитки"
        case "elevation", "kitchen": return "Развёртки стен"
        case "finish": return "Список отделки"
        case "openings": return "Окна и двери"
        case "eom-general": return "Электрика: общие данные"
        case "eom-norms": return "Электрика: нормы и проверка"
        case "eom-power": return "План розеток"
        case "eom-light": return "План света"
        case "eom-low": return "План интернета и ТВ"
        case "eom-scheme": return "Схема щитка"
        case "eom-spec": return "Электрика: что купить"
        case "vk-general": return "Вода и канализация: общие данные"
        case "vk-norms": return "Вода и канализация: нормы и проверка"
        case "vk-plan": return "План воды и канализации"
        case "vk-axon": return "Схема труб"
        case "vk-spec": return "Вода и канализация: что купить"
        case "ov-general": return "Отопление и вентиляция: общие данные"
        case "ov-norms": return "Отопление и вентиляция: нормы и проверка"
        case "ov-plan": return "План отопления и вентиляции"
        case "ov-spec": return "Отопление и вентиляция: что купить"
        default: return "Лист"
        }
    }

    /// Сторона дома: главный фасад — южный (внизу плана), остальные — если стоять к нему лицом.
    private static func facade(_ side: Character) -> String {
        switch side {
        case "S": return "главный фасад"
        case "N": return "задний фасад"
        case "E": return "фасад справа"
        default: return "фасад слева"
        }
    }
}

struct DrawingIndex: Equatable {
    let entries: [DrawingSheetEntry]

    /// `levels` — сколько этажей в проекте: у одноэтажного этаж в названии не пишем.
    init(_ sheets: [DSheet], levels: Int) {
        var seen: [String: Int] = [:]
        entries = sheets.enumerated().map { page, sheet in
            let level = levels > 1 ? sheet.level : nil
            let key = [sheet.section, sheet.kind, level.map(String.init) ?? "", sheet.place].joined(separator: "|")
            seen[key, default: 0] += 1
            return DrawingSheetEntry(page: page, section: DrawingSection(rawValue: sheet.section) ?? .architecture, kind: sheet.kind, level: level,
                                     place: sheet.place, part: seen[key] ?? 1, paper: sheet.paper.name)
        }
    }

    var isEmpty: Bool { entries.isEmpty }
    func entry(_ page: Int) -> DrawingSheetEntry? { entries.indices.contains(page) ? entries[page] : nil }

    /// Список с заголовками разделов: «Планы и отделка», «Электрика»…
    var groups: [(section: DrawingSection, entries: [DrawingSheetEntry])] {
        DrawingSection.allCases.compactMap { section in
            let list = entries.filter { $0.section == section }
            return list.isEmpty ? nil : (section, list)
        }
    }

    /// «План розеток, 1 этаж · 5 из 56» — над листом. Уже переведено.
    func header(_ page: Int) -> String {
        guard let entry = entry(page) else { return "" }
        return entry.title + " · " + ScreenText.fill("%@ из %@", String(page + 1), String(entries.count))
    }

    // MARK: С какого листа открыть

    /// Первым — то, за чем пришли: план с размерами, электрику — план розеток; таблица «Общие данные» — не первая.
    func start(for audience: DrawingAudience) -> Int {
        let wanted: [String]
        switch audience {
        case .full, .client, .foreman, .permit, .cad: wanted = ["plan", "survey", "eom-power", "vk-plan", "ov-plan"]
        case .electrician: wanted = ["eom-power", "eom-light"]
        case .plumber: wanted = ["vk-plan", "vk-axon"]
        case .hvac: wanted = ["ov-plan"]
        case .tiler: wanted = ["tile", "floor", "elevation"]
        case .furniture: wanted = ["kitchen", "furniture", "plan"]
        }
        for kind in wanted {
            if let found = entries.first(where: { $0.kind == kind }) { return found.page }
        }
        return entries.first { !$0.kind.hasSuffix("general") && !$0.kind.hasSuffix("norms") }?.page ?? 0
    }

    /// Комплект пересобрали (скрыли размеры, сменили набор): тот же лист; нет его — такой же на другом этаже, потом тот
    /// же раздел, потом — с начала.
    func page(like old: DrawingSheetEntry?, for audience: DrawingAudience) -> Int {
        guard let old else { return start(for: audience) }
        if let same = entries.first(where: { $0.id == old.id }) { return same.page }
        let kin = entries.filter { $0.kind == old.kind }
        if let near = kin.first(where: { $0.place == old.place }) ?? kin.first(where: { $0.level == old.level }) ?? kin.first { return near.page }
        if let section = entries.first(where: { $0.section == old.section && !$0.kind.hasSuffix("general") && !$0.kind.hasSuffix("norms") }) { return section.page }
        return start(for: audience)
    }

    // MARK: Бумага

    /// Форматы листов, сначала частые: «A3», «A2».
    var papers: [String] {
        var counts: [String: Int] = [:]
        for entry in entries { counts[entry.paper, default: 0] += 1 }
        return counts.keys.sorted { (counts[$0] ?? 0, $1) > (counts[$1] ?? 0, $0) }
    }

    /// Подпись у «Печати»: на домашнем принтере масштаб собьётся, и мерить по такой распечатке нельзя. Уже переведено.
    var printNote: String {
        // Домашняя бумага: у листов США — Letter, у остальных — A4.
        let home = papers.contains { $0.hasPrefix("ANSI") || $0.hasPrefix("ARCH") } ? "Letter" : "A4"
        guard papers.contains(where: { $0 != home }) else { return "" }
        return ScreenText.fill("Листы %1$@ — печатайте на %1$@: на %2$@ размеры не совпадут", ScreenText.list(papers), home)
    }
}
