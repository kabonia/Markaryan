import UIKit
import SceneKit
import Metal
import simd

// MARK: - Зритель «Живого рендера 360°» v2: рендер — только из своей точки, переход между точками — по точной глубине
//
// В точке: шесть граней куба на плоскостях вокруг глаза (10 м, 20 × 20 м — ровно 90° каждая, оси `CubeStitch`),
// без света, без глубины, рисуются первыми. 3D камера зрителя на это время не видит (маска категорий камеры),
// эффекты камеры выключены — фото показывается как есть, без растяжек.
// Переход A → B: копии 3D (своими материалами с шейдером) красятся панорамами A и B — пиксель берётся из той
// панорамы, откуда он виден (по точной глубине), а камера плавно едет от A к B. Затем — снова куб, уже B.

@MainActor final class Live360Viewer {
    /// Бит категории узлов зрителя (небо куба, кольца, копии перехода): только их видит камера в режиме 360°.
    nonisolated static let overlayBit = 1 << 19
    /// Плоскости куба: 10 м от глаза, 20 м сторона — 90° каждая.
    nonisolated static let skyDistance: Float = 10

    let scene: SCNScene
    let camera: SCNNode
    let nodes: [SCNNode]
    private(set) var current: Live360Cube?
    var isActive: Bool { saved != nil }
    /// Объектив сцены сейчас у зрителя: фото показывается как есть. На время снимка сцены (`liveScene`) он его возвращает.
    var holdsCamera: Bool { isActive && !suspended }
    private var suspended = false
    /// Идёт переход между точками.
    var isHopping: Bool { hopState != nil }

    private let overlay = SCNNode()
    private let skybox = SCNNode()
    private var planes: [SCNNode] = []
    /// Куб поверх копий перехода: в начале перехода — точка A, в конце — точка B, плавно растворяется и проявляется.
    /// Копии красятся панорамой (2048 × 1024 — мягче граней 1536 px), и без этого в начале и в конце перехода
    /// картинка заметно «мылится» и снова становится резкой.
    private let frontSky = SCNNode()
    private var frontPlanes: [SCNNode] = []
    /// Панорама куба, чьи грани сейчас на плоскостях `frontSky` (слабая ссылка: освобождённая читается как nil, и новый
    /// куб на её адресе не примется за прежний — как было бы с `ObjectIdentifier`).
    private weak var frontPano: UIImage?
    private let rings = SCNNode()
    private var hopRoot: SCNNode?
    private var hopMaterials: [SCNMaterial] = []
    private var hopState: Hop?
    private var textureCache: [(id: ObjectIdentifier, pano: SCNMaterialProperty, depth: SCNMaterialProperty)] = []
    private let device = MTLCreateSystemDefaultDevice()
    private var saved: CameraState?

    private struct Hop {
        let from: Live360Cube
        let to: Live360Cube
        /// Путь камеры: глаз A, точки в проёме двери (если по прямой — сквозь стену), глаз B.
        let path: [SIMD3<Float>]
        let yaw: Float
        let pitch: Float
        let endYaw: Float
        let turn: Bool
        /// Небо куба уже переключено на точку B (с середины перехода).
        var swapped = false

        var length: Float { zip(path, path.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } }

        /// Точка пути на доле `s` (0…1) его длины.
        func position(_ s: Float) -> SIMD3<Float> {
            guard path.count > 1 else { return path.first ?? to.eye }
            var left = max(0, min(1, s)) * length
            for (a, b) in zip(path, path.dropFirst()) {
                let piece = simd_distance(a, b)
                if left <= piece, piece > 1e-6 { return a + (b - a) * (left / piece) }
                left -= piece
            }
            return path[path.count - 1]
        }
    }

    /// Доля перехода, за которую куб A растворяется в начале (и куб B проявляется в конце).
    nonisolated static let crossFade = 0.2

    /// Камера до входа в 360°: положение, ограничения и эффекты (всё возвращается при выходе).
    private struct CameraState {
        var transform: simd_float4x4
        var constraints: [SCNConstraint]?
        var hdr = false
        var ssao: CGFloat = 0
        var bloom: CGFloat = 0
        var vignetting: CGFloat = 0
        var grading: Any?
        var motionBlur: CGFloat = 0
        var depthOfField = false
        var mask = -1
        var fringe: CGFloat = 0
        var grain: CGFloat = 0
        var saturation: CGFloat = 1
        var contrast: CGFloat = 0

        init(_ node: SCNNode) {
            transform = node.simdWorldTransform
            constraints = node.constraints
            guard let c = node.camera else { return }
            hdr = c.wantsHDR
            ssao = c.screenSpaceAmbientOcclusionIntensity
            bloom = c.bloomIntensity
            vignetting = c.vignettingIntensity
            grading = c.colorGrading.contents
            motionBlur = c.motionBlurIntensity
            depthOfField = c.wantsDepthOfField
            mask = c.categoryBitMask
            fringe = c.colorFringeStrength
            grain = c.grainIntensity
            saturation = c.saturation
            contrast = c.contrast
        }

        /// Эффекты камеры — как были (положение не трогаем).
        func applySettings(to node: SCNNode) {
            guard let c = node.camera else { return }
            c.wantsHDR = hdr
            c.screenSpaceAmbientOcclusionIntensity = ssao
            c.bloomIntensity = bloom
            c.vignettingIntensity = vignetting
            c.colorGrading.contents = grading
            c.motionBlurIntensity = motionBlur
            c.wantsDepthOfField = depthOfField
            c.categoryBitMask = mask
            c.colorFringeStrength = fringe
            c.grainIntensity = grain
            c.saturation = saturation
            c.contrast = contrast
        }

