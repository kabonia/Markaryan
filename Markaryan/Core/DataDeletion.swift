import Foundation

// MARK: - «Удалил — значит удалил». Всё, что человек делает, лежит в своих папках Application Support (прогулки, 360°,
// рендеры, дизайны, сметы, сканы…). Здесь — одна точка правды: что принадлежит объекту, где это лежит на диске,
// что из этого оплачено (уходит в архив «Оплаченные» через PaidArchive.keep) и как удалить так, чтобы ничего не осталось
// ни на главной, ни в «Недавних», ни в списках. Только Foundation (Tests/DataDeletion). Связка с экранами —
// Core/DataDeletion+App.swift.

/// Вид пользовательских данных на диске.
enum UserDataKind: String, Codable, CaseIterable, Sendable {
    /// Фото‑тур / прогулка: PhotoTours/<ключ> (+ «-partial») и кино‑прогулка CineWalks/<ключ>. Ключ «house-…» — кадры дома.
    case walk
    /// Живой рендер 360°: Live360/<ключ>.
    case live360
    /// «Мои файлы»: MyFiles/<раздел>/<файл>; ключ — «раздел/файл».
    case myFile
    /// Рендеры студии комнаты: StudioRenders/<концепция>; один рендер — «<концепция>/<файл>».
    case studioRender
    /// Презентация концепции (PDF и картинки): MarkaryanPresentations/<концепция>.
    case presentation
    /// Примерка отделки: RoomLooks/<комната>.jpg (+ .base.jpg — 3D‑вид «до»).
    case roomLook
    /// 3D‑модель скана комнаты: MarkaryanRoomScans/<файл>.
    case roomScan
    /// Фото объекта: MarkaryanProjectPhotos/<файл>.
    case projectPhoto
    /// Картинка, сохранённая в объект: ObjectPictures/<id>.jpg.
    case objectPicture
    /// Своя панорама с камеры: Panoramas/<id>.
    case panorama
    /// Дизайн по фото: PhotoDesigns/<id>.
    case photoDesign
    /// 3D‑модель предмета или участка: PhotoScans/<id>.
    case photoScan
    /// Своя 3D‑модель из файла: ImportedModels/<id>.
    case importedModel
    /// Смета по документам: Documents/doc-estimates/<id>.json.
    case docEstimate
    /// Дом снаружи: модель и готовые размеры на iPhone — HouseScans/models/<id>.obj, results/<id>.json; сам скан — на сервере (скрывается).
    case houseScan
    /// Проверка сметы, счёт и размеры по фото, цены материалов: SavedResults/<вид>/<id>/; ключ — «вид/id».
    case savedResult
    /// «Цена этого дизайна» дизайна: market-estimates/<концепция>.json.
    case marketEstimate

    /// Вид в архиве «Оплаченные» — как у операции в истории кредитов; nil — бесплатное, просто удаляется.
    func archiveKind(key: String) -> String? {
        switch self {
        case .walk: return key.hasPrefix("house-") ? "house" : "walk"
        case .live360: return "live360"
        case .myFile:
            switch MyFileKey.section(key) {
            case "renders": return "imageEdit"
            case "walks", "videos": return "walk"
            default: return nil          // «Фото 4K» — снимок 3D на iPhone, бесплатно
            }
        case .studioRender, .photoDesign, .objectPicture: return "imageEdit"
        case .presentation: return "image"
        case .roomLook: return "finish"
        case .photoScan: return "photo3d"
        case .docEstimate: return key.hasPrefix("own-") ? nil : "smeta"      // смета по размерам бесплатная (OwnEstimate)
        case .houseScan: return "houseScan"
        // Свои виды, а не общие «vision» и «priceEstimate»: строка истории находит их по ключу запроса (`archiveRef`), а
        // по времени под «Разбор фото» подошёл бы и чужой чек.
        case .savedResult: return key.split(separator: "/").first.map(String.init)
        case .marketEstimate: return "market"
        case .roomScan, .projectPhoto, .panorama, .importedModel: return nil
        }
    }

