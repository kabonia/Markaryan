import SwiftUI
import ARKit
import SceneKit
import AVFoundation

// MARK: - «Забор на вашем участке»: провели пальцем по земле — и он стоит
// Камера видит землю (ARKit), палец оставляет на ней линию в настоящих метрах, по ней встают столбы и пролёты. Длина, ворота и цена
// тут же. Раскладка — Core/FenceLine.swift, цена — тот же бесплатный расчёт, что в анкете.

struct FenceOnSite: View {
    @Binding var params: MetalParams
    @ObservedObject var live: LiveEstimate
    /// Забор нарисовали: длина — в анкету.
    let onLength: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var site = FenceSite()
    @State private var shot: SharedFile?
    @State private var denied = MaketCamera.blocked
    /// Анкета до камеры: крестик возвращает её, пустая линия — прежнюю длину.
    @State private var before: MetalParams?

    var body: some View {
        ZStack {
            if denied { closed } else {
                FenceSiteView(site: site).ignoresSafeArea()
                VStack(spacing: 0) {
                    top
                    Spacer(minLength: 0)
                    if !hint.isEmpty { note(hint).padding(.bottom, 12) }
                    if site.failed || site.lost {
                        MaketButton(title: "Перезапустить камеру", icon: "arrow.clockwise", primary: false) { site.restart() }.padding(.bottom, 12)
                    }
                    panel
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .holdsScreen(!site.line.isEmpty)
        .helperScreen("Забор на участке", details: "Длина \(CalculationEngine.format(site.line.rounded)) м, высота \(CalculationEngine.format(params.height)) м")
        .task { await allow() }
        .onAppear { if before == nil { before = params } }
        .onDisappear { site.stop() }
        .onChange(of: site.line) { _, line in rebuild(); onLength(line.isEmpty ? before?.length ?? params.length : line.rounded) }
        .onChange(of: look) { _, _ in rebuild() }
        .sheet(item: $shot) { ActivityShareSheet(items: [$0.url]) }
    }

    /// От чего зависит вид забора, кроме самой линии.
    private var look: String { "\(params.filling)|\(params.height)|\(params.gates)|\(params.wickets)" }

    private func rebuild() { site.build(FenceModel.Look(filling: params.filling, height: params.height, gates: params.gates, wickets: params.wickets)) }

    private func allow() async {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video) }
        denied = MaketCamera.blocked
    }

    // MARK: Верх и подсказка

    private var top: some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть") {
                if let before { params = before; onLength(before.length) }
                dismiss()
            }
            Spacer(minLength: 0)
            if !site.line.isEmpty {
                CircleGlassButton("arrow.uturn.backward", label: "Убрать последний кусок") { Haptics.tap(); site.undo() }
                CircleGlassButton("camera", label: "Снять") { photo() }
            }
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private var hint: String {
        if site.failed { return "Камера остановилась.".tr }
        if site.lost { return "Наведите камеру туда, где уже были.".tr }
        if site.trouble { return "Плохо видно землю. Ведите телефон медленнее, светлее — лучше.".tr }
        if !site.ready { return "Наведите камеру на землю и медленно поведите телефоном".tr }
        if site.line.isEmpty { return "Проведите пальцем по земле там, где будет забор".tr }
        let lost = site.line.left(gates: params.gates, wickets: params.wickets)
        return lost > 0 ? "Ворота не помещаются — проведите линию длиннее".tr : ""
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(Theme.darkGlass, in: MaketPlate())
            .padding(.horizontal, 24)
    }

    // MARK: Низ: метры, цена, высота и заполнение

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: site.line.isEmpty ? "—" : Units.length(site.line.rounded, digits: 1)).maketFont(30, .semibold, relativeTo: .title, digits: true).foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                Spacer(minLength: 8)
                if !site.line.isEmpty {
                    Text(verbatim: price).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(live.stale ? Theme.muted : Theme.ink).opacity(live.busy ? 0.55 : 1)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MetalOptions.filling, id: \.0) { item in GlassChip(item.1, selected: params.filling == item.0) { params.filling = item.0 } }
                }
            }
            HStack(spacing: 8) {
                ForEach([1.5, 1.8, 2, 2.5], id: \.self) { height in
                    GlassChip(Units.length(height, digits: 1), selected: abs(params.height - height) < 0.01) { params.height = height }
                }
            }
            PrimaryButton(title: "Взять в смету", icon: "checkmark") { Haptics.success(); dismiss() }
                .maketDisabled(site.line.isEmpty ? "Проведите линию по земле".tr : nil, dims: false)
        }
        .padding(16)
        .background(Theme.background, in: UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous))
        .ignoresSafeArea(edges: .bottom)
    }

    private var price: String { live.result.map { "≈ " + MoneyText.short($0.totals.typical.total) } ?? (live.busy ? "считаем сумму…".tr : "") }

    /// Снимок участка с забором — в «Фото», мастеру, соседу.
    private func photo() {
        guard let image = site.snapshot(), let data = image.jpegData(compressionQuality: 0.9) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Забор на участке".tr + ".jpg")
        guard (try? data.write(to: url, options: .atomic)) != nil else { return }
        Haptics.success()
        shot = SharedFile(url: url)
    }

    private var closed: some View {
        VStack(spacing: 16) {
            MaketEmptyState(symbol: "camera", title: "Камера выключена", text: "Разрешите её в «Настройках» iPhone — и забор встанет на участке. Длину можно вписать и без камеры.", button: "Открыть «Настройки»") {
                MaketCamera.openSettings(from: .metalEstimate)
            }
            MaketButton(title: "Закрыть", primary: false) { dismiss() }
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background.ignoresSafeArea())
    }
}

