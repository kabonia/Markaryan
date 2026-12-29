import Foundation

// MARK: - Новая смета по документам: загруженное не теряется
// Листы, таблицы и настройки лежат на диске, пока смета не готова. Случайно вышли с экрана — анкета открывается с теми же
// файлами; смета не посчиталась — «Повторить» начинает с них, а не с пустого места. Чистый Foundation (Tests/Smeta);
// перевод в `DocAttachment` и обратно — DocEstimate.swift.

struct DocDraft: Codable, Equatable {
    struct Doc: Codable, Equatable {
        var id: UUID
        var name: String
        /// Как читать: `DocKind.rawValue`.
        var kind: String
        /// Текст файла без листов (txt, csv, rtf).
        var text = ""
        /// Текст каждого листа; картинка листа — файл `page(номер)`.
        var pages: [String] = []
        /// Есть таблица Excel — файл `table`.
        var hasTable = false
        /// Сколько листов PDF не взяли: больше за раз не прочитать.
        var left: Int? = nil

        func page(_ index: Int) -> String { "\(id.uuidString)-\(index).jpg" }
        var table: String { id.uuidString + ".xlsx" }
        var files: [String] { pages.indices.map(page) + (hasTable ? [table] : []) }
    }

    var title = ""
    /// «Список работ» — словами.
    var text = ""
    /// Задание: что сделать с файлами («только материалы, кухню не трогай»).
    var wish = ""
    var docs: [Doc] = []
    /// `TaxMode.rawValue`; nil — как в реквизитах.
    var taxMode: String? = nil
    var deliveryInPercent = false
    var deliveryPct = 4.0
    var contingencyPct = 5.0
    /// Номер задания, цену которого показали: «Запустить» с ним — и черновик ждёт эту смету (`DocDraftStore.launched`).
    var job: String? = nil

    /// Слова из голосового: к файлам — это задание, без файлов — сами работы.
    static func heard(_ said: String, text: String, wish: String, hasDocs: Bool) -> (text: String, wish: String) {
        func join(_ words: String) -> String { [words.trimmingCharacters(in: .whitespacesAndNewlines), said].filter { !$0.isEmpty }.joined(separator: ". ") }
        return hasDocs ? (text, join(wish)) : (join(text), wish)
    }

    /// Имя документа без повтора — по нему у готовой сметы находят лист: «План», «План (2)».
    static func free(_ name: String, among taken: [String]) -> String {
        guard taken.contains(name) else { return name }
        return (2...taken.count + 2).lazy.map { name + " (\($0))" }.first { !taken.contains($0) } ?? name
    }

    /// «Фото листа 4»: номер, которого ещё нет.
    static func numbered(_ format: String, among taken: [String]) -> String {
        (taken.count + 1...taken.count * 2 + 1).lazy.map { String(format: format, $0) }.first { !taken.contains($0) } ?? format
    }

    /// Ни файлов, ни списка работ: хранить нечего.
    var isEmpty: Bool { docs.isEmpty && (text + wish).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    init() {}

    init(from decoder: Decoder) throws {
        // Каждое поле — по отдельности: черновик прошлой или новой версии открывается с тем, что понятно.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        wish = (try? c.decode(String.self, forKey: .wish)) ?? ""
        docs = (try? c.decode([Doc].self, forKey: .docs)) ?? []
        taxMode = try? c.decode(String.self, forKey: .taxMode)
        deliveryInPercent = (try? c.decode(Bool.self, forKey: .deliveryInPercent)) ?? false
        deliveryPct = (try? c.decode(Double.self, forKey: .deliveryPct)) ?? 4
        contingencyPct = (try? c.decode(Double.self, forKey: .contingencyPct)) ?? 5
        job = try? c.decode(String.self, forKey: .job)
    }
}

/// Папки `DocDrafts/<имя>/`: draft.json и файлы документов. Анкета — «new», у запущенной сметы — номер её задания.
/// Листы — это мегабайты: с экрана писать и читать в `queue`, а не на главном потоке.
enum DocDraftStore {
    static let new = "new"
    private static let manifestName = "draft.json"
    static let queue = DispatchQueue(label: "doc-drafts", qos: .utility)

    static func folder(_ name: String = new, base: URL) -> URL { root(base).appendingPathComponent(Self.name(name), isDirectory: true) }

