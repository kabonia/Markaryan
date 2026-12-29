import ARKit
import SceneKit
import SwiftUI

// MARK: - «На месте»: готовый ремонт поверх голых стен, в настоящем размере
// Стоите в бетоне, отмечаете два угла одной стены у пола — дом встаёт на неё, и по нему ходят ногами. Шторка показывает, где
// бетон, а где будущий дом. Лидар не нужен. Правила — Core/WalkGaze.swift (`HomeFit`).

/// Камера, отмеченные углы и модель дома в комнате.
@MainActor final class WalkBareModel: NSObject, ObservableObject, ARSessionDelegate {
    enum Step: Equatable {
        /// Ищем пол, ждём левый угол, ждём правый, дом стоит.
        case floor, left, right, ready
    }

    @Published private(set) var step = Step.floor
    @Published private(set) var problem: String?
    @Published private(set) var failed = false
    /// После звонка камера не узнаёт комнату: дом стоял бы не на своей стене.
    @Published private(set) var lost = false
    /// Какой раз пробуем стену: у похожих по длине стен дом можно переставить.
    @Published private(set) var choices = 0
    /// Доля экрана под бетоном слева.
    @Published var split = 0.35 { didSet { placeCurtain() } }

    let view = ARSCNView(frame: .zero)
    private let stage: WalkthroughStage
    private let room: Int
    private let home: SCNNode
    private let holder = SCNNode()
    private let curtain = SCNNode(geometry: SCNPlane(width: 1, height: 1))
    private let marks = SCNNode()
    private var corners: [SIMD3<Float>] = []
    private var order: [HomeFit.Wall] = []
    private var chosen = 0
    private var watch: Timer?

