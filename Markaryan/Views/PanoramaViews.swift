import SwiftUI
import ARKit
import SceneKit
import CoreImage

// MARK: - Съёмка панорамы 360°: стойте на месте, наводите кольцо на золотую точку и замрите — кадр снимается сам.
// Точки висят на сфере вокруг телефона (а не вокруг места старта): куда навели — туда и снимается, даже если
// человек чуть сдвинулся. Следующая точка подсвечена, стрелка показывает, куда повернуться; кольцо заполняется,
// пока телефон неподвижен на точке. Пауза — в любой момент.

final class PanoramaCaptureModel: NSObject, ObservableObject, ARSessionDelegate {
    struct Target { let direction: SIMD3<Float>; let ring: Int; let node: SCNNode; var done = false }
    enum Phase { case intro, shooting, paused }

    /// Ряды точек: горизонт (12), выше (8), ниже (8), потолок и пол (2).
    static let ringSizes = [12, 8, 8, 2]
    static let ringTitles = ["Горизонт", "Выше", "Ниже", "Потолок и пол"]

    @Published var phase: Phase = .intro
    @Published var captured = 0
    @Published var total = 0
    @Published var processing = false
    @Published var failed: String?
    /// Кольцо удержания на точке, 0…1.
    @Published var hold: Double = 0
    /// Куда повернуться к следующей точке (угол на экране, радианы); nil — точка рядом с кольцом.
    @Published var arrow: Double?
    /// Что мешает (быстро, сошли с места, мало света); nil — всё хорошо.
    @Published var hint: String?
    /// Снято по рядам (как в `ringSizes`).
    @Published var rings: [Int] = [0, 0, 0, 0]
    var onSaved: ((PanoramaItem) -> Void)?

    private var targets: [Target] = []
    private var steadySince: TimeInterval?
    private var lastForward: SIMD3<Float>?
    private var lastTime: TimeInterval?
    private var lastUI: TimeInterval = 0
    private var origin: SIMD3<Float>?
    private var highlighted: Int?
    private let stitcher = PanoramaStitcher(width: 2560)
    private let queue = DispatchQueue(label: "panorama.stitch", qos: .userInitiated)
    private let ci = CIContext()
    private weak var view: ARSCNView?

    var canFinish: Bool { rings[0] >= Self.ringSizes[0] }

    /// Что делать сейчас — одной фразой.
    var instruction: String {
        if phase == .paused { return "Пауза. Нажмите «Продолжить», когда будете готовы." }
        if rings[0] < Self.ringSizes[0] { return "Наведите белое кольцо на золотую точку и замрите — кадр снимется сам. «Готово» включится после круга по горизонту (12 кадров)." }
        if rings[1] < Self.ringSizes[1] || rings[2] < Self.ringSizes[2] { return "Горизонт готов! Снимите точки выше и ниже — или нажмите «Готово»." }
        return "Всё снято — нажмите «Готово»."
    }

    func start(_ view: ARSCNView) {
        self.view = view
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        view.session.delegate = self
        view.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        var directions: [(SIMD3<Float>, Int)] = []
        func dir(_ pitch: Float, _ yaw: Float) -> SIMD3<Float> {
            PanoramaStitcher.direction(lat: pitch * .pi / 180, lon: yaw * .pi / 180)
        }
        for i in 0..<12 { directions.append((dir(0, Float(i) * 30), 0)) }
        for i in 0..<8 { directions.append((dir(42, Float(i) * 45 + 22.5), 1)) }
        for i in 0..<8 { directions.append((dir(-42, Float(i) * 45 + 22.5), 2)) }
        directions.append((dir(82, 0), 3))
        directions.append((dir(-82, 0), 3))
        view.scene.rootNode.childNodes.forEach { $0.removeFromParentNode() }
        targets = directions.map { d, ring in
            let sphere = SCNSphere(radius: 0.03)
            let material = SCNMaterial()
            material.diffuse.contents = UIColor.white
            material.emission.contents = UIColor.white
            material.lightingModel = .constant
            material.transparency = 0.75
            sphere.firstMaterial = material
            let node = SCNNode(geometry: sphere)
            node.simdPosition = d * 1.2
            view.scene.rootNode.addChildNode(node)
            return Target(direction: d, ring: ring, node: node)
        }
        total = targets.count
        captured = 0
        rings = [0, 0, 0, 0]
    }

