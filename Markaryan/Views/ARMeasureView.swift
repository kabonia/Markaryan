import SwiftUI
import ARKit
import RealityKit
import AVFoundation
import Combine
import simd

enum ARMode: String, CaseIterable, Identifiable {
    case distance = "Длина", area = "Площадь", preview = "Макет"
    var id: String { rawValue }
}
enum ARPreviewKind: String, CaseIterable, Identifiable {
    case slab = "Плита", walls = "Стены", roof = "Крыша", window = "Окно", door = "Дверь", septic = "Септик"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .slab: return "square.3.layers.3d"
        case .walls: return "square.split.2x2"
        case .roof: return "house"
        case .window: return "macwindow"
        case .door: return "door.left.hand.open"
        case .septic: return "cylinder"
        }
    }
}
enum ARBlueprintPreset: CaseIterable, Identifiable {
    case slab, walls, roof, window, door, septic
    var id: String { title }
    var title: String { switch self { case .slab: return "Плита 8 × 10 м"; case .walls: return "Коробка 8 × 10 м"; case .roof: return "Кровля 8 × 10 м"; case .window: return "Окно 1,5 × 1,4 м"; case .door: return "Дверь 0,9 × 2,1 м"; case .septic: return "Септик 2 × 2 м" } }
    var kind: ARPreviewKind { switch self { case .slab: return .slab; case .walls: return .walls; case .roof: return .roof; case .window: return .window; case .door: return .door; case .septic: return .septic } }
    var dimensions: (String, String, String) { switch self { case .slab: return ("10", "8", "0,25"); case .walls: return ("10", "8", "3"); case .roof: return ("10", "8", "2,4"); case .window: return ("1,5", "0,18", "1,4"); case .door: return ("0,9", "0,08", "2,1"); case .septic: return ("2", "2", "2") } }
}
@MainActor final class ARMeasureModel: NSObject, ObservableObject, ARSessionDelegate {
    @Published var mode: ARMode = .distance
    @Published var previewKind: ARPreviewKind = .slab
    @Published var status = "Медленно наведите камеру на освещённую поверхность"
    @Published var points: [SIMD3<Float>] = []
    @Published var ready = false
    @Published var permission = false
    @Published var denied = false
    @Published var lengthText = "3"
    @Published var widthText = "2"
    @Published var heightText = "0,2"
    /// Камера перезапустилась после звонка или сворачивания: поставленного макета и точек больше нет.
    @Published var restarts = 0
    var arView: ARView?
    private var readinessTimer: AnyCancellable?
    private var anchors: [AnchorEntity] = []
    private var previewAnchor: AnchorEntity?
    private var trackingNormal = false
    private var floorY: Float?
    var supported: Bool { ARWorldTrackingConfiguration.isSupported }
    var distance: Double {
        guard points.count == 2 else { return 0 }
        return MeasurementGeometry.distance(points[0], points[1])
    }
    var area: Double { MeasurementGeometry.floorArea(points) }
    /// Opens the camera immediately if access was granted earlier (no extra tap on every launch).
    func checkExistingAccess() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: permission = true
        case .denied, .restricted: denied = true
        default: break
        }
    }
    func requestAccess() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: permission = true
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video) { granted in Task { @MainActor in self.permission = granted; self.denied = !granted } }
        default: denied = true
        }
    }
    func start(_ view: ARView) {
        arView = view
        view.session.delegate = self
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        // Check the centre point ~8 times per second instead of on every camera frame (60 fps):
        // less CPU and heat, the reticle still feels instant.
        readinessTimer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let hit = self.centerHit() != nil
                if self.ready != hit { self.ready = hit }
            }
        }
    }
    func stop() { readinessTimer?.cancel(); readinessTimer = nil; arView?.session.pause() }
    func restart() { reset(); if let arView { start(arView) } }
    func apply(_ preset: ARBlueprintPreset) { previewKind = preset.kind; let values = preset.dimensions; lengthText = values.0; widthText = values.1; heightText = values.2; status = String(format: "Выбран макет: %@. Наведите центр на поверхность и разместите его.".tr, preset.title.tr) }
    func snapshot(_ completion: @escaping (UIImage?) -> Void) { arView?.snapshot(saveToHDR: false) { image in Task { @MainActor in completion(image) } } }
    func centerHit() -> SIMD3<Float>? {
        guard trackingNormal, let view = arView else { return nil }
        let alignment: ARRaycastQuery.TargetAlignment = mode == .distance ? .any : .horizontal
        let results = view.raycast(from: CGPoint(x: view.bounds.midX, y: view.bounds.midY), allowing: .existingPlaneGeometry, alignment: alignment)
        guard let result = results.first else { return nil }
        let position = result.worldTransform.columns.3
        let hit = SIMD3(position.x, position.y, position.z)
        if mode == .area, let y = floorY, abs(hit.y - y) > 0.04 { return nil }
        return hit
    }
    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let normal: Bool
        let message: String
        switch camera.trackingState {
        case .normal: normal = true; message = "Найдите поверхность и наведите центр на точку"
        case .limited(.excessiveMotion): normal = false; message = "Двигайте iPhone медленнее"
        case .limited(.insufficientFeatures): normal = false; message = "Мало ориентиров. Выберите освещённую фактурную поверхность"
        default: normal = false; message = "Осматривайте поверхность: AR уточняет положение"
        }
        Task { @MainActor in self.trackingNormal = normal; self.status = message; if !normal { self.ready = false } }
    }
    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in self.ready = false; self.trackingNormal = false; self.status = "AR приостановлен. После возврата начните новый замер." }
    }
    nonisolated func sessionInterruptionEnded(_ session: ARSession) { Task { @MainActor in self.restart(); self.restarts += 1 } }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.status = String(format: "Камера недоступна: %@. Нажмите «Начать заново».".tr, message); self.ready = false; self.trackingNormal = false }
    }
    func reset() {
        anchors.forEach { $0.removeFromParent() }; anchors.removeAll(); previewAnchor?.removeFromParent(); previewAnchor = nil; points.removeAll(); floorY = nil
    }
    func undo() {
        guard !points.isEmpty else { return }
        let retained = Array(points.dropLast()); reset(); points = retained; floorY = points.first?.y; redraw()
    }
    func addPoint() {
        guard var hit = centerHit() else { status = "Сначала найдите поверхность: крестик в центре должен стать жёлтым."; return }
        if mode == .preview { placePreview(at: hit); return }
        if mode == .distance && points.count == 2 { reset() }
        guard points.count < 12 else { status = "До 12 точек в одном контуре."; return }
        if mode == .area {
            if floorY == nil { floorY = hit.y }
            hit.y = floorY ?? hit.y
        }
        if points.contains(where: { simd_distance($0, hit) < 0.02 }) { status = "Точки слишком близко: выберите другую точку."; return }
        if mode == .area && wouldIntersect(hit) { status = "Контур пересекается. Добавляйте углы последовательно по периметру."; return }
        points.append(hit); redraw()
        Haptics.tap()
        status = mode == .distance ? (points.count == 1 ? "Отметьте вторую точку" : "Расстояние измерено. Новый замер начнётся с первой точки") : String(format: "Точек: %lld. Обходите углы пола по порядку".tr, points.count)
    }
    func wouldIntersect(_ point: SIMD3<Float>) -> Bool { MeasurementGeometry.selfIntersects(points + [point]) }
    func redraw() {
        anchors.forEach { $0.removeFromParent() }; anchors.removeAll()
        guard let view = arView else { return }
        let material = SimpleMaterial(color: Brand.markFill, isMetallic: false)
        for (index, point) in points.enumerated() {
            let anchor = AnchorEntity(world: point)
            anchor.addChild(ModelEntity(mesh: .generateSphere(radius: 0.014), materials: [material]))
            view.scene.addAnchor(anchor); anchors.append(anchor)
            if index > 0 { line(points[index-1], point) }
        }
        if mode == .area && points.count > 2 { line(points.last!, points[0]) }
    }
    func line(_ start: SIMD3<Float>, _ end: SIMD3<Float>) {
        guard let view = arView else { return }
        let delta = end - start, length = simd_length(delta)
        guard length > 0 else { return }
        let anchor = AnchorEntity(world: (start + end) / 2)
        let line = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.007, length, 0.007)), materials: [SimpleMaterial(color: Brand.markFill, isMetallic: false)])
        line.orientation = simd_quatf(from: SIMD3<Float>(0,1,0), to: simd_normalize(delta))
        anchor.addChild(line); view.scene.addAnchor(anchor); anchors.append(anchor)
    }
    func placePreview(at hit: SIMD3<Float>) {
        guard let length = CalculationEngine.parse(lengthText), let width = CalculationEngine.parse(widthText), let height = CalculationEngine.parse(heightText), (0.05...30).contains(length), (0.05...30).contains(width), (0.02...10).contains(height), let view = arView else {
            status = "Размеры: длина и ширина 0,05–30 м, высота 0,02–10 м."; return
        }
        previewAnchor?.removeFromParent()
        let previewLength = Float(length), previewWidth = Float(width), previewHeight = Float(height)
        let anchor = AnchorEntity(world: hit)

        switch previewKind {
        case .slab:
            break
        case .walls:
            addWalls(to: anchor, width: previewWidth, length: previewLength, height: previewHeight)
        case .roof:
            addRoof(to: anchor, width: previewWidth, length: previewLength, height: previewHeight)
        case .window:
            // У окна и двери «длина» — это ширина проёма, «ширина» — толщина.
            addWindow(to: anchor, width: previewLength, height: previewHeight)
        case .door:
            addDoor(to: anchor, width: previewLength, height: previewHeight)
        case .septic:
            addSeptic(to: anchor, diameter: previewWidth, height: previewHeight)
        }
        if previewKind != .slab {
            finishPreview(anchor, description: String(format: "%@: %@ × %@ × %@ м. Это визуальный макет, размеры перепроверьте на объекте.".tr,
                                                                previewKind.rawValue.tr, widthText, lengthText, heightText))
            return
        }

        // Construction preview: a gravel base, concrete slab, rebar grid and a high-contrast perimeter.
        // The materials are deliberately matte so the object stays legible under changing outdoor light.
        let base = ModelEntity(
            mesh: .generateBox(size: SIMD3<Float>(previewWidth + 0.12, 0.025, previewLength + 0.12)),
            materials: [material(color: UIColor(red: 0.26, green: 0.28, blue: 0.26, alpha: 1), roughness: 1)]
        )
        base.position.y = 0.0125
        anchor.addChild(base)

        let slab = ModelEntity(
            mesh: .generateBox(size: SIMD3<Float>(previewWidth, previewHeight, previewLength)),
            materials: [material(color: UIColor(red: 0.52, green: 0.54, blue: 0.52, alpha: 1), roughness: 0.92)]
        )
        slab.position.y = previewHeight / 2 + 0.025
        anchor.addChild(slab)

        let edgeMaterial = material(color: Brand.markFill, roughness: 0.58)
        let topY = previewHeight + 0.04
        let edgeThickness: Float = 0.018
        for (position, size) in [
            (SIMD3<Float>(0, topY, -previewLength / 2), SIMD3<Float>(previewWidth, edgeThickness, edgeThickness)),
            (SIMD3<Float>(0, topY, previewLength / 2), SIMD3<Float>(previewWidth, edgeThickness, edgeThickness)),
            (SIMD3<Float>(-previewWidth / 2, topY, 0), SIMD3<Float>(edgeThickness, edgeThickness, previewLength)),
            (SIMD3<Float>(previewWidth / 2, topY, 0), SIMD3<Float>(edgeThickness, edgeThickness, previewLength))
        ] {
            let edge = ModelEntity(mesh: .generateBox(size: size), materials: [edgeMaterial])
            edge.position = position
            anchor.addChild(edge)
        }

        let rebarMaterial = material(color: UIColor(red: 0.16, green: 0.2, blue: 0.19, alpha: 0.88), roughness: 0.52)
        let spacing: Float = max(0.18, min(0.35, max(previewWidth, previewLength) / 12))
        let barLength = max(Float(0), previewLength - 0.08)
        let barWidth = max(Float(0), previewWidth - 0.08)
        stride(from: -previewWidth / 2 + spacing, through: previewWidth / 2 - spacing, by: spacing).forEach { x in
            let bar = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.009, 0.009, barLength)), materials: [rebarMaterial])
            bar.position = [x, topY + 0.025, 0]
            anchor.addChild(bar)
        }
        stride(from: -previewLength / 2 + spacing, through: previewLength / 2 - spacing, by: spacing).forEach { z in
            let bar = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(barWidth, 0.009, 0.009)), materials: [rebarMaterial])
            bar.position = [0, topY + 0.04, z]
            anchor.addChild(bar)
        }

        view.scene.addAnchor(anchor)
        previewAnchor = anchor
        Haptics.success()
        status = String(format: "Плита %@ × %@ × %@ м. Жёлтая кромка и сетка — визуальный макет, не схема армирования.".tr, widthText, lengthText, heightText)
    }

    private func finishPreview(_ anchor: AnchorEntity, description: String) {
        arView?.scene.addAnchor(anchor)
        previewAnchor = anchor
        status = description
    }

    private func addWalls(to anchor: AnchorEntity, width: Float, length: Float, height: Float) {
        let wall: Float = min(0.25, max(0.08, min(width, length) / 20))
        let concrete = material(color: UIColor(red: 0.62, green: 0.61, blue: 0.57, alpha: 0.82), roughness: 0.9)
        for (position, size) in [
            (SIMD3<Float>(0, height / 2, -length / 2 + wall / 2), SIMD3<Float>(width, height, wall)),
            (SIMD3<Float>(0, height / 2, length / 2 - wall / 2), SIMD3<Float>(width, height, wall)),
            (SIMD3<Float>(-width / 2 + wall / 2, height / 2, 0), SIMD3<Float>(wall, height, length)),
            (SIMD3<Float>(width / 2 - wall / 2, height / 2, 0), SIMD3<Float>(wall, height, length))
        ] {
            let entity = ModelEntity(mesh: .generateBox(size: size), materials: [concrete])
            entity.position = position
            anchor.addChild(entity)
        }
        // Shallow block joints sit clearly in front of the wall plane, avoiding coplanar flicker.
        let joint = material(color: UIColor(red: 0.31, green: 0.30, blue: 0.27, alpha: 1), roughness: 1)
        let frontZ = -length / 2 - 0.012
        let row: Float = 0.22
        stride(from: row, through: height - row / 2, by: row).forEach { y in
            let seam = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(max(0.08, width - 0.08), 0.012, 0.016)), materials: [joint])
            seam.position = [0, y, frontZ]
            anchor.addChild(seam)
        }
        stride(from: -width / 2 + 0.3, through: width / 2 - 0.15, by: 0.6).forEach { x in
            let seam = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.012, height - 0.08, 0.016)), materials: [joint])
            seam.position = [x, height / 2, frontZ]
            anchor.addChild(seam)
        }
    }

    private func addRoof(to anchor: AnchorEntity, width: Float, length: Float, height: Float) {
        let rise = max(0.25, height)
        let halfRun = width / 2
        let slopeLength = sqrt(halfRun * halfRun + rise * rise)
        let roof = material(color: UIColor(red: 0.18, green: 0.22, blue: 0.24, alpha: 0.9), roughness: 0.72)
        let angle = atan2(rise, halfRun)
        for side: Float in [-1, 1] {
            let panel = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(slopeLength, 0.07, length)), materials: [roof])
            panel.position = SIMD3<Float>(side * halfRun / 2, rise / 2, 0)
            panel.orientation = simd_quatf(angle: -side * angle, axis: SIMD3<Float>(0, 0, 1))
            let seamMaterial = material(color: UIColor(red: 0.09, green: 0.12, blue: 0.14, alpha: 1), roughness: 0.62)
            stride(from: -slopeLength / 2 + 0.22, through: slopeLength / 2 - 0.15, by: 0.32).forEach { x in
                let seam = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.024, 0.024, max(0.1, length - 0.05))), materials: [seamMaterial])
                seam.position = [x, 0.05, 0]
                panel.addChild(seam)
            }
            anchor.addChild(panel)
        }
    }

    private func addWindow(to anchor: AnchorEntity, width: Float, height: Float) {
        let frame = material(color: UIColor(red: 0.1, green: 0.12, blue: 0.13, alpha: 0.95), roughness: 0.45)
        let glass = material(color: UIColor(red: 0.22, green: 0.53, blue: 0.65, alpha: 1), roughness: 0.16, metallic: 0.12)
        let depth: Float = 0.06, edge: Float = min(0.1, max(0.035, min(width, height) / 12))
        let pane = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(width, height, depth / 2)), materials: [glass])
        pane.position.y = height / 2
        anchor.addChild(pane)
        for (position, size) in [
            (SIMD3<Float>(0, height, 0), SIMD3<Float>(width + edge, edge, depth)),
            (SIMD3<Float>(0, 0, 0), SIMD3<Float>(width + edge, edge, depth)),
            (SIMD3<Float>(-width / 2, height / 2, 0), SIMD3<Float>(edge, height, depth)),
            (SIMD3<Float>(width / 2, height / 2, 0), SIMD3<Float>(edge, height, depth))
        ] {
            let entity = ModelEntity(mesh: .generateBox(size: size), materials: [frame]); entity.position = position; anchor.addChild(entity)
        }
    }

    private func addDoor(to anchor: AnchorEntity, width: Float, height: Float) {
        let frame = material(color: UIColor(red: 0.11, green: 0.09, blue: 0.07, alpha: 0.95), roughness: 0.68)
        let wood = material(color: UIColor(red: 0.49, green: 0.27, blue: 0.13, alpha: 0.92), roughness: 0.78)
        let depth: Float = 0.08, edge: Float = min(0.1, max(0.04, min(width, height) / 14))
        let panel = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(width, height, depth)), materials: [wood]); panel.position.y = height / 2; anchor.addChild(panel)
        let panelDetail = material(color: UIColor(red: 0.29, green: 0.15, blue: 0.07, alpha: 1), roughness: 0.84)
        for y in [height * 0.26, height * 0.5, height * 0.74] {
            let rail = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(max(0.08, width - 0.15), 0.025, 0.02)), materials: [panelDetail])
            rail.position = [0, y, depth / 2 + 0.014]
            anchor.addChild(rail)
        }
        for (position, size) in [
            (SIMD3<Float>(-width / 2, height / 2, 0), SIMD3<Float>(edge, height + edge, depth * 1.3)),
            (SIMD3<Float>(width / 2, height / 2, 0), SIMD3<Float>(edge, height + edge, depth * 1.3)),
            (SIMD3<Float>(0, height, 0), SIMD3<Float>(width + edge, edge, depth * 1.3))
        ] {
            let entity = ModelEntity(mesh: .generateBox(size: size), materials: [frame]); entity.position = position; anchor.addChild(entity)
        }
    }

    private func addSeptic(to anchor: AnchorEntity, diameter: Float, height: Float) {
        let side = max(0.16, diameter)
        let body = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(side, height, side)), materials: [material(color: UIColor(red: 0.42, green: 0.44, blue: 0.47, alpha: 0.9), roughness: 0.76)])
        body.position.y = height / 2
        anchor.addChild(body)
        let bandMaterial = material(color: UIColor(red: 0.20, green: 0.21, blue: 0.23, alpha: 1), roughness: 0.86)
        for y in [height * 0.22, height * 0.5, height * 0.78] {
            let band = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(side + 0.012, 0.035, side + 0.012)), materials: [bandMaterial])
            band.position = [0, y, 0]
            anchor.addChild(band)
        }
        let hatch = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(side * 0.45, 0.04, side * 0.45)), materials: [material(color: Brand.markFill, roughness: 0.55)])
        hatch.position.y = height + 0.02
        anchor.addChild(hatch)
    }

    private func material(color: UIColor, roughness: Float, metallic: Float = 0) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor.tint = color
        material.roughness = PhysicallyBasedMaterial.Roughness(floatLiteral: roughness)
        material.metallic = PhysicallyBasedMaterial.Metallic(floatLiteral: metallic)
        return material
    }
}
struct ARCameraView: UIViewRepresentable {
    let model: ARMeasureModel
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        model.start(view); return view
    }
    func updateUIView(_ uiView: ARView, context: Context) {}
    static func dismantleUIView(_ uiView: ARView, coordinator: ()) { uiView.session.pause() }
}
struct ARMeasureView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @StateObject private var model = ARMeasureModel()
    @State private var showTransfer = false
    /// «?» — памятка (экран без навигационной панели: кнопка «?» модификатора тут не видна).
    @State private var showHelp = false
    /// Снимок AR для «Поделиться»: лист открывается по самому снимку — не пустым, если снимок ещё не дошёл до экрана.
    @State private var snapshot: SnapshotShare?
    private struct SnapshotShare: Identifiable { let id = UUID(); let image: UIImage }
    @State private var showLengthTransfer = false
    /// Макет поставлен — шаг «Готово» и «Что дальше». Только подача: сбрасывается при смене режима и «Сбросить».
    @State private var previewPlaced = false
    private var cameraOn: Bool { model.supported && model.permission }

    private static func modeIcon(_ mode: ARMode) -> String {
        switch mode {
        case .distance: return "ruler"
        case .area: return "square.dashed"
        case .preview: return "cube"
        }
    }

    /// Три режима с пояснением: что меряет и как. Русские ключи.
    private var modeChoices: [MaketChoice<ARMode>] {
        [
            MaketChoice(id: ARMode.distance, symbol: Self.modeIcon(.distance), title: "Длина",
                        detail: "Две точки — расстояние между ними: стена, проём, участок.", palette: .green),
            MaketChoice(id: ARMode.area, symbol: Self.modeIcon(.area), title: "Площадь",
                        detail: "Отметьте углы пола по кругу — посчитаем площадь и сохраним как план.", palette: .blue),
            MaketChoice(id: ARMode.preview, symbol: Self.modeIcon(.preview), title: "Макет",
                        detail: "Поставьте на площадке плиту, стены, крышу, окно или септик в натуральную величину.", palette: .violet)
        ]
    }

    var body: some View {
        ZStack {
            if cameraOn {
                Color.black.ignoresSafeArea()
                ARCameraView(model: model).ignoresSafeArea().hidesAssistantOrb()
                reticle
            } else {
                MeshBackground()
            }
            VStack(spacing: 12) {
                topBar
                if cameraOn {
                    // Режим — подписанные сегменты и строка «что делает выбранный».
                    MaketModeSwitch(modeChoices, selection: $model.mode, tone: .overlay)
                        .padding(.horizontal, 16)
                        .onChange(of: model.mode) { _, _ in
                            model.reset()
                            previewPlaced = false
                        }
                    ScanCoachPill(text: model.status, icon: model.ready ? "scope" : "iphone.gen3.radiowaves.left.and.right", warning: false)
                        // После прерывания макета на площадке нет — «Что дальше» не показываем.
                        .onChange(of: model.restarts) { _, _ in previewPlaced = false }
                        .padding(.horizontal, 20)
                    Spacer()
                    controls
                } else {
                    ScrollView {
                        intro
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .padding(.top, 8)
        }.onDisappear { model.stop() }
            .onAppear {
                model.checkExistingAccess()
                // «Обвести пол камерой» из скана: сразу режим площади.
                if store.arStartsWithArea { model.mode = .area; store.arStartsWithArea = false }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.mode)
            // Контур пола набран: ссылка и голос его не закроют.
            .holdsScreen(model.mode == .area && !model.points.isEmpty)
            .helperScreen("AR‑замер").featureIntro(.ar)
            .sheet(isPresented: $showHelp) { FeatureIntroSheet(intro: .ar) }
            .confirmationDialog("Использовать площадь в расчёте", isPresented: $showTransfer, titleVisibility: .visible) {
                ForEach([CalculationKind.tiles, .screed, .paint, .plaster, .drywall, .insulation]) { kind in Button(kind.title.tr) { transfer(kind, key: "area", value: model.area) } }
            }
            .confirmationDialog("Использовать длину в расчёте", isPresented: $showLengthTransfer, titleVisibility: .visible) {
                Button("Плита — длина") { transfer(.slab, key: "length", value: model.distance) }
                Button("Плита — ширина") { transfer(.slab, key: "width", value: model.distance) }
                Button("Ленточный фундамент — длина лент") { transfer(.strip, key: "length", value: model.distance) }
                Button("Кладка — длина стен") { transfer(.masonry, key: "length", value: model.distance) }
                Button("Забор — длина") { transfer(.fence, key: "length", value: model.distance) }
            }
            .sheet(item: $snapshot) { shot in ActivityShareSheet(items: [BrandGraphics.watermarked(shot.image)]) }
    }

    /// Прицел в центре: белый на камере, изумрудный — когда поверхность найдена.
    private var reticle: some View {
        ZStack {
            Circle().strokeBorder(model.ready ? Theme.mint : Color.white.opacity(0.8), lineWidth: 2).frame(width: 46, height: 46)
                .scaleEffect(model.ready ? 1 : 0.85)
            Image(systemName: "plus").font(.system(size: 22, weight: .semibold)).foregroundStyle(model.ready ? Theme.mint : .white)
        }
        .shadow(color: .black.opacity(0.35), radius: 3)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: model.ready)
        .accessibilityHidden(true)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if cameraOn {
                Text("AR‑замер").font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .glassSurface(in: MaketPlate(), tone: .dark)
            } else {
                KickerLabel("AR‑замер", icon: "viewfinder")
            }
            Spacer()
            if cameraOn { TorchButton() }
            CircleGlassButton("questionmark", label: "Как пользоваться", tone: cameraOn ? .dark : .light) { showHelp = true }
            CircleGlassButton("xmark", label: "Закрыть AR", tone: cameraOn ? .dark : .light) { dismiss() }
        }
        .padding(.horizontal, 20)
    }

    private var intro: some View {
        VStack(spacing: 18) {
            GradientIconTile("viewfinder", palette: .blue, size: 72)
            Text(model.supported ? "Пространство\nв цифрах." : "AR недоступен на этом устройстве")
                .font(.screenTitle).tracking(-1.1).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            Text(model.supported ? "Наведите камеру — нажмите — готово: длина, площадь пола или макет постройки в натуральную величину." : "Для замеров нужен совместимый iPhone с камерой. Обычные калькуляторы работают без AR.")
                .foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            if model.supported {
                // Что измерить — выбор с пояснением до включения камеры (режим можно сменить и потом).
                VStack(alignment: .leading, spacing: 10) {
                    Text("Что измерить").font(.headline).foregroundStyle(Theme.ink)
                    MaketChoiceList(modeChoices, selection: $model.mode)
                    Text("Режим можно сменить и потом — вверху экрана камеры.").font(.footnote).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                MaketHint("Без AR: в «Обмере» задайте комнату по размерам рулетки или по фото плана — площадь посчитается сама.", symbol: "ruler")
            }
            if model.denied {
                Text("Разрешите камеру в настройках iPhone, затем откройте AR снова.").font(.footnote).foregroundStyle(Theme.ink)
                Link(destination: URL(string: UIApplication.openSettingsURLString)!) { SecondaryActionLabel(title: "Открыть настройки", icon: "gear") }
            } else if model.supported {
                PrimaryButton(title: "Включить камеру", icon: "camera") { model.requestAccess() }
            }
            Text("Камера не записывается. AR-замеры приблизительны; перед закупкой перепроверьте размеры рулеткой.").font(.footnote).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .readableWidth(560)
    }

    private var readout: String {
        if model.mode == .distance { return model.points.count == 2 ? "≈ " + Units.length(model.distance) : "Отметьте две точки".tr }
        return model.points.count >= 3 ? "≈ " + Units.area(model.area, digits: 2) : "Отметьте углы пола".tr
    }

    // MARK: Шаги «Наведите — Нажмите — Готово»

    private enum Stage: Int { case aim = 0, tap, done }

    /// Результат уже есть: длина по двум точкам, площадь по трём углам, макет поставлен.
    private var measured: Bool {
        switch model.mode {
        case .distance: return model.points.count == 2
        case .area: return model.points.count >= 3 && model.area > 0
        case .preview: return previewPlaced
        }
    }

    private var stage: Stage {
        if measured { return .done }
        return model.ready ? .tap : .aim
    }

    /// Те же пределы, что у размещения макета: иначе кнопка «Поставить» молча не сработает.
    private var previewSizesValid: Bool {
        guard let length = CalculationEngine.parse(model.lengthText),
              let width = CalculationEngine.parse(model.widthText),
              let height = CalculationEngine.parse(model.heightText) else { return false }
        return (0.05...30).contains(length) && (0.05...30).contains(width) && (0.02...10).contains(height)
    }

    /// Строка «что сделать сейчас» под шагами. Русский ключ.
    private var instruction: String {
        switch stage {
        case .aim:
            return "Наведите крестик в центре экрана на освещённый пол или стену и медленно ведите iPhone — крестик станет жёлтым."
        case .tap:
            switch model.mode {
            case .distance:
                return model.points.isEmpty ? "Крестик жёлтый — нажмите «Отметить точку»: это начало замера." : "Наведите на конец и нажмите «Отметить точку» ещё раз."
            case .area:
                return model.points.isEmpty ? "Наведите на угол пола и нажмите «Отметить угол». Обходите углы по кругу." : "Следующий угол — по кругу. Нужно минимум три угла."
            case .preview:
                return "Задайте размеры и нажмите «Поставить макет» — он встанет там, где крестик."
            }
        case .done:
            switch model.mode {
            case .distance: return "Длина готова. Ниже — что можно сделать с ней."
            case .area: return "Площадь готова. Остались углы — отметьте их тоже, площадь обновится."
            case .preview: return "Макет на месте. Обойдите его, сделайте снимок или поставьте заново."
            }
        }
    }

    private var primaryTitle: String {
        switch model.mode {
        case .distance: return "Отметить точку"
        case .area: return "Отметить угол"
        case .preview: return "Поставить макет"
        }
    }

    /// Почему главная кнопка недоступна. Русский ключ; nil — доступна.
    private var primaryReason: String? {
        if model.mode == .preview && !previewSizesValid { return "Размеры: длина и ширина 0,05–30 м, высота 0,02–10 м." }
        if !model.ready { return "Кнопка включится, когда крестик в центре станет жёлтым." }
        return nil
    }

    private var stepStrip: some View {
        HStack(spacing: 4) {
            stepChip(1, title: "Наведите", step: .aim)
            stepArrow
            stepChip(2, title: model.mode == .preview ? "Поставьте" : "Нажмите", step: .tap)
            stepArrow
            stepChip(3, title: "Готово", step: .done)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(String(format: "Шаг %lld из %lld".tr, stage.rawValue + 1, 3)))
    }

    private var stepArrow: some View {
        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(Theme.faint)
    }

    private func stepChip(_ number: Int, title: String, step: Stage) -> some View {
        let current = stage == step
        let passed = stage.rawValue > step.rawValue
        return HStack(spacing: 5) {
            ZStack {
                Circle().fill(current || passed ? Theme.fill : Theme.panelRaised)
                if passed {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.onAccent)
                } else {
                    Text(verbatim: String(number)).maketFont(13, .bold, relativeTo: .footnote)
                        .foregroundStyle(current ? Theme.onAccent : Theme.muted)
                }
            }
            .frame(width: 20, height: 20)
            Text(title.tr).font(.footnote.weight(current ? .bold : .semibold))
                .foregroundStyle(current ? Theme.ink : Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(MaketPlate().fill(current ? Theme.accentTint : Color.clear))
    }

    /// «Что дальше» после результата: 2 шага под режим.
    private var nextSteps: [MaketNextStep] {
        switch model.mode {
        case .distance:
            return [
                MaketNextStep(symbol: "function", title: "В калькулятор",
                              detail: "Плита, фундамент, кладка, забор — длина подставится сама.") { showLengthTransfer = true },
                MaketNextStep(symbol: "ruler", title: "Новый замер",
                              detail: "Уберём точки — отметьте следующую длину.") { model.reset() }
            ]
        case .area:
            return [
                MaketNextStep(symbol: "square.split.bottomrightquarter", title: "Сохранить как план",
                              detail: "Комната появится в «Обмере»: дальше 3D, дизайн и смета.") { savePlan() },
                MaketNextStep(symbol: "function", title: "В калькулятор",
                              detail: "Плитка, стяжка, краска, штукатурка — площадь подставится сама.") { showTransfer = true }
            ]
        case .preview:
            return [
                MaketNextStep(symbol: "camera.viewfinder", title: "Сохранить снимок",
                              detail: "Кадр с макетом — отправить заказчику или сохранить в «Фото».") { takeSnapshot() },
                MaketNextStep(symbol: "arrow.counterclockwise", title: "Поставить заново",
                              detail: "Уберём макет — наведите на другое место.") {
                    model.restart()
                    previewPlaced = false
                }
            ]
        }
    }

    private func takeSnapshot() {
        model.snapshot { image in snapshot = image.map { SnapshotShare(image: $0) } }
    }

    private func place() {
        let placeable = model.ready && (model.mode != .preview || previewSizesValid)
        model.addPoint()
        if model.mode == .preview && placeable { previewPlaced = true }
    }

    var controls: some View {
        VStack(spacing: 12) {
            stepStrip
            Text(instruction.tr)
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            if model.mode == .preview {
                // Что поставить — все варианты на виду, без скрытого списка.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ARPreviewKind.allCases) { kind in
                            GlassChip(kind.rawValue, icon: kind.icon, selected: model.previewKind == kind) {
                                guard model.previewKind != kind else { return }
                                model.previewKind = kind
                                // Прежний макет убираем вместе с «Что дальше» — новый ставится главной кнопкой.
                                if previewPlaced { model.reset() }
                                previewPlaced = false
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
                HStack { dimension("Длина, м", $model.lengthText); dimension("Ширина, м", $model.widthText); dimension("Высота, м", $model.heightText) }
                Menu { ForEach(ARBlueprintPreset.allCases) { preset in Button(preset.title.tr) { model.apply(preset) } } } label: {
                    Label("Типовые размеры", systemImage: "square.grid.2x2").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 14).frame(minHeight: 44).background(Theme.accentTint, in: MaketPlate())
                        .contentShape(MaketPlate())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(readout)
                    .maketFont(34, .heavy, relativeTo: .largeTitle).tracking(-0.8).monospacedDigit().foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                    .animation(.spring(response: 0.35, dampingFraction: 0.8), value: readout)
            }
            // Длина готова — новая отмечается через «Новый замер» в «Что дальше»; углы площади можно добавлять и после.
            if !(model.mode == .distance && measured) {
                PrimaryButton(title: primaryTitle, icon: model.mode == .preview ? model.previewKind.icon : "plus") { place() }
                    .maketDisabled(primaryReason, dims: false)
            }
            if measured {
                MaketNextSteps(nextSteps, prominent: model.mode != .area)
            }
            HStack(spacing: 8) {
                if model.mode == .distance, model.points.isEmpty {
                    // Отменять нечего — на этом месте вторая дорога к «Уровню».
                    GlassChip("Проверить уровнем", icon: "level.fill") { AppNavigator.shared.open(.bubbleLevel) }
                } else if model.mode != .preview {
                    GlassChip(model.mode == .area ? "Отменить угол" : "Отменить точку", icon: "arrow.uturn.backward") { model.undo() }
                        .disabled(model.points.isEmpty).opacity(model.points.isEmpty ? 0.65 : 1)
                }
                GlassChip("Начать заново", icon: "arrow.counterclockwise") {
                    model.restart()
                    previewPlaced = false
                }
                Spacer(minLength: 0)
            }
            if !measured {
                Text("Приблизительный замер. Не используйте для разбивки осей и контроля несущих конструкций.").font(.footnote).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(18)
        .glassCard(radius: 28)
        .padding(.horizontal, 12).padding(.bottom, 8)
        .readableWidth(600)
    }

    func dimension(_ label: String, _ binding: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.tr).font(.captionSmall).foregroundStyle(Theme.muted)
            TextField("м", text: binding).keyboardType(.decimalPad).font(.body.monospacedDigit()).foregroundStyle(Theme.ink)
                .padding(10).fieldSurface(12)
        }
    }
    func savePlan() {
        guard let plan = FloorPlanBuilder.fromContour(model.points, name: String(format: "Помещение %lld".tr, store.floorPlans.count + 1)) else { return }
        MaketMeasureLog.set(.camera, for: plan.id)
        store.savePlan(plan)
        store.track("contour_plan_saved")
        Haptics.success()
        dismiss()
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(500)); store.planToOpen = plan.id }
    }
    func transfer(_ kind: CalculationKind, key: String, value: Double) {
        let transfer = ARTransfer(kind: kind, key: key, value: value)
        store.track("ar_transfer_\(kind.rawValue)")
        dismiss()
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(500)); store.arTransfer = transfer }
    }
}
