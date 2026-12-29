import SwiftUI
import SceneKit
import simd

// MARK: - «Править модель»: стереть лишнее кистью, замазать дыры, срезать низ, убрать мусор — руками, на iPhone.

@MainActor final class MeshEditorModel: ObservableObject {
    enum Tool: String, CaseIterable, Identifiable {
        case look, erase, patch, cut
        var id: String { rawValue }
        var title: String {
            switch self {
            case .look: return "Смотреть"
            case .erase: return "Стереть"
            case .patch: return "Замазать"
            case .cut: return "Срезать низ"
            }
        }
        var icon: String {
            switch self {
            case .look: return "hand.draw"
            case .erase: return "eraser"
            case .patch: return "bandage"
            case .cut: return "scissors"
            }
        }
        var hint: String {
            switch self {
            case .look: return "Крутите одним пальцем, приближайте двумя. Чтобы убрать лишнее, нажмите «Стереть»."
            case .erase: return "Ведите пальцем по лишнему — оно исчезнет. Чтобы повернуть модель, нажмите «Смотреть»."
            case .patch: return "Проведите по краю дыры — она затянется, с цветом краёв."
            case .cut: return "Двигайте ползунок — всё ниже жёлтой плоскости уйдёт: стол, земля, подставка."
            }
        }
    }

    private(set) var mesh: EditableMesh?
    let scene = SCNScene()
    /// Модель читается с диска: точки, текстуры — у большой это секунды.
    @Published private(set) var opening = true
    @Published private(set) var saving = false
    /// Идёт правка всей модели — в стороне от экрана; до её конца модель не трогаем.
    @Published private(set) var working = false
    @Published private(set) var changed = false
    @Published private(set) var canUndo = false
    @Published var notice: String?
    weak var view: SCNView?

    private var content = SCNNode()
    private let cutPlane = SCNNode()
    private let cursor = SCNNode()
    private var stroke: [(part: Int, triangle: Int)] = []
    private var lastRefresh = Date.distantPast
    /// Где провели «Замазать»: дыры ищем один раз, когда палец отпустили.
    private var spots: [(center: SIMD3<Float>, radius: Float)] = []
    private var pendingRefresh = false

