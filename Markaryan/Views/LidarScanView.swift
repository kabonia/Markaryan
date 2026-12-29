import SwiftUI
import ARKit
import RealityKit
import SceneKit
import CoreImage

// MARK: - LiDAR‑скан (как «LiDAR mode» в сканерах): комната, предмет, фасад — 3D‑модель с цветом.
// Перед съёмкой — короткая инструкция; во время — что снято (стены по кругу, пол, потолок), одна понятная подсказка
// «что делать сейчас» (медленнее, ближе, свет), таймер и пауза. Модель — в «Мои 3D‑модели»: правка, замеры, объём,
// экспорт OBJ/STL/PLY/USDZ/GLB, ссылка и AR.

final class LidarScanModel: NSObject, ObservableObject, ARSessionDelegate {
    enum Phase { case intro, scanning, paused, building }

    @Published var phase: Phase = .intro
    @Published var triangles = 0
    @Published var keyframeCount = 0
    @Published var failure: String?
    /// Что мешает прямо сейчас (быстро, близко, темно, мало деталей); nil — всё хорошо.
    @Published var hint: String?
    /// Стены по кругу: доля направлений (по 15°), которые уже сняты с хорошего расстояния, 0…1.
    @Published var walls: Double = 0
    @Published var floorDone = false
    @Published var ceilingDone = false
    @Published var seconds = 0
    var onSaved: ((PhotoScanItem) -> Void)?

    var building: Bool { phase == .building }
    /// Можно собрать модель: сетки хоть немного есть.
    var canFinish: Bool { triangles >= 300 && phase != .building }
    /// Снято всё, что нужно для хорошей модели комнаты.
    var complete: Bool { walls >= 0.85 && floorDone && ceilingDone }

    /// Следующий шаг простыми словами.
    var nextStep: String {
        if walls < 0.85 { return "Медленно идите вдоль стен по кругу и ведите телефон от пола до потолка." }
        if !floorDone { return "Опустите телефон и снимите пол — особенно под мебелью и у стен." }
        if !ceilingDone { return "Поднимите телефон и снимите потолок и верх стен." }
        return "Всё снято. Пройдитесь по углам и местам за мебелью или нажмите «Готово»."
    }

    private weak var view: ARView?
    private var configuration: ARWorldTrackingConfiguration?
    private var keyframes: [LidarKeyframe] = []
    private var lastPose: simd_float4x4?
    private var lastKeyframeTime: TimeInterval = 0
    private var lastCountTime: TimeInterval = 0
    private var lastUITime: TimeInterval = 0
    private var lastFrameTime: TimeInterval?
    private var lastForward: SIMD3<Float>?
    private var lastPosition: SIMD3<Float>?
    private var scanned: TimeInterval = 0
    private var yawBins = [Bool](repeating: false, count: 24)
    private var floorTime: TimeInterval = 0
    private var ceilingTime: TimeInterval = 0
    private let ci = CIContext()
    /// Кадры цвета: 640 точек в ширину, не больше 60 (≈ 85 МБ). Лишние прореживаем, оставляя разнообразие ракурсов.
    private let keyframeWidth = 640
    private let maxKeyframes = 60