// MARK: - Земля, палец и модель

@MainActor final class FenceSite: NSObject, ObservableObject, ARSessionDelegate {
    @Published private(set) var line = FenceLine()
    /// Земля найдена: можно вести линию.
    @Published private(set) var ready = false
    @Published private(set) var trouble = false
    @Published private(set) var failed = false
    /// После звонка камера не узнаёт место: забор стоял бы не там.
    @Published private(set) var lost = false { didSet { fence.isHidden = lost } }

    let view = ARSCNView(frame: .zero)
    private let fence = SCNNode()
    private let trail = SCNNode()
    private var ground: Float?
    private var raw: [FenceLine.Spot] = []
    private var watch: Timer?

    override init() {
        super.init()
        view.autoenablesDefaultLighting = true
        view.automaticallyUpdatesLighting = true
        view.scene.rootNode.addChildNode(fence)
        view.scene.rootNode.addChildNode(trail)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        view.session.delegate = self
    }

    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) { Task { @MainActor in self.failed = true } }

    func start() {
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = .horizontal
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) { config.frameSemantics = .personSegmentationWithDepth }
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        UIApplication.shared.isIdleTimerDisabled = true
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.look() } }
    }

    func stop() {
        watch?.invalidate()
        watch = nil
        view.session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Камера меряет от нового места: прежняя линия на землю уже не ляжет.
    func restart() {
        failed = false
        lost = false
        ready = false
        ground = nil
        line = FenceLine()
        start()
    }

    /// Видна ли земля под серединой экрана и держится ли слежение.
    private func look() {
        guard let frame = view.session.currentFrame else { return }
        var dark = false, away = false
        switch frame.camera.trackingState {
        case .limited(.insufficientFeatures), .limited(.excessiveMotion): dark = true
        case .limited(.relocalizing): away = true
        default: break
        }
        if trouble != dark { trouble = dark }
        if lost != away { lost = away }
        guard !lost else { return }
        let middle = CGPoint(x: view.bounds.midX, y: view.bounds.height * 0.6)
        if !ready, hit(middle) != nil { ready = true; Haptics.success() }
    }

    /// Точка земли под пальцем. Плоскость земли продолжаем за найденный край: участок длиннее, чем видит датчик.
    private func hit(_ point: CGPoint) -> FenceLine.Spot? {
        for target in [ARRaycastQuery.Target.existingPlaneGeometry, .existingPlaneInfinite, .estimatedPlane] {
            guard let query = view.raycastQuery(from: point, allowing: target, alignment: .horizontal), let found = view.session.raycast(query).first else { continue }
            let at = found.worldTransform.columns.3
            guard let eye = view.session.currentFrame?.camera.transform.columns.3 else { return nil }
            // Стол и лавка тоже горизонтальны: земля — заметно ниже камеры.
            guard eye.y - at.y > 0.6, Double(simd_length(SIMD2(at.x - eye.x, at.z - eye.z))) < FenceLine.reach else { continue }
            if ground == nil || at.y < (ground ?? 0) - 0.15 { ground = at.y }
            return FenceLine.Spot(x: Double(at.x), y: Double(at.z))
        }
        return nil
    }

    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        let point = pan.location(in: view)
        switch pan.state {
        case .began:
            raw = []
            Haptics.tap()
        case .changed:
            guard !lost, let spot = hit(point) else { return }
            if let last = raw.last, last.to(spot) < 0.12 { return }
            raw.append(spot)
            showTrail()
        case .ended, .cancelled:
            trail.childNodes.forEach { $0.removeFromParentNode() }
            var next = line
            if next.add(raw) { line = next; Haptics.success() } else { Haptics.warning() }
            raw = []
        default: break
        }
    }

    func undo() {
        var next = line
        next.undo()
        line = next
    }

    /// Жёлтый след, пока ведут.
    private func showTrail() {
        guard raw.count > 1, let ground else { return }
        let a = raw[raw.count - 2], b = raw[raw.count - 1], long = a.to(b)
        let bar = SCNBox(width: 0.06, height: 0.01, length: CGFloat(long), chamferRadius: 0)
        bar.firstMaterial?.diffuse.contents = UIColor(Theme.fill)
        bar.firstMaterial?.lightingModel = .constant
        let node = SCNNode(geometry: bar)
        node.position = SCNVector3(Float((a.x + b.x) / 2), ground + 0.01, Float((a.y + b.y) / 2))
        node.eulerAngles.y = Float(atan2(b.x - a.x, b.y - a.y))
        trail.addChildNode(node)
    }

    func build(_ look: FenceModel.Look) {
        fence.childNodes.forEach { $0.removeFromParentNode() }
        guard let ground, !line.isEmpty else { return }
        let model = FenceModel.make(line, look)
        model.position.y = ground
        fence.addChildNode(model)
    }

    func snapshot() -> UIImage? { view.bounds.width > 0 ? view.snapshot() : nil }
}

