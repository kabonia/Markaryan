import SwiftUI
import SceneKit
import UIKit

// MARK: - «3D‑модель как есть»: файлы, сцена и просмотр по слоям

/// Файлы модели комнаты: папка `<имя>.scan3d` рядом со сканами комнат — описание, сетки одним куском и текстуры стен.
enum RoomScan3DStore {
    static func folderName(_ id: UUID) -> String { "room-\(id.uuidString).scan3d" }

    static func url(_ folder: String) -> URL? {
        (try? AppStore.planModelFolder())?.appendingPathComponent(folder, isDirectory: true)
    }

    /// Модель собрана и лежит на диске.
    static func ready(_ folder: String) -> Bool {
        guard let base = url(folder) else { return false }
        return FileManager.default.fileExists(atPath: base.appendingPathComponent("manifest.json").path)
    }

    /// Сначала во временную папку рядом, потом — на место: недописанной модели на диске не бывает.
    static func save(_ model: RoomModel, folder: String) throws {
        guard let base = url(folder) else { throw CocoaError(.fileNoSuchFile) }
        let files = FileManager.default
        let temporary = base.deletingLastPathComponent().appendingPathComponent(folder + ".tmp", isDirectory: true)
        try? files.removeItem(at: temporary)
        try files.createDirectory(at: temporary, withIntermediateDirectories: true)
        let packed = RoomModelFile.pack(model)
        try JSONEncoder().encode(packed.manifest).write(to: temporary.appendingPathComponent("manifest.json"), options: .atomic)
        try packed.blob.write(to: temporary.appendingPathComponent("mesh.bin"), options: .atomic)
        for (index, surface) in model.surfaces.enumerated() {
            guard let data = jpeg(surface) else { continue }
            try data.write(to: temporary.appendingPathComponent("s\(index).jpg"), options: .atomic)
        }
        try? files.removeItem(at: base)
        try files.moveItem(at: temporary, to: base)
    }

    static func remove(_ folder: String) {
        guard let base = url(folder) else { return }
        try? FileManager.default.removeItem(at: base)
        try? FileManager.default.removeItem(at: base.deletingLastPathComponent().appendingPathComponent(folder + ".tmp", isDirectory: true))
    }

    /// Модель без картинок стен (их грузит показ — `texture`).
    static func load(_ folder: String) -> RoomModel? {
        guard let base = url(folder),
              let description = try? Data(contentsOf: base.appendingPathComponent("manifest.json")),
              let manifest = try? JSONDecoder().decode(RoomModelManifest.self, from: description),
              let blob = try? Data(contentsOf: base.appendingPathComponent("mesh.bin"), options: .mappedIfSafe) else { return nil }
        return RoomModelFile.unpack(manifest, blob: blob)
    }

    static func texture(_ folder: String, surface: Int) -> UIImage? {
        guard let base = url(folder) else { return nil }
        return UIImage(contentsOfFile: base.appendingPathComponent("s\(surface).jpg").path)
    }

    private static func jpeg(_ surface: RoomModelSurface) -> Data? {
        let w = surface.textureWidth, h = surface.textureHeight
        guard w > 0, h > 0, surface.rgb.count >= w * h * 3, let provider = CGDataProvider(data: Data(surface.rgb.prefix(w * h * 3)) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: w * 3,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.86)
    }

    // MARK: Что показывать

    /// Что показывать в модели: слои и предметы, скрытые или возвращённые по одному. Хранится рядом с моделью.
    struct Shown: Codable, Equatable {
        /// Выключенные слои. «Остальное» (неопознанные вещи) по умолчанию выключено.
        var hiddenLayers: Set<String> = [RoomModelItem.Layer.other.rawValue]
        /// Предметы, скрытые по одному.
        var hiddenItems: Set<Int> = []
        /// Предметы выключенного слоя, возвращённые по одному.
        var shownItems: Set<Int> = []
        /// Пометки «не снято в цвете».
        var marks = true

        func layerOn(_ layer: RoomModelItem.Layer) -> Bool { layer == .structure || !hiddenLayers.contains(layer.rawValue) }