    func begin() { phase = .shooting; origin = nil; steadySince = nil }

    #if DEBUG
    /// Снимки экрана в симуляторе (без камеры): съёмка в разгаре.
    func showDemo() {
        phase = .shooting; captured = 9; total = 30; rings = [9, 0, 0, 0]; hold = 0.6; arrow = 0.4
        hint = "Медленнее — поворачивайте плавно."
    }
    #endif
    func pause() { phase = .paused; hold = 0; steadySince = nil }
    func resume() { phase = .shooting; steadySince = nil; origin = nil }
    func stop() { view?.session.pause() }

    /// Склейку отменили (выход с экрана «Склеиваем панораму…»): результат не сохраняется.
    private var cancelled = false
    func cancelFinish() { cancelled = true; processing = false }

    // Звонок или сворачивание — пауза; сбой камеры — понятный текст вместо чёрного экрана.
    func sessionWasInterrupted(_ session: ARSession) {
        DispatchQueue.main.async { if self.phase == .shooting { self.pause() } }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        let message: String
        if let arError = error as? ARError, arError.code == .cameraUnauthorized {
            message = "Нет доступа к камере. Разрешите камеру для приложения в Настройках iPhone.".tr
        } else {
            message = String(format: "Камера AR остановилась: %@. Закройте съёмку и откройте снова.".tr, error.localizedDescription)
        }
        DispatchQueue.main.async {
            if self.phase == .shooting { self.pause() }
            self.failed = message
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard !processing else { return }
        let t = frame.camera.transform
        let forward = simd_normalize(-SIMD3<Float>(t.columns.2.x, t.columns.2.y, t.columns.2.z))
        let position = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let now = frame.timestamp
        let dt = lastTime.map { max(1e-3, now - $0) } ?? 0
        let turning = lastForward.map { acosf(max(-1, min(1, simd_dot($0, forward)))) / Float(max(dt, 1e-3)) } ?? 0
        lastForward = forward
        lastTime = now
        // Точки — на сфере вокруг телефона: на экране точка там же, где её проверяет съёмка.
        for target in targets where !target.done { target.node.simdPosition = position + target.direction * 1.2 }
        guard phase == .shooting else { publish(now, hint: nil); return }
        guard case .normal = frame.camera.trackingState else {
            steadySince = nil
            publish(now, hint: "Держите телефон на месте секунду — камера ориентируется.", force: true)
            return
        }
        if origin == nil { origin = position }
        let pending = targets.indices.filter { !targets[$0].done }
        guard !pending.isEmpty else { publish(now, hint: nil); return }
        func angle(_ i: Int) -> Float { acosf(max(-1, min(1, simd_dot(targets[i].direction, forward)))) }
        // Следующая — ближайшая точка текущего ряда (сначала горизонт, потом выше, ниже, полюса).
        let ring = pending.map { targets[$0].ring }.min() ?? 0
        let next = pending.filter { targets[$0].ring == ring }.min { angle($0) < angle($1) } ?? pending[0]
        highlight(next)
        // Снимать можно любую несделанную точку, на которую навели.
        let aimed = pending.min { angle($0) < angle($1) }!
        var problem: String?
        if let origin, simd_distance(origin, position) > 0.3 { problem = "Не сходите с места: поворачивайтесь сами, телефон вращайте вокруг камеры." }
        else if turning > 1.2 { problem = "Медленнее — поворачивайте плавно." }
        if angle(aimed) < 5 * .pi / 180, turning < 0.3 {
            if steadySince == nil { steadySince = now }
            let held = now - (steadySince ?? now)
            hold = min(1, held / 0.35)
            if held >= 0.35 {
                capture(frame, index: aimed)
                steadySince = nil
                hold = 0
            }
        } else {
            steadySince = nil
            if hold != 0 { hold = 0 }
        }
        // Стрелка к следующей точке, если она далеко от кольца.
        if angle(next) > 9 * .pi / 180, let view {
            let world = position + targets[next].direction * 1.2
            let p = view.projectPoint(SCNVector3(world.x, world.y, world.z))
            var dx = Double(p.x) - Double(view.bounds.midX), dy = Double(p.y) - Double(view.bounds.midY)
            if simd_dot(forward, targets[next].direction) < 0 { dx = -dx; dy = -dy }
            let heading = atan2(dy, dx)
            // Стрелку обновляем, только когда она заметно повернулась (экран не перерисовывается 60 раз в секунду).
            if arrow.map({ abs(remainder($0 - heading, 2 * .pi)) > 0.04 }) ?? true { arrow = heading }
        } else if arrow != nil {
            arrow = nil
        }
        publish(now, hint: problem)
    }

    private func publish(_ now: TimeInterval, hint problem: String?, force: Bool = false) {
        guard force || now - lastUI > 0.15 else { return }
        lastUI = now
        if hint != problem { hint = problem }
    }

    /// Следующая точка — крупнее и золотая, остальные — белые и мельче.
    private func highlight(_ index: Int) {
        guard highlighted != index else { return }
        if let old = highlighted, targets.indices.contains(old) {
            targets[old].node.scale = SCNVector3(1, 1, 1)
            targets[old].node.geometry?.firstMaterial?.emission.contents = UIColor.white
            targets[old].node.geometry?.firstMaterial?.transparency = 0.75
            targets[old].node.removeAllActions()
        }
        highlighted = index
        let node = targets[index].node
        node.geometry?.firstMaterial?.emission.contents = UIColor(red: 0.98, green: 0.78, blue: 0.3, alpha: 1)
        node.geometry?.firstMaterial?.transparency = 1
        node.scale = SCNVector3(1.7, 1.7, 1.7)
        let pulse = SCNAction.sequence([.scale(to: 2.1, duration: 0.5), .scale(to: 1.7, duration: 0.5)])
        node.runAction(.repeatForever(pulse))
    }

    private func capture(_ frame: ARFrame, index: Int) {
        let buffer = frame.capturedImage
        let sw = CVPixelBufferGetWidth(buffer), sh = CVPixelBufferGetHeight(buffer)
        let fw = 1440, fh = Int((Double(sh) / Double(sw) * 1440).rounded())
        let sx = CGFloat(fw) / CGFloat(sw), sy = CGFloat(fh) / CGFloat(sh)
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        guard let cg = ci.createCGImage(image, from: CGRect(x: 0, y: 0, width: fw, height: fh)) else { return }
        let k = frame.camera.intrinsics
        let fx = k[0][0] * Float(sx), fy = k[1][1] * Float(sy), cx = k[2][0] * Float(sx), cy = k[2][1] * Float(sy)
        let t = frame.camera.transform
        let rotation = simd_float3x3(SIMD3(t.columns.0.x, t.columns.0.y, t.columns.0.z),
                                     SIMD3(t.columns.1.x, t.columns.1.y, t.columns.1.z),
                                     SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
        targets[index].done = true
        targets[index].node.removeAllActions()
        targets[index].node.isHidden = true
        if highlighted == index { highlighted = nil }
        captured += 1
        rings[targets[index].ring] += 1
        DispatchQueue.main.async { Haptics.tap() }
        let stitcher = self.stitcher
        queue.async {
            guard let pixels = PanoramaStitcher.rgba(cg, width: fw, height: fh) else { return }
            stitcher.add(pixels: pixels, width: fw, height: fh, fx: fx, fy: fy, cx: cx, cy: cy, rotation: rotation)
        }
    }

    /// Склеить и сохранить.
    func finish(title: String) {
        guard !processing else { return }
        processing = true
        cancelled = false
        view?.session.pause()
        let stitcher = self.stitcher
        queue.async { [weak self] in
            let image = stitcher.image()
            let item = image.flatMap { PanoramaStore.save($0, title: title) }
            DispatchQueue.main.async {
                if self?.cancelled == true {
                    if let item { PanoramaStore.delete(item.id) }
                    return
                }
                self?.processing = false
                if let item { Haptics.success(); self?.onSaved?(item) } else { self?.failed = "Не получилось склеить панораму — снимите ещё раз.".tr }
            }
        }
    }
}

struct PanoramaARView: UIViewRepresentable {
    let model: PanoramaCaptureModel
    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.automaticallyUpdatesLighting = false
        view.scene = SCNScene()
        model.start(view)
        return view
    }
    func updateUIView(_ view: ARSCNView, context: Context) {}
    static func dismantleUIView(_ view: ARSCNView, coordinator: ()) { view.session.pause() }
}

struct PanoramaCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PanoramaCaptureModel()
    /// Для снимков экрана: показать съёмку в разгаре.
    var demo = false
    var onSaved: (PanoramaItem) -> Void
    /// «Отмена» после снятых кадров — спросить: кадры пропадут.
    @State private var confirmCancel = false

