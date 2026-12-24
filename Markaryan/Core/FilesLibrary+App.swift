import Combine
import ImageIO
import SwiftUI
import UIKit

// MARK: - «Фото и файлы», «Мои файлы», «Мои рендеры» — один список одного экрана. Здесь — связка с приложением:
// какие есть объекты, комнаты и фото, отпечатки картинок, удаление из всех мест сразу. Правила — Core/FilesLibrary.swift.

/// Список для экрана: `@StateObject var files = FilesCenter()`, `.task { files.load(store) }`; дальше перечитывается сам,
/// пока экран открыт. Что показать — `FilesLibrary.list(files.entries, scope:shelf:room:search:)`, `counts`, `days`.
@MainActor final class FilesCenter: ObservableObject {
    @Published private(set) var entries: [FileEntry] = []
    /// false — первый раз ещё читаем: «пусто» показывать рано.
    @Published private(set) var loaded = false

    private weak var store: AppStore?
    private var reading: Task<Void, Never>?
    private var watchers: [NSObjectProtocol] = []
    private var changes: Set<AnyCancellable> = []

    init() {
        for name in [MyFiles.changed, SavedResults.changed, DataDeletion.changed] {
            watchers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
    }

    deinit { for watcher in watchers { NotificationCenter.default.removeObserver(watcher) } }

    func load(_ store: AppStore) {
        if self.store !== store {
            self.store = store
            follow(store)
        }
        refresh(after: 0)
    }

    /// Фото объектов, комнаты, связи «В объект» и сметы — не файлы: о них говорит само приложение. Остальные правки объекта
    /// (задачи, деньги) список не касаются — ради них диск не перечитываем.
    private func follow(_ store: AppStore) {
        changes = []
        store.$projectWorkspaces.map(Self.seen).removeDuplicates().dropFirst().sink { [weak self] _ in self?.refresh() }.store(in: &changes)
        ObjectLinks.shared.$links.dropFirst().sink { [weak self] _ in self?.refresh() }.store(in: &changes)
        DocEstimateCenter.shared.$saved.dropFirst().sink { [weak self] _ in self?.refresh() }.store(in: &changes)
    }

    /// Что из объектов видно в списке: имена, комнаты с вариантами и фото.
    nonisolated private static func seen(_ workspaces: [ProjectWorkspace]) -> [String] {
        workspaces.flatMap { workspace -> [String] in
            let rooms = workspace.floorPlans.map { $0.id.uuidString + $0.name + $0.proposals.map(\.id.uuidString).joined() }
            let photos = workspace.projectPhotos.map { photo -> String in
                let day = String(Int(photo.date.timeIntervalSince1970))
                let parts: [String] = [photo.filename, photo.caption, photo.roomID?.uuidString ?? "", photo.hidden == true ? "+" : "", day]
                return parts.joined(separator: "|")
            }
            return [workspace.id.uuidString + workspace.passport.name] + rooms + photos
        }
    }

    /// Новое название вещи: записалось — список перечитается сразу.
    func rename(_ entry: FileEntry, to name: String) {
        if FilesLibrary.rename(entry, to: name) { refresh(after: 0) }
    }

    /// Перечитать. Изменения идут пачками (рендер ложится сразу в три места) — ждём, пока улягутся.
    func refresh(after delay: Double = 0.4) {
        guard let store else { return }
        reading?.cancel()
        reading = Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            let input = HouseBuildBox(value: Self.input(store))
            // Первый раз — сразу показать; одинаковые картинки сойдутся в одну чуть позже, когда посчитаются отпечатки.
            if !loaded {
                let quick = await Task.detached(priority: .userInitiated) { FilesLibrary.scan(input.value) }.value
                guard !Task.isCancelled else { return }
                show(quick, store)
            }
            let full = await Task.detached(priority: .userInitiated) { () -> [FileEntry] in
                defer { PictureMarks.save() }
                return FilesLibrary.scan(input.value) { PictureMarks.mark($0) }
            }.value
            guard !Task.isCancelled else { return }
            show(full, store)
        }
    }

    private func show(_ found: [FileEntry], _ store: AppStore) {
        // Вещи объекта, который лежит в «Удалённом», тоже спрятаны: вернут объект — вернутся и они.
        let gone = MaketObjectArchive.shared.trashed
        entries = adopted(found, store).filter { entry in entry.objects.isEmpty || !entry.objects.allSatisfy { gone[$0] != nil } }
        loaded = true
    }

    // MARK: Удалить

