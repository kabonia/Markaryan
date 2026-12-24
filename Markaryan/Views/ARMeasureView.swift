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
/// Площадь чего: пол — углами по кругу, стена — два нижних угла и верх.
enum ARSurface: Hashable { case floor, wall }

/// С чем открыли рулетку: длина, площадь или новая комната («Скан комнаты» на обычном iPhone, «Обвести пол камерой»).
enum RulerStart: Equatable {
    case length, area, room

    /// Ставит навигатор перед открытием, экран забирает один раз.
    @MainActor static var next: RulerStart = .length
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
    @Published var surface: ARSurface = .floor
    /// Что мешает прямо сейчас: камера ещё не готова или точка не подошла. nil — экран говорит, что делать дальше. Русский ключ.
    @Published var problem: String? = "Медленно наведите камеру на освещённую поверхность"
    /// Камера остановилась с ошибкой: внизу — «Заново», а не кнопки точек.
    @Published private(set) var failed = false
    /// Макет поставлен на площадке.
    @Published private(set) var placed = false
    @Published var points: [SIMD3<Float>] = []
    @Published var ready = false
    @Published var permission = false
    @Published var denied = false
    @Published var lengthText = "3"
    @Published var widthText = "2"
    @Published var heightText = "0,2"
    var arView: ARView?
    private var readinessTimer: AnyCancellable?
    private var anchors: [AnchorEntity] = []
    private var previewAnchor: AnchorEntity?
    private var trackingNormal = false
    private var floorY: Float?
    /// Отказ («точки слишком близко») виден несколько секунд, потом снова — что делать.
    private var refusal: Task<Void, Never>?
    var supported: Bool { ARWorldTrackingConfiguration.isSupported }
    var distance: Double {
        guard points.count == 2 else { return 0 }
        return MeasurementGeometry.distance(points[0], points[1])
    }
    var area: Double { surface == .wall ? (wall?.area ?? 0) : MeasurementGeometry.floorArea(points) }
    var perimeter: Double { points.indices.reduce(0) { $0 + MeasurementGeometry.distance(points[$1], points[($1 + 1) % points.count]) } }
    var wall: WallCapture.Size? { WallCapture.size(points) }
    /// Результат уже есть: длина по двум точкам, пол — по трём углам, стена — два угла и верх, макет поставлен.
    var measured: Bool {
        switch mode {
        case .distance: return points.count == 2
        case .area: return surface == .wall ? wall != nil : points.count >= 3 && area > 0
        case .preview: return placed
        }
    }
    /// Opens the camera immediately if access was granted earlier (no extra tap on every launch).
    func checkExistingAccess() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: permission = true; denied = false
        case .denied, .restricted: denied = true
        default: denied = false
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
        failed = false
        view.session.run(Self.config, options: [.resetTracking, .removeExistingAnchors])
        watchCentre()
    }
    private static var config: ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        return config
    }
    /// Вернулись с проверки комнаты: камера снова идёт, углы на своих местах.
    func resume() {
        guard readinessTimer == nil, !failed, let arView else { return }
        arView.session.run(Self.config)
        watchCentre()
    }
    private func watchCentre() {
        readinessTimer?.cancel()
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
    func apply(_ preset: ARBlueprintPreset) { previewKind = preset.kind; let values = preset.dimensions; lengthText = values.0; widthText = values.1; heightText = values.2 }
    func snapshot(_ completion: @escaping (UIImage?) -> Void) { arView?.snapshot(saveToHDR: false) { image in Task { @MainActor in completion(image) } } }
    /// Точка под крестиком. Крестик стоит в центре картинки, и луч идёт из того же центра.
    func centerHit() -> SIMD3<Float>? {
        guard trackingNormal, let view = arView else { return nil }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if mode == .area {
            // Верх стены — луч до плоскости стены: на гладкой стене под потолком камера сама точек не находит.
            if surface == .wall, points.count == 2, let normal = WallCapture.normal(points[0], points[1]) {
                guard let ray = view.ray(through: center) else { return nil }
                return WallCapture.hit(from: ray.origin, along: ray.direction, plane: points[0], normal: normal)
            }
            // Пол уже найден по первому углу — остальные углы на нём же, даже если камера ещё не «дорисовала» пол до стены.
            if let y = floorY {
                guard let ray = view.ray(through: center) else { return nil }
                return WallCapture.hit(from: ray.origin, along: ray.direction, plane: SIMD3(0, y, 0), normal: SIMD3(0, 1, 0))
            }
        }
        let alignment: ARRaycastQuery.TargetAlignment = mode == .distance ? .any : .horizontal
        let found = view.raycast(from: center, allowing: .existingPlaneGeometry, alignment: alignment).first
            // Длина на гладкой стене: найденной плоскости ещё нет — берём ту, что камера прикидывает.
            ?? (mode == .distance ? view.raycast(from: center, allowing: .estimatedPlane, alignment: .any).first : nil)
        guard let position = found?.worldTransform.columns.3 else { return nil }
        return SIMD3(position.x, position.y, position.z)
    }
    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let normal: Bool
        let message: String?
        switch camera.trackingState {
        case .normal: normal = true; message = nil
        case .limited(.excessiveMotion): normal = false; message = "Двигайте iPhone медленнее"
        case .limited(.insufficientFeatures): normal = false; message = "Мало ориентиров: включите свет или наведите на что‑нибудь с рисунком"
        case .limited(.relocalizing): normal = false; message = "Наведите камеру туда, где уже отмечали, — продолжим с того же места"
        default: normal = false; message = "Осмотритесь камерой вокруг — она ищет пол и стены"
        }
        Task { @MainActor in self.trackingNormal = normal; self.problem = message; if !normal { self.ready = false } }
    }
    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in self.ready = false; self.trackingNormal = false }
    }
    /// Позвонили или свернули приложение: точки остаются, камера ищет прежнее место.
    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.problem = String(format: "Камера недоступна: %@. Нажмите «Заново».".tr, message)
            self.ready = false; self.trackingNormal = false; self.failed = true
        }
    }
    func reset() {
        anchors.forEach { $0.removeFromParent() }; anchors.removeAll(); previewAnchor?.removeFromParent(); previewAnchor = nil; points.removeAll(); floorY = nil; placed = false
    }
    func undo() {
        guard !points.isEmpty else { return }
        points.removeLast()
        if points.isEmpty { floorY = nil }
        if trackingNormal { problem = nil }
        redraw()
    }
    /// Почему не вышло — текстом и толчком, на несколько секунд.
    func refuse(_ text: String) {
        problem = text
        Haptics.warning()
        refusal?.cancel()
        refusal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, self?.problem == text { self?.problem = nil }
        }
    }
    func addPoint() {
        guard var hit = centerHit() else { refuse("Сначала найдите поверхность: крестик должен стать жёлтым"); return }
        if mode == .preview { placePreview(at: hit); return }
        if mode == .distance && points.count == 2 { reset() }
        let limit = mode == .area && surface == .wall ? 3 : 24
        guard points.count < limit else { refuse("До 24 углов в одной комнате"); return }
        if mode == .area, !(surface == .wall && points.count == 2) {
            if floorY == nil { floorY = hit.y }
            hit.y = floorY ?? hit.y
        }
        if points.contains(where: { simd_distance($0, hit) < 0.02 }) { refuse("Здесь точка уже есть — наведите на следующий угол"); return }
        if mode == .area, surface == .floor, wouldIntersect(hit) { refuse("Стены пересекаются. Обходите углы по порядку, вдоль стен"); return }
        if mode == .area, surface == .wall, points.count == 2, WallCapture.size(points + [hit]) == nil { refuse("Верх стены выше: ведите крестик к потолку"); return }
        problem = nil
        points.append(hit); redraw()
        Haptics.tap()
    }
    /// Последняя линия к новому углу пересекает уже отмеченные стены. Замыкающую линию не считаем: следующие углы её уберут.
    func wouldIntersect(_ point: SIMD3<Float>) -> Bool {
        guard points.count >= 3 else { return false }
        return MeasurementGeometry.crosses(points, to: point)
    }
    func redraw() {
        anchors.forEach { $0.removeFromParent() }; anchors.removeAll()
        guard let view = arView else { return }
        let material = SimpleMaterial(color: Brand.markFill, isMetallic: false)
        for (index, point) in points.enumerated() {
            let anchor = AnchorEntity(world: point)
            anchor.addChild(ModelEntity(mesh: .generateSphere(radius: 0.014), materials: [material]))
            view.scene.addAnchor(anchor); anchors.append(anchor)
            if index > 0, !(surface == .wall && mode == .area && index == 2) { line(points[index-1], point) }
        }
        guard mode == .area, points.count == 3 || surface == .floor, points.count > 2, let last = points.last else { return }
        if surface == .floor { line(last, points[0]); return }
        // Стена — рамкой: два нижних угла и та же пара наверху.
        let rise = SIMD3<Float>(0, last.y - points[0].y, 0)
        line(points[0], points[0] + rise); line(points[1], points[1] + rise); line(points[0] + rise, points[1] + rise)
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
            refuse("Размеры: длина и ширина 0,05–30 м, высота 0,02–10 м"); return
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
            finishPreview(anchor)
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

        finishPreview(anchor)
    }

    private func finishPreview(_ anchor: AnchorEntity) {
        arView?.scene.addAnchor(anchor)
        previewAnchor = anchor
        placed = true
        Haptics.success()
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
/// «Рулетка»: длина, площадь пола и стены, макет постройки в натуральную величину — и обмер комнаты по углам пола.
/// Внизу во время съёмки только узкая полоса: крестик и угол комнаты под ним видны всегда. Что делать с результатом — после «Готово».
struct ARMeasureView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @StateObject private var model = ARMeasureModel()
    /// Открыли, чтобы снять комнату: только углы пола, а «Готово» ведёт к проверке комнаты.
    @State private var forRoom = false
    @State private var started = false
    /// Какую комнату снимаем заново; nil — новая.
    @State private var retaking: UUID?
    /// «?» — памятка (экран без навигационной панели: кнопка «?» модификатора тут не видна).
    @State private var showHelp = false
    @State private var result: RulerResult?
    /// Комната по углам: проверка перед сохранением — поверх камеры, «Назад» возвращает к углам.
    @State private var draft: FloorPlan?
    /// Комната сохранена, рулетка закрывается: камеру больше не включаем.
    @State private var leaving = false
    @State private var showSizes = false
    @State private var confirmClose = false
    /// Другой режим при отмеченных точках: сначала спросить.
    @State private var confirmReset = false
    /// Снимок AR для «Отправить»: лист открывается по самому снимку — не пустым, если снимок ещё не дошёл до экрана.
    @State private var snapshot: SnapshotShare?
    private struct SnapshotShare: Identifiable { let id = UUID(); let image: UIImage }
    /// Для снимков экрана: полоса и крестик поверх ровного фона — в симуляторе камеры нет.
    private let shot: [SIMD3<Float>]?
    private var cameraOn: Bool { shot != nil || (model.supported && model.permission) }

    init(shot: [SIMD3<Float>]? = nil) { self.shot = shot }

    /// Название — то же слово, что на плитке, с которой пришли.
    private var title: String {
        guard forRoom else { return model.mode == .area ? "Площадь" : "Рулетка" }
        return RoomScanView.lidarAvailable ? "Обвести пол камерой" : "Скан комнаты"
    }

    var body: some View {
        ZStack {
            if cameraOn {
                Color.black.ignoresSafeArea()
                if shot == nil {
                    ARCameraView(model: model).ignoresSafeArea().hidesAssistantOrb()
                } else {
                    Theme.rgb(0x8C8A84).ignoresSafeArea().hidesAssistantOrb()
                }
                CameraReticle(ready: model.ready)
                hud
            } else {
                introPage
            }
        }
        .onAppear { begin(); model.resume() }
        // Доступ к камере включили в «Настройках», а приложение осталось открытым.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in if !model.permission { model.checkExistingAccess() } }
        .onDisappear { model.stop(); RoomRetaking.shared.stop() }
        // Углы набраны: ссылка и голос их не закроют.
        .holdsScreen(!model.points.isEmpty || draft != nil)
        .helperScreen(title)
        // Шапка своя, одной строкой: системная полоса ставила над ней вторую «?».
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showHelp) { FeatureIntroSheet(intro: .ar) }
        .sheet(isPresented: $showSizes) { sizesSheet }
        .sheet(item: $result) { item in
            RulerResultSheet(result: item, saveRoom: saveRoom, transfer: transfer, snapshot: takeSnapshot, again: startAgain)
        }
        .sheet(item: $snapshot) { shot in ActivityShareSheet(items: [BrandGraphics.watermarked(shot.image)]) }
        .fullScreenCover(item: $draft, onDismiss: { if !leaving { model.resume() } }) { plan in
            RoomFinishView(plan: plan, retaking: retaking, back: { draft = nil }) { saved in open(saved) }
        }
        .confirmationDialog("Закрыть? Отмеченные точки не сохранятся.", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Закрыть", role: .destructive) { dismiss() }
            Button("Остаться", role: .cancel) {}
        }
        .confirmationDialog("Начать заново? Отмеченные точки сотрутся.", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Начать заново", role: .destructive) { model.reset() }
            Button("Остаться", role: .cancel) {}
        }
    }

    private func begin() {
        guard !started else { return }
        started = true
        let start = RulerStart.next
        RulerStart.next = .length
        forRoom = start == .room
        retaking = forRoom ? RoomRetaking.shared.take() : nil
        if start != .length { model.mode = .area }
        if let shot {
            model.points = shot
            model.ready = true
            return
        }
        model.checkExistingAccess()
    }

    private func close() {
        if model.points.isEmpty { dismiss() } else { confirmClose = true }
    }

    // MARK: Поверх камеры

    private var hud: some View {
        VStack(spacing: 10) {
            topBar
            // Смена режима стирает точки — пока они есть, переключателя нет.
            if !forRoom, model.points.isEmpty, !model.placed { modePicker }
            ScanCoachPill(text: model.problem ?? instruction, icon: model.problem != nil ? "exclamationmark" : (model.ready ? "scope" : "viewfinder"))
                .padding(.horizontal, 12)
            Spacer(minLength: 0)
            strip
        }
        .padding(.top, 8)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.mode)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.points.count)
    }

    /// Одна строка: крестик, название, фонарик, «?» и «Начать заново». Не помещаются все (узкий экран, крупный шрифт) — «?»
    /// уступает место: памятка нужна до первых углов.
    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            topRow(help: true)
            topRow(help: !canRestart)
        }
        .padding(.horizontal, 12)
    }

    /// Углов уже два и больше: «Начать заново» — с вопросом.
    private var canRestart: Bool { model.mode == .area && model.points.count >= 2 }

    private func topRow(help: Bool) -> some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { close() }
            Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene)
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 14).frame(minHeight: 48)
                .glassSurface(in: MaketPlate(), tone: .dark)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            TorchButton()
            if help { CircleGlassButton("questionmark", label: "Как пользоваться", tone: .dark) { showHelp = true } }
            if canRestart { CircleGlassButton("arrow.counterclockwise", label: "Начать заново", tone: .dark) { confirmReset = true } }
        }
    }

    private var modePicker: some View {
        VStack(spacing: 6) {
            MaketSegments(selection: $model.mode, items: [(.distance, "Длина", nil), (.area, "Площадь", nil), (.preview, "Макет", nil)], fill: true)
            if model.mode == .area {
                MaketSegments(selection: $model.surface, items: [(.floor, "Пол", nil), (.wall, "Стена", nil)], fill: true)
            }
        }
        .padding(.horizontal, 12)
        .readableWidth(600)
    }

    /// Что сделать сейчас. Русский ключ.
    private var instruction: String {
        guard model.ready else { return "Наведите крестик на пол или стену и медленно ведите iPhone — он станет жёлтым" }
        let count = model.points.count
        switch (model.mode, model.surface) {
        case (.distance, _):
            return count == 0 ? "Наведите крестик на начало и отметьте точку" : (count == 1 ? "Теперь — на конец" : "Длина готова")
        case (.area, .floor):
            if count == 0 { return "Наведите крестик в угол пола и отметьте его" }
            return count < 3 ? "Следующий угол — по кругу, вдоль стены" : "Отметьте все углы по кругу, потом — «Готово»"
        case (.area, .wall):
            if count == 3 { return "Площадь посчитана — нажмите «Готово»" }
            return count == 0 ? "Наведите крестик в нижний левый угол стены" : (count == 1 ? "Теперь — в нижний правый угол" : "Теперь — на верх стены, под потолок")
        case (.preview, _):
            return model.placed ? "Макет на месте: обойдите его вокруг" : "Наведите крестик туда, где он будет стоять"
        }
    }

    // MARK: Узкая полоса внизу

    private var strip: some View {
        CameraStrip {
            if model.failed {
                PrimaryButton(title: "Заново", icon: "arrow.counterclockwise") { model.restart() }
            } else if model.mode == .preview { previewControls } else {
                if !readout.isEmpty { readoutLine }
                measureControls
            }
        }
    }

    private var readout: String {
        switch model.mode {
        case .distance: return model.points.count == 2 ? "≈ " + Units.length(model.distance) : ""
        case .area:
            if let wall = model.wall, model.surface == .wall { return "≈ " + Units.area(wall.area) }
            if model.surface == .wall { return model.points.count >= 2 ? "≈ " + Units.length(MeasurementGeometry.distance(model.points[0], model.points[1])) : "" }
            return model.points.count >= 3 ? "≈ " + Units.area(model.area) : ""
        case .preview: return ""
        }
    }

    private var readoutLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(readout).maketFont(28, .semibold, relativeTo: .title, digits: true).tracking(-0.6).foregroundStyle(Theme.onScene)
                .contentTransition(.numericText())
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: readout)
            Spacer(minLength: 0)
            if model.mode == .area, model.surface == .floor {
                Text(String(format: "Углов: %d".tr, model.points.count)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene.opacity(0.8))
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    private var measureControls: some View {
        HStack(spacing: 8) {
            if model.points.isEmpty, model.mode == .distance {
                // Отменять нечего — на этом месте дорога к «Уровню».
                CameraStripButton(symbol: "level.fill", title: "Уровень") { AppNavigator.shared.open(.bubbleLevel) }
            } else {
                CameraStripButton(symbol: "arrow.uturn.backward", title: "Отменить", enabled: !model.points.isEmpty) { model.undo() }
                    .accessibilityLabel(Text((model.mode == .area && model.surface == .floor ? "Отменить угол" : "Отменить точку").tr))
            }
            if model.measured, model.mode == .distance || model.surface == .wall {
                PrimaryButton(title: "Готово", icon: "checkmark") { finish() }
                CameraStripButton(symbol: "arrow.counterclockwise", title: "Ещё замер") { model.reset() }
            } else {
                // Рядом ещё две кнопки: на узком экране слово важнее значка.
                Button { mark() } label: {
                    MaketButtonFace(title: pointTitle, icon: model.mode == .area && model.surface == .floor ? nil : "plus")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(!model.ready)
                if model.mode == .area, model.surface == .floor {
                    CameraStripButton(symbol: "checkmark", title: "Готово", enabled: model.measured) { finish() }
                }
            }
        }
    }

    private var pointTitle: String { model.mode == .area ? (model.surface == .wall && model.points.count == 2 ? "Отметить верх" : "Отметить угол") : "Отметить точку" }

    private func mark() {
        model.addPoint()
        // У стены третья точка — последняя: результат показываем сразу.
        if model.mode == .area, model.surface == .wall, model.measured { finish() }
    }

    private func finish() {
        switch model.mode {
        case .distance: result = RulerResult(kind: .length(model.distance))
        case .area:
            if model.surface == .wall {
                if let wall = model.wall { result = RulerResult(kind: .wall(wall)) }
            } else if MeasurementGeometry.selfIntersects(model.points) {
                model.refuse("Последняя стена пересекает другие. Отметьте недостающий угол или отмените лишний")
            } else if forRoom {
                saveRoom()
            } else {
                result = RulerResult(kind: .floor(area: model.area, perimeter: model.perimeter))
            }
        case .preview: break
        }
    }

    // MARK: Макет постройки

    private var previewSizes: String { model.lengthText + " × " + model.widthText + " × " + model.heightText + " " + "м".tr }

    @ViewBuilder private var previewControls: some View {
        if model.placed {
            HStack(spacing: 8) {
                CameraStripButton(symbol: "arrow.uturn.backward", title: "Убрать") { model.reset() }
                PrimaryButton(title: "Снимок с размерами", icon: "camera") { takeSnapshot() }
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ARPreviewKind.allCases) { kind in
                        GlassChip(kind.rawValue, icon: kind.icon, selected: model.previewKind == kind) { choose(kind) }
                    }
                }
            }
            HStack(spacing: 8) {
                CameraStripButton(symbol: "ruler", title: "Размеры") { showSizes = true }
                PrimaryButton(title: "Поставить макет", icon: model.previewKind.icon) { model.addPoint() }.disabled(!model.ready)
            }
            Text(verbatim: previewSizes).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.onScene.opacity(0.85))
        }
    }

    /// Другой предмет — сразу с его обычными размерами: плита 0,25 м высотой не должна стать дверью 0,25 м.
    private func choose(_ kind: ARPreviewKind) {
        guard model.previewKind != kind else { return }
        if let preset = ARBlueprintPreset.allCases.first(where: { $0.kind == kind }) { model.apply(preset) } else { model.previewKind = kind }
    }

    private var sizesSheet: some View {
        NavigationStack {
            MaketForm {
                Section {
                    dimension(model.previewKind == .window || model.previewKind == .door ? "Ширина, м" : "Длина, м", $model.lengthText)
                    dimension(model.previewKind == .window || model.previewKind == .door ? "Толщина, м" : "Ширина, м", $model.widthText)
                    dimension("Высота, м", $model.heightText)
                } header: { Text(model.previewKind.rawValue.tr) } footer: {
                    Text(previewSizesValid ? "Макет показывает место и размер, это не чертёж." : "Длина и ширина — от 0,05 до 30 м, высота — от 0,02 до 10 м.")
                }
                Section("Типовые размеры") {
                    ForEach(ARBlueprintPreset.allCases) { preset in
                        Button { model.apply(preset); showSizes = false } label: {
                            Label(preset.title.tr, systemImage: preset.kind.icon).foregroundStyle(Theme.ink).frame(minHeight: 44)
                        }
                    }
                }
            }
            .navigationTitle("Размеры макета")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { showSizes = false }.disabled(!previewSizesValid) } }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(!previewSizesValid)
    }

    /// Те же пределы, что у размещения макета.
    private var previewSizesValid: Bool {
        guard let length = CalculationEngine.parse(model.lengthText), let width = CalculationEngine.parse(model.widthText),
              let height = CalculationEngine.parse(model.heightText) else { return false }
        return (0.05...30).contains(length) && (0.05...30).contains(width) && (0.02...10).contains(height)
    }

    private func dimension(_ label: String, _ binding: Binding<String>) -> some View {
        HStack {
            Text(label.tr)
            Spacer()
            TextField("0", text: binding).keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.body.monospacedDigit()).frame(maxWidth: 110)
        }
        .frame(minHeight: 44)
    }

    // MARK: Без камеры

    private var introPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: title)
                if model.supported {
                    MaketEmptyState(clip: "ruler", title: "Нужна камера", text: "Наводите крестик и отмечайте точки — длина и площадь посчитаются сами. Видео не записывается.",
                                    button: model.denied ? "Открыть настройки" : "Включить камеру", icon: "camera") {
                        if model.denied { MaketCamera.openSettings(from: forRoom ? (RoomScanView.lidarAvailable ? .outlineFloor : .scanRoom) : (model.mode == .area ? .area : .ruler)) } else { model.requestAccess() }
                    }
                    MaketLink("Как пользоваться") { showHelp = true }
                } else {
                    MaketEmptyState(clip: "ruler", title: "Рулетка здесь не работает", text: "На этом устройстве камера не меряет расстояния. Впишите размеры с обычной рулетки.",
                                    button: "По размерам", icon: "ruler") { leave(to: .roomBySize) }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
    }

    private func leave(to place: AppPlace) {
        dismiss()
        AppNavigator.shared.go(place)
    }

    // MARK: Что с результатом

    /// Комната по углам пола: дальше — её название, потолок, окна и двери.
    private func saveRoom() {
        result = nil
        guard draft == nil, let plan = FloorPlanBuilder.fromContour(model.points, name: "") else { return }
        Task { @MainActor in
            // Лист результата должен закрыться раньше, чем откроется проверка.
            if !forRoom { try? await Task.sleep(for: .milliseconds(450)) }
            // Пока проверяют комнату, камера не нужна; «Назад» её вернёт, углы останутся.
            model.stop()
            draft = plan.measured(.camera, ceilingGuessed: true)
        }
        store.track("contour_done")
    }

    private func open(_ room: UUID) {
        store.track("contour_plan_saved")
        leaving = true
        model.reset()
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            // Проверка закрыта вместе с рулеткой: экран больше ничего не держит.
            draft = nil
            store.planToOpen = room
        }
    }

    private func startAgain() {
        result = nil
        model.reset()
    }

    private func takeSnapshot() {
        let caption = model.mode == .preview ? model.previewKind.rawValue.tr + " · " + previewSizes : readoutCaption
        result = nil
        model.snapshot { image in
            guard let image else { return }
            // После закрытия листа результата, иначе лист отправки не откроется.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                snapshot = SnapshotShare(image: RulerSnapshot.captioned(image, caption))
            }
        }
    }

    private var readoutCaption: String {
        if model.mode == .area, model.surface == .wall, let wall = model.wall {
            return "≈ " + Units.length(wall.length) + " × " + Units.length(wall.height) + " · " + Units.area(wall.area)
        }
        return readout
    }

    private func transfer(_ transfer: ARTransfer) {
        store.track("ar_transfer_\(transfer.kind.rawValue)")
        result = nil
        model.reset()
        dismiss()
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(500)); store.arTransfer = transfer }
    }
}

