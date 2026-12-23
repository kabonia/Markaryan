import Foundation

// MARK: - «Оплаченные»: архив оплаченных результатов. Человек удаляет рендер, прогулку, панораму, смету или весь проект —
// со своих мест они уходят, а оплаченное остаётся здесь (Application Support/PaidArchive/<id>/ + index.json) и открывается
// из «Истории кредитов». Удалить навсегда можно только отсюда. Только Foundation (Tests/CreditsHistory).

/// Что лежит в архиве.
struct PaidArchiveItem: Codable, Identifiable, Hashable {
    var id: String
    /// Вид результата — как у операции в истории кредитов: imageEdit, image, live360, walk, house, smeta, photo3d, json,
    /// enhance, finish, houseScan… (по нему архив находит результат для строки истории).
    var kind: String
    var title: String
    /// Ссылка, как у операции в истории: ключ задачи («live360:…», «walk:…»), номер сметы или задания (если известна).
    var ref: String?
    /// Объект, из которого удалили (если удалили вместе с проектом).
    var projectName: String?
    /// Когда результат появился (время файла) — по нему строка истории находит его, если ссылки нет.
    var createdAt: Date
    /// Когда попал в архив.
    var archivedAt: Date
    /// Имена файлов в папке элемента.
    var files: [String]
}

enum PaidArchive {
    static let changed = Notification.Name("PaidArchiveChanged")
    /// Для тестов — своя папка.
    static var rootOverride: URL?
    private static let lock = NSLock()

    static var root: URL {
        let url = rootOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PaidArchive", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    private static var indexURL: URL { root.appendingPathComponent("index.json") }

    /// Файлы элемента (полные пути; только те, что на месте).
    static func files(_ item: PaidArchiveItem) -> [URL] {
        item.files.map { folder(item.id).appendingPathComponent($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Все элементы, новые первыми.
    static func list() -> [PaidArchiveItem] {
        lock.lock(); defer { lock.unlock() }
        return read().sorted { $0.createdAt > $1.createdAt }
    }

    /// Сохранить оплаченный результат перед удалением. Файлы КОПИРУЮТСЯ (`move: true` — переносятся, если оригинал всё равно
    /// удаляется); папки копируются целиком. Тот же `kind` + `ref` уже в архиве — файлы добавляются к нему. `createdAt` —
    /// когда результат появился (по умолчанию — дата создания первого файла). Возвращает элемент или nil (нечего сохранить).
    @discardableResult
    static func keep(kind: String, title: String, ref: String? = nil, files: [URL], projectName: String? = nil,
                     createdAt: Date? = nil, move: Bool = false) -> PaidArchiveItem? {
        let fm = FileManager.default
        let sources = files.filter { fm.fileExists(atPath: $0.path) }
        guard !sources.isEmpty else { return nil }
        lock.lock(); defer { lock.unlock() }
        var all = read()
        let existing = ref.flatMap { r in all.firstIndex { $0.kind == kind && $0.ref == r } }
        var item = existing.map { all[$0] } ?? PaidArchiveItem(
            id: UUID().uuidString, kind: kind, title: title, ref: ref, projectName: projectName,
            createdAt: createdAt ?? fileDate(sources[0]) ?? Date(), archivedAt: Date(), files: [])
        let dir = folder(item.id)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for source in sources {
            let name = freeName(source.lastPathComponent, in: dir)
            let target = dir.appendingPathComponent(name)
            let ok = move ? (try? fm.moveItem(at: source, to: target)) != nil : (try? fm.copyItem(at: source, to: target)) != nil
            if ok { item.files.append(name) }
        }
        guard !item.files.isEmpty else {
            if existing == nil { try? fm.removeItem(at: dir) }
            return nil
        }
        if projectName != nil, item.projectName == nil { item.projectName = projectName }
        if let index = existing { all[index] = item } else { all.append(item) }
        write(all)
        announce()
        return item
    }

    /// Вернуть файлы туда, откуда их убрали: то, к чему они относятся, вернули. Что в папке уже есть, не трогаем. false —
    /// такого элемента в архиве нет.
    @discardableResult
    static func giveBack(kind: String, ref: String, to target: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let all = read(), fm = FileManager.default
        guard let item = all.first(where: { $0.kind == kind && $0.ref == ref }), (try? fm.createDirectory(at: target, withIntermediateDirectories: true)) != nil else { return false }
        for source in files(item) {
            let place = target.appendingPathComponent(source.lastPathComponent)
            if !fm.fileExists(atPath: place.path) { try? fm.moveItem(at: source, to: place) }
        }
        try? fm.removeItem(at: folder(item.id))
        write(all.filter { $0.id != item.id })
        announce()
        return true
    }

    /// Удалить навсегда.
    static func delete(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: folder(id))
        write(read().filter { $0.id != id })
        announce()
    }

    /// Элемент для строки истории: по ссылке, иначе того же вида, появившийся после списания в пределах окна.
    static func find(kind: String, ref: String?, near date: Date, window: TimeInterval, in items: [PaidArchiveItem]? = nil) -> PaidArchiveItem? {
        let all = items ?? list()
        if let ref, let hit = all.first(where: { $0.ref == ref }) { return hit }
        // Целая прогулка или 360° в архиве («walk:<ключ>») — для каждого её кадра в истории («walk:<ключ>:3»).
        if let ref, let hit = all.first(where: { item in item.ref.map { ref.hasPrefix($0 + ":") } ?? false }) { return hit }
        return all
            .filter { $0.kind == kind && $0.createdAt.timeIntervalSince(date) >= -60 && $0.createdAt.timeIntervalSince(date) <= window }
            .min { abs($0.createdAt.timeIntervalSince(date)) < abs($1.createdAt.timeIntervalSince(date)) }
    }

    /// Вид результата в архиве для операции истории (вид функции, у кадров по ключу — live360 / walk / house).
    static func kind(for op: CreditOperation) -> String { op.subject ?? op.kind }

    /// Объём архива, байт.
    static func size() -> Int64 {
        let urls = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { $0 as? URL } ?? []
        return urls.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    // MARK: Внутреннее

    private static func read() -> [PaidArchiveItem] {
        guard let data = try? Data(contentsOf: indexURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([PaidArchiveItem].self, from: data)) ?? []
    }

    private static func write(_ items: [PaidArchiveItem]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private static func fileDate(_ url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return values?.creationDate ?? values?.contentModificationDate
    }

    private static func freeName(_ name: String, in dir: URL) -> String {
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path) else { return name }
        let ext = (name as NSString).pathExtension, base = (name as NSString).deletingPathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)").path) { n += 1 }
        return ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
    }

    private static func announce() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
    }
}