    /// Ссылка, как у операции в истории (по ней «Открыть» в истории находит архив).
    func archiveRef(key: String) -> String? {
        switch self {
        // По этим ссылкам картинки возвращаются к варианту дизайна, если его вернули из «Оплаченных».
        case .presentation: return "presentation:" + key
        case .studioRender: return "renders:" + key
        case .walk: return (key.hasPrefix("house-") ? "house:" : "walk:") + key
        case .live360: return "live360:" + key
        case .docEstimate, .houseScan: return key
        // «quote/<id>» → «quote:<id>»: так начинаются ключи её платных запросов.
        case .savedResult: return key.replacingOccurrences(of: "/", with: ":")
        default: return nil
        }
    }

    /// Строка сводки, в которую попадает элемент.
    func group(key: String) -> DeletionGroup {
        switch self {
        case .walk: return .walks
        case .live360, .panorama: return .panoramas
        case .myFile:
            switch MyFileKey.section(key) {
            case "renders": return .renders
            case "photos": return .photos      // «Фото 4K» — снимки, а не прогулки
            default: return .walks
            }
        // Образцы для рендеров — снимки человека.
        case .roomLook: return key.hasSuffix("-samples") ? .photos : .renders
        case .studioRender, .presentation, .objectPicture, .photoDesign: return .renders
        case .roomScan: return .rooms
        case .projectPhoto: return .photos
        case .photoScan, .houseScan, .importedModel: return .scans
        case .docEstimate, .savedResult, .marketEstimate: return .estimates
        }
    }
}

/// Ключ файла «Моих файлов»: «раздел/имя».
enum MyFileKey {
    static func make(section: String, name: String) -> String { section + "/" + name }
    static func section(_ key: String) -> String { key.split(separator: "/", maxSplits: 1).first.map(String.init) ?? "" }
    static func name(_ key: String) -> String {
        let parts = key.split(separator: "/", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : key
    }
    /// Ключ по пути файла (…/MyFiles/<раздел>/<имя>).
    static func from(_ url: URL) -> String { make(section: url.deletingLastPathComponent().lastPathComponent, name: url.lastPathComponent) }
}

/// Готовое ИИ, которое хранит Core/SavedResults.swift: SavedResults/<вид>/<id>/. Ключ — «вид/id».
enum SavedResultKind: String, Codable, CaseIterable, Sendable {
    /// Проверка сметы мастера.
    case quote
    /// Счёт по фото.
    case count
    /// Размеры комнаты по фото — до «Создать комнату».
    case sizes
    /// Цены материалов; id — комната или калькулятор.
    case prices

    /// Русский ключ: одно имя на кнопке, в «Моих файлах», в «Оплаченных» и в истории кредитов.
    var title: String {
        switch self {
        case .quote: return "Проверка сметы"
        case .count: return "Счёт по фото"
        case .sizes: return "Размеры по фото"
        case .prices: return "Цены материалов"
        }
    }

    /// Ключ журнала и папки: «quote/<id>».
    func key(_ id: UUID) -> String { rawValue + "/" + id.uuidString }
    /// Вид по ключу; nil — чужой ключ.
    init?(key: String) { self.init(rawValue: String(key.prefix { $0 != "/" })) }

    /// Оплаченный результат в папке записи; пока его нет, там черновик — снимки без ответа ИИ.
    static let resultFile = "result.json"
}

/// Строки сводки удаления (лист подтверждения).
enum DeletionGroup: String, CaseIterable, Sendable {
    case rooms, renders, walks, panoramas, estimates, scans, photos, work

