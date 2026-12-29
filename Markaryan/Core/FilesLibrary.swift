import Foundation

// MARK: - Всё снятое и оплаченное одним списком: фото объекта, рендеры, дизайны по фото, прогулки и ролики, панорамы,
// 3D‑модели, презентации, проверки сметы, счёт по фото, цены материалов, сметы по документам. По нему живёт один экран: из объекта —
// «Фото и файлы», из профиля — «Мои файлы», из «Дизайна» — «Мои рендеры» (полка «Рендеры»).
//
// Сами файлы остаются в своих папках (UserDataPaths). Здесь — кто чей (журнал DataLedger, связи, комнаты), что показать
// один раз (рендер лежит и в «Моих файлах», и в комнате, и копией в объекте) и что удалить вместе с вещью.
// Только Foundation (Tests/FilesLibrary). Связка с приложением — FilesLibrary+App.swift.

/// Полка — фильтр экрана.
enum FileShelf: String, CaseIterable, Identifiable, Sendable {
    case photos, hidden, pictures, walks, panoramas, models, checks
    var id: String { rawValue }

    /// Русский ключ.
    var title: String {
        switch self {
        case .photos: return "Фото"
        case .hidden: return "Скрытые работы"
        case .pictures: return "Рендеры"
        case .walks: return "Прогулки и ролики"
        case .panoramas: return "Фото 360°"
        case .models: return "3D‑модели"
        case .checks: return "Проверки и расчёты"
        }
    }

    var symbol: String {
        switch self {
        case .photos: return "camera.fill"
        case .hidden: return "square.3.layers.3d"
        case .pictures: return "photo.fill"
        case .walks: return "figure.walk"
        case .panoramas: return "pano.fill"
        case .models: return "rotate.3d"
        case .checks: return "checklist.checked"
        }
    }
}

/// «Этот объект» или «Все».
enum FilesScope: Hashable, Sendable {
    case object(UUID)
    case all
}

/// Та же картинка, сохранённая ещё где‑то: на экране она одна, удаляется отовсюду.
struct FileCopy: Hashable, Sendable {
    var data: UserDataKind
    var key: String
    var files: [URL]
}

/// Одна вещь в списке. Открыть и удалить её — по `data` и `key`.
struct FileEntry: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        /// Фото с камеры и скрытые работы.
        case photo, hidden
        /// Рендер, дизайн по фото (все его варианты — одной плиткой), дом снаружи (все его ракурсы — одной плиткой), презентация
        /// комнаты (PDF с рендерами), «Фото 4K».
        case picture, design, house, presentation, snapshot
        /// Прогулка (её рендеры и ролик) и видео; отдельный рендер прогулки или 360° — среди рендеров.
        case walk, video, frame
        case panorama, model
        /// Проверка сметы, счёт и размеры по фото, цены материалов, «Цена этого дизайна» дизайна, смета по документам.
        case quote, count, sizes, prices, market, estimate

        var shelf: FileShelf {
            switch self {
            case .photo: return .photos
            case .hidden: return .hidden
            case .picture, .design, .house, .presentation, .snapshot, .frame: return .pictures
            case .walk, .video: return .walks
            case .panorama: return .panoramas
            case .model: return .models
            case .quote, .count, .sizes, .prices, .market, .estimate: return .checks
            }
        }
    }

    var kind: Kind
    var data: UserDataKind
    /// Ключ в своей папке: имя фото, id дизайна, «quote/<id>».
    var key: String
    /// Готовые к показу (уже переведённые) строки.
    var title: String
    var note = ""
    var date: Date
    /// Чьё: обычно один объект; картинка, сохранённая ещё и в другой, — оба. Пусто — сделано без журнала.
    var objects: [UUID] = []
    var room: UUID?
    /// Картинка для плитки; nil — у вещи нет картинки (3D‑модель, цены).
    var preview: URL?
    /// Что отправить: картинка, видео, модель.
    var file: URL?
    var isVideo = false
    /// Сделано ИИ.
    var ai = false
    /// Фото объекта: `ProjectPhoto.id`.
    var photo: UUID?
    var copies: [FileCopy] = []

    var id: String { Self.id(data, key) }
    /// Номер вещи: «myFile:renders/…», «savedResult:quote/<id>» — его знает и тот, кто только что её сохранил.
    static func id(_ data: UserDataKind, _ key: String) -> String { data.rawValue + ":" + key }
    var shelf: FileShelf { kind.shelf }
    /// Номер записи: проверка, счёт, размеры, дизайн, панорама, модель; у цен и рендера комнаты — комната. nil — ключ не номер.
    var record: UUID? { key.split(separator: "/").last.flatMap { UUID(uuidString: String($0)) } }
    /// Рендеры прогулок лежат и внутри самих прогулок: отдельно — только на полке «Рендеры», одной строкой «Рендеры прогулок».
    var minor: Bool { kind == .frame }
    /// Имя можно поменять (`FilesLibrary.rename`): у остальных оно — подпись фото, комната или то, что прочитал ИИ.
    var canRename: Bool { [.walk, .panorama, .photoScan, .importedModel].contains(data) }
}