        /// Режим зрителя: фото как есть — без HDR, затенения, свечения, виньетки и цветокоррекции; видны только узлы 360°.
        static func viewer(_ node: SCNNode) {
            guard let c = node.camera else { return }
            c.wantsHDR = false
            c.screenSpaceAmbientOcclusionIntensity = 0
            c.bloomIntensity = 0
            c.vignettingIntensity = 0
            c.colorGrading.contents = nil
            c.motionBlurIntensity = 0
            c.wantsDepthOfField = false
            c.colorFringeStrength = 0
            c.grainIntensity = 0
            c.saturation = 1
            c.contrast = 0
            c.categoryBitMask = Live360Viewer.overlayBit
        }
    }

    init(scene: SCNScene, camera: SCNNode, nodes: [SCNNode]) {
        self.scene = scene
        self.camera = camera
        self.nodes = nodes
        overlay.name = "live360Overlay"
        overlay.isHidden = true
        skybox.name = "live360Sky"
        rings.name = "live360Rings"
        overlay.addChildNode(skybox)
        overlay.addChildNode(rings)
        frontSky.name = "live360FrontSky"
        frontSky.isHidden = true
        overlay.addChildNode(frontSky)
        for face in 0..<6 {
            let b = Self.axes(face)
            for front in [false, true] {
                let plane = SCNPlane(width: CGFloat(2 * Self.skyDistance), height: CGFloat(2 * Self.skyDistance))
                plane.materials = [front ? Self.frontMaterial() : Self.skyMaterial()]
                let node = SCNNode(geometry: plane)
                node.name = (front ? "live360Front-" : "live360Face-") + "\(face)"
                node.simdPosition = b.forward * Self.skyDistance
                node.simdOrientation = simd_quatf(simd_float3x3(columns: (b.right, b.up, -b.forward)))
                // Небо — первым (за копиями), куб поверх — последним (над копиями и кольцами).
                node.renderingOrder = front ? 200 : -100
                node.castsShadow = false
                node.categoryBitMask = Self.overlayBit
                if front {
                    frontSky.addChildNode(node)
                    frontPlanes.append(node)
                } else {
                    skybox.addChildNode(node)
                    planes.append(node)
                }
            }
        }
        scene.rootNode.addChildNode(overlay)
    }