    var body: some View {
        ZStack {
            if ARWorldTrackingConfiguration.isSupported {
                PanoramaARView(model: model).ignoresSafeArea().hidesAssistantOrb()
                if model.phase != .intro { aim.allowsHitTesting(false) }
            } else if demo {
                Color(white: 0.25).ignoresSafeArea()
                if model.phase != .intro { aim.allowsHitTesting(false) }
            } else {
                Text("Этот iPhone не поддерживает съёмку панорам.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .padding(14).glassCard(radius: 18)
            }
            if model.phase == .intro { intro } else { controls }
            if model.processing {
                VStack(spacing: 12) {
                    ProgressView().tint(Theme.mint).controlSize(.large)
                    Text("Склеиваем панораму…").font(.headline).foregroundStyle(.white)
                    Button("Отменить и выйти") { model.cancelFinish(); model.stop(); dismiss() }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10).glassSurface(in: MaketPlate(), tone: .dark)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.75))
            }
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .onAppear {
            // Экран не гаснет посреди съёмки.
            UIApplication.shared.isIdleTimerDisabled = true
            model.onSaved = { item in onSaved(item); dismiss() }
            #if DEBUG
            if demo { model.showDemo() }
            #endif
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .holdsScreen(model.captured > 0)
        .confirmationDialog("Прервать съёмку? Снятые кадры пропадут.", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Прервать", role: .destructive) { model.stop(); dismiss() }
            Button("Продолжить съёмку", role: .cancel) {}
        }
    }

    /// Кольцо прицела с заполнением и стрелка к следующей точке.
    private var aim: some View {
        ZStack {
            Circle().strokeBorder(.white, lineWidth: 3).frame(width: 70, height: 70).shadow(radius: 4)
            Circle().trim(from: 0, to: model.hold).stroke(Theme.goldLight, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .frame(width: 64, height: 64).rotationEffect(.degrees(-90))
            if let arrow = model.arrow {
                Image(systemName: "arrow.right").font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.goldLight).shadow(radius: 4)
                    .rotationEffect(.radians(arrow))
                    .offset(x: CGFloat(cos(arrow)) * 82, y: CGFloat(sin(arrow)) * 82)
                    .animation(.easeOut(duration: 0.15), value: arrow)
            }
        }
    }

    private var intro: some View {
        VStack {
            HStack { Spacer(); cancelButton }.padding(.horizontal, 16).padding(.top, 8)
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                Text("Как снять панораму 360°").font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink)
                step("figure.stand", "Встаньте в центр комнаты. Держите телефон вертикально, на уровне глаз.")
                step("arrow.triangle.2.circlepath", "Не сходите с места: поворачивайтесь сами, а телефон вращайте вокруг его камеры, не вытягивая руку.")
                step("scope", "Наведите белое кольцо на золотую точку и замрите — кольцо заполнится, кадр снимется сам.")
                step("arrow.right.circle", "Стрелка покажет, куда повернуться дальше. Сначала круг по горизонту, потом выше и ниже.")
                PrimaryButton(title: "Начать", icon: "camera.fill") { model.begin() }
            }
            .padding(20)
            .glassCard(radius: 28)
            .readableWidth(560)
            .padding(16)
        }
    }

    private func step(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile(icon, palette: .teal, size: 34)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var cancelButton: some View {
        Button("Отмена") {
            if model.captured > 0 { confirmCancel = true } else { model.stop(); dismiss() }
        }
        .font(.headline).foregroundStyle(Theme.ink)
            .padding(.horizontal, 14).padding(.vertical, 9).glassSurface(in: MaketPlate())
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                cancelButton
                Spacer()
                Text(String(format: "Кадры: %lld из %lld".tr, model.captured, model.total)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(Theme.ink).padding(.horizontal, 12).padding(.vertical, 8).glassSurface(in: MaketPlate())
            }
            .padding(.horizontal, 16).padding(.top, 8)
            HStack(spacing: 6) {
                ForEach(0..<PanoramaCaptureModel.ringSizes.count, id: \.self) { i in
                    let done = model.rings[i] >= PanoramaCaptureModel.ringSizes[i]
                    Text("\(PanoramaCaptureModel.ringTitles[i].tr) \(model.rings[i])/\(PanoramaCaptureModel.ringSizes[i])")
                        .font(.footnote.weight(.bold)).monospacedDigit()
                        .foregroundStyle(done ? Theme.onAccent : Theme.ink)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(done ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), in: MaketPlate())
                        .glassSurface(in: MaketPlate())
                        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: done)
                }
            }
            if let hint = model.hint {
                Label(hint.tr, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onStatus)
                    .padding(.horizontal, 14).padding(.vertical, 8).background(Theme.danger, in: MaketPlate())
                    .padding(.horizontal, 16)
            }
            Spacer()
            VStack(spacing: 10) {
                Text(model.instruction.tr)
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                    .padding(12).glassSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                if let failed = model.failed { Text(failed).font(.footnote).foregroundStyle(Theme.onScene).padding(.horizontal, 12).padding(.vertical, 7).background(Theme.Day.danger, in: MaketPlate()) }
                HStack(spacing: 10) {
                    Button {
                        Haptics.tap()
                        if model.phase == .paused { model.resume() } else { model.pause() }
                    } label: {
                        Label(model.phase == .paused ? "Продолжить" : "Пауза", systemImage: model.phase == .paused ? "play.fill" : "pause.fill")
                            .font(.headline).foregroundStyle(Theme.ink).frame(maxWidth: .infinity).padding(15)
                            .glassSurface(in: MaketPlate())
                    }
                    Button { model.finish(title: "Панорама".tr + " " + Date().formatted(date: .abbreviated, time: .shortened)) } label: {
                        // Поверх камеры: пока рано — графитовая плашка с белым, готово — жёлтая.
                        Text(model.processing ? "Склеиваем…" : "Готово").font(.headline.weight(.heavy))
                            .foregroundStyle(model.canFinish ? Theme.onAccent : Theme.onScene)
                            .frame(maxWidth: .infinity).padding(15)
                            .background(model.canFinish ? Theme.fill : Theme.darkGlass, in: MaketPlate())
                    }
                    .disabled(!model.canFinish || model.processing)
                }
            }
            .padding(16)
        }
    }
}

