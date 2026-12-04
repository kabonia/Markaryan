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
            case .look: return "Крутите одним пальцем, приближайте двумя. Выберите инструмент внизу."
            case .erase: return "Ведите пальцем по лишнему — оно исчезнет. Чтобы повернуть модель, нажмите «Смотреть»."
            case .patch: return "Проведите по краю дыры — она затянется, с цветом краёв."
            case .cut: return "Двигайте ползунок — всё ниже зелёной плоскости уйдёт: стол, земля, подставка."
            }
        }
    }

    let mesh: EditableMesh?
    let scene = SCNScene()
    @Published private(set) var changed = false
    @Published private(set) var canUndo = false
    @Published var notice: String?
    weak var view: SCNView?

    private var content = SCNNode()
    private let cutPlane = SCNNode()
    private let cursor = SCNNode()
    private var stroke: [(part: Int, triangle: Int)] = []
    private var lastRefresh = Date.distantPast
    private var lastPatch = Date.distantPast
    private var pendingRefresh = false

    init(url: URL) {
        mesh = EditableMesh(url: url)
        scene.background.contents = UIColor(red: 0.075, green: 0.08, blue: 0.095, alpha: 1)
        if let mesh {
            content = mesh.node()
            scene.rootNode.addChildNode(content)
            let span = CGFloat(max(0.05, mesh.size))
            let plane = SCNPlane(width: span * 1.4, height: span * 1.4)
            let material = SCNMaterial()
            material.diffuse.contents = UIColor.systemGreen.withAlphaComponent(0.28)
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
        guard let view, let mesh, tool == .erase || tool == .patch else { return }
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
            // Поиск дыр проходит всю модель — не чаще 4 раз в секунду.
            guard Date().timeIntervalSince(lastPatch) > 0.25 else { return }
            lastPatch = Date()
            if mesh.fillHoles(near: center, radius: radius * 1.5) > 0 { changed = true; refresh(force: true); Haptics.tap() }
        default:
            break
        }
    }

    func endStroke() {
        cursor.isHidden = true
        guard let mesh else { return }
        if !stroke.isEmpty { mesh.commit(stroke); stroke = [] }
        refresh(force: true)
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
        guard let mesh else { return }
        let removed = mesh.removeDebris()
        if removed > 0 { changed = true; Haptics.success() }
        notice = removed > 0 ? "Мелкий мусор убран.".tr : "Мелких отдельных кусков не нашлось.".tr
        refresh(force: true)
    }

    func fillAllHoles() {
        guard let mesh else { return }
        let filled = mesh.fillHoles(near: nil, radius: 0, maxEdges: 250)
        if filled > 0 { changed = true; Haptics.success() }
        notice = filled > 0 ? String(format: "Замазано дыр: %lld.".tr, filled) : "Небольших дыр не нашлось.".tr
        refresh(force: true)
    }

    func undo() {
        mesh?.undo()
        changed = true
        notice = nil
        refresh(force: true)
    }

    /// Сохранить вместо исходной модели; исходная остаётся копией (её можно вернуть).
    func save(to url: URL, original: URL) -> Bool {
        guard let mesh else { return false }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("edited-\(UUID().uuidString).usdz")
        guard mesh.write(to: temp) else { return false }
        if !FileManager.default.fileExists(atPath: original.path) { try? FileManager.default.copyItem(at: url, to: original) }
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
            return true
        } catch {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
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
        view.backgroundColor = UIColor(red: 0.075, green: 0.08, blue: 0.095, alpha: 1)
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
    @StateObject private var model: MeshEditorModel
    @State private var tool: MeshEditorModel.Tool = .erase
    @State private var brush = 0.45
    @State private var cut = 0.0
    @State private var confirmDiscard = false
    @State private var failed: String?

    init(url: URL, original: URL, title: String, onSaved: @escaping () -> Void = {}) {
        self.url = url
        self.original = original
        self.title = title
        self.onSaved = onSaved
        _model = StateObject(wrappedValue: MeshEditorModel(url: url))
    }

    private var pixels: CGFloat { CGFloat(14 + brush * 56) }

    var body: some View {
        ZStack {
            Color(red: 0.075, green: 0.08, blue: 0.095).ignoresSafeArea()
            if model.mesh != nil {
                MeshEditorSceneView(model: model, tool: tool, pixels: pixels).ignoresSafeArea()
            } else {
                Text("Модель не открылась для правки.").foregroundStyle(.white)
            }
            VStack(spacing: 0) {
                topBar
                Spacer()
                panel
            }
        }
        .statusBarHidden()
        .confirmationDialog("Выйти без сохранения?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Не сохранять", role: .destructive) { dismiss() }
        }
        .onChange(of: cut) { _, value in model.previewCut(value) }
        .onChange(of: tool) { _, value in if value != .cut { cut = 0; model.previewCut(0) } }
    }

    private var topBar: some View {
        HStack {
            Button("Отмена") { if model.changed { confirmDiscard = true } else { dismiss() } }
                .font(.headline).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 9).background(.black.opacity(0.45), in: Capsule())
            Spacer()
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
            Spacer()
            Button("Сохранить") { save() }
                .font(.headline).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 14).padding(.vertical, 9).background(Theme.accentGradient, in: Capsule())
                .disabled(!model.changed).opacity(model.changed ? 1 : 0.5)
        }
        .padding(.horizontal, 14).padding(.top, 8)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let failed {
                Label(failed.tr, systemImage: "exclamationmark.triangle").font(.caption.weight(.semibold)).foregroundStyle(Theme.danger)
            } else if let notice = model.notice {
                Label(notice.tr, systemImage: "checkmark.circle").font(.caption.weight(.semibold)).foregroundStyle(Theme.goldLight)
            } else {
                Text(tool.hint.tr).font(.caption).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            }
            switch tool {
            case .erase, .patch:
                HStack(spacing: 10) {
                    Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(.white.opacity(0.7))
                    Slider(value: $brush, in: 0...1).tint(Theme.goldLight)
                    Image(systemName: "circle.fill").font(.system(size: 18)).foregroundStyle(.white.opacity(0.7))
                }
                .accessibilityLabel("Размер кисти")
                if tool == .patch {
                    Button { model.fillAllHoles() } label: { chip("Замазать все небольшие дыры", icon: "bandage.fill") }
                }
            case .cut:
                Slider(value: $cut, in: 0...0.6).tint(.green).accessibilityLabel("Высота среза")
                Button { model.applyCut(cut); cut = 0 } label: { chip("Срезать всё ниже плоскости", icon: "scissors") }
                    .disabled(cut <= 0).opacity(cut <= 0 ? 0.5 : 1)
            case .look:
                EmptyView()
            }
            HStack(spacing: 8) {
                ForEach(MeshEditorModel.Tool.allCases) { item in
                    Button { tool = item; model.notice = nil; Haptics.tap() } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.icon).font(.headline)
                            Text(item.title.tr).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 9)
                        .foregroundStyle(tool == item ? Theme.onAccent : .white)
                        .background(tool == item ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.white.opacity(0.1)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tool == item ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                Button { model.removeDebris() } label: { chip("Убрать мусор", icon: "sparkles") }
                Button { model.undo() } label: { chip("Отменить", icon: "arrow.uturn.backward") }
                    .disabled(!model.canUndo).opacity(model.canUndo ? 1 : 0.5)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial.opacity(0.9), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 10).padding(.bottom, 10)
    }

    private func chip(_ text: String, icon: String) -> some View {
        Label(text.tr, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(.white)
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func save() {
        if model.save(to: url, original: original) {
            Haptics.success()
            onSaved()
            dismiss()
        } else {
            failed = "Не получилось сохранить модель — исходная не тронута.".tr
            Haptics.warning()
        }
    }
}
