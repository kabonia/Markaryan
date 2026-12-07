import UIKit
import SceneKit
import Metal
import CoreImage
import simd

// MARK: - Точный эскиз для рендера ИИ: кадр 3D и его проходы геометрии
//
// Общий конвейер рендера (`GeometryLockedRender`) работает только с перспективными кадрами точной 3D‑сцены.
// Для каждого кадра здесь снимаются:
// — beauty: сам кадр 3D (MSAA 4×, экспозиция подобрана по комнате, без бликов bloom; изнутри — без стёкол, как и проходы:
//   вид за окном без оттенка и отражений) — это картинка 1 для ИИ;
// — проход 0: расстояние до камеры (красный+зелёный, как `Live360.depthShader`) и класс (синий: стена, пол, потолок,
//   стекло, дверь, мебель, светильник, снаружи, небо + бит «мир снаружи»);
// — проход 1: нормали поверхностей.
// Из проходов — точный рисунок линий (скачки глубины, изломы, границы классов) для ИИ, эталон рёбер для проверки,
// карта классов, расстояния и маска «вид за окном» (её пиксели потом возвращаются из эскиза).
// Копии геометрии с особыми материалами живут в своей сцене — сцена прогулки и её материалы не меняются.

/// Проходы одного кадра эскиза. Все поля неизменяемые значения или картинки — передаются между потоками.
struct SketchPasses: @unchecked Sendable {
    /// Кадр 3D (картинка 1 для ИИ; при отказе ИИ — точный 3D‑кадр).
    var beauty: UIImage
    /// Рисунок линий геометрии: чёрные линии 2 px на белом, во весь кадр.
    var lines: UIImage?
    /// Рёбра геометрии 0/1 на сетке проверки (256 по длинной стороне).
    var reference: GrayMap
    /// Яркость эскиза на сетке проверки.
    var sketchGray: GrayMap
    /// Коды классов (`SketchClass` + бит «снаружи») на сетке проверки; nil — эскиз из одной картинки.
    var classes: [UInt8]?
    /// Расстояние от камеры до видимого, метры (.infinity — небо), половина размера кадра: dw = max(1, W/2),
    /// dh = max(1, H/2) для кадра W×H. Без усреднения — ближайший пиксель: тексель (i, j) — это ровно пиксель кадра
    /// (2i, 2j), его центр в долях кадра — u = (i + 0,25)/dw, v = (j + 0,25)/dh (а не (i + 0,5)/dw). Проекторы кино‑прогулки
    /// и «Живого рендера 360°» берут глубину со сдвигом на четверть текселя именно поэтому — без согласования с ними
    /// уменьшение не менять. Стекло в этом проходе не участвует: расстояние — до того, что видно сквозь окно.
    var depth: GrayMap?
    /// Те же расстояния во весь кадр W×H (тексель (i, j) — пиксель (i, j), центр — (i + 0,5)/W). Есть, только если
    /// эскиз снимал `SketchRig` с `keepsFullDepth` (опорные кадры кино‑прогулки: силуэты полок, книг и косяков без
    /// «ступенек» в 2 пикселя); иначе nil — памяти не тратит.
    var fullDepth: GrayMap? = nil
    /// Маска «мир снаружи» во весь кадр (белое — за окном), только для вида изнутри.
    var outsideMask: UIImage?
    /// Доля кадра, занятая миром снаружи.
    var outsideShare: Double
    /// Сдвиг экспозиции, с которым снят кадр (EV).
    var exposure: Float
    /// Горизонтальный угол обзора, градусы.
    var fov: Double
    /// Эскиз из 3D со всеми проходами (иначе — только картинка).
    var exact: Bool { classes != nil }

    /// Эскиз из одной картинки (фото, скан без 3D): эталон — рёбра самой картинки, классов и глубины нет.
    init(image: UIImage, fov: Double = 74) {
        let gray = RenderSketch.gray(image) ?? GrayMap(width: 1, height: 1)
        self.init(beauty: image, lines: nil, reference: RenderVerifier.edges(gray), sketchGray: gray, classes: nil, depth: nil,
                  outsideMask: nil, outsideShare: 0, exposure: 0, fov: fov)
    }

    init(beauty: UIImage, lines: UIImage?, reference: GrayMap, sketchGray: GrayMap, classes: [UInt8]?, depth: GrayMap?,
         outsideMask: UIImage?, outsideShare: Double, exposure: Float, fov: Double) {
        self.beauty = beauty
        self.lines = lines
        self.reference = reference
        self.sketchGray = sketchGray
        self.classes = classes
        self.depth = depth
        self.outsideMask = outsideMask
        self.outsideShare = outsideShare
        self.exposure = exposure
        self.fov = fov
    }
}

/// Снимки одного кадра эскиза — только работа SceneKit (главный поток): проходы глубины+классов и нормалей во весь
/// кадр и сам кадр сцены. Пиксели разбирает `SketchRig.analyze` вне главного потока.
struct SketchSnapshot: @unchecked Sendable {
    let depth: CGImage
    let normals: CGImage
    let beauty: UIImage
    /// Сдвиг экспозиции кадра (EV).
    let exposure: Float
    /// Горизонтальный угол обзора, градусы.
    let fov: Double
    /// Вид изнутри (тогда есть маска вида за окном).
    let interior: Bool
    /// Сохранить и глубину во весь кадр (`SketchPasses.fullDepth`).
    var keepsFullDepth: Bool = false
}

/// Разобранные проходы геометрии одного кадра (всё, кроме кадра сцены и его яркости) — передаются между потоками.
struct SketchGeometry: @unchecked Sendable {
    let lines: UIImage?
    /// Эталон рёбер на сетке проверки (его размер — сетка проверки кадра).
    let reference: GrayMap
    let classes: [UInt8]
    /// Расстояния на половине размера (договорённость — `SketchPasses.depth`).
    let depth: GrayMap
    let outsideMask: UIImage?
    let outsideShare: Double
    /// Расстояния во весь кадр (`SketchPasses.fullDepth`), если их просили.
    var fullDepth: GrayMap? = nil
}

/// Ящик для результата фоновой работы, которую главный поток ждёт синхронно (`SketchRig.capture`).
private final class SketchBox<Value>: @unchecked Sendable {
    var value: Value?
}

// MARK: - Съёмка проходов