    /// Оси грани `CubeStitch.basis` во Float.
    nonisolated static func axes(_ face: Int) -> (forward: SIMD3<Float>, up: SIMD3<Float>, right: SIMD3<Float>) {
        let b = CubeStitch.basis(face)
        func f(_ v: SIMD3<Double>) -> SIMD3<Float> { SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)) }
        return (f(b.forward), f(b.up), f(b.right))
    }

    private static func skyMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        m.diffuse.mipFilter = .linear
        m.diffuse.minificationFilter = .linear
        m.diffuse.magnificationFilter = .linear
        m.diffuse.wrapS = .clamp
        m.diffuse.wrapT = .clamp
        m.readsFromDepthBuffer = false
        m.writesToDepthBuffer = false
        m.isDoubleSided = false
        // Цвет — ровно пиксель фото (без формулы освещения).
        m.shaderModifiers = [.fragment: "_output.color = float4(_surface.diffuse.rgb, 1.0);"]
        return m
    }

    /// Грань куба поверх копий перехода: тот же пиксель фото, с прозрачностью `fade` (1 — как куб в точке).
    private static func frontMaterial() -> SCNMaterial {
        let m = skyMaterial()
        m.blendMode = .alpha
        m.shaderModifiers = [.fragment: """
        #pragma arguments
        float fade;
        #pragma transparent
        #pragma body
        float live360Fade = clamp(fade, 0.0, 1.0);
        _output.color = float4(_surface.diffuse.rgb * live360Fade, live360Fade);
        """]
        m.setValue(NSNumber(value: Float(1)), forKey: "fade")
        return m
    }

    /// Куб поверх копий: грани куба `cube` с прозрачностью `fade`; 0 — спрятан.
    private func setFront(_ cube: Live360Cube?, fade: Float) {
        guard let cube, fade > 0.001 else { frontSky.isHidden = true; return }
        frontSky.isHidden = false
        frontSky.simdPosition = camera.simdWorldPosition
        // Грани меняются только при смене куба (каждый кадр перехода — лишь прозрачность).
        if frontPano !== cube.pano {
            frontPano = cube.pano
            for (k, plane) in frontPlanes.enumerated() {
                plane.geometry?.firstMaterial?.diffuse.contents = cube.faces.indices.contains(k) ? cube.faces[k] : UIColor.black
            }
        }
        let value = NSNumber(value: min(1, fade))
        for plane in frontPlanes { plane.geometry?.firstMaterial?.setValue(value, forKey: "fade") }
    }

    // MARK: Снимки при открытом зрителе

    private final class Entry { weak var viewer: Live360Viewer?; init(_ viewer: Live360Viewer) { self.viewer = viewer } }
    private static var registry: [ObjectIdentifier: Entry] = [:]

    /// Снимок сцены (эскиз, грани куба), пока открыт зритель 360°: на это время — обычная камера и 3D, без неба куба,
    /// колец и копий перехода. Всё синхронно — на экран промежуточное состояние не попадает.
    static func liveScene<T>(_ scene: SCNScene, _ body: () throws -> T) rethrows -> T {
        guard let viewer = registry[ObjectIdentifier(scene)]?.viewer, viewer.isActive else { return try body() }
        let resume = viewer.suspend()
        defer { resume() }
        return try body()
    }

    private func suspend() -> () -> Void {
        guard let saved else { return {} }
        let live = CameraState(camera)
        let overlayHidden = overlay.isHidden
        overlay.isHidden = true
        saved.applySettings(to: camera)
        suspended = true
        return { [weak self] in
            guard let self, self.isActive else { return }
            self.suspended = false
            live.applySettings(to: self.camera)
            self.overlay.isHidden = overlayHidden
        }
    }

    // MARK: Показ точки

    /// Показать куб из его точки: камера встаёт в глаз точки, взгляд (поворот и наклон) остаётся прежним.
    func show(_ cube: Live360Cube) {
        if saved == nil { enter() }
        current = cube
        for (k, plane) in planes.enumerated() {
            plane.geometry?.firstMaterial?.diffuse.contents = cube.faces.indices.contains(k) ? cube.faces[k] : UIColor.black
        }
        skybox.simdPosition = cube.eye
        skybox.isHidden = false
        hopRoot?.isHidden = true
        setFront(nil, fade: 0)
        rings.isHidden = false
        overlay.isHidden = false
        camera.simdWorldPosition = cube.eye
    }

    private func enter() {
        saved = CameraState(camera)
        Self.registry[ObjectIdentifier(scene)] = Entry(self)
        camera.constraints = nil
        CameraState.viewer(camera)
    }

    /// Выйти: камера, её эффекты и видимость 3D — как до входа.
    func exit() {
        guard let saved else { return }
        hopState = nil
        overlay.isHidden = true
        hopRoot?.isHidden = true
        setFront(nil, fade: 0)
        frontPano = nil
        for plane in frontPlanes { plane.geometry?.firstMaterial?.diffuse.contents = UIColor.black }
        saved.applySettings(to: camera)
        camera.simdWorldTransform = saved.transform
        camera.constraints = saved.constraints
        self.saved = nil
        current = nil
        for plane in planes { plane.geometry?.firstMaterial?.diffuse.contents = UIColor.black }
        if Self.registry[ObjectIdentifier(scene)]?.viewer === self { Self.registry[ObjectIdentifier(scene)] = nil }
    }

    /// Сцена перестроена (другие узлы, дизайн/как сейчас): копии перехода собрать заново.
    func invalidate() {
        hopRoot?.removeFromParentNode()
        hopRoot = nil
        hopMaterials = []
    }

    /// Зритель больше не нужен (сцена остаётся): выйти, убрать копии перехода, текстуры панорам и весь свой слой
    /// (небо куба, кольца) из сцены — иначе спрятанный слой с панорамами и глубиной висел бы в сцене, а следующий
    /// зритель добавил бы ещё один.
    func dispose() {
        exit()
        hopState = nil
        invalidate()
        textureCache.removeAll()
        for plane in planes + frontPlanes { plane.geometry?.firstMaterial?.diffuse.contents = UIColor.black }
        frontPano = nil
        current = nil
        overlay.removeFromParentNode()
    }

    // MARK: Кольца переходов

    /// Золотые кольца на полу у соседних точек (по прямой видимости): «hotspot-<номер>».
    func setHotspots(_ spots: [(index: Int, position: SIMD3<Float>)]) {
        for child in rings.childNodes { child.removeFromParentNode() }
        for spot in spots {
            let ring = Self.ring()
            ring.name = "hotspot-\(spot.index)"
            ring.simdPosition = spot.position
            rings.addChildNode(ring)
        }
    }

    /// Номер точки, если узел — кольцо перехода (или его часть).
    nonisolated static func hotspot(of node: SCNNode) -> Int? {
        var current: SCNNode? = node
        while let item = current {
            if let name = item.name, name.hasPrefix("hotspot-"), let index = Int(name.dropFirst("hotspot-".count)) { return index }
            current = item.parent
        }
        return nil
    }

    private static func ring() -> SCNNode {
        let gold = SCNMaterial()
        gold.lightingModel = .constant
        gold.diffuse.contents = Brand.markFill
        gold.readsFromDepthBuffer = false
        let torus = SCNTorus(ringRadius: 0.3, pipeRadius: 0.024)
        torus.materials = [gold]
        let node = SCNNode()
        let ringNode = SCNNode(geometry: torus)
        ringNode.runAction(.repeatForever(.sequence([.scale(to: 1.12, duration: 0.9), .scale(to: 1.0, duration: 0.9)])))
        node.addChildNode(ringNode)
        // Полупрозрачный диск внутри — крупная цель для пальца.
        let fill = SCNMaterial()
        fill.lightingModel = .constant
        fill.diffuse.contents = UIColor(red: 0.94, green: 0.83, blue: 0.56, alpha: 1)
        fill.transparency = 0.22
        fill.readsFromDepthBuffer = false
        fill.writesToDepthBuffer = false
        let disc = SCNCylinder(radius: 0.3, height: 0.004)
        disc.materials = [fill]
        node.addChildNode(SCNNode(geometry: disc))
        node.enumerateHierarchy { child, _ in
            child.categoryBitMask = overlayBit
            child.renderingOrder = 10
            child.castsShadow = false
        }
        return node
    }

    // MARK: Переход между точками

    /// Переход к кубу `cube`: камера едет от точки к точке (0,35 с + 0,22 с на метр, не дольше 1,2 с).
    func hop(to cube: Live360Cube, duration: TimeInterval? = nil) async {
        await hop(to: cube, duration: duration, turn: false)
    }

    /// То же; `turn` — по пути развернуться к точке B (переход через дверь); `via` — точки пути между глазами
    /// (проём двери: по прямой камера прошла бы сквозь стену).
    func hop(to cube: Live360Cube, duration: TimeInterval? = nil, turn: Bool, via: [SIMD3<Float>] = []) async {
        guard isActive, let from = current, from.id != cube.id || from.eye != cube.eye else { show(cube); return }
        let path = [from.eye] + via + [cube.eye]
        let length = Double(zip(path, path.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) })
        let time = max(0.05, duration ?? min(1.2, 0.35 + 0.22 * length))
        guard beginHop(to: cube, turn: turn, via: via) else { show(cube); return }
        let start = CACurrentMediaTime()
        while hopState != nil {
            let t = min(1, (CACurrentMediaTime() - start) / time)
            setHop(progress: t)
            if t >= 1 { break }
            try? await Task.sleep(nanoseconds: 8_000_000)
        }
        if hopState != nil { endHop() }
    }

    /// Начать переход (для проверок — по шагам): копии 3D с панорамами A и B видны, поверх них — куб A (растворяется).
    @discardableResult
    func beginHop(to cube: Live360Cube, turn: Bool = false, via: [SIMD3<Float>] = []) -> Bool {
        guard isActive, let from = current, let device else { return false }
        buildHopRoot()
        guard let root = hopRoot, !hopMaterials.isEmpty,
              let a = textures(for: from, device: device), let b = textures(for: cube, device: device) else { return false }
        for m in hopMaterials {
            m.setValue(a.pano, forKey: "panoA")
            m.setValue(b.pano, forKey: "panoB")
            m.setValue(a.depth, forKey: "depthA")
            m.setValue(b.depth, forKey: "depthB")
            m.setValue(NSValue(scnVector3: SCNVector3(from.eye.x, from.eye.y, from.eye.z)), forKey: "eyeA")
            m.setValue(NSValue(scnVector3: SCNVector3(cube.eye.x, cube.eye.y, cube.eye.z)), forKey: "eyeB")
            m.setValue(NSNumber(value: Float(0)), forKey: "mixAB")
        }
        let (yaw, pitch) = Self.yawPitch(camera)
        var endYaw = yaw
        let d = cube.eye - from.eye
        if turn, simd_length(SIMD2<Float>(d.x, d.z)) > 0.05 { endYaw = atan2(-d.x, -d.z) }
        hopState = Hop(from: from, to: cube, path: [from.eye] + via + [cube.eye], yaw: yaw, pitch: pitch, endYaw: endYaw, turn: turn)
        root.isHidden = false
        // Небо куба остаётся позади копий (оно рисуется первым и без глубины): где копий нет — небо и даль с фото,
        // а не пустой фон сцены. Оно едет вместе с камерой (даль — без параллакса).
        rings.isHidden = true
        // В начале — ровно куб A поверх копий (та же резкость, что в точке), дальше он растворяется.
        setFront(from, fade: 1)
        return true
    }

    /// Шаг перехода: `progress` 0…1 (плавно по smoothstep).
    func setHop(progress: Double) {
        guard let hop = hopState else { return }
        let s = Float(CubeStitch.smoothstep(progress))
        camera.simdWorldPosition = hop.position(s)
        skybox.simdPosition = camera.simdWorldPosition
        // Куб поверх копий: A растворяется в начале, B проявляется в конце — к t = 1 кадр ровно как в точке B.
        let fade = Self.crossFade
        if progress < 0.5 {
            setFront(hop.from, fade: Float(1 - CubeStitch.smoothstep(progress / fade)))
        } else {
            setFront(hop.to, fade: Float(CubeStitch.smoothstep((progress - (1 - fade)) / fade)))
        }
        if s >= 0.5, !hop.swapped {
            hopState?.swapped = true
            for (k, plane) in planes.enumerated() {
                plane.geometry?.firstMaterial?.diffuse.contents = hop.to.faces.indices.contains(k) ? hop.to.faces[k] : UIColor.black
            }
        }
        if hop.turn {
            let yaw = hop.yaw + (hop.endYaw - hop.yaw).remainder(dividingBy: 2 * Float.pi) * s
            Self.orient(camera, yaw: yaw, pitch: hop.pitch)
        }
        let mix = NSNumber(value: s)
        for m in hopMaterials { m.setValue(mix, forKey: "mixAB") }
    }

    /// Конец перехода: снова куб — уже точки B.
    func endHop() {
        guard let hop = hopState else { return }
        hopState = nil
        hopRoot?.isHidden = true
        setFront(nil, fade: 0)
        show(hop.to)
    }

    /// Поворот (вокруг вертикали, 0 — вдоль −Z) и наклон взгляда узла.
    nonisolated static func yawPitch(_ node: SCNNode) -> (yaw: Float, pitch: Float) {
        let front = node.simdWorldFront
        return (atan2(-front.x, -front.z), asin(max(-1, min(1, front.y))))
    }

    nonisolated static func orient(_ node: SCNNode, yaw: Float, pitch: Float) {
        node.simdWorldOrientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))
    }

    /// Панорама и глубина точки как текстуры шейдера (последние три — в памяти).
    private func textures(for cube: Live360Cube, device: MTLDevice) -> (pano: SCNMaterialProperty, depth: SCNMaterialProperty)? {
        let id = ObjectIdentifier(cube.pano)
        if let hit = textureCache.first(where: { $0.id == id }) { return (hit.pano, hit.depth) }
        guard let texture = Live360.depthTexture(cube.depth, width: Live360V2.depthWidth, height: Live360V2.depthHeight, device: device) else { return nil }
        let pano = SCNMaterialProperty(contents: cube.pano)
        pano.mipFilter = .linear
        pano.minificationFilter = .linear
        pano.magnificationFilter = .linear
        pano.wrapS = .repeat
        pano.wrapT = .clamp
        pano.maxAnisotropy = 8
        let depth = SCNMaterialProperty(contents: texture)
        textureCache.append((id, pano, depth))
        if textureCache.count > 3 { textureCache.removeFirst() }
        return (pano, depth)
    }

    /// Копии 3D для переходов: та же геометрия, свои копии материалов с шейдером (материалы прогулки не меняются).
    private func buildHopRoot() {
        guard hopRoot == nil else { return }
        let root = SCNNode()
        root.name = "live360Hop"
        root.isHidden = true
        overlay.addChildNode(root)
        var copies: [ObjectIdentifier: SCNMaterial] = [:]
        for source in nodes {
            let copy = source.clone()
            // Тени на полу — прозрачные накладки: в переходе прозрачности нет, и они легли бы чёрным.
            copy.childNodes(passingTest: { node, _ in node.name == StudioRealism.overlay }).forEach { $0.removeFromParentNode() }
            root.addChildNode(copy)
            copy.simdWorldTransform = source.simdWorldTransform
            copy.enumerateHierarchy { node, _ in
                node.light = nil
                node.camera = nil
                node.categoryBitMask = Self.overlayBit
                node.castsShadow = false
                guard let geometry = node.geometry?.copy() as? SCNGeometry else { return }
                // Стекло — насквозь: за ним мир снаружи (у него своя глубина и свой цвет из панорам).
                if Self.isGlass(node, geometry) { node.isHidden = true; return }
                geometry.materials = geometry.materials.map { original in
                    let key = ObjectIdentifier(original)
                    if let made = copies[key] { return made }
                    let m = (original.copy() as? SCNMaterial) ?? SCNMaterial()
                    var modifiers = m.shaderModifiers ?? [:]
                    modifiers[.fragment] = Self.hopShader
                    m.shaderModifiers = modifiers
                    copies[key] = m
                    return m
                }
                node.geometry = geometry
            }
        }
        hopRoot = root
        hopMaterials = Array(copies.values)
    }

    private static func isGlass(_ node: SCNNode, _ geometry: SCNGeometry) -> Bool {
        if SketchClass.of(RenderSketch.semantic(node)) == .glass { return true }
        return !geometry.materials.isEmpty && geometry.materials.allSatisfy { $0.transparency < 0.5 }
    }

    /// Пиксель копии: из панорамы A и/или B, если он виден из их точек (по точной глубине, `Live360Shading.probe`):
    /// чисто видна в обеих — смешение по ходу перехода; в одной — она; на силуэте — пиксель той стороны силуэта,
    /// которой принадлежит поверхность (без смешения через край); не видна ни из одной — освещённый цвет 3D.
    static let hopShader: String = {
        var body = "#pragma arguments\ntexture2d<float> panoA;\ntexture2d<float> panoB;\ntexture2d<float> depthA;\ntexture2d<float> depthB;\n"
        body += "float3 eyeA;\nfloat3 eyeB;\nfloat mixAB;\n#pragma body\n"
        body += "float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;\n"
        body += Live360Shading.samplers
        body += Live360Shading.probe("A", pano: "panoA", depth: "depthA", eye: "eyeA")
        body += Live360Shading.probe("B", pano: "panoB", depth: "depthB", eye: "eyeB")
        body += """
        float3 hopColor = _output.color.rgb;
        bool hopCleanA = prA_got.a > 0.75, hopCleanB = prB_got.a > 0.75;
        bool hopEdgeA = prA_got.a > 0.25, hopEdgeB = prB_got.a > 0.25;
        if (hopCleanA && hopCleanB) { hopColor = mix(prA_got.rgb, prB_got.rgb, mixAB); }
        else if (hopCleanA) { hopColor = prA_got.rgb; }
        else if (hopCleanB) { hopColor = prB_got.rgb; }
        else if (hopEdgeA && hopEdgeB) { hopColor = mix(prA_got.rgb, prB_got.rgb, mixAB); }
        else if (hopEdgeA) { hopColor = prA_got.rgb; }
        else if (hopEdgeB) { hopColor = prB_got.rgb; }
        _output.color = float4(hopColor, 1.0);

        """
        return body
    }()
}

