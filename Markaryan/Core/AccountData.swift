import Foundation
import Security
import UserNotifications

// MARK: - Данные этой установки: сколько занимают, архив, удаление

/// Выгрузить всё одним архивом (zip) и удалить данные приложения. Входа по логину нет — «аккаунт» это данные этой установки:
/// объекты, фото, сметы, ID установки с кредитами. Удаление стирает их при следующем запуске, до чтения данных.
enum AccountData {
    static let wipeKey = "account.wipePending"

    /// Папки с данными приложения.
    static var folders: [URL] {
        let fm = FileManager.default
        return [fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
                fm.urls(for: .documentDirectory, in: .userDomainMask).first].compactMap { $0 }
    }

    /// Сколько места занимают данные, байт.
    static func size() -> Int64 {
        var total: Int64 = 0
        for folder in folders {
            guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { continue }
            for case let url as URL in items {
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }

    /// Архив: копия каждого объекта (её приложение открывает обратно), фото, видео, рендеры, прогулки и сметы в PDF обычными
    /// файлами → zip средствами системы (NSFileCoordinator .forUploading). Что‑то не скопировалось — остальное всё равно в архиве, а `warning`
    /// говорит, чего в нём нет.
    @MainActor static func archive(_ store: AppStore) async throws -> (url: URL, warning: String?) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Export-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent(Brand.name.replacingOccurrences(of: " ", with: "-") + "-" + Date().formatted(.iso8601.year().month().day()), isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        var copies: [AccountArchive.Item] = [], lost: [String] = []
        for object in store.projectWorkspaces {
            guard let copy = try? await store.exportBackup(object.id) else { lost.append(object.displayName); continue }
            copies.append(AccountArchive.Item(source: copy.url, folder: .objects, title: object.displayName))
        }
        let lostObjects = lost
        let files = copies + photos(store) + media()
        let estimates = DocEstimateCenter.shared.saved.compactMap { saved in
            DocEstimateCenter.shared.result(saved.id).map { (title: saved.title, date: saved.date, result: $0) }
        }
        let readme = AccountArchive.readme(app: Brand.name, objects: copies.count)
        return try await Task.detached(priority: .userInitiated) {
            var lostFiles = 0
            // Сметы — теми же PDF, что уходят из «Отправить». Имя такого файла — по названию сметы, у двух одинаковых оно общее:
            // каждый сразу переносим к себе.
            let papers = root.appendingPathComponent("papers", isDirectory: true)
            try fm.createDirectory(at: papers, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: papers) }
            let items = files + estimates.compactMap { estimate -> AccountArchive.Item? in
                let own = papers.appendingPathComponent(UUID().uuidString + ".pdf")
                guard let made = DocEstimateExport.pdf(estimate.result), (try? fm.moveItem(at: made, to: own)) != nil else { lostFiles += 1; return nil }
                return AccountArchive.Item(source: own, folder: .estimates, title: estimate.title, date: estimate.date)
            }
            func copy(_ source: URL, to target: URL) {
                // Файла уже нет (запись о фото пережила само фото) — терять нечего.
                guard fm.fileExists(atPath: source.path) else { return }
                do {
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.copyItem(at: source, to: target)
                } catch { lostFiles += 1 }
            }
            for (source, path) in AccountArchive.layout(items) { copy(source, to: folder.appendingPathComponent(path)) }
            // Всё, чему своей папки нет: 3D‑модели, панорамы, расчёты.
            let rest = folder.appendingPathComponent(AccountArchive.Folder.rest.rawValue.tr, isDirectory: true)
            for source in folders.flatMap({ (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }) where !shelved.contains(source.lastPathComponent) {
                copy(source, to: rest.appendingPathComponent(source.lastPathComponent))
            }
            try Data(readme.utf8).write(to: folder.appendingPathComponent("Прочтите".tr + ".txt"))
            return (try zip(folder, into: root), AccountArchive.warning(objects: lostObjects, files: lostFiles))
        }.value
    }

    /// Папки, файлы которых уже разложены по полкам архива.
    private static let shelved: Set<String> = ["MyFiles", "MarkaryanProjectPhotos"]

    /// Фото всех объектов — с подписями и датами.
    @MainActor private static func photos(_ store: AppStore) -> [AccountArchive.Item] {
        store.projectWorkspaces.flatMap { object in
            (object.projectPhotos).compactMap { photo -> AccountArchive.Item? in
                guard let url = UserDataPaths.paths(.projectPhoto, key: photo.filename).first else { return nil }
                return AccountArchive.Item(source: url, folder: .photos, object: object.displayName, title: photo.caption.isEmpty ? "Фото".tr : photo.caption, date: photo.createdAt)
            }
        }
    }

    /// «Мои файлы»: рендеры, видео, кадры прогулок, снимки 3D.
    private static func media() -> [AccountArchive.Item] {
        MyFiles.items().map { file in
            let folder: AccountArchive.Folder
            switch file.section {
            case .renders, .photos: folder = .renders
            case .walks: folder = .walks
            case .videos: folder = .videos
            }
            return AccountArchive.Item(source: file.url, folder: folder, title: file.section.title, date: file.date)
        }
    }

    private static func zip(_ folder: URL, into root: URL) throws -> URL {
        var result: Result<URL, Error> = .failure(CocoaError(.fileWriteUnknown))
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &failure) { zipped in
            let target = root.appendingPathComponent(folder.lastPathComponent + ".zip")
            result = Result { try FileManager.default.copyItem(at: zipped, to: target); return target }
        }
        if let failure { throw failure }
        return try result.get()
    }

    /// Стереть всё при следующем запуске (из `MarkaryanApp.init`, до чтения данных).
    static func scheduleWipe() { UserDefaults.standard.set(true, forKey: wipeKey) }

    /// Вызывается до создания AppStore: папки, настройки, связка ключей приложения.
    static func wipeIfPending() {
        guard UserDefaults.standard.bool(forKey: wipeKey) else { return }
        let fm = FileManager.default
        // И временная папка: там остаются выгрузки «Выгрузить всё», PDF и снимки.
        for folder in folders + [fm.urls(for: .cachesDirectory, in: .userDomainMask).first, fm.temporaryDirectory].compactMap({ $0 }) {
            for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: item) }
        }
        for kind in [kSecClassGenericPassword, kSecClassInternetPassword, kSecClassKey] {
            SecItemDelete([kSecClass as String: kind] as CFDictionary)
        }
        if let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }
}
