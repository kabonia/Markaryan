import SwiftUI
import RealityKit
import SceneKit
import ModelIO
import QuickLook
import QuickLookThumbnailing
import UniformTypeIdentifiers

// MARK: - «Предмет в 3D»: 3D‑копия предмета, кучи или двора (Apple Object Capture, сборка прямо на iPhone), модели из файлов,
// а дальше — польза: замеры пальцем, объём кучи по касанию, тонны и рейсы вывоза, примерка камерой, файлы и рендер.

struct PhotoScanItem: Codable, Identifiable, Hashable {
    var id: UUID
    var title: String
    var area: Bool
    var createdAt: Date
    /// Куча или яма: её считают, а не ставят в комнату.
    var heap: Bool?
}

@MainActor enum PhotoScanStore {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PhotoScans", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
    static func folder(_ id: UUID) -> URL {
        let f = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }
    static func model(_ id: UUID) -> URL { folder(id).appendingPathComponent("model.usdz") }
    /// Модель до правки руками (чтобы вернуть).
    static func original(_ id: UUID) -> URL { folder(id).appendingPathComponent("model-original.usdz") }
    /// Кадры съёмки (для сборки на Mac в полном качестве), если остались; размер, МБ.
    static func photos(_ id: UUID) -> (url: URL, megabytes: Int)? {
        let dir = root.appendingPathComponent(id.uuidString).appendingPathComponent("Images", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        guard !files.isEmpty else { return nil }
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return (dir, max(1, bytes / 1_048_576))
    }
    static func deletePhotos(_ id: UUID) { try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString).appendingPathComponent("Images")) }
    static func list() -> [PhotoScanItem] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
                  var item = try? JSONDecoder().decode(PhotoScanItem.self, from: data),
                  FileManager.default.fileExists(atPath: dir.appendingPathComponent("model.usdz").path) else { return nil }
            // Кучи прежних версий помечены только в записи о съёмке.
            if item.heap == nil, note(dir)?.heap == true { item.heap = true }
            return item
        }.sorted { $0.createdAt > $1.createdAt }
    }
    /// Съёмка без модели: приложение закрылось во время съёмки или сборки, кадры остались.
    struct Unfinished: Identifiable, Equatable {
        let id: UUID
        let area: Bool
        let heap: Bool
        let createdAt: Date
        let shots: Int
        /// Собрать модель можно от 20 кадров — как «Готово» при съёмке.
        var enough: Bool { shots >= 20 }
    }
    private struct CaptureNote: Codable { var area: Bool; var heap: Bool; var createdAt: Date }
    private static func note(_ dir: URL) -> CaptureNote? {
        (try? Data(contentsOf: dir.appendingPathComponent("capture.json"))).flatMap { try? JSONDecoder().decode(CaptureNote.self, from: $0) }
    }

    /// Что снимаем — в начале съёмки: по этой записи незаконченная съёмка показывается в списке.
    static func noteCapture(_ id: UUID, area: Bool, heap: Bool) {
        if let data = try? JSONEncoder().encode(CaptureNote(area: area, heap: heap, createdAt: Date())) {
            try? data.write(to: folder(id).appendingPathComponent("capture.json"), options: .atomic)
        }
    }

    static func unfinished() -> [Unfinished] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return dirs.compactMap { dir -> Unfinished? in
            guard let id = UUID(uuidString: dir.lastPathComponent),
                  !fm.fileExists(atPath: dir.appendingPathComponent("meta.json").path) else { return nil }
            let shots = ((try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent("Images").path)) ?? []).filter { !$0.hasPrefix(".") }.count
            guard shots > 0 else { return nil }
            // Съёмки прежних версий — без записи: считаем предметом.
            let note = note(dir)
            let created = note?.createdAt ?? (try? dir.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            return Unfinished(id: id, area: note?.area ?? false, heap: note?.heap ?? false, createdAt: created, shots: shots)
        }.sorted { $0.createdAt > $1.createdAt }
    }
    static func deleteUnfinished(_ id: UUID) { try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString)) }

    static func item(_ id: String) -> PhotoScanItem? { list().first { $0.id.uuidString == id } }
    static func save(_ item: PhotoScanItem) {
        if let data = try? JSONEncoder().encode(item) { try? data.write(to: folder(item.id).appendingPathComponent("meta.json")) }
        if DataLedger.project(of: .photoScan, key: item.id.uuidString) == nil { DataLedger.record(.photoScan, key: item.id.uuidString) }
    }
    /// Удалить модель: оплаченная 3D‑модель уходит в «Оплаченные» (Профиль → История кредитов).
    static func delete(_ id: UUID) {
        DataDeletion.remove(.photoScan, key: id.uuidString, title: item(id.uuidString)?.title ?? "3D‑модель")
        ObjectLinks.shared.unlink(.photoScan, id: id.uuidString)
    }

    /// Можно ли снимать на этом iPhone (лидар, iOS 17+). В симуляторе — нет.
    static var captureSupported: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return ObjectCaptureSession.isSupported
        #endif
    }
    static var areaSupported: Bool { if #available(iOS 18.0, *) { return captureSupported } else { return false } }
}

// MARK: Мои 3D‑модели: снятые и из файла — одним списком

/// Модель человека: снята камерой или загружена из файла.
enum OwnModel: Identifiable, Hashable {
    case scanned(PhotoScanItem)
    case file(ImportedModels.Meta)

    var id: String {
        switch self {
        case .scanned(let item): return "scan-" + item.id.uuidString
        case .file(let meta): return "file-" + meta.key
        }
    }
    var title: String {
        switch self {
        case .scanned(let item): return item.title.tr
        case .file(let meta): return meta.name
        }
    }
    var date: Date {
        switch self {
        case .scanned(let item): return item.createdAt
        case .file(let meta): return meta.createdAt
        }
    }

    /// Все модели, новые сверху.
    @MainActor static func all() -> [OwnModel] {
        (PhotoScanStore.list().map(OwnModel.scanned) + ImportedModels.all().map(OwnModel.file)).sorted { $0.date > $1.date }
    }
}

extension ImportedModels {
    static func rename(_ key: String, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, var meta = meta(key) else { return }
        meta.name = clean
        if let data = try? JSONEncoder().encode(meta) { try? data.write(to: directory(key).appendingPathComponent("meta.json"), options: .atomic) }
    }
}

/// Своя модель — в комнату: в её дизайн, в настоящем размере и на свободное место.
@MainActor enum ModelToRoom {
    /// Снятая вещь — в «Мои модели», чтобы её можно было ставить: размеры настоящие, спрашивать нечего. Второй раз — та же модель.
    static func adopt(_ item: PhotoScanItem, title: String) async throws -> ImportedModels.Meta {
        let note = PhotoScanStore.folder(item.id).appendingPathComponent("room.txt"), model = PhotoScanStore.model(item.id)
        if let key = try? String(contentsOf: note, encoding: .utf8), let ready = ImportedModels.meta(key), changed(note) > changed(model) { return ready }
        // В свою папку: рядом с моделью лежат сотни кадров съёмки, комнате они не нужны.
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("room-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let copy = temp.appendingPathComponent("model.usdz")
        try FileManager.default.copyItem(at: model, to: copy)
        let loaded = try await Task.detached(priority: .userInitiated) { () throws -> HouseBuildBox<SCNScene> in
            let scene = try ImportedModels.load(copy)
            SCNTransaction.flush()
            return HouseBuildBox(value: scene)
        }.value
        let made = ImportedModels.normalized(loaded.value, unit: 1, tilt: 0, turn: 0)
        let meta = try ImportedModels.store(from: copy, name: title.tr, unit: 1, tilt: 0, turn: 0, mount: .floor, preview: made.node, size: made.size)
        try? meta.key.write(to: note, atomically: true, encoding: .utf8)
        return meta
    }

    private static func changed(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// Встанет ли вещь в комнату: nil — встанет, иначе — что мешает.
    static func trouble(_ meta: ImportedModels.Meta, in plan: FloorPlan) -> String? {
        guard meta.mount == .floor else { return nil }
        let piece = DesignFurniture(name: meta.name, kind: meta.mount.kind, x: 0, y: 0, width: meta.width, depth: meta.depth, rotation: 0, height: meta.height)
        if plan.ceilingHeight > 1.5, meta.height > plan.ceilingHeight { return "Выше потолка".tr }
        let own = plan.chosenProposal?.furniture ?? ProStudioController.scannedFurniture(plan)
        let all = own + [FurnitureEditor.placeNew(piece, plan: plan, furniture: own)]
        guard LayoutCheck.issues(plan: plan, furniture: all).contains(where: { $0.items.contains(all.count - 1) }) else { return nil }
        return "Свободного места нет — придётся что‑то сдвинуть".tr
    }

    /// false — комнаты больше нет.
    static func place(_ meta: ImportedModels.Meta, in planID: UUID, store: AppStore) -> Bool {
        guard var plan = store.floorPlans.first(where: { $0.id == planID }) else { return false }
        var piece = DesignFurniture(name: meta.name, kind: meta.mount.kind, x: 0, y: 0, width: meta.width, depth: meta.depth, rotation: 0, height: meta.height)
        piece.asset = meta.key
        let ceiling = plan.ceilingHeight > 1.5 ? plan.ceilingHeight : 2.7
        switch meta.mount {
        case .wall: piece.elevation = max(0.05, min(ceiling - meta.height - 0.05, 1.5 - meta.height / 2))
        case .ceiling: piece.elevation = max(0.05, ceiling - meta.height - 0.01)
        case .floor, .flat: break
        }
        if plan.proposals.isEmpty {
            // Комната без дизайна: предметы, которые видел скан, становятся мебелью — как при первой правке в 3D‑студии.
            var own = DesignProposal()
            own.title = "Мой дизайн".tr
            own.furniture = ProStudioController.scannedFurniture(plan)
            own.layoutVersion = 2
            plan.proposals.append(own)
        }
        let last = plan.proposals.count - 1
        plan.proposals[last].furniture.append(FurnitureEditor.placeNew(piece, plan: plan, furniture: plan.proposals[last].furniture))
        plan.proposals[last].editedAt = Date()
        plan.editedAt = Date()
        store.savePlan(plan)
        store.track("model_to_room")
        return true
    }
}

/// В какую комнату поставить модель. Комнат нет — «Добавить комнату».
private struct ModelRoomPicker: View {
    let meta: ImportedModels.Meta
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Комната → что мешает; пустая строка — встанет.
    @State private var fits: [UUID: String] = [:]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if store.floorPlans.isEmpty {
                        MaketEmptyState(clip: "scan", title: "Комнат пока нет", text: "Модель сохранена. Добавьте комнату — и поставьте её туда.", button: "Добавить комнату", icon: "plus") { go(.addRoom) }
                    } else {
                        MaketActionGroup {
                            ForEach(store.floorPlans) { plan in
                                MaketActionRow(symbol: "square.split.bottomrightquarter", title: plan.name.tr, detail: detail(plan), separator: plan.id != store.floorPlans.last?.id, clip: "apartment") {
                                    if ModelToRoom.place(meta, in: plan.id, store: store) { Haptics.success(); go(.studioRoom(plan.id)) }
                                }
                            }
                        }
                    }
                }
                .padding(20).readableWidth()
            }
            .screenBackground()
            .pageTitle("В какую комнату?")
            .windowBar("Отмена") { dismiss() }
        }
        .presentationDetents([.medium, .large])
        .task {
            for plan in store.floorPlans {
                fits[plan.id] = ModelToRoom.trouble(meta, in: plan) ?? ""
                await Task.yield()
            }
        }
    }

    private func detail(_ plan: FloorPlan) -> String {
        guard let trouble = fits[plan.id] else { return Units.area(plan.area) }
        return Units.area(plan.area) + " · " + (trouble.isEmpty ? "встанет".tr : trouble)
    }

    /// Навигатор сам закроет этот лист и откроет студию, когда он уйдёт.
    private func go(_ place: AppPlace) { AppNavigator.shared.go(place) }
}