// MARK: - Проба панорамы с точной глубиной (общая для переходов 360°, улицы на фасаде и старого рендера v1)

/// Код шейдера (Metal), который решает, видна ли точка поверхности из глаза панорамы и каким пикселем её красить.
/// Карта глубины — равнопромежуточная, центр текселя i — (i + 0,5)/ширина (`Live360V2.depthPano` это обеспечивает).
/// Не «ближайший тексель с допуском в процентах» (ореолы и просвечивание на силуэтах), а:
/// — допуск в метрах по наклону поверхности (как её видит панорама) и расстоянию;
/// — окно 3 × 3 текселя (по горизонтали — по кругу): если в нём скачок глубины, это силуэт;
/// — чисто (без скачка, не дальше глубины + допуск): цвет панорамы с фильтрацией;
/// — на силуэте: только если поверхность совпала с одним из текселей окна — пиксель этого текселя без смешения через край;
/// — иначе — не видна (останется цвет 3D или другая панорама).
/// Все производные считаются до ветвлений. Итог — `pr<суффикс>_got`: rgb и a = 1 (чисто), 0,5 (силуэт), 0 (не видна).
enum Live360Shading {
    /// Сэмплер панорамы: по горизонтали — по кругу, по вертикали — до края (полюса не заворачиваются).
    static let samplers = "constexpr sampler live360Linear(coord::normalized, filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);\n"