    var title: String {
        switch self {
        case .rooms: return "Комнаты и планы"
        case .renders: return "Рендеры и дизайны"
        case .walks: return "Прогулки, кадры и видео"
        case .panoramas: return "Панорамы 360°"
        case .estimates: return "Сметы и расчёты"
        case .scans: return "Макеты дома и сканы"
        case .photos: return "Фото объекта"
        case .work: return "Задачи, бюджет и дневник"
        }
    }
    /// Под числом: одним словом.
    var short: String {
        switch self {
        case .rooms: return "комнаты"
        case .renders: return "рендеры"
        case .walks: return "ролики"
        case .panoramas: return "панорамы"
        case .estimates: return "сметы"
        case .scans: return "сканы"
        case .photos: return "фото"
        case .work: return "записи"
        }
    }
    var symbol: String {
        switch self {
        case .rooms: return "cube.transparent"
        case .renders: return "sparkles"
        case .walks: return "figure.walk"
        case .panoramas: return "pano.fill"
        case .estimates: return "doc.text.fill"
        case .scans: return "rotate.3d"
        case .photos: return "photo.fill"
        case .work: return "checklist"
        }
    }
    /// Имя палитры плитки (IconPalette): blue, orange, violet, green, pink, teal, amber, slate.
    var palette: String {
        switch self {
        case .rooms: return "orange"
        case .renders: return "violet"
        case .walks: return "blue"
        case .panoramas: return "teal"
        case .estimates: return "green"
        case .scans: return "amber"
        case .photos: return "pink"
        case .work: return "slate"
        }
    }
}

// MARK: Где лежат данные

enum UserDataPaths {
    /// Для тестов — свои папки.
    static var baseOverride: URL?
    static var documentsOverride: URL?

    static var base: URL {
        baseOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    static var documents: URL {
        documentsOverride ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static func safe(_ key: String) -> String { key.replacingOccurrences(of: "/", with: "-") }

    /// Что удалить целиком (файлы и папки).
    static func paths(_ kind: UserDataKind, key: String) -> [URL] {
        let b = base
        switch kind {
        case .walk:
            return [b.appendingPathComponent("PhotoTours/\(safe(key))", isDirectory: true),
                    b.appendingPathComponent("PhotoTours/\(safe(key))-partial", isDirectory: true),
                    b.appendingPathComponent("CineWalks/\(safe(key))", isDirectory: true)]
        case .live360: return [b.appendingPathComponent("Live360/\(safe(key))", isDirectory: true)]
        case .myFile:
            return [b.appendingPathComponent("MyFiles", isDirectory: true).appendingPathComponent(MyFileKey.section(key), isDirectory: true)
                .appendingPathComponent(MyFileKey.name(key))]
        case .studioRender: return [b.appendingPathComponent("StudioRenders/\(key)", isDirectory: !key.contains("/"))]
        case .presentation: return [b.appendingPathComponent("MarkaryanPresentations/\(key)", isDirectory: true)]
        case .roomLook:
            // Вместе с ней — пробы стилей этой комнаты: «<комната>-style-<стиль>.jpg»; образцы для рендера — папка «<комната>-samples».
            let folder = b.appendingPathComponent("RoomLooks", isDirectory: true)
            let more = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0 == key || $0.hasPrefix(key + "-style-") }.sorted()
            return [folder.appendingPathComponent("\(key).jpg"), folder.appendingPathComponent("\(key).base.jpg")] + more.map { folder.appendingPathComponent($0) }
        case .roomScan: return [b.appendingPathComponent("MarkaryanRoomScans/\(key)")]
        case .projectPhoto: return [b.appendingPathComponent("MarkaryanProjectPhotos/\(key)")]
        case .objectPicture: return [b.appendingPathComponent("ObjectPictures/\(key).jpg")]
        case .panorama: return [b.appendingPathComponent("Panoramas/\(key)", isDirectory: true)]
        case .photoDesign: return [b.appendingPathComponent("PhotoDesigns/\(key)", isDirectory: true)]
        case .photoScan: return [b.appendingPathComponent("PhotoScans/\(key)", isDirectory: true)]
        case .importedModel: return [b.appendingPathComponent("ImportedModels/\(key)", isDirectory: true)]
        case .docEstimate: return [documents.appendingPathComponent("doc-estimates/\(key).json")]
        case .houseScan: return [b.appendingPathComponent("HouseScans/models/\(key).obj"), b.appendingPathComponent("HouseScans/results/\(key).json")]
        case .savedResult: return [b.appendingPathComponent("SavedResults/\(key)", isDirectory: true)]
        case .marketEstimate: return [b.appendingPathComponent("market-estimates/\(key).json")]
        }
    }

    /// Какие файлы — оплаченный результат (их сохраняет архив). Папки раскрываются; порядок — как в папке (кадры 0, 1, 2…).
    static func paidFiles(_ kind: UserDataKind, key: String) -> [URL] {
        guard kind.archiveKind(key: key) != nil else { return [] }
        let fm = FileManager.default
        var out: [URL] = []
        for path in paths(kind, key: key) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                out += kept(kind, names: (try? fm.contentsOfDirectory(atPath: path.path)) ?? []).map { path.appendingPathComponent($0) }
            } else if kind != .roomLook || !path.lastPathComponent.hasSuffix(".base.jpg") {
                out.append(path)
            }
        }
        return out
    }

