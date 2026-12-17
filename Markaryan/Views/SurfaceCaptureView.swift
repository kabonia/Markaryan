import SwiftUI
import ARKit
import RealityKit
import AVFoundation
import Combine

// MARK: - «Измерить камерой»: обмер кривой или плоской поверхности в AR, в стиле AR‑рулетки (ARMeasureView):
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
        // С лидаром прицел попадает и в кривую поверхность (сетка), без него — в найденные и оценённые плоскости.
        if lidar { config.sceneReconstruction = .mesh }
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        readinessTimer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let hit = self.centerHit() != nil
                if self.ready != hit { self.ready = hit }
            }
        }
        status = step?.prompt ?? status
    }
    func stop() { readinessTimer?.cancel(); readinessTimer = nil; arView?.session.pause() }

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
        guard let hit = centerHit() else { status = "Сначала найдите поверхность: прицел должен стать зелёным."; return }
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
                outcome = .success(.meshArea(area)); status = "Готово: площадь по 3D‑скану"
            } else {
                outcome = .failure(SurfaceCaptureError(message: "Сетки внутри контура почти нет. Обведите поверхность камерой со всех сторон и отметьте контур снова."))
                status = "Сетка не найдена — обведите поверхность камерой"
            }
            return
        }
        do { outcome = .success(.shape(try SurfaceCapture.solve(kind, marks))); status = "Готово: размеры подобраны" }
        catch { outcome = .failure(error); status = "Не получилось — отмените точку или начните заново" }
    }

    // Метки точек — маленькие шарики, как в AR‑рулетке.
    private func placeMarker(_ p: P3) {
        guard let arView else { return }
        let anchor = AnchorEntity(world: SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)))
        anchor.addChild(ModelEntity(mesh: .generateSphere(radius: 0.012), materials: [SimpleMaterial(color: UIColor(Theme.mint), isMetallic: false)]))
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
        case .limited(.insufficientFeatures): normal = false; message = "Мало ориентиров. Выберите освещённую фактурную поверхность"
        default: normal = false; message = "Осматривайте поверхность: AR уточняет положение"
        }
        Task { @MainActor in
            self.trackingNormal = normal
            if let message { self.status = message; self.ready = false } else if let step = self.step { self.status = self.progressText(step) }
        }
    }
    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in self.ready = false; self.trackingNormal = false; self.status = "AR приостановлен. После возврата начните заново." }
    }
    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor in self.reset(); if let view = self.arView { self.start(view) } }
    }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.status = String(format: "Камера недоступна: %@. Нажмите «Сбросить».".tr, message); self.ready = false; self.trackingNormal = false }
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
    let onDone: (SurfaceCaptureOutcome) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: SurfaceCaptureModel
    private var cameraOn: Bool { model.supported && model.permission }

    init(kind: SurfaceShapeKind, onDone: @escaping (SurfaceCaptureOutcome) -> Void) {
        self.onDone = onDone
        _model = StateObject(wrappedValue: SurfaceCaptureModel(kind: kind))
    }

    var body: some View {
        ZStack {
            if cameraOn {
                // Фон не задаём: ARView во весь экран сам тёмный до первого кадра (правило тем «День»/«Вечер» — без .black).
                SurfaceCaptureCamera(model: model).ignoresSafeArea().hidesAssistantOrb()
                reticle
            } else {
                MeshBackground()
            }
            VStack(spacing: 12) {
                topBar
                if cameraOn {
                    if model.lidar {
                        MaketModeSwitch(modeChoices, selection: $model.mode, tone: .overlay)
                            .padding(.horizontal, 16)
                            .onChange(of: model.mode) { _, _ in model.reset() }
                    }
                    ScanCoachPill(text: model.status, icon: model.ready ? "scope" : "iphone.gen3.radiowaves.left.and.right", warning: false)
                        .padding(.horizontal, 20)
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
        .onDisappear { model.stop() }
    }

    /// Два режима обмера с пояснением выбранного; когда точки уже отмечены — предупреждаем, что смена начнёт заново.
    private var modeChoices: [MaketChoice<SurfaceCaptureModel.Mode>] {
        let started = !model.allPoints.isEmpty
        let points = MaketChoice(id: SurfaceCaptureModel.Mode.points, symbol: "scope", title: "По точкам",
                                 detail: started
                                    ? "Отметьте края и точки по дуге — подберём форму и размеры. Смена режима начнёт обмер заново."
                                    : "Отметьте края и точки по дуге — подберём форму и размеры. Для арки, купола, навеса.")
        let mesh = MaketChoice(id: SurfaceCaptureModel.Mode.mesh, symbol: "cube", title: "По 3D‑скану",
                               detail: started
                                  ? "Обойдите поверхность и обведите её точками — посчитаем настоящую площадь. Смена режима начнёт обмер заново."
                                  : "Обойдите поверхность и обведите её точками — посчитаем настоящую площадь, даже неровной.")
        return [points, mesh]
    }

    /// Прицел как в AR‑рулетке: светлый (Theme.onAccent), мятный — когда поверхность найдена.
    private var reticle: some View {
        ZStack {
            Circle().strokeBorder(model.ready ? Theme.mint : Theme.onAccent.opacity(0.8), lineWidth: 2).frame(width: 46, height: 46)
                .scaleEffect(model.ready ? 1 : 0.85)
            Image(systemName: "plus").font(.system(size: 22, weight: .semibold)).foregroundStyle(model.ready ? Theme.mint : Theme.onAccent)
        }
        .shadow(color: Theme.darkGlass, radius: 3)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: model.ready)
        .accessibilityHidden(true)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if cameraOn {
                Text(model.kind.title.tr).font(.headline).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .glassSurface(in: Capsule(), tone: .dark)
            } else {
                KickerLabel("Измерить камерой", icon: "viewfinder")
            }
            Spacer()
            if cameraOn { TorchButton() }
            CircleGlassButton("xmark", label: "Закрыть", tone: cameraOn ? .dark : .light) { dismiss() }
        }
        .padding(.horizontal, 20)
    }

    private var intro: some View {
        VStack(spacing: 20) {
            GradientIconTile("viewfinder", palette: .blue, size: 92)
            Text(model.supported ? "Измерим форму\nкамерой." : "AR недоступен на этом устройстве")
                .font(.screenTitle).tracking(-1.1).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            Text(model.supported ? "Приложение подскажет, куда навести: края, несколько точек по дуге, верх. Дугу, купол или шатёр оно подберёт само." : "Введите размеры вручную — расчёт по форме работает и без камеры.")
                .foregroundStyle(Theme.muted).multilineTextAlignment(.center)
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

    private var stepsProgress: some View {
        HStack(spacing: 6) {
            ForEach(Array(model.steps.enumerated()), id: \.offset) { index, _ in
                Capsule().fill(index < model.stepIndex ? Theme.mint : (index == model.stepIndex ? Theme.accent : Theme.muted.opacity(0.3)))
                    .frame(height: 5)
            }
        }
        .accessibilityLabel(Text(String(format: "Шаг %d из %d".tr, min(model.stepIndex + 1, model.steps.count), model.steps.count)))
    }

    var controls: some View {
        VStack(spacing: 14) {
            if model.steps.count > 1 {
                Text(String(format: "Шаг %d из %d".tr, min(model.stepIndex + 1, model.steps.count), model.steps.count))
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, -8)
            }
            stepsProgress
            switch model.outcome {
            case .success(let outcome):
                outcomeView(outcome)
            case .failure(let error):
                Label(error.localizedDescription.tr, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Theme.danger)
                    .multilineTextAlignment(.leading)
            case nil:
                HStack(spacing: 10) {
                    PrimaryButton(title: "Добавить точку", icon: "plus") { model.addPoint() }
                        .disabled(!model.ready || model.finished)
                    if let step = model.step, model.count >= step.minPoints, step.maxPoints > step.minPoints {
                        GlassChip("Дальше", icon: "arrow.right") { model.next() }
                    }
                }
                if !model.ready && !model.finished {
                    Text("Ведите телефон медленно — кнопка включится, когда камера найдёт поверхность.")
                        .font(.caption2).foregroundStyle(Theme.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                GlassChip("Отменить точку", icon: "arrow.uturn.backward") { model.undo() }
                    .disabled(model.allPoints.isEmpty).opacity(model.allPoints.isEmpty ? 0.5 : 1)
                GlassChip("Сбросить", icon: "arrow.counterclockwise") { model.reset() }
                Spacer(minLength: 0)
            }
            Text("Приблизительный замер. Перед закупкой перепроверьте пролёт и высоту рулеткой.").font(.caption2).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
        }
        .padding(18)
        .glassCard(radius: 28)
        .padding(.horizontal, 12).padding(.bottom, 8)
        .readableWidth(600)
    }

    @ViewBuilder private func outcomeView(_ outcome: SurfaceCaptureOutcome) -> some View {
        switch outcome {
        case .meshArea(let area):
            Text("≈ " + Units.area(area, digits: 2)).font(.system(size: 34, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
            Text("Площадь настоящей поверхности внутри обведённого контура.").font(.caption).foregroundStyle(Theme.muted)
        case .shape(let result):
            if let measure = try? SurfaceGeometry.measure(result.kind, result.values, points: result.points.map { ($0.x, $0.y) }) {
                Text("≈ " + Units.area(measure.area, digits: 2)).font(.system(size: 34, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            Text(summary(result)).font(.subheadline).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            if let warning = result.warning {
                Label(warning.tr, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.danger)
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