    /// `s` — суффикс имён; `eye` — глаз панорамы; `latSpan` — сколько панорама охватывает по вертикали (π — полная 2:1);
    /// `useDepth` — выражение (> 0,5 — глубина есть); `active` — выражение, при котором панорама вообще участвует.
    /// Нужны объявленные `wp` (точка в мире) и `samplers`.
    static func probe(_ s: String, pano: String, depth: String, eye: String, latSpan: String = "3.14159265",
                      useDepth: String = "1.0", active: String = "true") -> String {
        let p = "pr\(s)_"
        return """
        float3 \(p)dv = wp - (\(eye));
        float \(p)dist = max(length(\(p)dv), 0.0001);
        float3 \(p)dn = \(p)dv / \(p)dist;
        float \(p)lat = asin(clamp(\(p)dn.y, -1.0, 1.0));
        float2 \(p)uv = float2(fract(atan2(\(p)dn.x, -\(p)dn.z) * 0.15915494), 0.5 - \(p)lat / (\(latSpan)));
        float2 \(p)gx = dfdx(\(p)uv);
        float2 \(p)gy = dfdy(\(p)uv);
        \(p)gx.x -= floor(\(p)gx.x + 0.5);
        \(p)gy.x -= floor(\(p)gy.x + 0.5);
        float \(p)ddx = dfdx(\(p)dist);
        float \(p)ddy = dfdy(\(p)dist);
        float \(p)det = \(p)gx.x * \(p)gy.y - \(p)gy.x * \(p)gx.y;
        float2 \(p)slope = abs(\(p)det) > 1e-14 ? float2(\(p)gy.y * \(p)ddx - \(p)gx.y * \(p)ddy, \(p)gx.x * \(p)ddy - \(p)gy.x * \(p)ddx) / \(p)det : float2(0.0);
        float4 \(p)got = float4(0.0);
        if (\(active)) {
            if ((\(useDepth)) < 0.5) {
                \(p)got = float4(\(pano).sample(live360Linear, \(p)uv, gradient2d(\(p)gx, \(p)gy)).rgb, 1.0);
            } else {
                int2 \(p)size = int2(int(\(depth).get_width()), int(\(depth).get_height()));
                float2 \(p)ds = float2(\(p)size);
                int2 \(p)c = int2(floor(\(p)uv * \(p)ds));
                float \(p)bias = 0.005 + 0.75 * (abs(\(p)slope.x) / \(p)ds.x + abs(\(p)slope.y) / \(p)ds.y) + 0.002 * \(p)dist;
                \(p)bias = min(\(p)bias, 0.02 + 0.08 * \(p)dist);
                float \(p)dMin = 1e9;
                float \(p)dMax = 0.0;
                float \(p)dCen = 1e9;
                float \(p)miss = 1e9;
                int2 \(p)hit = \(p)c;
                for (int \(p)j = -1; \(p)j <= 1; \(p)j++) {
                    for (int \(p)i = -1; \(p)i <= 1; \(p)i++) {
                        int \(p)tx = ((\(p)c.x + \(p)i) % \(p)size.x + \(p)size.x) % \(p)size.x;
                        int \(p)ty = clamp(\(p)c.y + \(p)j, 0, \(p)size.y - 1);
                        float \(p)d = \(depth).read(uint2(uint(\(p)tx), uint(\(p)ty))).r;
                        \(p)dMin = min(\(p)dMin, \(p)d);
                        \(p)dMax = max(\(p)dMax, \(p)d);
                        if (\(p)i == 0 && \(p)j == 0) { \(p)dCen = \(p)d; }
                        float \(p)e = abs(\(p)dist - \(p)d);
                        if (\(p)e < \(p)miss) { \(p)miss = \(p)e; \(p)hit = int2(\(p)tx, \(p)ty); }
                    }
                }
                bool \(p)spans = \(p)dMax > \(p)dMin * 1.02 + 0.02;
                if (!\(p)spans && \(p)dist <= \(p)dCen + \(p)bias) {
                    \(p)got = float4(\(pano).sample(live360Linear, \(p)uv, gradient2d(\(p)gx, \(p)gy)).rgb, 1.0);
                } else if (\(p)spans && \(p)miss <= \(p)bias) {
                    \(p)got = float4(\(pano).sample(live360Linear, (float2(\(p)hit) + 0.5) / \(p)ds, level(0.0)).rgb, 0.5);
                }
            }
        }

        """
    }
}