    /// Что из имён в папке — оплаченный результат, по порядку. Черновик без ответа ИИ — просто снимки: в архиве ему не место.
    static func kept(_ kind: UserDataKind, names: [String]) -> [String] {
        // Папка у комнаты одна — образцы для рендера: снимки человека, а не картинки ИИ.
        if kind == .roomLook || kind == .savedResult && !names.contains(SavedResultKind.resultFile) { return [] }
        return names.filter { keepsFile(kind, name: $0) }.sorted(by: natural)
    }

    /// Файл из папки — оплаченный результат (а не служебный: миниатюра, исходник, глубина, метаданные).
    static func keepsFile(_ kind: UserDataKind, name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        switch kind {
        case .walk: return ["jpg", "jpeg", "mp4", "mov"].contains(ext)
        case .live360: return name.hasSuffix("-pano.jpg")
        case .studioRender: return ext == "jpg"
        case .presentation: return ["jpg", "pdf"].contains(ext)
        case .photoDesign: return ext == "jpg" && name != "thumb.jpg" && name != "source.jpg"
        case .photoScan: return name == "model.usdz"
        default: return true
        }
    }

    /// Что лежит у комнаты: её вид, рендер отделки и образцы для рендеров — удаляются каждый сам по себе, а с комнатой — все.
    static func roomLooks(_ room: UUID) -> [String] { ["", "-finish", "-samples"].map { room.uuidString + $0 } }