    func open(_ url: URL) async {
        guard mesh == nil else { return }
        // Фон — страница приложения: днём бетон, вечером графит (`MeshEditorSceneView`).
        scene.background.contents = UIColor.clear
        let made = await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<(EditableMesh, SCNNode)?> in
            let read = EditableMesh(url: url).map { ($0, $0.node()) }
            // Изменения SceneKit — применить здесь, до показа: иначе он дописывает их в своём потоке, когда модель уже рисуется.
            SCNTransaction.flush()
            return HouseBuildBox(value: read)
        }.value
        mesh = made.value?.0
        opening = false
        if let (mesh, node) = made.value {
            content = node
            scene.rootNode.addChildNode(content)
            let span = CGFloat(max(0.05, mesh.size))
            let plane = SCNPlane(width: span * 1.4, height: span * 1.4)
            let material = SCNMaterial()
            material.diffuse.contents = UIColor(Theme.fill).withAlphaComponent(0.40)
            material.isDoubleSided = true
            material.lightingModel = .constant
            material.writesToDepthBuffer = false
            plane.firstMaterial = material
            cutPlane.geometry = plane
            cutPlane.eulerAngles.x = -.pi / 2
            let middle = (mesh.lower + mesh.upper) / 2
            cutPlane.simdPosition = SIMD3(middle.x, mesh.lower.y, middle.z)
            cutPlane.isHidden = true
            cutPlane.renderingOrder = 20
            scene.rootNode.addChildNode(cutPlane)
            let sphere = SCNSphere(radius: 1)
            let glow = SCNMaterial()
            glow.diffuse.contents = UIColor.systemYellow.withAlphaComponent(0.25)
            glow.lightingModel = .constant
            glow.writesToDepthBuffer = false
            sphere.firstMaterial = glow
            cursor.geometry = sphere
            cursor.isHidden = true
            cursor.renderingOrder = 30
            scene.rootNode.addChildNode(cursor)
        }
    }

    /// Показать модель заново после правки (во время мазка — не чаще 12 раз в секунду).
    func refresh(force: Bool = false) {
        guard let mesh else { return }
        if !force && Date().timeIntervalSince(lastRefresh) < 0.08 { pendingRefresh = true; return }
        lastRefresh = Date()
        pendingRefresh = false
        content.removeFromParentNode()
        content = mesh.node()
        scene.rootNode.addChildNode(content)
        canUndo = mesh.canUndo
    }

    /// Кисть: точка касания на модели и радиус кисти в пикселях экрана → радиус в метрах на этой глубине.
    func brush(at point: CGPoint, pixels: CGFloat, tool: Tool) {
        guard let view, let mesh, !working, tool == .erase || tool == .patch else { return }
        let hits = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: true, .rootNode: content])
        guard let hit = hits.first else { return }
        let world = hit.worldCoordinates
        let projected = view.projectPoint(world)
        let edge = view.unprojectPoint(SCNVector3(projected.x + Float(pixels), projected.y, projected.z))
        let center = SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
        let radius = simd_distance(center, SIMD3<Float>(Float(edge.x), Float(edge.y), Float(edge.z)))
        guard radius.isFinite, radius > 0 else { return }
        cursor.isHidden = false
        cursor.simdPosition = center
        cursor.simdScale = SIMD3(repeating: radius)
        switch tool {
        case .erase:
            if mesh.erase(at: center, radius: radius, stroke: &stroke) > 0 { changed = true; refresh() }
        case .patch:
            if let last = spots.last, simd_distance(last.center, center) < radius * 0.25 { return }
            spots.append((center, radius * 1.5))
        default:
            break
        }
    }

    func endStroke() {
        cursor.isHidden = true
        guard let mesh, !working else { return }
        if !stroke.isEmpty { mesh.commit(stroke); stroke = [] }
        guard !spots.isEmpty else { return refresh(force: true) }
        let path = spots
        spots = []
        run { $0.fillHoles(path) } done: { if $0 > 0 { Haptics.tap() } }
    }

    /// Правка, которая проходит всю модель: считается не на главном потоке, `done` — сколько поменялось.
    private func run(_ edit: @escaping @Sendable (EditableMesh) -> Int, done: @escaping (Int) -> Void) {
        guard let mesh, !working else { return }
        working = true
        let job = HouseBuildBox(value: (mesh, edit))
        Task {
            let count = await Task.detached(priority: .userInitiated) { () -> Int in
                let count = job.value.1(job.value.0)
                // Вершины для показа — тоже здесь: экрану останется собрать треугольники.
                if count > 0 { _ = job.value.0.node() }
                return count
            }.value
            working = false
            if count > 0 { changed = true }
            done(count)
            refresh(force: true)
        }
    }

    /// Плоскость среза (0…1 от высоты модели).
    func previewCut(_ fraction: Double) {
        guard let mesh else { return }
        cutPlane.isHidden = fraction <= 0
        cutPlane.simdPosition.y = mesh.lower.y + Float(fraction) * (mesh.upper.y - mesh.lower.y)
    }

    func applyCut(_ fraction: Double) {
        guard let mesh, fraction > 0 else { return }
        let removed = mesh.cut(below: Float(fraction) * (mesh.upper.y - mesh.lower.y))
        cutPlane.isHidden = true
        if removed > 0 { changed = true; Haptics.success() }
        notice = removed > 0 ? "Срезано снизу.".tr : "Ниже этого уровня ничего нет.".tr
        refresh(force: true)
    }

    func removeDebris() {
        run { $0.removeDebris() } done: { [weak self] removed in
            if removed > 0 { Haptics.success() }
            self?.notice = removed > 0 ? "Мелкие обрывки убраны.".tr : "Мелких отдельных кусков не нашлось.".tr
        }
    }

    func fillAllHoles() {
        run { $0.fillHoles(nil, maxEdges: 250) } done: { [weak self] filled in
            if filled > 0 { Haptics.success() }
            self?.notice = filled > 0 ? String(format: "Замазано дыр: %lld.".tr, filled) : "Небольших дыр не нашлось.".tr
        }
    }

    func undo() {
        mesh?.undo()
        // Отменили всё — модель снова такая, как была.
        changed = mesh?.canUndo ?? false
        notice = nil
        refresh(force: true)
    }

    /// Сохранить вместо исходной модели; исходная остаётся копией (её можно вернуть).
    func save(to url: URL, original: URL) async -> Bool {
        guard let mesh, !saving else { return false }
        saving = true
        defer { saving = false }
        let box = HouseBuildBox(value: mesh)
        return await Task.detached(priority: .userInitiated) { () -> Bool in
            let files = FileManager.default, temp = files.temporaryDirectory.appendingPathComponent("edited-\(UUID().uuidString).usdz")
            let first = !files.fileExists(atPath: original.path)
            guard box.value.write(to: temp) else { return false }
            do {
                if first { try files.copyItem(at: url, to: original) }
                _ = try files.replaceItemAt(url, withItemAt: temp)
                return true
            } catch {
                // Копии исходной нет (кончилось место) — саму модель не трогаем: вернуть её было бы нечем.
                if first { try? files.removeItem(at: original) }
                try? files.removeItem(at: temp)
                return false
            }
        }.value
    }

    func flushPending() { if pendingRefresh { refresh(force: true) } }
}