    init(stage: WalkthroughStage, room: Int) {
        self.stage = stage
        self.room = room
        home = stage.home()
        super.init()
        view.scene = SCNScene()
        view.automaticallyUpdatesLighting = false
        view.antialiasingMode = .multisampling4X
        stage.flat {
            view.scene.lightingEnvironment.contents = stage.scene.lightingEnvironment.contents
            view.scene.lightingEnvironment.intensity = stage.scene.lightingEnvironment.intensity
        }
        holder.addChildNode(home)
        holder.isHidden = true
        view.scene.rootNode.addChildNode(holder)
        view.scene.rootNode.addChildNode(marks)
        // Невидимая заслонка у самой камеры: закрывает дом, но не картинку камеры, — это и есть шторка.
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.colorBufferWriteMask = []
        material.isDoubleSided = true
        material.readsFromDepthBuffer = false
        curtain.geometry?.materials = [material]
        curtain.renderingOrder = -1000
        curtain.isHidden = true
        view.session.delegate = self
    }

    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) { Task { @MainActor in self.failed = true } }

    /// Камера меряет от нового места: углы — заново.
    func restart() {
        failed = false
        lost = false
        again()
        step = .floor
        start()
    }

    func start() {
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        // Люди остаются перед домом, а не проходят сквозь его стены.
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) { config.frameSemantics.insert(.personSegmentationWithDepth) }
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        ScreenAwake.hold("bare")
        if curtain.parent == nil { view.pointOfView?.addChildNode(curtain) }
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }

    func stop() {
        watch?.invalidate()
        watch = nil
        // Дошли ногами до кухни — а прогулка ждёт в гостиной: свет возвращаем ей.
        stage.activate(room: room)
        view.session.pause()
        ScreenAwake.release("bare")
    }

    private func tick() {
        if curtain.parent == nil { view.pointOfView?.addChildNode(curtain) }
        placeCurtain()
        var away = false
        if case .limited(.relocalizing)? = view.session.currentFrame?.camera.trackingState { away = true }
        if lost != away {
            lost = away
            holder.isHidden = away || step != .ready
        }
        guard !lost, !failed else { return }
        if step == .floor, spot() != nil { step = .left; Haptics.selection() }
        guard step == .ready, let eye = view.pointOfView?.simdWorldPosition else { return }
        // Перешли в другую комнату — свет горит в ней.
        let local = home.simdConvertPosition(eye, from: nil)
        stage.light(home, room: stage.map.room(at: PlanPoint(x: Double(local.x), y: Double(local.z))))
    }

    /// Точка пола под крестиком в середине экрана.
    private func spot() -> SIMD3<Float>? {
        let middle = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        for target in [ARRaycastQuery.Target.existingPlaneGeometry, .existingPlaneInfinite, .estimatedPlane] {
            guard let query = view.raycastQuery(from: middle, allowing: target, alignment: .horizontal), let hit = view.session.raycast(query).first else { continue }
            let p = hit.worldTransform.columns.3
            return SIMD3<Float>(p.x, p.y, p.z)
        }
        return nil
    }

    func mark() {
        guard let point = spot() else { problem = "Пол не виден. Наведите крестик на угол у самого пола."; Haptics.warning(); return }
        problem = nil
        corners.append(point)
        let dot = SCNNode(geometry: SCNSphere(radius: 0.03))
        dot.geometry?.firstMaterial?.lightingModel = .constant
        dot.geometry?.firstMaterial?.diffuse.contents = UIColor(Theme.fill)
        dot.simdPosition = point
        marks.addChildNode(dot)
        Haptics.tap()
        if corners.count == 1 { step = .right; return }
        let length = Double(simd_distance(SIMD2(corners[0].x, corners[0].z), SIMD2(corners[1].x, corners[1].z)))
        order = HomeFit.order(HomeFit.walls(of: stage.map.rooms[room].plan), measured: length)
        guard !order.isEmpty else {
            problem = String(format: "Между углами %@, а такой стены в комнате нет. Отметьте два угла одной стены.".tr, Units.length(length))
            Haptics.warning()
            again(keepProblem: true)
            return
        }
        chosen = 0
        choices = order.count
        put()
        Haptics.success()
    }

    private func put() {
        let a = corners[0], b = corners[1]
        let fit = HomeFit.place(order[chosen], a: (Double(a.x), Double(a.z)), b: (Double(b.x), Double(b.z)))
        home.position = SCNVector3(Float(fit.x), (a.y + b.y) / 2, Float(fit.z))
        home.eulerAngles.y = Float(fit.turn)
        holder.isHidden = false
        marks.isHidden = true
        curtain.isHidden = false
        step = .ready
        stage.light(home, room: room)
        placeCurtain()
    }

    /// Стены одной длины: дом встал не той стороной — следующая похожая.
    func nextWall() {
        guard order.count > 1 else { return }
        chosen = (chosen + 1) % order.count
        Haptics.selection()
        put()
    }

    func again(keepProblem: Bool = false) {
        if !keepProblem { problem = nil }
        corners = []
        order = []
        choices = 0
        marks.childNodes.forEach { $0.removeFromParentNode() }
        marks.isHidden = false
        holder.isHidden = true
        curtain.isHidden = true
        step = .left
    }

    /// Заслонка — слева до `split` ширины экрана.
    private func placeCurtain() {
        guard let lens = view.pointOfView?.camera else { return }
        let far: Float = 0.05, m = lens.projectionTransform
        guard m.m11 > 0, m.m22 > 0 else { return }
        let half = far / m.m11, tall = far / m.m22 * 2.4, wide = 2 * half * Float(split)
        curtain.simdScale = SIMD3<Float>(max(0.0001, wide), tall, 1)
        curtain.simdPosition = SIMD3<Float>(-half + wide / 2, 0, -far)
    }

    func snapshot() -> UIImage { view.snapshot() }
}

private struct WalkBareCamera: UIViewRepresentable {
    let model: WalkBareModel
    func makeUIView(context: Context) -> ARSCNView { model.view }
    func updateUIView(_ view: ARSCNView, context: Context) {}
}

/// Экран «На месте»: камера, одна подсказка и одна кнопка; дом встал — шторка «Бетон — Дом».
struct WalkBareView: View {
    @StateObject private var model: WalkBareModel
    let title: String
    let roomName: String
    @Environment(\.dismiss) private var dismiss
    @State private var allowed: Bool?
    @State private var share: SharedFile?

    init(stage: WalkthroughStage, room: Int, title: String) {
        _model = StateObject(wrappedValue: WalkBareModel(stage: stage, room: room))
        self.title = title
        roomName = stage.map.rooms.indices.contains(room) ? stage.map.rooms[room].name.tr : title
    }