// MARK: - Просмотр: сфера изнутри, вращайте пальцем, щипок — ближе/дальше.

struct PanoramaSphereView: UIViewRepresentable {
    let image: UIImage

    final class Coordinator: NSObject {
        let camera = SCNNode()
        var yaw: Float = 0, pitch: Float = 0
        var startYaw: Float = 0, startPitch: Float = 0, startFov: CGFloat = 75

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view = g.view else { return }
            if g.state == .began { startYaw = yaw; startPitch = pitch }
            let t = g.translation(in: view)
            let fov = Float(camera.camera?.fieldOfView ?? 75) * .pi / 180
            yaw = startYaw + Float(t.x) / Float(view.bounds.height) * fov
            pitch = max(-1.45, min(1.45, startPitch + Float(t.y) / Float(view.bounds.height) * fov))
            camera.eulerAngles = SCNVector3(pitch, yaw, 0)
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            guard let cam = camera.camera else { return }
            if g.state == .began { startFov = cam.fieldOfView }
            cam.fieldOfView = max(35, min(100, startFov / g.scale))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let scene = SCNScene()
        let sphere = SCNSphere(radius: 10)
        sphere.segmentCount = 96
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.diffuse.wrapS = .repeat
        // Изнутри сферы картинка зеркальна — разворачиваем по горизонтали.
        material.diffuse.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeScale(-1, 1, 1), SCNMatrix4MakeTranslation(1, 0, 0))
        material.cullMode = .front
        material.lightingModel = .constant
        sphere.firstMaterial = material
        scene.rootNode.addChildNode(SCNNode(geometry: sphere))
        let camera = SCNCamera()
        camera.fieldOfView = 75
        camera.zNear = 0.1
        camera.zFar = 50
        context.coordinator.camera.camera = camera
        scene.rootNode.addChildNode(context.coordinator.camera)
        view.scene = scene
        view.pointOfView = context.coordinator.camera
        view.backgroundColor = .black
        view.addGestureRecognizer(UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:))))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pinch(_:))))
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}
}