        /// Виден ли предмет: слой включён (или предмет возвращён отдельно), сам не скрыт; лежащее на скрытом — скрыто с ним.
        func shows(_ item: RoomModelItem, among items: [RoomModelItem]) -> Bool {
            if item.layer == .structure { return true }
            if hiddenItems.contains(item.id) { return false }
            if shownItems.contains(item.id) { return true }
            guard layerOn(item.layer) else { return false }
            if let parent = item.parent, let owner = items.first(where: { $0.id == parent }), owner.id != item.id, owner.parent == nil {
                return shows(owner, among: items)
            }
            return true
        }

        /// Скрыть или вернуть один предмет.
        mutating func set(_ item: RoomModelItem, visible: Bool) {
            hiddenItems.remove(item.id)
            shownItems.remove(item.id)
            if visible {
                if !layerOn(item.layer) { shownItems.insert(item.id) }
            } else {
                hiddenItems.insert(item.id)
            }
        }

        /// Включить или выключить слой целиком: поштучные решения в этом слое сбрасываются.
        mutating func set(_ layer: RoomModelItem.Layer, on: Bool, items: [RoomModelItem]) {
            if on { hiddenLayers.remove(layer.rawValue) } else { hiddenLayers.insert(layer.rawValue) }
            for item in items where item.layer == layer {
                hiddenItems.remove(item.id)
                shownItems.remove(item.id)
            }
        }
    }

    static func shown(_ folder: String) -> Shown {
        guard let base = url(folder), let data = try? Data(contentsOf: base.appendingPathComponent("view.json")),
              let shown = try? JSONDecoder().decode(Shown.self, from: data) else { return Shown() }
        return shown
    }

    static func save(_ shown: Shown, folder: String) {
        guard let base = url(folder), ready(folder), let data = try? JSONEncoder().encode(shown) else { return }
        try? data.write(to: base.appendingPathComponent("view.json"), options: .atomic)
    }
}

extension RoomModelItem.Layer {
    /// Название слоя для переключателей.
    var title: String {
        switch self {
        case .structure: return "Части здания"
        case .furniture: return "Мебель"
        case .appliance: return "Бытовая техника"
        case .plumbing: return "Сантехника"
        case .other: return "Остальное"
        }
    }

    /// Название в «Этажах» студии: там рядом свой слой «Мебель» — этот ясно, что со скана.
    var studioTitle: String {
        switch self {
        case .structure: return title
        case .furniture: return "Мебель со скана"
        case .appliance: return "Техника со скана"
        case .plumbing: return "Сантехника со скана"
        case .other: return "Остальное со скана"
        }
    }

    var icon: String {
        switch self {
        case .structure: return "building.columns"
        case .furniture: return "sofa"
        case .appliance: return "tv"
        case .plumbing: return "drop"
        case .other: return "shippingbox"
        }
    }

    /// Слои, которые включаются и выключаются (части здания показаны всегда).
    static let switchable: [RoomModelItem.Layer] = [.furniture, .appliance, .plumbing, .other]
}

// MARK: - Сцена