    /// Удалить вещь отовсюду: пропадает сразу, «Отменить» возвращает её вместе с копиями, связями «В объект» и записью фото;
    /// время вышло — оплаченное остаётся в «Оплаченных», остальное стирается.
    func remove(_ entry: FileEntry) {
        entries.removeAll { $0.id == entry.id }
        guard let store else { return }
        switch entry.data {
        case .docEstimate: DocEstimateCenter.shared.deleteWithUndo(entry.key); return
        case .projectPhoto where entry.copies.isEmpty: if let photo = entry.photo { store.deletePhoto(photo) }; return
        default: break
        }
        let target = DeletionTarget(kind: entry.data, key: entry.key, title: Self.archiveTitle(entry))
        // Черновик без ответа ИИ в «Оплаченные» не уходит — и обещать это не нужно.
        let kept = !UserDataPaths.paidFiles(entry.data, key: entry.key).isEmpty
        var files = [UndoTrash.put(target, projectName: store.objectName(entry.objects.first))]
        for copy in entry.copies { files.append(UndoTrash.put(files: copy.files)) }
        guard files.contains(where: { $0 != nil }) else {
            // Перенести не вышло (на диске нет места) — удаляем сразу, без «Отменить».
            FilesLibrary.delete(entry, title: target.title, projectName: store.objectName(entry.objects.first))
            _ = forget(entry, store)
            DataDeletionCenter.announce()
            return
        }
        let back = forget(entry, store)
        DataDeletionCenter.announce()
        let copies = entry.copies
        UndoCenter.shared.deleted(String(format: "«%@» удалено".tr, entry.title), note: kept ? "Осталось в «Оплаченных»".tr : nil, files: files, gone: {
            // Рендер студии — один из файлов папки: остальные её рендеры остаются за концепцией.
            for copy in copies where copy.data != .studioRender { DataLedger.forget(copy.data, key: copy.key) }
        }) {
            back.forEach { $0() }
            DataDeletionCenter.announce()
        }
    }

    /// Файлов уже нет — убрать записи о них; вернуть — тем, что отдали.
    private func forget(_ entry: FileEntry, _ store: AppStore) -> [() -> Void] {
        let all = [(entry.data, entry.key)] + entry.copies.map { ($0.data, $0.key) }
        return all.compactMap { data, key in
            switch data {
            case .projectPhoto: return store.takePhoto(file: key)
            case .objectPicture: return Self.unlink(.picture, key)
            case .photoScan: return Self.unlink(.photoScan, key)
            // Модель ещё держит в памяти студия: вещи с ней дальше рисуются обычной мебелью.
            case .importedModel: ImportedModels.remove(key); return nil
            case .presentation: return UUID(uuidString: key).flatMap { store.takePresentation($0) }
            default: return nil
            }
        }
    }

    private static func unlink(_ kind: ObjectLinks.Kind, _ key: String) -> (() -> Void)? {
        ObjectLinks.shared.take(kind, id: key).map { taken in { ObjectLinks.shared.putBack(taken) } }
    }

    /// Вещь добавили «В объект» — её можно и убрать оттуда: сама она остаётся. Рендер комнаты из объекта не убирают: он её.
    static func isLinked(_ entry: FileEntry) -> Bool { entry.room == nil && !links(entry).isEmpty }

    private static func links(_ entry: FileEntry) -> [(kind: ObjectLinks.Kind, key: String)] {
        let all = [(entry.data, entry.key)] + entry.copies.map { ($0.data, $0.key) }
        return all.compactMap { data, key in
            // Картинка, у которой кроме этой копии ничего нет, без объекта потерялась бы: её только удаляют.
            let kind: ObjectLinks.Kind? = data == .photoScan ? .photoScan : data == .objectPicture && entry.data != .objectPicture ? .picture : nil
            guard let kind, ObjectLinks.shared.object(of: kind, id: key) != nil else { return nil }
            return (kind, key)
        }
    }

    /// «Убрать из объекта»: вещь остаётся в «Моих файлах» без объекта; «Отменить» вернёт на место.
    func takeOut(_ entry: FileEntry) {
        let taken = Self.links(entry).map { ObjectLinks.shared.take($0.kind, id: $0.key) }
        guard !taken.isEmpty else { return }
        let owner = DataLedger.project(of: entry.data, key: entry.key)
        DataLedger.forget(entry.data, key: entry.key)
        refresh(after: 0)
        UndoCenter.shared.offer("Убрано из объекта") { [weak self] in
            if let owner { DataLedger.record(entry.data, key: entry.key, project: owner, at: entry.date) }
            taken.reversed().forEach { ObjectLinks.shared.putBack($0) }
            self?.refresh(after: 0)
        }
    }

    /// «Проверка сметы · ООО Ремонт»: в «Оплаченных» полок нет — вид пишем словом.
    static func archiveTitle(_ entry: FileEntry) -> String {
        if entry.data == .presentation { return "Презентация".tr + " · " + entry.title }
        if entry.data == .marketEstimate { return "Цена этого дизайна".tr + " · " + entry.title }
        guard entry.data == .savedResult, let kind = SavedResultKind(key: entry.key), entry.title != kind.title.tr else { return entry.title }
        return kind.title.tr + " · " + entry.title
    }