struct PanoramaScreen: View {
    @Environment(\.dismiss) private var dismiss
    let item: PanoramaItem
    var onDelete: () -> Void = {}
    @State private var share: SharedFile?
    @State private var confirmDelete = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = UIImage(contentsOfFile: PanoramaStore.image(item.id).path) {
                PanoramaSphereView(image: image).ignoresSafeArea()
            }
            VStack {
                HStack {
                    Text(item.title.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 8).glassSurface(in: MaketPlate())
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.headline).foregroundStyle(Theme.ink).frame(width: 44, height: 44).glassSurface(in: MaketPlate())
                    }
                    .accessibilityLabel("Закрыть")
                }
                .padding(.horizontal, 16).padding(.top, 8)
                Spacer()
                VStack(spacing: 2) {
                    Text("Ведите пальцем — смотрите вокруг, щипок — ближе.").font(.footnote).foregroundStyle(Theme.inkSecondary)
                    Text("Сохранено: «Скан предметов и участка» → «Мои панорамы».").font(.footnote).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 7).glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 16)
                HStack(spacing: 10) {
                    Button { share = SharedFile(url: named()) } label: {
                        Label("Поделиться 360°", systemImage: "square.and.arrow.up").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 16).padding(.vertical, 12).background(Theme.accentGradient, in: MaketPlate())
                            .shadow(color: Theme.cardShadow, radius: 12, y: 6)
                    }
                    Button { confirmDelete = true } label: {
                        Label("Удалить", systemImage: "trash").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 16).padding(.vertical, 12).glassSurface(in: MaketPlate())
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .statusBarHidden()
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
        .confirmationDialog("Удалить панораму?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { PanoramaStore.delete(item.id); onDelete(); dismiss() }
        }
    }

    /// Копия с понятным именем; в файле — пометка 360°, соцсети покажут её сферой.
    private func named() -> URL {
        let safe = item.title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) 360.jpg")
        try? FileManager.default.removeItem(at: url)
        return (try? FileManager.default.copyItem(at: PanoramaStore.image(item.id), to: url)).map { url } ?? PanoramaStore.image(item.id)
    }
}

