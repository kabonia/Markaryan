import Foundation

// MARK: - Файлы для программ, которые собирает сервер (IFC, STEP, навес с раскроем)
// Сборка идёт минуты, поэтому на телефоне есть книга: что собирается, что готово, и сам файл. В «Отправить» вместо цены —
// «готовится», потом «готов · открыть»: файл открывается без сети и остаётся на месте, когда комнату поправили.
// Только Foundation, проверяется тестами на Linux (Tests/CADJobs).

/// Для чего собран файл: объект целиком, комната или навес. По этому он находится в «Отправить».
struct CADScope: Codable, Hashable {
    let key: String

    static func object(_ id: UUID?) -> CADScope { CADScope(key: "object:" + (id?.uuidString ?? "loose")) }
    static func room(_ id: UUID) -> CADScope { CADScope(key: "room:" + id.uuidString) }
    static let canopy = CADScope(key: "canopy")

    var isRoom: Bool { key.hasPrefix("room:") }
}

/// Одна оплаченная сборка.
struct CADJobRecord: Codable, Identifiable, Equatable {
    /// Номер задачи на сервере.
    var id: String
    /// Точный состав плана и форматы (`CADExport.payloadKey`): тот же план — тот же файл.
    var key: String
    /// nil — задача старше книги: для чего она, станет ясно, когда лист откроют на том же плане.
    var scope: CADScope? = nil
    /// Объект, вместе с которым запись удаляется; nil — без объекта.
    var object: UUID? = nil
    var formats: [String] = []
    var title = ""
    var createdAt = Date()
    /// Имена файлов в папке сборки; пусто — ещё собирается.
    var files: [String] = []
    /// Итоги раскроя навеса — как пришли с сервера (JSON).
    var cutting: Data? = nil
    /// Не собралось, кредиты вернулись: человек мог уйти, не дождавшись, — скажем ему в строке.
    var failed = false
    /// Объект или комнату удалили, а файл ещё собирается. Он оплачен: заберём и отдадим в «Оплаченные».
    var orphan = false
    /// Как назывался удалённый объект — подпись в «Оплаченных».
    var project: String? = nil

    init(id: String, key: String, scope: CADScope? = nil, object: UUID? = nil, formats: [String] = [], title: String = "", createdAt: Date = Date()) {
        self.id = id
        self.key = key
        self.scope = scope
        self.object = object
        self.formats = formats
        self.title = title
        self.createdAt = createdAt
    }

    /// Мягкое чтение: без номера задачи записи нет, остальное — с запасными значениями.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        key = (try? c.decode(String.self, forKey: .key)) ?? ""
        scope = try? c.decode(CADScope.self, forKey: .scope)
        object = try? c.decode(UUID.self, forKey: .object)
        formats = (try? c.decode([String].self, forKey: .formats)) ?? []
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date(timeIntervalSinceReferenceDate: 0)
        files = (try? c.decode([String].self, forKey: .files)) ?? []
        cutting = try? c.decode(Data.self, forKey: .cutting)
        failed = (try? c.decode(Bool.self, forKey: .failed)) ?? false
        orphan = (try? c.decode(Bool.self, forKey: .orphan)) ?? false
        project = try? c.decode(String.self, forKey: .project)
    }
}

/// Книга оплаченных сборок: список и папка с файлами. Обращаться с главного потока.
final class CADJobBook {
    /// Что показать в строке «Для программ».
    enum Row: Equatable {
        /// Ещё не собирали — показать цену.
        case offer
        /// Оплачено, собирается на сервере.
        case building(CADJobRecord)
        /// Файлы на телефоне; `changed` — план с тех пор меняли: можно открыть этот файл, а можно собрать новый.
        case ready(CADJobRecord, [URL], changed: Bool)
        /// Не собралось, кредиты вернулись — снова цена и слово, что случилось.
        case failed(CADJobRecord)

        /// Метка вместо цены (ключ каталога строк); nil — показать цену.
        var badge: String? {
            switch self {
            case .offer, .failed: return nil
            case .building: return "готовится"
            case .ready: return "готов · открыть"
            }
        }

        /// Пояснение под строкой (ключ каталога строк); nil — обычное.
        var note: String? {
            switch self {
            case .offer: return nil
            case .building: return "Можно закрыть — файл будет ждать здесь"
            case .ready(_, _, let changed): return changed ? "План с тех пор меняли — это прежний вариант" : nil
            case .failed: return "Не собрался, кредиты вернулись. Попробуйте ещё раз"
            }
        }
    }

