import SwiftUI
import ARKit
import RealityKit
import AVFoundation
import Combine

// MARK: - «Измерить камерой»: обмер кривой или плоской поверхности камерой, в стиле «Рулетки» (ARMeasureView):
// тот же прицел, подсказка‑капсула, стеклянная панель, «Добавить точку», «Отменить точку», «Сбросить».
// Шаги и подбор формы — Core/SurfaceCapture.swift; сетка лидара — только через SurfaceMeshAdapter.

/// Что вернул обмер камерой.
enum SurfaceCaptureOutcome: Equatable {
    /// Размеры формы (в метрах) — подставляются в лист «По форме».
    case shape(CaptureResult)
    /// Площадь реальной поверхности по сетке лидара, м².
    case meshArea(Double)
}

@MainActor final class SurfaceCaptureModel: NSObject, ObservableObject, ARSessionDelegate {
    enum Mode: String, CaseIterable, Identifiable {
        case points = "По точкам", mesh = "По сетке лидара"
        var id: String { rawValue }
    }

    let kind: SurfaceShapeKind
    @Published var mode: Mode = .points
    @Published var stepIndex = 0
    @Published var marks: [CaptureRole: [P3]] = [:]
    @Published var status = "Медленно наведите камеру на поверхность"
    @Published var ready = false
    @Published var permission = false
    @Published var denied = false
    @Published var outcome: Result<SurfaceCaptureOutcome, Error>?
    /// Камера остановилась с ошибкой: внизу — «Заново».
    @Published private(set) var failed = false
    /// Прежнее место не находится дольше восьми секунд — вместо «Отменить» встаёт «Заново».
    @Published private(set) var isLost = false
    private var search: Task<Void, Never>?
    var arView: ARView?
    private var readinessTimer: AnyCancellable?
    private var anchors: [AnchorEntity] = []
    private var trackingNormal = false

    init(kind: SurfaceShapeKind) { self.kind = kind }

    var supported: Bool { ARWorldTrackingConfiguration.isSupported }
    var lidar: Bool { SurfaceMeshAdapter.lidarAvailable }