/// «Панорама 360°» в разделе «Скан предметов и участка»: снять и список своих.
struct PanoramaSection: View {
    @State private var items: [PanoramaItem] = []
    @StateObject private var undo = UndoDeleteQueue()
    @State private var capturing = false
    @State private var opened: PanoramaItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            entry
            if !items.isEmpty {
                Text("Мои панорамы").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(items.filter { !undo.hidden.contains($0.id.uuidString) }) { item in
                            Button { opened = item } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Group {
                                        if let thumb = UIImage(contentsOfFile: PanoramaStore.thumb(item.id).path) { Image(uiImage: thumb).resizable().scaledToFill() }
                                        else { Theme.panelRaised }
                                    }
                                    .frame(width: 220, height: 124).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay(alignment: .topLeading) {
                                        Label("360°", systemImage: "pano.fill").font(.footnote.weight(.bold)).foregroundStyle(Theme.ink)
                                            .padding(.horizontal, 8).padding(.vertical, 4).glassSurface(in: MaketPlate()).padding(8)
                                    }
                                    Text(item.title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                        .frame(width: 204, alignment: .leading).padding(.horizontal, 8).padding(.bottom, 8)
                                }
                                .softCard(radius: 18)
                            }
                            .buttonStyle(.pressScale)
                            .appearStagger(index: items.firstIndex(where: { $0.id == item.id }) ?? 0)
                            .contextMenu {
                                ShareLink(item: PanoramaStore.image(item.id)) { Label("Отправить", systemImage: "square.and.arrow.up") }
                                Button(role: .destructive) {
                                    undo.delete(id: item.id.uuidString, title: item.title.tr) {
                                        PanoramaStore.delete(item.id)
                                        items = PanoramaStore.list()
                                    }
                                } label: { Label("Удалить", systemImage: "trash") }
                            }
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
        .onAppear { items = PanoramaStore.list() }
        .onReceive(NotificationCenter.default.publisher(for: DataDeletion.changed)) { _ in items = PanoramaStore.list() }
        .undoDeleteToast(undo)
        .fullScreenCover(isPresented: $capturing) {
            PanoramaCaptureView { item in items = PanoramaStore.list(); opened = item }
        }
        .fullScreenCover(item: $opened) { item in
            PanoramaScreen(item: item) { items = PanoramaStore.list() }
        }
    }

