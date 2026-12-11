import SwiftUI
import SceneKit

// MARK: - «Дуо»: план и 3D одновременно. Мебель двигается на плане — 3D обновляется сразу; в 3D её можно
// выбрать касанием и перетащить пальцем по полу.

struct DuoSceneView: UIViewRepresentable {
    let plan: FloorPlan
    let proposal: DesignProposal
    let selected: Int?
    var onPick: (Int?) -> Void
    /// Предмет перетащили по полу: номер, точка на плане, палец отпущен.
    var onMove: (Int, PlanPoint, Bool) -> Void
    /// Выбранный предмет повернули двумя пальцами: номер, угол от начала жеста (градусы, по часовой), жест закончен.
    var onRotate: ((Int, Double, Bool) -> Void)? = nil
    /// «Рулетка»: касание ставит точку на любой поверхности (стена, пол, мебель); две точки — отрезок.
    var measuring = false
    var measure: [SIMD3<Float>] = []
    var onMeasure: ((SIMD3<Float>) -> Void)? = nil
    /// SceneKit нарисовал первый кадр (один раз за жизнь вида). До него вид прозрачный: на первом открытии шейдеры
    /// сцены (HDR, мягкие тени, SSAO) собираются, и на месте 3D было пустое место — экран кладёт заставку и снимает её здесь.
    var onFirstFrame: (() -> Void)? = nil

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
        var parent: DuoSceneView
        /// Первый кадр уже был (пишется только в потоке рендера).
        private var frameSeen = false
        weak var view: SCNView?
        var shown: [DesignFurniture] = []
        /// Отделка, с которой собрана сцена: поменяли стены или пол — пересобрать.
        var shownFinish: [DesignFinish] = []
        var rebuild: DispatchWorkItem?
        var marker = SCNNode()
        init(_ parent: DuoSceneView) { self.parent = parent }