struct MeshEditorSceneView: UIViewRepresentable {
    @ObservedObject var model: MeshEditorModel
    let tool: MeshEditorModel.Tool
    let pixels: CGFloat

    final class Coordinator: NSObject {
        let model: MeshEditorModel
        var tool: MeshEditorModel.Tool = .look
        var pixels: CGFloat = 30
        weak var pan: UIPanGestureRecognizer?
        init(_ model: MeshEditorModel) { self.model = model }

        @MainActor @objc func pan(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began, .changed: model.brush(at: g.location(in: g.view), pixels: pixels, tool: tool)
            case .ended, .cancelled, .failed: model.endStroke()
            default: break
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = model.scene
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = UIColor(Theme.background)
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        if let mesh = model.mesh {
            let center = (mesh.lower + mesh.upper) / 2
            let size = max(0.05, mesh.size)
            let camera = SCNCamera()
            camera.zNear = Double(size) * 0.002
            camera.zFar = Double(size) * 30
            let node = SCNNode()
            node.camera = camera
            node.simdPosition = center + SIMD3(0, size * 0.45, size * 0.75)
            node.simdLook(at: center, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
            model.scene.rootNode.addChildNode(node)
            view.pointOfView = node
            view.defaultCameraController.target = SCNVector3(center.x, center.y, center.z)
        }
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        context.coordinator.pan = pan
        model.view = view
        apply(view, context: context)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) { apply(view, context: context) }

    private func apply(_ view: SCNView, context: Context) {
        let brushing = tool == .erase || tool == .patch
        view.allowsCameraControl = !brushing
        context.coordinator.tool = tool
        context.coordinator.pixels = pixels
        context.coordinator.pan?.isEnabled = brushing
    }
}

/// Экран правки модели (на весь экран).
struct MeshEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let original: URL
    let title: String
    var onSaved: () -> Void = {}
    @StateObject private var model = MeshEditorModel()
    /// Открывается на «Смотреть»: движение пальцем поворачивает модель, а не стирает её. Ластик человек включает сам.
    @State private var tool: MeshEditorModel.Tool = .look
    @State private var brush = 0.45
    @State private var cut = 0.0
    @State private var confirmDiscard = false
    @State private var failed: String?

    init(url: URL, original: URL, title: String, onSaved: @escaping () -> Void = {}) {
        self.url = url
        self.original = original
        self.title = title
        self.onSaved = onSaved
    }