@MainActor final class SketchRig {
    private let scene: SCNScene
    private let device: MTLDevice
    private let passScene = SCNScene()
    private let passCamera = SCNNode()
    private let beautyRenderer: SCNRenderer
    private let passRenderer: SCNRenderer
    private var clones: [(original: SCNNode, clone: SCNNode)] = []
    /// Стёкла сцены (класс `.glass`): в проходах их нет, в кадре изнутри они прячутся (`beautyImage`, `seeThrough`).
    private var glassNodes: [SCNNode] = []
    private var materials: [Int: SCNMaterial] = [:]
    private var builtCount = -1
    /// Отдавать с каждым эскизом и глубину во весь кадр (`SketchPasses.fullDepth`): так снимает кино‑прогулка
    /// опорные кадры для проектора видео. По умолчанию выключено — остальным эскизам хватает половины размера.
    var keepsFullDepth = false

    /// Средняя яркость комнаты на кадре (без вида за окном), к которой ведёт автоэкспозиция.
    static let targetLuminance: Double = 0.45

    init(scene: SCNScene, device: MTLDevice) {
        self.scene = scene
        self.device = device
        beautyRenderer = SCNRenderer(device: device, options: nil)
        beautyRenderer.scene = scene
        passRenderer = SCNRenderer(device: device, options: nil)
        passRenderer.scene = passScene
        // Фон жёлтый (1, 1, 0): красный 255 — «бесконечно далеко», это небо.
        passScene.background.contents = UIColor(red: 1, green: 1, blue: 0, alpha: 1)
        passScene.rootNode.addChildNode(passCamera)
    }

    /// Сцена изменилась (новые узлы, другая геометрия) — копии пересобрать при следующем снимке.
    func invalidate() { builtCount = -1 }

    // MARK: Копии геометрии

    private static let passShader = """
    #pragma arguments
    float3 capPos;
    float maxDepth;
    float classCode;
    float passMode;
    #pragma body
    float3 enc;
    if (passMode < 0.5) {
        float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float e = clamp(length(wp - capPos) / maxDepth, 0.0, 0.99999) * 255.0;
        enc = float3(floor(e) / 255.0, fract(e), classCode / 255.0);
    } else {
        enc = clamp(normalize(_surface.normal) * 0.5 + 0.5, 0.0, 1.0);
    }
    float3 lin = select(pow((enc + 0.055) / 1.055, float3(2.4)), enc / 12.92, enc <= 0.04045);
    _output.color = float4(lin, 1.0);
    """

    /// Материал прохода для класса (и той же стороны отрисовки, что у оригинала: что не видно в кадре — не видно и в проходе).
    private func material(code: UInt8, doubleSided: Bool, cull: SCNCullMode) -> SCNMaterial {
        let key = Int(code) | (doubleSided ? 0x100 : 0) | (cull == .front ? 0x200 : 0)
        if let existing = materials[key] { return existing }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        m.isDoubleSided = doubleSided
        m.cullMode = cull
        m.blendMode = .replace
        m.writesToDepthBuffer = true
        m.readsFromDepthBuffer = true
        m.shaderModifiers = [.fragment: Self.passShader]
        m.setValue(NSNumber(value: Float(code)), forKey: "classCode")
        m.setValue(NSNumber(value: Live360.maxDepth), forKey: "maxDepth")
        m.setValue(NSNumber(value: Float(0)), forKey: "passMode")
        m.setValue(NSValue(scnVector3: SCNVector3(0, 0, 0)), forKey: "capPos")
        materials[key] = m
        return m
    }

    /// Геометрия, которую видно в кадре: не полностью прозрачная и пишущая цвет.
    private static func isDrawn(_ geometry: SCNGeometry) -> Bool {
        guard !geometry.materials.isEmpty else { return true }
        return geometry.materials.contains { $0.transparency > 0.01 && !$0.colorBufferWriteMask.isEmpty }
    }

    private func geometryNodes() -> [SCNNode] {
        var list: [SCNNode] = []
        scene.rootNode.enumerateHierarchy { node, _ in
            guard node.geometry != nil else { return }
            list.append(node)
        }
        return list
    }

    private func rebuildIfNeeded() {
        let nodes = geometryNodes()
        guard nodes.count != builtCount else { return }
        for pair in clones { pair.clone.removeFromParentNode() }
        clones = []
        glassNodes = []
        for node in nodes {
            guard let geometry = node.geometry, Self.isDrawn(geometry) else { continue }
            let code = RenderSketch.semantic(node)
            // Стекло прозрачное: сквозь него виден мир снаружи — его классы и линии. В кадре изнутри его тоже нет.
            if SketchClass.of(code) == .glass {
                glassNodes.append(node)
                continue
            }
            guard let copy = geometry.copy() as? SCNGeometry else { continue }
            let first = geometry.firstMaterial
            copy.materials = [material(code: code, doubleSided: first?.isDoubleSided ?? false, cull: first?.cullMode ?? .back)]
            let clone = SCNNode(geometry: copy)
            passScene.rootNode.addChildNode(clone)
            clones.append((original: node, clone: clone))
        }
        builtCount = nodes.count
    }

    /// Положение и видимость копий — как у оригиналов (скрытые предки, прозрачность ≈ 0 и `hidden` прячут копию).
    private func sync(hidden: [SCNNode]) {
        let hiddenSet = Set(hidden.map { ObjectIdentifier($0) })
        var visible: [ObjectIdentifier: Bool] = [:]
        func visit(_ node: SCNNode, _ parentVisible: Bool, _ parentOpacity: CGFloat) {
            let opacity = parentOpacity * node.opacity
            let shown = parentVisible && !node.isHidden && opacity > 0.01 && !hiddenSet.contains(ObjectIdentifier(node))
            visible[ObjectIdentifier(node)] = shown
            for child in node.childNodes { visit(child, shown, opacity) }
        }
        visit(scene.rootNode, true, 1)
        for pair in clones {
            let shown = visible[ObjectIdentifier(pair.original)] ?? false
            pair.clone.isHidden = !shown
            if shown { pair.clone.simdWorldTransform = pair.original.simdWorldTransform }
        }
    }

    // MARK: Снимки