/// Модель из файла: посмотреть, покрутить и поставить в комнату.
private struct ImportedModelView: View {
    let meta: ImportedModels.Meta
    let place: () -> Void
    @State private var scene: SCNScene?
    @State private var failed = false
    @State private var arURL: URL?

    private var size: String { [meta.width, meta.depth, meta.height].map { Units.length($0) }.joined(separator: " × ") }

    var body: some View {
        ZStack {
            if let scene {
                SceneView(scene: scene, options: [.allowsCameraControl, .autoenablesDefaultLighting])
                    .accessibilityLabel(Text(verbatim: meta.name)).accessibilityHint(Text("Крутите и приближайте пальцами"))
            } else if failed {
                MaketEmptyState(symbol: "cube", title: "Модель не открылась", text: "Файл повреждён. Удалите модель и загрузите её ещё раз.", page: true)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomLeading) {
            if scene != nil {
                Label(size, systemImage: "ruler").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 12).padding(.vertical, 8).glassSurface(in: MaketPlate()).padding(14).allowsHitTesting(false)
            }
        }
        .maketPinned {
            PrimaryButton(title: "Поставить в комнату", icon: "plus") { place() }.disabled(scene == nil)
            if ["usdz", "reality"].contains((meta.file as NSString).pathExtension.lowercased()) {
                MaketButton(title: "Примерить у себя", icon: "arkit", primary: false, fill: true) { arURL = ImportedModels.file(meta) }
            }
        }
        .screenBackground()
        .pageTitle(meta.name)
        .hidesFloatingTabBar()
        .quickLookPreview($arURL)
        .task {
            let node = ImportedModels.node(meta.key, width: meta.width, depth: meta.depth, height: meta.height)
            guard let node else { failed = true; return }
            let made = SCNScene()
            made.background.contents = UIColor(Theme.background)
            made.rootNode.addChildNode(node)
            scene = made
        }
    }
}

// MARK: Список и запуск

struct PhotoScanHubView: View {
    /// Для снимков экрана: как на iPhone Pro.
    var demo = false
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var models: [OwnModel] = []
    @State private var unfinished: [PhotoScanStore.Unfinished] = []
    @State private var resuming: PhotoScanStore.Unfinished?
    @State private var deleting: PhotoScanStore.Unfinished?
    @State private var capture: CaptureRequest?
    /// Объяснение перед первой съёмкой такого рода.
    @State private var guide: ShootKind?
    @State private var opened: PhotoScanItem?
    @State private var openedFile: ImportedModels.Meta?
    @State private var lidar = false
    @State private var showLocked = false
    @State private var showFiles = false
    @State private var importing: Importing?
    @State private var placing: ImportedModels.Meta?
    @State private var renaming: OwnModel?
    @State private var newName = ""
    @State private var problem: String?
    /// Куча или яма: после сборки модель открывается сразу с инструментом «Объём».
    @State private var openTool: PhotoModelView.Tool = .look
    struct CaptureRequest: Identifiable { let id = UUID(); let area: Bool; var heap = false }
    struct Importing: Identifiable { let id = UUID(); let url: URL; var toRoom = false }

    private var pro: Bool { demo || PhotoScanStore.captureSupported }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !unfinished.isEmpty { unfinishedSection }
                if pro { shoot; fileRow; myModels } else { ordinary }
                after
            }
            .padding(20)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .pageTitle("Предмет в 3D")
        .featureIntro(.photoScan, auto: false)
        .hidesFloatingTabBar()
        .modifier(HubCovers(resuming: $resuming, capture: $capture, lidar: $lidar, reload: reload, done: done))
        .shootGuide($guide) { film($0) }
        .confirmationDialog("Удалить кадры этой съёмки?", isPresented: shown($deleting), titleVisibility: .visible) {
            // Что удаляем и что переименовываем, запоминаем сразу: окно, закрываясь, стирает выбор.
            if let draft = deleting {
                Button("Удалить", role: .destructive) {
                    PhotoScanStore.deleteUnfinished(draft.id)
                    withAnimation { reload() }
                }
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Название модели", isPresented: shown($renaming)) {
            TextField("Например, «Куча песка у ворот»", text: $newName)
            if let model = renaming { Button("Сохранить") { rename(model) } }
            Button("Отмена", role: .cancel) {}
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { picked($0) }
        .sheet(item: $importing) { draft in
            NavigationStack {
                ModelImportSheet(url: draft.url, use: draft.toRoom ? .room : .library) { meta in
                    importing = nil
                    reload()
                    // Лист загрузки ещё закрывается: следующий — когда он уйдёт.
                    if draft.toRoom { Task { try? await Task.sleep(for: .milliseconds(500)); placing = meta } }
                }
            }
        }
        .sheet(item: $placing) { ModelRoomPicker(meta: $0) }
        .navigationDestination(item: $opened) { item in PhotoModelView(item: item, initialTool: openTool) { reload() } }
        .navigationDestination(item: $openedFile) { meta in ImportedModelView(meta: meta) { placing = meta } }
        .onAppear { reload() }
    }

    private func shown<T>(_ value: Binding<T?>) -> Binding<Bool> { Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } }) }

    private func reload() {
        models = OwnModel.all()
        unfinished = PhotoScanStore.unfinished()
    }

    /// Съёмка кончилась — модель сразу на экране.
    private func done(_ item: PhotoScanItem, _ tool: PhotoModelView.Tool) {
        reload()
        openTool = tool
        opened = item
        store.registerMeaningfulAction()
    }

    // MARK: iPhone Pro: что снимаем

    private var shoot: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Что снимаем? Обойдёте с камерой — iPhone сам соберёт 3D‑модель. Бесплатно, 2–10 минут.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                MaketTile(clip: "carousel-item", title: "Предмет", note: "измерить и поставить в комнату", fills: true) { ask(.item) }
                MaketTile(clip: "shelf-pile", title: "Куча или яма", note: "сколько кубов, тонн и машин", fills: true) { ask(.heap) }
                yardTile
                MaketTile(clip: "shelf-scan", title: "Быстрый скан", note: "место как есть, за минуту и погрубее", fills: true) { lidar = true }
            }
            MaketActionGroup {
                PlaceRow(.pile, "ruler", "Кубы в куче без съёмки", "обойти, вписать размер — и готово", clip: "pile", last: true)
            }
        }
    }

    /// Первый раз — сначала объяснить, что получится и как снимать; дальше — сразу камера.
    private func ask(_ kind: ShootKind) {
        if kind.explained { film(kind) } else { guide = kind }
    }

    private func film(_ kind: ShootKind) { capture = CaptureRequest(area: kind == .yard, heap: kind == .heap) }

    @ViewBuilder private var yardTile: some View {
        if demo || PhotoScanStore.areaSupported {
            MaketTile(clip: "carousel-yard", title: "Двор", note: "длины и перепады высот", fills: true) { ask(.yard) }
        } else {
            MaketTile(clip: "carousel-yard", title: "Двор", note: "нужна iOS 18", playing: false, fills: true) { problem = "Двор снимается на iOS 18. Обновите iPhone: Настройки, «Основные», «Обновление ПО»." }
        }
    }

    // MARK: Обычный iPhone: сначала то, что здесь работает

    @ViewBuilder private var ordinary: some View {
        MaketActionGroup {
            PlaceRow(.pile, "mountain.2", "Сколько кубов в куче", "песок, щебень, грунт: без съёмки", clip: "pile")
            MaketActionRow(symbol: "folder", title: "Загрузить из файла", detail: "USDZ, GLB, OBJ, STL — для комнаты или участка", separator: true, clip: "box") { showFiles = true }
            PlaceRow(.roomByPhotos, "camera", "Размеры по фото", "комната по нескольким снимкам", clip: "photo", price: "vision", last: true)
        }
        if let problem { MaketDisabledReason(problem, symbol: "exclamationmark.triangle") }
        MaketActionGroup {
            MaketActionRow(symbol: "lock", title: "Ещё 4 способа — на iPhone Pro", detail: showLocked ? "нужен датчик глубины: iPhone 12 Pro и новее" : "предмет, куча или яма, двор, быстрый скан") {
                withAnimation(.snappy) { showLocked.toggle() }
            }
        }
        if showLocked { locked }
        myModels
    }

    private var locked: some View {
        HouseCard("На iPhone Pro") {
            lockedRow("Предмет", "3D‑копия мебели, техники или детали: примерить в комнате, показать мастеру.")
            lockedRow("Куча или яма", "Кубы, тонны и машины — точнее, чем по размерам.")
            lockedRow("Двор", "Замеры и перепады высот участка.")
            lockedRow("Быстрый скан", "Комната или уголок двора как есть, за минуту.")
        }
    }

    private func lockedRow(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var fileRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            MaketActionGroup {
                MaketActionRow(symbol: "folder", title: "Загрузить из файла", detail: "USDZ, GLB, OBJ, STL — для комнаты или участка", clip: "box") { showFiles = true }
            }
            if let problem { MaketDisabledReason(problem, symbol: "exclamationmark.triangle") }
        }
    }

    private func picked(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        do {
            switch try ImportedModels.read(urls) {
            case .model(let url): problem = nil; importing = Importing(url: url)
            case .image: problem = "Это картинка, а нужна 3D‑модель: USDZ, GLB, glTF, OBJ, STL или PLY."
            }
        } catch { problem = error.localizedDescription }
    }

    // MARK: Мои модели

    @ViewBuilder private var myModels: some View {
        SectionHeader("Мои 3D‑модели", note: models.isEmpty ? nil : "\(models.count)").padding(.top, 4)
        if models.isEmpty {
            Text(pro ? "Пока пусто. Снимите предмет или загрузите файл — модель появится здесь." : "Пока пусто. Загрузите файл — модель появится здесь.")
                .font(.subheadline).foregroundStyle(Theme.muted)
        } else {
            LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                ForEach(models) { model in tile(model) }
            }
        }
    }

    private func tile(_ model: OwnModel) -> some View {
        Button { Haptics.tap(); show(model) } label: { OwnModelTile(model: model) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .overlay(alignment: .topTrailing) {
                Menu { actions(model) } label: {
                    Image(systemName: "ellipsis").font(.headline).foregroundStyle(Theme.ink).frame(width: 44, height: 44)
                        .glassPanel(in: MaketPlate(), chip: true)
                }
                .padding(8)
                .accessibilityLabel(Text(String(format: "Ещё: %@".tr, model.title)))
            }
            .contextMenu { actions(model) }
    }

    @ViewBuilder private func actions(_ model: OwnModel) -> some View {
        Button { place(model) } label: { Label("Поставить в комнату", systemImage: "square.and.arrow.down.on.square") }
        Button { newName = model.title; renaming = model } label: { Label("Переименовать", systemImage: "pencil") }
        Button(role: .destructive) { remove(model) } label: { Label("Удалить", systemImage: "trash") }
    }

    private func show(_ model: OwnModel) {
        switch model {
        case .scanned(let item): openTool = item.heap == true ? .volume : .look; opened = item
        case .file(let meta): openedFile = meta
        }
    }

    private func place(_ model: OwnModel) {
        switch model {
        // У снятой модели сначала спросим, где она стоит и как повёрнута, — потом комната.
        case .scanned(let item): importing = Importing(url: PhotoScanStore.model(item.id), toRoom: true)
        case .file(let meta): placing = meta
        }
    }

    private func rename(_ model: OwnModel) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        switch model {
        case .scanned(var item): item.title = name; PhotoScanStore.save(item)
        case .file(let meta): ImportedModels.rename(meta.key, to: name)
        }
        reload()
    }

    private func remove(_ model: OwnModel) {
        switch model {
        case .scanned(let item): UndoCenter.shared.deleteModel(item) { withAnimation { reload() } }
        case .file(let meta):
            Haptics.tap()
            UndoCenter.shared.deleteOwnModel(meta) { withAnimation { reload() } }
        }
    }

    // MARK: Незаконченное и что дальше

    /// Кадры есть, а модели нет: собрать по ним или удалить.
    private var unfinishedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Съёмка не закончена")
            ForEach(unfinished) { draft in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        GradientIconTile(draft.area ? "map" : (draft.heap ? "mountain.2" : "cube"), size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text((draft.area ? "Двор" : (draft.heap ? "Куча или яма" : "Предмет")).tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(verbatim: draft.createdAt.formatted(date: .abbreviated, time: .shortened) + " · " + String(format: "кадров: %lld".tr, draft.shots))
                                .font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    Text((draft.enough ? "Кадры сохранились — модель соберётся по ним." : "Кадров мало, нужно от 20. Удалите эти и снимите заново.").tr)
                        .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        if draft.enough, pro { MaketButton(title: "Собрать модель", icon: "cube", fill: true) { resuming = draft } }
                        MaketButton(title: "Удалить", icon: nil, primary: false) { deleting = draft }
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard()
            }
        }
    }

    private var after: some View {
        HouseCard("Что можно с моделью") {
            lockedRow("Измерить", "Коснитесь двух точек — длина, перепад высот, площадь.")
            lockedRow("Посчитать кучу или яму", "Одно касание — кубометры, тонны, машины и цена вывоза.")
            lockedRow("Примерить и отправить", "Поставить у себя через камеру, отдать ссылкой или файлом.")
            Button("Комнату снимайте в «Скане комнаты»") { open(.scanRoom) }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
    }
}