/// Что приложение знает само: объекты, их комнаты и фото, связи «В объект», сметы.
struct FilesInput {
    struct Room {
        var id: UUID
        var name: String
        var proposals: [UUID] = []
    }
    struct Photo {
        var id: UUID
        var file: String
        var caption: String
        var date: Date
        var room: UUID?
        var hidden = false
        /// Картинка ИИ, сохранённая в объект.
        var ai = false
    }
    struct Object {
        var id: UUID
        var name: String
        var rooms: [Room] = []
        var photos: [Photo] = []
    }
    /// Связь «В объект» (ObjectLinks): picture, photoScan, docEstimate.
    struct Link {
        var kind: String
        var id: String
        var object: UUID
        var title: String
        var date: Date
    }
    struct Estimate {
        var id: String
        var title: String
        var note: String
        var date: Date
    }

    var objects: [Object] = []
    var links: [Link] = []
    var estimates: [Estimate] = []
    var text: ResultText
    /// Дизайн по фото словами: код комнаты и стиля → «Кухня · Скандинавский».
    var design: (_ room: String, _ style: String?) -> String = { _, _ in "Дизайн по фото" }
}

/// Отпечаток картинки — её цвета в сетке 16×16: по нему видно ту же картинку, сжатую ещё раз. Считает приложение (ImageIO).
struct PictureMark: Codable, Equatable {
    static let side = 16
    /// Ширина к высоте.
    var aspect: Double
    /// side × side × 3 байта: R, G, B.
    var colors: Data

    /// Среднее расхождение цвета, 0…255; nil — картинки разной формы или отличаются одним заметным местом.
    func distance(to other: PictureMark) -> Double? {
        guard colors.count == other.colors.count, !colors.isEmpty, abs(aspect - other.aspect) <= 0.02 * max(aspect, other.aspect) else { return nil }
        var sum = 0
        for (a, b) in zip(colors, other.colors) {
            let gap = abs(Int(a) - Int(b))
            if gap > Self.spot { return nil }
            sum += gap
        }
        return Double(sum) / Double(colors.count)
    }

    /// Больше этого — уже другая картинка: повторное сжатие меняет цвета меньше чем на единицу.
    static let same = 1.5
    /// А одно место так не меняется никогда: рендер, где поправили вазу, в среднем почти тот же, но это другая картинка.
    static let spot = 20
}

/// Имя файла «Моих файлов»: «2026-12-22 18-30-05 Кухня AB12.jpg» — время, подпись и четыре случайных знака.
enum MyFileName {
    private static let stamp = "yyyy-MM-dd HH-mm-ss"

    private static func split(_ name: String) -> (stamp: String, title: String)? {
        let base = (name as NSString).deletingPathExtension
        guard base.count > stamp.count, date(String(base.prefix(stamp.count))) != nil else { return nil }
        var title = base.dropFirst(stamp.count).trimmingCharacters(in: .whitespaces)
        if let space = title.lastIndex(of: " ") {
            let tail = title[title.index(after: space)...]
            if tail.count == 4, tail.allSatisfy({ $0.isHexDigit }) { title = String(title[..<space]) }
        }
        return (String(base.prefix(stamp.count)), title.trimmingCharacters(in: .whitespaces))
    }

    /// Подпись; у чужого имени — само имя без расширения.
    static func title(_ name: String) -> String { split(name)?.title ?? (name as NSString).deletingPathExtension }

    /// Когда сохранён — время этого iPhone; nil — имя не наше.
    static func saved(_ name: String) -> Date? { split(name).flatMap { date($0.stamp) } }

    private static func date(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = stamp
        return format.date(from: text)
    }
}

