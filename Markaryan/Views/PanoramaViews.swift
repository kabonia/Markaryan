import SwiftUI
import ARKit
import SceneKit
import CoreImage

// MARK: - Съёмка панорамы 360°: стойте на месте и наводите круг на точки вокруг — кадры снимаются сами.

final class PanoramaCaptureModel: NSObject, ObservableObject, ARSessionDelegate {
    struct Target { let direction: SIMD3<Float>; let node: SCNNode; var done = false }

    @Published var captured = 0
    @Published var total = 0
    @Published var processing = false
    @Published var failed: String?
    var onSaved: ((PanoramaItem) -> Void)?

    private var targets: [Target] = []
    private var lastForward: SIMD3<Float>?
    private let stitcher = PanoramaStitcher(width: 2560)
    private let queue = DispatchQueue(label: "panorama.stitch", qos: .userInitiated)
    private let ci = CIContext()
    private weak var view: ARSCNView?

    var canFinish: Bool { targets.prefix(12).filter(\.done).count >= 12 }

    func start(_ view: ARSCNView) {
        self.view = view
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        view.session.delegate = self
        view.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        // Точки: 12 по горизонту, по 8 выше и ниже, потолок и пол.
        var directions: [SIMD3<Float>] = []
        func dir(_ pitch: Float, _ yaw: Float) -> SIMD3<Float> {
            PanoramaStitcher.direction(lat: pitch * .pi / 180, lon: yaw * .pi / 180)
        }
        for i in 0..<12 { directions.append(dir(0, Float(i) * 30)) }
        for i in 0..<8 { directions.append(dir(42, Float(i) * 45 + 22.5)) }
        for i in 0..<8 { directions.append(dir(-42, Float(i) * 45 + 22.5)) }
        directions.append(dir(82, 0))
        directions.append(dir(-82, 0))
        view.scene.rootNode.childNodes.forEach { $0.removeFromParentNode() }
        targets = directions.map { d in
            let sphere = SCNSphere(radius: 0.035)
            let material = SCNMaterial()
            material.diffuse.contents = UIColor.white
            material.emission.contents = UIColor(red: 0.95, green: 0.8, blue: 0.45, alpha: 1)
            material.lightingModel = .constant
            sphere.firstMaterial = material
            let node = SCNNode(geometry: sphere)
            node.simdPosition = d * 1.2
            view.scene.rootNode.addChildNode(node)
            return Target(direction: d, node: node)
        }
        total = targets.count
        captured = 0
    }

