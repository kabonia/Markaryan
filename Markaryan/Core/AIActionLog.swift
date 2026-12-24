import Foundation
#if canImport(Combine)
import Combine
#endif

// MARK: - «Что делал ИИ»: журнал действий помощника на этом iPhone
//
// Каждое действие, которое ИИ сделал за человека (голосом, в чате или сам), — одна строка: что сказали, что сделано,
// получилось ли, сколько стоило и «Отменить», если есть чем вернуть. Журнал живёт только на устройстве
// (Application Support/ai-actions.json), на сервер не уходит: не больше 500 строк и не старше 90 дней.
// «Забыть всё» помощника стирает журнал целиком (DataDeletion.removePersonalData), удаление объекта — его строки.
// Экран — «История кредитов», фильтр «ИИ»: строки стоят в тех же днях, что и операции с кредитами.
//
// Запись (помощник, после каждого шага плана):
//     AIActionLog.shared.record(source: .voice, tool: "spend", title: action.title.tr, said: text,
//                               project: store.activeProjectID, undo: .spend(item: id, amount: 20_000, created: false))
// Отмена: приложение при старте говорит, кто отменяет какой вид (`AIUndo.kind`):
//     AIActionLog.shared.handleUndo("spend") { undo in … вернуть как было … ; return true }

/// Откуда пришла просьба.
enum AIActionSource: String, Codable, CaseIterable, Sendable {
    /// Сказали голосом.
    case voice
    /// Написали помощнику.
    case text
    /// Приложение само (автопроверка, подсказка), без просьбы.
    case auto

    /// Незнакомое значение (журнал от новой версии) — не повод терять строку.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AIActionSource(rawValue: raw) ?? .auto
    }

    /// Русский ключ подписи (экран переводит `.tr`).
    var title: String {
        switch self {
        case .voice: return "Голосом"
        case .text: return "В чате"
        case .auto: return "Само"
        }
    }

    var symbol: String {
        switch self {
        case .voice: return "waveform"
        case .text: return "text.bubble.fill"
        case .auto: return "sparkles"
        }
    }
}

/// Как вернуть сделанное: вид (по нему журнал находит, кто отменяет) и что было до действия.
struct AIUndo: Codable, Hashable, Sendable {
    var kind: String
    var values: [String: String]

    init(kind: String, values: [String: String] = [:]) {
        self.kind = kind
        self.values = values
    }

    subscript(_ key: String) -> String? { values[key] }
    func number(_ key: String) -> Double? { values[key].flatMap(Double.init) }
    func uuid(_ key: String) -> UUID? { values[key].flatMap(UUID.init(uuidString:)) }
    func flag(_ key: String) -> Bool { values[key] == "1" }

    // MARK: Готовые виды для действий помощника

    /// Бюджет объекта: был `previous` (nil — не задан), ИИ поставил `value`. Обработчик возвращает `previous`, только если
    /// сейчас стоит `value` (бюджет с тех пор не меняли руками).
    static func budget(project: UUID, previous: Double?, value: Double) -> AIUndo {
        var values = ["project": project.uuidString, "value": Self.text(value)]
        if let previous { values["previous"] = Self.text(previous) }
        return AIUndo(kind: "budget", values: values)
    }

    /// Трата `amount` в статье `item` (ProjectBudgetItem.id); `created` — статью создал сам ИИ (при отмене убрать, если пуста).
    static func spend(item: String, amount: Double, created: Bool) -> AIUndo {
        AIUndo(kind: "spend", values: ["item": item, "amount": Self.text(amount), "created": created ? "1" : "0"])
    }

    /// Задача, которую добавил ИИ (ProjectTask.id).
    static func task(_ id: UUID) -> AIUndo { AIUndo(kind: "task", values: ["id": id.uuidString]) }

    /// Запись в журнал объекта (DiaryEntry.id).
    static func note(_ id: UUID) -> AIUndo { AIUndo(kind: "note", values: ["id": id.uuidString]) }