    // MARK: Что знает приложение

    static func input(_ store: AppStore) -> FilesInput {
        var input = FilesInput(text: .app)
        input.objects = store.projectWorkspaces.map { workspace in
            // Открытый объект — живой, остальные — из сохранённых рабочих мест.
            let active = workspace.id == store.activeProjectID
            let plans = active ? store.floorPlans : workspace.floorPlans, photos = active ? store.projectPhotos : workspace.projectPhotos
            return FilesInput.Object(
                id: workspace.id, name: store.objectName(workspace.id) ?? "Без объекта".tr,
                rooms: plans.map { FilesInput.Room(id: $0.id, name: $0.name.tr, proposals: $0.proposals.map(\.id)) },
                photos: photos.map { photo in
                    FilesInput.Photo(id: photo.id, file: photo.filename, caption: photo.caption, date: photo.date, room: photo.roomID,
                                     hidden: photo.hidden == true, ai: photo.madeByAI)
                })
        }
        input.links = ObjectLinks.shared.links.map { FilesInput.Link(kind: $0.kind, id: $0.itemID, object: $0.object, title: $0.title, date: $0.addedAt) }
        input.estimates = DocEstimateCenter.shared.saved.map { saved in
            let place = saved.city.isEmpty ? "" : " · " + saved.city
            return FilesInput.Estimate(id: saved.id, title: saved.title, note: CalculationEngine.money(saved.total) + place, date: saved.date)
        }
        input.design = { room, style in
            let place = PhotoDesignRoom(rawValue: room)?.title.tr
            let look = style.flatMap { id in DesignStyle.all.first { $0.id == id }?.title.tr }
            return ["Дизайн по фото".tr, place, look].compactMap { $0 }.joined(separator: " · ")
        }
        return input
    }

    /// Прогулки и 360° старше журнала: хозяина узнаём по комнатам один раз и записываем в журнал.
    private func adopted(_ found: [FileEntry], _ store: AppStore) -> [FileEntry] {
        let orphans = found.filter { ($0.data == .walk || $0.data == .live360) && $0.objects.isEmpty && !Self.asked.contains($0.id) }
        guard !orphans.isEmpty else { return found }
        Self.asked.formUnion(orphans.map(\.id))
        var walks: [String: UUID] = [:], live: [String: UUID] = [:]
        for workspace in store.projectWorkspaces {
            let keys = DataDeletionCenter.derivedKeys(workspace.id == store.activeProjectID ? store.floorPlans : workspace.floorPlans)
            for key in keys.walks { walks[key.replacingOccurrences(of: "/", with: "-")] = workspace.id }
            for key in keys.live360 { live[key.replacingOccurrences(of: "/", with: "-")] = workspace.id }
        }
        let result = FilesLibrary.adopt(found, walks: walks, live360: live)
        for entry in result where Self.asked.contains(entry.id) {
            if let owner = entry.objects.first { DataLedger.record(entry.data, key: entry.key, project: owner, at: entry.date) }
        }
        return result
    }

    /// О ком уже спрашивали в этом запуске: ключи комнат считать недёшево, а ничья прогулка останется ничьей.
    private static var asked: Set<String> = []
}

// MARK: - Дата снимка

extension PhotoDate {
    /// Когда снят снимок из галереи или файла; nil — в данных даты нет (мессенджеры её стирают): тогда спросить «Когда снято».
    static func of(_ data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let fields = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = fields[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        return parse(text, offset: exif[kCGImagePropertyExifOffsetTimeOriginal] as? String)
    }
}

extension ProjectPhoto {
    /// Картинка ИИ, сохранённая в объект: приложение подписывает её само — на языке, который тогда стоял.
    var madeByAI: Bool {
        ["Визуализация", "Дизайн по фото", "Рендер", "Картинка 3D", "Черновик", "Фасад и участок", "Примерка отделки"].contains {
            caption.hasPrefix($0) || caption.hasPrefix($0.tr)
        }
    }

    /// «снято 14 дек. 2026 г.»; когда снято — неизвестно, тогда «добавлено …»: одинаково в просмотре, отчёте и акте.
    var dateText: String { String(format: (takenAt == nil ? "добавлено %@" : "снято %@").tr, date.formatted(date: .abbreviated, time: .omitted)) }
}

extension AppStore {
    /// Фото и чьё оно. `object` nil — рабочее место без объектов.
    struct FoundPhoto {
        var photo: ProjectPhoto
        var object: UUID?
        var name: String
    }

