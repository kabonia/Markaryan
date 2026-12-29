import Foundation

// MARK: - Файлы данных: ничего не пишем поверх того, что не смогли прочитать
//
// Копии на сервере нет — потерянное не вернуть. Поэтому «файла нет» и «файл есть, но сейчас не читается» здесь — разные ответы:
// во втором случае приложение видит пустоту, и запись этой пустоты стёрла бы всё. Правила:
//  • файл есть, но закрыт (iPhone включили и ещё не разблокировали, сбой диска) — писать в него нельзя, пока его не прочтут снова;
//  • прочитался, но не разобрался — до первой записи откладываем копию (папка Backups);
//  • новая сборка открывает данные прежней — сначала копия всего, что лежало (`snapshot`).
// Чистый Foundation: проверяется на Linux (Tests/Upgrade).

/// Данные приложения (объекты, комнаты, расчёты, задачи…) — файлами в Application Support/Store/<ключ>.json, а не
/// в UserDefaults: там весь список загружался в память при каждом запуске и переписывался целиком при любой правке,
/// а большой объект с планами мог не записаться вовсе. Файл пишется атомарно (обрыв не оставит половину), защищён до
/// первой разблокировки и попадает в резервную копию iPhone. Старые данные из UserDefaults читаются, пока файла нет,
/// и убираются оттуда при первой записи в файл.
enum StoreFiles {
    /// Application Support и настройки; в тестах — свои.
    nonisolated(unsafe) static var base: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    nonisolated(unsafe) static var defaults = UserDefaults.standard

    /// Файл защищён до первой разблокировки iPhone: после неё его видят и фоновые задачи.
    #if os(iOS)
    static let writing: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    #else
    static let writing: Data.WritingOptions = .atomic
    #endif

