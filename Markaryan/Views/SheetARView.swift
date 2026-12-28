import ARKit
import PDFKit
import SceneKit
import SwiftUI

// MARK: - «Лист оживает»: навели телефон на напечатанный план — над ним встала квартира
//
// Камера узнаёт сам лист: образец — та же страница PDF, что напечатана. Модель стоит точно на своём плане и в его масштабе
// (Core/DrawingRuler, `DrawingStage`). Не узнала (блики, распечатка маленькая или мятая) — лист ставят пальцем: коснуться стола.

@MainActor final class SheetARModel: NSObject, ObservableObject {
    enum State: Equatable { case building, looking, standing, failed }
    @Published private(set) var state = State.building
    /// Долго не узнаём лист: предложить поставить пальцем.
    @Published private(set) var slow = false
    @Published private(set) var byHand = false

    let stage: DrawingStage
    private let page: () -> UIImage?
    private let floor: DrawingProject.Level
    private weak var view: ARSCNView?
    private let model = SCNNode()
    private var image: UIImage?
    private var wait: Task<Void, Never>?
    private var growing = Date.distantPast

    /// `floor` — этаж, который на листе; `page` — картинка напечатанной страницы.
    init(stage: DrawingStage, floor: DrawingProject.Level, page: @escaping () -> UIImage?) {
        self.stage = stage
        self.floor = floor
        self.page = page
        super.init()
        model.isHidden = true
    }

    fileprivate func start(_ view: ARSCNView) {
        self.view = view
        view.delegate = self
        view.session.delegate = self
        view.scene.rootNode.addChildNode(model)
        Task { await build() }
    }

    fileprivate func stop() {
        wait?.cancel()
        view?.session.pause()
    }

    private func build() async {
        image = page()
        let box = HouseBuildBox(value: floor)
        let made: SCNNode = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: Self.rooms(box.value)) }.value.value
        let k = Float(stage.scale)
        made.scale = SCNVector3(k, k, k)
        made.position = SCNVector3(Float(stage.x), 0, Float(stage.z))
        model.addChildNode(made)
        run()
    }

    func run() {
        guard let view else { return }
        byHand = false
        slow = false
        growing = .distantPast
        model.isHidden = true
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        if let picture = image?.cgImage {
            let sample = ARReferenceImage(picture, orientation: .up, physicalWidth: CGFloat(stage.width))
            sample.name = "sheet"
            config.detectionImages = [sample]
            config.maximumNumberOfTrackedImages = 1
            // Напечатали на А4 вместо А3 — модель станет меньше вместе с листом.
            config.automaticImageScaleEstimationEnabled = true
        }
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        state = .looking
        wait?.cancel()
        wait = Task { [weak self] in
            try? await Task.sleep(for: .seconds(9))
            guard !Task.isCancelled, let self, self.state == .looking else { return }
            self.slow = true
        }
    }

    /// Этаж со срезанными стенами: комнаты и мебель видно сверху, как в макете.
    nonisolated private static func rooms(_ floor: DrawingProject.Level) -> SCNNode {
        let node = SCNNode()
        for (index, room) in floor.rooms.enumerated() {
            let body = floor.bodies.indices.contains(index) ? floor.bodies[index] : nil
            let built = Room3DBuilder.scene(plan: room.plan, proposal: room.proposal, mode: .top, body: body)
            for child in built.rootNode.childNodes where child.camera == nil && child.light == nil {
                child.removeFromParentNode()
                child.enumerateHierarchy { item, _ in item.light = nil }
                node.addChildNode(child)
            }
        }
        return node.flattenedClone()
    }

    fileprivate func found(_ anchor: ARImageAnchor) {
        guard !byHand else { return }
        stand(anchor.transform, size: Float(anchor.estimatedScaleFactor))
    }

    /// Лист на столе под пальцем: верхний край — от человека.
    fileprivate func place(at point: CGPoint) {
        // Лист узнан — случайное касание не сдвигает модель.
        guard let view, state == .looking || byHand, let query = view.raycastQuery(from: point, allowing: .estimatedPlane, alignment: .horizontal), let hit = view.session.raycast(query).first,
              let camera = view.session.currentFrame?.camera.transform else { return }
        let at = hit.worldTransform.columns.3, away = SIMD3<Float>(at.x - camera.columns.3.x, 0, at.z - camera.columns.3.z)
        let far = simd_length(away) > 0.01 ? simd_normalize(away) : SIMD3<Float>(0, 0, -1), right = simd_cross(far, SIMD3<Float>(0, 1, 0))
        var pose = matrix_identity_float4x4
        pose.columns.0 = SIMD4(right, 0)
        pose.columns.1 = SIMD4(0, 1, 0, 0)
        pose.columns.2 = SIMD4(-far, 0)
        pose.columns.3 = at
        byHand = true
        stand(pose, size: 1)
    }

    private func stand(_ pose: simd_float4x4, size: Float) {
        // Пока квартира вырастает, уточнения ждут: иначе она встала бы рывком.
        guard Date() > growing else { return }
        let first = model.isHidden
        model.simdTransform = pose
        let k = size.isFinite && size > 0.1 ? size : 1
        guard first else { model.scale = SCNVector3(k, k, k); return }
        growing = Date().addingTimeInterval(1)
        wait?.cancel()
        slow = false
        state = .standing
        model.isHidden = false
        // Квартира вырастает из листа.
        model.scale = SCNVector3(k, 0.01, k)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = UIAccessibility.isReduceMotionEnabled ? 0 : 0.9
        model.scale = SCNVector3(k, k, k)
        SCNTransaction.commit()
        Haptics.success()
    }

    fileprivate func fail() { state = .failed }
}