    func stop() { view?.session.pause() }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard !processing, case .normal = frame.camera.trackingState else { return }
        let t = frame.camera.transform
        let forward = -simd_normalize(SIMD3<Float>(t.columns.2.x, t.columns.2.y, t.columns.2.z))
        defer { lastForward = forward }
        // Телефон держат ровно (поворот меньше 0,3° за кадр) — иначе кадр смажется.
        guard let last = lastForward, acosf(max(-1, min(1, simd_dot(last, forward)))) < 0.3 * .pi / 180 else { return }
        guard let index = targets.indices.filter({ !targets[$0].done })
                .min(by: { simd_dot(targets[$0].direction, forward) > simd_dot(targets[$1].direction, forward) }),
              acosf(max(-1, min(1, simd_dot(targets[index].direction, forward)))) < 4 * .pi / 180 else { return }
        capture(frame, index: index)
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
        targets[index].node.isHidden = true
        captured += 1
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
        view?.session.pause()
        let stitcher = self.stitcher
        queue.async { [weak self] in
            let image = stitcher.image()
            let item = image.flatMap { PanoramaStore.save($0, title: title) }
            DispatchQueue.main.async {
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
    var onSaved: (PanoramaItem) -> Void

    var body: some View {
        ZStack {
            if ARWorldTrackingConfiguration.isSupported {
                PanoramaARView(model: model).ignoresSafeArea()
                Circle().strokeBorder(.white, lineWidth: 3).frame(width: 64, height: 64).shadow(radius: 4).allowsHitTesting(false)
            } else {
                Text("Этот iPhone не поддерживает съёмку панорам.").foregroundStyle(.white)
            }
            VStack {
                HStack {
                    Button("Отмена") { model.stop(); dismiss() }.font(.headline).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 9).background(.black.opacity(0.45), in: Capsule())
                    Spacer()
                    Text(String(format: "Кадры: %lld из %lld".tr, model.captured, model.total)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 8).background(.black.opacity(0.45), in: Capsule())
                }
                .padding(.horizontal, 16).padding(.top, 8)
                Spacer()
                VStack(spacing: 10) {
                    Text((model.captured < 12
                          ? "Стойте на месте. Наводите круг на светлые точки и задерживайте на секунду — кадр снимется сам."
                          : "Отлично! Снимите точки выше и ниже — или нажмите «Готово».").tr)
                        .font(.footnote.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                        .padding(12).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    if let failed = model.failed { Text(failed).font(.footnote).foregroundStyle(Theme.danger) }
                    Button { model.finish(title: "Панорама".tr + " " + Date().formatted(date: .abbreviated, time: .shortened)) } label: {
                        Text(model.processing ? "Склеиваем…" : "Готово").font(.headline).foregroundStyle(Theme.onAccent)
                            .frame(maxWidth: .infinity).padding(15).background(Theme.accentGradient, in: Capsule())
                    }
                    .disabled(!model.canFinish || model.processing)
                    .opacity(model.canFinish ? 1 : 0.5)
                }
                .padding(16)
            }
            if model.processing {
                VStack(spacing: 12) {
                    ProgressView().tint(Theme.goldLight).controlSize(.large)
                    Text("Склеиваем панораму…").font(.headline).foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.75))
            }
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .onAppear { model.onSaved = { item in onSaved(item); dismiss() } }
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
                    Text(item.title).font(.headline).foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 8).background(.black.opacity(0.45), in: Capsule())
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle())
                    }
                    .accessibilityLabel("Закрыть")
                }
                .padding(.horizontal, 16).padding(.top, 8)
                Spacer()
                Text("Ведите пальцем — смотрите вокруг, щипок — ближе.").font(.caption).foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.4), in: Capsule())
                HStack(spacing: 10) {
                    Button { share = SharedFile(url: named()) } label: {
                        Label("Поделиться 360°", systemImage: "square.and.arrow.up").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 16).padding(.vertical, 12).background(Theme.accentGradient, in: Capsule())
                    }
                    Button { confirmDelete = true } label: {
                        Label("Удалить", systemImage: "trash").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 12).background(.black.opacity(0.45), in: Capsule())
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

/// «Панорама 360°» в разделе фото‑3D: снять и список своих.
struct PanoramaSection: View {
    @State private var items: [PanoramaItem] = []
    @State private var capturing = false
    @State private var opened: PanoramaItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { capturing = true } label: {
                SecondaryActionLabel(title: "Панорама 360°: комната или двор из одной точки", icon: "pano")
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(!ARWorldTrackingConfiguration.isSupported)
            if !items.isEmpty {
                Text("МОИ ПАНОРАМЫ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.gold)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(items) { item in
                            Button { opened = item } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Group {
                                        if let thumb = UIImage(contentsOfFile: PanoramaStore.thumb(item.id).path) { Image(uiImage: thumb).resizable().scaledToFill() }
                                        else { Theme.panelRaised }
                                    }
                                    .frame(width: 200, height: 100).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    Text(item.title).font(.caption).foregroundStyle(Theme.ink).lineLimit(1).frame(width: 200, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .onAppear { items = PanoramaStore.list() }
        .fullScreenCover(isPresented: $capturing) {
            PanoramaCaptureView { item in items = PanoramaStore.list(); opened = item }
        }
        .fullScreenCover(item: $opened) { item in
            PanoramaScreen(item: item) { items = PanoramaStore.list() }
        }
    }
}