    var body: some View {
        ZStack {
            Theme.scene.ignoresSafeArea()
            if !ARWorldTrackingConfiguration.isSupported {
                message("Здесь это не работает", "Этот iPhone не умеет ставить 3D в комнату. Прогулка по 3D работает как обычно.", button: "Закрыть") { dismiss() }
            } else if allowed == false {
                message("Нужна камера", "Через неё дом встанет на ваши стены. Разрешите камеру в настройках телефона.", button: "Открыть настройки") {
                    MaketCamera.openSettings(from: .walk)
                }
            } else if allowed == true {
                WalkBareCamera(model: model).ignoresSafeArea()
                if model.step != .ready, model.step != .floor { CameraReticle(ready: true) }
                if model.step == .ready { divider }
                controls
            }
        }
        .statusBarHidden()
        .hidesAssistantOrb()
        .helperScreen("На месте: дом поверх стен")
        .task {
            allowed = await AVCaptureDevice.requestAccess(for: .video)
            if allowed == true, ARWorldTrackingConfiguration.isSupported { model.start() }
        }
        .onDisappear { model.stop() }
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
    }

    private var hint: String {
        if model.failed { return "Камера остановилась." }
        if model.lost { return "Наведите камеру туда, где уже были." }
        if let problem = model.problem { return problem }
        return switch model.step {
        case .floor: "Медленно поведите телефоном вдоль пола"
        case .left: "Наведите крестик на левый угол стены, у самого пола"
        case .right: "Теперь на правый угол той же стены"
        case .ready: "Идите по дому ногами. Смотрите под ноги: настоящих проводов и ступеней не видно."
        }
    }

    private var divider: some View {
        GeometryReader { geo in
            Rectangle().fill(Theme.onScene).frame(width: 3)
                .overlay {
                    Image(systemName: "arrow.left.and.right").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.onAccent)
                        .frame(width: 48, height: 48).background(Theme.fill, in: Circle())
                }
                .overlay(alignment: .top) {
                    HStack(spacing: 14) { tag("Сейчас"); tag("Дом") }.fixedSize().padding(.top, 120)
                }
                .frame(width: 60).contentShape(Rectangle())
                .position(x: geo.size.width * model.split, y: geo.size.height / 2)
                .gesture(DragGesture(coordinateSpace: .named("bare")).onChanged { value in model.split = min(0.97, max(0.03, value.location.x / max(1, geo.size.width))) })
                .accessibilityElement()
                .accessibilityLabel(Text("Шторка: сейчас и дом"))
                .accessibilityAdjustableAction { direction in model.split = min(0.97, max(0.03, model.split + (direction == .increment ? 0.15 : -0.15))) }
        }
        .coordinateSpace(name: "bare")
        .ignoresSafeArea()
    }

    private func tag(_ text: String) -> some View {
        Text(text.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.photoTag, in: Capsule())
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: roomName).font(.headline).foregroundStyle(Theme.onScene)
                    Text(hint.tr).font(.body.weight(.medium)).foregroundStyle(Theme.onScene).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
            }
            Spacer()
            if model.failed || model.lost {
                MaketButton(title: "Перезапустить камеру", icon: "arrow.clockwise", primary: false, fill: true) { model.restart() }
            } else if model.step == .ready {
                HStack(spacing: 10) {
                    if model.choices > 1 { small("Другая стена", "arrow.triangle.2.circlepath") { model.nextWall() } }
                    small("Заново", "arrow.counterclockwise") { withAnimation { model.again() } }
                    small("Снять", "camera.fill") { shoot() }
                }
            } else {
                PrimaryButton(title: model.step == .right ? "Отметить правый угол" : "Отметить левый угол", icon: "mappin.and.ellipse") { model.mark() }
                    .disabled(model.step == .floor)
            }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 14)
    }

    private func small(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(title.tr, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 50).background(Theme.darkGlass, in: Capsule())
        }
        .buttonStyle(.pressScale)
    }

    private func message(_ title: String, _ text: String, button: String, _ action: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            Text(title.tr).font(.title2.weight(.semibold)).foregroundStyle(Theme.onScene)
            Text(text.tr).font(.body).foregroundStyle(Theme.onScene).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: button, icon: "arrow.right") { action() }
            Button("Закрыть") { dismiss() }.font(.headline).foregroundStyle(Theme.onScene).frame(minHeight: 44)
        }
        .padding(24)
    }

    private func shoot() {
        guard let data = model.snapshot().jpegData(compressionQuality: 0.92) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Дом на месте".tr + ".jpg")
        guard (try? data.write(to: url)) != nil else { return }
        Haptics.success()
        share = SharedFile(url: url)
    }
}
