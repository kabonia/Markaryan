import UIKit
import SceneKit
import AVFoundation
import Metal
import simd

// MARK: - Кино‑прогулка, снятая на iPhone.
//
// Новые прогулки (CineProjector): ИИ рисует только опорные кадры — в точных позах на пути тура, строго по 3D‑эскизу,
// с проверкой геометрии (GeometryLockedRender). Кадр видео в любой момент — это точная 3D‑сцена прогулки, на которую
// спроецированы два соседних опорных кадра по их точной глубине из 3D: каждый пиксель стены, пола или мебели берёт цвет
// из того опорного кадра, откуда он виден. Камера идёт по настоящему пути тура — ничего не тянется, не рвётся и не «плывёт».
// Старые кадры без поз (демо, старые туры): плавный наезд и перетекание (без «объёма» из одной картинки — он рвался).

enum CineParallax {
    /// Старые кадры: 5 с на кадр, перетекание 1 с.
    static let shotLength = 5.0
    static let fade = 1.0
    static let fps = 30
    static var step: Double { shotLength - fade }

    static func duration(_ count: Int) -> Double { count > 0 ? Double(count - 1) * step + shotLength : 0 }

    enum Failure: LocalizedError {
        case gpu, writer, frames
        var errorDescription: String? {
            switch self {
            case .gpu, .writer: return "Не получилось записать видео — попробуйте ещё раз.".tr
            case .frames: return "Нужно хотя бы два кадра.".tr
            }
        }
    }

    // MARK: Старые кадры без поз: наезд и перетекание

    /// Какие кадры видны в момент t: нижний, верхний и доля верхнего (перетекание).
    static func position(at t: Double, count: Int) -> (lower: Int, upper: Int, mix: Double) {
        guard count > 0 else { return (0, 0, 0) }
        let upper = min(count - 1, Int(max(0, t) / step))
        let mixing = upper > 0 && t < Double(upper) * step + fade
        let mix = mixing ? WalkMap.smooth(min(1, max(0, (t - Double(upper) * step) / fade))) : 0
        return (mixing ? upper - 1 : upper, upper, mix)
    }

    /// Кадр видео в момент t: наезд камеры (PhotoTourMath.kenBurns) и перетекание в следующий кадр.
    static func picture(frames: [PhotoTourFrame], at t: Double, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let p = position(at: t, count: frames.count)
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            guard frames.indices.contains(p.lower) else { return }
            let u = { (index: Int) -> Double in min(1, max(0, (t - Double(index) * step) / shotLength)) }
            kenBurns(frames[p.lower].image, index: p.lower, u: u(p.lower), size: size, alpha: 1)
            if p.upper != p.lower, p.mix > 0, frames.indices.contains(p.upper) {
                kenBurns(frames[p.upper].image, index: p.upper, u: u(p.upper), size: size, alpha: CGFloat(p.mix))
            }
        }
    }

    private static func kenBurns(_ image: UIImage, index: Int, u: Double, size: CGSize, alpha: CGFloat) {
        let k = PhotoTourMath.kenBurns(index: index, u: u)
        let fill = max(size.width / max(1, image.size.width), size.height / max(1, image.size.height)) * k.scale
        let w = image.size.width * fill, h = image.size.height * fill
        let rect = CGRect(x: (size.width - w) / 2 + k.dx * size.width, y: (size.height - h) / 2 + k.dy * size.height, width: w, height: h)
        image.draw(in: rect, blendMode: .normal, alpha: alpha)
    }

    /// Снять видео из кадров без поз (или без точной сцены). `overlays` — мини‑карта, подписи и знак приложения в самом видео.
    /// Возвращает трек камеры для мини‑карты на экране.
    @MainActor
    static func render(frames: [PhotoTourFrame], map: WalkMap?, title: String, size: CGSize, overlays: Bool, to url: URL,
                       progress: @escaping @MainActor (Double) -> Void) async throws -> CineTrack {
        guard frames.count >= 2 else { throw Failure.frames }
        let writer = try CineVideoWriter(url: url, size: size)
        let total = duration(frames.count)
        let count = max(1, Int(total * Double(fps)))
        let vertical = size.height > size.width
        var samples: [CineTrack.Sample] = []
        do {
            for n in 0..<count {
                try Task.checkCancellation()
                let t = Double(n) / Double(fps)
                let p = position(at: t, count: frames.count)
                let mixing = p.lower != p.upper
                let picture = self.picture(frames: frames, at: t, size: size)
                if n % 3 == 0 {
                    samples.append(CineTrack.Sample(t: t, shot: p.lower, mix: p.mix, a: [0, 0, 0], b: mixing ? [0, 0, 0] : nil))
                }
                let fadeIn = min(1, t / 0.6), fadeOut = min(1, (Double(count - n) / Double(fps)) / 0.6)
                let dark = 1 - min(fadeIn, fadeOut)
                try await writer.append(n) { buffer in
                    if overlays, let map, let a = frames[p.lower].pose {
                        let b = frames[p.upper].pose ?? a
                        let pose = PhotoTourMath.lerp(a, b, p.mix)
                        let shown = p.mix > 0.5 ? p.upper : p.lower
                        let room = frames[shown].room ?? 0
                        let item = map.rooms.indices.contains(room) ? map.rooms[room] : nil
                        let local = t - Double(shown) * step
                        let alpha = min(1, max(0, (local - 0.4) * 2.5)) * min(1, max(0, (shotLength - local - 0.5) * 2.5))
                        WalkthroughVideo.compose(buffer, size: size, frame: picture, map: map, pose: pose, current: room, dark: dark,
                                                 caption: item?.name ?? "", subcaption: item.map { Units.area($0.area) } ?? "",
                                                 captionAlpha: item == nil ? 0 : alpha, vertical: vertical, title: title)
                    } else if overlays {
                        WalkthroughVideo.composePlain(buffer, size: size, frame: picture, dark: dark, vertical: vertical, title: title)
                    } else {
                        draw(picture, into: buffer, size: size, dark: dark)
                    }
                }
                if n % 3 == 0 { progress(Double(n) / Double(count)); await Task.yield() }
            }
            try await writer.finish()
        } catch {
            writer.cancel()
            throw error
        }
        progress(1)
        let starts = (0..<frames.count).map { Double($0) * step }
        return CineTrack(duration: total, shotStarts: starts, shotLength: shotLength, fade: fade, samples: samples)
    }

    /// Кадр в буфер видео без надписей (затемнение в начале, в конце и между кадрами тура).
    static func draw(_ image: UIImage, into buffer: CVPixelBuffer, size: CGSize, dark: Double) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let cg = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                 bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(cg)
        defer { UIGraphicsPopContext() }
        image.draw(in: CGRect(origin: .zero, size: size))
        if dark > 0.001 {
            cg.setFillColor(UIColor.black.withAlphaComponent(CGFloat(min(1, dark))).cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// Чёрный кадр (затемнение между кадрами тура — сцену можно не рисовать).
    static func black(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }
}

// MARK: - Запись MP4 (H.264): кадр за кадром

@MainActor final class CineVideoWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let size: CGSize
    let fps: Int

    init(url: URL, size: CGSize, fps: Int = CineParallax.fps) throws {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        let uhd = max(size.width, size.height) > 2000
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: uhd ? 40_000_000 : 12_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        guard writer.canAdd(input) else { throw CineParallax.Failure.writer }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CineParallax.Failure.writer }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.input = input
        self.adaptor = adaptor
        self.size = size
        self.fps = fps
    }

    /// Кадр номер `n`: `fill` рисует его в буфер — может и в фоне.
    func append(_ n: Int, _ fill: @MainActor (CVPixelBuffer) async -> Void) async throws {
        while !input.isReadyForMoreMediaData {
            // Запись сорвалась (приложение свернули, кончилось место) — «готов» уже не станет: выходим с ошибкой.
            if writer.status != .writing { throw writer.error ?? CineParallax.Failure.writer }
            try await Task.sleep(nanoseconds: 3_000_000)
        }
        guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? CineParallax.Failure.writer }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { throw CineParallax.Failure.writer }
        await fill(buffer)
        _ = adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: CMTimeScale(fps)))
    }

    func finish() async throws {
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CineParallax.Failure.writer }
    }

    /// Остановить запись (ошибка или отмена): недописанный файл не остаётся «готовым».
    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
    }
}