    /// Последний шаг в студии (её собственный undo).
    static var studio: AIUndo { AIUndo(kind: "studio") }

    private static func text(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }
}

/// Одна строка журнала.
struct AIActionEntry: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var at: Date
    var source: AIActionSource
    /// Что вызвал ИИ: "budget", "spend", "task", "note", "studio.add", "screen.plan.undo", "render"…
    var tool: String
    /// Что сделано, как показать человеку (уже переведено): «Трата 20 000 ₽ → «Отделка»».
    var title: String
    /// Что человек сказал или написал (до 120 знаков).
    var said: String?
    var ok: Bool
    /// Почему не получилось или подробность.
    var detail: String?
    /// Сколько кредитов ушло, если действие платное.
    var credits: Int?
    /// Связь с операцией в истории кредитов (CreditOperation.ref) или с файлом.
    var ref: String?
    /// Объект, в котором сделано (для удаления объекта).
    var project: UUID?
    var undo: AIUndo?
    var undoneAt: Date?

    init(id: UUID = UUID(), at: Date = Date(), source: AIActionSource, tool: String, title: String, said: String? = nil,
         ok: Bool = true, detail: String? = nil, credits: Int? = nil, ref: String? = nil, project: UUID? = nil, undo: AIUndo? = nil) {
        self.id = id
        self.at = at
        self.source = source
        self.tool = tool
        self.title = title
        self.said = said
        self.ok = ok
        self.detail = detail
        self.credits = credits
        self.ref = ref
        self.project = project
        self.undo = undo
    }

    var undone: Bool { undoneAt != nil }

    /// Есть чем вернуть: получилось, вид отмены известен, ещё не отменяли и прошло не больше недели.
    func canUndo(now: Date = Date()) -> Bool {
        ok && undo != nil && undoneAt == nil && now.timeIntervalSince(at) <= AIActionJournal.undoWindow
    }
}

/// Журнал как значение: правила хранения, отмена, формат на диске. Без файлов и потоков — их держит `AIActionLog`.
struct AIActionJournal: Equatable, Sendable {
    static let limit = 500
    static let keep: TimeInterval = 90 * 86_400
    static let undoWindow: TimeInterval = 7 * 86_400
    static let saidLimit = 120
    static let titleLimit = 200
    static let detailLimit = 300

    /// Новые сверху.
    private(set) var entries: [AIActionEntry] = []

    init(entries: [AIActionEntry] = [], now: Date = Date()) {
        self.entries = entries.map(Self.clean).sorted { $0.at > $1.at }
        prune(now: now)
    }

    func entry(_ id: UUID) -> AIActionEntry? { entries.first { $0.id == id } }

    /// Добавить строку (та же id — заменить). Возвращает строку, как она сохранена.
    @discardableResult
    mutating func add(_ entry: AIActionEntry, now: Date = Date()) -> AIActionEntry {
        let clean = Self.clean(entry)
        entries.removeAll { $0.id == clean.id }
        let index = entries.firstIndex { $0.at <= clean.at } ?? entries.endIndex
        entries.insert(clean, at: index)
        prune(now: now)
        return clean
    }

    /// Убрать старше 90 дней и всё сверх 500. Возвращает, сколько убрано.
    @discardableResult
    mutating func prune(now: Date = Date()) -> Int {
        let before = entries.count
        let oldest = now.addingTimeInterval(-Self.keep)
        entries.removeAll { $0.at < oldest }
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        return before - entries.count
    }