/// Когда снято — из данных самого снимка. Мастер прислал фото за прошлую неделю: в списке и в акте скрытых работ должно
/// стоять то число, а не сегодняшнее. Чтение файла — в FilesLibrary+App.swift.
enum PhotoDate {
    /// «2026:12:14 18:40:00» и часовой пояс снимка «+03:00»; пояса нет — время этого iPhone. nil — даты нет или часы камеры врут.
    static func parse(_ text: String, offset: String? = nil, now: Date = Date(), zone: TimeZone = .current) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.isLenient = false
        format.timeZone = zone
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        var line = text.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
        if let offset = offset?.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespaces)), offset.count == 6 {
            format.dateFormat += " xxx"
            line += " " + offset
        }
        guard let date = format.date(from: line), date > Date(timeIntervalSince1970: 631_152_000), date < now.addingTimeInterval(86_400) else { return nil }
        return min(date, now)
    }
}

enum FilesLibrary {
    // MARK: Собрать

    /// Прочитать всё с диска — не с главного потока. `mark` — отпечаток картинки: без него копия, которую человек сам
    /// сохранил в объект, показывается отдельной плиткой.
    static func scan(_ input: FilesInput, mark: ((URL) -> PictureMark?)? = nil) -> [FileEntry] {
        var scanner = Scanner(input, mark: mark)
        return scanner.run()
    }

    /// Старые прогулки и 360° без записи в журнале: хозяина узнаём по ключам, выведенным из комнат (ключ → объект).
    static func adopt(_ entries: [FileEntry], walks: [String: UUID], live360: [String: UUID]) -> [FileEntry] {
        entries.map { entry in
            guard entry.objects.isEmpty, let owner = entry.data == .walk ? walks[entry.key] : entry.data == .live360 ? live360[entry.key] : nil else { return entry }
            var entry = entry
            entry.objects = [owner]
            return entry
        }
    }

    // MARK: Показать

    /// Список экрана: чей, какая полка (nil — все), комната, поиск. Отдельные рендеры прогулок — только на своей полке.
    static func list(_ entries: [FileEntry], scope: FilesScope, shelf: FileShelf? = nil, room: UUID? = nil, search: String = "") -> [FileEntry] {
        let words = plain(search).split(separator: " ")
        return entries.filter { entry in
            if case .object(let id) = scope, !entry.objects.contains(id) { return false }
            if let shelf { guard entry.shelf == shelf else { return false } } else if entry.minor { return false }
            if let room, entry.room != room { return false }
            let line = words.isEmpty ? "" : plain(entry.title + " " + entry.note)
            return words.allSatisfy { line.contains($0) }
        }
    }

    /// Числа на полках; пустых полок нет. Рендеры прогулок не считаем: они внутри прогулок. Прогулку не доделали, и кроме них
    /// на полке ничего, — считаем их: иначе полки не видно, и до оплаченного не добраться.
    static func counts(_ entries: [FileEntry], scope: FilesScope, room: UUID? = nil) -> [FileShelf: Int] {
        var counts = list(entries, scope: scope, room: room).reduce(into: [:]) { $0[$1.shelf, default: 0] += 1 }
        let minor = list(entries, scope: scope, shelf: .pictures, room: room).filter(\.minor).count
        if minor > 0, counts[.pictures] == nil { counts[.pictures] = minor }
        return counts
    }

    /// Сколько всего вещей — у строки «Мои файлы» в «Профиле» (`FilesCenter.loaded` ещё false — без числа).
    static func total(_ entries: [FileEntry], scope: FilesScope = .all) -> Int { counts(entries, scope: scope).values.reduce(0, +) }

