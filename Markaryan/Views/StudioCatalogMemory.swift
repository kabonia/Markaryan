import SwiftUI

// MARK: - Каталог студии: «Недавние», «Избранное», последняя категория и запросы (одни на все проекты)

/// Что можно поставить из каталога: запись мебели, шаблон окна или двери, своя 3D‑модель.
enum StudioCatalogPick: Identifiable {
    case entry(FurnitureCatalog.Entry)
    case opening(StudioCatalogPanel.OpeningTile)
    case model(ImportedModels.Meta)

    /// Ключ в памяти: имя записи каталога (как раньше), «opening:<название шаблона>», «model:<ключ модели>».
    var key: String {
        switch self {
        case .entry(let entry): return entry.name
        case .opening(let tile): return StudioCatalogMemory.openingPrefix + tile.title
        case .model(let meta): return StudioCatalogMemory.modelPrefix + meta.key
        }
    }

    var id: String { key }

    /// Название для экрана — русский ключ (`.tr`) или имя своей модели (`.tr` вернёт его как есть).
    var title: String {
        switch self {
        case .entry(let entry): return entry.name
        case .opening(let tile): return tile.title
        case .model(let meta): return meta.name
        }
    }
}

/// Что человек ставил из каталога и что отметил звёздочкой, последняя категория «Мебели» и последние запросы.
/// Ключ предмета — имя записи `FurnitureCatalog` (у каталога нет другого id), у проёмов и своих моделей — с приставкой.
/// Хранится в UserDefaults: «studio.catalog.recents», «…favourites», «…queries», «…category», «…hintAdds».
/// Вкладки листа пересоздаются после каждого «добавить»: их запрос и последняя плитка живут здесь до конца запуска.
@MainActor final class StudioCatalogMemory: ObservableObject {
    static let shared = StudioCatalogMemory()

    /// Сколько недавних помнить.
    static let recentLimit = 12
    /// Сколько последних запросов помнить.
    static let queryLimit = 5
    nonisolated static let openingPrefix = "opening:"
    nonisolated static let modelPrefix = "model:"

    /// Ключи недавних, свежие первыми.
    @Published private(set) var recents: [String] { didSet { store(recents, Self.recentsKey) } }
    /// Ключи избранных, новые первыми.
    @Published private(set) var favourites: [String] { didSet { store(favourites, Self.favouritesKey) } }
    /// Последние запросы поиска, свежие первыми.
    @Published private(set) var queries: [String] { didSet { store(queries, Self.queriesKey) } }
    /// Сколько раз ставили из каталога: зелёная подсказка «Коснитесь — …» видна до первой постановки.
    @Published private(set) var hintAdds: Int { didSet { if !demo { UserDefaults.standard.set(hintAdds, forKey: Self.hintKey) } } }
    /// Запрос со стороны (голос «найди …»): вкладка «Мебель» кладёт его в поле поиска и очищает.
    @Published var pendingQuery: String?
    /// Свои 3D‑модели (читаются с диска при открытии вкладки).
    @Published private(set) var library: [ImportedModels.Meta] = []

    /// Последняя категория «Мебели»: вкладка открывается на ней (nil — «Мебель»).
    var category: StudioCatalogCategory? {
        didSet { if !demo, category != oldValue { UserDefaults.standard.set(category?.rawValue, forKey: Self.categoryKey) } }
    }

    // В пределах запуска.
    /// Запрос во вкладке «Мебель».
    var query = ""
    /// Запрос во вкладке «Поиск».
    var searchQuery = ""
    /// Плитка сетки, которую коснулись последней: вкладка снова открывается рядом с ней.
    var lastGridEntry: String?
    /// Последняя открытая вкладка листа (оболочка поднимает лист на ней).
    var lastTab: StudioSheetTab?

    /// Снимки экрана: показ без записи в UserDefaults.
    private var demo = false

    private static let recentsKey = "studio.catalog.recents"
    private static let favouritesKey = "studio.catalog.favourites"
    private static let queriesKey = "studio.catalog.queries"
    private static let categoryKey = "studio.catalog.category"
    private static let hintKey = "studio.catalog.hintAdds"

    private init() {
        let defaults = UserDefaults.standard
        var recents = defaults.stringArray(forKey: Self.recentsKey) ?? []
        var favourites = defaults.stringArray(forKey: Self.favouritesKey) ?? []
        var queries = defaults.stringArray(forKey: Self.queriesKey) ?? []
        var hintAdds = defaults.integer(forKey: Self.hintKey)
        var category = defaults.string(forKey: Self.categoryKey).flatMap(StudioCatalogCategory.init(rawValue:))
        #if DEBUG
        // Снимки экрана студии: каталог как на макете — недавние, два избранных и подсказка; память не трогаем.
        if let route = ScreenshotRoute.current, route.hasPrefix("studio") {
            demo = true
            recents = Self.demoRecents
            favourites = Self.demoFavourites
            queries = []
            hintAdds = 0
            category = nil
        }
        #endif
        self.recents = recents
        self.favourites = favourites
        self.queries = queries
        self.hintAdds = hintAdds
        self.category = category
    }