// MARK: - Проектор опорных кадров на точную 3D‑геометрию

/// Отдельная сцена: копии узлов прогулки (стены, пол, мебель, дом и участок) со своими копиями материалов, свет и фон.
/// Живую прогулку не трогает. Каждый материал красит пиксель цветом опорного кадра A или B — если этот пиксель виден
/// из камеры опорного кадра (проверка по его точной глубине); виден из обоих — смесь по `mixAB`; ни из одного —
/// соседние опорные кадры того же кадра тура (C, D), и только потом — освещённый 3D‑материал, проэкспонированный
/// и тонированный, как эскиз опорного кадра (камера видео без HDR, иначе такие места выходили пересвеченными «пятнами 3D»).
@MainActor final class CineProjector {
    /// Опорный кадр для проекции: картинка, точная глубина (м от глаза, как SketchPasses.depth), поза и угол по горизонтали;
    /// `exposure` — экспозиция его эскиза (SketchPasses.exposure, EV): с ней тонируются места, которых не видит ни один кадр.
    /// `sketchWidth` — ширина эскиза в пикселях, с которого снята глубина (тексель глубины i — пиксель эскиза
    /// i·sketchWidth/depth.width, см. SketchPasses.depth); nil — ширина самой картинки. Лучше всего — глубина во весь
    /// кадр (SketchPasses.fullDepth): тогда силуэты полок, книг и косяков проецируются без «ступенек».
    /// `interior` — кадр снят изнутри (стёкла в эскизе спрятаны). Снаружи стекло фасада уже есть в самом кадре:
    /// поверх такой проекции проектор свой тон стекла не кладёт (иначе стекло вышло бы двойным).
    struct Source {
        let id: Int
        let image: UIImage
        let depth: GrayMap
        let pose: WalkPose
        let fov: Double
        var exposure: Float? = nil
        var sketchWidth: Int? = nil
        var interior: Bool = true
    }

    /// Что снимать: кадры тура (путь камеры), их опорные кадры (по времени) и где взять каждый опорный кадр.
    struct Path {
        let map: WalkMap
        let shots: [WalkShot]
        let keys: [CineKeyframe]
        /// Номер кадра фото‑тура для комнаты — подписи и мини‑карта плеера (CineTrack.Sample.shot).
        let frameOf: [Int: Int]
        /// Опорный кадр по CineKeyframe.index; nil — кадра нет (пиксели возьмут соседние кадры или 3D).
        /// Асинхронно: эскиз глубины кадра разбирается вне главного потока.
        let source: @MainActor (Int) async -> Source?
    }

    private struct Slot {
        let image: SCNMaterialProperty
        let depth: SCNMaterialProperty
        let viewProjection: simd_float4x4
        let eye: SIMD3<Float>
        let exposure: Float?
        /// Где в текселе глубины лежит его значение, доля текселя (0,25 у глубины половинного размера, 0,5 — во весь кадр).
        let depthOffset: Float
        /// Кадр снят изнутри (Source.interior).
        let interior: Bool
    }

    private static let letters = ["A", "B", "C", "D"]

    let scene = SCNScene()
    private let camera = SCNNode()
    /// Сфера неба вокруг камеры видео (см. init).
    private let sky = SCNNode()
    private let renderer: SCNRenderer
    private let device: MTLDevice
    private var materials: [SCNMaterial] = []
    private var cache: [Int: Slot] = [:]
    private var recent: [Int] = []
    private var failed = Set<Int>()
    private var bound: [Int?] = [nil, nil, nil, nil]
    private var mixValue: Float = -1
    private var evValue: Float = .nan
    /// Экспозиция и белая точка камеры прогулки — для мест без опорного кадра, если у кадров нет своей экспозиции.
    private let baseExposure: Float
    private let whitePoint: Float
    /// Стёкла окон и дверей проектора (чистое стекло ClearGlass поверх проекции).
    private var glassNodes: [SCNNode] = []
    /// Опорный кадр момента снят снаружи — стекло уже в его картинке, своё не кладётся.
    private var keyHasGlass = false