// MARK: - Улица на 3D во время снимка комнаты (дом)

/// Фото улицы на фасад, двор и землю — на время снимка комнаты: до четырёх ближайших кубов кольца улицы, у каждого
/// пикселя — куб той точки, чей луч к нему ближе всего к лучу из глаза снимка `near` (меньше всего параллакса: дерево
/// и забор из окна выглядят так же, как на фото улицы), чисто видный по точной глубине — раньше видного только на
/// силуэте; не виден ни из одной — 3D. Материалы — копии (прогулка не меняется), после снимка всё возвращается (`restore`).
@MainActor final class Live360Projection {
    nonisolated static let slots = 4
    /// Сколько панорам улицы держать текстурами (каждая — 2048 × 1024 и глубина): больше — лишняя память.
    nonisolated static let cacheLimit = 4
    private var swapped: [(node: SCNNode, geometry: SCNGeometry?)] = []

    /// Текстуры панорам улицы (панорама и глубина куба) между снимками. Держит владелец сцены (сцена прогулки) —
    /// уходят вместе с ним, а не живут в статике до конца работы приложения.
    @MainActor final class Cache {
        fileprivate var entries: [(id: ObjectIdentifier, pano: SCNMaterialProperty, depth: SCNMaterialProperty)] = []

        nonisolated init() {}

        /// Забыть все текстуры (кубы улицы сменились или больше не нужны).
        func removeAll() { entries.removeAll() }
    }

    /// Надеть проекцию кубов `cubes` (ближайшие к `eye`, не больше четырёх) на узлы `roots`; nil — нечего надевать.
    /// `cache` — текстуры между снимками (nil — свои на этот снимок, уходят после `restore`).
    static func apply(_ cubes: [Live360Cube], near eye: SIMD3<Float>, to roots: [SCNNode], device: MTLDevice,
                      cache: Cache? = nil) -> Live360Projection? {
        let used = Array(cubes.sorted { simd_distance($0.eye, eye) < simd_distance($1.eye, eye) }.prefix(slots))
        guard !used.isEmpty else { return nil }
        let maps = used.compactMap { textures(for: $0, device: device, cache: cache) }
        guard maps.count == used.count else { return nil }
        let projection = Live360Projection()
        var copies: [ObjectIdentifier: SCNMaterial] = [:]
        for root in roots {
            root.enumerateHierarchy { node, _ in
                guard let original = node.geometry, let geometry = original.copy() as? SCNGeometry else { return }
                geometry.materials = original.materials.map { source in
                    let key = ObjectIdentifier(source)
                    if let made = copies[key] { return made }
                    let m = (source.copy() as? SCNMaterial) ?? SCNMaterial()
                    var modifiers = m.shaderModifiers ?? [:]
                    modifiers[.fragment] = shader
                    m.shaderModifiers = modifiers
                    m.setValue(NSNumber(value: Float(used.count)), forKey: "spotCount")
                    m.setValue(NSValue(scnVector3: SCNVector3(eye.x, eye.y, eye.z)), forKey: "captureEye")
                    for i in 0..<slots {
                        let k = min(i, used.count - 1)
                        let spot = used[k].eye
                        m.setValue(maps[k].pano, forKey: "pano\(i)")
                        m.setValue(maps[k].depth, forKey: "depth\(i)")
                        m.setValue(NSValue(scnVector3: SCNVector3(spot.x, spot.y, spot.z)), forKey: "eye\(i)")
                    }
                    copies[key] = m
                    return m
                }
                projection.swapped.append((node, original))
                node.geometry = geometry
            }
        }
        return projection
    }