    #if DEBUG
    /// Настоящие записи каталога (как на макете: диван, стол, торшер, кресло; кровать и шкаф‑купе в избранном).
    private static var demoRecents: [String] {
        ["Диван", "Обеденный стол", "Торшер", "Кресло"].filter { entry($0) != nil }
    }
    private static var demoFavourites: [String] {
        let names = ["Кровать 160×200"] + FurnitureCatalog.all.filter { $0.kind == "storage" && $0.name.hasSuffix("купе") }.map(\.name)
        return names.filter { entry($0) != nil }
    }
    #endif

    private func store(_ list: [String], _ key: String) {
        guard !demo else { return }
        UserDefaults.standard.set(list, forKey: key)
    }

    // MARK: Недавние

    /// Поставили (из каталога, голосом, перетаскиванием): ключ первым в «Недавних».
    func noteUsed(_ key: String) {
        guard !key.isEmpty else { return }
        var list = recents.filter { $0 != key }
        list.insert(key, at: 0)
        if list.count > Self.recentLimit { list = Array(list.prefix(Self.recentLimit)) }
        if list != recents { recents = list }
    }

    func noteUsed(_ pick: StudioCatalogPick) { noteUsed(pick.key) }

    func removeRecent(_ key: String) {
        if recents.contains(key) { recents.removeAll { $0 == key } }
    }

    func clearRecents() { if !recents.isEmpty { recents = [] } }

    // MARK: Избранное

    func isFavourite(_ key: String) -> Bool { favourites.contains(key) }

    /// Звёздочка: добавить или убрать. Возвращает, стал ли предмет избранным.
    @discardableResult func toggleFavourite(_ key: String) -> Bool {
        guard !key.isEmpty else { return false }
        if favourites.contains(key) {
            favourites.removeAll { $0 == key }
            return false
        }
        favourites.insert(key, at: 0)
        return true
    }

    // MARK: Подсказка и запросы

    /// Поставили из каталога касанием или перетаскиванием: подсказка больше не нужна.
    func noteAdded() { if hintAdds < 1_000 { hintAdds += 1 } }
    func forgetHint() { hintAdds = 0 }

    /// Зелёная карточка «Коснитесь — предмет встанет в центр комнаты…» — пока ничего не ставили.
    var showsHint: Bool { hintAdds < 1 }

    /// Запрос, по которому что‑то поставили или нажали «Найти»: первым в «Вы искали».
    func noteQuery(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return }
        var list = queries.filter { $0.lowercased() != clean.lowercased() }
        list.insert(clean, at: 0)
        if list.count > Self.queryLimit { list = Array(list.prefix(Self.queryLimit)) }
        if list != queries { queries = list }
    }

    func clearQueries() { if !queries.isEmpty { queries = [] } }

    /// Голос или оболочка просят показать запрос в каталоге.
    func takePendingQuery() -> String? {
        guard let text = pendingQuery else { return nil }
        pendingQuery = nil
        return text
    }

    // MARK: Свои модели

    /// Перечитать библиотеку своих моделей (после импорта или удаления).
    func reloadLibrary() {
        let fresh = ImportedModels.all()
        if fresh != library { library = fresh }
    }

    // MARK: Ключ → что поставить

    /// Ключ из памяти → запись, шаблон проёма или своя модель; nil — такого больше нет.
    func pick(_ key: String) -> StudioCatalogPick? {
        if key.hasPrefix(Self.openingPrefix) {
            let title = String(key.dropFirst(Self.openingPrefix.count))
            return StudioCatalogPanel.openings.first { $0.title == title }.map { StudioCatalogPick.opening($0) }
        }
        if key.hasPrefix(Self.modelPrefix) {
            let model = String(key.dropFirst(Self.modelPrefix.count))
            return library.first { $0.key == model }.map { StudioCatalogPick.model($0) }
        }
        return Self.entry(key).map { StudioCatalogPick.entry($0) }
    }

    /// Недавние: записи каталога, проёмы и свои модели (чего больше нет — пропускается).
    var recentPicks: [StudioCatalogPick] { recents.compactMap { pick($0) } }

    /// Избранные: записи каталога, проёмы и свои модели.
    var favouritePicks: [StudioCatalogPick] { favourites.compactMap { pick($0) } }

    /// Недавние записи каталога (только мебель).
    var recentEntries: [FurnitureCatalog.Entry] { recents.compactMap { Self.entry($0) } }

    /// Избранные записи каталога (только мебель).
    var favouriteEntries: [FurnitureCatalog.Entry] { favourites.compactMap { Self.entry($0) } }

    /// Запись каталога по имени.
    nonisolated static func entry(_ name: String) -> FurnitureCatalog.Entry? { FurnitureCatalog.all.first { $0.name == name } }
}