    /// Книга изменилась: строки «Для программ» перечитывают себя.
    static let changed = Notification.Name("CADJobBook.changed")

    static let shared = CADJobBook(folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CADJobs", isDirectory: true))

    let folder: URL
    /// Свежие первыми.
    private(set) var records: [CADJobRecord] {
        get {
            if unread { read() }
            return stored
        }
        set { stored = newValue }
    }
    private var stored: [CADJobRecord] = []
    /// Список на диске есть, а прочитать его пока нельзя (телефон включили и ещё не разблокировали): пробуем снова при
    /// каждом обращении и новым не затираем — прежние записи пропали бы.
    private var unread = false

    init(folder: URL) {
        self.folder = folder
        read()
    }

    private func read() {
        guard let data = try? Data(contentsOf: list) else {
            unread = FileManager.default.fileExists(atPath: list.path)
            return
        }
        unread = false
        // Одна испорченная запись не уносит остальные.
        let saved = ((try? JSONDecoder().decode([Lossy].self, from: data)) ?? []).compactMap(\.record)
        let late = stored
        stored += saved.filter { old in !late.contains { $0.id == old.id } }
        // Записали, пока список не читался, — теперь есть куда.
        if !late.isEmpty { write() }
    }

    private struct Lossy: Decodable {
        let record: CADJobRecord?
        init(from decoder: Decoder) throws { record = try? CADJobRecord(from: decoder) }
    }

    private var list: URL { folder.appendingPathComponent("book.json") }
    private func place(_ id: String) -> URL { folder.appendingPathComponent(Self.safe(id), isDirectory: true) }

    private func save() {
        if unread { read() }
        write()
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    private func write() {
        guard !unread, let data = try? JSONEncoder().encode(stored) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: list, options: .atomic)
    }

    // MARK: Запись

    /// Оплатили: сборка началась. Та же задача ещё раз (повтор после обрыва связи, лист открыли снова) — та же запись:
    /// время и готовые файлы остаются, а чего в ней не было — дописывается.
    func started(_ record: CADJobRecord) {
        guard let index = records.firstIndex(where: { $0.id == record.id }) else {
            // Новая попытка — прежнюю неудачу больше не показываем.
            records.removeAll { $0.failed && $0.scope == record.scope && $0.formats == record.formats }
            records.insert(record, at: 0)
            return save()
        }
        var same = records[index]
        // Место — первое известное: у копии объекта план тот же, и файл остаётся за тем, для кого собран (копия найдёт его
        // по составу плана). «Без объекта» и удалённые переезжают туда, где план открыли снова.
        if let scope = record.scope, same.scope == nil || same.scope == .object(nil) || same.scope == scope {
            same.scope = scope
            same.object = record.object ?? same.object
            same.orphan = false
            same.project = nil
        }
        if same.key.isEmpty { same.key = record.key }
        if same.formats.isEmpty { same.formats = record.formats }
        if same.title.isEmpty { same.title = record.title }
        guard same != records[index] else { return }
        records[index] = same
        save()
    }

    /// Собрано и скачано: файлы переезжают из временной папки, которую iOS чистит. Возвращает их новые места, а если
    /// переложить не вышло (нет места на телефоне) — прежние: отправить их можно всё равно.
    @discardableResult
    func ready(_ id: String, files: [URL], cutting: Data? = nil) -> [URL] {
        guard !files.isEmpty, let index = records.firstIndex(where: { $0.id == id }) else { return files }
        let target = place(id)
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var kept: [URL] = []
        for file in files {
            let url = target.appendingPathComponent(file.lastPathComponent)
            if file.standardizedFileURL != url.standardizedFileURL {
                try? FileManager.default.removeItem(at: url)
                do { try FileManager.default.copyItem(at: file, to: url) } catch { return files }
            }
            kept.append(url)
        }
        // Временные убираем, только когда на месте все: раскрой не поместился — модель навеса тоже ещё цела.
        for (file, url) in zip(files, kept) where file.standardizedFileURL != url.standardizedFileURL { try? FileManager.default.removeItem(at: file) }
        records[index].files = kept.map(\.lastPathComponent)
        records[index].cutting = cutting ?? records[index].cutting
        save()
        return kept
    }

    /// Не собралось, кредиты вернулись. Лист об этом сказал сам — `remove`; человек уже ушёл — строка скажет потом.
    func failed(_ id: String) {
        guard let index = records.firstIndex(where: { $0.id == id }), files(records[index]).isEmpty, !records[index].failed else { return }
        records[index].failed = true
        save()
    }

    /// Задачи на сервере больше нет: записи нет. Скачанный файл остаётся: сервер хранит его недолго, телефон — сколько
    /// нужно.
    func gone(_ id: String) {
        guard let record = records.first(where: { $0.id == id }), files(record).isEmpty else { return }
        remove(id)
    }

    func remove(_ id: String) {
        guard records.contains(where: { $0.id == id }) else { return }
        records.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: place(id))
        save()
    }