/// Съёмка поверх экрана — отдельным модификатором: иначе тело экрана компилятору не по силам.
private struct HubCovers: ViewModifier {
    @Binding var resuming: PhotoScanStore.Unfinished?
    @Binding var capture: PhotoScanHubView.CaptureRequest?
    @Binding var lidar: Bool
    let reload: () -> Void
    let done: (PhotoScanItem, PhotoModelView.Tool) -> Void

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $resuming, onDismiss: reload) { draft in
                PhotoCaptureView(resume: draft) { done($0, draft.heap ? .volume : .look) }
            }
            .fullScreenCover(item: $capture, onDismiss: reload) { request in
                PhotoCaptureView(area: request.area, heap: request.heap) { done($0, request.heap ? .volume : .look) }
            }
            .fullScreenCover(isPresented: $lidar) { LidarScanView { done($0, .look) } }
    }
}

private struct OwnModelTile: View {
    let model: OwnModel
    @State private var thumb: UIImage?

    private var heap: Bool {
        if case .scanned(let item) = model { return item.area || item.heap == true }
        return false
    }

    private var note: String {
        switch model {
        case .scanned(let item): return item.createdAt.formatted(date: .abbreviated, time: .omitted)
        case .file: return "из файла".tr
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Theme.panelRaised
                if let thumb { Image(uiImage: thumb).resizable().scaledToFit().padding(8) } else { Image(systemName: heap ? "mountain.2" : "cube").font(.title).foregroundStyle(Theme.faint) }
            }
            .frame(height: 124).frame(maxWidth: .infinity).clipped()
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: model.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .softCard(radius: 16)
        .accessibilityElement(children: .combine)
        .task(id: model.id) {
            switch model {
            case .file(let meta): thumb = ImportedModels.thumbnail(meta.key)
            case .scanned(let item):
                let request = QLThumbnailGenerator.Request(fileAt: PhotoScanStore.model(item.id), size: CGSize(width: 300, height: 240), scale: 2, representationTypes: .thumbnail)
                if let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumb = made.uiImage }
            }
        }
    }
}

// MARK: Съёмка (Object Capture) и сборка модели на iPhone

#if !targetEnvironment(simulator)
@MainActor final class PhotoCaptureModel: ObservableObject {
    enum Phase: Equatable { case capture, processing(Double), failed(String) }
    @Published var session: ObjectCaptureSession?
    @Published var phase: Phase = .capture
    let id: UUID
    let area: Bool
    var onModel: ((PhotoScanItem) -> Void)?
    private var photogrammetry: PhotogrammetrySession?
    private var cancelling = false
    /// Пересборка готовой модели по её кадрам (модель плохая): съёмки нет, старая модель живёт, пока новая не собрана.
    private let existing: PhotoScanItem?
    private var images: URL { PhotoScanStore.folder(id).appendingPathComponent("Images", isDirectory: true) }
    private var checkpoints: URL { PhotoScanStore.folder(id).appendingPathComponent("Checkpoints", isDirectory: true) }
    /// Новая модель при пересборке — сначала сюда; на место старой — только если собралась.
    private var rebuildOutput: URL { PhotoScanStore.folder(id).appendingPathComponent("model-rebuild.usdz") }

    init(area: Bool, heap: Bool = false) {
        self.area = area
        self.heap = heap
        self.id = UUID()
        self.existing = nil
        self.resumed = false
    }

    /// Незаконченная съёмка: модель собирается по оставшимся кадрам; отмена и сбой кадры не стирают.
    init(resume draft: PhotoScanStore.Unfinished) {
        self.area = draft.area
        self.heap = draft.heap
        self.id = draft.id
        self.existing = nil
        self.resumed = true
    }

    /// Сборка по готовым кадрам, без камеры: пересборка модели или незаконченная съёмка.
    var fromPhotos: Bool { isRebuild || resumed }
    private let heap: Bool
    private let resumed: Bool

    init(rebuild item: PhotoScanItem) {
        self.area = item.area
        self.id = item.id
        self.existing = item
        self.heap = item.heap == true
        self.resumed = false
    }

    var isRebuild: Bool { existing != nil }

    /// Кадров хватает, чтобы собрать модель ещё раз (как минимум для «Готово» при съёмке — 20).
    var canRebuild: Bool {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: images.path)) ?? []
        return files.count >= 20
    }

    /// «Собрать ещё раз»: по уже снятым кадрам, без новой съёмки.
    func rebuild() {
        if case .processing = phase { return }
        guard photogrammetry == nil else { return }
        // Кадров меньше 20 — собрать нельзя: говорим об этом, а не оставляем пустой экран с одним крестиком.
        guard canRebuild else { phase = .failed("Не хватило кадров — снимите ещё круг медленнее и с разной высоты."); return }
        cancelling = false
        session = nil
        phase = .processing(0)
        Task { [weak self] in await self?.reconstruct() }
    }

    func start() {
        try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: checkpoints, withIntermediateDirectories: true)
        PhotoScanStore.noteCapture(id, area: area, heap: heap)
        let s = ObjectCaptureSession()
        var configuration = ObjectCaptureSession.Configuration()
        configuration.checkpointDirectory = checkpoints
        // Больше кадров с разных сторон — чётче текстура.
        configuration.isOverCaptureEnabled = true
        s.start(imagesDirectory: images, configuration: configuration)
        session = s
        let updates = s.stateUpdates
        Task { [weak self] in
            var completed = false
            for await state in updates {
                if case .completed = state { completed = true; break }
                if case .failed(let error) = state {
                    if self?.cancelling == false { self?.phase = .failed(error.localizedDescription) }
                    return
                }
            }
            if completed { await self?.reconstruct() }
        }
    }

    /// Есть снятые кадры, которые пропадут при закрытии.
    var hasShots: Bool { (session?.numberOfShotsTaken ?? 0) > 0 || PhotoScanStore.photos(id) != nil }

    func cancel() {
        cancelling = true
        session?.cancel()
        session = nil
        photogrammetry?.cancel()
        photogrammetry = nil
        // Пересборку остановили — готовая модель и её кадры остаются.
        if existing != nil { try? FileManager.default.removeItem(at: rebuildOutput) }
        else if resumed { try? FileManager.default.removeItem(at: PhotoScanStore.model(id)) }
        else { PhotoScanStore.delete(id) }
    }

    /// Сборка модели прямо на iPhone (облегчённая детализация — так устроен iOS).
    /// Кадры съёмки остаются — по ним Mac соберёт модель в полном качестве.
    private func reconstruct() async {
        session = nil
        phase = .processing(0)
        let output = existing == nil ? PhotoScanStore.model(id) : rebuildOutput
        // Остаток прошлой неудачной сборки мешает новой.
        try? FileManager.default.removeItem(at: output)
        // На iPhone Apple собирает только облегчённую детализацию; полная — на Mac (Reality Composer Pro).
        let made = await build(detail: .reduced, output: output)
        guard made else {
            if cancelling { return }
            if case .processing = phase { phase = .failed("Не хватило кадров — снимите ещё круг медленнее и с разной высоты.") }
            return
        }
        if existing != nil {
            // Новая модель — на место старой; правка руками относилась к старой, её «исходник» больше не нужен.
            let model = PhotoScanStore.model(id)
            try? FileManager.default.removeItem(at: model)
            guard (try? FileManager.default.moveItem(at: output, to: model)) != nil else {
                phase = .failed("Не удалось сохранить новую модель. Попробуйте ещё раз.")
                return
            }
            try? FileManager.default.removeItem(at: PhotoScanStore.original(id))
        }
        // При пересборке — та же запись (название могли поменять — берём сохранённое).
        let item = existing.map { PhotoScanStore.item($0.id.uuidString) ?? $0 }
            ?? PhotoScanItem(id: id, title: (area ? "Двор" : heap ? "Куча" : "Предмет").tr, area: area, createdAt: Date(), heap: heap ? true : nil)
        PhotoScanStore.save(item)
        try? FileManager.default.removeItem(at: checkpoints)
        Haptics.success()
        onModel?(item)
    }

    private func build(detail: PhotogrammetrySession.Request.Detail, output: URL) async -> Bool {
        var configuration = PhotogrammetrySession.Configuration()
        configuration.checkpointDirectory = checkpoints
        if area { configuration.isObjectMaskingEnabled = false }
        do {
            let p = try PhotogrammetrySession(input: images, configuration: configuration)
            photogrammetry = p
            try p.process(requests: [.modelFile(url: output, detail: detail)])
            var failed = false
            for try await event in p.outputs {
                switch event {
                case .requestProgress(_, let fraction): phase = .processing(fraction)
                case .requestError: failed = true
                case .processingComplete, .processingCancelled:
                    photogrammetry = nil
                    return !failed && FileManager.default.fileExists(atPath: output.path)
                default: break
                }
            }
            return !failed && FileManager.default.fileExists(atPath: output.path)
        } catch {
            photogrammetry = nil
            return false
        }
    }
}

