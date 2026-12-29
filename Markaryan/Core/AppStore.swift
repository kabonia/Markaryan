import SwiftUI
import Combine
import UIKit
import UserNotifications

/// Резервная копия объекта — один файл «.smetapro» (JSON): объект целиком, его фото, сканы комнат и список покупок.
/// Открывается на любом iPhone новым объектом (AppStore.importBackup); ничего существующего не перезаписывает.
struct SmetaProBackup: Codable {
    static let currentVersion = 1
    static let fileExtension = "smetapro"
    /// Тип файла объявлен в Info.plist (UTExportedTypeDeclarations).
    static let typeIdentifier = "com.sochiart.markaryan.backup"
    /// Сколько байт фото и сканов кладём в копию: файл больше не открылся бы на iPhone с малой памятью.
    static let fileBudget = 150_000_000

    var version: Int
    var exportedAt: Date
    var appVersion: String
    var workspace: ProjectWorkspace
    /// Фото объекта: имя файла → содержимое (в JSON — base64).
    var photos: [String: Data]
    /// Сканы комнат (3D‑модели): имя файла → содержимое.
    var scans: [String: Data]
    /// Список покупок объекта (JSON ShoppingList), если он есть.
    var shopping: Data?

    enum CodingKeys: String, CodingKey { case version, exportedAt, appVersion, workspace, photos, scans, shopping }

    enum Failure: LocalizedError {
        case notFound, damaged, newer
        var errorDescription: String? {
            switch self {
            case .notFound: return "Объект не найден.".tr
            case .damaged, .newer: return "Файл повреждён или создан более новой версией СтройПлан 3D".tr
            }
        }
    }

    /// Готовый файл: где лежит, сколько весит и сколько файлов не поместилось (они остаются на iPhone).
    struct Export: Identifiable {
        var url: URL
        var bytes: Int
        var skipped: Int
        var id: String { url.path }
    }

    /// Распакованная копия: объект и новые имена записанных файлов (имя в копии → имя на этом iPhone).
    struct Unpacked {
        var workspace: ProjectWorkspace
        var photos: [String: String]
        var scans: [String: String]
        var shopping: Data?
    }

    /// Собрать и записать файл копии (на любом потоке).
    static func write(_ workspace: ProjectWorkspace, photoFolder: URL, scanFolder: URL) throws -> Export {
        var budget = fileBudget
        var skipped = 0
        var photos: [String: Data] = [:]
        // Новые фото — первыми: если всё не помещается, в копии остаются последние.
        for photo in workspace.projectPhotos.sorted(by: { $0.createdAt > $1.createdAt }) {
            guard let data = try? Data(contentsOf: photoFolder.appendingPathComponent(photo.filename)) else { continue }
            guard data.count <= budget else { skipped += 1; continue }
            photos[photo.filename] = data
            budget -= data.count
        }
        var scans: [String: Data] = [:]
        for plan in workspace.scannedPlans {
            guard let file = plan.modelFilename, scans[file] == nil,
                  let data = try? Data(contentsOf: scanFolder.appendingPathComponent(file)) else { continue }
            guard data.count <= budget else { skipped += 1; continue }
            scans[file] = data
            budget -= data.count
        }
        let shopping = try? Data(contentsOf: ShoppingListStore().url(for: workspace.id.uuidString))
        var backup = SmetaProBackup(version: currentVersion, exportedAt: Date(), appVersion: Brand.appVersion, workspace: workspace,
                                    photos: photos, scans: scans, shopping: shopping)
        let data: Data
        do { data = try JSONEncoder().encode(backup) } catch {
            // Число, которого не бывает, — только в самом объекте: чистим его, а не файл со всеми фото.
            guard let clean = StoreFiles.encode(workspace).flatMap({ try? JSONDecoder().decode(ProjectWorkspace.self, from: $0) }) else { throw error }
            backup.workspace = clean
            data = try JSONEncoder().encode(backup)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Backup", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = workspace.displayName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = folder.appendingPathComponent(name + "." + fileExtension)
        try data.write(to: url, options: .atomic)
        return Export(url: url, bytes: data.count, skipped: skipped)
    }

    /// Прочитать файл копии и записать его фото и сканы под новыми именами (на любом потоке).
    /// Имена из файла — только ключи: путь каждого нового файла строится заново.
    static func unpack(_ url: URL, photoFolder: URL, scanFolder: URL) throws -> Unpacked {
        guard let data = try? Data(contentsOf: url) else { throw Failure.damaged }
        let backup: SmetaProBackup
        do {
            backup = try JSONDecoder().decode(SmetaProBackup.self, from: data)
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.damaged
        }
        var photos: [String: String] = [:]
        for (old, content) in backup.photos {
            let name = "project-\(UUID().uuidString).jpg"
            if (try? content.write(to: photoFolder.appendingPathComponent(name), options: [.atomic, .completeFileProtection])) != nil { photos[old] = name }
        }
        var scans: [String: String] = [:]
        for (old, content) in backup.scans {
            let ext = (old as NSString).pathExtension.filter { $0.isLetter || $0.isNumber }
            let name = "restored-\(UUID().uuidString)" + (ext.isEmpty ? "" : "." + ext)
            if (try? content.write(to: scanFolder.appendingPathComponent(name), options: [.atomic, .completeFileProtection])) != nil { scans[old] = name }
        }
        return Unpacked(workspace: backup.workspace, photos: photos, scans: scans, shopping: backup.shopping)
    }
}

extension SmetaProBackup {
    /// Версия новее этой программы — понятная ошибка; повреждённые фото, сканы и список не мешают восстановить объект.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = (try? c.decode(Int.self, forKey: .version)) ?? 0
        guard version >= 1 else { throw Failure.damaged }
        guard version <= Self.currentVersion else { throw Failure.newer }
        self.version = version
        exportedAt = (try? c.decode(Date.self, forKey: .exportedAt)) ?? Date()
        appVersion = (try? c.decode(String.self, forKey: .appVersion)) ?? ""
        workspace = try c.decode(ProjectWorkspace.self, forKey: .workspace)
        photos = (try? c.decode([String: Data].self, forKey: .photos)) ?? [:]
        scans = (try? c.decode([String: Data].self, forKey: .scans)) ?? [:]
        shopping = (try? c.decodeIfPresent(Data.self, forKey: .shopping)) ?? nil
    }
}

@MainActor final class AppStore: ObservableObject {
    /// Одно хранилище на процесс: приложение и Siri («Команды») работают с ним же. Раньше Siri, поднявшая приложение
    /// в фоне, создавала своё AppStore, а потом экран — второе: отложенная запись одного могла затереть правки другого.
    static func main() -> AppStore {
        if let existing = mainInstance { return existing }
        QAPerf.mark("store_init")
        let store = AppStore()
        QAPerf.mark("store_init_done")
        mainInstance = store
        return store
    }
    private static var mainInstance: AppStore?
    /// Уже открытое хранилище (Siri подняла приложение раньше экрана); nil — данные ещё не читали.
    static var opened: AppStore? { mainInstance }

    /// «Пример»: всё только в памяти и во временной папке. Ни файлов и настроек человека, ни сервера, ни напоминаний такое хранилище
    /// не касается (Core/ExampleHouse.swift).
    let isExample: Bool

    static let productionServerURL = "https://pastura.2-26-100-30.sslip.io"
    @Published var tab = 0 { didSet { if tab != oldValue { QAPerf.step("tab \(tab)") } } }
    @Published var favorites: Set<String> = [] { didSet { scheduleSave(favorites, key: "favorites") } }
    @Published var calculations: [SavedCalculation] = [] { didSet { scheduleSave(calculations, key: "calculations") } }
    @Published private(set) var projectWorkspaces: [ProjectWorkspace] = []
    @Published private(set) var activeProjectID: UUID?
    // Поля открытого объекта: на диск уходят вместе с ним (`persistActiveWorkspace`).
    @Published var passport = ObjectPassport() { didSet { persistActiveWorkspace(); kindDataChanged() } }
    @Published var checklistDone: Set<String> = [] { didSet { persistActiveWorkspace() } }
    @Published var diary: [DiaryEntry] = [] { didSet { persistActiveWorkspace() } }
    @Published var milestones: [ProjectMilestone] = ProjectMilestone.defaults { didSet { persistActiveWorkspace() } }
    @Published var budgetItems: [ProjectBudgetItem] = ProjectBudgetItem.defaults { didSet { persistActiveWorkspace() } }
    @Published var projectPhotos: [ProjectPhoto] = [] { didSet { persistActiveWorkspace() } }
    @Published var projectTasks: [ProjectTask] = [] {
        didSet {
            persistActiveWorkspace()
            // Разрешение на уведомления спрашиваем, только когда человек сам поставил или поменял срок задачи,
            // а не при запуске (раньше системный вопрос всплывал поверх «Проекта» через 1,5 с без объяснения).
            if !isRestoringWorkspace, !isExample {
                let before = Dictionary(oldValue.map { ($0.id, [$0.dueDate, $0.remindAt]) }, uniquingKeysWith: { first, _ in first })
                if projectTasks.contains(where: { ($0.dueDate ?? $0.remindAt) != nil && $0.status != .done && before[$0.id] != [$0.dueDate, $0.remindAt] }) {
                    TaskReminders.askIfNeeded()
                }
            }
        }
    }
    @Published var lastInputs: [String: [String: String]] = [:] { didSet { scheduleSave(lastInputs, key: "lastInputs") } }
    @Published var floorPlans: [FloorPlan] = [] {
        didSet {
            if !isRestoringWorkspace { plansDirty = true }
            persistActiveWorkspace(); kindDataChanged()
        }
    }
    /// Команда открытого объекта: прораб, дизайнер, мастера, магазины, УК (хранится в ProjectWorkspace.team).
    @Published var projectTeam: [ObjectTeamMember] = [] {
        didSet {
            persistActiveWorkspace()
            if !isRestoringWorkspace { followTeam(from: oldValue) }
            // Участника переименовали — новое имя и в его работах с замечаниями (`ObjectWorks.namePeople`).
            if !isRestoringWorkspace, Self.names(of: oldValue) != Self.names(of: projectTeam) { updateWorks { _ in } }
        }
    }
    /// Plan to open right after a scan or AR contour is saved.
    @Published var planToOpen: FloorPlan.ID?
    /// An apartment to show after a multi-room scan.
    @Published var apartmentToOpen: UUID?
    @Published var showRoomScan = false
    /// «Дом снаружи» → «Скан дома».
    @Published var showHouseScan = false
    // AI engine: Claude directly (key in Keychain) or the app's server.
    @Published var aiPreference: AIPreference = .auto { didSet { UserDefaults.standard.set(aiPreference.rawValue, forKey: "aiPreference") } }
    @Published var claudeModel: ClaudeModel = .sonnet { didSet { UserDefaults.standard.set(claudeModel.rawValue, forKey: "claudeModel") } }
    /// Picked on the «Дизайн» step: the AI that designs and lays out the room, and the one that draws the 3D render.
    /// Модели ИИ не выбираются: под каждую задачу — лучшая по опыту (сервер держит порядок и запасные).
    let designModel: DesignModel = .standard
    let renderModel: RenderModel = .standard
    @Published private(set) var hasClaudeKey = false
    @Published var priceBook = PriceBook.default { didSet { scheduleSave(priceBook, key: "priceBook") } }
    @Published var priceServerURL = AppStore.productionServerURL { didSet { UserDefaults.standard.set(priceServerURL, forKey: "priceServerURL") } }
    @Published var priceSyncMessage: String?
    @Published var priceAlert: String? { didSet { UserDefaults.standard.set(priceAlert, forKey: "priceAlert") } }
    /// Что не записалось на iPhone (уже переведено): корень приложения показывает это сообщением и сразу гасит.
    @Published var storageError: String?
    /// Прошлая запись не удалась: следующая удачная уберёт сообщение.
    private var storageFailed = false
    @Published var arTransfer: ARTransfer?
    @Published var showAR = false
    @Published var lastPriceSync: Date? { didSet { UserDefaults.standard.set(lastPriceSync, forKey: "lastPriceSync") } }
    /// City for market prices and partner contractors.
    @Published var userRegion: UserRegion? { didSet { scheduleSave(userRegion, key: "userRegion"); publishObjectSetting() } }
    @Published var showRegionPicker = false
    @Published private(set) var regionDetecting = false
    @Published private(set) var locationDenied = false
    private let locationService = LocationService()
    /// Number of meaningful results (saved calculation, PDF, sent request). Used to ask for an App Store rating at a good moment.
    @Published private(set) var meaningfulActions = UserDefaults.standard.integer(forKey: "meaningfulActions")
    /// Отложенные записи: ключ → кодирование и запись (выполняются на `saveQueue`, не на главном потоке).
    private var pendingSaves: [String: () -> Bool] = [:]
    private var saveTask: Task<Void, Never>?
    /// Одна очередь на все записи: порядок записей одного ключа сохраняется.
    private let saveQueue = DispatchQueue(label: "smetapro.store.save", qos: .utility)
    private var isRestoringWorkspace = false
    /// Открытый объект на момент последних отметок правок (совместный доступ): с ним сравнивается следующая отметка.
    private var stampedWorkspace: ProjectWorkspace?
    /// Комнаты менялись после последней отметки.
    private var plansDirty = false
    private var stampTask: Task<Void, Never>?
    /// Фото, которые ещё пишутся на диск (`photosReady`).
    private var savingPhotos: [UUID: Task<Void, Never>] = [:]
    /// Тип объекта распознался заново (данные изменились): «Похоже, это дом — …». Показывает ObjectKindAskChip.
    @Published var kindNotice: String?
    private var kindRefreshTask: Task<Void, Never>?
    private var publishedSetting: ObjectSetting?

    /// Short timeouts: the app must never hang on a slow mobile network.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 130
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    init() {
        isExample = false
        load()
        // Студию могут открыть ссылкой сразу при запуске: сумма и там — по настройкам объекта, с черновыми работами.
        installPriceHooks()
        if StoreFiles.hasClosed { waitForData() } else { begin() }
    }

    init(example workspace: ProjectWorkspace, region: UserRegion?) {
        isExample = true
        projectWorkspaces = [workspace]
        activeProjectID = workspace.id
        userRegion = region
        restoreWorkspace(workspace)
    }