enum RoomScan3DScene {
    /// Модель комнаты в её координатах: x — вправо по плану, y — вверх от пола, z — вниз по плану.
    /// Стены, пол и потолок видны только изнутри: снаружи сквозь ближние стены видна комната («кукольный домик»).
    /// `lift` — на сколько поверхности сдвинуты в комнату (в студии — чтобы не сливались со стенами макета).
    static func node(_ model: RoomModel, folder: String, lift: Float = 0) -> SCNNode {
        let root = SCNNode()
        root.name = "scan3d"
        for (index, surface) in model.surfaces.enumerated() {
            let mesh = surface.mesh()
            guard mesh.indices.count >= 3 else { continue }
            let positions = mesh.positions.map { p -> SCNVector3 in
                let q = p + surface.normal * lift
                return SCNVector3(q.x, q.y, q.z)
            }
            let normals = [SCNVector3](repeating: SCNVector3(surface.normal.x, surface.normal.y, surface.normal.z), count: positions.count)
            let coords = mesh.uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
            let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals),
                                                 SCNGeometrySource(textureCoordinates: coords)],
                                       elements: [SCNGeometryElement(indices: mesh.indices.map { Int32($0) }, primitiveType: .triangles)])
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = RoomScan3DStore.texture(folder, surface: index) ?? UIColor(white: 0.82, alpha: 1)
            material.diffuse.mipFilter = .linear
            material.diffuse.wrapS = .clamp
            material.diffuse.wrapT = .clamp
            material.isDoubleSided = false
            geometry.materials = [material]
            let node = SCNNode(geometry: geometry)
            node.name = "surface-\(index)"
            root.addChildNode(node)
        }
        for item in model.items where item.mesh.triangleCount > 0 {
            let node = SCNNode(geometry: LidarScanModel.geometry(item.mesh, lit: false))
            node.name = "item-\(item.id)"
            root.addChildNode(node)
        }
        return root
    }

    /// Пометки «не снято в цвете»: оранжевые — место не попало в кадр, красные — его закрывал человек.
    static func marks(_ model: RoomModel) -> SCNNode {
        let root = SCNNode()
        root.name = "marks"
        for gap in model.stats.gaps.prefix(24) where model.surfaces.indices.contains(gap.surface) {
            let normal = model.surfaces[gap.surface].normal
            let radius = CGFloat(min(0.4, max(0.1, (gap.area / .pi).squareRoot() * 0.5)))
            let sphere = SCNSphere(radius: radius)
            sphere.segmentCount = 20
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = gap.reason == .person ? UIColor(red: 1, green: 0.23, blue: 0.19, alpha: 0.5)
                                                             : UIColor(red: 1, green: 0.62, blue: 0.1, alpha: 0.5)
            material.blendMode = .alpha
            material.writesToDepthBuffer = false
            sphere.materials = [material]
            let node = SCNNode(geometry: sphere)
            let p = SIMD3<Float>(gap.x, gap.y, gap.z) + normal * 0.03
            node.position = SCNVector3(p.x, p.y, p.z)
            root.addChildNode(node)
        }
        return root
    }

    /// Показать и скрыть предметы по выбору человека.
    static func apply(_ shown: RoomScan3DStore.Shown, to root: SCNNode, items: [RoomModelItem]) {
        for item in items {
            root.childNode(withName: "item-\(item.id)", recursively: false)?.isHidden = !shown.shows(item, among: items)
        }
    }

    /// Номер предмета по названию узла сцены.
    static func itemID(_ node: SCNNode) -> Int? {
        guard let name = node.name, name.hasPrefix("item-") else { return nil }
        return Int(name.dropFirst(5))
    }
}

// MARK: - Просмотр

@MainActor final class RoomScan3DViewerModel: ObservableObject {
    enum State { case loading, ready, missing }
    @Published private(set) var state: State = .loading
    @Published var shown = RoomScan3DStore.Shown()
    @Published var picked: Int?
    @Published var exporting = false
    private(set) var model = RoomModel()
    private(set) var folder = ""
    let scene = SCNScene()
    private var root = SCNNode()
    private var marks = SCNNode()

    /// Модель и её сцена, прочитанные с диска не на главном потоке.
    private struct Loaded: @unchecked Sendable {
        let model: RoomModel
        let node: SCNNode
        let marks: SCNNode
        let shown: RoomScan3DStore.Shown
    }

    /// Узел сцены для записи файла не на главном потоке.
    private struct NodeBox: @unchecked Sendable { let node: SCNNode }

    /// Предметы слоёв, которые включаются и выключаются.
    var items: [RoomModelItem] { model.items.filter { $0.layer != .structure } }

    func load(_ folder: String) async {
        guard state == .loading else { return }
        self.folder = folder
        let loaded = await Task.detached(priority: .userInitiated) { () -> Loaded? in
            guard let model = RoomScan3DStore.load(folder) else { return nil }
            return Loaded(model: model, node: RoomScan3DScene.node(model, folder: folder), marks: RoomScan3DScene.marks(model),
                          shown: RoomScan3DStore.shown(folder))
        }.value
        guard let loaded else {
            state = .missing
            return
        }
        model = loaded.model
        root = loaded.node
        marks = loaded.marks
        shown = loaded.shown
        scene.rootNode.addChildNode(root)
        scene.rootNode.addChildNode(marks)
        addCamera()
        refresh()
        state = .ready
    }

