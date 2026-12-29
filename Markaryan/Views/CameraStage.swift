import SwiftUI
import ARKit
import RealityKit
import AVFoundation

// MARK: - Живая камера с пониманием места: одна основа для «Уровня камерой», лупы, меток на стенах, плана поверх комнаты и кучи
// Камера сама держит положение телефона, находит пол и стены; экран рисует поверх в своих координатах (`ScreenView`). Здесь —
// запуск, доступ, прерывания, что мешает прямо сейчас, снимок. Что делать с кадром, решает экран — в `onTick`.

@MainActor final class CameraStage: NSObject, ObservableObject, ARSessionDelegate {
    enum State: Equatable {
        case starting
        case live
        /// Доступа к камере нет — дорога в «Настройки».
        case denied
        /// Этот iPhone (или симулятор) так не умеет.
        case unsupported
        case failed(String)
    }

    @Published private(set) var state = State.starting
    /// Что мешает прямо сейчас (русский ключ); nil — камера видит хорошо.
    @Published private(set) var problem: String? = "Осмотритесь камерой вокруг — она ищет пол и стены"
    /// Прежнее место не находится дольше восьми секунд — пора предложить «Начать заново».
    @Published private(set) var isLost = false

    /// Кадр для счёта: не каждый, а раз в `pace` секунд, и только когда камера понимает, где она.
    var onTick: ((ARFrame) -> Void)?
    /// Экран уже поставил что‑то в комнате: после звонка камера ищет прежнее место. Нечего терять — начинает заново.
    var remembers: () -> Bool = { false }
    /// Отсчёт начат заново: поставленное в комнате больше не на своих местах.
    var onFresh: (() -> Void)?

    private(set) weak var view: ARView?
    private let pace: TimeInterval
    private let mesh: Bool
    private var timer: Timer?
    private var search: Task<Void, Never>?