    /// Вернуть исходную геометрию и материалы.
    func restore() {
        for item in swapped.reversed() { item.node.geometry = item.geometry }
        swapped = []
    }

    /// Текстуры куба: из `cache`, если есть (запись держит панораму — её адрес не займёт другой куб), иначе новые.
    private static func textures(for cube: Live360Cube, device: MTLDevice, cache: Cache?) -> (pano: SCNMaterialProperty, depth: SCNMaterialProperty)? {
        let id = ObjectIdentifier(cube.pano)
        if let hit = cache?.entries.first(where: { $0.id == id }) { return (hit.pano, hit.depth) }
        guard let texture = Live360.depthTexture(cube.depth, width: Live360V2.depthWidth, height: Live360V2.depthHeight, device: device) else { return nil }
        let pano = SCNMaterialProperty(contents: cube.pano)
        pano.mipFilter = .linear
        pano.minificationFilter = .linear
        pano.magnificationFilter = .linear
        pano.wrapS = .repeat
        pano.wrapT = .clamp
        pano.maxAnisotropy = 8
        let depth = SCNMaterialProperty(contents: texture)
        if let cache {
            cache.entries.append((id, pano, depth))
            if cache.entries.count > cacheLimit { cache.entries.removeFirst() }
        }
        return (pano, depth)
    }

    static let shader: String = {
        var args = "#pragma arguments\nfloat spotCount;\nfloat3 captureEye;\n"
        var body = """
        #pragma body
        float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float3 nw = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        float3 projView = normalize(wp - captureEye);
        float projClean = 0.0;
        float projEdge = 0.0;
        float3 projCleanColor = _output.color.rgb;
        float3 projEdgeColor = _output.color.rgb;

        """
        body += Live360Shading.samplers
        for i in 0..<Live360Projection.slots {
            args += "texture2d<float> pano\(i);\ntexture2d<float> depth\(i);\nfloat3 eye\(i);\n"
            body += Live360Shading.probe("\(i)", pano: "pano\(i)", depth: "depth\(i)", eye: "eye\(i)", active: "\(i).0 < spotCount")
            body += """
            {
                float agree = max(0.0, dot(pr\(i)_dn, projView));
                float w = (0.0001 + pow(agree, 8.0)) * (0.25 + abs(dot(nw, pr\(i)_dn))) / pr\(i)_dist;
                if (pr\(i)_got.a > 0.75) {
                    if (w > projClean) { projClean = w; projCleanColor = pr\(i)_got.rgb; }
                } else if (pr\(i)_got.a > 0.25) {
                    if (w > projEdge) { projEdge = w; projEdgeColor = pr\(i)_got.rgb; }
                }
            }

            """
        }
        body += "_output.color.rgb = projClean > 0.0 ? projCleanColor : (projEdge > 0.0 ? projEdgeColor : _output.color.rgb);\n"
        return args + body
    }()
}

// MARK: - Фон‑панорама сцены (вид за окном квартиры, небо улицы дома)

/// Равнопромежуточная панорама в осях `CubeStitch` (u = 0 — взгляд вдоль −Z, по часовой к +X; v = 0 — зенит) →
/// фон SceneKit. Как SceneKit кладёт панораму фона на небо, проверяется один раз на этом устройстве: рендер
/// пробной панорамы и цвет в центре кадра при взгляде на −Z, на +X и вверх.
@MainActor enum Live360Backdrop {
    struct Mapping: Equatable, Sendable {
        /// u фона SceneKit, куда смотрит −Z.
        var u0: Double
        /// +1 — u фона растёт по часовой (к +X), −1 — против.
        var sign: Double
        /// Верх фона — надир (картинка перевёрнута).
        var flip: Bool
        static let fallback = Mapping(u0: 0.5, sign: 1, flip: false)
    }

    private static var measured: Mapping?

    /// Как SceneKit кладёт фон на этом устройстве (один раз за запуск).
    static func mapping(device: MTLDevice?) -> Mapping {
        if let measured { return measured }
        let found = device.flatMap { calibrate($0) } ?? .fallback
        measured = found
        return found
    }