    /// Рисовать ли стёкла (проверка CI сравнивает проекцию без стекла с 3D без стекла, а пропускание — отдельно).
    var showsGlass = true {
        didSet { updateGlass() }
    }

    /// Сцена проектора — из сцены прогулки (дизайн включён, как в эскизах опорных кадров).
    init(stage: WalkthroughStage, device: MTLDevice) {
        self.device = device
        renderer = SCNRenderer(device: device, options: nil)
        baseExposure = Float(stage.camera.camera?.exposureOffset ?? -0.2)
        whitePoint = Float(max(0.5, stage.camera.camera?.whitePoint ?? 1.6))
        let wasAfter = stage.after
        if !wasAfter { stage.setAfter(true) }
        defer { if !wasAfter { stage.setAfter(false) } }

        scene.background.contents = stage.scene.background.contents
        scene.background.intensity = stage.scene.background.intensity
        scene.background.contentsTransform = stage.scene.background.contentsTransform
        scene.lightingEnvironment.contents = stage.scene.lightingEnvironment.contents
        scene.lightingEnvironment.intensity = stage.scene.lightingEnvironment.intensity

        var made: [SCNMaterial] = []
        var panes: [SCNNode] = []
        let roots = stage.sketchRoots
        for root in roots {
            let copy = root.clone()
            copy.simdTransform = root.simdWorldTransform
            scene.rootNode.addChildNode(copy)
            copy.enumerateHierarchy { node, _ in
                node.camera = nil
                if let light = node.light { node.light = light.copy() as? SCNLight }
                if let name = node.name, name.hasPrefix("hotspot") || name == "beacon" { node.isHidden = true }
                // Как в проходе глубины (SketchRig): почти невидимый узел не рисуется, остальные — непрозрачные.
                if node.opacity <= 0.01 { node.isHidden = true } else { node.opacity = 1 }
                guard let original = node.geometry else { return }
                // Стекло не проецируется: глубина опорного кадра смотрит сквозь него — вид наружу ложится на сам двор,
                // с честным параллаксом, а не плоской картинкой на стекле. Поверх проекции — едва заметный неосвещённый
                // тон стекла (без опорного кадра): окно читается стеклом, а отражения ламп из кадров не «запекаются» во двор.
                if SketchClass.of(RenderSketch.semantic(node)) == .glass {
                    guard let glass = original.copy() as? SCNGeometry else { node.geometry = nil; return }
                    glass.levelsOfDetail = nil
                    let count = max(1, glass.materials.count)
                    glass.materials = (0..<count).map { _ in CineProjector.glassTint() }
                    node.geometry = glass
                    node.castsShadow = false
                    node.renderingOrder = 100
                    if !node.isHidden { panes.append(node) }
                    return
                }
                // Чего нет в проходе глубины (полностью прозрачное или не пишущее цвет), того нет и у проектора.
                if !CineProjector.isDrawn(original) { node.geometry = nil; return }
                guard let geometry = original.copy() as? SCNGeometry else { return }
                geometry.levelsOfDetail = nil
                let first = original.firstMaterial
                geometry.materials = geometry.materials.map { source in
                    let m = (source.copy() as? SCNMaterial) ?? SCNMaterial()
                    // Непрозрачная поверхность с записью глубины — ровно как у прохода глубины опорного кадра
                    // (душевое стекло, стекло ограждения, свечение маяка иначе перекрывались бы в случайном порядке).
                    m.transparency = 1
                    m.transparencyMode = .aOne
                    m.blendMode = .replace
                    m.writesToDepthBuffer = true
                    m.readsFromDepthBuffer = true
                    m.colorBufferWriteMask = .all
                    m.isDoubleSided = first?.isDoubleSided ?? m.isDoubleSided
                    m.cullMode = first?.cullMode ?? m.cullMode
                    CineProjector.dress(m, sky: false)
                    made.append(m)
                    return m
                }
                node.geometry = geometry
            }
        }

        // Небо и всё, что дальше точной глубины (≥ Live360.maxDepth): сфера вокруг камеры видео с той же проекцией.
        // Где опорный кадр видел небо или даль, пиксель берёт его цвет (с его экспозицией и видом за окном);
        // где ни один кадр этого направления не видел — сфера пропускает пиксель, и виден обычный фон сцены.
        let dome = SCNSphere(radius: 250)
        dome.segmentCount = 96
        let skyMaterial = SCNMaterial()
        skyMaterial.lightingModel = .constant
        skyMaterial.diffuse.contents = UIColor.black
        skyMaterial.isDoubleSided = false
        skyMaterial.cullMode = .front
        skyMaterial.blendMode = .replace
        skyMaterial.writesToDepthBuffer = true
        skyMaterial.readsFromDepthBuffer = true
        CineProjector.dress(skyMaterial, sky: true)
        dome.materials = [skyMaterial]
        made.append(skyMaterial)
        sky.geometry = dome
        sky.name = "cineSky"
        sky.castsShadow = false
        scene.rootNode.addChildNode(sky)
        materials = made
        glassNodes = panes
        set(NSNumber(value: whitePoint), "cineWhite")

        // Свет прогулки (солнце, общий, светильники комнат) — копиями: им освещены места, которых не видно ни с одного кадра.
        let skip = Set(roots.map { ObjectIdentifier($0) })
        for child in stage.scene.rootNode.childNodes where !skip.contains(ObjectIdentifier(child)) && child !== stage.camera {
            var lit = false
            child.enumerateHierarchy { node, stop in
                if node.light != nil { lit = true; stop.pointee = true }
            }
            guard lit else { continue }
            let copy = child.clone()
            copy.enumerateHierarchy { node, _ in
                node.geometry = nil
                node.camera = nil
                if let light = node.light { node.light = light.copy() as? SCNLight }
            }
            copy.simdTransform = child.simdWorldTransform
            scene.rootNode.addChildNode(copy)
        }

        // Камера видео: без HDR и эффектов экрана — пиксели опорных кадров выходят в видео как нарисованы.
        let lens = SCNCamera()
        lens.projectionDirection = .horizontal
        lens.fieldOfView = CGFloat(CinePath.videoFOV)
        lens.zNear = 0.02
        lens.zFar = 300
        lens.wantsHDR = false
        lens.wantsExposureAdaptation = false
        lens.screenSpaceAmbientOcclusionIntensity = 0
        lens.bloomIntensity = 0
        lens.vignettingIntensity = 0
        lens.motionBlurIntensity = 0
        lens.wantsDepthOfField = false
        camera.camera = lens
        scene.rootNode.addChildNode(camera)
        renderer.scene = scene
        renderer.pointOfView = camera
    }