    /// Проход 0 (расстояние + класс) или 1 (нормали) без сглаживания, камерой без HDR и эффектов.
    private func passImage(mode: Float, pointOfView: SCNNode, width: Int, height: Int) -> CGImage? {
        let camera = (pointOfView.camera?.copy() as? SCNCamera) ?? SCNCamera()
        camera.wantsHDR = false
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = 0
        camera.screenSpaceAmbientOcclusionIntensity = 0
        camera.bloomIntensity = 0
        camera.vignettingIntensity = 0
        camera.motionBlurIntensity = 0
        camera.wantsDepthOfField = false
        camera.grainIntensity = 0
        camera.colorFringeStrength = 0
        camera.colorGrading.contents = nil
        passCamera.camera = camera
        passCamera.simdWorldTransform = pointOfView.simdWorldTransform
        let eye = pointOfView.simdWorldPosition
        let position = NSValue(scnVector3: SCNVector3(eye.x, eye.y, eye.z))
        for m in materials.values {
            m.setValue(NSNumber(value: mode), forKey: "passMode")
            m.setValue(position, forKey: "capPos")
        }
        passRenderer.pointOfView = passCamera
        return passRenderer.snapshot(atTime: 0, with: CGSize(width: width, height: height), antialiasingMode: .none).cgImage
    }

    /// Кадр самой сцены: копия камеры с нужной экспозицией, без bloom (блики ИИ повторил бы), `hidden` спрятаны.
    /// `seeThrough` (вид изнутри): стёкла окон и дверей тоже спрятаны — кадр, как проходы глубины и классов, смотрит
    /// сквозь проём прямо на мир снаружи. Иначе оттенок стекла и отражённые в нём лампы впечатались бы в вид за окном:
    /// проекторы кино‑прогулки и 360° кладут кадр на сад в 3–30 м за стеклом (двойные лампы), а вид за окном
    /// в рендерах ИИ возвращается из эскиза. Рамы и импосты остаются. Снаружи стекло фасада остаётся: за ним часто
    /// глухая коробка рамы, а не комната (дом‑двойник), — без стекла окно стало бы сплошной панелью.
    private func beautyImage(pointOfView: SCNNode, exposure: Float, width: Int, height: Int, antialias: Bool, hidden: [SCNNode],
                             seeThrough: Bool) -> UIImage? {
        let camera = (pointOfView.camera?.copy() as? SCNCamera) ?? SCNCamera()
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = CGFloat(exposure)
        camera.bloomIntensity = 0
        camera.motionBlurIntensity = 0
        camera.wantsDepthOfField = false
        camera.vignettingIntensity = 0
        camera.colorFringeStrength = 0
        camera.grainIntensity = 0
        let node = SCNNode()
        node.camera = camera
        node.simdWorldTransform = pointOfView.simdWorldTransform
        scene.rootNode.addChildNode(node)
        var seen = Set<ObjectIdentifier>()
        let concealed = (seeThrough ? hidden + glassNodes : hidden).filter { seen.insert(ObjectIdentifier($0)).inserted }
        let previous = concealed.map { ($0, $0.isHidden) }
        for item in concealed { item.isHidden = true }
        defer {
            node.removeFromParentNode()
            for (item, wasHidden) in previous { item.isHidden = wasHidden }
        }
        beautyRenderer.pointOfView = node
        let image = beautyRenderer.snapshot(atTime: 0, with: CGSize(width: width, height: height), antialiasingMode: antialias ? .multisampling4X : .none)
        return image.cgImage == nil ? nil : image
    }

    /// Классы на сетке проверки (для автоэкспозиции нескольких кадров).
    private func smallClasses(pointOfView: SCNNode, width: Int, height: Int) -> [UInt8]? {
        guard let image = passImage(mode: 0, pointOfView: pointOfView, width: width, height: height),
              let decoded = Self.decodeRGB(image), let depth = Live360.depthFace(image), depth.count == decoded.width * decoded.height else { return nil }
        let full = Self.codes(blue: decoded.b, depth: depth)
        return Self.nearest(full, width: decoded.width, height: decoded.height, to: width, height)
    }

    /// Экспозиция кадра: 2 шага к средней яркости 0,45 комнаты (вид за окном не в счёт).
    private func autoExposureValue(pointOfView: SCNNode, classes: [UInt8]?, width: Int, height: Int, hidden: [SCNNode], seeThrough: Bool) -> Float {
        let base = Double(pointOfView.camera?.exposureOffset ?? 0)
        var ev = base
        for _ in 0..<2 {
            guard let shot = beautyImage(pointOfView: pointOfView, exposure: Float(ev), width: width, height: height, antialias: false,
                                         hidden: hidden, seeThrough: seeThrough),
                  let rgba = RenderSketch.rgba(shot, width: width, height: height) else { break }
            var sum = 0.0, count = 0
            let useClasses = (classes?.count ?? 0) == width * height
            var inside = 0
            if useClasses, let classes { inside = classes.reduce(0) { $0 + (SketchClass.isOutsideWorld($1) ? 0 : 1) } }
            let maskOutside = useClasses && inside * 100 >= width * height
            for i in 0..<(width * height) {
                if maskOutside, let classes, SketchClass.isOutsideWorld(classes[i]) { continue }
                let p = i * 4
                sum += (0.2126 * Double(rgba[p]) + 0.7152 * Double(rgba[p + 1]) + 0.0722 * Double(rgba[p + 2])) / 255
                count += 1
            }
            guard count > 0 else { break }
            let mean = sum / Double(count)
            // Яркость на экране ~ (свет)^(1/2,2): шаг в EV = 2,2·log2(цель/сейчас).
            let step = mean > 0.002 ? max(-2.5, min(2.5, 2.2 * log2(Self.targetLuminance / mean))) : 2.5
            ev += step
            if abs(step) < 0.05 { break }
        }
        return Float(max(base - 4, min(base + 4, ev)))
    }

    /// Средняя автоэкспозиция нескольких кадров (грани куба одной точки снимаются с одной экспозицией — без швов).
    /// `interior` — как у `capture` этих кадров (изнутри стёкла спрятаны и в пробных кадрах).
    func autoExposure(pointsOfView: [SCNNode], size: CGSize, hidden: [SCNNode] = [], interior: Bool = true) -> Float {
        guard !pointsOfView.isEmpty else { return 0 }
        rebuildIfNeeded()
        sync(hidden: hidden)
        let (w, h) = RenderVerifier.verifySize(width: max(8, Int(size.width.rounded())), height: max(8, Int(size.height.rounded())))
        let values = pointsOfView.map { pov in
            autoExposureValue(pointOfView: pov, classes: smallClasses(pointOfView: pov, width: w, height: h), width: w, height: h,
                              hidden: hidden, seeThrough: interior)
        }
        return values.reduce(0, +) / Float(values.count)
    }