    /// По дням, свежие первыми.
    static func days(_ entries: [FileEntry], calendar: Calendar = .current) -> [(day: Date, entries: [FileEntry])] {
        let groups = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, sorted(groups[$0] ?? [])) }
    }

    /// По комнатам — в порядке `order`; последними те, чья комната неизвестна. Внутри — свежие первыми.
    static func rooms(_ entries: [FileEntry], order: [UUID]) -> [(room: UUID?, entries: [FileEntry])] {
        let groups = Dictionary(grouping: entries) { entry in entry.room.flatMap { order.contains($0) ? $0 : nil } }
        return (order.map(Optional.some) + [nil]).compactMap { room in groups[room].map { (room, sorted($0)) } }
    }

    /// Вещь по номеру — своему или своей копии: «Сохранено · Открыть» ведёт к плитке, в которую копия сошлась.
    static func find(_ entries: [FileEntry], _ id: String) -> FileEntry? {
        entries.first { $0.id == id } ?? entries.first { entry in entry.copies.contains { FileEntry.id($0.data, $0.key) == id } }
    }

    static func sorted(_ entries: [FileEntry]) -> [FileEntry] {
        entries.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
    }

    /// Что уйдёт по «Отправить»: картинка, ролик, модель, PDF; у дома и прогулки без ролика — все их рендеры по порядку.
    /// Пусто — отправлять нечего (проверки отправляются словами, `report`).
    static func outgoing(_ entry: FileEntry) -> [URL] {
        if let file = entry.file { return [file] }
        guard entry.data == .walk, let folder = UserDataPaths.paths(.walk, key: entry.key).first else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".jpg") }.sorted(by: UserDataPaths.natural).map { folder.appendingPathComponent($0) }
    }

    // MARK: Переименовать

    /// Новое имя — в описание вещи рядом с её файлами; остальное там не трогаем. false — имя пустое, у этой вещи его нет
    /// (`canRename`) или не записалось.
    @discardableResult
    static func rename(_ entry: FileEntry, to name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard entry.canRename, !clean.isEmpty, let folder = UserDataPaths.paths(entry.data, key: entry.key).first else { return false }
        let file = folder.appendingPathComponent(entry.data == .walk ? "info.json" : "meta.json")
        var fields = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        // У старой прогулки описания нет: вместе с именем пишем и её время, иначе она станет «сегодняшней».
        if fields.isEmpty {
            guard entry.data == .walk else { return false }
            fields["createdAt"] = entry.date.timeIntervalSinceReferenceDate
        }
        fields[entry.data == .importedModel ? "name" : "title"] = clean
        guard let data = try? JSONSerialization.data(withJSONObject: fields) else { return false }
        return (try? data.write(to: file, options: .atomic)) != nil
    }

    /// «Приёмка» находится и по «приемка».
    private static func plain(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "ё", with: "е") }

    // MARK: Удалить

    /// Удалить вещь вместе с её копиями: оплаченная уходит в «Оплаченные» один раз, копии стираются. Связь «В объект» и
    /// фото в списке объекта убирает приложение (`FilesCenter.delete`).
    @discardableResult
    static func delete(_ entry: FileEntry, title: String, projectName: String? = nil) -> DeletionReport {
        let report = DataDeletion.execute([DeletionTarget(kind: entry.data, key: entry.key, title: title)], projectName: projectName)
        for copy in entry.copies {
            for file in copy.files { try? FileManager.default.removeItem(at: file) }
            // Рендер студии — один из файлов папки: остальные её рендеры остаются за концепцией.
            if copy.data != .studioRender { DataLedger.forget(copy.data, key: copy.key) }
        }
        return report
    }
}

// MARK: - Сбор

private struct Scanner {
    let input: FilesInput
    let mark: ((URL) -> PictureMark?)?
    private var marks: [URL: PictureMark?] = [:]
    /// «вид:ключ» → объект из журнала.
    private let owners: [String: UUID]
    private let known: Set<UUID>
    private let base = UserDataPaths.base
    private var out: [FileEntry] = []
    /// Рендеры «Моих файлов» и дизайны: в них ищем оригинал для копий.
    private var pictures: [FileEntry] = []

    init(_ input: FilesInput, mark: ((URL) -> PictureMark?)?) {
        self.input = input
        self.mark = mark
        known = Set(input.objects.map(\.id))
        owners = Dictionary(DataLedger.entries().map { ($0.kind.rawValue + ":" + $0.key, $0.project) }, uniquingKeysWith: { _, last in last })
    }

    mutating func run() -> [FileEntry] {
        photos()
        myFiles()
        designs()
        roomLooks()
        studioRenders()
        presentations()
        manualCopies()
        walks()
        panoramas()
        models()
        results()
        estimates()
        return FilesLibrary.sorted(out + pictures)
    }

    // MARK: Общее

    private func tr(_ key: String) -> String { input.text.tr(key) }

    /// Чьё: по журналу и связи «В объект». Объекта уже нет — вещь ничья.
    private func objects(_ kind: UserDataKind, _ key: String, link: String? = nil, own: UUID? = nil) -> [UUID] {
        var found: [UUID] = []
        if let owner = owners[kind.rawValue + ":" + key] ?? own { found.append(owner) }
        if let link { found += input.links.filter { $0.kind == link && $0.id == key }.map(\.object) }
        var list: [UUID] = []
        for id in found where known.contains(id) && !list.contains(id) { list.append(id) }
        return list
    }