    /// Шаги текущего режима: по сетке — контур в плане (углы вокруг поверхности), по точкам — шаги формы.
    var steps: [CaptureStep] {
        if mode == .mesh {
            return [CaptureStep(role: .corner, prompt: "Обойдите поверхность камерой, затем отметьте 3–12 точек вокруг неё — по земле или полу", minPoints: 3, maxPoints: 12)]
        }
        return SurfaceCapture.steps(for: kind) ?? []
    }
    var step: CaptureStep? { stepIndex < steps.count ? steps[stepIndex] : nil }
    var finished: Bool { step == nil }
    var count: Int { step.map { marks[$0.role]?.count ?? 0 } ?? 0 }
    var allPoints: [P3] { steps.flatMap { marks[$0.role] ?? [] } }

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
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        // С лидаром прицел попадает и в кривую поверхность (сетка), без него — в найденные и оценённые плоскости.
        if lidar { config.sceneReconstruction = .mesh }
        failed = false
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        readinessTimer?.cancel()
        readinessTimer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let hit = self.centerHit() != nil
                if self.ready != hit { self.ready = hit }
            }
        }
        status = step?.prompt ?? status
    }
    func restart() { reset(); if let arView { start(arView) } }
    func stop() { readinessTimer?.cancel(); readinessTimer = nil; seek(false); arView?.session.pause() }

    func centerHit() -> P3? {
        guard trackingNormal, let view = arView else { return nil }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let result = view.raycast(from: center, allowing: .existingPlaneGeometry, alignment: .any).first
            ?? view.raycast(from: center, allowing: .estimatedPlane, alignment: .any).first
        guard let result else { return nil }
        let p = result.worldTransform.columns.3
        return P3(x: Double(p.x), y: Double(p.y), z: Double(p.z))
    }

    func addPoint() {
        guard let step else { return }
        guard let hit = centerHit() else { status = "Сначала найдите поверхность: прицел должен стать жёлтым."; return }
        if allPoints.contains(where: { ($0 - hit).length < 0.02 }) { status = "Точки слишком близко: выберите другую точку."; return }
        marks[step.role, default: []].append(hit)
        placeMarker(hit)
        Haptics.tap()
        if count >= step.maxPoints { next() } else { status = progressText(step) }
    }

    /// Следующий шаг: можно, когда на этом уже набрано минимум точек.
    func next() {
        guard let step, count >= step.minPoints else { return }
        stepIndex += 1
        if let nextStep = self.step { status = nextStep.prompt } else { finish() }
    }

    func undo() {
        if let step, let last = marks[step.role], !last.isEmpty {
            marks[step.role]?.removeLast()
        } else if stepIndex > 0 {
            stepIndex -= 1
            if let step = self.step { marks[step.role]?.removeLast() }
        } else { return }
        outcome = nil
        redraw()
        status = step.map(progressText) ?? status
    }

    func reset() {
        marks = [:]; stepIndex = 0; outcome = nil; redraw()
        status = step?.prompt ?? status
    }

    private func progressText(_ step: CaptureStep) -> String {
        if count < step.minPoints { return step.prompt }
        return String(format: "Точек: %d. Добавьте ещё или нажмите «Дальше»".tr, count)
    }

    private func finish() {
        if mode == .mesh {
            let outline = marks[.corner] ?? []
            let area = SurfaceMeshAdapter.area(chunks: SurfaceMeshAdapter.chunks(arView?.session.currentFrame), outline: outline)
            if area > 0.05 {
                outcome = .success(.meshArea(area)); status = "Готово: площадь посчитана"
            } else {
                outcome = .failure(SurfaceCaptureError(message: "Сетки внутри контура почти нет. Обведите поверхность камерой со всех сторон и отметьте контур снова."))
                status = "Сетка не найдена — обведите поверхность камерой"
            }
            return
        }
        do { outcome = .success(.shape(try SurfaceCapture.solve(kind, marks))); status = "Готово: размеры подобраны" }
        catch { outcome = .failure(error); status = "Не получилось — отмените точку или начните заново" }
    }

    // Метки точек — маленькие шарики, как в «Рулетке».
    private func placeMarker(_ p: P3) {
        guard let arView else { return }
        let anchor = AnchorEntity(world: SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)))
        anchor.addChild(ModelEntity(mesh: .generateSphere(radius: 0.012), materials: [SimpleMaterial(color: Brand.markFill, isMetallic: false)]))
        arView.scene.addAnchor(anchor)
        anchors.append(anchor)
    }
    private func redraw() {
        anchors.forEach { $0.removeFromParent() }; anchors.removeAll()
        allPoints.forEach(placeMarker)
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
        let seeks: Bool
        if case .limited(.relocalizing) = camera.trackingState { seeks = true } else { seeks = false }
        Task { @MainActor in
            self.trackingNormal = normal
            if let message { self.status = message; self.ready = false } else if let step = self.step { self.status = self.progressText(step) }
            self.seek(seeks)
        }
    }
    private func seek(_ on: Bool) {
        search?.cancel()
        search = nil
        if isLost { isLost = false }
        guard on else { return }
        search = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.isLost = true }
        }
    }
    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in self.ready = false; self.trackingNormal = false }
    }
    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor in if self.allPoints.isEmpty, self.readinessTimer != nil { self.restart() } }
    }
    /// Позвонили или свернули приложение: точки остаются, камера ищет прежнее место — как в «Рулетке».
    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool {
        Thread.isMainThread ? MainActor.assumeIsolated { !allPoints.isEmpty } : true
    }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.status = String(format: "Камера недоступна: %@. Нажмите «Заново».".tr, message)
            self.ready = false; self.trackingNormal = false; self.failed = true
        }
    }
}

struct SurfaceCaptureCamera: UIViewRepresentable {
    let model: SurfaceCaptureModel
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        model.start(view); return view
    }
    func updateUIView(_ uiView: ARView, context: Context) {}
    static func dismantleUIView(_ uiView: ARView, coordinator: ()) { uiView.session.pause() }
}