    static var isSupported: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return ARWorldTrackingConfiguration.isSupported
        #endif
    }
    static var hasMesh: Bool { isSupported && ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) }

    /// `mesh` — нужна живая сетка поверхности (iPhone Pro).
    init(pace: TimeInterval = 0.2, mesh: Bool = false) {
        self.pace = pace
        self.mesh = mesh
    }

    // MARK: Запуск

    func attach(_ view: ARView) {
        self.view = view
        view.session.delegate = self
        view.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableHDR]
        begin()
    }

    /// Спросить камеру, если ещё не спрашивали, и включить.
    func begin() {
        guard Self.isSupported else { state = .unsupported; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: run(fresh: true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in if granted { self.run(fresh: true) } else { self.state = .denied } }
            }
        default: state = .denied
        }
    }

    /// Вернулись из «Настроек» с доступом.
    func recheck() {
        guard state == .denied, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        state = .starting
    }

    private func run(fresh: Bool) {
        guard let view else { return }
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal, .vertical]
        if mesh, Self.hasMesh { configuration.sceneReconstruction = .mesh }
        view.session.run(configuration, options: fresh ? [.resetTracking, .removeExistingAnchors] : [])
        state = .live
        UIApplication.shared.isIdleTimerDisabled = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: pace, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func restart() {
        onFresh?()
        // После сбоя картинки камеры на экране нет: он создаст её сам, и камера включится вместе с ней.
        if state == .live { run(fresh: true) } else { state = .starting }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        seek(false)
        // Замыкания держат экран, а экран — камеру: без этого закрытый экран остался бы в памяти.
        (onTick, onFresh, remembers) = (nil, nil, { false })
        view?.session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func tick() {
        guard state == .live, problem == nil, let frame = view?.session.currentFrame else { return }
        onTick?(frame)
    }

    // MARK: Кадр

    private var orientation: UIInterfaceOrientation { view?.window?.windowScene?.interfaceOrientation ?? .portrait }

    /// Как сейчас точки комнаты ложатся на экран; nil — кадра ещё нет.
    var screen: ScreenView? {
        guard state == .live, let view, view.bounds.width > 1, let camera = view.session.currentFrame?.camera else { return nil }
        let size = view.bounds.size
        let all = camera.projectionMatrix(for: orientation, viewportSize: size, zNear: 0.05, zFar: 60) * camera.viewMatrix(for: orientation)
        return ScreenView(matrix: Self.numbers(all), size: size)
    }

    /// Луч через точку экрана: откуда и куда.
    func ray(_ point: CGPoint) -> (eye: SIMD3<Double>, ray: SIMD3<Double>)? {
        guard let hit = view?.ray(through: point) else { return nil }
        return (Self.wide(hit.origin), Self.wide(hit.direction))
    }

    var middle: CGPoint { view.map { CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) } ?? .zero }

    /// Ровный снимок того, что видит камера, — без рисунка поверх. Подробный кадр, если телефон его отдаёт.
    func photo() async -> UIImage? {
        guard let session = view?.session else { return nil }
        let turn = CameraOrientation.image(orientation)
        let frame: ARFrame?
        if let sharp = try? await session.captureHighResolutionFrame() { frame = sharp } else { frame = session.currentFrame }
        guard let buffer = frame?.capturedImage else { return nil }
        let boxed = HouseBuildBox(value: buffer)
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let picture = CIImage(cvPixelBuffer: boxed.value)
            guard let flat = CIContext().createCGImage(picture, from: picture.extent) else { return nil }
            let turned = UIImage(cgImage: flat, scale: 1, orientation: turn)
            // Поворот — в самих точках: разметка поверх фото не должна знать, как держали телефон.
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: turned.size, format: format).image { _ in turned.draw(at: .zero) }
        }.value
    }

    /// То, что на экране: камера без кнопок.
    func snapshot() async -> UIImage? {
        guard let view else { return nil }
        return await withCheckedContinuation { done in view.snapshot(saveToHDR: false) { image in done.resume(returning: image) } }
    }

    nonisolated static func numbers(_ m: simd_float4x4) -> [Double] {
        [m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [Double($0.x), Double($0.y), Double($0.z), Double($0.w)] }
    }
    nonisolated static func wide(_ p: SIMD3<Float>) -> SIMD3<Double> { SIMD3(Double(p.x), Double(p.y), Double(p.z)) }
    nonisolated static func wide(_ p: SIMD4<Float>) -> SIMD3<Double> { SIMD3(Double(p.x), Double(p.y), Double(p.z)) }

    // MARK: Что мешает

    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let message: String?, seeks: Bool
        if case .limited(.relocalizing) = camera.trackingState { seeks = true } else { seeks = false }
        switch camera.trackingState {
        case .normal: message = nil
        case .limited(.excessiveMotion): message = "Двигайте iPhone медленнее"
        case .limited(.insufficientFeatures): message = "Мало ориентиров: включите свет или наведите на что‑нибудь с рисунком"
        case .limited(.relocalizing): message = "Наведите камеру туда, где уже отмечали, — продолжим с того же места"
        default: message = "Осмотритесь камерой вокруг — она ищет пол и стены"
        }
        Task { @MainActor in
            if self.problem != message { self.problem = message }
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
        Task { @MainActor in self.problem = "Осмотритесь камерой вокруг — она ищет пол и стены" }
    }
    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor in if self.state == .live, !self.remembers() { self.restart() } }
    }
    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool {
        Thread.isMainThread ? MainActor.assumeIsolated { remembers() } : true
    }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.state = .failed(message) }
    }
}

/// Картинка камеры на весь экран.
struct CameraStageView: UIViewRepresentable {
    let stage: CameraStage

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        stage.attach(view)
        return view
    }
    func updateUIView(_ view: ARView, context: Context) {}
    static func dismantleUIView(_ view: ARView, coordinator: ()) { view.session.pause() }
}

