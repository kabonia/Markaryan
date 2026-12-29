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

    /// Архив: копия каждого объекта и свой прайс (их приложение открывает обратно), фото, видео, рендеры, прогулки и сметы в PDF обычными
    /// файлами → zip средствами системы (NSFileCoordinator .forUploading). Что‑то не скопировалось — остальное всё равно в архиве, а `warning`
    /// говорит, чего в нём нет. `progress` — доля готового; «Отменить» — отмена задачи, временное убираем за собой.
    @MainActor static func archive(_ store: AppStore, progress: (@MainActor @Sendable (Double) -> Void)? = nil) async throws -> (url: URL, warning: String?) {
        let fm = FileManager.default
        // Прежние архивы уже отправлены, а места занимают столько же, сколько сами данные.
        for old in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix("Export-") { try? fm.removeItem(at: old) }
        let root = fm.temporaryDirectory.appendingPathComponent("Export-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent(Brand.name.replacingOccurrences(of: " ", with: "-") + "-" + Date().formatted(.iso8601.year().month().day()), isDirectory: true)
        // Временные файлы — по одному имени на каждый: копия объекта и PDF сметы называются по своему названию, и у двух «Новых объектов»
        // вторая копия затёрла бы первую. Готовый файл сразу переносим к себе.
        let parts = root.appendingPathComponent("parts", isDirectory: true)
        for place in [folder, parts] { try fm.createDirectory(at: place, withIntermediateDirectories: true) }
        defer { for place in [folder, parts] { try? fm.removeItem(at: place) } }
        store.flush()
        var copies: [AccountArchive.Item] = [], acts: [AccountArchive.Item] = [], lost: [String] = [], cut: [String] = []
        for (index, object) in store.projectWorkspaces.enumerated() {
            try Task.checkCancellation()
            progress?(0.6 * Double(index) / Double(max(store.projectWorkspaces.count, 1)))
            guard let copy = try? await store.exportBackup(object.id), let own = take(copy.url, into: parts) else { lost.append(object.displayName); continue }
            copies.append(AccountArchive.Item(source: own, folder: .objects, title: object.displayName))
            if copy.skipped > 0 { cut.append(object.displayName) }
            // Акты приёмки — теми же PDF, что подписывают с мастером.
            for act in object.works?.acts ?? [] {
                guard let made = await AcceptanceActPDF.make(act: act, store: store, object: object), let own = take(made, into: parts) else { continue }
                acts.append(AccountArchive.Item(source: own, folder: .acts, object: object.displayName, title: act.room.isEmpty ? "Весь объект".tr : act.room, date: act.date))
            }
        }
        let lostObjects = lost, partial = cut
        let files = copies + acts + photos(store) + media()
        let estimates = DocEstimateCenter.shared.saved.compactMap { saved in
            DocEstimateCenter.shared.result(saved.id).map { (title: saved.title, date: saved.date, result: $0) }
        }
        let prices = WorksPriceCSV.own()
        let readme = AccountArchive.readme(app: Brand.name, objects: copies.count, prices: prices != nil)
        let work = Task.detached(priority: .userInitiated) {
            var lostFiles = 0
            // Сметы — теми же PDF, что уходят из «Отправить».
            let items = files + estimates.compactMap { estimate -> AccountArchive.Item? in
                guard let made = DocEstimateExport.pdf(estimate.result), let own = take(made, into: parts) else { lostFiles += 1; return nil }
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
            let plan = AccountArchive.layout(items)
            for (index, file) in plan.enumerated() {
                try Task.checkCancellation()
                if index % 10 == 0, let progress { let part = 0.6 + 0.3 * Double(index) / Double(plan.count); await progress(part) }
                copy(file.source, to: folder.appendingPathComponent(file.path))
            }
            try Task.checkCancellation()
            // Всё, чему своей папки нет: 3D‑модели, панорамы, расчёты.
            let rest = folder.appendingPathComponent(AccountArchive.Folder.rest.rawValue.tr, isDirectory: true)
            func inside(_ place: URL) -> [URL] { (try? fm.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? [] }
            for source in folders.flatMap(inside) where !shelved.contains(source.lastPathComponent) {
                copy(source, to: rest.appendingPathComponent(source.lastPathComponent))
            }
            // Фото, о которых не знает ни один объект (запись о них не прочиталась), — тоже не потерять.
            let known = Set(items.map(\.source.lastPathComponent))
            for source in folders.map({ $0.appendingPathComponent(photoFolder, isDirectory: true) }).flatMap(inside) where !known.contains(source.lastPathComponent) {
                copy(source, to: rest.appendingPathComponent(AccountArchive.Folder.photos.rawValue.tr, isDirectory: true).appendingPathComponent(source.lastPathComponent))
            }
            if let prices { try Data(prices.utf8).write(to: folder.appendingPathComponent(AccountArchive.prices.tr + ".csv")) }
            try Data(readme.utf8).write(to: folder.appendingPathComponent("Прочтите".tr + ".txt"))
            try Task.checkCancellation()
            if let progress { await progress(0.92) }
            return (url: try zip(folder, into: root), warning: AccountArchive.warning(objects: lostObjects, files: lostFiles, partial: partial))
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private static let photoFolder = "MarkaryanProjectPhotos"
    /// Что не кладём в «Остальное»: уже разложено по полкам архива; номер установки — служебный, в копии он не нужен.
    private static let shelved: Set<String> = ["MyFiles", photoFolder, InstallIDBackup.name]

    /// Забрать готовый временный файл под своим именем; nil — не вышло.
    private static func take(_ file: URL, into parts: URL) -> URL? {
        let own = parts.appendingPathComponent(UUID().uuidString).appendingPathExtension(file.pathExtension)
        return (try? FileManager.default.moveItem(at: file, to: own)) == nil ? nil : own
    }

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
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }
}