    /// Пометить «Отменено». false — строки нет или её уже отменили.
    @discardableResult
    mutating func markUndone(_ id: UUID, at date: Date = Date()) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].undoneAt == nil else { return false }
        entries[index].undoneAt = date
        return true
    }

    /// Удалили объект — его строки тоже. Возвращает, сколько убрано.
    @discardableResult
    mutating func remove(project: UUID) -> Int {
        let before = entries.count
        entries.removeAll { $0.project == project }
        return before - entries.count
    }

    mutating func removeAll() { entries.removeAll() }

    // MARK: Текст

    /// Одна строка без лишних пробелов, не длиннее `limit` (с «…»); пустое — nil.
    static func clip(_ text: String?, to limit: Int) -> String? {
        guard let text else { return nil }
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        let line = words.joined(separator: " ")
        guard !line.isEmpty else { return nil }
        guard line.count > limit else { return line }
        let head = line.prefix(max(0, limit - 1)).trimmingCharacters(in: .whitespaces)
        return head + "…"
    }

    private static func clean(_ entry: AIActionEntry) -> AIActionEntry {
        var copy = entry
        copy.title = clip(entry.title, to: titleLimit) ?? entry.tool
        copy.said = clip(entry.said, to: saidLimit)
        copy.detail = clip(entry.detail, to: detailLimit)
        if let credits = entry.credits, credits <= 0 { copy.credits = nil }
        return copy
    }

    // MARK: Диск

    private struct File: Codable {
        var version: Int
        var entries: [Lossy]
    }

    /// Строка, которую не удалось прочитать (испорчена, другой формат), пропускается, а не роняет весь журнал.
    private struct Lossy: Codable {
        var entry: AIActionEntry?
        init(_ entry: AIActionEntry) { self.entry = entry }
        init(from decoder: Decoder) throws { entry = try? AIActionEntry(from: decoder) }
        func encode(to encoder: Encoder) throws { try entry.encode(to: encoder) }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(File(version: 1, entries: entries.map(Lossy.init)))
    }

    /// Прочитать с диска; мусор — пустой журнал.
    static func decode(_ data: Data, now: Date = Date()) -> AIActionJournal {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let file = try? decoder.decode(File.self, from: data) else { return AIActionJournal(now: now) }
        return AIActionJournal(entries: file.entries.compactMap(\.entry), now: now)
    }
}

/// Журнал этого iPhone: запись с любого потока, файл пишется в фоне, экран узнаёт об изменениях.
final class AIActionLog: @unchecked Sendable {
    static let shared = AIActionLog()
    /// Журнал изменился (запись, отмена, удаление). Отправляется на главном потоке.
    static let changed = Notification.Name("AIActionLog.changed")
    /// Для тестов: куда пишет `shared`.
    static var fileOverride: URL?