    /// Имя папки по номеру задания. Номер приходит с сервера: в путь — только буквы, цифры и дефис.
    static func name(_ job: String) -> String {
        let clean = String(job.unicodeScalars.map { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") ? Character($0) : "-" })
        return clean.isEmpty ? "-" : clean
    }
    private static func root(_ base: URL) -> URL { base.appendingPathComponent("DocDrafts", isDirectory: true) }

    /// Записать черновик. Новые листы и таблицы берутся у `data` по имени файла, записанные раньше второй раз не пишутся,
    /// файлы убранных документов стираются. Пустой черновик — папки нет. Не записалось — false.
    @discardableResult
    static func save(_ draft: DocDraft, to folder: URL, data: (String) -> Data?) -> Bool {
        guard !draft.isEmpty else { clear(folder); return true }
        let fm = FileManager.default
        // Эта смета уже пошла и забрала свои документы: отложенное сохранение не кладёт их в анкету второй раз.
        if let job = draft.job, name(job) != folder.lastPathComponent,
           fm.fileExists(atPath: folder.deletingLastPathComponent().appendingPathComponent(name(job), isDirectory: true).path) { return true }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let needed = Set(draft.docs.flatMap(\.files))
        for name in needed where !fm.fileExists(atPath: folder.appendingPathComponent(name).path) {
            guard let bytes = data(name), (try? bytes.write(to: folder.appendingPathComponent(name), options: .atomic)) != nil else { return false }
        }
        // Сначала описание, потом уборка: если приложение закроют посередине, лишний файл не страшен, а потерянный — страшен.
        guard let json = try? JSONEncoder().encode(draft), (try? json.write(to: folder.appendingPathComponent(manifestName), options: .atomic)) != nil else { return false }
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name != manifestName && !needed.contains(name) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        return true
    }

    /// Прочитать. Документ, у которого пропал хотя бы один файл, не возвращаем: смета без части листов хуже, чем «добавьте ещё раз».
    static func load(_ folder: URL) -> DocDraft? {
        guard var draft = manifest(folder) else { return nil }
        draft.docs = draft.docs.filter { doc in doc.files.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) } }
        return draft.isEmpty ? nil : draft
    }

    private static func manifest(_ folder: URL) -> DocDraft? {
        (try? Data(contentsOf: folder.appendingPathComponent(manifestName))).flatMap { try? JSONDecoder().decode(DocDraft.self, from: $0) }
    }

    static func data(_ file: String, in folder: URL) -> Data? { try? Data(contentsOf: folder.appendingPathComponent(file)) }

    static func clear(_ folder: URL) { try? FileManager.default.removeItem(at: folder) }

    /// Смета с этим номером пошла: её черновик — в свою папку, анкета снова пустая. Черновик бывает и в папке прошлой сметы:
    /// она не посчиталась, и человек нажал «Повторить». Черновики других смет не трогаем. Возвращает имя папки, где он лежал; nil —
    /// черновика этой сметы нет.
    @discardableResult
    static func launched(_ job: String, base: URL) -> String? {
        let to = folder(job, base: base)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root(base).path)) ?? []).filter { $0 != to.lastPathComponent }
        guard let from = names.first(where: { manifest(root(base).appendingPathComponent($0, isDirectory: true))?.job == job }) else { return nil }
        clear(to)
        return (try? FileManager.default.moveItem(at: root(base).appendingPathComponent(from, isDirectory: true), to: to)) != nil ? from : nil
    }

    /// Черновики смет, которых больше нет ни в «Считается», ни среди ждущих ответа; анкета остаётся.
    static func prune(base: URL, jobs: Set<String>) {
        let kept = Set(jobs.map { folder($0, base: base).lastPathComponent } + [new])
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root(base).path)) ?? [] where !kept.contains(name) {
            try? FileManager.default.removeItem(at: root(base).appendingPathComponent(name))
        }
    }
}

/// Черновик открытой анкеты: читает и пишет в `DocDraftStore.queue`. Пока прежний не прочитан, ничего не пишет — пустая анкета,
/// которая только открылась, стёрла бы загруженные файлы. После запуска молчит: отложенное сохранение не вернёт в анкету
/// документы, которые уже ушли в смету.
final class DocDraftKeeper: @unchecked Sendable {
    private enum State { case closed, open, launched }
    private let folder: URL
    /// Меняется только в `DocDraftStore.queue`.
    private var state = State.closed

    /// `job` — «Повторить» смету с этим номером; nil — новая.
    init(job: String? = nil, base: URL) { folder = DocDraftStore.folder(job ?? DocDraftStore.new, base: base) }

    /// Прочитать прежний черновик; `prepare` — перевести его для экрана там же, в фоне (листы — это мегабайты). `done` приходит
    /// на главный поток, `nil` — черновика нет. Писать начинаем только после `done`: то, что человек успел набрать, пока
    /// черновик читался, его не сотрёт.
    func open<Value>(_ prepare: @escaping (DocDraft, URL) -> Value, done: @escaping (Value?) -> Void) {
        DocDraftStore.queue.async { [self] in
            let value = DocDraftStore.load(folder).map { prepare($0, folder) }
            DispatchQueue.main.async { [self] in
                done(value)
                DocDraftStore.queue.async { [self] in if state == .closed { state = .open } }
            }
        }
    }

    /// Записать то, что на экране. `data` — файл документа по имени (`DocAttachment.file`).
    func save(_ draft: DocDraft, data: @escaping (String) -> Data?) {
        DocDraftStore.queue.async { [self] in if state == .open { DocDraftStore.save(draft, to: folder, data: data) } }
    }

    /// «Запустить» прошло: документы теперь у самой сметы.
    func launched() { DocDraftStore.queue.async { [self] in state = .launched } }

    /// «Начать заново»: файлы и список стёрты, дальше анкета пишется с чистого листа.
    func restart() { DocDraftStore.queue.async { [self] in if state == .open { DocDraftStore.clear(folder) } } }
}