    /// Картинка комнаты: её вид, а нет его — рендер отделки; `finish` — сначала рендер.
    static func roomPicture(_ room: UUID, finish: Bool = false) -> URL? {
        let keys = roomLooks(room).prefix(2)
        return (finish ? keys.reversed() : Array(keys)).map { base.appendingPathComponent("RoomLooks/\($0).jpg") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Есть ли что удалять.
    static func exists(_ kind: UserDataKind, key: String) -> Bool {
        paths(kind, key: key).contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// «2.jpg» раньше «10.jpg».
    static func natural(_ a: String, _ b: String) -> Bool { a.compare(b, options: .numeric) == .orderedAscending }
}

// MARK: Личное вне объектов: память помощника и его голос

extension UserDataPaths {
    /// Для тестов — своя папка кэшей.
    static var cachesOverride: URL?

    static var caches: URL {
        cachesOverride ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    /// Что голосовой помощник знает о человеке (факты из разговоров, имя помощника и обращение — в UserDefaults):
    /// Application Support/assistant-memory.json. Хранится только на телефоне.
    static var assistantMemory: URL { base.appendingPathComponent("assistant-memory.json") }

    /// Озвученные фразы помощника (кэш синтеза речи, до ~30 МБ): Caches/AssistantSpeech.
    static var assistantSpeechCache: URL { caches.appendingPathComponent("AssistantSpeech", isDirectory: true) }

    /// Сохранённые разговоры с помощником.
    static var assistantConversations: URL { base.appendingPathComponent("assistant-conversations.json") }
    /// Снимки из этих разговоров: папка на разговор.
    static var assistantPhotos: URL { base.appendingPathComponent("assistant-photos", isDirectory: true) }

    /// Личные данные, не привязанные к объекту: «Забыть всё» в настройках помощника и удаление всех данных стирают их.
    /// Журнал «Что делал ИИ» (AIActionLog, Application Support/ai-actions.json) стирается там же, через сам журнал.
    static var personal: [URL] { [assistantMemory, assistantConversations, assistantPhotos, assistantSpeechCache] }
}

extension DataDeletion {
    /// Стереть личное вне объектов (память помощника, кэш его голоса, журнал «Что делал ИИ»).
    /// Возвращает, сколько файлов и папок удалено.
    @discardableResult
    static func removePersonalData() -> Int {
        let fm = FileManager.default
        var removed = 0
        for url in UserDataPaths.personal where fm.fileExists(atPath: url.path) {
            if (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        // Что человек говорил помощнику и что тот сделал — тоже личное. Журнал держит строки в памяти, поэтому стирает сам.
        if AIActionLog.shared.removeAll() { removed += 1 }
        return removed
    }
}

// MARK: Журнал: какой объект что создал

struct DataLedgerEntry: Codable, Hashable, Sendable {
    var kind: UserDataKind
    var key: String
    var project: UUID
    var at: Date
}

/// Пишется в момент сохранения (прогулка, 360°, файл, дизайн…): какой объект был открыт. При удалении объекта по нему
/// находится всё, что сделано в нём, даже если ключ не выводится из комнат (дизайн комнаты с тех пор поменялся).
/// Здесь же — «скрытые»: то, что нельзя стереть с iPhone (скан дома на сервере), но человек удалил — в списках не показываем.
enum DataLedger {
    static var fileOverride: URL?
    private static let lock = NSLock()
    private static var cache: State?

    private struct State: Codable {
        var entries: [DataLedgerEntry] = []
        var hidden: [String] = []

        init() {}

        private struct Soft: Decodable {
            let entry: DataLedgerEntry?
            init(from decoder: Decoder) throws { entry = try? DataLedgerEntry(from: decoder) }
        }

        /// Запись незнакомого вида (журнал от новой версии) — не повод забыть хозяев всего остального.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            entries = ((try? c.decode([Soft].self, forKey: .entries)) ?? []).compactMap(\.entry)
            hidden = (try? c.decode([String].self, forKey: .hidden)) ?? []
        }
    }

    private static var fileURL: URL {
        fileOverride ?? UserDataPaths.base.appendingPathComponent("DataLedger.json")
    }

    /// Открытый объект (AppStore держит его id в UserDefaults — читается с любого потока).
    static var currentProject: UUID? {
        UserDefaults.standard.string(forKey: "activeProjectID").flatMap(UUID.init(uuidString:))
    }

    /// Записать: `key` вида `kind` сделан в объекте `project` (по умолчанию — в открытом).
    static func record(_ kind: UserDataKind, key: String, project: UUID? = nil, at date: Date = Date()) {
        guard let owner = project ?? currentProject, !key.isEmpty else { return }
        mutate { state in
            state.entries.removeAll { $0.kind == kind && $0.key == key }
            state.entries.append(DataLedgerEntry(kind: kind, key: key, project: owner, at: date))
        }
    }

    static func entries() -> [DataLedgerEntry] { read().entries }
    static func entries(project: UUID) -> [DataLedgerEntry] { read().entries.filter { $0.project == project } }
    static func project(of kind: UserDataKind, key: String) -> UUID? { read().entries.last { $0.kind == kind && $0.key == key }?.project }

    static func forget(_ kind: UserDataKind, key: String) { mutate { $0.entries.removeAll { $0.kind == kind && $0.key == key } } }
    static func forget(project: UUID) { mutate { $0.entries.removeAll { $0.project == project } } }

    /// Сделанное переехало в другой объект: эти записи — теперь его.
    static func move(_ list: [DataLedgerEntry], to project: UUID) {
        guard !list.isEmpty else { return }
        let ids = Set(list.map { $0.kind.rawValue + ":" + $0.key })
        mutate { state in
            for index in state.entries.indices where ids.contains(state.entries[index].kind.rawValue + ":" + state.entries[index].key) { state.entries[index].project = project }
        }
    }

    /// Удалено человеком, но живёт не на iPhone — не показывать.
    static func hide(_ kind: UserDataKind, key: String) {
        let id = kind.rawValue + ":" + key
        mutate { if !$0.hidden.contains(id) { $0.hidden.append(id) } }
    }
    /// Удаление не удалось довести (нет связи, оплаченное не скачано) — снова показывать.
    static func unhide(_ kind: UserDataKind, key: String) { mutate { $0.hidden.removeAll { $0 == kind.rawValue + ":" + key } } }
    static func isHidden(_ kind: UserDataKind, key: String) -> Bool { read().hidden.contains(kind.rawValue + ":" + key) }
    static func hiddenKeys(_ kind: UserDataKind) -> Set<String> {
        let prefix = kind.rawValue + ":"
        return Set(read().hidden.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    /// Для тестов: забыть кэш (после смены файла).
    static func reset() { lock.lock(); cache = nil; lock.unlock() }

    private static func read() -> State {
        lock.lock(); defer { lock.unlock() }
        return load()
    }

    private static func mutate(_ change: (inout State) -> Void) {
        lock.lock(); defer { lock.unlock() }
        // Журнал есть, а прочитать его пока нельзя (iPhone ещё не разблокировали) — пустой поверх не пишем.
        guard cache != nil || !StoreFiles.isClosed(fileURL) else { return }
        var state = load()
        change(&state)
        cache = state
        if let data = try? JSONEncoder().encode(state) {
            try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// Под замком.
    private static func load() -> State {
        if let cache { return cache }
        guard !StoreFiles.isClosed(fileURL) else { return State() }
        let state = StoreFiles.value(State.self, at: fileURL) ?? State()
        cache = state
        return state
    }
}

// MARK: Что удалить

/// Один элемент на удаление.
struct DeletionTarget: Hashable, Sendable {
    var kind: UserDataKind
    var key: String
    /// Подпись в архиве «Оплаченные».
    var title: String

    var archiveKind: String? { kind.archiveKind(key: key) }
    var paid: Bool { archiveKind != nil }
    var paths: [URL] { UserDataPaths.paths(kind, key: key) }
    var exists: Bool { UserDataPaths.exists(kind, key: key) }
    /// Не стирается с iPhone, а скрывается (скан дома на сервере).
    var hides: Bool { kind == .houseScan }
}

/// Всё, что известно об объекте: из его рабочего места, связей и журнала. Собирает приложение (DataDeletion+App).
struct ProjectFootprint: Sendable {
    var id: UUID
    var name: String
    var planIDs: [UUID] = []
    var proposalIDs: [UUID] = []
    var roomScanFiles: [String] = []
    var photoFiles: [String] = []
    /// Ключи прогулок и 360°, выведенные из комнат объекта (старые данные без записи в журнале).
    var walkKeys: [String] = []
    var live360Keys: [String] = []
    /// Связи «В объект» (ObjectLinks): kind — rawValue (houseScan, docEstimate, calculation, picture, photoScan).
    var links: [Link] = []
    var ledger: [DataLedgerEntry] = []
    /// Не файлы: задачи, записи дневника, статьи бюджета с суммами, расчёты.
    var tasks = 0
    var diary = 0
    var budget = 0
    var calculations = 0

    struct Link: Hashable, Sendable {
        var kind: String
        var id: String
        var title: String
    }
}

/// Сводка для листа подтверждения.
struct DeletionSummary: Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        var group: DeletionGroup
        var count: Int
        var id: String { group.rawValue }
    }
    var name: String
    var rows: [Row]
    /// Сколько оплаченных результатов уйдёт в «Оплаченные».
    var paid: Int
    var isEmpty: Bool { rows.isEmpty }
}

/// Итог удаления.
struct DeletionReport: Equatable, Sendable {
    var removed = 0
    var archived = 0
    /// Что легло в «Оплаченные» (PaidArchiveItem.id): удаление отменили — оттуда его убирают.
    var archiveIDs: [String] = []
}

enum DataDeletion {
    /// Что‑то удалено: спискам и главной — перечитать.
    static let changed = Notification.Name("UserDataDeleted")
    /// Одной строкой в подтверждениях удаления — что станет с оплаченным (русский ключ).
    static let paidStays = "Оплаченное не пропадёт: оно останется в «Кредитах», в списке «Удалённые»."

    /// Ключ фото‑тура по комнатам (id, последняя концепция, время правки): новый дизайн — новый тур.
    /// Тот же расчёт, что у PhotoTourStore.key — он вызывает этот.
    static func walkKey(_ rooms: [(id: UUID, proposal: UUID?, edited: Date)]) -> String {
        let text = rooms.map { "\($0.id.uuidString):\($0.proposal?.uuidString ?? "-"):\(Int($0.edited.timeIntervalSince1970))" }.joined(separator: "|")
        var hash: UInt64 = 1469598103934665603
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return String(hash, radix: 36)
    }

    /// Всё, что удалить вместе с объектом (без повторов; только то, что есть на диске, и скан дома — скрыть).
    static func targets(_ f: ProjectFootprint) -> [DeletionTarget] {
        var out: [DeletionTarget] = []
        var seen = Set<String>()
        func add(_ kind: UserDataKind, _ key: String, _ title: String) {
            guard !key.isEmpty, seen.insert(kind.rawValue + ":" + key).inserted else { return }
            out.append(DeletionTarget(kind: kind, key: key, title: title))
        }
        let name = f.name
        for id in f.planIDs {
            for key in UserDataPaths.roomLooks(id) { add(.roomLook, key, "Отделка · " + name) }
            let prices = SavedResultKind.prices.key(id)
            add(.savedResult, prices, title(.savedResult, key: prices, name: name))
        }
        for id in f.proposalIDs {
            add(.studioRender, id.uuidString, "Рендеры · " + name)
            add(.presentation, id.uuidString, "Презентация · " + name)
            add(.marketEstimate, id.uuidString, "Цена этого дизайна · " + name)
        }
        for file in f.roomScanFiles { add(.roomScan, file, name) }
        for file in f.photoFiles { add(.projectPhoto, file, name) }
        for key in f.walkKeys { add(.walk, key, "Прогулка · " + name) }
        for key in f.live360Keys { add(.live360, key, "Рендер 360° · " + name) }
        for link in f.links {
            switch link.kind {
            case "picture": add(.objectPicture, link.id, link.title)
            case "photoScan": add(.photoScan, link.id, link.title)
            case "docEstimate": add(.docEstimate, link.id, link.title)
            case "houseScan": add(.houseScan, link.id, link.title)
            default: break      // расчёты — не файлы, их убирает приложение
            }
        }
        for entry in f.ledger.sorted(by: { $0.at < $1.at }) { add(entry.kind, entry.key, title(entry.kind, key: entry.key, name: name)) }
        return out.filter { $0.hides || $0.exists }
    }

    /// Подпись в архиве по виду.
    static func title(_ kind: UserDataKind, key: String = "", name: String) -> String {
        switch kind {
        case .savedResult:
            return (SavedResultKind(key: key) ?? .prices).title + " · " + name
        case .walk: return "Прогулка · " + name
        case .live360: return "Рендер 360° · " + name
        case .myFile: return "Файл · " + name
        case .photoDesign: return "Дизайн по фото · " + name
        case .photoScan: return "3D‑скан · " + name
        case .docEstimate: return "Смета · " + name
        case .houseScan: return "Макет дома · " + name
        case .panorama: return "Панорама · " + name
        default: return name
        }
    }

    /// Сводка: строки по группам (пустые не показываются) и сколько оплаченного уйдёт в архив.
    static func summary(_ f: ProjectFootprint, targets: [DeletionTarget]) -> DeletionSummary {
        var counts: [DeletionGroup: Int] = [:]
        counts[.rooms] = f.planIDs.count
        counts[.estimates] = f.calculations
        counts[.work] = f.tasks + f.diary + f.budget
        for target in targets where target.kind != .roomScan {
            counts[target.kind.group(key: target.key), default: 0] += 1
        }
        let rows = DeletionGroup.allCases.compactMap { group -> DeletionSummary.Row? in
            let count = counts[group] ?? 0
            return count > 0 ? DeletionSummary.Row(group: group, count: count) : nil
        }
        let paid = targets.filter { $0.paid && !UserDataPaths.paidFiles($0.kind, key: $0.key).isEmpty }.count
        return DeletionSummary(name: f.name, rows: rows, paid: paid)
    }

    /// Удалить: оплаченное — в архив (файлы переносятся, это быстро), остальное — стереть; журнал забывает ключ.
    /// Работает с диском — зовите не с главного потока, если элементов много.
    @discardableResult
    static func execute(_ targets: [DeletionTarget], projectName: String?) -> DeletionReport {
        var report = DeletionReport()
        let fm = FileManager.default
        for target in targets {
            var removed = target.exists
            if let kind = target.archiveKind {
                let files = UserDataPaths.paidFiles(target.kind, key: target.key)
                if !files.isEmpty,
                   let item = PaidArchive.keep(kind: kind, title: target.title, ref: target.kind.archiveRef(key: target.key), files: files,
                                               projectName: projectName, move: true) {
                    report.archived += 1
                    report.archiveIDs.append(item.id)
                }
            }
            for path in target.paths where fm.fileExists(atPath: path.path) { try? fm.removeItem(at: path) }
            if target.hides { DataLedger.hide(target.kind, key: target.key); removed = true }
            if removed { report.removed += 1 }
            DataLedger.forget(target.kind, key: target.key)
        }
        return report
    }

    /// Что сохранено по одной комнате: примерка отделки, цены материалов, рендеры, презентации и рыночные сметы её вариантов,
    /// 3D‑модель скана, прогулки и 360°.
    static func roomTargets(_ id: UUID, name: String, proposals: [UUID], modelFile: String?, scanFolder: String?,
                            walks: [String], live360: [String]) -> [DeletionTarget] {
        var targets = UserDataPaths.roomLooks(id).map { DeletionTarget(kind: .roomLook, key: $0, title: "Отделка · " + name) }
        for proposal in proposals {
            targets.append(DeletionTarget(kind: .studioRender, key: proposal.uuidString, title: "Рендеры · " + name))
            targets.append(DeletionTarget(kind: .presentation, key: proposal.uuidString, title: "Презентация · " + name))
            targets.append(DeletionTarget(kind: .marketEstimate, key: proposal.uuidString, title: "Цена этого дизайна · " + name))
        }
        let prices = SavedResultKind.prices.key(id)
        targets.append(DeletionTarget(kind: .savedResult, key: prices, title: title(.savedResult, key: prices, name: name)))
        if let modelFile { targets.append(DeletionTarget(kind: .roomScan, key: modelFile, title: name)) }
        if let scanFolder { targets.append(DeletionTarget(kind: .roomScan, key: scanFolder, title: "3D‑модель · " + name)) }
        targets += walks.map { DeletionTarget(kind: .walk, key: $0, title: "Прогулка · " + name) }
        targets += live360.map { DeletionTarget(kind: .live360, key: $0, title: "Рендер 360° · " + name) }
        return targets
    }

    /// Один элемент из списка (прогулка, файл, дизайн…): оплаченное — в архив, остальное — стереть.
    @discardableResult
    static func remove(_ kind: UserDataKind, key: String, title: String) -> DeletionReport {
        execute([DeletionTarget(kind: kind, key: key, title: title)], projectName: nil)
    }

    /// Ключи UserDefaults объекта (лимит бюджета, купленное, приёмка, код совместного доступа и время его синхронизации,
    /// правки электрики и труб, подписи щитка на фото, какие чертежи ушли мастерам).
    static func defaultsKeys(project: UUID) -> [String] {
        let id = project.uuidString
        return ["objectBudgetLimit.\(id)", "purchaseBought.\(id)", "acceptance.\(id)", "objectShareCode.\(id)", "objectShareClosed.\(id)", "objectShareVersion.\(id)",
                "objectShareSynced.\(id)", "engineering.\(id)", "panelShot.\(id)", "drawings.sent.\(id)"]
    }

    /// Ключи UserDefaults комнаты (расчёт материалов).
    static func defaultsKeys(plan: UUID) -> [String] { ["roomWorks.\(plan.uuidString)"] }
}