    /// Сколько материалов одето проекцией (для проверки CI).
    var materialCount: Int { materials.count }

    /// Сколько стёкол у проектора (для проверки CI).
    var glassCount: Int { glassNodes.count }

    private func updateGlass() {
        let hidden = !showsGlass || keyHasGlass
        for node in glassNodes where node.isHidden != hidden { node.isHidden = hidden }
    }

    /// Шейдер проекции и пустые опорные кадры; `sky` — материал сферы неба (без опорного кадра пиксель пропускается).
    private static func dress(_ m: SCNMaterial, sky: Bool) {
        let placeholder = SCNMaterialProperty(contents: UIColor.white)
        let zero = NSNumber(value: Float(0))
        var modifiers = m.shaderModifiers ?? [:]
        modifiers[.fragment] = CineProjector.shader
        m.shaderModifiers = modifiers
        for letter in CineProjector.letters {
            m.setValue(placeholder, forKey: "img" + letter)
            m.setValue(placeholder, forKey: "dep" + letter)
            m.setValue(NSValue(scnMatrix4: SCNMatrix4Identity), forKey: "vp" + letter)
            m.setValue(NSValue(scnVector3: SCNVector3(0, 0, 0)), forKey: "eye" + letter)
            m.setValue(NSNumber(value: Float(0.25)), forKey: "dof" + letter)
            m.setValue(zero, forKey: "use" + letter)
        }
        m.setValue(zero, forKey: "mixAB")
        m.setValue(zero, forKey: "cineEV")
        m.setValue(NSNumber(value: Float(1.6)), forKey: "cineWhite")
        m.setValue(NSNumber(value: Float(sky ? 1 : 0)), forKey: "cineSky")
    }

    /// Тон оконного стекла поверх проекции — то же чистое стекло, что в прогулке (ClearGlass): без проекции, без записи
    /// глубины и без бликов ламп — за ним виден спроецированный двор, ровно как в 3D.
    private static func glassTint() -> SCNMaterial {
        ClearGlass.material()
    }

    /// Та же проверка, что у прохода глубины (RenderSketch): геометрия видна, если хоть один материал не прозрачен и пишет цвет.
    private static func isDrawn(_ geometry: SCNGeometry) -> Bool {
        guard !geometry.materials.isEmpty else { return true }
        return geometry.materials.contains { $0.transparency > 0.01 && !$0.colorBufferWriteMask.isEmpty }
    }

    // MARK: Кадр

    /// Опорные кадры A, B (вокруг момента), запасные C, D и доля B. Картинки грузятся один раз (последние шесть — в памяти);
    /// разбор картинки и глубины в текстуры идёт вне главного потока.
    func show(_ ids: [Int?], mix: Double, source: @MainActor (Int) async -> Source?) async {
        for (k, letter) in Self.letters.enumerated() {
            let id: Int? = k < ids.count ? ids[k] : nil
            guard id != bound[k] else { continue }
            if let id, let slot = await slot(id, source: source) {
                bind(letter, slot)
                bound[k] = id
            } else {
                if bound[k] != nil { set(NSNumber(value: Float(0)), "use" + letter) }
                bound[k] = nil
            }
        }
        let value = Float(min(1, max(0, mix)))
        if value != mixValue {
            set(NSNumber(value: value), "mixAB")
            mixValue = value
        }
        // Стекло — по кадру, который сейчас главный: снят снаружи — стекло фасада уже в его картинке.
        let main = value < 0.5 ? (bound[0] ?? bound[1]) : (bound[1] ?? bound[0])
        let outside = main.flatMap { cache[$0] }.map { !$0.interior } ?? false
        if outside != keyHasGlass {
            keyHasGlass = outside
            updateGlass()
        }
        // Места без опорного кадра — с экспозицией кадров вокруг момента (A и B — по доле B), как их эскизы.
        let a = bound[0].flatMap { cache[$0]?.exposure }, b = bound[1].flatMap { cache[$0]?.exposure }
        var ev = baseExposure
        if let a, let b { ev = a + (b - a) * value } else if let one = a ?? b { ev = one }
        if ev != evValue {
            set(NSNumber(value: ev), "cineEV")
            evValue = ev
        }
    }

    /// Кадр видео из позы на плане (глаз на высоте WalkMap.eye, как у прогулки и эскизов).
    func picture(_ pose: WalkPose, size: CGSize, fov: Double = CinePath.videoFOV, time: Double = 0) -> UIImage {
        camera.camera?.fieldOfView = CGFloat(fov)
        camera.simdTransform = Self.transform(pose)
        sky.simdPosition = Self.eye(pose)
        let uhd = max(size.width, size.height) > 2000
        return renderer.snapshot(atTime: time, with: size, antialiasingMode: uhd ? .multisampling2X : .multisampling4X)
    }