    private var pixels: CGFloat { CGFloat(14 + brush * 56) }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if model.opening {
                ProgressView().controlSize(.large)
            } else if model.mesh != nil {
                MeshEditorSceneView(model: model, tool: tool, pixels: pixels).ignoresSafeArea()
            } else {
                MaketEmptyState(symbol: "cube.transparent", title: "Модель не открылась",
                                text: "Файл повреждён или стёрт. Закройте и снимите предмет ещё раз.", button: "Закрыть", page: true) { dismiss() }
            }
            if model.opening || model.mesh != nil {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    if model.mesh != nil { panel }
                }
            }
        }
        .disabled(model.saving || model.working)
        .task { await model.open(url) }
        .statusBarHidden()
        .holdsScreen(model.changed || model.working)
        .confirmationDialog("Выйти без сохранения?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Не сохранять", role: .destructive) { dismiss() }
            Button("Остаться", role: .cancel) {}
        }
        .onChange(of: cut) { _, value in model.previewCut(value) }
        .onChange(of: tool) { _, value in if value != .cut { cut = 0; model.previewCut(0) } }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: tool)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { if model.changed { confirmDiscard = true } else { dismiss() } } label: {
                Text("Отмена").font(.headline).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .glassSurface(in: MaketPlate(), interactive: true)
            }
            .buttonStyle(.pressScale)
            Spacer()
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .glassSurface(in: MaketPlate())
            Spacer()
            Button { save() } label: {
                Text("Сохранить").font(.headline.weight(.semibold))
                    .opacity(model.saving ? 0 : 1)
                    .overlay { if model.saving { ProgressView().tint(Theme.onAccent) } }
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .maketActionPlate(model.changed)
            }
            .buttonStyle(.pressScale)
            .disabled(!model.changed)
        }
        .padding(.horizontal, 14).padding(.top, 8)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if model.working {
                    ProgressView()
                } else if let failed {
                    Label(failed.tr, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                } else if let notice = model.notice {
                    Label(notice.tr, systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success)
                } else {
                    Text(tool.hint.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .transition(.opacity)
            switch tool {
            case .erase, .patch:
                Text("Размер кисти").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
                HStack(spacing: 10) {
                    Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(Theme.muted)
                    Slider(value: $brush, in: 0...1).tint(Theme.fill)
                    Image(systemName: "circle.fill").font(.system(size: 18)).foregroundStyle(Theme.muted)
                }
                .accessibilityLabel("Размер кисти")
                if tool == .patch {
                    Button { model.fillAllHoles() } label: { chip("Замазать все небольшие дыры", icon: "bandage.fill") }
                        .buttonStyle(.pressScale)
                }
            case .cut:
                Slider(value: $cut, in: 0...0.6).tint(Theme.fill).accessibilityLabel("Высота среза")
                Button { model.applyCut(cut); cut = 0 } label: { chip("Срезать всё ниже плоскости", icon: "scissors") }
                    .buttonStyle(.pressScale)
                    .disabled(cut <= 0).opacity(cut <= 0 ? 0.65 : 1)
                    .accessibilityHint(Text("Сначала поднимите ползунок"))
            case .look:
                EmptyView()
            }
            HStack(spacing: 8) {
                ForEach(MeshEditorModel.Tool.allCases) { item in
                    Button { tool = item; model.notice = nil; Haptics.selection() } label: {
                        VStack(spacing: 6) {
                            Image(systemName: item.icon).font(.system(size: 20, weight: .semibold)).frame(height: 24)
                            Text(item.title.tr).font(.footnote.weight(.semibold))
                                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(tool == item ? Theme.onChosen : Theme.ink)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .background { MaketChoicePlate(selected: tool == item) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressScale)
                    .accessibilityAddTraits(tool == item ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                Button { model.removeDebris() } label: { chip("Убрать мелкие обрывки", icon: "sparkles") }
                    .buttonStyle(.pressScale)
                Button { model.undo() } label: { chip("Отменить", icon: "arrow.uturn.backward") }
                    .buttonStyle(.pressScale)
                    .disabled(!model.canUndo).opacity(model.canUndo ? 1 : 0.65)
            }
        }
        .padding(16)
        .glassCard(radius: 22)
        .padding(.horizontal, 10).padding(.bottom, 10)
        .readableWidth(620)
    }

    private func chip(_ text: String, icon: String) -> some View {
        Label(text.tr, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func save() {
        failed = nil
        Task {
            if await model.save(to: url, original: original) {
                Haptics.success()
                onSaved()
                dismiss()
            } else {
                failed = "Не получилось сохранить модель — исходная не тронута.".tr
                Haptics.warning()
            }
        }
    }
}