    /// Вход в съёмку — такой же строкой, как остальные способы «Что снимаем»: что это, зачем и что нужно.
    private var entry: some View {
        let supported = ARWorldTrackingConfiguration.isSupported
        return Button { Haptics.tap(); capturing = true } label: {
            HStack(alignment: .top, spacing: 14) {
                GradientIconTile("pano", palette: .teal, size: 50).opacity(supported ? 1 : 0.45)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Панорама 360°").font(.cardTitle).foregroundStyle(supported ? Theme.ink : Theme.muted)
                    Text("Комната или двор из одной точки: крутитесь на месте, кадры снимаются сами.").font(.footnote)
                        .foregroundStyle(supported ? Theme.ink : Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text("Зачем: показать помещение или участок целиком — мастеру, покупателю, семье.").font(.footnote).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if supported {
                        Text("Любой iPhone · бесплатно · 12–30 кадров").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                    } else {
                        Label("Этот iPhone не поддерживает съёмку панорам.", systemImage: "lock.fill").font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: supported ? "chevron.right" : "lock.fill").font(.subheadline.weight(.bold)).foregroundStyle(Theme.faint).padding(.top, 4)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
        }
        .buttonStyle(PremiumCardPressStyle())
        .disabled(!supported)
        .accessibilityElement(children: .combine)
    }
}