    /// Камера снаружи, сверху‑сбоку: комната целиком.
    private func addCamera() {
        var lower = SIMD3<Float>(repeating: .greatestFiniteMagnitude), upper = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for surface in model.surfaces {
            for corner in [surface.point(0, 0), surface.point(surface.width, 0), surface.point(0, surface.height), surface.point(surface.width, surface.height)] {
                lower = simd_min(lower, corner)
                upper = simd_max(upper, corner)
            }
        }
        guard lower.x <= upper.x else { return }
        let centre = (lower + upper) / 2
        let size = max(2, simd_length(upper - lower))
        let camera = SCNCamera()
        camera.fieldOfView = 50
        camera.zNear = 0.05
        camera.zFar = 200
        let node = SCNNode()
        node.name = "camera"
        node.camera = camera
        node.position = SCNVector3(centre.x + size * 0.55, upper.y + size * 0.75, centre.z + size * 0.75)
        node.look(at: SCNVector3(centre.x, centre.y * 0.6, centre.z))
        scene.rootNode.addChildNode(node)
        target = SCNVector3(centre.x, centre.y * 0.6, centre.z)
    }

    private(set) var target = SCNVector3(0, 0, 0)

    private func refresh() {
        RoomScan3DScene.apply(shown, to: root, items: model.items)
        marks.isHidden = !shown.marks
        highlight()
    }

    /// Выбранный предмет слегка подсвечен.
    private func highlight() {
        for item in model.items {
            guard let material = root.childNode(withName: "item-\(item.id)", recursively: false)?.geometry?.firstMaterial else { continue }
            material.multiply.contents = item.id == picked ? UIColor(red: 1, green: 0.86, blue: 0.42, alpha: 1) : UIColor.white
        }
    }

    func count(_ layer: RoomModelItem.Layer) -> Int { model.count(layer) }

    func toggle(_ layer: RoomModelItem.Layer) {
        shown.set(layer, on: !shown.layerOn(layer), items: model.items)
        commit()
    }

    func isVisible(_ item: RoomModelItem) -> Bool { shown.shows(item, among: model.items) }

    func set(_ item: RoomModelItem, visible: Bool) {
        shown.set(item, visible: visible)
        commit()
    }

    func toggleMarks() {
        shown.marks.toggle()
        commit()
    }

    func pick(_ id: Int?) {
        picked = id
        highlight()
    }

    private func commit() {
        refresh()
        RoomScan3DStore.save(shown, folder: folder)
        Haptics.selection()
    }

    /// Файл USDZ с тем, что сейчас видно (без пометок): для AR, Blender и других программ.
    func export(name: String) async -> URL? {
        guard state == .ready, !exporting else { return nil }
        exporting = true
        defer { exporting = false }
        let copy = root.clone()
        copy.childNodes.filter { $0.isHidden }.forEach { $0.removeFromParentNode() }
        // В файле стены видны с обеих сторон: другие программы не скрывают их снаружи.
        for node in copy.childNodes where node.name?.hasPrefix("surface-") == true {
            if let geometry = node.geometry?.copy() as? SCNGeometry {
                geometry.materials = geometry.materials.compactMap { material -> SCNMaterial? in
                    let both = material.copy() as? SCNMaterial
                    both?.isDoubleSided = true
                    return both
                }
                node.geometry = geometry
            }
        }
        let safe = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "room" : safe) 3D.usdz")
        try? FileManager.default.removeItem(at: file)
        let box = NodeBox(node: copy)
        let written = await Task.detached(priority: .userInitiated) { () -> Bool in
            let scene = SCNScene()
            scene.rootNode.addChildNode(box.node)
            return scene.write(to: file, options: nil, delegate: nil, progressHandler: nil)
        }.value
        return written ? file : nil
    }
}

/// SceneKit‑вид модели: вращение одним пальцем, сдвиг двумя, щипок — ближе; касание предмета — выбрать его.
struct RoomScan3DSceneView: UIViewRepresentable {
    let model: RoomScan3DViewerModel

