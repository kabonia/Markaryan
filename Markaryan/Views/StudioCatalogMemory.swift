import SwiftUI

// MARK: - Каталог студии: «Недавние» и «Избранное» (одни на все проекты, переживают перезапуск)

/// Что человек ставил из каталога и что отметил звёздочкой. Ключ предмета — имя записи `FurnitureCatalog`
/// (у каталога нет другого id). Хранится в UserDefaults: «studio.catalog.recents», «studio.catalog.favourites».
@MainActor final class StudioCatalogMemory: ObservableObject {
    static let shared = StudioCatalogMemory()

    /// Сколько недавних помнить.
    static let recentLimit = 12

    /// Имена недавних, свежие первыми.
    @Published private(set) var recents: [String] { didSet { UserDefaults.standard.set(recents, forKey: Self.recentsKey) } }
    /// Имена избранных, новые первыми.
    @Published private(set) var favourites: [String] { didSet { UserDefaults.standard.set(favourites, forKey: Self.favouritesKey) } }

    private static let recentsKey = "studio.catalog.recents"
    private static let favouritesKey = "studio.catalog.favourites"

    private init() {
        let defaults = UserDefaults.standard
        recents = defaults.stringArray(forKey: Self.recentsKey) ?? []
        favourites = defaults.stringArray(forKey: Self.favouritesKey) ?? []
    }

    /// Предмет поставили: он первый в «Недавних».
    func noteUsed(_ name: String) {
        guard !name.isEmpty else { return }
        var list = recents.filter { $0 != name }
        list.insert(name, at: 0)
        if list.count > Self.recentLimit { list = Array(list.prefix(Self.recentLimit)) }
        if list != recents { recents = list }
    }

    func isFavourite(_ name: String) -> Bool { favourites.contains(name) }

    /// Звёздочка: добавить или убрать. Возвращает, стал ли предмет избранным.
    @discardableResult func toggleFavourite(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        if favourites.contains(name) {
            favourites.removeAll { $0 == name }
            return false
        }
        favourites.insert(name, at: 0)
        return true
    }

    func clearRecents() { if !recents.isEmpty { recents = [] } }

    /// Недавние записи каталога (имена, которых больше нет в каталоге, пропускаются).
    var recentEntries: [FurnitureCatalog.Entry] { recents.compactMap { Self.entry($0) } }

    /// Избранные записи каталога.
    var favouriteEntries: [FurnitureCatalog.Entry] { favourites.compactMap { Self.entry($0) } }

    /// Запись каталога по имени.
    nonisolated static func entry(_ name: String) -> FurnitureCatalog.Entry? { FurnitureCatalog.all.first { $0.name == name } }
}