// MARK: - Результат

struct RulerResult: Identifiable {
    enum Kind { case length(Double), floor(area: Double, perimeter: Double), wall(WallCapture.Size) }
    let id = UUID()
    let kind: Kind
}

/// «Готово»: что намерили и что с этим сделать. Лист, а не карточка поверх камеры: пока меряют, он ничего не закрывает.
struct RulerResultSheet: View {
    let result: RulerResult
    let saveRoom: () -> Void
    let transfer: (ARTransfer) -> Void
    let snapshot: () -> Void
    let again: () -> Void

    private struct Opening: Identifiable { let id = UUID(); var door: Bool; var width: String; var height: String }
    @State private var openings: [Opening] = []
    @Environment(\.dismiss) private var dismiss

    private var openingsArea: Double {
        openings.reduce(0) { $0 + (CalculationEngine.parse($1.width) ?? 0) * (CalculationEngine.parse($1.height) ?? 0) }
    }

    private var area: Double {
        switch result.kind {
        case .length: return 0
        case .floor(let area, _): return area
        case .wall(var wall): wall.openings = openingsArea; return wall.area
        }
    }

    private var title: String {
        switch result.kind {
        case .length: return "Длина"
        case .floor: return "Площадь пола"
        case .wall: return "Площадь стены"
        }
    }