    static var folder: URL? {
        guard let url = base?.appendingPathComponent("Store", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func file(_ key: String) -> URL? { folder?.appendingPathComponent(key + ".json") }

    // MARK: Чтение и запись

    private static let lock = NSLock()
    /// Ключи, чьи файлы есть, но не прочитались: пока их не прочтут снова, записи в них не будет.
    nonisolated(unsafe) private static var closed: Set<String> = []

    /// Что‑то из данных не прочиталось: в памяти сейчас пустое, показывать его как данные и сохранять нельзя.
    static var hasClosed: Bool { lock.withLock { !closed.isEmpty } }
    static func isClosed(_ key: String) -> Bool { lock.withLock { closed.contains(key) } }
    /// То же о файле другого раздела: пустое из памяти поверх него не пишем и в памяти не держим — прочитаем в следующий раз.
    static func isClosed(_ file: URL) -> Bool {
        FileManager.default.fileExists(atPath: file.path) && (try? Data(contentsOf: file, options: .mappedIfSafe)) == nil
    }
    private static func note(_ key: String, isClosed: Bool) {
        lock.withLock { if isClosed { closed.insert(key) } else { closed.remove(key) } }
    }

    /// iPhone разблокирован, а файл всё равно не читается: откладываем его целиком (переименование чтения не требует) и работаем дальше.
    static func setClosedAside() {
        let keys = lock.withLock { () -> Set<String> in defer { closed = [] }; return closed }
        guard let backups else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: backups, withIntermediateDirectories: true)
        for key in keys {
            guard let file = file(key) else { continue }
            try? fm.moveItem(at: file, to: backups.appendingPathComponent("\(key)-unread-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    static func read(_ key: String) -> Data? {
        // Есть и в UserDefaults, и файлом — значит, последняя запись в файл не удалась (удачная стирает эту копию): новее она.
        if let newer = defaults.data(forKey: key) { return newer }
        return written(key)
    }

    /// То, что лежит в самом файле.
    static func written(_ key: String) -> Data? {
        guard let file = file(key) else { return nil }
        do {
            let data = try Data(contentsOf: file)
            note(key, isClosed: false)
            return data
        } catch {
            note(key, isClosed: FileManager.default.fileExists(atPath: file.path))
            return nil
        }
    }

    /// false — не записалось. Закрытый файл не трогаем: в памяти сейчас не он, а пустота вместо него.
    @discardableResult
    static func write(_ data: Data, key: String) -> Bool {
        guard !isClosed(key) else { return false }
        guard let file = file(key) else {
            defaults.set(data, forKey: key)
            return true
        }
        do {
            try data.write(to: file, options: writing)
        } catch {
            // Файл не записался (нет места) — как раньше, в UserDefaults: данные не теряются.
            defaults.set(data, forKey: key)
            return false
        }
        if defaults.object(forKey: key) != nil { defaults.removeObject(forKey: key) }
        return true
    }

    /// Ключ больше не нужен.
    static func remove(_ key: String) {
        defaults.removeObject(forKey: key)
        if let file = file(key) { try? FileManager.default.removeItem(at: file) }
    }

    static func write<T: Encodable>(value: T, key: String) -> Bool { encode(value).map { write($0, key: key) } ?? false }

    /// JSON записи. Число, которого не бывает (деление на ноль в одном размере), JSON не принимает и останавливает сохранение всего
    /// остального — пишем вместо него ноль.
    static func encode<T: Encodable>(_ value: T) -> Data? {
        if let data = try? JSONEncoder().encode(value) { return data }
        let mark = "#не число#", careful = JSONEncoder()
        careful.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: mark, negativeInfinity: mark, nan: mark)
        guard let data = try? careful.encode(value) else { return nil }
        return Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"\(mark)\"", with: "0").utf8)
    }

    // MARK: Отложенные копии

    static var backups: URL? { base?.appendingPathComponent("Backups", isDirectory: true) }

    /// Чьи данные отложены впервые с этого запуска — о них говорим человеку: пропавшая запись не должна исчезнуть молча.
    private(set) static var keptNow: Set<String> = []

    /// Копия данных, которые не разобрались: Backups/<ключ>-<отпечаток>.json. Те же данные — тот же файл (не копится при каждом
    /// запуске); по ключу хранятся 5 последних. false — отложить не вышло: перезаписывать исходный файл нельзя.
    @discardableResult
    static func keep(_ data: Data, key: String) -> Bool {
        guard let folder = backups else { return false }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("\(key)-\(fingerprint(data)).json")
        if !fm.fileExists(atPath: copy.path) { lock.withLock { _ = keptNow.insert(key) } }
        if !fm.fileExists(atPath: copy.path), (try? data.write(to: copy, options: writing)) == nil {
            // Места на копию нет — второе имя у того же файла места не занимает, а новая запись его не заденет.
            guard let file = file(key), (try? fm.linkItem(at: file, to: copy)) != nil else { return false }
        }
        prune(folder, prefix: key + "-", keep: 5)
        return true
    }

    /// То же для любого другого файла со списком («мастера», «сметы», «материалы»): есть, но не разобрался.
    static func setAside(_ file: URL) {
        guard let folder = backups else { return }
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = file.deletingPathExtension().lastPathComponent
        let mark = (try? Data(contentsOf: file)).map(fingerprint) ?? String(Int(Date().timeIntervalSince1970))
        let copy = folder.appendingPathComponent("\(name)-\(mark).\(file.pathExtension.isEmpty ? "json" : file.pathExtension)")
        if !fm.fileExists(atPath: copy.path), (try? fm.copyItem(at: file, to: copy)) == nil { try? fm.linkItem(at: file, to: copy) }
        prune(folder, prefix: name + "-", keep: 5)
    }

    /// Оставить `keep` самых новых копий с этим началом имени.
    private static func prune(_ folder: URL, prefix: String, keep: Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let mine = files.filter { $0.lastPathComponent.hasPrefix(prefix) && !$0.hasDirectoryPath }
        guard mine.count > keep else { return }
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        for url in mine.sorted(by: { date($0) > date($1) }).dropFirst(keep) { try? fm.removeItem(at: url) }
    }

    /// FNV‑1a, 64 бита: одинаковые данные — одинаковое имя копии при любом запуске.
    static func fingerprint(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return String(hash, radix: 16) + "-" + String(data.count)
    }
}

// MARK: - Чтение списков по одной записи

/// Элемент списка, который может не разобраться: остальные остаются.
struct StoredItem<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

extension StoreFiles {
    /// Список из файла по одной записи. Файла нет — пусто. Не разобрались одна запись или весь файл — копия в Backups: следующее
    /// сохранение запишет только то, что прочиталось.
    static func list<T: Decodable>(_ type: T.Type, at file: URL, decoder: JSONDecoder = JSONDecoder()) -> [T] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let data = try? Data(contentsOf: file), let items = try? decoder.decode([StoredItem<T>].self, from: data) else {
            setAside(file)
            return []
        }
        if items.contains(where: { $0.value == nil }) { setAside(file) }
        return items.compactMap(\.value)
    }

    /// Одна запись из файла; есть, но не разобралась — копия в Backups и nil.
    static func value<T: Decodable>(_ type: T.Type, at file: URL, decoder: JSONDecoder = JSONDecoder()) -> T? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        if let data = try? Data(contentsOf: file), let value = try? decoder.decode(type, from: data) { return value }
        setAside(file)
        return nil
    }

    /// То же для списка и словаря в UserDefaults.
    static func list<T: Decodable>(_ type: T.Type, defaultsKey key: String) -> [T] {
        guard let data = defaults.data(forKey: key) else { return [] }
        guard let items = try? JSONDecoder().decode([StoredItem<T>].self, from: data) else {
            keep(data, key: key)
            return []
        }
        if items.contains(where: { $0.value == nil }) { keep(data, key: key) }
        return items.compactMap(\.value)
    }

    static func dictionary<T: Decodable>(_ type: T.Type, defaultsKey key: String) -> [String: T] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        guard let items = try? JSONDecoder().decode([String: StoredItem<T>].self, from: data) else {
            keep(data, key: key)
            return [:]
        }
        if items.contains(where: { $0.value.value == nil }) { keep(data, key: key) }
        return items.compactMapValues(\.value)
    }
}