    /// Все проходы кадра из `pointOfView` размером `size`. `exposure` nil — автоэкспозиция; `interior` — вид изнутри
    /// (тогда есть маска вида за окном, а стёкла в кадре спрятаны). Синхронно: вызывающий получает готовые проходы, пока
    /// состояние сцены (спрятанные узлы, свет комнаты) ещё его. На главном потоке — только снимки SceneKit: разбор
    /// глубины, нормалей, рёбер, классов и масок идёт в фоне одновременно с пробными кадрами экспозиции и кадром сцены,
    /// яркость кадра — тоже в фоне; главный поток лишь дожидается. Где можно ждать асинхронно (360°, презентация,
    /// кино‑прогулка) — `captureAsync`: там главный поток свободен всё время разбора.
    func capture(pointOfView: SCNNode, size: CGSize, exposure: Float? = nil, hidden: [SCNNode] = [], interior: Bool = true) -> SketchPasses? {
        guard let passes = passImages(pointOfView: pointOfView, size: size, hidden: hidden) else { return nil }
        let queue = DispatchQueue.global(qos: .userInitiated)
        let group = DispatchGroup()
        let geometry = SketchBox<SketchGeometry>()
        let full = keepsFullDepth
        queue.async(group: group) {
            geometry.value = Self.geometry(depth: passes.depth, normals: passes.normals, interior: interior, fullDepth: full)
        }
        guard let shot = finishShot(passes, pointOfView: pointOfView, exposure: exposure, hidden: hidden, interior: interior) else {
            group.wait()
            return nil
        }
        group.wait()
        guard let decoded = geometry.value else { return nil }
        let gray = SketchBox<GrayMap>()
        let beauty = shot.beauty, vw = decoded.reference.width, vh = decoded.reference.height
        queue.async(group: group) { gray.value = RenderSketch.gray(beauty, width: vw, height: vh) }
        group.wait()
        guard let sketchGray = gray.value else { return nil }
        return Self.assemble(decoded, beauty: shot.beauty, gray: sketchGray, exposure: shot.exposure, fov: shot.fov)
    }

    /// То же, что `capture`, но главный поток не ждёт разбора: на нём только снимки SceneKit, а глубина, нормали, рёбра,
    /// классы и маски разбираются в фоне (2048×2048 — это 4 млн пикселей на грань: интерфейс не замирает) — разбор
    /// начинается сразу после проходов, пока главный поток снимает кадр сцены.
    func captureAsync(pointOfView: SCNNode, size: CGSize, exposure: Float? = nil, hidden: [SCNNode] = [], interior: Bool = true) async -> SketchPasses? {
        guard let passes = passImages(pointOfView: pointOfView, size: size, hidden: hidden) else { return nil }
        let depthImage = passes.depth, normalImage = passes.normals, full = keepsFullDepth
        let geometry = Task.detached(priority: .userInitiated) {
            Self.geometry(depth: depthImage, normals: normalImage, interior: interior, fullDepth: full)
        }
        guard let shot = finishShot(passes, pointOfView: pointOfView, exposure: exposure, hidden: hidden, interior: interior) else {
            geometry.cancel()
            return nil
        }
        guard let decoded = await geometry.value else { return nil }
        let beauty = shot.beauty, ev = shot.exposure, fov = shot.fov
        return await Task.detached(priority: .userInitiated) { Self.assemble(decoded, beauty: beauty, gray: nil, exposure: ev, fov: fov) }.value
    }

    /// Снимки кадра (главный поток, только SceneKit): оба прохода во весь кадр, экспозиция (nil — автоэкспозиция по
    /// маленьким снимкам сетки проверки) и сам кадр сцены. Всё снимается сразу, без пауз: состояние сцены (спрятанные
    /// узлы, зритель 360°) у всех снимков одно.
    func snapshot(pointOfView: SCNNode, size: CGSize, exposure: Float? = nil, hidden: [SCNNode] = [], interior: Bool = true) -> SketchSnapshot? {
        guard let passes = passImages(pointOfView: pointOfView, size: size, hidden: hidden) else { return nil }
        return finishShot(passes, pointOfView: pointOfView, exposure: exposure, hidden: hidden, interior: interior)
    }

    /// Только кадр сцены из `pointOfView` размером `size` с готовой экспозицией — без проходов глубины, классов и нормалей
    /// (подложкам вида снаружи нужен один кадр: два лишних снимка 2048² и их считывание на главном потоке не нужны).
    /// `interior` — как у `snapshot`: изнутри стёкла окон и дверей спрятаны.
    func beauty(pointOfView: SCNNode, size: CGSize, exposure: Float, hidden: [SCNNode], interior: Bool) -> UIImage? {
        rebuildIfNeeded()
        sync(hidden: hidden)
        let width = max(8, Int(size.width.rounded())), height = max(8, Int(size.height.rounded()))
        return beautyImage(pointOfView: pointOfView, exposure: exposure, width: width, height: height, antialias: true,
                           hidden: hidden, seeThrough: interior)
    }

    /// Оба прохода геометрии во весь кадр (главный поток, только SceneKit).
    private func passImages(pointOfView: SCNNode, size: CGSize, hidden: [SCNNode]) -> (depth: CGImage, normals: CGImage, width: Int, height: Int)? {
        let width = max(8, Int(size.width.rounded())), height = max(8, Int(size.height.rounded()))
        rebuildIfNeeded()
        sync(hidden: hidden)
        guard let depthImage = passImage(mode: 0, pointOfView: pointOfView, width: width, height: height),
              let normalImage = passImage(mode: 1, pointOfView: pointOfView, width: width, height: height) else { return nil }
        return (depthImage, normalImage, width, height)
    }