    static var supported: Bool { ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) }

    func start(_ view: ARView) {
        self.view = view
        let configuration = ARWorldTrackingConfiguration()
        configuration.sceneReconstruction = .mesh
        configuration.environmentTexturing = .none
        configuration.isLightEstimationEnabled = true
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { configuration.frameSemantics.insert(.sceneDepth) }
        self.configuration = configuration
        view.session.delegate = self
        view.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    func begin() { phase = .scanning; lastFrameTime = nil }

    func pause() {
        guard phase == .scanning else { return }
        phase = .paused
        view?.session.pause()
    }

    /// Продолжить с того же места: ARKit находит, где был, и достраивает ту же сетку.
    func resume() {
        guard phase == .paused, let configuration else { return }
        view?.session.run(configuration)
        lastFrameTime = nil
        lastForward = nil
        lastPosition = nil
        failure = nil
        phase = .scanning
    }

    func stop() { view?.session.pause() }

    /// Сборку отменили (крестик на «Собираем 3D‑модель»): результат фоновой сборки не сохраняется.
    private var buildCancelled = false
    func cancelBuild() { buildCancelled = true }

    /// Есть снятое, которое пропадёт при закрытии.
    var hasCapture: Bool { seconds > 0 || keyframeCount > 0 || triangles > 0 }

    // Звонок или сворачивание — пауза (продолжить можно с того же места); сбой камеры — понятный текст.
    func sessionWasInterrupted(_ session: ARSession) {
        DispatchQueue.main.async { if self.phase == .scanning { self.phase = .paused } }
    }

    /// Есть снятое — камера сначала находит, где остановились: иначе новое ляжет рядом со старым.
    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { hasCapture }
    func sessionInterruptionEnded(_ session: ARSession) {
        DispatchQueue.main.async { if !self.hasCapture, let view = self.view { self.start(view) } }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        let message: String
        if let arError = error as? ARError, arError.code == .cameraUnauthorized {
            message = "Нет доступа к камере. Разрешите камеру для приложения в Настройках iPhone.".tr
        } else {
            message = String(format: "Камера AR остановилась: %@. Нажмите «Продолжить» или закройте скан.".tr, error.localizedDescription)
        }
        DispatchQueue.main.async {
            if self.phase == .scanning { self.phase = .paused }
            self.failure = message
        }
    }

    #if DEBUG
    /// Снимки экрана в симуляторе (без лидара): съёмка в разгаре.
    func showDemo() {
        phase = .scanning; walls = 0.62; floorDone = true; ceilingDone = false; seconds = 84; triangles = 42_000
        hint = "Медленнее — плавно ведите телефон."
    }
    #endif

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard phase == .scanning else { return }
        let now = frame.timestamp
        let dt = lastFrameTime.map { min(0.2, max(0, now - $0)) } ?? 0
        lastFrameTime = now
        var problem: String?
        switch frame.camera.trackingState {
        case .normal: break
        case .limited(.excessiveMotion): problem = "Медленнее — камера не успевает."
        case .limited(.insufficientFeatures): problem = "Мало деталей: включите свет, наведите на мебель и углы."
        case .limited(.relocalizing): problem = "Наведите камеру туда, где снимали до паузы."
        default: problem = "Наведите камеру на комнату и подождите секунду."
        }
        let t = frame.camera.transform
        let forward = simd_normalize(-SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z))
        let position = SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        var turning: Float = 0, moving: Float = 0
        if dt > 0, let lf = lastForward, let lp = lastPosition {
            turning = acosf(max(-1, min(1, simd_dot(lf, forward)))) / Float(dt)
            moving = simd_distance(lp, position) / Float(dt)
        }
        lastForward = forward
        lastPosition = position
        let depth = Self.centerDepth(frame)
        if problem == nil {
            if turning > 1.3 || moving > 1.0 { problem = "Медленнее — плавно ведите телефон." }
            else if let depth, depth < 0.3 { problem = "Слишком близко — отойдите на шаг." }
            else if let depth, depth > 4.5 { problem = "Далеко — подойдите к стенам на 1–3 м." }
            else if let light = frame.lightEstimate?.ambientIntensity, light < 250 { problem = "Темно — включите свет, так цвет будет точнее." }
        }
        guard case .normal = frame.camera.trackingState else { publish(now, problem: problem); return }
        scanned += dt
        // Что снято: направления по кругу (телефон почти горизонтально), пол (вниз), потолок (вверх) — при спокойном
        // движении и с хорошего расстояния (полумрак не мешает считать — только предупреждаем).
        let calm = turning <= 1.3 && moving <= 1.0 && (depth.map { $0 >= 0.3 && $0 <= 4.5 } ?? true)
        if calm {
            let pitch = asinf(max(-1, min(1, forward.y)))
            let yaw = atan2f(forward.x, -forward.z)
            if abs(pitch) < 0.55 {
                let bin = Int(((yaw + .pi) / (2 * .pi) * Float(yawBins.count)).rounded(.down)) % yawBins.count
                yawBins[max(0, bin)] = true
            }
            if pitch < -0.6 { floorTime += dt }
            if pitch > 0.6 { ceilingTime += dt }
        }
        if now - lastCountTime > 0.8 {
            lastCountTime = now
            triangles = frame.anchors.reduce(0) { $0 + (($1 as? ARMeshAnchor)?.geometry.faces.count ?? 0) }
        }
        publish(now, problem: problem)
        let pose = frame.camera.transform
        if let last = lastPose {
            let moved = simd_distance(SIMD3(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z), SIMD3(last.columns.3.x, last.columns.3.y, last.columns.3.z))
            let before = SIMD3(last.columns.2.x, last.columns.2.y, last.columns.2.z), now2 = SIMD3(pose.columns.2.x, pose.columns.2.y, pose.columns.2.z)
            let turned = acos(max(-1, min(1, simd_dot(now2, before))))
            // Смазанный кадр (быстро вращали) для цвета не берём.
            guard now - lastKeyframeTime > 0.35, moved > 0.12 || turned > 0.2, turning < 0.9 else { return }
        }
        capture(frame)
        lastPose = pose
        lastKeyframeTime = now
    }

    /// Обновить экран не чаще 5 раз в секунду (иначе SwiftUI перерисовывает всё 60 раз в секунду).
    private func publish(_ now: TimeInterval, problem: String?) {
        guard now - lastUITime > 0.2 else { return }
        lastUITime = now
        if hint != problem { hint = problem }
        let covered = Double(yawBins.filter { $0 }.count) / Double(yawBins.count)
        if abs(covered - walls) > 0.001 { walls = covered }
        if floorTime > 2.5 && !floorDone { floorDone = true; DispatchQueue.main.async { Haptics.tap() } }
        if ceilingTime > 2.5 && !ceilingDone { ceilingDone = true; DispatchQueue.main.async { Haptics.tap() } }
        let whole = Int(scanned)
        if whole != seconds { seconds = whole }
    }

    /// Расстояние до того, что в центре кадра (лидар), м.
    private static func centerDepth(_ frame: ARFrame) -> Float? {
        guard let map = frame.sceneDepth?.depthMap else { return nil }
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
        guard let base = CVPixelBufferGetBaseAddress(map), w > 8, h > 8 else { return nil }
        var values: [Float] = []
        for y in stride(from: h / 2 - 3, through: h / 2 + 3, by: 3) {
            for x in stride(from: w / 2 - 3, through: w / 2 + 3, by: 3) {
                let d = base.load(fromByteOffset: y * row + x * 4, as: Float32.self)
                if d > 0, d.isFinite { values.append(d) }
            }
        }
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }

    /// Кадр для цвета: картинка 640 точек в ширину, глубина лидара, оптика и положение камеры.
    private func capture(_ frame: ARFrame) {
        let buffer = frame.capturedImage
        let sw = CVPixelBufferGetWidth(buffer), sh = CVPixelBufferGetHeight(buffer)
        guard sw > 0, sh > 0 else { return }
        let w = keyframeWidth, h = max(1, Int((Double(sh) / Double(sw) * Double(keyframeWidth)).rounded()))
        let sx = CGFloat(w) / CGFloat(sw), sy = CGFloat(h) / CGFloat(sh)
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        guard let cg = ci.createCGImage(image, from: CGRect(x: 0, y: 0, width: w, height: h)),
              let rgba = PictureBytes.rgba(cg, width: w, height: h) else { return }
        var depth: [Float] = [], dw = 0, dh = 0
        if let map = frame.sceneDepth?.depthMap ?? frame.smoothedSceneDepth?.depthMap {
            CVPixelBufferLockBaseAddress(map, .readOnly)
            dw = CVPixelBufferGetWidth(map); dh = CVPixelBufferGetHeight(map)
            let row = CVPixelBufferGetBytesPerRow(map)
            if let base = CVPixelBufferGetBaseAddress(map) {
                depth.reserveCapacity(dw * dh)
                for y in 0..<dh { for x in 0..<dw { depth.append(base.load(fromByteOffset: y * row + x * 4, as: Float32.self)) } }
            }
            CVPixelBufferUnlockBaseAddress(map, .readOnly)
        }
        let k = frame.camera.intrinsics
        let t = frame.camera.transform
        keyframes.append(LidarKeyframe(width: w, height: h, rgba: rgba, depthWidth: dw, depthHeight: dh, depth: depth.count == dw * dh ? depth : [],
                                       fx: k[0][0] * Float(sx), fy: k[1][1] * Float(sy), cx: k[2][0] * Float(sx), cy: k[2][1] * Float(sy),
                                       cameraToWorld: Self.flat(t)))
        if keyframes.count > maxKeyframes {
            // Прореживание: каждый второй из старшей половины.
            let half = keyframes.count / 2
            keyframes = keyframes.prefix(half).enumerated().filter { $0.offset % 2 == 0 }.map(\.element) + keyframes.suffix(keyframes.count - half)
        }
        keyframeCount = keyframes.count
    }

    static func flat(_ m: simd_float4x4) -> [Float] {
        [m.columns.0.x, m.columns.0.y, m.columns.0.z, m.columns.0.w, m.columns.1.x, m.columns.1.y, m.columns.1.z, m.columns.1.w,
         m.columns.2.x, m.columns.2.y, m.columns.2.z, m.columns.2.w, m.columns.3.x, m.columns.3.y, m.columns.3.z, m.columns.3.w]
    }

    /// Кусок сетки ARKit → вершины, нормали, треугольники и положение.
    static func chunk(_ anchor: ARMeshAnchor) -> LidarChunk {
        let geometry = anchor.geometry
        func points(_ source: ARGeometrySource) -> [SIMD3<Float>] {
            let base = source.buffer.contents().advanced(by: source.offset)
            return (0..<source.count).map { i in
                let p = base.advanced(by: i * source.stride)
                return SIMD3(p.load(as: Float.self), p.load(fromByteOffset: 4, as: Float.self), p.load(fromByteOffset: 8, as: Float.self))
            }
        }
        let faces = geometry.faces
        let count = faces.count * faces.indexCountPerPrimitive
        let raw = faces.buffer.contents()
        let indices: [UInt32] = (0..<count).map { i in
            faces.bytesPerIndex == 2 ? UInt32(raw.load(fromByteOffset: i * 2, as: UInt16.self)) : raw.load(fromByteOffset: i * 4, as: UInt32.self)
        }
        // Класс каждого треугольника (стол, сиденье, стена…) — если сессия строит сетку с классами.
        var classes: [UInt8] = []
        if let source = geometry.classification, source.count == faces.count, source.stride > 0 {
            let base = source.buffer.contents().advanced(by: source.offset)
            classes = (0..<source.count).map { base.load(fromByteOffset: $0 * source.stride, as: UInt8.self) }
        }
        return LidarChunk(vertices: points(geometry.vertices), normals: points(geometry.normals), faces: indices, transform: flat(anchor.transform),
                          classes: classes)
    }

    /// Модель SceneKit с цветом в текстуре: у каждого треугольника — своя клетка в общей картинке. Есть клетки
    /// из кадров (`mesh.texels`) — берём их (чётко), нет — цвета вершин плавно внутри. Пол — на нуле, середина — в начале координат.
    static func scene(_ mesh: LidarMesh) -> SCNScene {
        var lower = SIMD3<Float>(repeating: .greatestFiniteMagnitude), upper = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for p in mesh.positions { lower = simd_min(lower, p); upper = simd_max(upper, p) }
        let shift = SIMD3<Float>(-(lower.x + upper.x) / 2, -lower.y, -(lower.z + upper.z) / 2)
        let scene = SCNScene()
        let node = SCNNode(geometry: geometry(mesh, shift: shift))
        node.name = "lidar-scan"
        scene.rootNode.addChildNode(node)
        return scene
    }

    /// Геометрия сетки с цветом в текстуре (клетка на треугольник). `shift` — сдвиг всех точек; `lit` — материал
    /// с освещением сцены; без него цвет остаётся таким, как на кадрах (3D‑модель комнаты «как есть»).
    static func geometry(_ mesh: LidarMesh, shift: SIMD3<Float> = SIMD3<Float>(0, 0, 0), lit: Bool = true) -> SCNGeometry {
        let count = mesh.indices.count / 3
        let textured = mesh.cell >= 2 && mesh.texels.count >= count * mesh.cell * mesh.cell * 3
        let cell = textured ? mesh.cell : 4
        var side = 256
        while (side / cell) * (side / cell) < count && side < 8192 { side *= 2 }
        let perRow = side / cell
        var pixels = [UInt8](repeating: 180, count: side * side * 4)
        var positions: [SCNVector3] = [], normals: [SCNVector3] = [], coords: [CGPoint] = []
        positions.reserveCapacity(count * 3); normals.reserveCapacity(count * 3); coords.reserveCapacity(count * 3)
        let far = Float(cell) - 0.5
        let corners: [(Float, Float)] = [(0.5, 0.5), (far, 0.5), (0.5, far)]
        for t in 0..<min(count, perRow * perRow) {
            let ids = [Int(mesh.indices[t * 3]), Int(mesh.indices[t * 3 + 1]), Int(mesh.indices[t * 3 + 2])]
            let px = (t % perRow) * cell, py = (t / perRow) * cell
            for (k, i) in ids.enumerated() {
                let p = mesh.positions[i] + shift, n = mesh.normals[i]
                positions.append(SCNVector3(p.x, p.y, p.z))
                normals.append(SCNVector3(n.x, n.y, n.z))
                coords.append(CGPoint(x: (CGFloat(px) + CGFloat(corners[k].0)) / CGFloat(side), y: (CGFloat(py) + CGFloat(corners[k].1)) / CGFloat(side)))
            }
            if textured {
                for j in 0..<cell {
                    for i in 0..<cell {
                        let src = ((t * cell + j) * cell + i) * 3
                        let o = ((py + j) * side + px + i) * 4
                        pixels[o] = mesh.texels[src]; pixels[o + 1] = mesh.texels[src + 1]; pixels[o + 2] = mesh.texels[src + 2]; pixels[o + 3] = 255
                    }
                }
                continue
            }
            // Клетка: цвет в каждой точке — по весам трёх углов (за пределами треугольника — ближайший край).
            let a = mesh.colors.indices.contains(ids[0]) ? mesh.colors[ids[0]] : SIMD3<Float>(repeating: 0.72)
            let b = mesh.colors.indices.contains(ids[1]) ? mesh.colors[ids[1]] : SIMD3<Float>(repeating: 0.72)
            let c = mesh.colors.indices.contains(ids[2]) ? mesh.colors[ids[2]] : SIMD3<Float>(repeating: 0.72)
            for j in 0..<cell {
                for i in 0..<cell {
                    let u = max(0, min(1, Float(i) / Float(cell - 1))), v = max(0, min(1, Float(j) / Float(cell - 1)))
                    var wa = 1 - u - v, wb = u, wc = v
                    if wa < 0 { let sum = wb + wc; wb /= sum; wc /= sum; wa = 0 }
                    let color = a * wa + b * wb + c * wc
                    let o = ((py + j) * side + px + i) * 4
                    pixels[o] = UInt8(max(0, min(255, color.x * 255)))
                    pixels[o + 1] = UInt8(max(0, min(255, color.y * 255)))
                    pixels[o + 2] = UInt8(max(0, min(255, color.z * 255)))
                    pixels[o + 3] = 255
                }
            }
        }
        let image: UIImage? = pixels.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage().map { UIImage(cgImage: $0) }
        }
        let indices = (0..<Int32(positions.count)).map { $0 }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals),
                                             SCNGeometrySource(textureCoordinates: coords)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let material = SCNMaterial()
        material.lightingModel = lit ? .physicallyBased : .constant
        material.diffuse.contents = image ?? UIColor.lightGray
        material.diffuse.mipFilter = .linear
        material.roughness.contents = 0.9
        material.isDoubleSided = true
        geometry.materials = [material]
        return geometry
    }

    /// Собрать модель с цветом и сохранить в «Мои 3D‑модели».
    @MainActor func finish(title: String) {
        guard phase != .building, let frame = view?.session.currentFrame else { return }
        phase = .building
        buildCancelled = false
        failure = nil
        view?.session.pause()
        let chunks = frame.anchors.compactMap { $0 as? ARMeshAnchor }.map(Self.chunk)
        let keyframes = self.keyframes
        let item = PhotoScanItem(id: UUID(), title: title, area: true, createdAt: Date())
        let url = PhotoScanStore.model(item.id)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Мусор (клочки от рук, людей, отражений) — прочь; цвет — точками внутри каждого треугольника.
            let mesh = LidarMesher.build(chunks: chunks, keyframes: keyframes, minIsland: 150, cell: nil)
            let saved = mesh.triangleCount > 0 && Self.scene(mesh).write(to: url, options: nil, delegate: nil, progressHandler: nil)
            DispatchQueue.main.async {
                guard let self else { return }
                if self.buildCancelled {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                if saved {
                    PhotoScanStore.save(item)
                    Haptics.success()
                    self.onSaved?(item)
                } else {
                    self.failure = "Сетки мало — обойдите комнату или предмет медленнее и нажмите «Готово» ещё раз.".tr
                    self.phase = .paused
                }
            }
        }
    }
}