    /// Номера опорных кадров для момента t кадра тура `shot`: A и B вокруг t, C — перед A, D — после B; доля B.
    static func slots(_ t: Double, keys: [CineKeyframe], shot: Int) -> (ids: [Int?], mix: Double) {
        guard let pair = CinePath.bracket(t, keyframes: keys, shot: shot) else { return ([nil, nil, nil, nil], 0) }
        let second: Int? = pair.b != pair.a ? keys[pair.b].index : nil
        let before: Int? = pair.a > 0 && keys[pair.a - 1].shot == shot ? keys[pair.a - 1].index : nil
        let next = max(pair.a, pair.b) + 1
        let after: Int? = next < keys.count && keys[next].shot == shot ? keys[next].index : nil
        return ([keys[pair.a].index, second, before, after], second == nil ? 0 : pair.mix)
    }

    // MARK: Видео

    /// Снять путь тура: 30 кадров в секунду, камера в точных позах тура, переходы между комнатами — через затемнение
    /// (как WalkMap.tourFrame), без двойной экспозиции разных комнат. `overlays` — мини‑карта и подписи в самом видео.
    /// Трек камеры — точные позы 10 раз в секунду.
    func film(_ path: Path, size: CGSize, overlays: Bool, title: String, fov: Double = CinePath.videoFOV, to url: URL,
              progress: @escaping @MainActor (Double) -> Void) async throws -> CineTrack {
        let shots = path.shots
        let total = WalkMap.duration(shots)
        guard total > 0 else { throw CineParallax.Failure.frames }
        let fps = CineParallax.fps
        let count = max(1, Int(total * Double(fps)))
        var starts: [Double] = []
        var elapsed = 0.0
        for shot in shots { starts.append(elapsed); elapsed += shot.duration }
        let frameCount = max(0, (path.frameOf.values.max() ?? -1) + 1)
        var shotStarts = [Double](repeating: 0, count: frameCount)
        var placed = Set<Int>()
        for (s, shot) in shots.enumerated() {
            guard let f = path.frameOf[shot.room], shotStarts.indices.contains(f), !placed.contains(f) else { continue }
            shotStarts[f] = starts[s]
            placed.insert(f)
        }
        let writer = try CineVideoWriter(url: url, size: size, fps: fps)
        let blank = CineParallax.black(size)
        let vertical = size.height > size.width
        var samples: [CineTrack.Sample] = []
        do {
            for n in 0..<count {
                try Task.checkCancellation()
                let t = Double(n) / Double(fps)
                guard let frame = WalkMap.tourFrame(shots, at: t) else { break }
                let shot = shots[frame.shot]
                let local = t - starts[frame.shot]
                let ending = min(1, max(0, (total - t) / 0.6))
                let dark = max(frame.dark, 1 - ending)
                var picture = blank
                if dark < 0.995 {
                    let slots = Self.slots(t, keys: path.keys, shot: frame.shot)
                    await show(slots.ids, mix: slots.mix, source: path.source)
                    picture = self.picture(frame.pose, size: size, fov: fov, time: t)
                }
                let room = shot.room
                let index = path.frameOf[room] ?? 0
                if n % 3 == 0 {
                    // Подпись комнаты гаснет вместе с кадром тура перед переходом в следующую комнату.
                    var mix = 0.0
                    let toEnd = shot.duration - local
                    if frame.shot + 1 < shots.count, path.frameOf[shots[frame.shot + 1].room] == index + 1, toEnd < 0.45 {
                        mix = min(1, max(0, 1 - toEnd / 0.45))
                    }
                    samples.append(CineTrack.Sample(t: t, shot: index, mix: mix, a: [0, 0, 0], b: nil,
                                                    p: [frame.pose.x, frame.pose.y, frame.pose.yaw, frame.pose.pitch]))
                }
                let shown = picture
                try await writer.append(n) { buffer in
                    if overlays {
                        let item = path.map.rooms.indices.contains(room) ? path.map.rooms[room] : nil
                        let alpha = min(1, max(0, (local - 0.4) * 2.5)) * min(1, max(0, (shot.duration - local - 0.5) * 2.5))
                        WalkthroughVideo.compose(buffer, size: size, frame: shown, map: path.map, pose: frame.pose, current: room, dark: dark,
                                                 caption: item?.name ?? "", subcaption: item.map { Units.area($0.area) } ?? "",
                                                 captionAlpha: item == nil ? 0 : alpha, vertical: vertical, title: title)
                    } else {
                        CineParallax.draw(shown, into: buffer, size: size, dark: dark)
                    }
                }
                if n % 3 == 0 { progress(Double(n) / Double(count)); await Task.yield() }
            }
            try await writer.finish()
        } catch {
            writer.cancel()
            throw error
        }
        progress(1)
        return CineTrack(duration: total, shotStarts: shotStarts, shotLength: total / Double(max(1, shots.count)), fade: 0.45, samples: samples)
    }

    // MARK: Опорные кадры → текстуры

    private func slot(_ id: Int, source: @MainActor (Int) async -> Source?) async -> Slot? {
        if let hit = cache[id] {
            recent.removeAll { $0 == id }
            recent.append(id)
            return hit
        }
        guard !failed.contains(id), let item = await source(id) else {
            // Остановленная съёмка — не повод навсегда считать кадр пропавшим.
            if !Task.isCancelled { failed.insert(id) }
            return nil
        }
        guard let made = await makeSlot(item) else {
            failed.insert(id)
            return nil
        }
        cache[id] = made
        recent.append(id)
        while cache.count > 6, let old = recent.first(where: { !bound.contains($0) && $0 != id }) {
            recent.removeAll { $0 == old }
            cache[old] = nil
        }
        return made
    }

    private func makeSlot(_ item: Source) async -> Slot? {
        let device = self.device
        // Попиксельная работа (разбор картинки 2K, глубина) — вне главного потока.
        let made = await Task.detached(priority: .userInitiated) { () -> Textures? in
            Self.textures(item, device: device)
        }.value
        guard let made else { return nil }
        let aspect = Double(made.image.width) / Double(max(1, made.image.height))
        // Тексель глубины i хранит пиксель эскиза i·s (s = ширина эскиза / ширина глубины, у SketchPasses.depth — 2),
        // его центр — (i·s + 0,5)/ширина эскиза, то есть (i + 0,5/s)/ширина глубины.
        let sketchWidth = Double(max(1, item.sketchWidth ?? made.image.width))
        let offset = Float(min(0.5, max(0, 0.5 * Double(max(1, item.depth.width)) / sketchWidth)))
        return Slot(image: SCNMaterialProperty(contents: made.image), depth: SCNMaterialProperty(contents: made.depth),
                    viewProjection: Self.viewProjection(item.pose, fov: item.fov, aspect: aspect), eye: Self.eye(item.pose),
                    exposure: item.exposure, depthOffset: offset, interior: item.interior)
    }