struct PhotoCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @StateObject private var model: PhotoCaptureModel
    @StateObject private var buzz = ScanBuzz()
    @StateObject private var orbit = OrbitTrail()
    /// «Ещё круг»: сколько раз попросили — после каждого кольцо начинается заново.
    @State private var rounds = 0
    @State private var confirmClose = false
    /// Крестик во время съёмки, когда кадры уже есть.
    @State private var confirmDiscard = false
    let onDone: (PhotoScanItem) -> Void
    /// Снимаем кучу или яму — в шапке своё название, а не «Предмет».
    private let heap: Bool

    init(area: Bool, heap: Bool = false, onDone: @escaping (PhotoScanItem) -> Void) {
        _model = StateObject(wrappedValue: PhotoCaptureModel(area: area, heap: heap))
        self.heap = heap
        self.onDone = onDone
    }

    /// Собрать модель по кадрам незаконченной съёмки.
    init(resume draft: PhotoScanStore.Unfinished, onDone: @escaping (PhotoScanItem) -> Void) {
        _model = StateObject(wrappedValue: PhotoCaptureModel(resume: draft))
        self.heap = draft.heap
        self.onDone = onDone
    }

    /// «Собрать ещё раз» готовую модель по её кадрам.
    init(rebuild item: PhotoScanItem, onDone: @escaping (PhotoScanItem) -> Void) {
        _model = StateObject(wrappedValue: PhotoCaptureModel(rebuild: item))
        self.heap = item.heap == true
        self.onDone = onDone
    }

    /// Что снимаем — в шапке съёмки.
    private var captureTitle: String { model.area ? "Двор" : (heap ? "Куча или яма" : "Предмет") }
    private var captureIcon: String { model.area ? "map.fill" : (heap ? "mountain.2.fill" : "cube.fill") }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let s = model.session {
                ObjectCaptureView(session: s).ignoresSafeArea().hidesAssistantOrb()
                VStack(spacing: 10) {
                    if let tip = feedback(s.feedback) {
                        Label(tip.tr, systemImage: "exclamationmark.circle.fill").modifier(CaptureHint(warning: true))
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer()
                    controls(s)
                }
                .padding(.top, 70).padding(.bottom, 30)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: feedback(s.feedback))
                .onChange(of: feedback(s.feedback)) { _, tip in if let tip { buzz.feel(tip, warning: true) } }
                .onChange(of: s.userCompletedScanPass) { _, whole in if whole { buzz.feel("круг", warning: false, done: true) } }
                .onChange(of: s.state == .capturing, initial: true) { _, on in if on, !model.area { orbit.start() } else { orbit.stop() } }
            }
            switch model.phase {
            case .processing(let f): processing(f)
            case .failed(let text): failed(text)
            case .capture: EmptyView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 10) {
                CircleGlassButton("xmark", label: "Закрыть", size: 48, tone: isCapturing ? .dark : .light) {
                    if case .processing = model.phase { confirmClose = true }
                    // Снятые кадры крестик стёр бы без вопроса.
                    else if !model.fromPhotos, model.hasShots { confirmDiscard = true }
                    else { model.cancel(); dismiss() }
                }
                Label(captureTitle.tr, systemImage: captureIcon)
                    .font(.headline).foregroundStyle(isCapturing ? Theme.onScene : Theme.ink)
                    .padding(.horizontal, 16).frame(minHeight: 48)
                    .glassSurface(in: MaketPlate(), tone: isCapturing ? .dark : .light)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.top, 6)
        }
        .holdsScreen(!model.fromPhotos && model.hasShots)
        .confirmationDialog("Закрыть съёмку? Снятое сотрётся.", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Удалить и закрыть", role: .destructive) { model.cancel(); dismiss() }
            Button("Продолжить", role: .cancel) {}
        }
        .confirmationDialog("Остановить сборку модели?", isPresented: $confirmClose, titleVisibility: .visible) {
            if model.fromPhotos {
                Button("Остановить", role: .destructive) { model.cancel(); dismiss() }
            } else {
                Button("Остановить и удалить", role: .destructive) { model.cancel(); dismiss() }
            }
            Button("Продолжить сборку", role: .cancel) {}
        }
        .onAppear {
            model.onModel = { item in onDone(item); dismiss() }
            ScreenAwake.hold("photo-scan")
            if model.fromPhotos {
                if case .capture = model.phase { model.rebuild() }
            } else if model.session == nil, case .capture = model.phase { model.start() }
        }
        .onDisappear { ScreenAwake.release("photo-scan"); orbit.stop() }
    }

    /// Вещь обошли кругом и кадров хватает: собирать можно без вопросов.
    private func isClosed(_ s: ObjectCaptureSession) -> Bool {
        !model.area && !s.isPaused && s.numberOfShotsTaken >= 20 && (s.userCompletedScanPass || orbit.trail.isClosed)
    }

    /// Камера на экране (а не светлая сборка или ошибка) — элементы управления на тёмном стекле.
    private var isCapturing: Bool {
        if case .capture = model.phase { return true }
        return false
    }

    private func feedback(_ f: Set<ObjectCaptureSession.Feedback>) -> String? {
        if f.contains(.movingTooFast) { return "Медленнее — кадры смазываются" }
        if f.contains(.environmentTooDark) { return "Слишком темно — включите свет" }
        if f.contains(.environmentLowLight) { return "Мало света — модель выйдет хуже" }
        if f.contains(.objectTooClose) { return "Слишком близко — отойдите на шаг" }
        if f.contains(.objectTooFar) { return "Далеко — подойдите ближе" }
        if f.contains(.outOfFieldOfView) { return "Предмет ушёл из кадра — наведите камеру" }
        return nil
    }

    @ViewBuilder private func controls(_ s: ObjectCaptureSession) -> some View {
        VStack(spacing: 10) {
            switch s.state {
            case .initializing:
                ProgressView().tint(.white).controlSize(.large)
            case .ready:
                Text((model.area ? "Встаньте в начале обхода. Идите медленно, снимая всё вокруг." : "Наведите центр экрана на предмет и нажмите «Найти предмет».").tr)
                    .modifier(CaptureHint())
                captureButton(model.area ? "Начать скан двора" : "Найти предмет") {
                    if model.area { s.startCapturing() } else { _ = s.startDetecting() }
                }
            case .detecting:
                Text("Подгоните рамку под предмет — потяните за края.").modifier(CaptureHint())
                captureButton("Начать скан предмета") { s.startCapturing() }
            case .capturing where isClosed(s):
                RingClosedCard(paused: confirmDiscard, again: { orbit.reset(); rounds += 1; s.beginNewScanPass() }, build: { if s.state == .capturing { s.finish() } }).id(rounds)
            case .capturing:
                if !model.area {
                    TrailRing(trail: orbit.trail, size: 96).padding(10).background(Theme.darkGlass, in: Circle())
                }
                Group {
                    if s.isPaused { Text("Пауза. Продолжите с уже снятого места, чтобы кадры перекрывались.") }
                    else if s.userCompletedScanPass { Text("Круг пройден. Ещё круг выше или ниже — модель будет точнее.") }
                    else if model.area { Text(String(format: "Идите медленно. Людей и машины в кадр не берите — лишнее сотрёте потом. Кадров: %lld".tr, s.numberOfShotsTaken)) }
                    else if s.numberOfShotsTaken < 20 { Text(String(format: "Медленно обходите по кругу. Кадров: %lld из 20 — потом можно собирать.".tr, s.numberOfShotsTaken)) }
                    else { Text(String(format: "Медленно обходите по кругу. Кадров: %lld — можно собирать или снять ещё круг.".tr, s.numberOfShotsTaken)) }
                }
                .modifier(CaptureHint())
                // Почему «Собрать модель» пока серая: на паузе или кадров меньше 20.
                if let reason = finishBlocked(s) {
                    Label(reason.tr, systemImage: "info.circle").modifier(CaptureHint())
                }
                HStack(spacing: 10) {
                    captureButton(s.isPaused ? "Продолжить" : "Пауза", filled: false) {
                        if s.isPaused { s.resume() } else { s.pause() }
                    }
                    if s.userCompletedScanPass && !model.area && !s.isPaused { captureButton("Ещё круг", filled: false) { s.beginNewScanPass() } }
                }
                captureButton("Собрать модель", filled: s.numberOfShotsTaken >= 20 && !s.isPaused) { s.finish() }
                    .disabled(s.numberOfShotsTaken < 20 || s.isPaused)
            case .finishing:
                ProgressView().tint(.white)
                Text("Сохраняем кадры…").modifier(CaptureHint())
            default:
                EmptyView()
            }
        }
        .padding(.horizontal, 20)
    }

    /// Причина, по которой собрать модель пока нельзя; nil — можно. Русский ключ.
    private func finishBlocked(_ s: ObjectCaptureSession) -> String? {
        if s.isPaused { return "На паузе собрать нельзя — нажмите «Продолжить»." }
        // Для предмета счёт «из 20» уже в подсказке выше; здесь — для территории и после пройденного круга.
        if s.numberOfShotsTaken < 20 && (model.area || s.userCompletedScanPass) { return "Собрать можно после 20 кадров." }
        return nil
    }

    private func captureButton(_ title: String, filled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Text(title.tr).font(.headline).lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity).padding(.vertical, 16).padding(.horizontal, 8)
                .foregroundStyle(filled ? Theme.onAccent : .white)
                .background {
                    if filled {
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accentGradient)
                            .shadow(color: Theme.cardShadow, radius: 12, x: 0, y: 8)
                    } else {
                        Color.clear.glassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tone: .dark, interactive: true)
                    }
                }
        }
        .buttonStyle(PremiumPressStyle())
    }

    private func processing(_ f: Double) -> some View {
        VStack(spacing: 20) {
            FeatureScene(kind: .capture, fps: 24).frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 14)
                .padding(.horizontal, 24)
            WaitCard(title: "Собираем 3D‑модель…".tr + " \(Int(f * 100)) %", expected: 360, progress: f,
                     lines: [.init("iphone", "Обычно 2–10 минут, бесплатно. Не сворачивайте приложение: модель собирается прямо на iPhone.")])
                .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(MeshBackground())
    }

    private func failed(_ text: String) -> some View {
        VStack(spacing: 16) {
            GradientIconTile("exclamationmark.triangle.fill", palette: .amber, size: 72)
            Text(text.tr).font(.body.weight(.medium)).foregroundStyle(Theme.ink).multilineTextAlignment(.center).padding(.horizontal, 30)
            // Кадры уже сняты — собрать ещё раз по ним, без новой съёмки.
            if model.canRebuild {
                PrimaryButton(title: "Собрать ещё раз", icon: "arrow.clockwise") { model.rebuild() }
                    .padding(.horizontal, 40)
            }
            Button { model.cancel(); dismiss() } label: {
                SecondaryActionLabel(title: model.fromPhotos || !model.canRebuild ? "Закрыть" : "Закрыть и удалить кадры", icon: "xmark")
            }
            .buttonStyle(PremiumPressStyle()).padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(MeshBackground())
    }
}
#else
/// Симулятор: камеры и лидара нет — только объяснение.
struct PhotoCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    let area: Bool
    let onDone: (PhotoScanItem) -> Void
    init(area: Bool, heap: Bool = false, onDone: @escaping (PhotoScanItem) -> Void) {
        self.area = area
        self.onDone = onDone
    }
    init(resume draft: PhotoScanStore.Unfinished, onDone: @escaping (PhotoScanItem) -> Void) {
        self.area = draft.area
        self.onDone = onDone
    }
    init(rebuild item: PhotoScanItem, onDone: @escaping (PhotoScanItem) -> Void) {
        self.area = item.area
        self.onDone = onDone
    }
    var body: some View {
        VStack(spacing: 16) {
            InfoNote(text: "Снять предмет можно на iPhone Pro, начиная с 12 Pro.")
            Button("Закрыть") { dismiss() }.buttonStyle(.quiet)
        }
        .padding(30)
    }
}
#endif