struct LidarARView: UIViewRepresentable {
    let model: LidarScanModel
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        // Сетка лидара поверх камеры: видно, что уже снято.
        view.debugOptions.insert(.showSceneUnderstanding)
        view.renderOptions.insert(.disableMotionBlur)
        model.start(view)
        return view
    }
    func updateUIView(_ view: ARView, context: Context) {}
    static func dismantleUIView(_ view: ARView, coordinator: ()) { view.session.pause() }
}

struct LidarScanView: View {
    var onSaved: (PhotoScanItem) -> Void
    /// Для снимков экрана: показать съёмку в разгаре.
    var demo = false
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = LidarScanModel()
    @StateObject private var buzz = ScanBuzz()
    @State private var confirmEarly = false
    @State private var showGuide = false
    /// Закрыть посреди съёмки — снятое пропадёт: спросить.
    @State private var confirmClose = false

    private var title: String {
        // Имя новой модели; уже сохранённые («LiDAR‑скан …») не переименовываем.
        String(format: "Быстрый скан %@".tr, Date().formatted(date: .abbreviated, time: .shortened))
    }

    var body: some View {
        ZStack {
            if LidarScanModel.supported { LidarARView(model: model).ignoresSafeArea().hidesAssistantOrb() } else { Color(white: 0.2).ignoresSafeArea() }
            if model.phase == .intro {
                intro.transition(.opacity)
            } else {
                scanning.transition(.opacity)
            }
            if model.building {
                VStack(spacing: 14) {
                    ProgressView().tint(Theme.fill).controlSize(.large)
                    Text("Собираем 3D‑модель с цветом…").font(.headline).foregroundStyle(.white)
                    Text("Обычно до минуты. Не закрывайте приложение.").font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.85))
                    Button {
                        model.cancelBuild()
                        model.stop()
                        dismiss()
                    } label: {
                        Text("Отменить и выйти").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .glassSurface(in: MaketPlate(), tone: .dark)
                    }
                    .buttonStyle(.pressScale)
                }
                .padding(28)
                .glassCard(radius: 28, tone: .dark)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.heroShade.ignoresSafeArea())
                .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.88), value: model.phase)
        .sheet(isPresented: $showGuide) { ScanGuideHelpSheet(kind: .mesh, hasLiDAR: LidarScanModel.supported) }
        .onAppear {
            // Экран не гаснет посреди скана.
            UIApplication.shared.isIdleTimerDisabled = true
            model.onSaved = { item in
                onSaved(item)
                dismiss()
            }
            #if DEBUG
            if demo { model.showDemo() }
            #endif
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .holdsScreen(model.hasCapture)
        .confirmationDialog("Закрыть скан? Снятое не сохранится.", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Закрыть", role: .destructive) { model.stop(); dismiss() }
            Button("Продолжить съёмку", role: .cancel) {}
        }
        .confirmationDialog("Снято не всё", isPresented: $confirmEarly, titleVisibility: .visible) {
            Button("Собрать модель сейчас") { model.finish(title: title) }
            Button("Продолжить съёмку", role: .cancel) {}
        } message: {
            Text(earlyMessage)
        }
    }

    /// Текст вопроса «Снято не всё»: что не снято и подсказка для предмета или фасада.
    private var earlyMessage: String {
        let walls: Int = Int((model.walls * 100).rounded())
        let floor: String = model.floorDone ? "" : ", пол — нет".tr
        let ceiling: String = model.ceilingDone ? "" : ", потолок — нет".tr
        let missing: String = String(format: "Стены сняты на %lld %%%@%@. Модель будет с дырами в этих местах.".tr, walls, floor, ceiling)
        return missing + "\n\n" + "Снимаете не комнату, а предмет или фасад? Тогда пол и потолок не нужны — собирайте модель.".tr
    }

    // MARK: Инструкция перед съёмкой

    private var intro: some View {
        ScanGuideView(kind: .mesh, hasLiDAR: LidarScanModel.supported, onClose: { model.stop(); dismiss() },
                      onStart: { model.begin() }, onManual: nil) {
            HStack(alignment: .top, spacing: 14) {
                GradientIconTile("square.dashed", palette: .slate, size: 42)
                Text("Нужен план с размерами стен, окон и дверей — это «Скан комнаты». Здесь получится только 3D‑модель как есть.")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
        }
    }

    // MARK: Съёмка

    /// Сколько снято: стены — 70 %, пол и потолок — по 15 %.
    private var progress: Double {
        min(1, model.walls) * 0.7 + (model.floorDone ? 0.15 : 0) + (model.ceilingDone ? 0.15 : 0)
    }

    private var scanning: some View {
        VStack(spacing: 12) {
            ScanHUDTopBar(title: model.phase == .paused ? "Пауза" : "Быстрый скан",
                          subtitle: String(format: "%lld:%02lld · снято %lld%%".tr, model.seconds / 60, model.seconds % 60, Int((progress * 100).rounded())),
                          recording: model.phase == .scanning, progress: progress, onClose: { closeScan() }) {
                CircleGlassButton("questionmark", label: "Как пользоваться", tone: .dark) { showGuide = true }
            }
            if let hint = model.hint, model.phase == .scanning {
                ScanCoachPill(text: hint, icon: "exclamationmark", warning: true).transition(.move(edge: .top).combined(with: .opacity))
            } else {
                ScanCoachPill(text: coachText, icon: model.complete ? "checkmark" : "arrow.right")
                    .transition(.opacity)
            }
            Spacer()
            if let failure = model.failure {
                Text(failure).font(.footnote.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Theme.Day.danger, in: MaketPlate())
            }
            HStack(spacing: 8) {
                ScanPercentChip(title: "Стены", value: model.walls, icon: "square.grid.3x3.fill")
                doneChip("Пол", done: model.floorDone, icon: "arrow.down.to.line")
                doneChip("Потолок", done: model.ceilingDone, icon: "arrow.up.to.line")
                Spacer(minLength: 0)
            }
            HStack(alignment: .bottom, spacing: 12) {
                ScanMapCard {
                    ProgressRing(progress: progress, size: 84, lineWidth: 6, caption: "снято", onPhoto: true)
                        .padding(6)
                }
                Spacer()
                ScanShutterButton(title: "Готово", dimmed: !model.canFinish) {
                    if model.complete { model.finish(title: title) } else { confirmEarly = true }
                }
                .disabled(!model.canFinish)
            }
            HStack(spacing: 10) {
                ScanHUDButton(title: model.phase == .paused ? "Продолжить" : "Пауза", icon: model.phase == .paused ? "play.fill" : "pause.fill",
                              highlighted: model.phase == .paused) {
                    if model.phase == .paused { model.resume() } else { model.pause() }
                }
                .disabled(model.building)
                ScanHUDButton(title: "Как снимать", icon: "lightbulb") { showGuide = true }
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 8)
        .readableWidth(620)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.hint)
        .onChange(of: model.hint) { _, hint in if let hint, model.phase == .scanning { buzz.feel(hint, warning: true) } }
        .onChange(of: model.complete) { _, whole in if whole { buzz.feel("готово", warning: false, done: true) } }
    }

    /// Что делать сейчас. Пока снято мало, «Готово» серая — говорим почему.
    private var coachText: String {
        if model.phase == .paused { return "Пауза. Продолжите с того же места — наведите камеру туда, где снимали." }
        // Первые секунды — сама инструкция, потом, если «Готово» всё ещё серая, — причина.
        if !model.canFinish && !model.building && model.seconds >= 6 { return "Снято пока мало — поводите камерой ещё немного, и «Готово» включится." }
        return model.nextStep
    }

    private func closeScan() {
        if model.hasCapture { confirmClose = true } else { model.stop(); dismiss() }
    }

    private func doneChip(_ title: String, done: Bool, icon: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: done ? "checkmark" : icon).font(.caption.weight(.semibold)).foregroundStyle(done ? Theme.onAccent : Theme.onScene)
                .frame(width: 26, height: 26)
                .background(done ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.white.opacity(0.2)), in: MaketPlate())
                .symbolEffect(.bounce, value: done)
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
        }
        .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 6)
        .glassSurface(in: MaketPlate(), tone: .dark)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(done ? "Снят" : "Ещё нет"))
    }
}