private struct FenceSiteView: UIViewRepresentable {
    let site: FenceSite
    func makeUIView(context: Context) -> ARSCNView { site.start(); return site.view }
    func updateUIView(_ view: ARSCNView, context: Context) {}
    static func dismantleUIView(_ view: ARSCNView, coordinator: ()) { view.session.pause() }
}

/// Столбы, лаги и заполнение по линии: размеры — как в расчёте (столб 60×60, пролёт до 2,5 м).
@MainActor enum FenceModel {
    struct Look: Equatable {
        var filling: String
        var height: Double
        var gates: Int
        var wickets: Int
    }

    static func make(_ line: FenceLine, _ look: Look) -> SCNNode {
        let root = SCNNode(), tall = CGFloat(look.height)
        let steel = paint(0x7E848D), sheet = paint(0x6B7682), leaf = paint(0x55585E)
        for piece in line.pieces(gates: look.gates, wickets: look.wickets) {
            let node = SCNNode(), long = CGFloat(piece.length)
            node.position = SCNVector3(Float((piece.from.x + piece.to.x) / 2), 0, Float((piece.from.y + piece.to.y) / 2))
            node.eulerAngles.y = Float(atan2(piece.to.x - piece.from.x, piece.to.y - piece.from.y))
            // Столбы по краям пролёта; соседние совпадают.
            for side in [-1.0, 1.0] { add(node, SCNBox(width: 0.06, height: tall + 0.08, length: 0.06, chamferRadius: 0), steel, 0, (tall + 0.08) / 2, long / 2 * side) }
            if piece.kind != .panel {
                fill(node, "profwall", leaf, long - 0.12, tall - 0.12, 0.1)
                if piece.kind == .gate { add(node, SCNBox(width: 0.05, height: tall - 0.1, length: 0.03, chamferRadius: 0), steel, 0, tall / 2, 0) }
                add(node, SCNBox(width: 0.08, height: 0.12, length: 0.05, chamferRadius: 0), paint(0xFFC400), 0, 1.05, long * 0.1)
            } else {
                for level in [0.3, tall - 0.3] { add(node, SCNBox(width: 0.03, height: 0.04, length: long, chamferRadius: 0), steel, -0.03, level, 0) }
                fill(node, look.filling, sheet, long - 0.06, tall - 0.08, 0.05)
            }
            root.addChildNode(node)
        }
        // Сотни планок — одной сеткой: телефон не греется.
        return root.flattenedClone()
    }

    private static func fill(_ node: SCNNode, _ kind: String, _ material: SCNMaterial, _ long: CGFloat, _ tall: CGFloat, _ low: CGFloat) {
        let middle = low + tall / 2
        switch kind {
        case "picket":
            let count = max(1, Int(long / 0.16))
            for index in 0..<count { add(node, SCNBox(width: 0.02, height: tall, length: 0.11, chamferRadius: 0), material, 0.02, middle, -long / 2 + long * (CGFloat(index) + 0.5) / CGFloat(count)) }
        case "mesh3d":
            let up = max(2, Int(long / 0.2)), across = max(2, Int(tall / 0.25))
            for index in 0...up { add(node, SCNBox(width: 0.006, height: tall, length: 0.006, chamferRadius: 0), material, 0, middle, -long / 2 + long * CGFloat(index) / CGFloat(up)) }
            for index in 0...across { add(node, SCNBox(width: 0.008, height: 0.008, length: long, chamferRadius: 0), material, 0, low + tall * CGFloat(index) / CGFloat(across), 0) }
        default:
            add(node, SCNBox(width: 0.02, height: tall, length: long, chamferRadius: 0), material, 0.02, middle, 0)
            // Рёбра профлиста.
            let ribs = max(1, Int(long / 0.2))
            for index in 0..<ribs { add(node, SCNBox(width: 0.012, height: tall, length: 0.04, chamferRadius: 0), material, 0.036, middle, -long / 2 + long * (CGFloat(index) + 0.5) / CGFloat(ribs)) }
        }
    }

    private static func add(_ node: SCNNode, _ box: SCNBox, _ material: SCNMaterial, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) {
        box.materials = [material]
        let child = SCNNode(geometry: box)
        child.position = SCNVector3(Float(x), Float(y), Float(z))
        node.addChildNode(child)
    }

    private static func paint(_ hex: UInt32) -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = UIColor(Theme.rgb(hex))
        material.lightingModel = .blinn
        return material
    }
}