        func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
            guard !frameSeen else { return }
            frameSeen = true
            DispatchQueue.main.async { [weak self] in self?.parent.onFirstFrame?() }
        }

        /// Новая сцена с тем же ракурсом камеры (пересборка — не чаще раза в 0,15 с, пока палец двигает мебель).
        func scheduleRebuild() {
            rebuild?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.build() }
            rebuild = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }

        func build() {
            guard let view else { return }
            let scene = Room3DBuilder.scene(plan: parent.plan, proposal: parent.proposal, mode: .top)
            let camera = scene.rootNode.childNode(withName: "camera", recursively: false)
            if let old = view.pointOfView, let camera { camera.simdWorldTransform = old.simdWorldTransform }
            view.scene = scene
            view.pointOfView = camera
            shown = parent.proposal.furniture
            shownFinish = [parent.proposal.walls, parent.proposal.floor, parent.proposal.ceiling]
            marker = SCNNode()
            scene.rootNode.addChildNode(marker)
            highlight()
        }

        /// Выбранный предмет — оранжевая рамка на полу.
        func highlight() {
            marker.childNodes.forEach { $0.removeFromParentNode() }
            drawMeasure()
            guard let index = parent.selected, parent.proposal.furniture.indices.contains(index) else { return }
            let item = parent.proposal.furniture[index]
            let plane = SCNPlane(width: CGFloat(item.width + 0.12), height: CGFloat(item.depth + 0.12))
            let material = SCNMaterial()
            material.diffuse.contents = UIColor.systemOrange.withAlphaComponent(0.35)
            material.lightingModel = .constant
            material.isDoubleSided = true
            plane.firstMaterial = material
            let node = SCNNode(geometry: plane)
            node.eulerAngles = SCNVector3(-Float.pi / 2, -Float(item.rotation * .pi / 180), 0)
            node.position = SCNVector3(Float(item.x), 0.03, Float(item.y))
            marker.addChildNode(node)
        }

        /// Точки рулетки и отрезок между ними — оранжевые, видны сквозь мебель.
        private func drawMeasure() {
            let points = parent.measure
            guard !points.isEmpty else { return }
            let paint = SCNMaterial()
            paint.diffuse.contents = UIColor.systemOrange
            paint.lightingModel = .constant
            paint.readsFromDepthBuffer = false
            for p in points {
                let dot = SCNNode(geometry: SCNSphere(radius: 0.035))
                dot.geometry?.materials = [paint]
                dot.simdPosition = p
                dot.renderingOrder = 10
                dot.name = "measure"
                marker.addChildNode(dot)
            }
            guard points.count == 2 else { return }
            let a = points[0], b = points[1], length = simd_distance(a, b)
            guard length > 0.001 else { return }
            let line = SCNNode(geometry: SCNCylinder(radius: 0.008, height: CGFloat(length)))
            line.geometry?.materials = [paint]
            line.simdPosition = (a + b) / 2
            line.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(b - a))
            line.renderingOrder = 10
            line.name = "measure"
            marker.addChildNode(line)
        }

        private func furnitureIndex(at point: CGPoint) -> Int? {
            guard let view else { return nil }
            for hit in view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue]) {
                var node: SCNNode? = hit.node
                while let current = node {
                    if let name = current.name, name.hasPrefix("furniture-"), let index = Int(name.dropFirst(10)) { return index }
                    node = current.parent
                }
            }
            return nil
        }

        /// Точка пола (y = 0) под пальцем.
        private func floorPoint(_ point: CGPoint) -> PlanPoint? {
            guard let view else { return nil }
            let near = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 0))
            let far = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 1))
            let dy = far.y - near.y
            guard abs(dy) > 1e-5 else { return nil }
            let t = -near.y / dy
            guard t > 0 else { return nil }
            return PlanPoint(x: Double(near.x + (far.x - near.x) * t), y: Double(near.z + (far.z - near.z) * t))
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            if parent.measuring, let view {
                let hits = view.hitTest(g.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true])
                if let hit = hits.first(where: { $0.node.name != "measure" }) { parent.onMeasure?(SIMD3<Float>(hit.worldCoordinates)) }
                return
            }
            parent.onPick(furnitureIndex(at: g.location(in: g.view)))
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let index = parent.selected, let p = floorPoint(g.location(in: g.view)) else { return }
            let ended = g.state == .ended || g.state == .cancelled
            parent.onMove(index, p, ended)
        }

        @objc func rotate(_ g: UIRotationGestureRecognizer) {
            guard let index = parent.selected else { return }
            let ended = g.state == .ended || g.state == .cancelled
            parent.onRotate?(index, Double(g.rotation) * 180 / .pi, ended)
        }

        /// Палец на выбранном предмете — двигаем его; иначе — крутим камеру. Два пальца поворачивают выбранный предмет.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            if g is UIRotationGestureRecognizer { return parent.selected != nil && parent.onRotate != nil }
            // С рулеткой палец не тащит мебель — крутит камеру.
            if parent.measuring && g is UIPanGestureRecognizer { return false }
            guard g is UIPanGestureRecognizer, let selected = parent.selected else { return true }
            return furnitureIndex(at: g.location(in: g.view)) == selected
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = UIColor(Theme.panel)
        context.coordinator.view = view
        view.delegate = context.coordinator
        context.coordinator.build()
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        let rotation = UIRotationGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.rotate(_:)))
        rotation.delegate = context.coordinator
        view.addGestureRecognizer(rotation)
        // Камера ждёт: сначала проверяем, не тащат ли выбранный предмет.
        for recognizer in view.gestureRecognizers ?? [] where recognizer !== pan && recognizer is UIPanGestureRecognizer {
            recognizer.require(toFail: pan)
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if coordinator.shown != proposal.furniture || coordinator.shownFinish != [proposal.walls, proposal.floor, proposal.ceiling] {
            coordinator.scheduleRebuild()
        } else {
            coordinator.highlight()
        }
    }
}

/// Заставка поверх 3D, пока SceneKit не нарисовал первый кадр: фон карточки, круг загрузки и «Строим 3D…».
/// Состояние живёт ровно столько, сколько вид внутри: новый вид 3D (вернулись из плана) — снова заставка до его кадра.
/// Касания проходят к 3D. `content` получает действие «первый кадр есть» — его передают в `onFirstFrame`.
struct SceneFirstFrameGate<Content: View>: View {
    private let content: (@escaping () -> Void) -> Content
    @State private var ready = false

    init(@ViewBuilder content: @escaping (@escaping () -> Void) -> Content) {
        self.content = content
    }

    var body: some View {
        content { if !ready { withAnimation(.easeOut(duration: 0.25)) { ready = true } } }
            .overlay {
                if !ready {
                    ZStack {
                        Theme.panel
                        VStack(spacing: 10) {
                            ProgressView().tint(Theme.accent)
                            Text("Строим 3D: стены, свет, мебель…")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.muted)
                                .multilineTextAlignment(.center)
                        }
                        .padding(24)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .accessibilityElement(children: .combine)
                }
            }
    }
}