    /// Фото всех объектов: «Мои файлы» и просмотр показывают их вместе. Открытый объект — живой, остальные — из сохранённых.
    var photosEverywhere: [FoundPhoto] {
        let mine = projectPhotos.map { FoundPhoto(photo: $0, object: activeProjectID, name: objectName(activeProjectID) ?? "Без объекта".tr) }
        let others = projectWorkspaces.filter { $0.id != activeProjectID }.flatMap { workspace -> [FoundPhoto] in
            let name = objectName(workspace.id) ?? "Без объекта".tr
            return workspace.projectPhotos.map { FoundPhoto(photo: $0, object: workspace.id, name: name) }
        }
        return mine + others
    }

    /// Удалить фото любого объекта: пропадает сразу, «Отменить» возвращает снимок на место — с подписью, комнатой и датой.
    func deletePhoto(_ id: UUID) {
        guard let found = photosEverywhere.first(where: { $0.photo.id == id }), let object = found.object ?? activeProjectID else { return }
        let photo = found.photo, title = photo.caption.isEmpty ? "Фото".tr : photo.caption
        let files = UndoTrash.put(DeletionTarget(kind: .projectPhoto, key: photo.filename, title: title))
        var index = 0
        updatePhotos(of: object) { list in
            index = list.firstIndex { $0.id == id } ?? 0
            list.removeAll { $0.id == id }
        }
        UndoCenter.shared.deleted("Фото удалено".tr, files: [files]) { [self] in updatePhotos(of: object) { $0.putBack(photo, at: index) } }
    }
}

extension AppStore {
    /// Запись фото — из списка своего объекта; то, что отдали, кладёт её обратно на то же место.
    func takePhoto(file: String) -> (() -> Void)? {
        guard let found = photosEverywhere.first(where: { $0.photo.filename == file }), let object = found.object ?? activeProjectID else { return nil }
        var index = 0
        updatePhotos(of: object) { list in
            index = list.firstIndex { $0.id == found.photo.id } ?? 0
            list.removeAll { $0.id == found.photo.id }
        }
        return { [self] in updatePhotos(of: object) { $0.putBack(found.photo, at: index) } }
    }

    /// То же с презентацией варианта дизайна.
    func takePresentation(_ proposal: UUID) -> (() -> Void)? {
        let saved = planWithProposal(proposal)?.proposals.first { $0.id == proposal }?.presentation
        guard let saved else { return nil }
        forgetPresentation(proposal)
        return { [self] in
            guard var plan = planWithProposal(proposal), let index = plan.proposals.firstIndex(where: { $0.id == proposal }) else { return }
            plan.proposals[index].presentation = saved
            updatePlanInAnyObject(plan)
        }
    }

    private func planWithProposal(_ proposal: UUID) -> FloorPlan? {
        let plans = floorPlans + projectWorkspaces.filter { $0.id != activeProjectID }.flatMap(\.floorPlans)
        return plans.first { plan in plan.proposals.contains { $0.id == proposal } }
    }
}

// MARK: - Отпечатки картинок

/// Отпечаток считается один раз: дальше — из кэша по имени и времени файла (Caches/PictureMarks.json).
enum PictureMarks {
    private static let lock = NSLock()
    private static var known: [String: PictureMark]?
    /// Спрашивали в этом запуске: удалённые картинки из кэша уходят.
    private static var used: Set<String> = []
    private static var fresh = false

    private static var file: URL { UserDataPaths.caches.appendingPathComponent("PictureMarks.json") }

    static func mark(_ url: URL) -> PictureMark? {
        let time = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let key = url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent + "|" + String(Int(time?.timeIntervalSince1970 ?? 0))
        lock.lock()
        if known == nil { known = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: PictureMark].self, from: $0) } ?? [:] }
        let saved = known?[key]
        used.insert(key)
        lock.unlock()
        if let saved { return saved }
        guard let mark = read(url) else { return nil }
        lock.lock()
        known?[key] = mark
        fresh = true
        lock.unlock()
        return mark
    }

    static func save() {
        lock.lock()
        defer { lock.unlock() }
        guard fresh, let marks = known?.filter({ used.contains($0.key) }), let data = try? JSONEncoder().encode(marks) else { return }
        known = marks
        fresh = false
        try? data.write(to: file, options: .atomic)
    }

    /// ImageIO читает JPEG сразу маленьким: полный снимок в память не раскрывается.
    private static func read(_ url: URL) -> PictureMark? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 128
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary), image.height > 0,
              let bytes = PanoramaStitcher.rgba(image, width: PictureMark.side, height: PictureMark.side) else { return nil }
        var colors = Data(capacity: PictureMark.side * PictureMark.side * 3)
        for index in stride(from: 0, to: bytes.count, by: 4) { colors.append(contentsOf: bytes[index..<index + 3]) }
        return PictureMark(aspect: Double(image.width) / Double(image.height), colors: colors)
    }
}