    @MainActor final class Coordinator: NSObject {
        var onPick: (Int?) -> Void = { _ in }
        weak var view: SCNView?

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view else { return }
            let hits = view.hitTest(gesture.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            for hit in hits where !hit.node.isHidden {
                if let id = RoomScan3DScene.itemID(hit.node) {
                    onPick(id)
                    return
                }
                // Стена, пол или потолок ближе предмета — касание мимо предметов.
                if hit.node.name?.hasPrefix("surface-") == true { break }
            }
            onPick(nil)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = model.scene
        view.pointOfView = model.scene.rootNode.childNode(withName: "camera", recursively: false)
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = model.target
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = UIColor(white: 0.09, alpha: 1)
        context.coordinator.view = view
        let viewer = model
        context.coordinator.onPick = { id in viewer.pick(id) }
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:))))
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}
}

/// «3D‑модель как есть»: комната в цвете, как снята. Слои включаются и выключаются, любой предмет можно скрыть
/// или вернуть по одному; пометки показывают, что не попало в кадр.
struct RoomScan3DViewer: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = RoomScan3DViewerModel()
    @State private var showItems = false
    @State private var shareFile: SharedFile?

    struct SharedFile: Identifiable {
        let id = UUID()
        let url: URL
    }

    var body: some View {
        ZStack {
            Color(white: 0.09).ignoresSafeArea()
            switch model.state {
            case .ready: RoomScan3DSceneView(model: model).ignoresSafeArea()
            case .loading: ProgressView().tint(.white)
            case .missing: missing
            }
            VStack(spacing: 12) {
                topBar
                Spacer()
                if model.state == .ready {
                    if let picked = model.picked, let item = model.items.first(where: { $0.id == picked }) {
                        pickedCard(item).transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    controls
                }
            }
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 10)
        }
        .hidesAssistantOrb()
        .task { await model.load(plan.scan3D?.folder ?? "") }
        .sheet(isPresented: $showItems) { RoomScan3DItemsSheet(model: model) }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: model.picked)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            CircleGlassButton("xmark", label: "Закрыть", size: 48, tone: .dark) { dismiss() }
            VStack(alignment: .leading, spacing: 2) {
                Text("3D‑модель как есть").font(.headline).foregroundStyle(.white)
                Text(subtitle).font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer()
            if model.state == .ready {
                if model.exporting {
                    ProgressView().tint(.white).frame(width: 48, height: 48)
                } else {
                    CircleGlassButton("arrow.down.doc", label: "Выгрузить 3D‑модель", size: 48, tone: .dark) {
                        Task { if let url = await model.export(name: plan.name) { shareFile = SharedFile(url: url) } }
                    }
                }
            }
        }
    }

    private var subtitle: String {
        guard model.state == .ready else { return plan.name }
        return String(format: "%@ · в цвете снято %lld %%".tr, plan.name, Int((model.model.stats.seen * 100).rounded()))
    }

    private var missing: some View {
        VStack(spacing: 10) {
            Image(systemName: "cube.transparent").font(.largeTitle).foregroundStyle(.white.opacity(0.6))
            Text("Файлы 3D‑модели не найдены").font(.headline).foregroundStyle(.white)
            Text("Снимите комнату заново и выберите «План + 3D как есть».")
                .font(.footnote).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            Button {
                Haptics.tap()
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { store.showRoomScan = true }
            } label: {
                SecondaryActionLabel(title: "Открыть скан комнаты", icon: "viewfinder")
            }
            .buttonStyle(PremiumPressStyle())
            .padding(.top, 6)
        }
        .padding(28)
        .readableWidth(420)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Показать на модели:").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RoomModelItem.Layer.switchable, id: \.self) { layer in
                        let count = model.count(layer)
                        if count > 0 {
                            GlassChip(String(format: "%@ · %lld".tr, layer.title.tr, count), icon: layer.icon, selected: model.shown.layerOn(layer)) {
                                model.toggle(layer)
                            }
                        }
                    }
                    if !model.model.stats.gaps.isEmpty {
                        GlassChip(String(format: "Не снято · %lld".tr, model.model.stats.gaps.count), icon: "exclamationmark.circle",
                                  selected: model.shown.marks) { model.toggleMarks() }
                    }
                }
                .padding(.vertical, 2)
            }
            if !model.items.isEmpty {
                HStack(spacing: 18) {
                    Button { Haptics.tap(); showItems = true } label: {
                        Label("Скрыть по одному", systemImage: "list.bullet").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    if somethingHidden {
                        Button { Haptics.tap(); showHidden() } label: {
                            Label("Вернуть скрытое", systemImage: "eye").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                    }
                    Spacer(minLength: 0)
                }
                .buttonStyle(.quiet)
            }
            Text(note).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            exportButton
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 24)
        .readableWidth(560)
    }

    /// Что убрано и что не снято — одной подписью.
    private var note: String {
        let stats = model.model.stats
        var parts: [String] = []
        if model.items.isEmpty {
            parts.append("Стены, пол и потолок — ровно по плану, с цветом с кадров.".tr)
        } else {
            // Скрыть предмет можно касанием — говорим об этом всегда, первой строкой.
            parts.append("Коснитесь предмета на модели, чтобы скрыть его.".tr)
            if model.count(.other) > 0 { parts.append("«Остальное» — вещи, которые iPhone не узнал.".tr) }
        }
        if stats.people + stats.ghosts > 0 { parts.append("Людей и следы движения убрали.".tr) }
        if !stats.gaps.isEmpty {
            parts.append((stats.gaps.contains { $0.reason == .person }
                ? "Оранжевое не попало в кадр, красное закрывал человек — эти места дорисованы по соседним."
                : "Оранжевое не попало в кадр — эти места дорисованы по соседним.").tr)
        }
        return parts.joined(separator: " ")
    }

    /// Человек что‑то скрыл: выключил слой (кроме «Остального» — оно выключено с самого начала) или предмет по одному.
    private var somethingHidden: Bool {
        if !model.shown.hiddenItems.isEmpty { return true }
        return RoomModelItem.Layer.switchable.contains { $0 != .other && model.count($0) > 0 && !model.shown.layerOn($0) }
    }

    /// «Вернуть скрытое»: включить выключенные слои и показать предметы, скрытые по одному.
    private func showHidden() {
        for layer in RoomModelItem.Layer.switchable where layer != .other && model.count(layer) > 0 && !model.shown.layerOn(layer) {
            model.toggle(layer)
        }
        for item in model.items where model.shown.hiddenItems.contains(item.id) {
            model.set(item, visible: true)
        }
    }

    /// Выгрузка модели — видимой кнопкой с подписью (тот же файл, что под значком вверху).
    private var exportButton: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                Task { if let url = await model.export(name: plan.name) { shareFile = SharedFile(url: url) } }
            } label: {
                SecondaryActionLabel(title: model.exporting ? "Готовим файл…" : "Выгрузить 3D‑модель", icon: "arrow.down.doc")
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(model.exporting)
            Text("Файл для дизайнера и 3D‑программ (USDZ). Скрытые предметы в файл не попадут.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pickedCard(_ item: RoomModelItem) -> some View {
        HStack(spacing: 12) {
            GradientIconTile(item.layer.icon, palette: .teal, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(RoomScan3DItemsSheet.title(item)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(RoomScan3DItemsSheet.size(item)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button {
                model.set(item, visible: false)
                model.pick(nil)
            } label: {
                Label("Скрыть", systemImage: "eye.slash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 14).padding(.vertical, 10).background(Theme.accentTint, in: MaketPlate())
            }
            .buttonStyle(PremiumPressStyle())
        }
        .padding(12)
        .glassCard(radius: 22)
        .readableWidth(560)
    }
}

/// Предметы модели списком по слоям: глаз — показать или скрыть один предмет.
struct RoomScan3DItemsSheet: View {
    @ObservedObject var model: RoomScan3DViewerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MaketList {
                Section {
                    EmptyView()
                } footer: {
                    Text("Коснитесь строки, чтобы скрыть предмет на модели или вернуть его.")
                }
                ForEach(RoomModelItem.Layer.switchable, id: \.self) { layer in
                    let items = model.items.filter { $0.layer == layer }
                    if !items.isEmpty {
                        Section {
                            ForEach(items, id: \.id) { item in row(item) }
                        } header: {
                            Text(layer.title.tr)
                        }
                    }
                }
            }
            .navigationTitle("Предметы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ item: RoomModelItem) -> some View {
        let visible = model.isVisible(item)
        return Button { model.set(item, visible: !visible) } label: {
            HStack(spacing: 12) {
                Image(systemName: item.layer.icon).foregroundStyle(Theme.accent).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(item)).foregroundStyle(Theme.ink)
                    Text(Self.size(item)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                }
                Spacer()
                Text(LocalizedStringKey(visible ? "виден" : "скрыт")).font(.footnote).foregroundStyle(visible ? Theme.accent : Theme.muted)
                Image(systemName: visible ? "eye" : "eye.slash").foregroundStyle(visible ? Theme.accent : Theme.muted)
            }
            .contentShape(Rectangle())
        }
        .accessibilityValue(Text((visible ? "Показан" : "Скрыт").tr))
    }

    /// «Диван» — или «Предмет 7», если RoomPlan его не назвал.
    static func title(_ item: RoomModelItem) -> String {
        item.name.isEmpty ? String(format: "Предмет %lld".tr, item.id) : item.name.tr
    }

    /// Ширина × глубина × высота, м.
    static func size(_ item: RoomModelItem) -> String {
        let d = item.max - item.min
        return String(format: "%.2f × %.2f × %.2f м".tr, Double(d.x), Double(d.z), Double(d.y))
    }
}

// MARK: - Плитка на странице комнаты

/// «3D‑модель как есть» на странице комнаты: пока модель собирается — ход сборки, готова — открыть просмотр.
struct RoomScan3DTile: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var jobs = RoomScan3DJobs.shared
    @State private var open = false

    var body: some View {
        if let link = plan.scan3D {
            if let progress = jobs.progress[plan.id] {
                card(title: "3D‑модель как есть — собирается", detail: String(format: "Готово %lld %%. Можно пользоваться приложением — модель появится здесь.".tr,
                                                                              Int((progress * 100).rounded())), progress: progress)
            } else if RoomScan3DStore.ready(link.folder) {
                Button { Haptics.tap(); open = true } label: {
                    card(title: "3D‑модель как есть", detail: detail(link), progress: nil)
                }
                .buttonStyle(PremiumCardPressStyle())
                .fullScreenCover(isPresented: $open) { RoomScan3DViewer(plan: plan) }
            } else {
                lost
            }
        }
    }

    /// Модель снимали, но её файлов нет: приложение закрыли во время сборки или комната пришла с другого устройства.
    private var lost: some View {
        HStack(alignment: .top, spacing: 14) {
            GradientIconTile("cube.transparent", palette: .slate, size: 50)
            VStack(alignment: .leading, spacing: 4) {
                Text("3D‑модель не сохранилась").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                Text("Приложение закрыли, пока модель собиралась, или её файлов нет на этом устройстве. Снимите комнату заново и выберите «План + 3D как есть».")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 20) {
                    Button {
                        Haptics.tap()
                        store.showRoomScan = true
                    } label: {
                        Text("Открыть скан комнаты").frame(minHeight: 44).contentShape(Rectangle())
                    }
                    Button {
                        Haptics.tap()
                        guard var current = store.floorPlans.first(where: { $0.id == plan.id }) else { return }
                        if let folder = current.scan3D?.folder { RoomScan3DStore.remove(folder) }
                        current.scan3D = nil
                        store.savePlan(current)
                    } label: {
                        Text("Убрать").frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
                .font(.footnote.weight(.semibold)).buttonStyle(.quiet)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
    }

    private func detail(_ link: RoomScan3D) -> String {
        let seen = Int((link.seen * 100).rounded())
        return link.items > 0
            ? String(format: "Комната в цвете, как снята: %lld %% поверхностей, предметов — %lld. Мебель и технику можно скрыть.".tr, seen, link.items)
            : String(format: "Комната в цвете, как снята: %lld %% поверхностей.".tr, seen)
    }

    private func card(title: String, detail: String, progress: Double?) -> some View {
        HStack(spacing: 14) {
            GradientIconTile("cube.transparent", palette: .teal, size: 50)
            VStack(alignment: .leading, spacing: 4) {
                Text(title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                Text(detail).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if let progress { ProgressView(value: progress) }
            }
            Spacer(minLength: 0)
            if progress == nil { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
    }
}