extension SheetARModel: ARSCNViewDelegate, ARSessionDelegate {
    nonisolated func renderer(_ renderer: any SCNSceneRenderer, didAdd node: SCNNode, for anchor: ARAnchor) { seen(anchor) }
    nonisolated func renderer(_ renderer: any SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) { seen(anchor) }
    nonisolated private func seen(_ anchor: ARAnchor) {
        guard let image = anchor as? ARImageAnchor else { return }
        let box = HouseBuildBox(value: image)
        Task { @MainActor in self.found(box.value) }
    }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) { Task { @MainActor in self.fail() } }
}

private struct SheetARContainer: UIViewRepresentable {
    let model: SheetARModel

    @MainActor final class Coordinator: NSObject {
        let model: SheetARModel
        init(_ model: SheetARModel) { self.model = model }
        @objc func tap(_ g: UITapGestureRecognizer) { if let view = g.view { model.place(at: g.location(in: view)) } }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = true
        view.automaticallyUpdatesLighting = true
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
        model.start(view)
        return view
    }
    func updateUIView(_ view: ARSCNView, context: Context) {}
    static func dismantleUIView(_ view: ARSCNView, coordinator: Coordinator) { coordinator.model.stop() }
}

struct SheetARView: View {
    @StateObject private var model: SheetARModel
    /// «План с размерами, 1 этаж» — какой лист искать.
    let title: String
    @Environment(\.dismiss) private var dismiss

    init(stage: DrawingStage, title: String, floor: DrawingProject.Level, pdf: URL) {
        self.title = title
        _model = StateObject(wrappedValue: SheetARModel(stage: stage, floor: floor) { Self.picture(pdf, stage.page) })
    }

    /// Страница как на бумаге: 1600 точек по ширине камере хватает.
    private static func picture(_ pdf: URL, _ index: Int) -> UIImage? {
        guard let page = PDFDocument(url: pdf)?.page(at: index) else { return nil }
        let box = page.bounds(for: .mediaBox), k = 1600 / max(box.width, 1), size = CGSize(width: box.width * k, height: box.height * k)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.scaleBy(x: k, y: -k)
            page.draw(with: .mediaBox, to: context.cgContext)
        }
    }

    private var blocked: Bool { MaketCamera.blocked || !ARWorldTrackingConfiguration.isSupported }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !blocked { SheetARContainer(model: model).ignoresSafeArea() }
            if model.state == .looking, !blocked { frame }
        }
        .overlay(alignment: .topLeading) { CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }.padding(.horizontal, 14).padding(.top, 8) }
        .overlay(alignment: .bottom) { panel }
        .hidesAssistantOrb()
        .statusBarHidden()
    }

    /// Рамка листа: куда навести.
    private var frame: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Theme.sceneAccent, style: StrokeStyle(lineWidth: 3, dash: [14, 10]))
            .aspectRatio(model.stage.width / max(model.stage.height, 0.01), contentMode: .fit)
            .padding(.horizontal, 28)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var panel: some View {
        VStack(spacing: 10) {
            Text(headline).maketFont(23, .semibold, relativeTo: .title2).foregroundStyle(Theme.onScene)
            Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.onHeroMuted)
            if MaketCamera.blocked { PrimaryButton(title: "Открыть Настройки", icon: "gear") { MaketCamera.openSettings(from: .drawings) } }
            else if model.state == .standing || model.state == .failed {
                Button { Haptics.tap(); model.run() } label: { SecondaryActionLabel(title: "Навести заново", icon: "viewfinder") }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity)
        .background(Theme.bar, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 10).padding(.bottom, 8)
        .readableWidth(560)
        .animation(.snappy, value: model.state)
    }

    private var headline: LocalizedStringKey {
        if blocked { return "Камера недоступна" }
        switch model.state {
        case .building: return "Собираем квартиру…"
        case .looking: return "Наведите на лист"
        case .standing: return "Чертёж стал комнатой"
        case .failed: return "Камера остановилась"
        }
    }

    private var note: String {
        if blocked { return MaketCamera.blocked ? "Разрешите камеру в Настройках iPhone.".tr : "Этот iPhone не умеет ставить предметы через камеру.".tr }
        switch model.state {
        case .building: return title
        case .looking: return model.slow ? "Лист не узнаётся. Уберите блики — или коснитесь экрана там, где он лежит.".tr : String(format: "Нужен напечатанный лист «%@», целиком в рамке.".tr, title)
        case .standing: return model.byHand ? "Поставили пальцем — примерно по листу. Обойдите стол и посмотрите сверху.".tr : "Обойдите стол и посмотрите сверху.".tr
        case .failed: return "Нажмите «Навести заново».".tr
        }
    }
}