    /// Данные есть, но сейчас не читаются: iPhone включили и ещё не разблокировали, а приложение подняла iOS. В памяти пусто —
    /// ничего не сохраняем и не переносим (`StoreFiles.write` закрытое не трогает), а как только файлы откроются, читаем их снова.
    private func waitForData() {
        let center = NotificationCenter.default
        for name in [UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.didBecomeActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.readAgain() }
            }
        }
        // iPhone разблокирован, а файл всё равно не читается, — ждать нечего.
        if UIApplication.shared.isProtectedDataAvailable { readAgain() }
    }

    private func readAgain() {
        guard StoreFiles.hasClosed else { return }
        load()
        if StoreFiles.hasClosed, UIApplication.shared.isProtectedDataAvailable {
            // Испорченный файл откладываем целиком и работаем дальше: остальные данные из‑за него не пропадают.
            StoreFiles.setClosedAside()
            load()
            tellUnread()
        }
        installPriceHooks()
        if !StoreFiles.hasClosed { begin() }
    }

    private func tellUnread() {
        HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "storage.read", title: "Часть данных не прочиталась".tr,
                                           text: "Мы ничего не стёрли: файл отложен на этом iPhone. Напишите в поддержку — поможем его вернуть.".tr,
                                           buttons: [], at: Date()))
    }

    /// Прочитать данные. Отдельно от `init`: закрытые файлы читаются второй раз.
    private func load() {
        // Новая сборка поверх данных прежней: до любых переносов — копия того, что лежало.
        StoreFiles.snapshot(build: Brand.build, domain: Bundle.main.bundleIdentifier, documents: UserDataPaths.documents)
        // Присваивания ниже — чтение, а не правки: на диск их не возвращаем. Только то, что ещё лежит в настройках (прошлая запись
        // в файл не удалась), записываем в файл снова.
        defer { pendingSaves = StoreFiles.hasClosed ? [:] : pendingSaves.filter { UserDefaults.standard.object(forKey: $0.key) != nil } }
        favorites = SavedObjects.value("favorites") ?? []
        calculations = SavedObjects.list("calculations") ?? []
        // Рабочие места объектов — первыми: поля открытого объекта лежат в них. Отдельными файлами (`SavedObjects.single`) их держали
        // прежние версии: читаем, только пока рабочих мест ещё нет.
        let savedWorkspaces = SavedObjects.all()
        if savedWorkspaces.isEmpty {
            passport = SavedObjects.value("passport") ?? ObjectPassport()
            checklistDone = SavedObjects.value("checklistDone") ?? []
            diary = SavedObjects.list("diary") ?? []
            milestones = SavedObjects.list("milestones") ?? ProjectMilestone.defaults
            budgetItems = SavedObjects.list("budgetItems") ?? ProjectBudgetItem.defaults
            projectPhotos = SavedObjects.list("projectPhotos") ?? []
            projectTasks = SavedObjects.list("projectTasks") ?? []
            floorPlans = SavedObjects.list("floorPlans") ?? []
        }
        lastInputs = SavedObjects.value("lastInputs") ?? [:]
        aiPreference = AIPreference(rawValue: UserDefaults.standard.string(forKey: "aiPreference") ?? "") ?? .auto
        claudeModel = ClaudeModel(rawValue: UserDefaults.standard.string(forKey: "claudeModel") ?? "") ?? .sonnet
        UserDefaults.standard.removeObject(forKey: AIModelChoice.designKey)
        UserDefaults.standard.removeObject(forKey: AIModelChoice.renderKey)
        hasClaudeKey = ClaudeClient.currentKey != nil
        userRegion = SavedObjects.value("userRegion")
        priceBook = SavedObjects.value("priceBook") ?? .default
        // Prices saved by older versions came from the company price list: start from the base guide instead.
        if priceBook.coverage == nil { priceBook = .default }
        let savedServerURL = UserDefaults.standard.string(forKey: "priceServerURL")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        priceServerURL = savedServerURL.isEmpty ? Self.productionServerURL : savedServerURL
        priceAlert = UserDefaults.standard.string(forKey: "priceAlert")
        lastPriceSync = UserDefaults.standard.object(forKey: "lastPriceSync") as? Date
        HelperCenter.shared.store = self
        guard !StoreFiles.hasClosed else {
            // Показать нечего: одно пустое место в памяти; ни на диск, ни в настройки ничего не уходит.
            let blank = ProjectWorkspace()
            projectWorkspaces = [blank]
            activeProjectID = blank.id
            return
        }

        if !savedWorkspaces.isEmpty {
            projectWorkspaces = savedWorkspaces
            let selected = SavedObjects.active(savedWorkspaces, saved: UserDefaults.standard.string(forKey: "activeProjectID")) ?? savedWorkspaces[0]
            activeProjectID = selected.id
            restoreWorkspace(selected)
            UserDefaults.standard.set(selected.id.uuidString, forKey: "activeProjectID")
            SavedObjects.single.forEach(StoreFiles.remove)
        } else {
            // One-time migration: keep the user's existing single-object data as their first workspace.
            let first = ProjectWorkspace(
                passport: passport,
                checklistDone: checklistDone,
                diary: diary,
                milestones: milestones,
                budgetItems: budgetItems,
                projectPhotos: projectPhotos,
                floorPlans: floorPlans,
                tasks: projectTasks
            )
            projectWorkspaces = [first]
            activeProjectID = first.id
            UserDefaults.standard.set(first.id.uuidString, forKey: "activeProjectID")
            _ = StoreFiles.write(value: projectWorkspaces, key: "projectWorkspaces")
        }
    }

    /// Данные прочитаны: переносы из прежних версий и всё, что следит за объектами.
    private func begin() {
        // Запись не разобралась и пропущена: исходные данные лежат рядом, человек об этом знает.
        if StoreFiles.keptNow.contains(SavedObjects.key) || StoreFiles.keptNow.contains("calculations") { tellUnread() }
        migrateProjectKinds()
        migrateWorkspaceExtras()
        migrateAcceptance()
        ParcelStore.adoptShared(in: self)
        exchangeSharedObject()
        // Ответы мастеров по ссылке забираем сразу, а не когда откроют экран ссылки.
        CrewInbox.shared.start(self)
        Task { [weak self] in if let self { ContactFollower.start(self) } }
        NotificationCenter.default.addObserver(forName: ShoppingListStore.changed, object: nil, queue: .main) { [weak self] note in
            guard let key = note.object as? String else { return }
            Task { @MainActor in
                self?.shoppingChanged(key)
                self?.rebuildReminders()
            }
        }
        NotificationCenter.default.addObserver(forName: ShoppingListStore.received, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.rebuildReminders() }
        }
        // Напоминания и новости: пересборка после любой правки, вход и выход, фоновое обновление.
        NewsCenter.shared.start(self)
        Task { [weak self] in await self?.refreshAICapabilities() }
        watchConnection()
    }

    // MARK: Persistence (debounced: typing in a text field no longer re-encodes data on every keystroke)

    static func bundle<T: Decodable>(_ name: String) -> T where T: RangeReplaceableCollection {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(T.self, from: data) else { return T() }
        return value
    }
    /// Запомнить запись: JSON собирается и пишется позже и не на главном потоке (печать в паспорте не подтормаживает).
    private func scheduleSave<T: Encodable>(_ value: T, key: String) {
        guard !isExample else { return }
        pendingSaves[key] = Self.saveJob(value, key: key)
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.flush(wait: false)
        }
    }

    /// Кодирование и запись одного ключа — без обращения к AppStore, поэтому выполняется на любой очереди.
    nonisolated private static func saveJob<T: Encodable>(_ value: T, key: String) -> () -> Bool {
        let box = HouseBuildBox(value: value)
        return { StoreFiles.write(value: box.value, key: key) }
    }

    /// Записать всё отложенное. `wait` (по умолчанию — уход в фон, Siri, удаление объекта) — дождаться записи:
    /// данные уже на диске, когда iOS остановит приложение. Плановая запись после правок — без ожидания.
    func flush(wait: Bool = true) {
        if stampTask != nil { flushStamps() }
        saveTask?.cancel()
        saveTask = nil
        let jobs = Array(pendingSaves.values)
        pendingSaves.removeAll()
        guard !jobs.isEmpty else {
            if wait { saveQueue.sync {} }
            return
        }
        // Без вложенного `weak self` в @Sendable‑замыкании (ссылка на захваченную var — ошибка компиляции):
        // хранилище живёт всё время работы приложения.
        let failedBefore = storageFailed
        Self.run(jobs, on: saveQueue, wait: wait) { [self] ok in
            guard !ok || failedBefore else { return }
            Task { @MainActor in self.wrote(ok) }
        }
    }

    /// Запись не удалась — сообщение; удалась после неудачи — сообщение уходит само.
    private func wrote(_ ok: Bool) {
        storageFailed = !ok
        if ok { HelperCenter.shared.worked("storage") } else { storageError = "Не удалось сохранить изменения на устройстве.".tr }
    }

    nonisolated private static func run(_ jobs: [() -> Bool], on queue: DispatchQueue, wait: Bool, done: @escaping @Sendable (Bool) -> Void) {
        let box = HouseBuildBox(value: jobs)
        let work: @Sendable () -> Void = {
            var ok = true
            for job in box.value where !job() { ok = false }
            done(ok)
        }
        if wait { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    // MARK: Multiple project workspaces

    var activeWorkspace: ProjectWorkspace? {
        guard let activeProjectID else { return nil }
        return projectWorkspaces.first { $0.id == activeProjectID }
    }

    func selectProject(_ id: UUID) {
        guard !isExample, id != activeProjectID, let workspace = projectWorkspaces.first(where: { $0.id == id }) else { return }
        persistActiveWorkspace()
        flushStamps()
        activeProjectID = id
        UserDefaults.standard.set(id.uuidString, forKey: "activeProjectID")
        restoreWorkspace(workspace)
        Task { await ObjectSync.refresh(self) }
    }

    /// Сделать дело в его объекте, не уводя человека из открытого: «Отменить» возвращает запись туда, где она была. false — объекта
    /// больше нет.
    @discardableResult
    func inside(_ object: UUID?, _ work: () -> Void) -> Bool {
        guard let object, let home = activeProjectID, object != home else { work(); return true }
        guard projectWorkspaces.contains(where: { $0.id == object }) else { return false }
        selectProject(object)
        work()
        selectProject(home)
        return true
    }

    @discardableResult
    func createProject(name: String, address: String) -> UUID {
        createProject(name: name, address: address, kind: nil, floor: nil)
    }

    /// Новый объект с типом: выбран человеком (`kind`) или распознан по названию и адресу.
    @discardableResult
    func createProject(name: String, address: String, kind: ProjectKind?, floor: Int?) -> UUID {
        persistActiveWorkspace()
        // Правки прежнего объекта за последние полсекунды — отметить до переключения (совместный доступ).
        flushStamps()
        let workspace = Self.newWorkspace(name: name, address: address, kind: kind, floor: floor)
        projectWorkspaces.append(workspace)
        activeProjectID = workspace.id
        UserDefaults.standard.set(workspace.id.uuidString, forKey: "activeProjectID")
        restoreWorkspace(workspace)
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        return workspace.id
    }

    /// Новое рабочее место: имя, адрес, тип — и вехи со статьями бюджета по типу (его же берёт `startObject`).
    static func newWorkspace(name: String, address: String, kind: ProjectKind?, floor: Int?) -> ProjectWorkspace {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var passport = ObjectPassport()
        passport.name = clean.isEmpty ? "Новый объект" : clean
        passport.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        passport.floor = floor
        return typedWorkspace(passport, kind: kind)
    }

    // MARK: Совместный доступ: снимок и замена объекта целиком

    /// Текущее состояние объекта (с последними правками). Экрану, который только показывает, — `projectWorkspaces`: снимок
    /// может записать отметки, а запись во время отрисовки рисует экран заново.
    func workspaceSnapshot(_ id: UUID) -> ProjectWorkspace? {
        // Отметки правок — сейчас, а не через полсекунды: снимок уходит соавторам и сливается по ним.
        if id == activeProjectID, stampTask != nil { flushStamps() }
        var snapshot = projectWorkspaces.first { $0.id == id }
        snapshot?.shopping = ShoppingListStore().current(id.uuidString)
        return snapshot
    }

    /// Список закупки изменили на этом iPhone: отметка правки, чтобы общий объект ушёл соавторам вместе со списком.
    func shoppingChanged(_ projectKey: String) {
        guard let id = UUID(uuidString: projectKey), let index = projectWorkspaces.firstIndex(where: { $0.id == id }) else { return }
        // Объект только мой: отметка ни к чему, а копию в аккаунте обновить нужно.
        guard ObjectSync.code(id) != nil else { return ObjectSync.changed(self, object: id) }
        editObject(index) { $0.touch(ProjectWorkspace.SyncKey.shopping) }
    }

    /// Правка объекта по его месту в списке, открыт он или нет. Открытому отметки правок ставит `flushStamps`, закрытому они нужны
    /// сразу — иначе соавтор вернёт прежнее, — и отправить его больше некому.
    private func editObject(_ index: Int, plans: Bool = false, _ change: (inout ProjectWorkspace) -> Void) {
        let old = projectWorkspaces[index], isOpen = old.id == activeProjectID
        var next = old
        change(&next)
        if !isOpen { next.recordChanges(from: old, plansChanged: plans) }
        projectWorkspaces[index] = next
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        if isOpen { scheduleStamps() } else if !isExample, next.stamps != old.stamps || next.deletedIDs != old.deletedIDs { ObjectSync.changed(self, object: old.id) }
    }

    /// Объект пришёл с сервера (правки другого человека): заменить и, если он открыт, показать. `own` — его целиком поправили здесь
    /// (перенос комнаты, новое имя), отметки уже стоят: отправить остальным.
    func replaceWorkspace(_ workspace: ProjectWorkspace, own: Bool = false) {
        var workspace = workspace
        // Список закупки — в свой файл; открытый экран перечитает его сам (`ShoppingListStore.received`).
        let shopping = workspace.shopping
        workspace.shopping = nil
        defer { if let shopping { ShoppingListStore().receive(shopping, for: workspace.id.uuidString) } }
        if workspace.passport.kind == nil {
            if let local = projectWorkspaces.first(where: { $0.id == workspace.id })?.passport, local.kind != nil {
                // Соавтор на старой версии не знает типа и теряет его при сохранении — оставляем наш тип и этаж.
                workspace.passport.kind = local.kind
                workspace.passport.kindSource = local.kindSource
                workspace.passport.kindConfidence = local.kindConfidence
                workspace.passport.kindAsked = local.kindAsked
                workspace.passport.kindAskShown = local.kindAskShown
                workspace.passport.floor = local.floor
                workspace.passport.floorsInBuilding = local.floorsInBuilding
                workspace.passport.outlook = local.outlook
            } else {
                workspace.passport = detectedPassport(workspace)
            }
        } else if workspace.passport.kindConfidence == nil {
            // Уверенность в типе не приходит (`ObjectSync.payload`): без неё спросили бы «Это квартира или дом?».
            workspace.passport.kindConfidence = detectedPassport(workspace).kindConfidence
        }
        if let index = projectWorkspaces.firstIndex(where: { $0.id == workspace.id }) {
            projectWorkspaces[index] = workspace
        } else {
            projectWorkspaces.append(workspace)
        }
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        // «Мой бюджет» соавтора — и в копию для Siri и Live Activity (ObjectBudget читает UserDefaults).
        if let limit = workspace.budgetLimit { ObjectBudget.setLimit(limit, for: workspace.id) }
        // Работы комнат соавтора — и в копию UserDefaults, которую ещё читают экраны на один выпуск (список покупок).
        mirrorRoomWorks(workspace)
        if workspace.id == activeProjectID { restoreWorkspace(workspace) }
        if own, !isExample { ObjectSync.changed(self, object: workspace.id) }
    }

    // MARK: Объекты по желанию: работа «без объекта», перенос в объект, удаление

    /// Рабочее место «Без объекта»: всё, что сделано с главной, пока объект не выбран.
    static let looseWorkID = UUID(uuidString: "00000000-0000-4000-8000-0000000000AA")!
    /// Настоящие объекты (без «Без объекта»).
    var objects: [ProjectWorkspace] { projectWorkspaces.filter { $0.id != Self.looseWorkID } }
    var inObject: Bool { activeProjectID != Self.looseWorkID }

    /// Работать без объекта: результаты сохраняются в «Без объекта», их можно потом перенести в любой объект.
    func workWithoutObject() {
        if !projectWorkspaces.contains(where: { $0.id == Self.looseWorkID }) {
            persistActiveWorkspace()
            var passport = ObjectPassport()
            passport.name = "Без объекта"
            projectWorkspaces.append(ProjectWorkspace(id: Self.looseWorkID, passport: passport, milestones: [], budgetItems: []))
            scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        }
        selectProject(Self.looseWorkID)
    }

    /// Новый объект без переключения на него (для «Сохранить в новый объект»).
    @discardableResult
    func addObject(name: String, kind: ProjectKind? = nil) -> UUID {
        persistActiveWorkspace()
        var passport = ObjectPassport()
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        passport.name = clean.isEmpty ? "Новый объект" : clean
        let workspace = Self.typedWorkspace(passport, kind: kind)
        projectWorkspaces.append(workspace)
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        return workspace.id
    }

    /// Удалить объект целиком — «удалил, значит удалил»: комнаты, рендеры, прогулки, 360°, дизайны, сметы, расчёты, сканы,
    /// фото, бюджет и задачи; с главной, из «Недавних», списков и экрана блокировки. Оплаченное уходит в «Оплаченные»
    /// (Профиль → История кредитов). Каскад — DataDeletionCenter.purge.
    func deleteObject(_ id: UUID) {
        guard id != Self.looseWorkID, let target = workspaceSnapshot(id) else { return }
        leaveObject(id)
        DataDeletionCenter.purge(target, store: self)
        RoomRenderJobs.shared.stop(in: target.floorPlans)
        projectWorkspaces.removeAll { $0.id == id }
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        flush()
        BudgetActivityCenter.shared.refresh()
    }

    func objectName(_ id: UUID?) -> String? {
        guard let id, id != Self.looseWorkID else { return nil }
        let name = projectWorkspaces.first { $0.id == id }?.passport.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty || name == "Мой объект" ? "Мой объект".tr : (name == "Новый объект" ? name.tr : name)
    }

    private func restoreWorkspace(_ workspace: ProjectWorkspace) {
        isRestoringWorkspace = true
        passport = workspace.passport
        checklistDone = workspace.checklistDone
        diary = workspace.diary
        milestones = workspace.milestones
        budgetItems = workspace.budgetItems
        projectPhotos = workspace.projectPhotos
        floorPlans = workspace.floorPlans
        projectTasks = workspace.tasks
        projectTeam = workspace.team ?? []
        isRestoringWorkspace = false
        // Отметки правок считаются от этого состояния: пришедшее с сервера или открытое — не «наши правки».
        stampTask?.cancel()
        stampTask = nil
        stampedWorkspace = projectWorkspaces.first { $0.id == workspace.id } ?? workspace
        plansDirty = false
        kindNotice = nil
        publishObjectSetting()
        scheduleKindRefresh()
    }

    /// Поля открытого объекта (паспорт, комнаты, задачи, команда…) — в его рабочее место. Остальное (цены объекта,
    /// «Мой бюджет», работы комнат, отметки совместного доступа) остаётся как было: собираем от сохранённого объекта.
    private func persistActiveWorkspace() {
        guard !isRestoringWorkspace, let activeProjectID,
              let index = projectWorkspaces.firstIndex(where: { $0.id == activeProjectID }) else { return }
        var workspace = projectWorkspaces[index]
        workspace.passport = passport
        workspace.checklistDone = checklistDone
        workspace.diary = diary
        workspace.milestones = milestones
        workspace.budgetItems = budgetItems
        workspace.projectPhotos = projectPhotos
        workspace.floorPlans = floorPlans
        workspace.tasks = projectTasks
        workspace.team = projectTeam.isEmpty && workspace.team == nil ? nil : projectTeam
        projectWorkspaces[index] = workspace
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        scheduleStamps()
    }

    // MARK: Совместный доступ: отметки правок (кто и когда менял позицию, что удалили)

    private func scheduleStamps() {
        stampTask?.cancel()
        stampTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.flushStamps()
        }
    }

    /// Что изменилось в открытом объекте с прошлой отметки: новые и изменённые позиции получают время правки,
    /// удалённые — «надгробие». По ним совместный доступ сливает правки без потерь (ProjectWorkspace.merged).
    private func flushStamps() {
        stampTask?.cancel()
        stampTask = nil
        guard let activeProjectID, let index = projectWorkspaces.firstIndex(where: { $0.id == activeProjectID }) else { return }
        let current = projectWorkspaces[index]
        guard let old = stampedWorkspace, old.id == activeProjectID else {
            stampedWorkspace = current
            plansDirty = false
            return
        }
        var next = current
        next.recordChanges(from: old, plansChanged: plansDirty)
        plansDirty = false
        if next.stamps != current.stamps || next.deletedIDs != current.deletedIDs || next.roomWorks != current.roomWorks {
            projectWorkspaces[index] = next
            scheduleSave(projectWorkspaces, key: "projectWorkspaces")
            if !isExample { ObjectSync.changed(self) }
        }
        stampedWorkspace = next
    }

    // MARK: Тип объекта: квартира, дом, помещение (Core/ProjectKind.swift)

    /// Тип активного объекта: выбранный или распознанный.
    var objectKind: ProjectKind { passport.kind ?? kindGuess.kind }

    /// Распознавание по данным активного объекта (выбор человека — сразу с уверенностью 1).
    /// Неуверенно — дом (как было до типов), чтобы не спрятать участок и фасад; чип спросит.
    var kindGuess: ProjectKindGuess {
        ProjectKindDetector.detectKeepingHouse(kindSignals(passport: passport, plans: floorPlans, budget: budgetItems, id: activeProjectID))
    }

    /// Признаки типа любого объекта.
    func kindSignals(_ workspace: ProjectWorkspace) -> ProjectKindSignals {
        kindSignals(passport: workspace.passport, plans: workspace.floorPlans, budget: workspace.budgetItems, id: workspace.id)
    }

    private func kindSignals(passport: ObjectPassport, plans: [FloorPlan], budget: [ProjectBudgetItem], id: UUID?) -> ProjectKindSignals {
        let explicit = passport.kindSource?.isChoice == true ? passport.kind : nil
        let scans = id.map { ObjectLinks.shared.items(in: $0, kind: .houseScan).count } ?? 0
        let houseBudget = budget.contains { ProjectKindSignals.isHouseBudgetLine($0.title) && ($0.planned > 0 || $0.actual > 0) }
        return ProjectKindSignals(plans: plans, explicit: explicit, name: passport.name, address: passport.address, notes: passport.notes,
                                  passportArea: passport.area, floor: passport.floor, houseScans: scans, houseBudget: houseBudget,
                                  onboarding: Self.onboardingKind)
    }

    /// Цель при первом запуске («Ремонт квартиры» / «Строю дом») — слабая подсказка.
    static var onboardingKind: ProjectKind? {
        switch OnboardingGoal.saved {
        case .some(.apartment): return .apartment
        case .some(.house): return .house
        default: return nil
        }
    }

    /// Новый объект: тип, этапы и бюджет по типу.
    private static func typedWorkspace(_ passport: ObjectPassport, kind: ProjectKind?) -> ProjectWorkspace {
        var passport = passport
        let guess = ProjectKindDetector.detectKeepingHouse(ProjectKindSignals(explicit: kind, name: passport.name, address: passport.address,
                                                                              floor: passport.floor, onboarding: onboardingKind))
        passport.kind = guess.kind
        passport.kindSource = kind == nil ? .detected : .user
        passport.kindConfidence = guess.confidence
        if kind != nil { passport.kindAsked = true }
        return ProjectWorkspace(passport: passport, milestones: ProjectMilestone.defaults(for: guess.kind),
                                budgetItems: ProjectBudgetItem.defaults(for: guess.kind))
    }

    /// Паспорт с распознанным типом (миграция, объект с сервера без типа).
    private func detectedPassport(_ workspace: ProjectWorkspace) -> ObjectPassport {
        var passport = workspace.passport
        let guess = ProjectKindDetector.detectKeepingHouse(kindSignals(workspace))
        passport.kind = guess.kind
        passport.kindSource = passport.kindSource ?? .detected
        passport.kindConfidence = guess.confidence
        return passport
    }

    /// Один раз после обновления (и для каждого объекта без типа): распознать тип, ничего не спрашивая.
    private func migrateProjectKinds() {
        var changed = false
        for index in projectWorkspaces.indices where projectWorkspaces[index].passport.kind == nil {
            projectWorkspaces[index].passport = detectedPassport(projectWorkspaces[index])
            changed = true
        }
        UserDefaults.standard.set(true, forKey: "projectKind.migrated.v1")
        if changed {
            scheduleSave(projectWorkspaces, key: "projectWorkspaces")
            if let active = activeWorkspace { restoreWorkspace(active) }
        }
        publishObjectSetting()
    }

    /// Человек (или голос, или онбординг) выбрал тип: больше не спрашиваем и не перезаписываем автоматикой.
    func setObjectKind(_ kind: ProjectKind, source: ProjectKindSource = .user, floor: Int? = nil) {
        let old = objectKind
        var next = passport
        next.kind = kind
        next.kindSource = source
        next.kindConfidence = 1
        next.kindAsked = true
        if let floor { next.floor = floor }
        passport = next
        kindNotice = nil
        // Тип угадан верно, а статьи остались от другого (объект создан раньше, чем спросили) — привести и их.
        if old != kind || kind.replaces(budgetItems.map(\.title)) { applyKindDefaults(kind) }
        publishObjectSetting()
    }

    /// Сменили тип: бюджет по умолчанию — только если в нём ещё нет ни одной суммы; веха «site» — по типу.
    private func applyKindDefaults(_ kind: ProjectKind) {
        guard inObject else { return }
        if !budgetItems.isEmpty, objectMoney.isEmpty, !budgetItems.contains(where: { $0.planned > 0 || $0.actual > 0 }) {
            budgetItems = ProjectBudgetItem.defaults(for: kind)
        }
        if let index = milestones.firstIndex(where: { $0.id == "site" }) {
            let site = kind.siteMilestone
            milestones[index] = ProjectMilestone(id: "site", title: site.title, subtitle: site.subtitle, completed: milestones[index].completed)
        }
    }

    /// Тип ещё не выбран, а по названию и сканам не ясен: «Весь дом» было бы догадкой.
    var isKindGuess: Bool {
        passport.kindSource == .detected && (passport.kindConfidence ?? 0) < ProjectKindDetector.sureThreshold
    }

    /// Объект целиком — его словом (русский ключ): «Вся квартира», «Весь дом», «Всё помещение»; тип не ясен — «Весь объект».
    var wholeTitle: String { isKindGuess ? "Весь объект" : objectKind.wholeTitle }

    /// Чип «Это квартира или дом?»: только в объекте, тип распознан неуверенно, ещё не отвечали.
    var shouldAskKind: Bool {
        inObject && isKindGuess && passport.kindAsked != true && (passport.kindAskShown ?? 0) < 2
    }

    /// Чип ушёл с экрана без ответа (засчитываем при уходе, чтобы второй показ не исчезал сразу):
    /// после двух таких показов больше не спрашиваем.
    func noteKindAskShown() {
        guard shouldAskKind else { return }
        var next = passport
        let shown = (next.kindAskShown ?? 0) + 1
        next.kindAskShown = shown
        if shown >= 2 { next.kindAsked = true }
        passport = next
    }

    /// Крестик на чипе — больше никогда.
    func dismissKindAsk() {
        var next = passport
        next.kindAsked = true
        passport = next
        kindNotice = nil
    }

    /// Данные объекта изменились: снимок для 3D сразу, распознанный тип — чуть позже (не на каждую букву).
    private func kindDataChanged() {
        guard !isRestoringWorkspace else { return }
        publishObjectSetting()
        scheduleKindRefresh()
    }

    /// Пересчитать распознанный тип чуть позже (обмер дома привязали, объект открыли, данные изменились).
    func scheduleKindRefresh() {
        guard passport.kindSource?.isChoice != true else { return }
        kindRefreshTask?.cancel()
        kindRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.refreshDetectedKind()
        }
    }

    /// Пересчёт распознанного типа: новый тип — если уверенность ≥ 0.75; в дом (он показывает больше: участок,
    /// фасад) — и по прямому признаку дома, например привязали макет дома. Выбор человека не трогаем.
    func refreshDetectedKind() {
        guard passport.kindSource?.isChoice != true else { return }
        let guess = kindGuess
        let old = passport.kind
        let reveal = guess.kind == .house && old != .house
        if old == nil || (guess.kind != old && (guess.isSure || reveal)) {
            var next = passport
            next.kind = guess.kind
            next.kindSource = .detected
            next.kindConfidence = guess.confidence
            passport = next
            if let old, old != guess.kind, inObject {
                applyKindDefaults(guess.kind)
                kindNotice = guess.kind.changeNotice
            }
        } else if guess.kind == old, abs((passport.kindConfidence ?? 0) - guess.confidence) > 0.001 {
            passport.kindConfidence = guess.confidence
        }
    }

    /// Снимок для прогулки, студии и промптов.
    var objectSetting: ObjectSetting {
        let city = userRegion?.city ?? ""
        let big = city.isEmpty || UserRegion.cities.contains { $0.city == city }
        return ObjectSetting(kind: objectKind, floor: passport.floor, floors: passport.floorsInBuilding, outlook: passport.outlook,
                             city: city, bigCity: big, latitude: userRegion?.latitude, longitude: userRegion?.longitude)
    }

    private func publishObjectSetting() {
        let setting = objectSetting
        guard !isExample, setting != publishedSetting else { return }
        publishedSetting = setting
        ObjectSetting.publish(setting)
    }

    /// `roomID` — задача этой комнаты («Добавить работу в «Кухню»»); nil — всего объекта.
    func addProjectTask(title: String, assignee: String, dueDate: Date?, notes: String, roomID: UUID? = nil) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        projectTasks.insert(ProjectTask(
            title: cleanTitle,
            assignee: assignee.trimmingCharacters(in: .whitespacesAndNewlines),
            dueDate: dueDate,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            roomID: roomID
        ), at: 0)
    }

    // MARK: Local data

    func toggleFavorite(_ id: String) {
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
    }
    func addCalculation(_ result: SavedCalculation) {
        calculations.insert(result, at: 0)
        registerMeaningfulAction()
    }
    func toggleChecklist(_ id: String) {
        if checklistDone.contains(id) { checklistDone.remove(id) } else { checklistDone.insert(id) }
    }
    /// Запись в журнал решений. `date` — когда это было: о разговоре часто вспоминают на следующий день.
    func addDiary(_ text: String, date: Date = .now) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        place(DiaryEntry(date: date, text: clean))
    }

    /// Поправить запись: слова и день. Пустой текст ничего не меняет — для этого есть «Удалить».
    func editDiary(_ id: UUID, text: String, date: Date) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, var entry = diary.first(where: { $0.id == id }), entry.text != clean || entry.date != date else { return }
        (entry.text, entry.date) = (clean, date)
        place(entry)
    }

    /// Запись — на место по дате: свежие сверху. Одним присваиванием, чтобы сохранение и отметка правки были одни.
    private func place(_ entry: DiaryEntry) {
        var list = diary
        list.removeAll { $0.id == entry.id }
        list.insert(entry, at: list.firstIndex { $0.date <= entry.date } ?? list.endIndex)
        diary = list
    }
    func rememberInputs(_ values: [String: String], for kind: CalculationKind) {
        var copy = values
        copy["price"] = values["price"] ?? ""
        lastInputs[kind.rawValue] = copy
    }
    func registerMeaningfulAction() {
        guard !isExample else { return }
        meaningfulActions += 1
        UserDefaults.standard.set(meaningfulActions, forKey: "meaningfulActions")
    }
    /// Ask for a rating after the 3rd and 12th useful result, never more often.
    var shouldAskForReview: Bool { [3, 12].contains(meaningfulActions) }

    var projectDisplayName: String {
        let name = passport.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == "Мой объект" ? "Мой объект".tr : (name == "Новый объект" ? name.tr : name)
    }
    /// Город, который выбрал человек (регион цен); nil — не выбран. Для текста на экране: «Город не выбран» + «Выбрать».
    var projectCityOrNil: String? {
        guard let city = userRegion?.city.trimmingCharacters(in: .whitespacesAndNewlines), !city.isEmpty else { return nil }
        return city
    }
    /// Город для цен и запросов: выбранный, иначе Brand.city — только как внутренний запасной вариант, на экране
    /// не показывать «ваш город». Адрес объекта (улица, дом) сюда не попадает никогда: он уходил бы в публичные
    /// страницы тендеров и в запросы цен.
    var projectCity: String { projectCityOrNil ?? Brand.city }
    var budgetPlanned: Double { budgetItems.filter(\.included).reduce(0) { $0 + $1.planned } }
    var budgetActual: Double { budgetItems.filter(\.included).reduce(0) { $0 + $1.actual } }

    /// Разделы сметы дома — в план статей (`putToBudget`: повтор заменяет прежнюю сумму).
    @discardableResult
    func applyEstimateToBudget(_ sections: [(title: String, amount: Double)]) -> Int {
        let aliases = ["Проёмы": "Коробка", "Логистика": "Доставка и техника", "Основание": "Фундамент", "Каркас": "Коробка", "Материал": "Коробка", "Изготовление": "Коробка", "Защита": "Фасад", "Монтаж": "Доставка и техника"]
        let lines = sections.map { BudgetTransfer.Line(article: aliases[$0.title] ?? $0.title, amount: $0.amount) }
        return putToBudget(BudgetTransfer(source: BudgetTransfer.house, scope: .object, lines: lines))
    }

    // MARK: Project photos

    /// Фото в объект: уменьшается до 2560 px по длинной стороне и пишется не на главном потоке — снимок 24/48 Мп
    /// больше не «замораживает» экран и не отклоняется как слишком большой. В списке фото появляется, когда файл записан.
    func addProjectPhoto(_ image: UIImage, caption: String) throws {
        try addProjectPhoto(image, caption: caption, roomID: nil, wall: nil, hidden: nil)
    }

    /// Фото с привязкой: комната, стена и «скрытые работы» (фото до закрытия стены). `takenAt` — когда снято: с камеры — сейчас,
    /// из галереи — `PhotoDate.of`; nil — неизвестно. `object` — чьё фото, nil — открытого объекта. Возвращает id фото — оно
    /// появится в списке, когда файл запишется.
    @discardableResult
    func addProjectPhoto(_ image: UIImage, caption: String, roomID: UUID?, wall: Int?, hidden: Bool?, takenAt: Date? = nil, object: UUID? = nil) throws -> UUID {
        let folder = try photoFolder()
        let id = UUID(), filename = "project-\(id.uuidString).jpg"
        let photo = ProjectPhoto(id: id, createdAt: .now, caption: caption.trimmingCharacters(in: .whitespacesAndNewlines), filename: filename,
                                 roomID: roomID, wall: wall, hidden: hidden, takenAt: takenAt)
        let object = object ?? activeProjectID
        let input = HouseBuildBox(value: image)
        let url = folder.appendingPathComponent(filename)
        savingPhotos[id] = Task { [weak self] in
            let saved = await Task.detached(priority: .userInitiated) { Self.writePhoto(input.value, to: url) }.value
            self?.photoSaved(photo, ok: saved, object: object)
            self?.savingPhotos[id] = nil
        }
        return id
    }

    /// Дождаться, пока эти фото запишутся: файл нужен сразу, например для сообщения мастеру.
    func photosReady(_ ids: [UUID]) async {
        for id in ids { await savingPhotos[id]?.value }
    }

    /// Файл записан: фото — в тот объект, где его добавляли (даже если уже открыли другой).
    private func photoSaved(_ photo: ProjectPhoto, ok: Bool, object: UUID?) {
        guard ok else {
            storageError = "Не удалось сохранить фото на iPhone. Проверьте свободное место и попробуйте ещё раз.".tr
            return
        }
        if object == nil || object == activeProjectID {
            projectPhotos.insert(photo, at: 0)
        } else if let object, let index = projectWorkspaces.firstIndex(where: { $0.id == object }) {
            projectWorkspaces[index].projectPhotos.insert(photo, at: 0)
            scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        } else if let folder = try? photoFolder() {
            // Объект успели удалить — файл не нужен.
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(photo.filename))
        }
    }

    /// Уменьшить (2560 px), сжать (JPEG 0,8) и записать — на любом потоке.
    nonisolated private static func writePhoto(_ image: UIImage, to url: URL) -> Bool {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longSide = max(pixels.width, pixels.height)
        guard longSide > 0 else { return false }
        var output = image
        if longSide > 2560 {
            let k = 2560 / longSide
            let size = CGSize(width: max(1, (pixels.width * k).rounded()), height: max(1, (pixels.height * k).rounded()))
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            output = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        }
        // 8 МБ — только страховка: 2560 px в JPEG 0,8 весят 0,5–2 МБ.
        guard let data = output.jpegData(compressionQuality: 0.8), data.count <= 8_000_000 else { return false }
        return (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil
    }
    func projectPhotoURL(_ photo: ProjectPhoto) -> URL? {
        guard let folder = try? photoFolder() else { return nil }
        let url = folder.appendingPathComponent(photo.filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    /// Перепривязать фото: комната, стена, «скрытые работы», подпись.
    func updateProjectPhoto(_ id: UUID, roomID: UUID?, wall: Int?, hidden: Bool?, caption: String? = nil) {
        changeProjectPhoto(id) { photo in
            photo.roomID = roomID
            photo.wall = wall
            photo.hidden = hidden
            if let caption { photo.caption = caption.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    /// Поправить подпись или «Когда снято» — у фото любого объекта: «Мои файлы» показывают их все.
    func changeProjectPhoto(_ id: UUID, _ change: (inout ProjectPhoto) -> Void) {
        if let index = projectPhotos.firstIndex(where: { $0.id == id }) {
            change(&projectPhotos[index])
        } else if let index = projectWorkspaces.firstIndex(where: { $0.projectPhotos.contains { $0.id == id } }),
                  let at = projectWorkspaces[index].projectPhotos.firstIndex(where: { $0.id == id }) {
            change(&projectWorkspaces[index].projectPhotos[at])
            scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        }
    }

    /// Удалить фото любого объекта по имени файла: «Мои файлы» показывают фото всех объектов, а не только открытого.
    func deleteProjectPhoto(file: String) {
        if let index = projectPhotos.firstIndex(where: { $0.filename == file }) {
            deleteProjectPhotos(at: IndexSet(integer: index))
        } else if let index = projectWorkspaces.firstIndex(where: { $0.projectPhotos.contains { $0.filename == file } }) {
            projectWorkspaces[index].projectPhotos.removeAll { $0.filename == file }
            if let folder = try? photoFolder() { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
            scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        }
    }

    func deleteProjectPhotos(at offsets: IndexSet) {
        for index in offsets { if let url = projectPhotoURL(projectPhotos[index]) { try? FileManager.default.removeItem(at: url) } }
        projectPhotos.remove(atOffsets: offsets)
    }
    private func photoFolder() throws -> URL { isExample ? ExampleHouse.folder : try Self.projectImageFolder() }
    nonisolated private static func projectImageFolder() throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MarkaryanProjectPhotos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: Напоминания — ReminderCenter: собираются сами после любой правки объектов; прежние имена ещё зовут экраны

    func syncReminders() { rebuildReminders() }
    func syncMoneyReminders() { rebuildReminders() }

    // MARK: Работы комнат (расчёт материалов) — в объекте

    /// Работы комнаты для расчёта материалов: из объекта; ещё не перенесённые — из UserDefaults «roomWorks.<id>».
    func roomWorks(for planID: UUID) -> RoomWorks? {
        if let index = workspaceIndex(containingPlan: planID), let works = projectWorkspaces[index].roomWorks?[planID.uuidString] {
            return works
        }
        return Self.legacyRoomWorks(planID)
    }

    /// Сохранить работы комнаты в её объект: синхронизируются с соавторами, попадают в резервную копию и удаляются
    /// вместе с комнатой. Копия в UserDefaults — на один выпуск, для экранов, которые ещё читают старый ключ.
    func setRoomWorks(_ works: RoomWorks?, for planID: UUID) {
        let key = planID.uuidString
        if !isExample {
            if let works, let data = try? JSONEncoder().encode(works) {
                UserDefaults.standard.set(data, forKey: "roomWorks." + key)
            } else if works == nil {
                UserDefaults.standard.removeObject(forKey: "roomWorks." + key)
            }
        }
        guard let index = workspaceIndex(containingPlan: planID), projectWorkspaces[index].roomWorks?[key] != works else { return }
        editObject(index) { object in
            var all = object.roomWorks ?? [:]
            all[key] = works
            object.roomWorks = all
        }
    }

    /// Старое место работ комнаты (до переноса в объект).
    nonisolated static func legacyRoomWorks(_ planID: UUID) -> RoomWorks? {
        guard let data = UserDefaults.standard.data(forKey: "roomWorks." + planID.uuidString) else { return nil }
        return try? JSONDecoder().decode(RoomWorks.self, from: data)
    }

    /// Объект, в котором эта комната (сначала открытый).
    private func workspaceIndex(containingPlan planID: UUID) -> Int? {
        if let activeProjectID, floorPlans.contains(where: { $0.id == planID }) {
            return projectWorkspaces.firstIndex { $0.id == activeProjectID }
        }
        return projectWorkspaces.firstIndex { $0.floorPlans.contains { $0.id == planID } }
    }

    /// Копия работ комнат в UserDefaults для новых комнат (копия объекта, восстановление из файла).
    private func mirrorRoomWorks(_ workspace: ProjectWorkspace) {
        for (planID, works) in workspace.roomWorks ?? [:] {
            if let data = try? JSONEncoder().encode(works) { UserDefaults.standard.set(data, forKey: "roomWorks." + planID) }
        }
    }

    // MARK: «Мой бюджет» объекта — в объекте (одинаковый у всех участников)

    /// «Мой бюджет» объекта, ₽ (0 — не указан).
    func budgetLimit(for id: UUID?) -> Double {
        guard let id else { return 0 }
        if let value = projectWorkspaces.first(where: { $0.id == id })?.budgetLimit { return value }
        return ObjectBudget.limit(id)
    }

    /// Указать «Мой бюджет»: в объекте (уходит соавторам) и копией в UserDefaults (её читают Siri и Live Activity).
    func setBudgetLimit(_ value: Double, for id: UUID?) {
        guard let id, let index = projectWorkspaces.firstIndex(where: { $0.id == id }) else { return }
        let clean = max(0, value)
        if !isExample { ObjectBudget.setLimit(clean, for: id) }
        guard projectWorkspaces[index].budgetLimit != clean else { return }
        editObject(index) { $0.budgetLimit = clean }
        if !isExample { BudgetActivityCenter.shared.refresh() }
    }

    // MARK: «Работы и приёмка» — в объекте (график, замечания, отчёты, акты)

    /// Работы открытого объекта; объекта нет — пусто.
    var objectWorks: ObjectWorks { activeWorkspace?.works ?? ObjectWorks() }

    /// Изменить «Работы» открытого объекта. Хранится в объекте: уходит соавторам и в резервную копию.
    func updateWorks(_ change: (inout ObjectWorks) -> Void) {
        guard let activeProjectID, let index = projectWorkspaces.firstIndex(where: { $0.id == activeProjectID }) else { return }
        var book = projectWorkspaces[index].works ?? ObjectWorks()
        change(&book)
        // Имя — как в плане, без перевода: у второго участника язык может быть другим, и каждая правка меняла бы все записи.
        book.nameRooms(Dictionary(floorPlans.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }))
        book.namePeople(Self.names(of: projectTeam))
        book.stampDone(from: projectWorkspaces[index].works)
        ScheduleDry.settle(&book, from: projectWorkspaces[index].works, object: activeProjectID)
        book.tidy()
        let next: ObjectWorks? = book.isBlank ? nil : book
        guard projectWorkspaces[index].works != next else { return }
        projectWorkspaces[index].works = next
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        scheduleStamps()
    }

    /// Каждый запуск, пока есть что переносить: проверки «Приёмки», которые лежали только на этом iPhone, — в свои
    /// объекты, а лишние комнаты «Приёмка: Гостиная» (скан после ремонта) — внутрь настоящих комнат.
    private func migrateAcceptance() {
        guard let folder = try? Self.projectImageFolder() else { return }
        var moved: [LocalAcceptance] = []
        for index in projectWorkspaces.indices {
            var workspace = projectWorkspaces[index]
            let local = LocalAcceptance(object: workspace.id == Self.looseWorkID ? nil : workspace.id)
            if let local {
                local.move(into: &workspace, photoFolder: folder)
                moved.append(local)
            }
            guard workspace.adoptAfterScans() || local != nil else { continue }
            projectWorkspaces[index] = workspace
            if workspace.id == activeProjectID { restoreWorkspace(workspace) }
            scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        }
        guard !moved.isEmpty else { return }
        // Старые записи убираем, только когда новые уже на диске.
        flush()
        moved.forEach { $0.forget(photoFolder: folder) }
    }

    private static func names(of team: [ObjectTeamMember]) -> [UUID: String] {
        Dictionary(team.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private func followTeam(from old: [ObjectTeamMember]) {
        let renames = TeamRename.list(from: old.map(\.person), to: projectTeam.map(\.person))
        guard !renames.isEmpty, var next = activeWorkspace else { return }
        next.tasks = projectTasks
        next.follow(renames)
        if next.tasks != projectTasks { projectTasks = next.tasks }
        if let works = next.works { updateWorks { $0 = works } }
        if let money = next.money { updateMoney { $0 = money } }
        if let stages = next.paymentStages { setPaymentStages(stages) }
    }

    /// Карточку в «Моих мастерах» поправили — у участников команд и исполнителей задач во всех объектах станет то же.
    func contactsChanged(_ changes: [ContactChange]) {
        guard !changes.isEmpty else { return }
        func follow(_ team: [ObjectTeamMember]) -> [ObjectTeamMember] {
            team.map { member in
                var next = member
                for change in changes where change.concerns(contact: next.contactID, phone: next.phone, telegram: next.telegram) {
                    if next.contactID != nil { next.contactID = change.new.id }
                    (next.name, next.phone, next.telegram) = change.applied(name: next.name, phone: next.phone, telegram: next.telegram)
                    break
                }
                return next
            }
        }
        func follow(_ tasks: [ProjectTask]) -> [ProjectTask] {
            tasks.map { task in
                var next = task
                for change in changes where change.concerns(contact: nil, phone: task.assigneePhone, telegram: task.assigneeTelegram) {
                    (next.assignee, next.assigneePhone, next.assigneeTelegram) =
                        change.applied(name: task.assignee, phone: task.assigneePhone, telegram: task.assigneeTelegram)
                    break
                }
                return next
            }
        }
        let team = follow(projectTeam)
        if team != projectTeam { projectTeam = team }
        let tasks = follow(projectTasks)
        if tasks != projectTasks { projectTasks = tasks }
        for index in projectWorkspaces.indices where projectWorkspaces[index].id != activeProjectID {
            let before = projectWorkspaces[index], team = before.team.map { follow($0) }, tasks = follow(before.tasks)
            guard team != before.team || tasks != before.tasks else { continue }
            editObject(index) { object in
                (object.team, object.tasks) = (team, tasks)
                object.follow(TeamRename.list(from: (before.team ?? []).map(\.person), to: (team ?? []).map(\.person)))
                object.works?.namePeople(Self.names(of: team ?? []))
            }
        }
    }

    /// Общий объект: правки второго человека — при каждом входе в приложение, свои недосланные — при выходе.
    private func exchangeSharedObject() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await ObjectSync.refresh(self)
                await ObjectSync.sendWaiting(self)
            }
        }
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in if let self { ObjectSync.leaving(self) } }
        }
    }

    /// Скан готовой комнаты — внутрь этой комнаты: в списке комнат, площади и актах его нет. Возвращает скан как есть.
    @discardableResult
    func keepAfterScan(_ plan: FloorPlan, of room: FloorPlan) -> FloorPlan {
        var plan = plan
        plan.name = String(format: "Скан после ремонта, %@".tr, WorksWaiting.day(plan.createdAt))
        updateWorks { book in
            book.scans.removeAll { $0.plan?.id == plan.id }
            book.scans.insert(RoomAfterScan(roomID: room.id, date: plan.createdAt, plan: plan), at: 0)
        }
        // Файлы скана остаются: 3D‑модель готовой комнаты дособирается в фоне и открывается из этой комнаты.
        floorPlans.removeAll { $0.id == plan.id }
        return plan
    }

    // MARK: «Деньги» — список трат и чеки в объекте

    var objectMoney: ObjectMoney { activeWorkspace?.money ?? ObjectMoney() }

    /// Статьи расходов, траты и чеки открытого объекта одним целым. Меняют их действиями `MoneyLedger` через `changeMoney`
    /// (MoneyLedger+App.swift): сумма статьи и список трат сходятся всегда.
    var ledger: MoneyLedger { MoneyLedger(items: budgetItems, money: objectMoney) }

    func setLedger(_ next: MoneyLedger) {
        if objectMoney != next.money { updateMoney { $0 = next.money } }
        if budgetItems != next.items { budgetItems = next.items }
    }

    /// Изменить «Деньги» открытого объекта (хранятся в объекте, уходят соавторам).
    func updateMoney(_ change: (inout ObjectMoney) -> Void) {
        guard let activeProjectID, let index = projectWorkspaces.firstIndex(where: { $0.id == activeProjectID }) else { return }
        var book = projectWorkspaces[index].money ?? ObjectMoney()
        change(&book)
        let next: ObjectMoney? = book.isEmpty ? nil : book
        guard projectWorkspaces[index].money != next else { return }
        projectWorkspaces[index].money = next
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        scheduleStamps()
    }

    /// «Работы» и чеки объекта по номеру, открыт он или нет: «Отменить» возвращает запись в её объект, даже если человек
    /// уже открыл другой.
    func updateBooks(of id: UUID, _ change: (inout ObjectWorks, inout ObjectMoney) -> Void) {
        guard let index = projectWorkspaces.firstIndex(where: { $0.id == id }) else { return }
        let old = projectWorkspaces[index]
        var works = old.works ?? ObjectWorks(), money = old.money ?? ObjectMoney()
        change(&works, &money)
        var next = old
        next.works = works.isEmpty ? nil : works
        next.money = money.isEmpty ? nil : money
        guard next.works != old.works || next.money != old.money else { return }
        editObject(index) { $0 = next }
    }

    /// То же для задач и комнат: у открытого объекта они в самом хранилище, у остальных — в своём объекте.
    func updateTasks(of id: UUID, _ change: (inout [ProjectTask]) -> Void) { updateList(of: id, \.projectTasks, \.tasks, change) }
    func updatePhotos(of id: UUID, _ change: (inout [ProjectPhoto]) -> Void) { updateList(of: id, \.projectPhotos, \.projectPhotos, change) }
    func updatePlans(of id: UUID, _ change: (inout [FloorPlan]) -> Void) { updateList(of: id, \.floorPlans, \.floorPlans, plans: true, change) }

    private func updateList<Item>(of id: UUID, _ open: ReferenceWritableKeyPath<AppStore, [Item]>, _ stored: WritableKeyPath<ProjectWorkspace, [Item]>,
                                  plans: Bool = false, _ change: (inout [Item]) -> Void) {
        guard id != activeProjectID else { change(&self[keyPath: open]); return }
        guard let index = projectWorkspaces.firstIndex(where: { $0.id == id }) else { return }
        editObject(index, plans: plans) { change(&$0[keyPath: stored]) }
    }

    // MARK: Платежи по договору — в объекте (график этапов, отметки оплаты — траты бюджета)

    /// График платежей открытого объекта; пусто — графика нет.
    var paymentStages: [PaymentStage] { activeWorkspace?.paymentStages ?? [] }
    /// Сумма договора открытого объекта, ₽ (0 — не указана).
    var paymentContractSum: Double { activeWorkspace?.paymentContractSum ?? 0 }

    /// Составить, изменить или убрать (пустой список) график платежей открытого объекта. Хранится в объекте: уходит
    /// соавторам и в резервную копию. `contractSum` nil — сумма договора прежняя.
    func setPaymentStages(_ stages: [PaymentStage], contractSum: Double? = nil) {
        guard let activeProjectID, let index = projectWorkspaces.firstIndex(where: { $0.id == activeProjectID }) else { return }
        let nextStages: [PaymentStage]? = stages.isEmpty ? nil : stages
        let nextSum: Double? = stages.isEmpty ? nil : (contractSum.map { max(0, $0) } ?? projectWorkspaces[index].paymentContractSum)
        guard projectWorkspaces[index].paymentStages != nextStages || projectWorkspaces[index].paymentContractSum != nextSum else { return }
        // Напоминание только что включили — самое время спросить разрешение на уведомления.
        let reminded = Set((projectWorkspaces[index].paymentStages ?? []).filter { $0.remind && $0.due != nil }.map(\.id))
        let asks = stages.contains { $0.remind && $0.due != nil && !reminded.contains($0.id) }
        projectWorkspaces[index].paymentStages = nextStages
        projectWorkspaces[index].paymentContractSum = nextSum
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        scheduleStamps()
        if asks { rebuildReminders(asks: true) }
    }

    /// Оплачено по этапу открытого объекта, ₽; nil — этап ещё не оплачен.
    func paymentPaid(_ stage: PaymentStage) -> Double? { ledger.paid(stage) }

    /// Удержанное до исправления замечаний по оплаченному этапу, ₽ (0 — всё заплачено). `full` — сумма этапа по договору.
    func paymentLeft(_ stage: PaymentStage, full: Double) -> Double {
        guard stage.hold > 0, let paid = paymentPaid(stage) else { return 0 }
        let left = min(full - paid, (full * stage.hold / 100).rounded())
        return left >= 1 ? left : 0
    }

    /// Отметить, сколько всего оплачено по этапу: траты в статьях этапа (не выбраны — в своей «Оплата по договору: …») —
    /// по ним этап считается оплаченным. Отданное удержание — отдельной тратой со своей датой, иначе — поправка суммы.
    func markPaymentPaid(_ stage: PaymentStage, amount: Double) {
        let value = SpendBook.rounded(max(0, amount))
        guard inObject, value > 0 else { return }
        let stages = paymentStages
        let position = stages.firstIndex { $0.id == stage.id }
        let current = position.map { stages[$0] } ?? stage
        let amounts = PaymentStage.amounts(stages, total: paymentContractSum)
        let left = position.map { $0 < amounts.count ? paymentLeft(current, full: current.owed(amounts[$0])) : 0 } ?? 0
        let paid = paymentPaid(current) ?? 0
        let title = paymentTitle(current)
        changeMoney { ledger in
            if left > 0, abs(value - paid - left) < 1 {
                ledger.pay(current, amount: value - paid, title: title)
            } else {
                ledger.setPaid(current, total: value, title: title)
            }
        }
    }

    /// Снять отметку оплаты этапа: его траты уходят из статей, квитанция остаётся у этапа.
    func unmarkPaymentPaid(_ stage: PaymentStage) {
        guard paymentPaid(stage) != nil else { return }
        changeMoney { $0.unpay(stage) }
        updatePayment(stage.id) { $0.forgetRest() }
    }

    /// Каждый запуск, пока есть что переносить: «Мой бюджет» и работы комнат из UserDefaults этого iPhone — в объекты.
    private func migrateWorkspaceExtras() {
        var changed = false
        for index in projectWorkspaces.indices {
            let limit = ObjectBudget.limit(projectWorkspaces[index].id)
            if projectWorkspaces[index].adoptSettings(limit: limit, works: { Self.legacyRoomWorks($0) }) { changed = true }
        }
        guard changed else { return }
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        // Перенос — не правка: отметки совместного доступа считаются от уже перенесённого.
        stampedWorkspace = activeWorkspace
    }

    // MARK: Копии: комната и объект

    /// Копия комнаты в том же объекте («Кухня — копия»): скан, размеры, концепции и работы. Отдельной комнатой —
    /// на плане квартиры копия не ложится поверх оригинала. Готовые рендеры и презентации остаются у оригинала.
    @discardableResult
    func duplicateRoom(_ id: UUID) -> UUID? {
        guard let index = floorPlans.firstIndex(where: { $0.id == id }) else { return nil }
        let plan = floorPlans[index]
        var copy = clonedPlan(plan)
        copy.name = String(format: "%@ — копия".tr, plan.name)
        copy.apartmentID = nil
        copy.apartmentName = nil
        copy.placement = nil
        floorPlans.insert(copy, at: min(index + 1, floorPlans.count))
        if let works = roomWorks(for: id) { setRoomWorks(works, for: copy.id) }
        return copy.id
    }

    /// Копия объекта рядом с оригиналом, сразу открыта. «Как шаблон» — без факта трат, фото, журнала и адреса;
    /// полная — с фото (свои файлы) и журналом. Этапы и задачи — заново (без сроков и отметок). 5 секунд — «Отменить».
    @discardableResult
    func duplicateObject(_ id: UUID, asTemplate: Bool) -> UUID? {
        guard id != Self.looseWorkID, let source = workspaceSnapshot(id) else { return nil }
        let name = String(format: "%@ — копия".tr, source.displayName)
        var rooms: [String: String] = [:]
        let copy = source.copy(asTemplate ? .template : .full, name: name, plan: { original in
            let clone = clonedPlan(original)
            rooms[original.id.uuidString] = clone.id.uuidString
            return clone
        }, photo: { copiedPhoto($0) })
        let position = (projectWorkspaces.firstIndex { $0.id == id } ?? projectWorkspaces.count - 1) + 1
        projectWorkspaces.insert(copy, at: min(max(0, position), projectWorkspaces.count))
        mirrorRoomWorks(copy)
        if let limit = copy.budgetLimit { ObjectBudget.setLimit(limit, for: copy.id) }
        if !asTemplate, var list = ShoppingListStore().load(id.uuidString) {
            list.projectKey = copy.id.uuidString
            list.title = copy.displayName
            list.renameIDs(rooms)
            try? ShoppingListStore().save(list)
        }
        if !asTemplate {
            LiveHouseStore.adopt(id, source.floorPlans)
            LiveHouseStore.copy(from: id, to: copy.id, rooms: rooms)
        }
        // Паспорта и подписанные договоры лежат отдельно, только на этом iPhone.
        if let old = source.works?.contracts, let new = copy.works?.contracts { ContractFiles(object: id).carry(old, to: ContractFiles(object: copy.id), new) }
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        selectProject(copy.id)
        let copyID = copy.id
        UndoCenter.shared.offer("Копия открыта") { [weak self] in self?.discardCopy(copyID, returnTo: id) }
        return copyID
    }

    /// «Отменить» сразу после копии: убрать копию и только её собственные файлы (фото, сканы, список покупок) и вернуться
    /// к оригиналу. Без каскада deleteObject: рендеры 360° ищутся по геометрии комнат, а она у копии та же, что
    /// у оригинала, — каскад стёр бы рендеры оригинала.
    private func discardCopy(_ copyID: UUID, returnTo original: UUID) {
        guard copyID != Self.looseWorkID, let copy = workspaceSnapshot(copyID) else { return }
        if activeProjectID == copyID {
            if projectWorkspaces.contains(where: { $0.id == original }) {
                selectProject(original)
            } else if let next = objects.first(where: { $0.id != copyID }) {
                selectProject(next.id)
            } else {
                workWithoutObject()
            }
        }
        if let folder = try? Self.projectImageFolder() {
            for photo in copy.projectPhotos { try? FileManager.default.removeItem(at: folder.appendingPathComponent(photo.filename)) }
        }
        if let folder = try? Self.planModelFolder() {
            for file in copy.scannedPlans.compactMap(\.modelFilename) + copy.scannedPlans.compactMap({ $0.scan3D?.folder }) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
            }
        }
        for plan in copy.floorPlans {
            for key in DataDeletion.defaultsKeys(plan: plan.id) { UserDefaults.standard.removeObject(forKey: key) }
        }
        for key in DataDeletion.defaultsKeys(project: copyID) { UserDefaults.standard.removeObject(forKey: key) }
        ShoppingListStore().delete(copyID.uuidString)
        LiveHouseStore.remove(copyID)
        ContractFiles(object: copyID).removeAll()
        projectWorkspaces.removeAll { $0.id == copyID }
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        flush()
        BudgetActivityCenter.shared.refresh()
    }

    /// Комната с новым id (и у концепций): удаление оригинала не задевает копию. Скан — в свой файл;
    /// презентации и рендеры принадлежат оригиналу и в копию не попадают.
    private func clonedPlan(_ plan: FloorPlan) -> FloorPlan {
        var copy = plan
        copy.id = UUID()
        copy.createdAt = Date()
        copy.proposals = plan.proposals.map { proposal in
            var fresh = proposal
            fresh.id = UUID()
            fresh.presentation = nil
            return fresh
        }
        copy.modelFilename = nil
        if let file = plan.modelFilename, let folder = try? Self.planModelFolder() {
            let ext = (file as NSString).pathExtension
            let name = "copy-\(copy.id.uuidString)" + (ext.isEmpty ? "" : "." + ext)
            if (try? FileManager.default.copyItem(at: folder.appendingPathComponent(file), to: folder.appendingPathComponent(name))) != nil {
                copy.modelFilename = name
            }
        }
        // «3D‑модель как есть» — своя папка у копии.
        copy.scan3D = nil
        if let scan = plan.scan3D, let folder = try? Self.planModelFolder() {
            let name = "copy-\(copy.id.uuidString).scan3d"
            if (try? FileManager.default.copyItem(at: folder.appendingPathComponent(scan.folder), to: folder.appendingPathComponent(name))) != nil {
                var fresh = scan
                fresh.folder = name
                copy.scan3D = fresh
            }
        }
        return copy
    }

    /// Фото объекта — своим файлом (удаление одного объекта не стирает фото другого).
    private func copiedPhoto(_ photo: ProjectPhoto) -> String? {
        guard let folder = try? Self.projectImageFolder() else { return nil }
        let filename = "project-\(UUID().uuidString).jpg"
        do {
            try FileManager.default.copyItem(at: folder.appendingPathComponent(photo.filename), to: folder.appendingPathComponent(filename))
        } catch { return nil }
        return filename
    }

    // MARK: Резервная копия объекта (файл .smetapro)

    /// Резервная копия объекта: файл «<Объект>.smetapro» во временной папке — его сохраняют в «Файлы» или отправляют.
    /// Сборка и запись — не на главном потоке.
    func exportBackup(_ id: UUID) async throws -> SmetaProBackup.Export {
        guard var workspace = workspaceSnapshot(id) else { throw SmetaProBackup.Failure.notFound }
        // Список закупки едет в копии отдельным полем.
        workspace.shopping = nil
        let photoFolder = try Self.projectImageFolder()
        let scanFolder = try Self.planModelFolder()
        let input = HouseBuildBox(value: workspace)
        let result = try await Task.detached(priority: .userInitiated) {
            HouseBuildBox(value: try SmetaProBackup.write(input.value, photoFolder: photoFolder, scanFolder: scanFolder))
        }.value
        return result.value
    }

    /// Восстановить объект из файла: всегда новым объектом с новыми id (ничего не перезаписывается) и сразу открыть.
    /// Возвращает название восстановленного объекта.
    @discardableResult
    func importBackup(from url: URL) async throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let photoFolder = try Self.projectImageFolder()
        let scanFolder = try Self.planModelFolder()
        let unpacked = try await Task.detached(priority: .userInitiated) {
            HouseBuildBox(value: try SmetaProBackup.unpack(url, photoFolder: photoFolder, scanFolder: scanFolder))
        }.value.value
        let source = unpacked.workspace
        var rooms: [String: String] = [:]
        var restored = source.copy(.restore, name: source.passport.name, plan: { plan in
            var copy = plan
            copy.id = UUID()
            rooms[plan.id.uuidString] = copy.id.uuidString
            copy.proposals = plan.proposals.map { proposal in
                var fresh = proposal
                fresh.id = UUID()
                fresh.presentation = nil
                return fresh
            }
            copy.modelFilename = plan.modelFilename.flatMap { unpacked.scans[$0] }
            // Цветная 3D‑модель в копию объекта не входит (сотни мегабайт): её снимают заново.
            copy.scan3D = nil
            return copy
        }, photo: { unpacked.photos[$0.filename] })
        if restored.passport.kind == nil { restored.passport = detectedPassport(restored) }
        persistActiveWorkspace()
        projectWorkspaces.append(restored)
        mirrorRoomWorks(restored)
        if let limit = restored.budgetLimit { ObjectBudget.setLimit(limit, for: restored.id) }
        if let shopping = unpacked.shopping, var list = try? JSONDecoder().decode(ShoppingList.self, from: shopping) {
            list.projectKey = restored.id.uuidString
            list.renameIDs(rooms)
            try? ShoppingListStore().save(list)
        }
        scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        selectProject(restored.id)
        flush()
        return restored.displayName
    }

    /// Файл .smetapro открыли из «Файлов», почты или мессенджера («Открыть в СтройПлан 3D»): восстановить и сообщить.
    func restoreBackupFile(_ url: URL) async {
        do {
            let name = try await importBackup(from: url)
            HelperCenter.shared.worked("backup")
            AppNavigator.shared.go(.tab(.objects))
            UndoCenter.shared.saved(String(format: "Объект «%@» восстановлен".tr, name))
            Haptics.success()
        } catch {
            let text = (error as? LocalizedError)?.errorDescription ?? SmetaProBackup.Failure.damaged.localizedDescription
            HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "backup", title: "Объект не восстановлен".tr, text: text, buttons: [], at: Date()))
            Haptics.warning()
        }
        // Копия, которую iOS положила во «Входящие» приложения, больше не нужна.
        if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Server

    private var serverBase: String {
        priceServerURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
    func serverURL(_ path: String) -> URL? {
        let base = serverBase
        guard !base.isEmpty, base.lowercased().hasPrefix("http"), let url = URL(string: base + path) else { return nil }
        return url
    }

    func importPriceBook(from url: URL) throws {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        var book = try decoder.decode(PriceBook.self, from: Data(contentsOf: url))
        guard !book.lines.isEmpty else { throw PriceBookError.empty }
        book.coverage = "import"
        applyPriceBook(book)
        priceSyncMessage = "Прайс обновлён: \(book.lines.count) позиций."
    }

    // MARK: Region and market prices

    /// Server with market prices and partners: the platform AI server, else the configured server.
    private func marketURL(_ path: String, query: [URLQueryItem] = []) -> URL? {
        let base = AIServerConfig.marketURL?.absoluteString ?? serverBase
        guard base.lowercased().hasPrefix("http"), var components = URLComponents(string: base + path) else { return nil }
        if !query.isEmpty { components.queryItems = query }
        return components.url
    }
    private var regionQuery: [URLQueryItem] {
        guard let region = userRegion else { return [] }
        var items = [URLQueryItem(name: "city", value: region.city), URLQueryItem(name: "region", value: region.region)]
        if let lat = region.latitude, let lon = region.longitude {
            items += [URLQueryItem(name: "lat", value: String(format: "%.2f", lat)), URLQueryItem(name: "lon", value: String(format: "%.2f", lon))]
        }
        return items
    }

    @discardableResult
    func detectRegion() async -> Bool {
        regionDetecting = true
        defer { regionDetecting = false; locationDenied = locationService.isDenied }
        guard let location = await locationService.currentLocation(), let region = await LocationService.region(for: location) else { return false }
        setRegion(region)
        return true
    }

    func setRegion(_ region: UserRegion) {
        guard region != userRegion else { return }
        userRegion = region
        track("region_\(region.source.rawValue)")
        Task { await refreshPriceBook(silent: true) }
        Task { await locateRegion() }
    }

    /// Город вписан вручную — без точки на карте: узнаём её один раз, для погоды и ближайшего города с ценами. Нет связи —
    /// при следующем открытии погоды.
    func locateRegion() async {
        guard let region = userRegion, region.latitude == nil || region.longitude == nil else { return }
        guard let point = await LocationService.point(of: region), userRegion == region else { return }
        userRegion = UserRegion(city: region.city, region: region.region, latitude: (point.latitude * 100).rounded() / 100,
                                longitude: (point.longitude * 100).rounded() / 100, source: region.source)
    }

    /// Когда сервер в последний раз ответил про цены этого города: тихое обновление — не чаще раза в 30 минут.
    private static var pricesAnswered: (city: String, at: Date)?
    /// Город, цены которого сейчас загружаются: запуск, возврат в приложение и «связь вернулась» приходят почти вместе.
    private static var pricesLoading: String?

    /// Рыночные цены города. `silent` — запуск, возврат в приложение, вернулась связь: без сообщений; иначе итог — в `priceSyncMessage`.
    @discardableResult
    func refreshPriceBook(silent: Bool = false) async -> PriceRefresh {
        installPriceHooks()
        guard let region = userRegion else {
            if !silent { showRegionPicker = true }
            return .noCity
        }
        guard let url = marketURL("/v1/market/price-book", query: regionQuery) else {
            if !silent { priceSyncMessage = "Сервер рыночных цен не настроен." }
            return .failed
        }
        // Цены собираются раз в неделю, а каждое применение прайса перерисовывает всё приложение.
        if silent {
            if Self.pricesLoading == region.city { return .skipped }
            if let last = Self.pricesAnswered, last.city == region.city, Date().timeIntervalSince(last.at) < 30 * 60 { return .skipped }
        }
        return await loadPriceBook(region, url: url, silent: silent)
    }

    /// Человек потянул экран вниз: цены, возможности ИИ и остаток кредитов — сразу, без «раз в 30 минут», а в ответ — строка для
    /// плашки (уже переведено): «Цены обновлены, декабрь 2026»; nil — сказать нечего.
    func pullPrices() async -> String? {
        installPriceHooks()
        async let capabilities: Void = refreshAICapabilities(force: true)
        async let balance: Void = BillingCenter.shared.refresh()
        var result = PriceRefresh.noCity
        if let region = userRegion {
            if let url = marketURL("/v1/market/price-book", query: regionQuery) { result = await loadPriceBook(region, url: url, silent: true) } else { result = .failed }
        }
        _ = await (capabilities, balance)
        return result.text()
    }

    /// Загрузить прайс и запомнить, когда сервер ответил. Не вышло — время не трогаем: в следующий раз пробуем сразу, а не через полчаса.
    private func loadPriceBook(_ region: UserRegion, url: URL, silent: Bool) async -> PriceRefresh {
        Self.pricesLoading = region.city
        let result = await requestPriceBook(region, url: url, silent: silent)
        if Self.pricesLoading == region.city { Self.pricesLoading = nil }
        if result.isAnswer { Self.pricesAnswered = (region.city, Date()) }
        return result
    }

    private func requestPriceBook(_ region: UserRegion, url: URL, silent: Bool) async -> PriceRefresh {
        do {
            // iOS говорит, что сети нет, — не ждём срока запроса.
            guard AppNetwork.shared.online else { throw URLError(.notConnectedToInternet) }
            var request = URLRequest(url: url)
            request.timeoutInterval = silent ? 8 : 20
            let (data, response) = try await session.data(for: request)
            // Пока ждали, выбрали другой город: цены прежнего не ставим.
            guard userRegion?.city == region.city else { return .skipped }
            guard let http = response as? HTTPURLResponse else { throw PriceBookError.server }
            if http.statusCode == 404 {
                useBasePrices(for: region)
                if !silent { priceSyncMessage = "Для города \(region.city) рыночные цены пока не собраны. Смета посчитана по базовым ориентирам." }
                return .noCityPrices
            }
            guard (200...299).contains(http.statusCode) else { throw PriceBookError.server }
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let market = try decoder.decode(PriceBook.self, from: data)
            guard !market.lines.isEmpty else { throw PriceBookError.empty }
            // Тот же прайс того же города — применять нечего (лишняя перерисовка всего приложения).
            if silent, !priceBook.isBase, priceBook.city == market.city, priceBook.updatedAt == market.updatedAt { return .fresh(market.updatedAt) }
            // Market lines replace the base guide line by line; lines without market data stay as a marked guide
            // (with the region coefficient: Voronezh is not priced like Moscow).
            let byCode = Dictionary(market.lines.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
            let regional = Self.regionalBase(for: region)
            let baseCodes = Set(regional.lines.map(\.code))
            var book = market
            book.lines = regional.lines.map { base in
                guard var line = byCode[base.code] else { return base }
                // A side without market data (e.g. only material offers were found) keeps the base guide rate.
                let sides = line.marketData ?? []
                if !sides.contains("material") { line.materialRate = base.materialRate; line.materialLow = nil; line.materialHigh = nil }
                if !sides.contains("labor") { line.laborRate = base.laborRate; line.laborLow = nil; line.laborHigh = nil }
                return line
            } + market.lines.filter { !baseCodes.contains($0.code) }
            applyPriceBook(book)
            if !silent { priceSyncMessage = "Рыночные цены: \(book.city ?? region.city), \(book.marketLineCount) из \(book.lines.count) позиций, от \(book.updatedAt.formatted(date: .abbreviated, time: .omitted))." }
            return .fresh(book.updatedAt)
        } catch {
            guard userRegion?.city == region.city else { return .skipped }
            // Never keep prices of another city after the city was changed; the guide follows the region coefficient.
            if priceBook.isBase || (priceBook.city != nil && priceBook.city != region.city && priceBook.coverage != "nearby") { useBasePrices(for: region) }
            if !silent { priceSyncMessage = "Не удалось обновить цены: \(error.localizedDescription)" }
            return .init(error)
        }
    }

    /// Связь вернулась (`AppNetwork`): обновляется то, что без неё не вышло. Другие разделы записываются туда же сами.
    private func watchConnection() {
        let network = AppNetwork.shared
        network.whenBack("prices") { [weak self] in _ = await self?.refreshPriceBook(silent: true) }
        network.whenBack("ai") { [weak self] in await self?.refreshAICapabilities() }
        network.whenBack("credits") {
            await BillingCenter.shared.resendUnfinished()
            await BillingCenter.shared.refresh()
        }
        network.whenBack("estimates") { DocEstimateCenter.shared.resumeAll() }
        network.whenBack("objects") { [weak self] in if let self { await ObjectSync.sendWaiting(self) } }
        network.whenBack("account") { [weak self] in
            await LoginCenter.shared.refresh()
            if let self { await ObjectKeeper.shared.refresh(self, force: true) }
        }
    }

    /// Базовый прайс (ориентир) с коэффициентом региона: работы — свой коэффициент или таблица, материалы — таблица.
    private func useBasePrices(for region: UserRegion) {
        priceBook = Self.regionalBase(for: region)
        lastPriceSync = .now
        installPriceHooks()
    }

    /// Ориентир для города: Москва — как есть («base»), другие — × коэффициент региона («base-regional»).
    static func regionalBase(for region: UserRegion?) -> PriceBook {
        PriceBook.regional(labor: RegionPriceFactor.factor(regionName: region?.region, city: region?.city),
                           materials: RegionPriceFactor.materials(regionName: region?.region, city: region?.city))
    }

    // MARK: Partner contractors (advertising)

    /// Партнёры региона по категории; `trade` — только для этой специальности (сервер отдаёт и партнёров без списка специальностей).
    func partners(category: String, trade: Trade? = nil) async -> [Partner] {
        var query = regionQuery + [URLQueryItem(name: "category", value: category)]
        if let trade { query.append(URLQueryItem(name: "trade", value: trade.rawValue)) }
        guard userRegion != nil, let url = marketURL("/v1/partners", query: query) else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        guard let result = try? await session.data(for: request), (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return (try? JSONDecoder().decode(PartnersResponse.self, from: result.0).partners) ?? []
    }

    /// Views and clicks are counted per partner for advertising reports.
    func partnerEvent(_ partnerID: String, _ type: String) {
        guard let url = marketURL("/v1/partners/\(partnerID)/events"), let body = try? JSONSerialization.data(withJSONObject: ["type": type]) else { return }
        Task { _ = try? await postJSON(url, body: body, timeout: 10) }
    }

    private func applyPriceBook(_ book: PriceBook) {
        // Compare by code, not by position: the owner can reorder lines in the price file.
        let previous = Dictionary(priceBook.lines.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        let changed = book.lines.filter { line in
            guard let old = previous[line.code] else { return false }
            return old.materialRate != line.materialRate || old.laborRate != line.laborRate
        }.count
        priceBook = book
        lastPriceSync = .now
        installPriceHooks()
        if changed > 0 { priceAlert = "Обновлён прайс: изменено позиций — \(changed). Пересчитайте смету." }
    }

    /// Lightweight connectivity check for the settings screen.
    func checkServer(_ base: String? = nil) async -> String {
        let root = (base ?? serverBase).trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        // /health есть на любом нашем сервере; /v1/public/price-book не существует и всегда давал 404.
        guard root.lowercased().hasPrefix("http"), let url = URL(string: root + "/health") else { return "Адрес должен начинаться с https://" }
        do {
            var request = URLRequest(url: url); request.timeoutInterval = 10
            let started = Date()
            let (_, response) = try await session.data(for: request)
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            guard let http = response as? HTTPURLResponse else { return "Сервер не ответил." }
            return (200...299).contains(http.statusCode) ? "Сервер доступен · \(ms) мс" : "Сервер ответил с кодом \(http.statusCode)"
        } catch { return String(localized: "Нет связи: \(error.localizedDescription)") }
    }

    func postJSON(_ url: URL, body: Data, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse?) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        return (data, response as? HTTPURLResponse)
    }

    static func serverMessage(_ data: Data) -> String? {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let message = raw["message"] as? String, !message.isEmpty else { return nil }
        return message
    }

    /// - Parameter history: previous turns. They are added to the question so the assistant keeps the thread;
    ///   if the server rejects the longer prompt, the question is retried on its own.
    func askAssistant(question: String, context: AIAssistantContext, history: [(question: String, answer: String)] = []) async throws -> AIAssistantReply {
        if let claude = usesAIServer ? helperEngine : claudeClient {
            let answer = try await claude.complete(system: ClaudePrompts.assistantSystem(context: context), turns: Self.turns(history: history, question: question, image: nil))
            track("assistant_answer_claude")
            return AIAssistantReply(answer: answer, links: nil)
        }
        // Старый адрес помощника отвечает нейросетью на текст вопроса — то же согласие, что у /v1/ai/*.
        guard await AIConsent.require(.text) else { throw AIConsentDeclined() }
        guard let url = serverURL("/v1/public/assistant") else { throw AIAssistantError.serverAddress }
        func encode(_ text: String) throws -> Data {
            try JSONEncoder().encode(["question": AnyEncodable(text), "context": AnyEncodable(context)])
        }
        var prompts = [question]
        if let last = history.last {
            let threaded = "Предыдущий вопрос: \(last.question.prefix(300))\nКраткий ответ: \(last.answer.prefix(500))\n\nНовый вопрос: \(question)"
            prompts.insert(threaded, at: 0)
        }
        var lastError: Error = AIAssistantError.server
        for prompt in prompts {
            do {
                let (data, http) = try await postJSON(url, body: try encode(prompt), timeout: 55)
                guard let http else { throw AIAssistantError.server }
                guard (200...299).contains(http.statusCode) else {
                    throw Self.serverMessage(data).map { AIAssistantError.message($0) } ?? AIAssistantError.server
                }
                let reply = try JSONDecoder().decode(AIAssistantReply.self, from: data)
                guard !reply.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIAssistantError.server }
                track("assistant_answer")
                return reply
            } catch let networkError as URLError {
                throw networkError // a network failure will not be fixed by a shorter prompt
            } catch { lastError = error }
        }
        throw lastError
    }

    /// What the AI server can do now (photoreal engines etc.). Refreshed at launch and before a presentation.
    @Published var aiCapabilities = AICapabilities()
    func setClaudeKey(_ key: String) {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { KeychainStore.delete(ClaudeClient.keyAccount) } else { KeychainStore.save(clean, account: ClaudeClient.keyAccount) }
        hasClaudeKey = ClaudeClient.currentKey != nil
    }
    // MARK: Floor plans

    /// Варианты дизайна, которые положил в комнату ИИ (`addDesign`), пока её могли править в другом окне.
    private var arrivedDesigns: Set<UUID> = []
    /// Съёмки, которые стали прежней комнатой («Переснять»): камера дописывает их ещё несколько минут.
    var retakes: [FloorPlan.ID: RoomRetake] = [:]

    /// Сохранить комнату: новую — в открытый объект, известную — там, где она лежит (её могли перенести или переснять, пока
    /// правили). У студии и правки плана своя копия, а за это время в комнату мог прийти новый вариант дизайна или рендеры —
    /// они оплачены и остаются (`FloorPlan.keepingArrived`). Какой вариант выбран, отсюда не меняется — это `chooseDesign`.
    func savePlan(_ plan: FloorPlan) {
        guard planInAnyObject(plan.id) != nil else { floorPlans.insert(plan, at: 0); return }
        updatePlanInAnyObject(storedPlan(plan.id).map { plan.keepingArrived(in: $0, arrived: arrivedDesigns) } ?? plan)
    }

    /// План в открытом объекте или в любом другом: скан дособирается в фоне, а человек уже мог открыть другой объект.
    /// Съёмка, которая стала прежней комнатой, — какой её сохранила камера: 3D‑модель и детали дописываются в неё.
    func planInAnyObject(_ id: FloorPlan.ID) -> FloorPlan? {
        if let plan = storedPlan(id) { return plan }
        return retakes[id].flatMap { storedPlan($0.room) == nil ? nil : $0.scan }
    }

    private func storedPlan(_ id: FloorPlan.ID) -> FloorPlan? {
        if let plan = floorPlans.first(where: { $0.id == id }) { return plan }
        for workspace in projectWorkspaces where workspace.id != activeProjectID {
            if let plan = workspace.floorPlans.first(where: { $0.id == id }) { return plan }
        }
        // Скан после ремонта уже лежит внутри своей комнаты.
        return projectWorkspaces.lazy.compactMap { $0.works?.scans.first { $0.plan?.id == id }?.plan }.first
    }

    /// Записать уже существующий план ровно таким там, где он лежит, — не добавляя его в открытый объект. Для тех, кто взял
    /// его из хранилища и сразу возвращает. Съёмка, которая стала прежней комнатой, дописывается в неё.
    func updatePlanInAnyObject(_ plan: FloorPlan) {
        if absorbRetake(plan) { return }
        if let index = floorPlans.firstIndex(where: { $0.id == plan.id }) { floorPlans[index] = plan; return }
        for index in projectWorkspaces.indices where projectWorkspaces[index].id != activeProjectID {
            guard let at = projectWorkspaces[index].floorPlans.firstIndex(where: { $0.id == plan.id }) else { continue }
            editObject(index, plans: true) { $0.floorPlans[at] = plan }
            return
        }
        for index in projectWorkspaces.indices {
            guard let at = projectWorkspaces[index].works?.scans.firstIndex(where: { $0.plan?.id == plan.id }) else { continue }
            editObject(index) { $0.works?.scans[at].plan = plan }
            return
        }
    }

    private func absorbRetake(_ scan: FloorPlan) -> Bool {
        guard storedPlan(scan.id) == nil, var retake = retakes[scan.id], let room = storedPlan(retake.room) else { return false }
        let merged = retake.absorb(scan, into: room)
        retakes[scan.id] = retake
        updatePlanInAnyObject(merged)
        return true
    }

    /// Готовый вариант дизайна — в свою комнату, даже если открыт другой объект или комнату туда перенесли; он сразу
    /// выбран. `project` оставлен для студии: комнату находим по номеру. false — комнаты уже нет, класть некуда.
    @discardableResult
    func addDesign(_ proposal: DesignProposal, planID: FloorPlan.ID, project: UUID? = nil) -> Bool {
        guard var plan = storedPlan(planID) else { return false }
        guard !plan.proposals.contains(where: { $0.id == proposal.id }) else { return true }
        plan.proposals.append(proposal)
        arrivedDesigns.insert(proposal.id)
        updatePlanInAnyObject(plan)
        return true
    }

    // MARK: Apartments (rooms of one scan)

    var apartments: [Apartment] { Apartment.group(floorPlans) }

    func renameApartment(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        floorPlans = floorPlans.map { plan in
            var renamed = plan
            if plan.apartmentID == id { renamed.apartmentName = clean }
            return renamed
        }
    }

    /// The rooms stay, each on its own.
    func ungroupApartment(_ id: UUID) {
        floorPlans = floorPlans.map { plan in
            var single = plan
            if plan.apartmentID == id { single.apartmentID = nil; single.apartmentName = nil }
            return single
        }
    }

    func deleteApartment(_ id: UUID) {
        for plan in floorPlans.filter({ $0.apartmentID == id }) { deletePlan(plan) }
    }

    /// Удалить комнату: скан, концепции, рендеры студии, презентации, примерку отделки, её прогулки и 360°.
    /// Оплаченное — в «Оплаченные» (DataDeletionCenter.purge(plan:)).
    func deletePlan(_ plan: FloorPlan) {
        DataDeletionCenter.purge(plan: plan, projectName: objectName(activeProjectID))
        // Название комнаты остаётся у её замечаний, даже когда самой комнаты уже нет.
        updateWorks { _ in }
        floorPlans.removeAll { $0.id == plan.id }
        // Сканы этой комнаты после ремонта — вместе с ней; замечания и акты остаются: это история работ.
        if objectWorks.scans.contains(where: { $0.roomID == plan.id }) { updateWorks { $0.scans.removeAll { $0.roomID == plan.id } } }
        // Работы комнаты (расчёт материалов) уходят вместе с ней.
        if let activeProjectID, let index = projectWorkspaces.firstIndex(where: { $0.id == activeProjectID }),
           projectWorkspaces[index].roomWorks?[plan.id.uuidString] != nil {
            projectWorkspaces[index].roomWorks?[plan.id.uuidString] = nil
            scheduleSave(projectWorkspaces, key: "projectWorkspaces")
        }
        // И строки сметы: свои работы и материалы её стен.
        var settings = objectPriceSettings
        if !settings.takeWorks(of: [plan.id]).isEmpty { objectPriceSettings = settings }
        DataDeletionCenter.announce()
    }
    nonisolated static func planModelFolder() throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MarkaryanRoomScans", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    func planModelURL(_ plan: FloorPlan) -> URL? {
        guard let name = plan.modelFilename, let folder = try? Self.planModelFolder() else { return nil }
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Saved presentations (the PDF and pictures of a concept, kept on the iPhone)

    static func presentationsFolder() throws -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MarkaryanPresentations", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Keeps a finished presentation with its concept: opening the plan again shows it without paying for new renders.
    /// `pdf` — nil, пока рисуются остальные ракурсы: PDF соберётся в конце. `shots` — сколько ракурсов заказали: по ним видно,
    /// сколько вышло, и дорисовать можно только недостающие (`RoomRenders`). `startedAt` — когда начали рисовать: мебель
    /// поправили, пока картинки рисовались, — они уже устарели.
    @discardableResult
    func savePresentation(pdf: URL?, pictures: [PresentationFiles.Shot], engine: String?, proposalID: UUID, planID: UUID,
                          shots: Int? = nil, startedAt: Date? = nil) async throws -> SavedPresentation {
        let folder = try Self.presentationsFolder().appendingPathComponent(proposalID.uuidString, isDirectory: true)
        let input = HouseBuildBox(value: pictures)
        let saved = try await Task.detached(priority: .userInitiated) { try PresentationFiles.prepare(folder, pdf: pdf, shots: input.value) }.value
        try PresentationFiles.swap(folder)
        let record = SavedPresentation(createdAt: startedAt ?? Date(), folder: proposalID.uuidString, pdf: pdf?.lastPathComponent ?? "", pictures: saved, engine: engine, shots: shots)
        // Пока картинки рисовались, могли открыть другой объект: оплаченное ложится в свою комнату, где бы она ни была.
        if var plan = storedPlan(planID), let index = plan.proposals.firstIndex(where: { $0.id == proposalID }) {
            plan.proposals[index].presentation = record
            updatePlanInAnyObject(plan)
        }
        return record
    }

    /// A file of a saved presentation, if it is still on the iPhone.
    func presentationFile(_ record: SavedPresentation, _ name: String) -> URL? {
        guard !name.isEmpty, let folder = try? Self.presentationsFolder() else { return nil }
        let url = folder.appendingPathComponent(record.folder, isDirectory: true).appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Файлы презентации удалили из «Моих файлов» — вариант дизайна о ней больше не помнит.
    func forgetPresentation(_ proposal: UUID) {
        let plans = floorPlans + projectWorkspaces.filter { $0.id != activeProjectID }.flatMap(\.floorPlans)
        guard var plan = plans.first(where: { $0.proposals.contains { $0.id == proposal } }),
              let index = plan.proposals.firstIndex(where: { $0.id == proposal }) else { return }
        plan.proposals[index].presentation = nil
        updatePlanInAnyObject(plan)
    }

    /// Counts bar/board/pipe ends on a photo with Claude vision.
    /// Returns centres in 0…1 image coordinates; the user then corrects them by tapping.
    /// - Parameter object: what to count, or nil to let the AI recognise the material itself.
    /// `requestKey` — ключ этого счёта: повтор после обрыва связи или закрытия приложения сервер отдаёт без второй оплаты.
    func countObjectsOnPhoto(_ image: UIImage, object: String?, requestKey: String? = nil) async throws -> CountAnswer {
        guard var claude = claudeClient else { throw ClaudeError.api("ИИ не подключён: впишите OPENROUTER_API_KEY в AIServer.plist.") }
        if var server = claude as? ServerAIClient { server.requestKey = requestKey; claude = server }
        let target = object ?? "сначала сам определи, что изображено (арматура, трубы, доски, брус или другие предметы — гайки, болты, кирпичи, мешки и т.п.), и считай именно эти предметы"
        let system = """
        Ты точно считаешь предметы на фото. Что считать: \(target).
        В kind укажи тип: rebar (арматура), pipe (трубы), board (доски), timber (брус) или other (всё остальное). В objectName — короткое название по‑русски, например «Гайки М12» или «Арматура».
        Найди КАЖДЫЙ отдельный экземпляр (для пачек — каждый торец: круг арматуры или трубы, прямоугольник доски или бруса) и верни координаты его центра.
        Координаты: x и y от 0 до 1000, (0,0) — левый верхний угол изображения, (1000,1000) — правый нижний.
        Считай только нужные предметы, не считай фон, тени, отражения и посторонние вещи. Не пропускай частично закрытые предметы по краям и в кучах.
        Если торцов очень много, будь особенно внимателен к плотным рядам. Проверь каждый ряд: ничего не пропусти и не отметь дважды.
        sure — false только там, где правда не видно, предмет это или тень, щель или край соседнего; у остальных true. В note коротко напиши, насколько уверен и что мешало.
        """
        let schema: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(#"""
        {"type":"object","properties":{
          "points":{"type":"array","items":{"type":"object","properties":{"x":{"type":"number"},"y":{"type":"number"},"sure":{"type":"boolean"}},"required":["x","y"]}},
          "kind":{"type":"string","enum":["rebar","pipe","board","timber","other"]},
          "objectName":{"type":"string"},
          "note":{"type":"string"}},"required":["kind","objectName","points","note"]}
        """#.utf8))) as? [String: Any] ?? [:]
        let data = try await claude.structured(system: system, turns: [ClaudeTurn(role: .user, text: "Посчитай предметы на фото и верни центр каждого.", image: image)], toolName: "count_result", toolDescription: "Центры всех найденных торцов", schema: schema, maxTokens: 16000)
        let answer = try JSONDecoder().decode(CountAnswer.self, from: data)
        track("photo_count")
        registerMeaningfulAction()
        return answer
    }

    // MARK: Analytics (anonymous)

    func track(_ name: String) {
        guard !isExample, let url = serverURL("/v1/public/events") else { return }
        let payload: [String: Any] = ["name": name, "createdAt": ISO8601DateFormatter().string(from: .now), "appVersion": Brand.appVersion]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        Task { _ = try? await postJSON(url, body: body, timeout: 10) }
    }
}

// MARK: - Prices (W2A)
// Прайс работ (StudioPriceBook.swift): регион, уровень, ваши цены, черновые, электрика, сантехника, логистика,
// окна и двери, график и проверка сметы — для открытого объекта.

extension AppStore {
    /// Цены открытого объекта: уровень, свой коэффициент, что включать в смету, логистика, график, закрытые подсказки
    /// и цены только этого объекта (ProjectWorkspace.priceSettings). Без объекта — по умолчанию.
    var objectPriceSettings: ObjectPriceSettings {
        get { projectWorkspaces.first(where: { $0.id == activeProjectID })?.priceSettings ?? ObjectPriceSettings() }
        set {
            guard let activeProjectID, let index = projectWorkspaces.firstIndex(where: { $0.id == activeProjectID }),
                  projectWorkspaces[index].priceSettings != newValue else { return }
            projectWorkspaces[index].priceSettings = newValue
            scheduleSave(projectWorkspaces, key: "projectWorkspaces")
            // Отметка правки — соавторы не перезапишут новые цены объекта при слиянии.
            scheduleStamps()
            installPriceHooks()
        }
    }

    /// Цены объекта по его номеру: «Отменить» могли нажать, когда открыт уже другой.
    func editPriceSettings(of object: UUID, _ edit: (inout ObjectPriceSettings) -> Void) {
        guard object != activeProjectID else { edit(&objectPriceSettings); return }
        guard let index = projectWorkspaces.firstIndex(where: { $0.id == object }) else { return }
        var settings = projectWorkspaces[index].priceSettings ?? ObjectPriceSettings()
        edit(&settings)
        guard projectWorkspaces[index].priceSettings != settings else { return }
        editObject(index) { $0.priceSettings = settings }
    }

    // MARK: «В смету» на схеме «Электрика и трубы» (Core/EngineeringMoney.swift)

    /// Сумма под схемой, ₽ — ценами сметы открытого объекта; электрика — точками или по видам работ, как выбрано в смете.
    func networksTotal(_ money: EngineeringMoney) -> (work: Double, materials: Double) {
        money.total(studioEstimateOptions(), itemized: objectPriceSettings.electricItemized == true)
    }

    /// Схема уже в смете, ещё нет или с тех пор что‑то поправили — по этому кнопка под суммой.
    func networksInEstimate(_ money: EngineeringMoney) -> EngineeringMoney.InEstimate {
        money.inEstimate(objectPriceSettings) { roomWorks(for: $0) }
    }

    /// «Ещё … — примерно, в комнатах без дизайна»: электрика и сантехника сметы больше суммы схемы, когда у части комнат
    /// нет дизайна. Считает смету объекта — звать из `.task`, не при перерисовке; nil — разницы нет.
    func networksRest(_ money: EngineeringMoney) -> Double? {
        guard floorPlans.contains(where: { $0.proposals.isEmpty }), let quote = objectQuote() else { return nil }
        let groups = quote.groups.filter { ["Электрика", "Сантехника"].contains($0.group) }
        let whole = groups.reduce(0.0) { $0 + $1.total }, scheme = networksTotal(money)
        let rest = whole - scheme.work - scheme.materials
        return rest >= 1000 ? rest : nil
    }

    /// «В смету» и «Обновить в смете»: группы «Электрика» и «Сантехника» сметы — по этой схеме, той же суммой. Возвращает
    /// «Отменить» — прежний расчёт этого объекта; nil — объекта ещё нет, хранить смету негде.
    func putNetworksInEstimate(_ money: EngineeringMoney) -> (() -> Void)? {
        guard let object = activeProjectID else { return nil }
        let before = objectPriceSettings
        editPriceSettings(of: object) { $0.take(money.takeoff) }
        // Точки, вписанные руками, главнее схемы: пока они стоят, сумма сметы другая.
        var typed: [(room: UUID, electric: Int?, plumbing: Int?)] = []
        for room in money.takeoff.rooms {
            guard var works = roomWorks(for: room.id), works.typedPoints else { continue }
            typed.append((room.id, works.electricPointsOverride, works.plumbingPoints))
            works.electricPointsOverride = nil
            works.plumbingPoints = nil
            setRoomWorks(works, for: room.id)
        }
        return { [weak self] in
            guard let self else { return }
            editPriceSettings(of: object) { $0.returnNetworks(from: before) }
            for item in typed {
                guard var works = roomWorks(for: item.room) else { continue }
                works.electricPointsOverride = item.electric
                works.plumbingPoints = item.plumbing
                setRoomWorks(works, for: item.room)
            }
        }
    }

    /// «Цены: Воронеж, ориентир ×0,8» — чип в заголовке смет (уже переведено).
    var priceRegionLabel: String { RegionPriceFactor.label(regionName: userRegion?.region, city: userRegion?.city) }

    /// Коэффициент работ объекта: свой для объекта → свой на iPhone → таблица региона (1 — Москва).
    var objectLaborFactor: Double { objectPriceSettings.laborFactor(regionName: userRegion?.region, city: userRegion?.city) }

    /// Ваши цены работ: «Мой прайс» на этом iPhone и поверх — цены этого объекта.
    var workPriceOverrides: [String: WorkPriceOverride] {
        var map = WorkPriceOverrides.all
        for item in objectPriceSettings.overrides ?? [] { map[item.code] = item }
        return map
    }

    /// Цена работы за единицу с источником («ваша цена», «рынок города», «ориентир») — для прайса и строк смет.
    func workPrice(_ code: String) -> WorksPriceBook.Resolved {
        WorksPriceBook.price(code, tier: objectPriceSettings.tier ?? .standard, factor: objectLaborFactor, overrides: workPriceOverrides)
    }

    /// Параметры живой сметы студии для открытого объекта: уровень, регион, ваши цены, черновые работы, электрика
    /// и сантехника по точкам, подъём и вывоз мусора. `settings` — посчитать с другими настройками (сравнение, превью).
    func studioEstimateOptions(_ settings: ObjectPriceSettings? = nil) -> StudioEstimate.Options {
        var inputs = priceInputs()
        if let settings { inputs.settings = settings }
        var options = Self.studioOptions(inputs.settings, region: inputs.region, city: inputs.city, floor: inputs.floor, works: inputs.works)
        options.objectRooms = inputs.rooms
        return options
    }

    /// Что смете нужно от открытого объекта (только значения — их можно читать из хуков StudioPriceBook).
    private func priceInputs() -> (settings: ObjectPriceSettings, region: String?, city: String?, floor: Int?, works: [String: RoomWorks],
                                      rooms: Set<UUID>) {
        (objectPriceSettings, userRegion?.region, userRegion?.city, passport.floor,
         projectWorkspaces.first(where: { $0.id == activeProjectID })?.roomWorks ?? [:],
         Set(floorPlans.map(\.id)))
    }

    nonisolated static func studioOptions(_ settings: ObjectPriceSettings, region: String?, city: String?, floor: Int?,
                                          works: [String: RoomWorks]) -> StudioEstimate.Options {
        func saved(_ plan: FloorPlan) -> RoomWorks? { works[plan.id.uuidString] ?? legacyRoomWorks(plan.id) }
        let itemized = settings.electricItemized == true
        return StudioEstimate.Options(settings: settings, regionName: region, city: city, floor: floor, overrides: WorkPriceOverrides.all,
                                      roomWorks: { saved($0) },
                                      electrics: { plan, proposal in
                                          ElectricPlanner.workQuantities(plan: plan, proposal: proposal, room: RoomKind.detect(plan: plan, proposal: proposal),
                                                                         itemized: itemized, pointsOverride: saved(plan)?.electricPointsOverride)
                                      })
    }

    /// Ставит цены приложения в чистые расчёты: рынок города для работ (WorksPriceBook.market) и для окон и дверей
    /// (StudioPriceBook.openingMarket) — только стороны строк с рыночными данными не старше 45 дней; и параметры
    /// живой сметы открытого объекта для `StudioEstimate.make(_:)` без параметров. Вызывается при обновлении прайса.
    func installPriceHooks() {
        // Расчёты приложения — по ценам своего объекта, а не примера.
        guard !isExample else { return }
        // Цена своего материала («Мои материалы») — и там, где студию ещё не открывали: сумма комнаты одна и та же.
        StudioPriceBook.userFloorPrice = { UserMaterialFiles.material($0)?.pricePerM2 }
        StudioPriceBook.userFinish = { UserMaterialFiles.material($0)?.finish }
        let book = priceBook
        let fresh = !book.isBase && book.coverage != "import" && Date().timeIntervalSince(book.updatedAt) < 45 * 86_400
        var labor: [String: Double] = [:]
        var openings: [String: StudioPriceBook.Price] = [:]
        if fresh {
            for line in book.lines {
                let sides = line.marketData ?? []
                if sides.contains("labor"), line.laborRate > 0 { labor[line.code] = line.laborRate }
                if line.scopes.contains("openings"), !sides.isEmpty {
                    openings[line.code] = StudioPriceBook.Price(material: sides.contains("material") ? line.materialRate : 0,
                                                                labor: sides.contains("labor") ? line.laborRate : 0)
                }
            }
        }
        let codes = WorksPriceBook.marketCodes
        WorksPriceBook.market = labor.isEmpty ? nil : { code in labor[codes[code] ?? code] }
        StudioPriceBook.openingMarket = openings.isEmpty ? nil : { code in openings[code] }
        StudioEstimate.defaultOptionsProvider = { [weak self] in
            // Смета строится и в фоне (PDF): там — без настроек объекта, как раньше.
            guard Thread.isMainThread, let self else { return nil }
            let inputs = MainActor.assumeIsolated { self.priceInputs() }
            var options = AppStore.studioOptions(inputs.settings, region: inputs.region, city: inputs.city, floor: inputs.floor, works: inputs.works)
            options.objectRooms = inputs.rooms
            return options
        }
    }

    /// Свой коэффициент работ на этом iPhone (0,5–1,5; nil — по таблице региона): базовый прайс пересчитывается сразу.
    func setRegionPriceOverride(_ value: Double?) {
        RegionPriceFactor.userOverride = value
        if priceBook.isBase { priceBook = Self.regionalBase(for: userRegion) } else { objectWillChange.send() }
        installPriceHooks()
    }

    /// Своя цена работы: в «Мой прайс» (все объекты) или только для этого объекта. Обе цены nil — убрать свою цену.
    func setWorkPrice(_ item: WorkPriceOverride, objectOnly: Bool = false) {
        if objectOnly {
            var settings = objectPriceSettings
            var list = (settings.overrides ?? []).filter { $0.code != item.code }
            if !item.isEmpty {
                var stamped = item
                stamped.updatedAt = .now
                list.append(stamped)
            }
            settings.overrides = list.isEmpty ? nil : list
            objectPriceSettings = settings
        } else {
            WorkPriceOverrides.set(item)
            objectWillChange.send()
            installPriceHooks()
        }
    }

    /// «Мой прайс» из файла CSV (Excel, Numbers): цены найденных работ и новые свои работы. Возвращает (цен, новых работ).
    @discardableResult
    func importWorkPrices(_ text: String) -> (prices: Int, added: Int) {
        let result = WorksPriceCSV.apply(WorksPriceCSV.importRows(WorksPriceCSV.parse(text)))
        objectWillChange.send()
        installPriceHooks()
        return result
    }

    /// «Мой прайс» в CSV: ваши цены и ориентир × регион для остального.
    func exportWorkPricesCSV() -> String {
        WorksPriceCSV.export(overrides: workPriceOverrides, factor: objectLaborFactor, tier: objectPriceSettings.tier ?? .standard)
    }

    /// Поле «Цена работы» калькулятора: ваша цена → рынок города → ориентир × регион × уровень; nil — работы нет в прайсе.
    func calculatorLaborPrice(_ kind: CalculationKind) -> Double? {
        guard let code = kind.laborCode else { return nil }
        let value = workPrice(code).value
        return value > 0 ? value : nil
    }

    /// График работ по смете: бригада, начало и субботы — из настроек объекта, день мастера × коэффициент региона.
    func workSchedule(_ estimate: StudioEstimate) -> WorkSchedule {
        let settings = objectPriceSettings
        return WorkSchedule.make(estimate, crewSize: settings.crew, start: settings.startDate ?? Date(), workSaturdays: settings.workSaturdays ?? false,
                                 dayRate: (WorkSchedule.moscowDayRate * objectLaborFactor).rounded())
    }

    /// Эконом / Стандарт / Премиум для комнат открытого объекта — те же суммы, что на карточках «Сколько стоит ремонт».
    func compareTiers(_ rooms: [(plan: FloorPlan, proposal: DesignProposal?)]) -> [TierSummary] {
        var options = studioEstimateOptions()
        return WorkTier.allCases.map { tier in
            options.tier = tier
            let quote = RepairQuote.studio(rooms, options: options)
            return TierSummary(tier: tier, estimate: quote.estimate, area: quote.area, weeks: workSchedule(quote.estimate).weeks)
        }
    }

    /// «Выбрать этот вариант»: уровень объекта.
    func chooseTier(_ tier: WorkTier?) {
        var settings = objectPriceSettings
        settings.tier = tier
        objectPriceSettings = settings
    }

    /// Проверка сметы: забытые работы (закрытые «Не нужно» не показываются).
    func estimateHints(_ rooms: [(plan: FloorPlan, proposal: DesignProposal?)], estimate: StudioEstimate, sockets: [UUID: Int] = [:]) -> [EstimateHint] {
        EstimateLint.check(rooms: rooms, estimate: estimate, settings: objectPriceSettings, roomWorks: { self.roomWorks(for: $0.id) }, sockets: sockets)
    }

    /// «Добавить»: включить работу в комнате и в смете объекта (черновые, электрика, логистика).
    func applyEstimateHint(_ hint: EstimateHint) {
        guard let fix = hint.fix else { return }
        switch fix {
        case .waterproofing(let id), .puttyForPaint(let id), .primer(let id), .selfLeveling(let id):
            let plan = floorPlans.first { $0.id == id }, design = plan?.proposals.last
            var works = roomWorks(for: id) ?? RoomWorks.suggested(for: RoomKind.detect(plan: plan, proposal: design), design: design)
            EstimateLint.apply(fix, to: &works)
            setRoomWorks(works, for: id)
        case .electrics, .logistics, .rough, .openings:
            break
        }
        var settings = objectPriceSettings
        EstimateLint.apply(fix, to: &settings)
        objectPriceSettings = settings
        installPriceHooks()
    }

    /// «Не нужно»: подсказка больше не показывается на этом объекте.
    func dismissEstimateHint(_ hint: EstimateHint) {
        var settings = objectPriceSettings
        EstimateLint.dismiss(hint, in: &settings)
        objectPriceSettings = settings
    }

    /// Перенести живую смету в бюджет объекта: суммы по этапам — плановые суммы статей (у дома и помещения — их статьи).
    /// Возвращает число статей.
    @discardableResult
    func applyStudioEstimateToBudget(_ estimate: StudioEstimate) -> Int {
        putToBudget(budgetTransfer(estimate))
    }

    /// Статья бюджета для этапа ремонта: у квартиры — как есть, у дома и помещения — их статьи (ProjectKind.budgetTitles).
    nonisolated static func budgetTitle(_ stage: String, kind: ProjectKind) -> String {
        switch kind {
        case .apartment:
            return stage
        case .house:
            switch stage {
            case "Электрика", "Сантехника": return "Инженерия"
            case "Двери и окна": return "Коробка"
            case "Доставка и вывоз мусора": return "Доставка и техника"
            default: return "Отделка"
            }
        case .premises:
            switch stage {
            case "Электрика": return "Электрика и слаботочка"
            case "Двери и окна": return "Отделка"
            case "Мебель и техника": return "Вывеска и оборудование"
            default: return stage
            }
        }
    }
}