/// Экран поверх камеры: шапка с крестиком и фонариком, картинка, низ. Доступа нет или телефон не умеет — понятные слова и выход.
struct CameraStageScreen<Over: View, Bottom: View>: View {
    @ObservedObject var stage: CameraStage
    /// Русский ключ.
    let title: String
    /// Что делать сейчас: русский ключ; то, что мешает камере, важнее и встаёт вместо него.
    let hint: String?
    var icon = "viewfinder"
    /// Куда вернуться из «Настроек», если камеру включали там.
    let place: AppPlace
    let close: () -> Void
    @ViewBuilder let over: () -> Over
    @ViewBuilder let bottom: () -> Bottom

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch stage.state {
            case .denied: denied
            case .unsupported: sorry("Этот iPhone так не умеет", "Нужна камера, которая понимает место: iPhone с iOS 17.")
            case .failed(let why): failed(why)
            case .starting, .live:
                CameraStageView(stage: stage).ignoresSafeArea().hidesAssistantOrb()
                over().ignoresSafeArea()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { top }
        .safeAreaInset(edge: .bottom, spacing: 0) { if isLive { bottom().padding(.horizontal, 12).padding(.bottom, 8).readableWidth(560) } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in stage.recheck() }
        .onDisappear { stage.stop() }
        .statusBarHidden()
    }

    private var isLive: Bool { stage.state == .live || stage.state == .starting }

    private var top: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                CircleGlassButton("xmark", label: "Закрыть", tone: .dark, action: close)
                Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 14).frame(minHeight: 44).glassSurface(in: MaketPlate(), tone: .dark)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if isLive { TorchButton() }
            }
            if isLive, let words = stage.problem ?? hint {
                ScanCoachPill(text: words, icon: stage.problem == nil ? icon : "exclamationmark").frame(maxWidth: .infinity)
            }
            if isLive, stage.isLost {
                MaketButton(title: "Начать заново", icon: "arrow.counterclockwise", primary: false) { stage.restart() }.environment(\.colorScheme, .dark)
            }
        }
        .padding(.horizontal, 12).padding(.top, 8)
    }

    private var denied: some View {
        VStack(spacing: 14) {
            sorry("Камера выключена", "Включите её для приложения в «Настройках» iPhone и вернитесь сюда.")
            MaketButton(title: "Открыть настройки", icon: "gear") { MaketCamera.openSettings(from: place) }.environment(\.colorScheme, .dark)
        }
    }

    private func failed(_ why: String) -> some View {
        VStack(spacing: 14) {
            sorry("Камера остановилась", why)
            MaketButton(title: "Заново", icon: "arrow.clockwise") { stage.restart() }.environment(\.colorScheme, .dark)
        }
    }

    private func sorry(_ title: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Text(title.tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.onScene)
            Text(text.tr).font(.body).foregroundStyle(Theme.onScene.opacity(0.8))
        }
        .multilineTextAlignment(.center).padding(.horizontal, 30)
    }
}

/// Рисунок поверх камеры: перерисовывается вместе с кадром, а не с состоянием экрана.
struct CameraCanvas: View {
    let stage: CameraStage
    let draw: (GraphicsContext, ScreenView) -> Void

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { context, _ in
                // Время кадра держит холст живым: сам по себе он не знает, что камера сдвинулась.
                _ = timeline.date
                if let screen = stage.screen { draw(context, screen) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension Theme {
    /// «Сошлось» и «ровно» поверх камеры: ярче зелёного со страниц, иначе на тёмной стене его не видно.
    static let sceneGood = Color(uiColor: UIColor(red: 0.29, green: 0.80, blue: 0.45, alpha: 1))
}

extension GraphicsContext {
    /// Подпись поверх камеры: тёмная плашка и светлый текст (или своя заливка).
    func plate(_ words: String, at point: CGPoint, fill: Color = Theme.photoTag, ink: Color = Theme.onScene, size: CGFloat = 15) {
        let text = resolve(Text(verbatim: words).font(.system(size: size, weight: .semibold)).foregroundColor(ink))
        let box = text.measure(in: CGSize(width: 260, height: 80))
        let rect = CGRect(x: point.x - box.width / 2 - 10, y: point.y - box.height / 2 - 6, width: box.width + 20, height: box.height + 12)
        self.fill(Path(roundedRect: rect, cornerRadius: 10, style: .continuous), with: .color(fill))
        draw(text, at: point)
    }
}