    private var value: String {
        if case .length(let length) = result.kind { return Units.length(length) }
        return Units.area(area, digits: 2)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: title)
                Text("≈ " + value).maketFont(40, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1).foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                if case .wall(let wall) = result.kind { wallCard(wall) }
                Text("Камера ошибается на несколько сантиметров. Перед закупкой проверьте рулеткой.").captionStyle()
                    .fixedSize(horizontal: false, vertical: true)
                if case .floor = result.kind { PrimaryButton(title: "Сохранить как комнату", icon: "square.split.bottomrightquarter") { saveRoom() } }
                SectionHeader("Посчитать")
                MaketActionGroup { ForEach(Array(targets.enumerated()), id: \.offset) { index, target in row(target, last: index == targets.count - 1) } }
                MaketActionGroup {
                    MaketActionRow(symbol: "camera", title: "Снимок с размером", detail: "отправить мастеру или сохранить в «Фото»", separator: true) { snapshot() }
                    MaketActionRow(symbol: "arrow.counterclockwise", title: "Измерить ещё", detail: "точки уберём, камера останется", chevron: false) { again() }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
    }

    private struct Target { let title: String; let symbol: String; let transfer: ARTransfer }

    /// Куда подставится число: длина — длиной, пол и стена — площадью (окна и двери уже вычтены).
    private var targets: [Target] {
        switch result.kind {
        case .length(let length):
            func long(_ title: String, _ symbol: String, _ kind: CalculationKind, _ key: String = "length") -> Target {
                Target(title: title, symbol: symbol, transfer: ARTransfer(kind: kind, key: key, value: length))
            }
            return [long("Забор — длина", "square.split.1x2", .fence), long("Плита — длина", "square.3.layers.3d", .slab),
                    long("Плита — ширина", "square.3.layers.3d", .slab, "width"),
                    long("Ленточный фундамент — длина лент", "square.dashed", .strip), long("Кладка — длина стен", "square.split.2x2", .masonry)]
        case .floor(let area, let perimeter):
            func floor(_ kind: CalculationKind, _ symbol: String, _ extra: [String: Double] = [:]) -> Target {
                Target(title: kind.title, symbol: symbol, transfer: ARTransfer(kind: kind, key: "area", value: area, extra: extra))
            }
            return [floor(.tiles, "square.grid.2x2"), floor(.laminate, "rectangle.split.3x1", ["perimeter": perimeter]),
                    floor(.screed, "square.stack.3d.down.right"), floor(.selfLeveling, "drop"), floor(.insulation, "square.3.layers.3d")]
        case .wall(let wall):
            func side(_ kind: CalculationKind, _ symbol: String) -> Target {
                // Окна и двери уже вычтены: у калькулятора, где есть такое поле, — ноль, а не число из примера.
                let extra: [String: Double] = kind.fields.contains { $0.id == "openings" } ? ["openings": 0] : [:]
                return Target(title: kind.title, symbol: symbol, transfer: ARTransfer(kind: kind, key: "area", value: area, extra: extra))
            }
            let gaps = openings.reduce(0) { $0 + (CalculationEngine.parse($1.width) ?? 0) }
            let paper = ARTransfer(kind: .wallpaper, key: "perimeter", value: wall.length, extra: ["height": wall.height, "openings": gaps])
            return [side(.paint, "paintbrush"), Target(title: CalculationKind.wallpaper.title, symbol: "doc.plaintext", transfer: paper),
                    side(.tiles, "square.grid.2x2"), side(.plaster, "square.stack.3d.down.right"), side(.drywall, "rectangle.split.3x1")]
        }
    }