    private static func calibrate(_ device: MTLDevice) -> Mapping? {
        // Пробная панорама: красный — u, зелёный — u со сдвигом на половину (на шве красного), синий — v.
        let w = 512, h = 256
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        for j in 0..<h {
            for i in 0..<w {
                let u = (Double(i) + 0.5) / Double(w), v = (Double(j) + 0.5) / Double(h)
                let o = (j * w + i) * 4
                pixels[o] = UInt8(max(0, min(255, (u * 255).rounded())))
                pixels[o + 1] = UInt8(max(0, min(255, ((u + 0.5).truncatingRemainder(dividingBy: 1) * 255).rounded())))
                pixels[o + 2] = UInt8(max(0, min(255, (v * 255).rounded())))
            }
        }
        guard let cg = Live360.image(rgba: pixels, width: w, height: h) else { return nil }
        let scene = SCNScene()
        scene.background.contents = UIImage(cgImage: cg)
        let node = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = 8
        camera.wantsHDR = false
        node.camera = camera
        scene.rootNode.addChildNode(node)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = node
        func probe(yaw: Float, pitch: Float) -> (u: Double, v: Double)? {
            Live360Viewer.orient(node, yaw: yaw, pitch: pitch)
            let shot = renderer.snapshot(atTime: 0, with: CGSize(width: 9, height: 9), antialiasingMode: .none)
            guard let rgba = RenderSketch.rgba(shot, width: 9, height: 9, interpolation: .none) else { return nil }
            let o = (4 * 9 + 4) * 4
            let r = Double(rgba[o]) / 255, g = Double(rgba[o + 1]) / 255, b = Double(rgba[o + 2]) / 255
            let u = r > 0.12 && r < 0.88 ? r : (g + 0.5).truncatingRemainder(dividingBy: 1)
            return (u, b)
        }
        // −Z, +X (поворот на −90°) и вверх на 57°.
        guard let front = probe(yaw: 0, pitch: 0), let right = probe(yaw: -Float.pi / 2, pitch: 0), let up = probe(yaw: 0, pitch: 1) else { return nil }
        guard abs(front.v - 0.5) < 0.1 else { return nil }
        var du = (right.u - front.u).truncatingRemainder(dividingBy: 1)
        if du < 0 { du += 1 }
        let sign: Double
        if abs(du - 0.25) < 0.06 { sign = 1 } else if abs(du - 0.75) < 0.06 { sign = -1 } else { return nil }
        // Ровные значения (0, ¼, ½, ¾) — без погрешности цвета.
        var u0 = front.u
        let snapped = (u0 * 4).rounded() / 4
        if abs(snapped - u0) < 0.03 { u0 = snapped.truncatingRemainder(dividingBy: 1) }
        return Mapping(u0: u0, sign: sign, flip: up.v > front.v)
    }

    /// Панорама в осях `CubeStitch` → такая же, но как её ждёт фон SceneKit.
    nonisolated static func remap(_ pano: RGBAImage, mapping: Mapping, width: Int) -> RGBAImage {
        let w = max(2, width), h = max(1, w / 2)
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        pixels.withUnsafeMutableBufferPointer { dst in
            let base = dst.baseAddress!
            DispatchQueue.concurrentPerform(iterations: h) { j in
                let vs = (Double(j) + 0.5) / Double(h)
                let vm = mapping.flip ? 1 - vs : vs
                for i in 0..<w {
                    let us = (Double(i) + 0.5) / Double(w)
                    var um = (mapping.sign * (us - mapping.u0)).truncatingRemainder(dividingBy: 1)
                    if um < 0 { um += 1 }
                    let c = CubeStitch.bilinear(pano, u: um, v: vm, wrapU: true)
                    let o = (j * w + i) * 4
                    base[o] = CubeStitch.clamp8(c.x); base[o + 1] = CubeStitch.clamp8(c.y); base[o + 2] = CubeStitch.clamp8(c.z); base[o + 3] = 255
                }
            }
        }
        return RGBAImage(width: w, height: h, pixels: pixels)
    }

    /// Фон для SceneKit из панорамы (не на главном потоке — пересчёт пикселей).
    static func background(_ pano: UIImage, width: Int = 2048) async -> UIImage? {
        let layout = mapping(device: MTLCreateSystemDefaultDevice())
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let pixels = RenderSketch.rgba(pano, width: width, height: width / 2) else { return nil }
            let mapped = Self.remap(RGBAImage(width: width, height: width / 2, pixels: pixels), mapping: layout, width: width)
            return Live360V2.image(mapped)
        }.value
    }

    /// Небо улицы из кубов кольца: где точная глубина — «бесконечность», среднее их панорам; ниже земли и дома —
    /// продолжение неба сверху (из комнаты видно только небо над крышами соседей и деревьями).
    nonisolated static func sky(panos: [RGBAImage], depths: [[Float]], width: Int) -> RGBAImage {
        let w = max(2, width), h = max(1, w / 2)
        let dw = Live360V2.depthWidth, dh = Live360V2.depthHeight
        var sum = [Double](repeating: 0, count: w * h * 3)
        var count = [Int](repeating: 0, count: w * h)
        for (k, pano) in panos.enumerated() where depths.indices.contains(k) && depths[k].count >= dw * dh {
            let depth = depths[k]
            for j in 0..<h {
                let v = (Double(j) + 0.5) / Double(h)
                let dj = min(dh - 1, Int(v * Double(dh)))
                for i in 0..<w {
                    let u = (Double(i) + 0.5) / Double(w)
                    let di = min(dw - 1, Int(u * Double(dw)))
                    guard !(depth[dj * dw + di].isFinite) || depth[dj * dw + di] > 1e5 else { continue }
                    let c = CubeStitch.bilinear(pano, u: u, v: v, wrapU: true)
                    let o = j * w + i
                    sum[o * 3] += c.x; sum[o * 3 + 1] += c.y; sum[o * 3 + 2] += c.z
                    count[o] += 1
                }
            }
        }
        var out = RGBAImage(width: w, height: h)
        // Пустой столбец сверху — цвет неба по умолчанию (светлый голубой).
        let fallback = SIMD3<Double>(186, 206, 228)
        for i in 0..<w {
            var last = fallback
            for j in 0..<h {
                let o = j * w + i
                if count[o] > 0 { last = SIMD3(sum[o * 3], sum[o * 3 + 1], sum[o * 3 + 2]) / Double(count[o]) }
                let p = o * 4
                out.pixels[p] = CubeStitch.clamp8(last.x); out.pixels[p + 1] = CubeStitch.clamp8(last.y); out.pixels[p + 2] = CubeStitch.clamp8(last.z)
                out.pixels[p + 3] = 255
            }
        }
        return out
    }
}