// MARK: - Копия перед первым открытием в новой сборке

extension StoreFiles {
    /// Какая сборка открывала данные последней.
    static let openedKey = "store.openedBuild"
    static let snapshotPrefix = "before-"
    static let snapshotLife: TimeInterval = 30 * 86_400

    /// Что кладём в копию: книги и списки. Фото, модели и рендеры обновление не переписывает, а места они занимают много.
    static let books = ["Store", "Shopping", "Contacts", "PlanSketch", "UserMaterials/materials.json", "HouseScans/parcel.json",
                        "PaidArchive/index.json", "DataLedger.json", "ai-actions.json", "assistant-memory.json", "assistant-conversations.json",
                        "MarkaryanStudioPendingPurge.json"]

    /// Первый запуск новой сборки поверх данных прежней: до любых переносов — копия книг и настроек в Backups/before-<сборка>. На iPhone
    /// копия файла места почти не занимает. Живёт месяц; остаются две последние. true — копия сделана.
    @discardableResult
    static func snapshot(build: String, domain: String?, documents: URL? = nil, now: Date = Date()) -> Bool {
        let last = defaults.string(forKey: openedKey)
        guard last != build, let base, let backups else { return false }
        let fm = FileManager.default
        // Закрытое сейчас не скопировать: сделаем, когда откроется.
        guard let data = folder.flatMap({ try? fm.contentsOfDirectory(atPath: $0.path) }), !data.isEmpty else {
            defaults.set(build, forKey: openedKey)
            return false
        }
        let target = backups.appendingPathComponent(snapshotPrefix + build, isDirectory: true)
        guard !fm.fileExists(atPath: target.path) else { defaults.set(build, forKey: openedKey); return false }
        let draft = backups.appendingPathComponent("draft-" + build, isDirectory: true)
        try? fm.removeItem(at: draft)
        guard (try? fm.createDirectory(at: draft, withIntermediateDirectories: true)) != nil else { return false }
        func copy(_ source: URL, _ name: String) -> Bool {
            guard fm.fileExists(atPath: source.path) else { return true }
            let place = draft.appendingPathComponent(name)
            try? fm.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            return (try? fm.copyItem(at: source, to: place)) != nil
        }
        var isWhole = true
        for book in books where !copy(base.appendingPathComponent(book), book) { isWhole = false }
        if let documents {
            for book in ["doc-estimates/index.json", "doc-estimates/smeta"] where !copy(documents.appendingPathComponent(book), "Documents/" + book) { isWhole = false }
        }
        if let domain, let settings = defaults.persistentDomain(forName: domain),
           let plist = try? PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0) {
            try? plist.write(to: draft.appendingPathComponent("settings.plist"), options: writing)
        }
        // Объекты скопировались — копия нужна, даже если чего‑то мелкого в ней нет.
        guard isWhole || fm.fileExists(atPath: draft.appendingPathComponent("Store/projectWorkspaces.json").path),
              (try? fm.moveItem(at: draft, to: target)) != nil else {
            try? fm.removeItem(at: draft)
            return false
        }
        defaults.set(build, forKey: openedKey)
        pruneSnapshots(now: now)
        return true
    }

    /// Старше месяца и лишние (кроме двух последних) копии.
    static func pruneSnapshots(now: Date = Date()) {
        let fm = FileManager.default
        guard let backups, let all = try? fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: [.creationDateKey]) else { return }
        func made(_ url: URL) -> Date {
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            return values?.creationDate ?? values?.contentModificationDate ?? now
        }
        let mine = all.filter { $0.lastPathComponent.hasPrefix(snapshotPrefix) }.sorted { made($0) > made($1) }
        for (index, url) in mine.enumerated() where index >= 2 || now.timeIntervalSince(made(url)) > snapshotLife { try? fm.removeItem(at: url) }
    }
}

/// Разобранный JSON-файл: пока файл тот же, второй раз с диска не читается — страницы спрашивают его при каждой перерисовке.
final class FileMemo<Value: Decodable>: @unchecked Sendable {
    private struct Kept { let date: Date, size: Int, value: Value }
    private var kept: [String: Kept] = [:]
    private let lock = NSLock()

    func value(_ url: URL) -> Value? {
        guard let about = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            lock.withLock { kept[url.path] = nil }
            return nil
        }
        let date = about[.modificationDate] as? Date ?? .distantPast, size = (about[.size] as? NSNumber)?.intValue ?? -1
        if let old = lock.withLock({ kept[url.path] }), old.date == date, old.size == size { return old.value }
        guard let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(Value.self, from: data) else { return nil }
        lock.withLock { kept[url.path] = Kept(date: date, size: size, value: value) }
        return value
    }
}