struct SurfaceCaptureView: View {
    /// Откуда открыли: сюда вернёмся из «Настроек».
    let place: AppPlace
    let onDone: (SurfaceCaptureOutcome) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: SurfaceCaptureModel
    @State private var confirmClose = false
    private var cameraOn: Bool { model.supported && model.permission }

    init(kind: SurfaceShapeKind, place: AppPlace, onDone: @escaping (SurfaceCaptureOutcome) -> Void) {
        self.place = place
        self.onDone = onDone
        _model = StateObject(wrappedValue: SurfaceCaptureModel(kind: kind))
    }

    var body: some View {
        ZStack {
            if cameraOn {
                Color.black.ignoresSafeArea()
                SurfaceCaptureCamera(model: model).ignoresSafeArea().hidesAssistantOrb()
                // Крестик — в центре картинки: оттуда же идёт луч, которым ставится точка.
                CameraReticle(ready: model.ready)
            } else {
                Theme.background.ignoresSafeArea()
            }
            VStack(spacing: 12) {
                topBar
                if cameraOn {
                    // Смена способа стирает точки: пока они есть, переключателя нет.
                    if model.lidar, model.allPoints.isEmpty {
                        MaketSegments(selection: $model.mode, items: [(.points, "По точкам", nil), (.mesh, "Обвести целиком", nil)], fill: true)
                            .padding(.horizontal, 12)
                            .readableWidth(600)
                            .onChange(of: model.mode) { _, _ in model.reset() }
                    }
                    ScanCoachPill(text: model.status, icon: model.ready ? "scope" : "viewfinder", warning: false)
                        .padding(.horizontal, 12)
                    Spacer()
                    controls
                } else {
                    Spacer()
                    intro
                    Spacer()
                }
            }
            .padding(.top, 8)
        }
        .onAppear { model.checkExistingAccess() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in if !model.permission { model.checkExistingAccess() } }
        .onDisappear { model.stop() }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть", tone: cameraOn ? .dark : .light) { if model.allPoints.isEmpty { dismiss() } else { confirmClose = true } }
            Text(model.kind.title.tr).font(.headline).foregroundStyle(cameraOn ? Theme.onScene : Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 14).frame(minHeight: 48)
                .glassSurface(in: MaketPlate(), tone: cameraOn ? .dark : .light)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if cameraOn { TorchButton() }
        }
        .padding(.horizontal, 12)
        .confirmationDialog("Закрыть? Отмеченные точки не сохранятся.", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Закрыть", role: .destructive) { dismiss() }
            Button("Остаться", role: .cancel) {}
        }
    }

    private var intro: some View {
        VStack(spacing: 14) {
            if model.supported {
                MaketEmptyState(clip: "ruler", title: "Измерим форму камерой",
                                text: "Приложение подскажет, куда навести: края, несколько точек по дуге, верх. Дугу, купол или шатёр оно подберёт само.",
                                button: model.denied ? "Открыть настройки" : "Включить камеру", icon: "camera") {
                    guard model.denied else { model.requestAccess(); return }
                    MaketCamera.openSettings(from: place)
                }
                if model.denied { Text("Разрешите камеру в «Настройках» — потом продолжим отсюда же.").captionStyle() }
                Text("Камера ничего не записывает. Перед закупкой проверьте размеры рулеткой.").captionStyle()
            } else {
                MaketEmptyState(clip: "ruler", title: "Камера здесь не меряет", text: "Введите размеры вручную — расчёт по форме работает и без камеры.",
                                button: "Ввести вручную", icon: "pencil") { dismiss() }
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .readableWidth(560)
    }

    private var stepsProgress: some View {
        HStack(spacing: 6) {
            ForEach(Array(model.steps.enumerated()), id: \.offset) { index, _ in
                MaketPlate().fill(index <= model.stepIndex ? Theme.fill : Theme.track)
                    .frame(height: 5)
            }
        }
        .accessibilityLabel(Text(String(format: "Шаг %d из %d".tr, min(model.stepIndex + 1, model.steps.count), model.steps.count)))
    }

    /// Узкая полоса: шаги, «Добавить точку», «Отменить», «Дальше». Итог — здесь же, когда точки набраны и целиться уже не надо.
    private var controls: some View {
        CameraStrip {
            if model.outcome == nil, !model.failed, model.steps.count > 1 { stepsProgress }
            switch model.outcome {
            case nil where model.failed:
                PrimaryButton(title: "Заново", icon: "arrow.counterclockwise") { model.restart() }
            case .success(let outcome):
                outcomeView(outcome)
                redo
            case .failure(let error):
                Text(error.localizedDescription.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                redo
            case nil:
                HStack(spacing: 8) {
                    if model.isLost {
                        CameraStripButton(symbol: "arrow.counterclockwise", title: "Заново") { model.restart() }
                    } else {
                        CameraStripButton(symbol: "arrow.uturn.backward", title: "Отменить", enabled: !model.allPoints.isEmpty) { model.undo() }
                    }
                    PrimaryButton(title: "Добавить точку", icon: "plus") { model.addPoint() }
                        .disabled(!model.ready || model.finished)
                    if let step = model.step, step.maxPoints > step.minPoints {
                        CameraStripButton(symbol: "arrow.right", title: "Дальше", enabled: model.count >= step.minPoints) { model.next() }
                    }
                }
            }
        }
    }

    private var redo: some View {
        HStack(spacing: 8) {
            CameraStripButton(symbol: "arrow.uturn.backward", title: "Отменить") { model.undo() }
            CameraStripButton(symbol: "arrow.counterclockwise", title: "Заново") { model.reset() }
            Spacer(minLength: 0)
            Text("Перед закупкой проверьте рулеткой").font(.footnote.weight(.medium)).foregroundStyle(Theme.onScene.opacity(0.85)).multilineTextAlignment(.trailing)
        }
    }

    @ViewBuilder private func outcomeView(_ outcome: SurfaceCaptureOutcome) -> some View {
        switch outcome {
        case .meshArea(let area):
            Text("≈ " + Units.area(area, digits: 2)).maketFont(34, .semibold, relativeTo: .largeTitle).monospacedDigit().foregroundStyle(Theme.ink)
            Text("Площадь поверхности внутри обведённого контура.").font(.subheadline).foregroundStyle(Theme.muted)
        case .shape(let result):
            if let measure = try? SurfaceGeometry.measure(result.kind, result.values, points: result.points.map { ($0.x, $0.y) }) {
                Text("≈ " + Units.area(measure.area, digits: 2)).maketFont(34, .semibold, relativeTo: .largeTitle).monospacedDigit().foregroundStyle(Theme.ink)
            }
            Text(summary(result)).font(.subheadline).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            if let warning = result.warning {
                Label(warning.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger)
            }
        }
        PrimaryButton(title: useTitle(outcome), icon: "checkmark") { onDone(outcome); dismiss() }
    }

    /// Подпись итоговой кнопки: по 3D‑скану подставляется площадь, по точкам — размеры формы. Русский ключ.
    private func useTitle(_ outcome: SurfaceCaptureOutcome) -> String {
        if case .meshArea = outcome { return "Подставить площадь" }
        return "Подставить размеры"
    }

    /// «Пролёт 4,00 м · подъём 1,00 м · длина 6,00 м».
    private func summary(_ result: CaptureResult) -> String {
        let names: [(String, String)] = [("span", "Пролёт"), ("rise", result.downward ? "прогиб вниз" : "подъём"), ("length", "длина"), ("width", "ширина"), ("diameter", "диаметр")]
        let parts = names.compactMap { id, title in result.values[id].map { "\(title.tr) \(Units.length($0))" } }
        if parts.isEmpty { return String(format: "Контур: %d точек".tr, result.points.count) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - AR-часть адаптера: только в приложении (в тестовой сборке Core нет ARKit и LidarScanModel).
extension SurfaceMeshAdapter {
    /// Есть ли на iPhone лидар со сборкой сетки.
    static var lidarAvailable: Bool { ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) }

    /// Куски сетки текущего кадра ARKit — тем же способом, что в LiDAR‑скане (LidarScanModel.chunk).
    static func chunks(_ frame: ARFrame?) -> [LidarChunk] {
        (frame?.anchors ?? []).compactMap { $0 as? ARMeshAnchor }.map { LidarScanModel.chunk($0) }
    }
}