    /// Экспозиция и кадр сцены к уже снятым проходам — сразу за ними, в том же состоянии сцены.
    private func finishShot(_ passes: (depth: CGImage, normals: CGImage, width: Int, height: Int), pointOfView: SCNNode, exposure: Float?,
                            hidden: [SCNNode], interior: Bool) -> SketchSnapshot? {
        let width = passes.width, height = passes.height
        let depthImage = passes.depth, normalImage = passes.normals
        let ev: Float
        if let exposure {
            ev = exposure
        } else {
            // Экспозиция по комнате (вид за окном не в счёт): классы и пробные кадры — на сетке проверки.
            let (vw, vh) = RenderVerifier.verifySize(width: width, height: height)
            ev = autoExposureValue(pointOfView: pointOfView, classes: smallClasses(pointOfView: pointOfView, width: vw, height: vh),
                                   width: vw, height: vh, hidden: hidden, seeThrough: interior)
        }
        guard let beauty = beautyImage(pointOfView: pointOfView, exposure: ev, width: width, height: height, antialias: true,
                                       hidden: hidden, seeThrough: interior) else { return nil }
        let fov = pointOfView.camera.map { RenderSketch.horizontalFOV($0, aspect: Double(width) / Double(height)) } ?? 60
        return SketchSnapshot(depth: depthImage, normals: normalImage, beauty: beauty, exposure: ev, fov: fov, interior: interior,
                              keepsFullDepth: keepsFullDepth)
    }

    /// Разбор снимков вне главного потока (`Task.detached`, высокий приоритет).
    nonisolated static func analyzeDetached(_ shot: SketchSnapshot) async -> SketchPasses? {
        await Task.detached(priority: .userInitiated) { Self.analyze(shot) }.value
    }

    /// Разбор снимков в проходы эскиза: рёбра геометрии, рисунок линий, классы, расстояния, маска вида за окном,
    /// яркость кадра на сетке проверки. Чистая работа с пикселями — на любом потоке.
    nonisolated static func analyze(_ shot: SketchSnapshot) -> SketchPasses? {
        guard let geometry = Self.geometry(depth: shot.depth, normals: shot.normals, interior: shot.interior,
                                           fullDepth: shot.keepsFullDepth) else { return nil }
        return Self.assemble(geometry, beauty: shot.beauty, gray: nil, exposure: shot.exposure, fov: shot.fov)
    }

    /// Проходы эскиза из разобранной геометрии и кадра сцены (`gray` — яркость кадра на сетке проверки, если уже есть).
    nonisolated static func assemble(_ geometry: SketchGeometry, beauty: UIImage, gray: GrayMap?, exposure: Float, fov: Double) -> SketchPasses? {
        guard let sketchGray = gray ?? RenderSketch.gray(beauty, width: geometry.reference.width, height: geometry.reference.height)
        else { return nil }
        var passes = SketchPasses(beauty: beauty, lines: geometry.lines, reference: geometry.reference, sketchGray: sketchGray,
                                  classes: geometry.classes, depth: geometry.depth, outsideMask: geometry.outsideMask,
                                  outsideShare: geometry.outsideShare, exposure: exposure, fov: fov)
        passes.fullDepth = geometry.fullDepth
        return passes
    }

    /// Разбор проходов глубины+классов и нормалей (без кадра сцены): рёбра, линии, классы, расстояния, маска вида за окном.
    /// `fullDepth` — вернуть и расстояния во весь кадр (`SketchPasses.fullDepth`).
    nonisolated static func geometry(depth depthImage: CGImage, normals normalImage: CGImage, interior: Bool,
                                     fullDepth: Bool = false) -> SketchGeometry? {
        guard let decoded = Self.decodeRGB(depthImage), let normals = Self.decodeRGB(normalImage),
              decoded.width == normals.width, decoded.height == normals.height,
              let depth = Live360.depthFace(depthImage), depth.count == decoded.width * decoded.height else { return nil }
        let W = decoded.width, H = decoded.height
        let codes = Self.codes(blue: decoded.b, depth: depth)

        // Рёбра геометрии во весь кадр: скачок расстояния, излом поверхности > 28°, граница классов.
        var edge = [Bool](repeating: false, count: W * H)
        let cosLimit = Float(cos(28.0 * Double.pi / 180))
        var unit = [SIMD3<Float>](repeating: SIMD3<Float>(0, 0, 1), count: W * H)
        for i in 0..<(W * H) {
            let n = SIMD3<Float>(normals.r[i] * 2 - 1, normals.g[i] * 2 - 1, normals.b[i] * 2 - 1)
            let length = simd_length(n)
            if length > 1e-4 { unit[i] = n / length }
        }
        // Скачок глубины между соседями a и b (before — сосед a с другой стороны, after — сосед b): разность больше
        // max(6 см, 3 %) И излом ряда глубин (вторая разность) того же порядка. Ровная земля и длинная стена под острым
        // углом дают большую первую разность вдали (шаг пикселя растёт как d²), но почти нулевую вторую — у горизонта
        // не появляется ложная полоса «рёбер», которую ИИ превратил бы в забор или бордюр.
        // Оба соседа дальше 40 м (там и потолок кодировки 64 м) — только границы классов и изломы нормалей.
        func depthJump(_ a: Int, _ b: Int, before: Int?, after: Int?) -> Bool {
            let da = depth[a], db = depth[b]
            if da > 40 && db > 40 { return false }
            let limit = max(Float(0.06), 0.03 * min(da, db))
            guard abs(da - db) > limit else { return false }
            var checked = false
            if let before, depth[before].isFinite {
                checked = true
                if abs(depth[before] - 2 * da + db) > limit { return true }
            }
            if let after, depth[after].isFinite {
                checked = true
                if abs(da - 2 * db + depth[after]) > limit { return true }
            }
            return !checked
        }
        func differs(_ a: Int, _ b: Int, before: Int?, after: Int?) -> Bool {
            if codes[a] != codes[b] { return true }
            let da = depth[a], db = depth[b]
            if da.isFinite != db.isFinite { return true }
            guard da.isFinite else { return false }
            if depthJump(a, b, before: before, after: after) { return true }
            return simd_dot(unit[a], unit[b]) < cosLimit
        }
        for y in 0..<H {
            for x in 0..<W {
                let i = y * W + x
                if x + 1 < W, differs(i, i + 1, before: x > 0 ? i - 1 : nil, after: x + 2 < W ? i + 2 : nil) {
                    edge[i] = true; edge[i + 1] = true
                }
                if y + 1 < H, differs(i, i + W, before: y > 0 ? i - W : nil, after: y + 2 < H ? i + 2 * W : nil) {
                    edge[i] = true; edge[i + W] = true
                }
            }
        }

        // Рисунок линий для ИИ: чёрные линии 2 px на белом.
        var lineBytes = [UInt8](repeating: 255, count: W * H)
        for i in 0..<(W * H) where edge[i] { lineBytes[i] = 0 }
        let lines = Self.grayImage(lineBytes, width: W, height: H).map { UIImage(cgImage: $0) }

        // Сетка проверки: эталон рёбер (максимум по блоку), классы (ближайший пиксель).
        let (vw, vh) = RenderVerifier.verifySize(width: W, height: H)
        var reference = GrayMap(width: vw, height: vh)
        for j in 0..<vh {
            let y0 = j * H / vh, y1 = max(y0 + 1, (j + 1) * H / vh)
            for i in 0..<vw {
                let x0 = i * W / vw, x1 = max(x0 + 1, (i + 1) * W / vw)
                var found = false
                var y = y0
                while !found && y < min(H, y1) {
                    var x = x0
                    while x < min(W, x1) { if edge[y * W + x] { found = true; break }; x += 1 }
                    y += 1
                }
                if found { reference.values[j * vw + i] = 1 }
            }
        }
        let classes = Self.nearest(codes, width: W, height: H, to: vw, vh)

        // Мир снаружи: доля и маска (её пиксели вернутся из эскиза поверх кадра ИИ).
        var outsideCount = 0
        var outsideBytes = [UInt8](repeating: 0, count: W * H)
        for i in 0..<(W * H) where SketchClass.isOutsideWorld(codes[i]) { outsideCount += 1; outsideBytes[i] = 255 }
        let outsideShare = Double(outsideCount) / Double(W * H)
        var outsideMask: UIImage? = nil
        if interior, outsideShare >= 0.005, let raw = Self.grayImage(outsideBytes, width: W, height: H) {
            outsideMask = RenderSketch.blurred(raw, radius: 1.5)
        }

        // Расстояния на половине размера: тексель (i, j) = пиксель кадра (2i, 2j), без усреднения (центр текселя в долях
        // кадра — (i + 0,25)/dw). На эту договорённость опираются проекторы кино‑прогулки и 360° (см. `SketchPasses.depth`).
        let dw = max(1, W / 2), dh = max(1, H / 2)
        var half = [Float](repeating: .infinity, count: dw * dh)
        for y in 0..<dh { for x in 0..<dw { half[y * dw + x] = depth[min(H - 1, y * 2) * W + min(W - 1, x * 2)] } }

        return SketchGeometry(lines: lines, reference: reference, classes: classes, depth: GrayMap(width: dw, height: dh, values: half),
                              outsideMask: outsideMask, outsideShare: outsideShare,
                              fullDepth: fullDepth ? GrayMap(width: W, height: H, values: depth) : nil)
    }

