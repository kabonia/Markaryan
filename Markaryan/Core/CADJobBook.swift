import Foundation

// MARK: - Оплаченные файлы для программ (IFC, STEP, навес с раскроем) — не теряются
// Модель собирает сервер, на это уходят минуты, а готовый файл он хранит несколько дней. Раньше найти оплаченное можно
// было, только пока план комнаты не изменился: задача искалась по точному составу плана. Теперь на телефоне есть книга:
// что оплачено, готово ли, и сам файл. Поэтому в «Отправить» вместо цены — «готовится», потом «готов · открыть», и после
// правки комнаты тоже. Только Foundation, проверяется тестами на Linux (Tests/CADJobs).

/// Для чего собран файл: объект целиком, комната или навес. По этому он находится в «Отправить».
struct CADScope: Codable, Hashable {
    let key: String

    static func object(_ id: UUID?) -> CADScope { CADScope(key: "object:" + (id?.uuidString ?? "loose")) }
    static func room(_ id: UUID) -> CADScope { CADScope(key: "room:" + id.uuidString) }
    static let canopy = CADScope(key: "canopy")
}

/// Одна оплаченная сборка.
struct CADJobRecord: Codable, Identifiable, Equatable {
    /// Номер задачи на сервере.
    var id: String
    /// Точный состав плана и форматы (`CADExport.payloadKey`): тот же план — тот же файл.
    var key: String
    /// nil — задача оплачена до появления книги: для чего она, станет ясно, когда лист откроют на том же плане.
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
    private(set) var records: [CADJobRecord] = []

    init(folder: URL) {
        self.folder = folder
        guard let data = try? Data(contentsOf: list) else { return }
        // Одна испорченная запись не уносит остальные.
        records = ((try? JSONDecoder().decode([Lossy].self, from: data)) ?? []).compactMap(\.record)
    }

    private struct Lossy: Decodable {
        let record: CADJobRecord?
        init(from decoder: Decoder) throws { record = try? CADJobRecord(from: decoder) }
    }

    private var list: URL { folder.appendingPathComponent("book.json") }
    private func place(_ id: String) -> URL { folder.appendingPathComponent(Self.safe(id), isDirectory: true) }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: list, options: .atomic) }
        NotificationCenter.default.post(name: Self.changed, object: self)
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
        same.scope = record.scope ?? same.scope
        same.object = record.object ?? same.object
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
                try? FileManager.default.removeItem(at: file)
            }
            kept.append(url)
        }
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

    /// Объект удалили — и его файлы тоже.
    func forget(object: UUID) {
        for record in records where record.object == object { remove(record.id) }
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
    /// нынешнему плану важнее прежней.
    func row(_ scope: CADScope, format: String, key: String? = nil) -> Row {
        let own = records.filter { $0.scope == scope && $0.formats.contains(format) }
        guard let record = own.first(where: { $0.key == key }) ?? own.first else { return .offer }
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