    /// Объект удалили вместе с комнатами `rooms`. Файлы оплачены: отдаём их `keep` — в «Оплаченные», как рендеры и сметы;
    /// true — взял. Что ещё собирается или не поместилось, остаётся в книге без места и уйдёт туда же позже (`settle`).
    /// Комната, которую успели перенести в другой объект, жива — её файлы при ней.
    func forget(object: UUID, rooms: [UUID], name: String? = nil, keep: (CADJobRecord, [URL]) -> Bool) {
        let gone = Set(rooms.map(CADScope.room))
        forget(where: { record in
            guard let scope = record.scope, scope.isRoom else { return record.object == object || record.scope == .object(object) }
            return gone.contains(scope)
        }, name: name, keep: keep)
    }

    /// Удалили комнату: её файлы из строки «Для программ» больше не открыть — туда же.
    func forget(room: UUID, name: String? = nil, keep: (CADJobRecord, [URL]) -> Bool) {
        forget(where: { $0.scope == .room(room) }, name: name, keep: keep)
    }

    private func forget(where gone: (CADJobRecord) -> Bool, name: String?, keep: (CADJobRecord, [URL]) -> Bool) {
        let own = Set(records.filter(gone).map(\.id))
        guard !own.isEmpty else { return }
        records.removeAll { own.contains($0.id) && $0.failed }
        for index in records.indices where own.contains(records[index].id) {
            records[index].scope = nil
            records[index].object = nil
            records[index].orphan = true
            records[index].project = name
        }
        save()
        settle(keep: keep)
    }

    /// Готовые файлы удалённых объектов и комнат — в «Оплаченные».
    func settle(keep: (CADJobRecord, [URL]) -> Bool) {
        for record in records where record.orphan {
            let kept = files(record)
            if !kept.isEmpty, keep(record, kept) { remove(record.id) }
        }
    }

    // MARK: Поиск

    /// Файлы сборки, которые на месте.
    func files(_ record: CADJobRecord) -> [URL] {
        record.files.map { place(record.id).appendingPathComponent($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Сборка точно этого плана; неудачная не в счёт — её повторяют заново.
    func record(key: String) -> CADJobRecord? { records.first { $0.key == key && !$0.failed } }

    /// Оплачено, а файла на телефоне ещё нет: про них спрашиваем сервер, пока он их хранит.
    var building: [CADJobRecord] { records.filter { !$0.failed && files($0).isEmpty } }

    /// Строка «Для программ»: `key` — состав плана сейчас (nil — ещё не посчитан: про изменения молчим). Сборка по
    /// нынешнему плану важнее прежней, даже если её заказали с другого места (копия объекта, задача старше книги).
    func row(_ scope: CADScope, format: String, key: String? = nil) -> Row {
        let own = records.filter { $0.scope == scope && $0.formats.contains(format) }
        let exact = key.flatMap { key in own.first { $0.key == key } ?? records.first { $0.key == key && !$0.failed && $0.formats.contains(format) } }
        guard let record = exact ?? own.first else { return .offer }
        if record.failed { return .failed(record) }
        let kept = files(record)
        guard !kept.isEmpty else { return .building(record) }
        return .ready(record, kept, changed: key.map { $0 != record.key } ?? false)
    }

    /// Прежние варианты файла — собранные до правок плана: они оплачены, и открыть их можно, пока не удалили.
    func older(_ scope: CADScope, format: String, than current: CADJobRecord) -> [CADJobRecord] {
        records.filter { $0.id != current.id && $0.scope == scope && $0.formats.contains(format) && !files($0).isEmpty }
    }

    /// Номер задачи приходит с сервера: в имя папки — только буквы, цифры, «-» и «_».
    private static func safe(_ id: String) -> String {
        let clean = String(id.prefix(80).map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" })
        return clean.isEmpty ? "job" : clean
    }
}