    // MARK: Разбор пикселей проходов

    /// Коды классов из синего канала; там, где ничего нет (бесконечность), — небо с битом «снаружи».
    private nonisolated static func codes(blue: [Float], depth: [Float]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: blue.count)
        let sky = SketchClass.sky.rawValue | SketchClass.outsideBit
        for i in blue.indices {
            if i < depth.count, !depth[i].isFinite { out[i] = sky; continue }
            var code = UInt8(clamping: Int((blue[i] * 255).rounded()))
            if code & 0x0F > SketchClass.sky.rawValue { code &= SketchClass.outsideBit }
            code &= SketchClass.outsideBit | 0x0F
            out[i] = code
        }
        return out
    }

    private nonisolated static func nearest(_ codes: [UInt8], width: Int, height: Int, to w: Int, _ h: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: w * h)
        for j in 0..<h {
            let y = min(height - 1, Int((Double(j) + 0.5) * Double(height) / Double(h)))
            for i in 0..<w {
                let x = min(width - 1, Int((Double(i) + 0.5) * Double(width) / Double(w)))
                out[j * w + i] = codes[y * width + x]
            }
        }
        return out
    }

    /// Значения каналов R, G, B (0…1, в кодировке sRGB) прямо из байтов снимка — как `Live360.depthFace`:
    /// 8 бит (sRGB) или 16 бит с плавающей точкой (линейные — переводятся в sRGB). Иначе — перерисовка в sRGB 8 бит.
    nonisolated static func decodeRGB(_ image: CGImage) -> (width: Int, height: Int, r: [Float], g: [Float], b: [Float])? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var r = [Float](repeating: 0, count: w * h), g = r, b = r
        let info = image.bitmapInfo
        let float16 = info.contains(.floatComponents) && image.bitsPerComponent == 16 && image.bitsPerPixel == 64
        let byte8 = !info.contains(.floatComponents) && image.bitsPerComponent == 8 && image.bitsPerPixel == 32
        if (float16 || byte8), let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) {
            let row = image.bytesPerRow, bpp = image.bitsPerPixel / 8
            let order = info.intersection(.byteOrderMask)
            let little = order == .byteOrder32Little || order == .byteOrder16Little
            let alphaFirst: Bool = {
                switch image.alphaInfo { case .first, .premultipliedFirst, .noneSkipFirst: return true; default: return false }
            }()
            let (ri, gi, bi): (Int, Int, Int) = little ? (alphaFirst ? (2, 1, 0) : (3, 2, 1)) : (alphaFirst ? (1, 2, 3) : (0, 1, 2))
            for y in 0..<h {
                for x in 0..<w {
                    let p = bytes + y * row + x * bpp
                    let i = y * w + x
                    if float16 {
                        let raw = UnsafeRawPointer(p)
                        let o = alphaFirst ? 1 : 0
                        r[i] = Self.srgb(max(0, Self.half(raw.loadUnaligned(fromByteOffset: (o + 0) * 2, as: UInt16.self))))
                        g[i] = Self.srgb(max(0, Self.half(raw.loadUnaligned(fromByteOffset: (o + 1) * 2, as: UInt16.self))))
                        b[i] = Self.srgb(max(0, Self.half(raw.loadUnaligned(fromByteOffset: (o + 2) * 2, as: UInt16.self))))
                    } else {
                        r[i] = Float(p[ri]) / 255; g[i] = Float(p[gi]) / 255; b[i] = Float(p[bi]) / 255
                    }
                }
            }
            return (w, h, r, g, b)
        }
        // Другой формат буфера: перерисовать в sRGB 8 бит без сглаживания (цвета пересчитает Core Graphics).
        guard let rgba = RenderSketch.rgba(UIImage(cgImage: image), width: w, height: h, interpolation: .none) else { return nil }
        for i in 0..<(w * h) {
            r[i] = Float(rgba[i * 4]) / 255; g[i] = Float(rgba[i * 4 + 1]) / 255; b[i] = Float(rgba[i * 4 + 2]) / 255
        }
        return (w, h, r, g, b)
    }

    /// Линейное → sRGB (как кодирует буфер кадра; то же, что `Live360.encoded`).
    @inline(__always) nonisolated static func srgb(_ linear: Float) -> Float {
        linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
    }

    /// Половинная точность → Float без типа Float16 (как `Live360.half`).
    @inline(__always) nonisolated static func half(_ h: UInt16) -> Float {
        let sign: Float = (h & 0x8000) != 0 ? -1 : 1
        let exp = Int((h >> 10) & 0x1F), frac = Float(h & 0x3FF)
        if exp == 0 { return sign * frac * pow(2, -24) }
        if exp == 31 { return frac == 0 ? sign * .infinity : .nan }
        return sign * (1 + frac / 1024) * pow(2, Float(exp - 15))
    }

    /// Серая картинка 8 бит из байтов.
    nonisolated static func grayImage(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        guard bytes.count >= width * height, let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

// MARK: - Помощники эскиза: классы узлов, камера, пиксели, совмещение, наложение

/// Неизменяемые общие данные помощников (вне главного потока тоже).
private enum SketchNames {
    /// Имена узлов → класс: префикс имени узла или ближайшего предка с именем из таблицы; первое совпадение в таблице.
    static let table: [(prefix: String, kind: SketchClass)] = [
        ("facadeGlass", .glass), ("glass", .glass),
        ("lamp", .lamp),
        ("floor", .floor), ("threshold", .floor), ("walkSlab", .floor),
        ("ceiling", .ceiling), ("wellLiner", .ceiling),
        ("door", .door), ("frame", .door),
        ("furniture-", .furniture), ("decor-", .furniture), ("scan-", .furniture), ("stairRail", .furniture),
        ("wall", .structure), ("trim", .structure), ("facade", .structure), ("roof", .structure), ("foundation", .structure),
        ("parapet", .structure), ("chimney", .structure), ("room-", .structure), ("walkFloor-", .structure),
        ("lawn", .outside), ("tree", .outside), ("fence", .outside), ("terrace", .outside), ("path", .outside),
        ("walkGround", .outside), ("courtyard", .outside), ("walkCourtyard", .outside), ("terrain", .outside),
    ]

    static let context = CIContext()
}

@MainActor enum RenderSketch {
    /// Класс узла по таблице имён.
    nonisolated static func kind(named name: String) -> SketchClass? {
        for entry in SketchNames.table where name.hasPrefix(entry.prefix) { return entry.kind }
        return nil
    }

    /// Код класса узла (`SketchClass` + бит «мир снаружи» для всего под `walkExterior`, для «снаружи» и неба).
    static func semantic(_ node: SCNNode) -> UInt8 {
        var found: SketchClass? = nil
        var exterior = false
        var current: SCNNode? = node
        while let item = current {
            if let name = item.name, !name.isEmpty {
                if name == "walkExterior" { exterior = true }
                if found == nil, let kind = kind(named: name) { found = kind }
            }
            current = item.parent
        }
        let kind = found ?? .structure
        var code = kind.rawValue
        if exterior || kind == .outside || kind == .sky { code |= SketchClass.outsideBit }
        return code
    }

    /// Горизонтальный угол обзора камеры (градусы) для кадра с соотношением сторон `aspect` (ширина / высота).
    nonisolated static func horizontalFOV(_ camera: SCNCamera, aspect: Double) -> Double {
        let fov = Double(camera.fieldOfView)
        guard camera.projectionDirection == .vertical else { return fov }
        let half = tan(fov * Double.pi / 360) * max(0.01, aspect)
        return 2 * atan(half) * 180 / Double.pi
    }

    /// Камера эскиза: горизонтальный угол `fov`, HDR, мягкий SSAO, без bloom, виньетки, размытия и автоэкспозиции.
    static func sketchCamera(from template: SCNCamera?, fov: Double) -> SCNCamera {
        let camera = (template?.copy() as? SCNCamera) ?? SCNCamera()
        camera.projectionDirection = .horizontal
        camera.fieldOfView = CGFloat(fov)
        camera.zNear = 0.02
        camera.zFar = 300
        camera.wantsHDR = true
        camera.screenSpaceAmbientOcclusionIntensity = 0.6
        camera.screenSpaceAmbientOcclusionRadius = 0.2
        camera.bloomIntensity = 0
        camera.vignettingIntensity = 0
        camera.motionBlurIntensity = 0
        camera.wantsDepthOfField = false
        camera.wantsExposureAdaptation = false
        return camera
    }

    /// Картинка как CGImage «верхом вверх».
    nonisolated static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let pixel = CGSize(width: max(1, image.size.width * image.scale), height: max(1, image.size.height * image.scale))
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        return UIGraphicsImageRenderer(size: pixel, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: pixel)) }.cgImage
    }

    /// Пиксели RGBA8 (sRGB) картинки, вписанной ровно в width×height.
    nonisolated static func rgba(_ image: UIImage, width: Int, height: Int) -> [UInt8]? {
        rgba(image, width: width, height: height, interpolation: .high)
    }

    nonisolated static func rgba(_ image: UIImage, width: Int, height: Int, interpolation: CGInterpolationQuality) -> [UInt8]? {
        guard width > 0, height > 0, let cg = upright(image), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let ok: Bool = data.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.interpolationQuality = interpolation
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? data : nil
    }

    /// Яркость картинки на сетке проверки (длинная сторона `longSide`).
    nonisolated static func gray(_ image: UIImage, longSide: Int = RenderVerifier.size) -> GrayMap? {
        guard let cg = upright(image) else { return nil }
        let (w, h) = RenderVerifier.verifySize(width: cg.width, height: cg.height, longSide: longSide)
        return gray(image, width: w, height: h)
    }

    /// Яркость картинки ровно w×h: вписать в 2w×2h и усреднить блоками 2×2 (как сетка эскиза).
    nonisolated static func gray(_ image: UIImage, width w: Int, height h: Int) -> GrayMap? {
        guard w > 0, h > 0, let pixels = rgba(image, width: w * 2, height: h * 2) else { return nil }
        let map = RenderVerifier.luminance(rgba: pixels, width: w * 2, height: h * 2, longSide: max(w, h))
        return map.width == w && map.height == h ? map : nil
    }

    /// Размытая маска (края окна без ступенек).
    nonisolated static func blurred(_ mask: CGImage, radius: Double) -> UIImage {
        let input = CIImage(cgImage: mask)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: input.extent)
        guard let cg = SketchNames.context.createCGImage(output, from: input.extent) else { return UIImage(cgImage: mask) }
        return UIImage(cgImage: cg)
    }

    /// Средний цвет (линейный) картинки внутри маски — на небольшой копии.
    private nonisolated static func meanLinear(_ image: UIImage, mask: UIImage, width: Int, height: Int) -> SIMD3<Double>? {
        guard let pixels = rgba(image, width: width, height: height), let weights = rgba(mask, width: width, height: height) else { return nil }
        func linear(_ v: UInt8) -> Double {
            let c = Double(v) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        var sum = SIMD3<Double>(repeating: 0), total = 0.0
        for i in 0..<(width * height) {
            let wgt = Double(weights[i * 4]) / 255
            guard wgt > 0.01 else { continue }
            sum += SIMD3(linear(pixels[i * 4]), linear(pixels[i * 4 + 1]), linear(pixels[i * 4 + 2])) * wgt
            total += wgt
        }
        return total > 0.5 ? sum / total : nil
    }

    /// `over` поверх `base` через маску (белое — `over`). `matchGain`: яркость `over` в маске подгоняется к `base`
    /// (по каналам, множитель 0,75…1,35), чтобы вид за окном не выпадал из экспозиции кадра.
    nonisolated static func composite(base: UIImage, over: UIImage, mask: UIImage, matchGain: Bool) -> UIImage {
        guard let baseCG = upright(base), let overCG = upright(over), let maskCG = upright(mask) else { return base }
        let extent = CGRect(x: 0, y: 0, width: baseCG.width, height: baseCG.height)
        func fitted(_ cg: CGImage) -> CIImage {
            let image = CIImage(cgImage: cg)
            return image.transformed(by: CGAffineTransform(scaleX: extent.width / max(1, image.extent.width), y: extent.height / max(1, image.extent.height)))
        }
        let baseCI = CIImage(cgImage: baseCG)
        var overCI = fitted(overCG)
        let maskCI = fitted(maskCG)
        if matchGain {
            let sw = 128, sh = max(1, Int((128 * extent.height / max(1, extent.width)).rounded()))
            if let a = meanLinear(base, mask: mask, width: sw, height: sh), let b = meanLinear(over, mask: mask, width: sw, height: sh) {
                func gain(_ x: Double, _ y: Double) -> CGFloat { CGFloat(max(0.75, min(1.35, y > 1e-4 ? x / y : 1))) }
                overCI = overCI.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: gain(a.x, b.x), y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: gain(a.y, b.y), z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: gain(a.z, b.z), w: 0),
                ])
            }
        }
        let blended = overCI.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: baseCI, kCIInputMaskImageKey: maskCI])
        guard let cg = SketchNames.context.createCGImage(blended.cropped(to: extent), from: extent) else { return base }
        return UIImage(cgImage: cg)
    }

    /// Круглая маска с мягким краем (белое внутри): правка рендера по месту.
    nonisolated static func diskMask(size: CGSize, center: CGPoint, radius: CGFloat, feather: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1; format.opaque = true
        let pixel = CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
        return UIGraphicsImageRenderer(size: pixel, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(origin: .zero, size: pixel))
            let outer = max(1, radius + feather / 2), inner = max(0, radius - feather / 2)
            let colors = [UIColor.white.cgColor, UIColor.white.cgColor, UIColor.black.cgColor] as CFArray
            let locations: [CGFloat] = [0, inner / outer, 1]
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else { return }
            cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: outer, options: [])
        }
    }

    /// Кадр ИИ, совмещённый с эскизом: найденный проверкой сдвиг (dx, dy — пиксели сетки `verifySize`) и масштаб
    /// снимаются обратным преобразованием, кадр приводится к размеру эскиза `size` (пиксели). Полоса, открывшаяся
    /// у края при совмещении, заполняется крайними пикселями самого кадра (без второй, сдвинутой копии — иначе
    /// у края двоились бы стены, рамы и наличники).
    nonisolated static func register(_ image: UIImage, to size: CGSize, dx: Double, dy: Double, scale: Double, verifySize: Int = RenderVerifier.size) -> UIImage {
        let pixel = CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
        let (vw, _) = RenderVerifier.verifySize(width: Int(pixel.width), height: Int(pixel.height), longSide: verifySize)
        let factor = Double(pixel.width) / Double(max(1, vw))
        let s = scale > 0.5 && scale < 2 ? scale : 1
        let rect = CGRect(origin: .zero, size: pixel)
        func resized() -> UIImage {
            let format = UIGraphicsImageRendererFormat.default(); format.scale = 1; format.opaque = true
            return UIGraphicsImageRenderer(size: pixel, format: format).image { _ in image.draw(in: rect) }
        }
        guard abs(dx) > 1e-6 || abs(dy) > 1e-6 || abs(s - 1) > 1e-6, let cg = upright(image) else { return resized() }
        let source = CIImage(cgImage: cg)
        guard source.extent.width > 0, source.extent.height > 0 else { return resized() }
        let fitted = source.transformed(by: CGAffineTransform(scaleX: pixel.width / source.extent.width, y: pixel.height / source.extent.height))
        // Точка эскиза p лежит в кадре ИИ в c + (p − c)·s + d  ⇒  точка кадра q рисуется в c + (q − c − d)/s.
        // У Core Image ось y смотрит вверх — сдвиг по вертикали с обратным знаком.
        let cx = Double(pixel.width) / 2, cy = Double(pixel.height) / 2
        let shift = CGAffineTransform(translationX: CGFloat(-cx - dx * factor), y: CGFloat(-cy + dy * factor))
            .concatenating(CGAffineTransform(scaleX: CGFloat(1 / s), y: CGFloat(1 / s)))
            .concatenating(CGAffineTransform(translationX: CGFloat(cx), y: CGFloat(cy)))
        let output = fitted.clampedToExtent().transformed(by: shift).cropped(to: rect)
        guard let result = SketchNames.context.createCGImage(output, from: rect) else { return resized() }
        return UIImage(cgImage: result)
    }
}