    /// Текстуры опорного кадра: картинка sRGB и глубина r32Float (готовые текстуры Metal можно передавать между потоками).
    private struct Textures: @unchecked Sendable {
        let image: MTLTexture
        let depth: MTLTexture
    }

    nonisolated private static func textures(_ item: Source, device: MTLDevice) -> Textures? {
        // Глубина кодируется до Live360.maxDepth (64 м): всё дальше читается как ≈ 64 м. Такая «насыщенная» глубина —
        // это даль (газон, сосны, улица, холмы за окном), а не стена на 64 м: считаем её открытой, как небо.
        let far = Live360.maxDepth * 0.99
        let values = silhouettes(item.depth.values.map { $0 >= far ? Float.infinity : $0 }, width: item.depth.width, height: item.depth.height)
        guard let image = texture(item.image, device: device),
              let depth = Live360.depthTexture(values, width: item.depth.width, height: item.depth.height, device: device) else { return nil }
        return Textures(image: image, depth: depth)
    }

    /// Метка силуэта в знаке глубины: пиксель, у которого хоть один из 8 соседей — другая поверхность (скачок больше
    /// max(5 см, 3 %) или небо рядом с предметом), хранится как −d. В кадре со сглаживанием такой пиксель — смесь
    /// переднего плана и фона; шейдер берёт его в краевой выборке с малым весом (без «гребёнки» и обрывков косяка).
    /// Небо и даль (бесконечность) не метятся. Чистая работа с массивом — на любом потоке.
    nonisolated static func silhouettes(_ depth: [Float], width: Int, height: Int) -> [Float] {
        guard width > 0, height > 0, depth.count >= width * height else { return depth }
        var out = depth
        func jump(_ a: Float, _ b: Float) -> Bool {
            guard b.isFinite else { return true }
            return abs(a - b) > max(0.05, 0.03 * min(a, b))
        }
        depth.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for y in 0..<height {
                    let y0 = max(0, y - 1), y1 = min(height - 1, y + 1)
                    for x in 0..<width {
                        let i = y * width + x
                        let d = src[i]
                        guard d.isFinite, d > 0 else { continue }
                        let x0 = max(0, x - 1), x1 = min(width - 1, x + 1)
                        var edge = false
                        var yy = y0
                        while !edge && yy <= y1 {
                            var xx = x0
                            while xx <= x1 {
                                if (xx != x || yy != y) && jump(d, src[yy * width + xx]) { edge = true; break }
                                xx += 1
                            }
                            yy += 1
                        }
                        if edge { dst[i] = -d }
                    }
                }
            }
        }
        return out
    }

    private func bind(_ letter: String, _ slot: Slot) {
        let vp = NSValue(scnMatrix4: SCNMatrix4(slot.viewProjection))
        let eye = NSValue(scnVector3: SCNVector3(slot.eye.x, slot.eye.y, slot.eye.z))
        let one = NSNumber(value: Float(1))
        let offset = NSNumber(value: slot.depthOffset)
        for m in materials {
            m.setValue(slot.image, forKey: "img" + letter)
            m.setValue(slot.depth, forKey: "dep" + letter)
            m.setValue(vp, forKey: "vp" + letter)
            m.setValue(eye, forKey: "eye" + letter)
            m.setValue(offset, forKey: "dof" + letter)
            m.setValue(one, forKey: "use" + letter)
        }
    }

    private func set(_ value: Any, _ key: String) {
        for m in materials { m.setValue(value, forKey: key) }
    }

    /// Картинка → текстура sRGB (строка 0 — верх кадра, как у глубины SketchPasses.depth). Можно вне главного потока.
    nonisolated static func texture(_ image: UIImage, device: MTLDevice) -> MTLTexture? {
        let w = Int((image.size.width * image.scale).rounded()), h = Int((image.size.height * image.scale).rounded())
        guard w > 0, h > 0, let pixels = RenderSketch.rgba(image, width: w, height: h) else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: w, height: h, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        pixels.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: base, bytesPerRow: w * 4)
        }
        return texture
    }

    // MARK: Камера по позе

    static func eye(_ pose: WalkPose) -> SIMD3<Float> { SIMD3<Float>(Float(pose.x), Float(WalkMap.eye), Float(pose.y)) }

    /// Положение камеры — как WalkthroughStage.place: глаз на высоте WalkMap.eye, взгляд по yaw и pitch.
    static func transform(_ pose: WalkPose) -> simd_float4x4 {
        let node = SCNNode()
        let position = Self.eye(pose)
        let look = SIMD3<Float>(Float(cos(pose.yaw) * cos(pose.pitch)), Float(sin(pose.pitch)), Float(sin(pose.yaw) * cos(pose.pitch)))
        node.simdPosition = position
        node.simdLook(at: position + look, up: SIMD3<Float>(0, 1, 0), localFront: SIMD3<Float>(0, 0, -1))
        return node.simdTransform
    }

    /// Мир → кадр: clip = vp · (x, y, z, 1); u = x/w·½+½, v = ½−y/w·½ (v вниз, как строки картинки); w > 0 — перед камерой.
    static func viewProjection(_ pose: WalkPose, fov: Double, aspect: Double) -> simd_float4x4 {
        let view = simd_inverse(transform(pose))
        let tanH = Float(tan(max(1, min(170, fov)) * .pi / 360))
        let tanV = tanH / Float(max(0.1, aspect))
        let projection = simd_float4x4(columns: (SIMD4<Float>(1 / tanH, 0, 0, 0), SIMD4<Float>(0, 1 / tanV, 0, 0),
                                                 SIMD4<Float>(0, 0, 0, -1), SIMD4<Float>(0, 0, 0, 0)))
        return projection * view
    }

    // MARK: Шейдер

    /// Пиксель берёт цвет опорного кадра, если виден из его камеры. Проверка видимости — по точной глубине кадра:
    /// - тексель глубины — ближайший к точке с поправкой на то, где в нём лежит значение (`dof`: 0,5 у глубины во весь
    ///   кадр, 0,25 у глубины половинного размера — она берёт левый верхний пиксель блока 2×2);
    /// - допуск — в метрах по наклону самой поверхности, как её видит кадр (производные считаются до любых ветвлений):
    ///   пол под скользящим углом получает свой допуск, а подушка на подушке или стул у стола — нет; у близких к камере
    ///   приёмников (стол, поднос) допуск не больше 1–3 см — точки за низким бортиком не «видны» сквозь него;
    /// - окно глубины находит края (силуэты и заслонения): у глубины во весь кадр — ровно те 2×2 пикселя, из которых
    ///   складывается сглаженный цвет картинки, у половинной — 3×3 текселя. Чистая точка берёт сглаженный цвет картинки;
    ///   точка у края — сглаживание только по тем из 4 пикселей картинки вокруг неё, что лежат на её же поверхности
    ///   (пиксели‑силуэты со смесью переднего плана и фона — с весом 0,15, метка в знаке глубины), и лишь когда чистой
    ///   нет ни в одном кадре.
    /// Порядок: A и B чистые — смесь по `mixAB`, где ближе по направлению луча к камере видео кадр весит больше (параллакс
    /// близких предметов не двоится), со сходом у краёв кадра (без швов); один из них — он (у края кадра плавно уходит
    /// к C/D или к 3D); затем C/D; затем краевые точки A/B, потом C/D; небо без кадра пропускается. Места, которых
    /// не видит ни один опорный кадр, — освещённый 3D‑цвет с экспозицией эскиза (cineEV) и той же кривой тона с белой
    /// точкой (cineWhite), что у HDR‑камеры эскиза: без пересвеченных «пятен 3D» рядом с кадрами ИИ.
    static let shader: String = {
        var arguments = "#pragma arguments\nfloat mixAB;\nfloat cineSky;\nfloat cineEV;\nfloat cineWhite;\n"
        for letter in letters {
            arguments += "texture2d<float> img\(letter);\ntexture2d<float> dep\(letter);\nfloat4x4 vp\(letter);\nfloat3 eye\(letter);\nfloat dof\(letter);\nfloat use\(letter);\n"
        }
        var body = """
        #pragma body
        float3 cineWorld = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float3 cineCam = scn_frame.inverseViewTransform[3].xyz;
        float3 cineRay = normalize(cineWorld - cineCam);
        constexpr sampler cineLinear(coord::normalized, filter::linear, address::clamp_to_edge);
        constexpr sampler cineNearest(coord::normalized, filter::nearest, address::clamp_to_edge);

        """
        // На букву: uv и расстояние до глаза кадра и их производные — до ветвлений; slope — на сколько метров меняется
        // расстояние поверхности от кадра за один тексель глубины; spans — окно глубины пересекает силуэт или заслонение
        // (разброс больше, чем у самой поверхности на этом наклоне); cineAng — угол между лучом кадра и лучом видео.
        // Небо/даль в глубине — бесконечность; она сразу зажимается до 1e6 м: шейдеры Metal собираются с fast math,
        // где isinf и арифметика с inf/NaN не определены. Знак глубины — метка силуэта (см. `silhouettes`).
        for letter in letters {
            let L = letter
            body += """
            float4 cineClip\(L) = vp\(L) * float4(cineWorld, 1.0);
            float cineW\(L) = max(cineClip\(L).w, 0.01);
            float2 cineUV\(L) = float2(cineClip\(L).x / cineW\(L) * 0.5 + 0.5, 0.5 - cineClip\(L).y / cineW\(L) * 0.5);
            float cineDist\(L) = length(cineWorld - eye\(L));
            float2 cineUx\(L) = dfdx(cineUV\(L));
            float2 cineUy\(L) = dfdy(cineUV\(L));
            float cineDx\(L) = dfdx(cineDist\(L));
            float cineDy\(L) = dfdy(cineDist\(L));
            float cineDet\(L) = cineUx\(L).x * cineUy\(L).y - cineUy\(L).x * cineUx\(L).y;
            float2 cineG\(L) = abs(cineDet\(L)) > 1e-14
                ? float2(cineUy\(L).y * cineDx\(L) - cineUx\(L).y * cineDy\(L), cineUx\(L).x * cineDy\(L) - cineUy\(L).x * cineDx\(L)) / cineDet\(L)
                : float2(0.0);
            float cineAng\(L) = acos(clamp(dot(normalize(cineWorld - eye\(L)), cineRay), -1.0, 1.0));
            float4 cineGot\(L) = float4(0.0);
            float cineEdge\(L) = 0.0;
            if (use\(L) > 0.5 && cineClip\(L).w > 0.01) {
                float2 uv = cineUV\(L);
                float inside = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
                if (inside > 0.0) {
                    float2 ds = float2(float(dep\(L).get_width()), float(dep\(L).get_height()));
                    float2 isz = float2(float(img\(L).get_width()), float(img\(L).get_height()));
                    float off = dof\(L);
                    int2 last = int2(ds) - 1;
                    int2 ilast = int2(isz) - 1;
                    bool full = off > 0.375;
                    int2 c = clamp(int2(floor(uv * ds - off + 0.5)), int2(0), last);
                    int2 base = full ? int2(floor(uv * ds - off)) : c - int2(1);
                    int span = full ? 2 : 3;
                    float slope = abs(cineG\(L).x) / ds.x + abs(cineG\(L).y) / ds.y;
                    float bias = min(0.005 + 0.75 * slope + 0.002 * cineDist\(L), 0.02 + 0.08 * cineDist\(L));
                    if (cineDist\(L) < 2.0) { bias = min(bias, 0.01 + 0.01 * cineDist\(L)); }
                    float dCen = min(abs(dep\(L).sample(cineNearest, (float2(c) + 0.5) / ds).r), 1e6);
                    float dMin = 1e9;
                    float dMax = 0.0;
                    for (int j = 0; j < span; j++) {
                        for (int i = 0; i < span; i++) {
                            int2 t = clamp(base + int2(i, j), int2(0), last);
                            float d = min(abs(dep\(L).sample(cineNearest, (float2(t) + 0.5) / ds).r), 1e6);
                            dMin = min(dMin, d);
                            dMax = max(dMax, d);
                        }
                    }
                    bool spans = dMax - dMin > dMin * 0.02 + 0.02 + min(2.5 * slope, 0.1 * cineDist\(L));
                    if (!spans && cineDist\(L) <= dCen + bias) {
                        cineGot\(L) = float4(img\(L).sample(cineLinear, uv).rgb, 1.0);
                        cineEdge\(L) = smoothstep(0.0, 0.035, inside);
                    } else if (spans) {
                        float2 p = uv * isz - 0.5;
                        int2 p0 = int2(floor(p));
                        float2 f = p - float2(p0);
                        float4 acc = float4(0.0);
                        for (int k = 0; k < 4; k++) {
                            int2 o = int2(k & 1, k >> 1);
                            int2 q = clamp(p0 + o, int2(0), ilast);
                            int2 qd = clamp(int2(floor((float2(q) + 0.5) * ds / isz - off + 0.5)), int2(0), last);
                            float raw = dep\(L).sample(cineNearest, (float2(qd) + 0.5) / ds).r;
                            float dq = min(abs(raw), 1e6);
                            bool same = (dq >= 1e6 && cineSky > 0.5) || abs(cineDist\(L) - dq) <= bias;
                            float w = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y);
                            w = same ? max(w, 0.001) * (raw < 0.0 ? 0.15 : 1.0) : 0.0;
                            acc += float4(img\(L).sample(cineNearest, (float2(q) + 0.5) / isz).rgb * w, w);
                        }
                        if (acc.a > 0.0) {
                            cineGot\(L) = float4(acc.rgb / acc.a, 0.5);
                            cineEdge\(L) = smoothstep(0.0, 0.035, inside);
                        }
                    }
                }
            }

            """
        }
        body += """
        float3 cineColor = _output.color.rgb;
        float3 cineLit = max(cineColor, float3(0.0)) * exp2(cineEV);
        float cineW2 = max(cineWhite * cineWhite, 0.25);
        float3 cineFlat = min(cineLit * (1.0 + cineLit / cineW2) / (1.0 + cineLit), float3(1.0));
        bool cineCleanA = cineGotA.a > 0.75;
        bool cineCleanB = cineGotB.a > 0.75;
        bool cineCleanC = cineGotC.a > 0.75;
        bool cineCleanD = cineGotD.a > 0.75;
        bool cineAnyA = cineGotA.a > 0.25;
        bool cineAnyB = cineGotB.a > 0.25;
        bool cineAnyC = cineGotC.a > 0.25;
        bool cineAnyD = cineGotD.a > 0.25;
        bool cineOpen = cineSky > 0.5;
        float4 cineRest = float4(cineFlat, cineOpen ? 0.0 : 1.0);
        if (cineCleanC && cineCleanD) {
            cineRest = float4(mix(cineGotC.rgb, cineGotD.rgb, mixAB), 1.0);
        } else if (cineCleanC) {
            cineRest = float4(cineGotC.rgb, 1.0);
        } else if (cineCleanD) {
            cineRest = float4(cineGotD.rgb, 1.0);
        }
        if (cineCleanA && cineCleanB) {
            // Вес кадра — доля по времени × сход у края кадра ÷ угол между его лучом и лучом видео: в опорных позах
            // ровно A или B (без скачка при смене пары), между ними ближе по направлению кадр весит больше.
            float cineWA = (1.0 - mixAB) * cineEdgeA / (0.001 + cineAngA);
            float cineWB = mixAB * cineEdgeB / (0.001 + cineAngB);
            float m = cineWA + cineWB > 1e-6
                ? cineWB / (cineWA + cineWB)
                : clamp(mixAB + (1.0 - cineEdgeA) * (1.0 - mixAB) - (1.0 - cineEdgeB) * mixAB, 0.0, 1.0);
            cineColor = mix(cineGotA.rgb, cineGotB.rgb, m);
        } else if (cineCleanA || cineCleanB) {
            float3 one = cineCleanA ? cineGotA.rgb : cineGotB.rgb;
            float edge = cineCleanA ? cineEdgeA : cineEdgeB;
            cineColor = cineRest.a > 0.5 ? mix(cineRest.rgb, one, edge) : one;
        } else if (cineCleanC && cineCleanD) {
            cineColor = mix(cineGotC.rgb, cineGotD.rgb, mixAB);
        } else if (cineCleanC || cineCleanD) {
            float3 one = cineCleanC ? cineGotC.rgb : cineGotD.rgb;
            float edge = cineCleanC ? cineEdgeC : cineEdgeD;
            cineColor = cineOpen ? one : mix(cineFlat, one, edge);
        } else if (cineAnyA && cineAnyB) {
            cineColor = mix(cineGotA.rgb, cineGotB.rgb, mixAB);
        } else if (cineAnyA || cineAnyB) {
            cineColor = cineAnyA ? cineGotA.rgb : cineGotB.rgb;
        } else if (cineAnyC && cineAnyD) {
            cineColor = mix(cineGotC.rgb, cineGotD.rgb, mixAB);
        } else if (cineAnyC || cineAnyD) {
            cineColor = cineAnyC ? cineGotC.rgb : cineGotD.rgb;
        } else if (cineOpen) {
            discard_fragment();
        } else {
            cineColor = cineFlat;
        }
        _output.color = float4(cineColor, 1.0);

        """
        return arguments + body
    }()
}