private struct CaptureHint: ViewModifier {
    var warning = false
    func body(content: Content) -> some View {
        // Подсказки над камерой: графитовая плашка и белый текст; предупреждение — красная.
        content.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background {
                if warning {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.Day.danger)
                } else {
                    Color.clear.glassSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous), tone: .dark)
                }
            }
    }
}

// MARK: Модель: смотреть, мерить, объём, выгрузка

@MainActor final class PhotoModelController: ObservableObject {
    private(set) var scene: SCNScene?
    /// Растёт, когда модель перечитана с диска (после правки).
    @Published private(set) var revision = 0
    private let overlay = SCNNode()
    private(set) var vertices: [P3] = []
    private(set) var triangles: [(Int, Int, Int)] = []
    /// Рамка вокруг вещи: длина, ширина и высота.
    private(set) var box: ItemBox?
    private var sizes: SCNNode?
    @Published var points: [P3] = []
    @Published var heap: MeshMeasure.Heap?
    @Published var heapMissed = false
    @Published var pit = false
    weak var view: SCNView?

    init(url: URL) { load(url) }

    /// Перечитать модель после правки: новая сцена, новые треугольники для замеров.
    func reload(url: URL) {
        clear()
        overlay.removeFromParentNode()
        load(url)
        revision += 1
    }

    private func load(_ url: URL) {
        scene = try? SCNScene(url: url, options: nil)
        if let root = scene?.rootNode {
            // Чёткая фототекстура: мип‑уровни и анизотропная фильтрация.
            root.enumerateHierarchy { node, _ in
                for material in node.geometry?.materials ?? [] {
                    for property in [material.diffuse, material.normal, material.roughness, material.ambientOcclusion] {
                        property.mipFilter = .linear
                        property.minificationFilter = .linear
                        property.magnificationFilter = .linear
                        property.maxAnisotropy = 16
                    }
                }
            }
            (vertices, triangles) = Self.geometry(of: root)
            box = ItemBox(vertices)
            sizes = nil
            overlay.name = "overlay"
            root.addChildNode(overlay)
        }
    }

    /// Треугольники модели в мировых координатах сцены — тех же, что и у касаний (hit test).
    private static func geometry(of root: SCNNode) -> ([P3], [(Int, Int, Int)]) {
        var verts: [P3] = [], tris: [(Int, Int, Int)] = []
        root.enumerateHierarchy { node, _ in
            guard let g = node.geometry, let src = g.sources(for: .vertex).first, src.usesFloatComponents else { return }
            let m = node.simdWorldTransform
            let first = verts.count
            let count = src.vectorCount, step = src.dataStride, offset = src.dataOffset, size = src.bytesPerComponent
            src.data.withUnsafeBytes { raw in
                for i in 0..<count {
                    let o = offset + i * step
                    guard o + 3 * size <= raw.count else { break }
                    let p: SIMD3<Float> = size == 8
                        ? SIMD3(Float(raw.loadUnaligned(fromByteOffset: o, as: Double.self)), Float(raw.loadUnaligned(fromByteOffset: o + 8, as: Double.self)), Float(raw.loadUnaligned(fromByteOffset: o + 16, as: Double.self)))
                        : SIMD3(raw.loadUnaligned(fromByteOffset: o, as: Float.self), raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self), raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self))
                    let w = m * SIMD4<Float>(p, 1)
                    verts.append(P3(x: Double(w.x), y: Double(w.y), z: Double(w.z)))
                }
            }
            let added = verts.count - first
            for e in g.elements where e.primitiveType == .triangles {
                let bytes = e.bytesPerIndex, n = e.primitiveCount * 3
                e.data.withUnsafeBytes { raw in
                    guard raw.count >= n * bytes else { return }
                    func index(_ k: Int) -> Int {
                        switch bytes {
                        case 1: return Int(raw.load(fromByteOffset: k, as: UInt8.self))
                        case 2: return Int(raw.loadUnaligned(fromByteOffset: k * 2, as: UInt16.self))
                        default: return Int(raw.loadUnaligned(fromByteOffset: k * 4, as: UInt32.self))
                        }
                    }
                    for k in stride(from: 0, to: n, by: 3) {
                        let a = index(k), b = index(k + 1), c = index(k + 2)
                        guard a < added, b < added, c < added else { continue }
                        tris.append((first + a, first + b, first + c))
                    }
                }
            }
        }
        return (verts, tris)
    }

    /// Рамка с размерами: на виду, пока модель смотрят; мерить и считать она мешала бы.
    func showFrame(_ on: Bool) {
        if on, sizes == nil, let box, let root = scene?.rootNode {
            let made = ItemFrame.node(box)
            root.addChildNode(made)
            sizes = made
        }
        hide([sizes], !on)
    }

    private func hide(_ nodes: [SCNNode?], _ on: Bool) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        nodes.forEach { $0?.isHidden = on }
        SCNTransaction.commit()
        // Следом берут снимок: спрятанное должно уйти и из кадра.
        if on { SCNTransaction.flush() }
    }

    /// Картинка самой вещи — в ссылку, магазину и ИИ: без рамки с размерами, точек замера и контура кучи.
    func clean(_ shoot: (SCNView) -> UIImage? = { $0.snapshot() }) -> UIImage? {
        let extra = [sizes, overlay].filter { $0?.isHidden == false }
        hide(extra, true)
        defer { hide(extra, false) }
        return view.flatMap(shoot)
    }

    // Замер: точки и отрезки.
    func addPoint(_ p: P3) {
        points.append(p)
        overlay.addChildNode(dot(p))
        if points.count >= 2 { overlay.addChildNode(segment(points[points.count - 2], p)) }
    }

    func clear() {
        points = []
        heap = nil
        heapMissed = false
        pit = false
        overlay.childNodes.forEach { $0.removeFromParentNode() }
    }

    // Объём: куча по касанию, подошва обводится на модели.
    func measureHeap(at p: P3) {
        clear()
        guard let found = MeshMeasure.heapOrPit(vertices, triangles: triangles, seed: P2(x: p.x, z: p.z)) else {
            heapMissed = true
            return
        }
        let h = found.heap
        heap = h
        pit = found.pit
        let ring = h.toe.map { P3(x: $0.x, y: $0.y + 0.015, z: $0.z) }
        for i in ring.indices { overlay.addChildNode(segment(ring[i], ring[(i + 1) % ring.count], radius: 0.012)) }
        overlay.addChildNode(fan(ring))
        overlay.addChildNode(dot(p))
    }

    private func material(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = .constant
        m.isDoubleSided = true
        return m
    }
    private func dot(_ p: P3) -> SCNNode {
        let s = SCNSphere(radius: 0.03); s.firstMaterial = material(.systemYellow)
        let n = SCNNode(geometry: s); n.simdPosition = SIMD3(Float(p.x), Float(p.y), Float(p.z)); n.renderingOrder = 10
        return n
    }
    private func segment(_ a: P3, _ b: P3, radius: CGFloat = 0.01) -> SCNNode {
        let line = SCNCylinder(radius: radius, height: CGFloat((b - a).length)); line.firstMaterial = material(.systemYellow)
        let n = SCNNode(geometry: line)
        n.simdPosition = SIMD3(Float((a.x + b.x) / 2), Float((a.y + b.y) / 2), Float((a.z + b.z) / 2))
        let d = (b - a).unit
        n.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: SIMD3<Float>(Float(d.x), Float(d.y), Float(d.z)))
        return n
    }
    /// Полупрозрачное основание кучи — плоскость, от которой считается объём.
    private func fan(_ ring: [P3]) -> SCNNode {
        let k = Double(ring.count)
        let cx = ring.map(\.x).reduce(0, +) / k, cy = ring.map(\.y).reduce(0, +) / k, cz = ring.map(\.z).reduce(0, +) / k
        var pts = [SCNVector3(Float(cx), Float(cy), Float(cz))] + ring.map { SCNVector3(Float($0.x), Float($0.y), Float($0.z)) }
        pts.append(pts[1])
        var idx: [Int32] = []
        for i in 1..<(pts.count - 1) { idx += [0, Int32(i), Int32(i + 1)] }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pts)], elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = material(UIColor.systemYellow.withAlphaComponent(0.22)); m.writesToDepthBuffer = false
        g.firstMaterial = m
        return SCNNode(geometry: g)
    }
}

struct PhotoModelSceneView: UIViewRepresentable {
    @ObservedObject var controller: PhotoModelController
    let onTap: (P3) -> Void

    final class Coordinator: NSObject {
        var onTap: (P3) -> Void
        init(_ onTap: @escaping (P3) -> Void) { self.onTap = onTap }
        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? SCNView else { return }
            let hits = view.hitTest(g.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            guard let hit = hits.first(where: { !Self.isOverlay($0.node) }) else { return }
            onTap(P3(x: Double(hit.worldCoordinates.x), y: Double(hit.worldCoordinates.y), z: Double(hit.worldCoordinates.z)))
        }
        static func isOverlay(_ node: SCNNode) -> Bool {
            var n: SCNNode? = node
            while let current = n { if current.name == "overlay" { return true }; n = current.parent }
            return false
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(onTap) }
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = controller.scene
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        // Бетон днём, графит вечером — как у макета дома и комнаты.
        view.backgroundColor = UIColor(Theme.background)
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        Self.frame(view, controller: controller)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
        controller.view = view
        return view
    }