    static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ai-actions.json")
    }

    #if canImport(Combine)
    let objectWillChange = ObservableObjectPublisher()
    #endif

    private let file: URL?
    private let now: () -> Date
    private let lock = NSLock()
    private let disk = DispatchQueue(label: "AIActionLog.disk", qos: .utility)
    private var journal: AIActionJournal?
    private var undoers: [String: (AIUndo) -> Bool] = [:]

    init(file: URL? = nil, now: @escaping () -> Date = { Date() }) {
        self.file = file
        self.now = now
    }

    var fileURL: URL { file ?? Self.fileOverride ?? Self.defaultFile }

    // MARK: Чтение

    /// Все строки, новые сверху (старше 90 дней не показываются).
    var entries: [AIActionEntry] {
        let oldest = now().addingTimeInterval(-AIActionJournal.keep)
        return locked { $0.entries }.filter { $0.at >= oldest }
    }

    func entry(_ id: UUID) -> AIActionEntry? { locked { $0.entry(id) } }

    // MARK: Запись

    @discardableResult
    func record(_ entry: AIActionEntry) -> AIActionEntry {
        let date = now()
        let saved = mutate { $0.add(entry, now: date) }
        return saved
    }

    @discardableResult
    func record(source: AIActionSource, tool: String, title: String, said: String? = nil, ok: Bool = true, detail: String? = nil,
                credits: Int? = nil, ref: String? = nil, project: UUID? = nil, undo: AIUndo? = nil) -> AIActionEntry {
        record(AIActionEntry(at: now(), source: source, tool: tool, title: title, said: said, ok: ok, detail: detail,
                             credits: credits, ref: ref, project: project, undo: undo))
    }

    // MARK: Отмена

    /// Кто отменяет вид `kind` (AIUndo.kind). Обработчик зовётся на том же потоке, что и `undo` (кнопка — главный),
    /// и возвращает true, если вернул как было.
    func handleUndo(_ kind: String, _ handler: @escaping (AIUndo) -> Bool) {
        lock.lock()
        undoers[kind] = handler
        lock.unlock()
    }

    /// Показывать ли «Отменить»: строку можно вернуть и тот, кто умеет, есть.
    func canUndo(_ entry: AIActionEntry) -> Bool {
        guard entry.canUndo(now: now()), let kind = entry.undo?.kind else { return false }
        lock.lock()
        defer { lock.unlock() }
        return undoers[kind] != nil
    }

    /// «Отменить»: вернуть как было и пометить строку. false — нечем, поздно или не получилось.
    @discardableResult
    func undo(_ id: UUID) -> Bool {
        guard let entry = entry(id), entry.canUndo(now: now()), let undo = entry.undo else { return false }
        lock.lock()
        let handler = undoers[undo.kind]
        lock.unlock()
        // Обработчик — вне замка: он может сам записать в журнал.
        guard let handler, handler(undo) else { return false }
        let date = now()
        return mutate { $0.markUndone(id, at: date) }
    }

    // MARK: Удаление

    /// Удалили объект — убрать его строки. Возвращает, сколько убрано.
    @discardableResult
    func forget(project: UUID) -> Int {
        mutate { $0.remove(project: project) }
    }

    /// Стереть журнал целиком (память и файл). true — что-то было.
    @discardableResult
    func removeAll() -> Bool {
        lock.lock()
        let hadEntries = !(journal?.entries.isEmpty ?? true)
        journal = AIActionJournal(now: now())
        let url = fileURL
        lock.unlock()
        let hadFile = disk.sync { () -> Bool in
            guard FileManager.default.fileExists(atPath: url.path) else { return false }
            return (try? FileManager.default.removeItem(at: url)) != nil
        }
        changed()
        return hadEntries || hadFile
    }

    /// Дождаться записи на диск (тесты, уход в фон).
    func flush() { disk.sync {} }

    /// Забыть память и перечитать файл при следующем обращении (тесты, файл стёрт снаружи).
    func reload() {
        lock.lock()
        journal = nil
        lock.unlock()
        changed()
    }

    // MARK: Внутри

    private func locked<T>(_ read: (AIActionJournal) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return read(loadedJournal())
    }

    private func mutate<T>(_ change: (inout AIActionJournal) -> T) -> T {
        lock.lock()
        let url = fileURL
        // Журнал есть, а прочитать его пока нельзя (iPhone ещё не разблокировали) — пустой поверх не пишем.
        let isClosed = journal == nil && StoreFiles.isClosed(url)
        var current = loadedJournal()
        let result = change(&current)
        guard !isClosed else { lock.unlock(); return result }
        journal = current
        let data = try? current.encoded()
        // Очередь последовательная: запись не обгонит удаление файла, поставленное раньше, и наоборот.
        disk.async {
            guard let data else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic])
            Self.excludeFromBackup(url)
        }
        lock.unlock()
        changed()
        return result
    }

    /// Под замком: журнал из памяти или с диска.
    private func loadedJournal() -> AIActionJournal {
        if let journal { return journal }
        let url = fileURL
        guard !StoreFiles.isClosed(url) else { return AIActionJournal(now: now()) }
        let loaded = disk.sync { (try? Data(contentsOf: url)).map { AIActionJournal.decode($0, now: now()) } } ?? AIActionJournal(now: now())
        journal = loaded
        return loaded
    }

    /// Только на этом iPhone: не уходит и в резервную копию iCloud.
    private static func excludeFromBackup(_ url: URL) {
        var copy = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? copy.setResourceValues(values)
    }

    private func changed() {
        let send: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            #if canImport(Combine)
            self.objectWillChange.send()
            #endif
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
        if Thread.isMainThread { send() } else { DispatchQueue.main.async(execute: send) }
    }
}

#if canImport(Combine)
extension AIActionLog: ObservableObject {}
#endif