    private func row(_ target: Target, last: Bool) -> some View {
        MaketActionRow(symbol: target.symbol, title: target.title, separator: !last) { transfer(target.transfer) }
    }

    private func wallCard(_ wall: WallCapture.Size) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(format: "Длина %@ · высота %@".tr, Units.length(wall.length), Units.length(wall.height)))
                .font(.headline).foregroundStyle(Theme.ink)
            ForEach($openings) { $opening in
                HStack(spacing: 8) {
                    Text((opening.door ? "Дверь" : "Окно").tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    field($opening.width, label: "Ширина, м")
                    Text(verbatim: "×").foregroundStyle(Theme.muted)
                    field($opening.height, label: "Высота, м")
                    CircleGlassButton("xmark", label: "Убрать", size: 44) { openings.removeAll { $0.id == opening.id } }
                }
            }
            HStack(spacing: 8) {
                GlassChip("Вычесть окно", icon: "minus") { openings.append(Opening(door: false, width: "1,5", height: "1,5")) }
                GlassChip("Вычесть дверь", icon: "minus") { openings.append(Opening(door: true, width: "0,9", height: "2,05")) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func field(_ text: Binding<String>, label: String) -> some View {
        TextField("0", text: text).keyboardType(.decimalPad).multilineTextAlignment(.center).font(.headline.monospacedDigit())
            .frame(width: 64).frame(minHeight: 44).fieldSurface(12)
            .accessibilityLabel(Text(label.tr))
    }
}

/// Снимок с камеры, внизу — графитовая плашка с размером.
enum RulerSnapshot {
    @MainActor static func captioned(_ image: UIImage, _ text: String) -> UIImage {
        guard !text.isEmpty else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let side = min(image.size.width, image.size.height)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            image.draw(at: .zero)
            let font = UIFont.systemFont(ofSize: side * 0.055, weight: .heavy)
            let words = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.white])
            let size = words.size(), pad = side * 0.035
            let plate = CGRect(x: (image.size.width - size.width) / 2 - pad, y: image.size.height * 0.8, width: size.width + pad * 2, height: size.height + pad)
            UIColor(Theme.photoTag).setFill()
            UIBezierPath(roundedRect: plate, cornerRadius: pad * 0.6).fill()
            words.draw(at: CGPoint(x: plate.minX + pad, y: plate.minY + pad / 2))
        }
    }
}