    /// Начальный вид — сверху под углом, модель целиком в кадре.
    static func frame(_ view: SCNView, controller: PhotoModelController) {
        if let root = controller.scene?.rootNode {
            let (lo, hi) = root.boundingBox
            let center = SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
            let size = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
            // Шар вокруг модели — в угол зрения 60°: ближний край не уходит за кадр.
            let far = simd_length(SIMD3(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)) * 0.98
            if size > 0 {
                let camera = SCNCamera()
                camera.zNear = 0.01
                camera.zFar = Double(size) * 30
                let node = SCNNode()
                node.camera = camera
                node.position = SCNVector3(center.x, center.y + far * 0.58, center.z + far * 0.82)
                node.look(at: center)
                root.addChildNode(node)
                view.pointOfView = node
                view.defaultCameraController.target = center
            }
        }
    }
    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onTap = onTap
        // Модель поправили и перечитали — показываем новую.
        if view.scene !== controller.scene {
            view.scene = controller.scene
            Self.frame(view, controller: controller)
        }
    }
}

struct PhotoModelView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.dismiss) private var dismiss
    let item: PhotoScanItem
    var onChange: () -> Void
    @StateObject private var controller: PhotoModelController
    /// Похожие вещи: снимок делаем в момент нажатия.
    @State private var similar: SimilarShot?
    private struct SimilarShot: Identifiable, Hashable { let id = UUID(); let image: UIImage? }
    @State private var adopting = false
    @State private var pileBill = PileBill()
    @State private var tool: Tool
    private let demoTap: P3?
    @State private var arURL: URL?
    @State private var shareURL: URL?
    @State private var objURL: URL?
    @State private var styled: UIImage?
    @State private var styling = false
    @State private var note: String?
    /// «Готово за 40 с» под сканом в образе.
    @State private var styledTime: String?
    @State private var title: String
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var photos: (url: URL, megabytes: Int)?
    /// «Собрать ещё раз» по кадрам съёмки (модель вышла плохой).
    @State private var rebuilding = false
    @State private var editing = false
    @State private var confirmRestore = false
    @State private var modelLink: SharedLink?
    @State private var linkGoods: ModelGoods?
    /// Готовим файл другого формата (GLB собирается в фоне).
    @State private var preparing = false
    @State private var confirmDeletePhotos = false
    struct SharedLink: Identifiable { let id = UUID(); let url: URL }
    @State private var toRoom: ModelImportDraft?
    @State private var placing: ImportedModels.Meta?
    @AppStorage("photoScan.material") private var materialIndex = 0
    @AppStorage("photoScan.tripPrice") private var tripPrice = 0.0

    /// Насыпь или выемка в кузове: грунт из ямы рыхлее.
    private var hauled: Double { (controller.heap?.volume ?? 0) * (controller.pit ? MeshMeasure.swell : 1) }

    enum Tool: String, CaseIterable, Identifiable { case look, measure, volume; var id: String { rawValue } }

    init(item: PhotoScanItem, initialTool: Tool? = nil, demoTap: P3? = nil, onChange: @escaping () -> Void = {}) {
        self.item = item
        self.onChange = onChange
        self.demoTap = demoTap
        _controller = StateObject(wrappedValue: PhotoModelController(url: PhotoScanStore.model(item.id)))
        _tool = State(initialValue: initialTool ?? (item.heap == true ? .volume : .look))
        _title = State(initialValue: item.title)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ZStack(alignment: .bottomLeading) {
                    PhotoModelSceneView(controller: controller) { p in
                        switch tool {
                        case .measure: controller.addPoint(p); Haptics.tap()
                        case .volume: controller.measureHeap(at: p); if controller.heap == nil { Haptics.tap() } else { Haptics.success() }
                        case .look: break
                        }
                    }
                    if tool != .look {
                        Label((tool == .measure ? "Касайтесь точек на модели" : "Коснитесь кучи или ямы").tr, systemImage: tool == .measure ? "hand.tap" : "cube.transparent")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 12).padding(.vertical, 8).glassSurface(in: MaketPlate())
                            .padding(12).allowsHitTesting(false)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .frame(height: 380).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                .softCard(radius: Theme.Radius.hero)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: tool)
                PillSegmented(selection: $tool, segments: [
                    PillSegment("Смотреть", value: Tool.look, icon: "hand.draw"),
                    PillSegment("Замер", value: Tool.measure, icon: "ruler"),
                    PillSegment("Объём", value: Tool.volume, icon: "cube.transparent")
                ], style: .neutral)
                .onChange(of: tool, initial: true) { _, _ in controller.clear(); controller.showFrame(isFramed) }
                .onChange(of: controller.revision) { _, _ in controller.showFrame(isFramed) }
                .onChange(of: materialIndex) { old, new in pileBill.retake(.at(old), .at(new)) }
                toolCard.animation(.spring(response: 0.35, dampingFraction: 0.85), value: controller.points.count)
                actions
                if styling { AIWaitCard(.render, stage: "Рисуем…", place: .here) }
                if let note { Label(note.tr, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.medium)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
                if let styled {
                    Image(uiImage: styled).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    ShareLink(item: Image(uiImage: styled), preview: SharePreview(title, image: Image(uiImage: styled))) { SecondaryActionLabel(title: "Отправить картинку", icon: "square.and.arrow.up") }
                        .buttonStyle(PremiumPressStyle())
                    if let styledTime { PerfDoneLabel(text: styledTime) }
                    SavePictureToObjectButton(image: styled, title: title)
                }
                more
                SaveToObjectButton(kind: .photoScan, id: item.id.uuidString, title: title, subtitle: item.createdAt.formatted(date: .abbreviated, time: .omitted))
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .hidesFloatingTabBar()
        .pageTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newTitle = title; renaming = true } label: { Label("Переименовать", systemImage: "pencil") }
                    Button { editing = true } label: { Label("Править модель", systemImage: "eraser") }
                    if FileManager.default.fileExists(atPath: PhotoScanStore.original(item.id).path) {
                        Button { confirmRestore = true } label: { Label("Вернуть исходную модель", systemImage: "arrow.uturn.backward") }
                    }
                    Button(role: .destructive) { UndoCenter.shared.deleteModel(item, changed: onChange); dismiss() } label: { Label("Удалить модель", systemImage: "trash") }
                } label: { MaketMoreLabel() }
                .accessibilityLabel("Ещё")
            }
        }
        .quickLookPreview($arURL)
        .modelLink($linkGoods) { store.track("model_link_shared") }
        .alert("Название модели", isPresented: $renaming) {
            TextField("Например, «Куча песка у ворот»", text: $newTitle)
            Button("Сохранить") { rename() }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Вернуть модель, какой она была до правки?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Вернуть исходную") { restoreOriginal() }
        }
        .sheet(item: $modelLink) { link in ActivityShareSheet(items: [link.url]) }
        .sheet(item: $toRoom) { draft in
            NavigationStack {
                ModelImportSheet(url: draft.url) { meta in
                    toRoom = nil
                    // Лист загрузки ещё закрывается: выбор комнаты — когда он уйдёт.
                    Task { try? await Task.sleep(for: .milliseconds(500)); placing = meta }
                }
            }
        }
        .sheet(item: $placing) { ModelRoomPicker(meta: $0) }
        .navigationDestination(item: $similar) { SimilarGoodsView(id: item.id, title: title, box: controller.box, picture: $0.image) }
        .fullScreenCover(isPresented: $rebuilding) {
            PhotoCaptureView(rebuild: item) { _ in
                controller.reload(url: PhotoScanStore.model(item.id))
                shareURL = namedCopy()
                onChange()
            }
        }
        .fullScreenCover(isPresented: $editing) {
            MeshEditorView(url: PhotoScanStore.model(item.id), original: PhotoScanStore.original(item.id), title: title) {
                controller.reload(url: PhotoScanStore.model(item.id))
                shareURL = namedCopy()
                onChange()
            }
        }
        .task {
            shareURL = namedCopy()
            photos = PhotoScanStore.photos(item.id)
            if let demoTap { controller.measureHeap(at: demoTap) }
        }
    }

    // MARK: Инструменты

    @ViewBuilder private var toolCard: some View {
        switch tool {
        case .look:
            if isThing, let box = controller.box { ItemSizeRow(box: box) }
            VStack(alignment: .leading, spacing: 6) {
                Text("Крутите одним пальцем, приближайте двумя.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(isThing ? "«Замер» — касайтесь точек на модели." : "«Замер» — касайтесь точек на модели. «Объём» — коснитесь кучи: границу найдём сами.").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
        case .measure:
            measureCard
        case .volume:
            volumeCard
            if let heap = controller.heap {
                PileHaul(volume: hauled, loosened: controller.pit)
                if !controller.pit { bill(heap) }
            }
        }
    }

    /// Сверка с накладной по снятой модели: кубы — с самой точной съёмки.
    @ViewBuilder private func bill(_ heap: MeshMeasure.Heap) -> some View {
        let material = PileMaterial.at(materialIndex), tolerance = PileCount.cameraTolerance
        PileBillCard(bill: $pileBill, counted: heap.volume, tolerance: tolerance, material: material)
        if let gap = pileBill.shortage(counted: heap.volume, tolerance: tolerance) {
            ShareLink(item: pileBill.letter(gap, material: material, counted: heap.volume, byCamera: true)) {
                MaketButtonFace(title: "Написать продавцу", icon: "paperplane", kind: .primary)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private var measureCard: some View {
        let pts = controller.points
        return VStack(alignment: .leading, spacing: 8) {
            if pts.count >= 2 {
                let a = pts[pts.count - 2], b = pts[pts.count - 1]
                Text(Units.length((b - a).length)).font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                let horizontal = P2(x: b.x - a.x, z: b.z - a.z).length
                Text(Self.segmentInfo(horizontal: horizontal, rise: abs(b.y - a.y)))
                    .font(.subheadline).foregroundStyle(Theme.muted)
                if pts.count > 2 {
                    Text(Self.polygonInfo(pts)).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text((pts.isEmpty ? "Коснитесь первой точки на модели." : "Теперь вторую — покажем расстояние.").tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Точность — как у модели: обычно 1–2 см на метр. Для закупки перепроверяйте рулеткой.").font(.subheadline).foregroundStyle(Theme.muted)
            }
            if !pts.isEmpty {
                Button { controller.clear() } label: { Label("Начать заново", systemImage: "arrow.counterclockwise") }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
    }

    private var volumeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let h = controller.heap {
                let material = PileMaterial.at(materialIndex)
                Label((controller.pit ? "Яма / котлован — объём выемки" : "Куча — объём над землёй").tr, systemImage: controller.pit ? "arrow.down.to.line" : "arrow.up.to.line")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.warning)
                HStack(alignment: .firstTextBaseline) {
                    Text(Units.volume(h.volume)).font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    Spacer()
                    Text("≈ " + Units.weight(h.volume * material.density)).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(Theme.ink)
                }
                Menu {
                    ForEach(PileMaterial.all.indices, id: \.self) { i in
                        Button(Self.materialTitle(i, separator: " — ")) { materialIndex = i }
                    }
                } label: {
                    materialField
                }
                Text("От материала зависят тонны и число машин.").font(.subheadline).foregroundStyle(Theme.muted)
                Text(heapFacts(h)).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                ShareLink(item: heapText(h, material: material)) { Label("Отправить расчёт", systemImage: "paperplane").font(.subheadline.weight(.semibold)) }.buttonStyle(.quiet)
            } else if controller.heapMissed {
                Text("Здесь не видно ни кучи, ни ямы — коснитесь ближе к вершине кучи или ко дну ямы.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Земля вокруг кучи должна попасть в съёмку хотя бы на полметра.").font(.subheadline).foregroundStyle(Theme.muted)
            } else {
                Text("Коснитесь кучи или ямы на модели.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Границу найдём сами — по склонам, и на участке с уклоном тоже. Покажем кубометры, тонны, сколько машин и цену вывоза; для ямы — объём выемки с учётом разрыхления грунта.")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
    }

    /// Выбор материала кучи — видимое поле «Материал: …», как поле выбора, а не мелкая подпись.
    private var materialField: some View {
        let current: String = Self.materialTitle(materialIndex, separator: " · ")
        return HStack(spacing: 10) {
            Text("Материал").font(.subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(current).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
        .fieldSurface(12)
        .contentShape(Rectangle())
    }

    static func materialTitle(_ i: Int, separator: String) -> String {
        let material = PileMaterial.at(i)
        let name: String = material.title.tr
        let density: String = HouseTakeoff.fmt(material.density, material.density * 10 == (material.density * 10).rounded() ? 1 : 2) + " " + "т/м³".tr
        return name + separator + density
    }

    private func heapFacts(_ h: MeshMeasure.Heap) -> String {
        let pit = controller.pit
        let base: String = (pit ? "Площадь ямы" : "Основание кучи").tr + " " + Units.area(h.footprint)
        let size: String = (pit ? "глубина" : "высота").tr + " " + Units.length(h.height)
        let slope: String = "уклон земли".tr + " \(Int(h.slopePct.rounded())) %"
        let surface: String = Units.area(h.surface)
        let cover: String = "поверхность".tr + " " + surface + " " + "(столько плёнки укрыть)".tr
        return [base, size, slope, cover].joined(separator: " · ")
    }

    private func heapText(_ h: MeshMeasure.Heap, material: PileMaterial) -> String {
        let pit = controller.pit
        let head: String = title + " — " + material.title.tr
        let tons: String = Units.weight(h.volume * material.density)
        let volume: String = "Объём".tr + ": " + Units.volume(h.volume) + " ≈ " + tons
        let base: String = (pit ? "Площадь ямы" : "Основание кучи").tr + ": " + Units.area(h.footprint)
        let size: String = (pit ? "глубина" : "высота").tr + " " + Units.length(h.height)
        let haul: String = PileHaul.words(hauled, price: tripPrice)
        let footer: String = "Посчитано по 3D‑модели в".tr + " " + Brand.name
        return [head, volume, base + ", " + size, haul, footer].joined(separator: "\n")
    }

    static func segmentInfo(horizontal: Double, rise: Double) -> String {
        let h: String = "по горизонтали".tr + " " + Units.length(horizontal)
        let r: String = "перепад высот".tr + " " + Units.length(rise)
        return h + " · " + r
    }

    /// Ломаная, площадь по точкам (стена, скат — в их плоскости) и площадь в плане.
    static func polygonInfo(_ pts: [P3]) -> String {
        var total = 0.0
        for i in 1..<pts.count { total += (pts[i] - pts[i - 1]).length }
        let line: String = "Вся ломаная:".tr + " " + Units.length(total)
        let face: String = "Площадь по точкам (стена, скат):".tr + " " + Units.area(MeshMeasure.polygonArea(pts), digits: 2)
        let plan: String = "площадь контура (план):".tr + " " + Units.area(planArea(pts), digits: 2)
        return [line, face, plan].joined(separator: " · ")
    }

    static func planArea(_ p: [P3]) -> Double {
        guard p.count >= 3 else { return 0 }
        var s = 0.0
        for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; s += a.x * b.z - b.x * a.z }
        return abs(s) / 2
    }

    // MARK: Действия

    /// Есть исходник до правки руками — можно вернуть модель, какой она была.
    private var hasOriginal: Bool { FileManager.default.fileExists(atPath: PhotoScanStore.original(item.id).path) }

    /// Мебель, техника, деталь: её ставят в комнату и ищут похожую. Двор и кучу — отправляют.
    private var isThing: Bool { !item.area && item.heap != true && tool != .volume && controller.heap == nil }
    /// Рамка с размерами — у вещи, пока её смотрят.
    private var isFramed: Bool { tool == .look && !item.area && item.heap != true }

    /// Похожие уже нашли — здесь или пока приложение было закрыто: кнопка ведёт к ним.
    private var hasSimilar: Bool { SimilarNote.load(item.id)?.goods.isEmpty == false }

    /// На виду — три дела; остальное строками в «Ещё».
    private var actions: some View {
        VStack(spacing: 10) {
            if isThing {
                PrimaryButton(title: adopting ? "Готовим модель…" : "Поставить в комнату", icon: "square.and.arrow.down.on.square") { adopt() }.disabled(adopting)
                HStack(spacing: 10) {
                    MaketButton(title: hasSimilar ? "Похожие вещи" : "Найти похожие", icon: nil, primary: false, fill: true) { similar = SimilarShot(image: controller.clean()) }
                    MaketButton(title: "Примерить у себя", icon: nil, primary: false, fill: true) { arURL = PhotoScanStore.model(item.id) }
                }
                MaketButton(title: "Отправить ссылку", icon: "link", primary: false, fill: true) { shareLink() }
            } else {
                PrimaryButton(title: "Отправить ссылку", icon: "link") { shareLink() }
                HStack(spacing: 10) {
                    MaketButton(title: "Примерить у себя", icon: nil, primary: false, fill: true) { arURL = PhotoScanStore.model(item.id) }
                    MaketButton(title: "Править", icon: nil, primary: false, fill: true) { editing = true }
                }
            }
            Text("По ссылке модель откроется на любом телефоне без приложения, 30 дней.")
                .font(.subheadline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Ещё")
            MaketActionGroup {
                if isThing {
                    MaketActionRow(symbol: "eraser", title: "Править", detail: "стереть лишнее вокруг", separator: true) { editing = true }
                } else {
                    MaketActionRow(symbol: "square.and.arrow.down.on.square", title: "Поставить в комнату", detail: "в настоящем размере", separator: true, clip: "studio") { toRoom = ModelImportDraft(url: PhotoScanStore.model(item.id)) }
                }
                Menu { formats } label: {
                    MaketActionRowLabel(symbol: "doc", title: preparing ? "Готовим файл…" : "Отправить файлом", detail: "для SketchUp, печати, сайтов", separator: true, clip: "send")
                }
                .disabled(preparing)
                Menu {
                    ForEach(Self.styles, id: \.0) { style in Button(style.0.tr) { draw(style.1) } }
                } label: {
                    MaketActionRowLabel(symbol: "wand.and.stars", title: styling ? "Рисуем…" : "Рендер этого вида", detail: "ночь, зима, после ремонта, кино", value: renderPrice, valueKind: .assistant,
                                        separator: photos != nil || hasOriginal, clip: "render")
                }
                .disabled(styling)
                if photos != nil { MaketActionRow(symbol: "arrow.clockwise", title: "Собрать ещё раз", detail: "вышла плохо? по тем же кадрам, бесплатно", separator: true) { rebuilding = true } }
                if let photos { macRow(photos) }
                if hasOriginal { MaketActionRow(symbol: "arrow.uturn.backward", title: "Вернуть, как было до правки") { confirmRestore = true } }
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            if let objURL {
                ShareLink(item: objURL) { Label(String(format: "Файл %@ готов — отправить ещё раз".tr, objURL.pathExtension.uppercased()), systemImage: "paperplane") }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
        }
        .confirmationDialog("Удалить кадры съёмки?", isPresented: $confirmDeletePhotos, titleVisibility: .visible) {
            Button("Удалить кадры", role: .destructive) { PhotoScanStore.deletePhotos(item.id); photos = nil }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Собрать модель заново по ним будет нельзя. Сама модель останется.")
        }
    }

    /// Два шага: «Поставить в комнату» → комната. Размеры у снятой вещи настоящие, спрашивать про них нечего.
    private func adopt() {
        guard !adopting else { return }
        adopting = true
        note = nil
        Task {
            defer { adopting = false }
            do { placing = try await ModelToRoom.adopt(item, title: title) } catch { note = error.localizedDescription }
        }
    }

    private var renderPrice: String? {
        let price = billing.price(.render)
        return price == .free ? nil : price.text
    }

    @ViewBuilder private var formats: some View {
        Button { deliver(namedCopy()) } label: { Label("Для iPhone и Mac (USDZ)", systemImage: "arkit") }
        Button { Task { await exportGLB() } } label: { Label("Для программ и сайтов (GLB)", systemImage: "cube") }
        Button { deliver(export("obj")) } label: { Label("Для SketchUp (OBJ)", systemImage: "shippingbox") }
        Button { deliver(export("stl")) } label: { Label("Для 3D‑печати (STL)", systemImage: "printer") }
        Button { deliver(export("ply")) } label: { Label("Для точных замеров (PLY)", systemImage: "circle.grid.3x3") }
    }

    /// Кадры съёмки ещё на iPhone: на Mac из них соберётся подробная модель; не нужны — освободить место.
    private func macRow(_ photos: (url: URL, megabytes: Int)) -> some View {
        Menu {
            ShareLink(item: photos.url) { Label("Отправить кадры на Mac", systemImage: "desktopcomputer") }
            Button(role: .destructive) { confirmDeletePhotos = true } label: { Label(String(format: "Удалить кадры, освободить %lld МБ".tr, photos.megabytes), systemImage: "trash") }
        } label: {
            MaketActionRowLabel(symbol: "photo.stack", title: "Кадры съёмки", detail: "на Mac из них соберётся подробная модель", value: String(format: "%lld МБ".tr, photos.megabytes), separator: hasOriginal)
        }
    }

    /// Файл другого формата готов — сразу открываем окно отправки; ниже остаётся ссылка «отправить ещё раз».
    private func deliver(_ url: URL?) {
        objURL = url
        if let url { modelLink = SharedLink(url: url) }
    }

    static let styles: [(String, String)] = [
        ("Как в игре", "Turn this 3D scan view into a cinematic AAA video game screenshot in Unreal Engine 5 style: dramatic lighting, volumetric light, ultra detailed, keep the same composition, objects and geometry."),
        ("Кино", "Turn this 3D scan view into a cinematic movie still: anamorphic lens, film grain, golden hour light, keep the same composition, objects and geometry."),
        ("Ночь с фонарями", "Show this same scene at night with warm street lights and soft lamps, photorealistic, keep the same composition, objects and geometry."),
        ("Зима", "Show this same scene in winter with fresh snow and soft overcast light, photorealistic, keep the same composition, objects and geometry."),
        ("После ремонта", "Show this same place after a high-quality renovation: clean surfaces, new finishes, tidy, realistic architectural photo, keep the same composition and geometry."),
    ]

    /// ИИ‑кадр по виду скана — через общий геометрически точный конвейер: кадр вида ≥ 2048 px, рецепт на сервере,
    /// проверка линий на iPhone (у скана нет имён поверхностей — по линиям самого кадра), повтор с поправкой;
    /// не вышло — точный кадр 3D с пометкой.
    /// Выбранный образ («Как в игре», «Зима», «Ночь с фонарями»…) идёт стилем рецепта (`style`), а не фактами сцены:
    /// для скана со стилем сервер ставит его главным указанием образа вместо дневного света фотографа недвижимости,
    /// разрешая менять свет, погоду и сезон при том же замке геометрии.
    /// Дороже цены, что написана в строке, сервер не спишет.
    private func draw(_ look: String) {
        guard !ExampleHouse.shared.stops(.render) else { return }
        let launch = AILaunch(.render, price: billing.price(.render), place: AIPlace(title: title, objectID: store.activeProjectID))
        Task { await launch.run { await restyle(look) } }
    }

    private func restyle(_ look: String) async {
        guard let view = controller.view, let full = controller.clean({ LockedShots.snapshot($0) }) else { return }
        styling = true; note = nil; styledTime = nil
        defer { styling = false }
        let aspect = Double(full.size.width / max(1, full.size.height))
        let lens = view.pointOfView?.camera.map { RenderSketch.horizontalFOV($0, aspect: aspect) } ?? 74
        // Эскиз — ровно в пропорции рецепта: кадр ИИ ложится на него без растяжения.
        let (image, fov) = LockedShots.standard(full, fov: lens)
        let sketch = SketchPasses(image: image, fov: fov)
        // Скан территории снят под открытым небом — вид снаружи; предмет — как прежде, вид «изнутри» без участка.
        var recipe = RenderRecipe(feature: .scan, view: item.area ? .exterior : .interior, fov: fov, aspect: LockedShots.aspect(of: image))
        recipe.light = look.contains("night") ? .evening : (look.contains("golden hour") ? .golden : .day)
        recipe.outside = .none
        recipe.style = look
        let job = RenderJobState.shared("scan-\(item.id)")
        job.begin(frames: 1)
        do {
            // Свой ключ на каждое нажатие: повтор после обрыва связи или возврата из фона присоединяется к рисующемуся
            // кадру (или берёт готовый из кэша) и не оплачивается второй раз; новое нажатие — новый вариант.
            let requestKey = "render:scan-\(item.id):\(UUID().uuidString.prefix(8))"
            let result = try await LockedShots.render(sketch, recipe: recipe, facts: "", requestKey: requestKey, library: .renders,
                                                      useAnchor: false, job: job, store: store)
            styledTime = result.seconds.map { PerfText.done($0) }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { styled = result.image }
            if result.fallback { note = result.fallbackMessage(" ") } else { Haptics.success() }
        } catch {
            note = error.localizedDescription
            HelperCenter.shared.offerTopUp(error)
        }
    }

    /// Копия модели с понятным именем — «Куча песка.usdz», а не model.usdz.
    private func namedCopy() -> URL? {
        let safe = title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "model" : safe).usdz")
        try? FileManager.default.removeItem(at: url)
        do { try FileManager.default.copyItem(at: PhotoScanStore.model(item.id), to: url); return url } catch { return nil }
    }

    /// Выгрузка в другие форматы (ModelIO): OBJ, STL, PLY. Не вышло — USDZ подходит везде.
    private func export(_ ext: String) -> URL? {
        guard MDLAsset.canExportFileExtension(ext) else { note = String(format: "Формат %@ на этом iPhone недоступен — отправьте USDZ.".tr, ext.uppercased()); return nil }
        let asset = MDLAsset(url: PhotoScanStore.model(item.id))
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).\(ext)")
        try? FileManager.default.removeItem(at: url)
        do { try asset.export(to: url); Haptics.success(); return url } catch {
            note = String(format: "Не получилось выгрузить %@ — отправьте USDZ.".tr, ext.uppercased())
            return nil
        }
    }

    /// GLB (glTF) с фототекстурой: Blender, Unity, Unreal, Sketchfab, сайты и Android.
    private func exportGLB() async {
        let model = PhotoScanStore.model(item.id)
        let name = title
        note = nil
        preparing = true
        defer { preparing = false }
        do {
            let url = try await Task.detached(priority: .userInitiated) { try GLBExport.export(model: model, name: name) }.value
            deliver(url)
            Haptics.success()
            store.track("model_export_glb")
        } catch {
            note = String(format: "Не получилось выгрузить %@ — отправьте USDZ.".tr, "GLB")
        }
    }

    /// Ссылка на модель: вертится в любом браузере; ход отправки, повтор и «Отправить» — в окне ModelLinkSheet.
    private func shareLink() {
        note = nil
        linkGoods = ModelGoods(title: title, kind: item.area ? .house : .item, model: PhotoScanStore.model(item.id), poster: controller.clean())
    }

    /// Вернуть модель до правки руками.
    private func restoreOriginal() {
        let original = PhotoScanStore.original(item.id), model = PhotoScanStore.model(item.id)
        guard FileManager.default.fileExists(atPath: original.path) else { return }
        try? FileManager.default.removeItem(at: model)
        guard (try? FileManager.default.moveItem(at: original, to: model)) != nil else { return }
        controller.reload(url: model)
        shareURL = namedCopy()
        Haptics.success()
        onChange()
    }

    private func rename() {
        let name = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        title = name
        var updated = item; updated.title = name
        PhotoScanStore.save(updated)
        if let object = ObjectLinks.shared.object(of: .photoScan, id: item.id.uuidString) {
            ObjectLinks.shared.link(.photoScan, id: item.id.uuidString, to: object, title: name)
        }
        shareURL = namedCopy()
        onChange()
    }
}

#if DEBUG
extension PhotoScanStore {
    /// Демо для снимков экрана: куча песка R = 2,5 м, H = 1,6 м на неровной земле (≈ 15,7 м³).
    static func sample() -> PhotoScanItem {
        let id = UUID(uuidString: "00000000-0000-0000-0000-00000000D3D0")!
        let item = PhotoScanItem(id: id, title: "Куча песка", area: true, createdAt: Date())
        guard !FileManager.default.fileExists(atPath: model(id).path) else { return item }
        let n = 120, size = 10.0
        func y(_ x: Double, _ z: Double) -> Double {
            let q = (x * x + z * z) / 6.25
            return 0.04 * sin(x * 1.3) * cos(z * 0.9) + 0.01 * sin(x * 17) * cos(z * 13) + (q < 1 ? 1.6 * (1 - q) : 0)
        }
        var pos: [SCNVector3] = [], nor: [SCNVector3] = []
        for j in 0...n { for i in 0...n {
            let x = -size / 2 + size * Double(i) / Double(n), z = -size / 2 + size * Double(j) / Double(n), e = 0.01
            pos.append(SCNVector3(Float(x), Float(y(x, z)), Float(z)))
            let nx = -(y(x + e, z) - y(x - e, z)) / (2 * e), nz = -(y(x, z + e) - y(x, z - e)) / (2 * e)
            let l = (nx * nx + 1 + nz * nz).squareRoot()
            nor.append(SCNVector3(Float(nx / l), Float(1 / l), Float(nz / l)))
        } }
        var sand: [Int32] = [], ground: [Int32] = []
        for j in 0..<n { for i in 0..<n {
            let a = Int32(j * (n + 1) + i), b = a + 1, c = a + Int32(n) + 2, d = a + Int32(n) + 1
            let x = -size / 2 + size * (Double(i) + 0.5) / Double(n), z = -size / 2 + size * (Double(j) + 0.5) / Double(n)
            if x * x + z * z < 6.5 { sand += [a, d, c, a, c, b] } else { ground += [a, d, c, a, c, b] }
        } }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nor)],
                            elements: [SCNGeometryElement(indices: sand, primitiveType: .triangles), SCNGeometryElement(indices: ground, primitiveType: .triangles)])
        let s = SCNMaterial(); s.diffuse.contents = UIColor(red: 0.85, green: 0.72, blue: 0.48, alpha: 1); s.roughness.contents = 0.9
        let m = SCNMaterial(); m.diffuse.contents = UIColor(red: 0.36, green: 0.42, blue: 0.27, alpha: 1); m.roughness.contents = 1
        g.materials = [s, m]
        let scene = SCNScene()
        scene.rootNode.addChildNode(SCNNode(geometry: g))
        _ = scene.write(to: model(id), options: nil, delegate: nil, progressHandler: nil)
        save(item)
        return item
    }
}
#endif

// MARK: - Кресло из «Дома в соснах»

extension PhotoScanStore {
    /// Из брусков: сиденье, спинка, подлокотники — 78 × 82 × 74 см.
    static let chairParts: [(size: SIMD3<Double>, at: SIMD3<Double>)] = [
        (SIMD3(0.78, 0.30, 0.82), SIMD3(0, 0.27, 0)), (SIMD3(0.78, 0.44, 0.16), SIMD3(0, 0.52, -0.33)),
        (SIMD3(0.12, 0.20, 0.82), SIMD3(-0.33, 0.52, 0)), (SIMD3(0.12, 0.20, 0.82), SIMD3(0.33, 0.52, 0)), (SIMD3(0.70, 0.12, 0.74), SIMD3(0, 0.06, 0)),
    ]
    static var chair: [P3] {
        chairParts.flatMap { part in
            [-0.5, 0.5].flatMap { x in [-0.5, 0.5].flatMap { y in [-0.5, 0.5].map { z in P3(x: part.at.x + part.size.x * x, y: part.at.y + part.size.y * y, z: part.at.z + part.size.z * z) } } }
        }
    }

    /// Готовая модель и похожие вещи в магазинах; стирает её `ExampleHouse.sweep`.
    static func sampleItem() -> PhotoScanItem {
        let id = PhotoScanStoreFiles.sample
        let item = PhotoScanItem(id: id, title: "Кресло", area: false, createdAt: Date())
        SimilarNote(name: "Кресло мягкое, серое", goods: [
            SimilarGood(title: "Кресло Осло, серый велюр", url: "https://hoff.ru/", price: 21_990, shop: "Hoff", width: 80, depth: 82, height: 76),
            SimilarGood(title: "Кресло Норд", url: "https://www.divan.ru/", price: 18_400, shop: "Divan.ru", width: 76, depth: 80, height: 82),
            SimilarGood(title: "Кресло для отдыха", url: "https://www.ozon.ru/", price: 14_900, shop: "Ozon"),
        ], city: "Москва").save(id)
        guard !FileManager.default.fileExists(atPath: model(id).path) else { return item }
        let scene = SCNScene(), cloth = SCNMaterial()
        cloth.diffuse.contents = UIColor(red: 0.55, green: 0.57, blue: 0.60, alpha: 1)
        cloth.roughness.contents = 0.9
        for part in chairParts {
            let box = SCNBox(width: CGFloat(part.size.x), height: CGFloat(part.size.y), length: CGFloat(part.size.z), chamferRadius: 0.03)
            box.firstMaterial = cloth
            let node = SCNNode(geometry: box)
            node.simdPosition = SIMD3<Float>(Float(part.at.x), Float(part.at.y), Float(part.at.z))
            scene.rootNode.addChildNode(node)
        }
        _ = scene.write(to: model(id), options: nil, delegate: nil, progressHandler: nil)
        save(item)
        return item
    }
}