    private func names(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent(folder).path)) ?? []).filter { !$0.hasPrefix(".") }
    }

    private func modified(_ url: URL) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date) ?? .distantPast
    }

    private func decode<T: Decodable>(_ type: T.Type, _ url: URL, iso: Bool = false) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        if iso { decoder.dateDecodingStrategy = .iso8601 }
        return try? decoder.decode(type, from: data)
    }

    private func existing(_ url: URL) -> URL? { FileManager.default.fileExists(atPath: url.path) ? url : nil }

    // MARK: Фото и «Мои файлы»

    private mutating func photos() {
        for object in input.objects {
            let rooms = Dictionary(object.rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            for photo in object.photos where !photo.ai {
                let url = existing(base.appendingPathComponent("MarkaryanProjectPhotos/" + photo.file))
                out.append(FileEntry(kind: photo.hidden ? .hidden : .photo, data: .projectPhoto, key: photo.file,
                                     title: photo.caption.isEmpty ? tr(photo.hidden ? "Скрытые работы" : "Фото") : photo.caption,
                                     note: photo.room.flatMap { rooms[$0] } ?? "", date: photo.date, objects: [object.id], room: photo.room,
                                     preview: url, file: url, photo: photo.id))
            }
        }
    }

    private mutating func myFiles() {
        let kinds: [(section: String, kind: FileEntry.Kind)] = [("renders", .picture), ("walks", .frame), ("videos", .video), ("photos", .snapshot)]
        for (section, kind) in kinds {
            for name in names("MyFiles/" + section) {
                let url = base.appendingPathComponent("MyFiles/\(section)/\(name)")
                let key = MyFileKey.make(section: section, name: name), title = MyFileName.title(name)
                // Файлы переехали на новый iPhone или восстановлены из копии: время в имени вернее времени файла.
                let time = modified(url), saved = MyFileName.saved(name)
                // «Визуализация» — прежнее имя рендера, на языке, который тогда стоял в приложении.
                let entry = FileEntry(kind: kind, data: .myFile, key: key, title: ["Визуализация", tr("Визуализация")].contains(title) ? tr("Рендер") : tr(title),
                                      date: saved.map { abs($0.timeIntervalSince(time)) > 86_400 ? $0 : time } ?? time,
                                      objects: objects(.myFile, key), preview: kind == .video ? nil : url, file: url, isVideo: kind == .video,
                                      ai: kind != .snapshot)
                if kind == .picture { pictures.append(entry) } else { out.append(entry) }
            }
        }
    }

    // MARK: Картинки: одна и та же — один раз

    /// Рендер, сохранённый приложением ещё раз в те же секунды: ближайший по времени из ещё не занятых. Есть отпечатки —
    /// картинка должна и совпасть: оригинал могли удалить, а рядом по времени — другой рендер.
    private mutating func twin(_ url: URL, _ date: Date, taken: Set<String>) -> Int? {
        func gap(_ index: Int) -> TimeInterval { abs(pictures[index].date.timeIntervalSince(date)) }
        let near = pictures.indices.filter { pictures[$0].kind == .picture && !taken.contains(pictures[$0].id) && gap($0) <= 60 }.sorted { gap($0) < gap($1) }
        guard mark != nil, let own = fingerprint(url) else { return near.first }
        return near.first { index in
            guard let file = pictures[index].file, let distance = fingerprint(file)?.distance(to: own) else { return false }
            return distance <= PictureMark.same
        }
    }

    private struct DesignMeta: Decodable {
        var date: Date
        var room: String?
        var style: String?
        var versions: [String]
    }

    /// Дизайн по фото: одна плитка на все варианты, открывается вместе с «было». Его варианты есть и в «Моих файлах».
    private mutating func designs() {
        var found: [FileEntry] = [], taken = Set<String>()
        for name in names("PhotoDesigns") {
            let dir = base.appendingPathComponent("PhotoDesigns/" + name)
            guard let meta = decode(DesignMeta.self, dir.appendingPathComponent("meta.json"), iso: true), let last = meta.versions.last else { continue }
            var entry = FileEntry(kind: .design, data: .photoDesign, key: name, title: input.design(meta.room ?? "", meta.style),
                                  note: meta.versions.count > 1 ? String(format: tr("вариантов: %lld"), meta.versions.count) : "",
                                  date: meta.date, objects: objects(.photoDesign, name),
                                  preview: existing(dir.appendingPathComponent("thumb.jpg")) ?? existing(dir.appendingPathComponent(last)),
                                  file: existing(dir.appendingPathComponent(last)), ai: true)
            for version in meta.versions {
                let url = dir.appendingPathComponent(version)
                guard existing(url) != nil, let index = twin(url, modified(url), taken: taken) else { continue }
                taken.insert(pictures[index].id)
                entry.copies.append(FileCopy(data: .myFile, key: pictures[index].key, files: [pictures[index].file].compactMap { $0 }))
            }
            found.append(entry)
        }
        pictures.removeAll { taken.contains($0.id) }
        pictures += found
    }

    /// Вид комнаты и рендер отделки лежат ещё и у неё.
    private mutating func roomLooks() {
        var taken = Set<String>()
        for object in input.objects {
            for room in object.rooms {
                for key in UserDataPaths.roomLooks(room.id).prefix(2) {
                    let url = base.appendingPathComponent("RoomLooks/\(key).jpg")
                    guard existing(url) != nil else { continue }
                    let files = UserDataPaths.paths(.roomLook, key: key)
                    // Рендер отделки ложится в «Мои файлы» в ту же минуту; картинка «Дизайна по фото» приходит в комнату позже.
                    if let index = twin(url, modified(url), taken: taken) ?? original(of: url) {
                        taken.insert(pictures[index].id)
                        place(index, room, object.id)
                        pictures[index].copies.append(FileCopy(data: .roomLook, key: key, files: files))
                    } else {
                        pictures.append(FileEntry(kind: .picture, data: .roomLook, key: key, title: room.name, date: modified(url),
                                                  objects: [object.id], room: room.id, preview: url, file: url, ai: true))
                    }
                }
            }
        }
    }

    /// Рендеры студии комнаты: «render-<мс>….jpg» у концепции — по ним узнаём, какой комнаты рендер в «Моих файлах». Там его нет
    /// (удалили раньше, не записался) — показываем сам: в студии он есть, значит, и среди рендеров должен быть.
    private mutating func studioRenders() {
        var taken = Set<String>(), alone: [FileEntry] = []
        for object in input.objects {
            for room in object.rooms {
                for proposal in room.proposals {
                    let folder = "StudioRenders/" + proposal.uuidString
                    for name in names(folder) where name.hasPrefix("render-") && name.hasSuffix(".jpg") {
                        let url = base.appendingPathComponent(folder + "/" + name)
                        guard let ms = Double(name.dropFirst(7).prefix { $0.isNumber }) else { continue }
                        let made = Date(timeIntervalSince1970: ms / 1000)
                        guard let index = twin(url, made, taken: taken) else {
                            alone.append(FileEntry(kind: .picture, data: .studioRender, key: proposal.uuidString + "/" + name, title: room.name,
                                                   date: made, objects: [object.id], room: room.id, preview: url, file: url, ai: true))
                            continue
                        }
                        taken.insert(pictures[index].id)
                        place(index, room, object.id)
                        pictures[index].copies.append(FileCopy(data: .studioRender, key: proposal.uuidString, files: [url]))
                    }
                }
            }
        }
        pictures += alone
    }

    /// Узнали, какой комнаты рендер: безымянный называется по ней.
    private mutating func place(_ index: Int, _ room: FilesInput.Room, _ object: UUID) {
        if pictures[index].room == nil { pictures[index].room = room.id }
        if pictures[index].title == tr("Рендер") { pictures[index].title = room.name }
        if !pictures[index].objects.contains(object) { pictures[index].objects.append(object) }
    }

    /// Презентация комнаты — PDF и его рендеры — одной плиткой. Те же рендеры лежат в «Моих файлах» поштучно: по картинкам
    /// презентации узнаём, какой они комнаты. Удалили рендер — презентация остаётся как есть, и наоборот.
    private mutating func presentations() {
        for object in input.objects {
            for room in object.rooms {
                for proposal in room.proposals {
                    let folder = "MarkaryanPresentations/" + proposal.uuidString
                    let files = names(folder).sorted(by: UserDataPaths.natural).map { base.appendingPathComponent(folder + "/" + $0) }
                    let shots = files.filter { $0.pathExtension.lowercased() == "jpg" }
                    for shot in shots {
                        if let index = original(of: shot, near: modified(shot)) { place(index, room, object.id) }
                    }
                    guard let pdf = files.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { continue }
                    out.append(FileEntry(kind: .presentation, data: .presentation, key: proposal.uuidString, title: room.name,
                                         note: tr("Презентация") + " · PDF", date: modified(pdf), objects: [object.id], room: room.id,
                                         preview: shots.first, file: pdf, ai: !shots.isEmpty))
                }
            }
        }
    }

    /// Картинки, которые человек сам сохранил в объект: нашли оригинал — показываем его, иначе — саму копию.
    private mutating func manualCopies() {
        for link in input.links where link.kind == "picture" && known.contains(link.object) {
            let url = base.appendingPathComponent("ObjectPictures/\(link.id).jpg")
            guard existing(url) != nil else { continue }
            attach(FileEntry(kind: .picture, data: .objectPicture, key: link.id, title: link.title, date: link.date, objects: [link.object],
                             preview: url, file: url, ai: true))
        }
        for object in input.objects {
            for photo in object.photos where photo.ai {
                guard let url = existing(base.appendingPathComponent("MarkaryanProjectPhotos/" + photo.file)) else { continue }
                attach(FileEntry(kind: .picture, data: .projectPhoto, key: photo.file, title: photo.caption, date: photo.date, objects: [object.id],
                                 room: photo.room, preview: url, file: url, ai: true, photo: photo.id))
            }
        }
    }

    private mutating func attach(_ copy: FileEntry) {
        guard let file = copy.file, let index = original(of: file) else { pictures.append(copy); return }
        for id in copy.objects where !pictures[index].objects.contains(id) { pictures[index].objects.append(id) }
        if pictures[index].room == nil { pictures[index].room = copy.room }
        pictures[index].copies.append(FileCopy(data: copy.data, key: copy.key, files: [file]))
    }

    /// Самая похожая картинка среди оригиналов — у дизайна смотрим все варианты. `near` — когда копию сделали: известно —
    /// ищем только среди появившихся за час до неё.
    private mutating func original(of file: URL, near date: Date? = nil) -> Int? {
        guard mark != nil, let own = fingerprint(file) else { return nil }
        var best: (index: Int, distance: Double)?
        for index in pictures.indices {
            if let date, abs(pictures[index].date.timeIntervalSince(date)) > 3600 { continue }
            var files: [URL] = pictures[index].kind == .design ? pictures[index].copies.flatMap(\.files) : []
            if let main = pictures[index].file { files.append(main) }
            for candidate in files {
                guard let distance = fingerprint(candidate)?.distance(to: own), distance <= PictureMark.same else { continue }
                if distance < best?.distance ?? .infinity { best = (index, distance) }
            }
        }
        return best?.index
    }

    private mutating func fingerprint(_ url: URL) -> PictureMark? {
        if let known = marks[url] { return known }
        let value = mark?(url)
        marks[url] = .some(value)
        return value
    }

    // MARK: Прогулки, панорамы, модели

    private struct WalkInfo: Decodable { var title: String?; var createdAt: Date? }
    private struct Anything: Decodable { init(from decoder: Decoder) throws {} }

    private mutating func walks() {
        for name in names("PhotoTours") where !name.hasSuffix("-partial") {
            let dir = base.appendingPathComponent("PhotoTours/" + name), meta = dir.appendingPathComponent("meta.json")
            guard let frames = decode([Anything].self, meta)?.count, frames > 0 else { continue }
            let info = decode(WalkInfo.self, dir.appendingPathComponent("info.json"))
            // Дом снаружи лежит там же, но это не прогулка, а рендеры дома с нескольких сторон; своего имени у них нет.
            let house = name.hasPrefix("house-"), unnamed = ["Прогулка", tr("Прогулка")].contains(info?.title ?? "Прогулка")
            // Путь камеры пишется последним: без него ролик не досняли.
            let film = base.appendingPathComponent("CineWalks/" + name)
            let video = existing(film.appendingPathComponent("track.json")) == nil ? nil : existing(film.appendingPathComponent("walk.mp4"))
            out.append(FileEntry(kind: house ? .house : .walk, data: .walk, key: name,
                                 title: unnamed ? tr(house ? "Дом снаружи" : "Прогулка") : info?.title ?? "",
                                 note: video != nil ? tr("Видеоролик") : String(format: tr("рендеров: %lld"), frames),
                                 date: info?.createdAt ?? modified(meta), objects: objects(.walk, name),
                                 preview: existing(dir.appendingPathComponent("0.jpg")), file: video, isVideo: video != nil, ai: true))
        }
    }

    private struct PanoramaMeta: Decodable { var title: String; var createdAt: Date }

    private mutating func panoramas() {
        for name in names("Panoramas") {
            let dir = base.appendingPathComponent("Panoramas/" + name)
            guard let meta = decode(PanoramaMeta.self, dir.appendingPathComponent("meta.json")) else { continue }
            let pano = existing(dir.appendingPathComponent("pano.jpg"))
            out.append(FileEntry(kind: .panorama, data: .panorama, key: name, title: tr(meta.title), date: meta.createdAt, objects: objects(.panorama, name),
                                 preview: existing(dir.appendingPathComponent("thumb.jpg")) ?? pano, file: pano))
        }
        // Рендер 360°: по панораме на точку комнаты.
        for name in names("Live360") {
            let spots = names("Live360/" + name).filter { $0.hasSuffix("-pano.jpg") }.sorted(by: UserDataPaths.natural)
            guard let first = spots.first else { continue }
            let url = base.appendingPathComponent("Live360/\(name)/\(first)")
            out.append(FileEntry(kind: .panorama, data: .live360, key: name, title: tr("Рендер 360°"),
                                 note: spots.count > 1 ? String(format: tr("точек: %lld"), spots.count) : "", date: modified(url),
                                 objects: objects(.live360, name), preview: url, file: url, ai: true))
        }
    }

    private struct ModelMeta: Decodable { var title: String; var createdAt: Date }

    private mutating func models() {
        for name in names("PhotoScans") {
            let dir = base.appendingPathComponent("PhotoScans/" + name)
            guard let meta = decode(ModelMeta.self, dir.appendingPathComponent("meta.json")), let model = existing(dir.appendingPathComponent("model.usdz")) else { continue }
            out.append(FileEntry(kind: .model, data: .photoScan, key: name, title: tr(meta.title), date: meta.createdAt,
                                 objects: objects(.photoScan, name, link: "photoScan"), file: model))
        }
        // Загруженные из файла: диван от магазина — такая же своя модель, как снятая камерой.
        for name in names("ImportedModels") {
            let dir = base.appendingPathComponent("ImportedModels/" + name)
            guard let meta = decode(ImportedMeta.self, dir.appendingPathComponent("meta.json")), let model = existing(dir.appendingPathComponent(meta.file)) else { continue }
            out.append(FileEntry(kind: .model, data: .importedModel, key: name, title: meta.name, note: tr("Из файла"), date: meta.createdAt,
                                 objects: objects(.importedModel, name), preview: existing(dir.appendingPathComponent("thumb.jpg")), file: model))
        }
    }

    private struct ImportedMeta: Decodable { var name: String; var file: String; var createdAt: Date }

    // MARK: Проверки и расчёты

    private mutating func results() {
        let text = input.text
        func picture(_ name: String?, _ kind: SavedResultKind, _ id: UUID) -> URL? { name.flatMap { existing(SavedResults.file($0, kind, id)) } }
        for record in QuoteCheckRecord.all() {
            let key = SavedResultKind.quote.key(record.id)
            out.append(FileEntry(kind: .quote, data: .savedResult, key: key, title: record.title(text), note: record.headline(text), date: record.createdAt,
                                 objects: objects(.savedResult, key, own: record.object), preview: picture(record.pages.first, .quote, record.id), ai: true))
        }
        for record in PhotoCountRecord.all() {
            let key = SavedResultKind.count.key(record.id)
            out.append(FileEntry(kind: .count, data: .savedResult, key: key, title: record.title(text), note: record.headline(text), date: record.editedAt,
                                 objects: objects(.savedResult, key, own: record.object), preview: picture(record.parts.first?.photo, .count, record.id), ai: true))
        }
        for record in RoomSizesRecord.all() {
            let key = SavedResultKind.sizes.key(record.id)
            out.append(FileEntry(kind: .sizes, data: .savedResult, key: key, title: record.name.isEmpty ? tr("Размеры по фото") : record.name,
                                 note: record.headline(text), date: record.createdAt, objects: objects(.savedResult, key, own: record.object),
                                 preview: picture(record.photos.first, .sizes, record.id), ai: true))
        }
        for object in input.objects {
            for room in object.rooms {
                if let record = SavedResults.load(MaterialPriceRecord.self, room.id), let searched = record.prices.touched {
                    out.append(FileEntry(kind: .prices, data: .savedResult, key: SavedResultKind.prices.key(room.id), title: room.name,
                                         note: tr("Цены материалов") + " · " + record.prices.city, date: searched, objects: [object.id], room: room.id))
                }
                for proposal in room.proposals {
                    let url = base.appendingPathComponent("market-estimates/\(proposal.uuidString).json")
                    guard let found = decode(MarketEstimate.self, url) else { continue }
                    out.append(FileEntry(kind: .market, data: .marketEstimate, key: proposal.uuidString, title: room.name,
                                         note: tr("Цена этого дизайна") + " · " + found.city, date: modified(url), objects: [object.id], room: room.id))
                }
            }
        }
        // Цены калькулятора — ничьи: одни на все его расчёты.
        for record in SavedResults.list(MaterialPriceRecord.self) where record.calculator != nil {
            guard let searched = record.prices.touched else { continue }
            out.append(FileEntry(kind: .prices, data: .savedResult, key: SavedResultKind.prices.key(record.id), title: tr(record.title),
                                 note: tr("Цены материалов") + " · " + record.prices.city, date: searched))
        }
    }

    private mutating func estimates() {
        for item in input.estimates {
            out.append(FileEntry(kind: .estimate, data: .docEstimate, key: item.id, title: item.title, note: item.note, date: item.date,
                                 objects: objects(.docEstimate, item.id, link: "docEstimate")))
        }
    }
}
