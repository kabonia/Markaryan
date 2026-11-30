import UIKit
import SceneKit
import AVFoundation
import simd

// MARK: - Кино‑прогулка, снятая на iPhone: нейросеть на iPhone находит глубину каждого кадра, кадр становится
// объёмным, камера плывёт — ближние предметы смещаются сильнее дальних (параллакс), кадры перетекают друг в друга.
// Видео без надписей (мини‑карту рисует экран по треку камеры) или с мини‑картой и подписями — для соцсетей.

enum CineParallax {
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

    /// Дальняя глубина сцены в долях ближней: в комнате — ×5, снаружи — ×9.
    static func far(exterior: Bool) -> Float { exterior ? 9 : 5 }
    /// Метров в доле ближней глубины — для мини‑карты.
    static func meters(exterior: Bool) -> Double { exterior ? 4 : 1.6 }

    /// Камера в кадре `index` в момент u ∈ [0, 1]: вправо, вверх, вперёд (доли ближней глубины).
    static func motion(_ index: Int, u: Double, exterior: Bool) -> SIMD3<Double> {
        if exterior {
            switch index % 3 {
            case 0: return SIMD3(-0.09 + 0.18 * u, 0.01 * u, 0.02 * u)
            case 1: return SIMD3(0.09 - 0.18 * u, 0.02 - 0.02 * u, 0.02 * u)
            default: return SIMD3(0.02 * u, 0, 0.11 * u)
            }
        }
        switch index % 4 {
        case 0: return SIMD3(0.03 * u, 0, 0.15 * u)                      // наезд
        case 1: return SIMD3(-0.065 + 0.13 * u, 0, 0.03 * u)             // проплыв слева направо
        case 2: return SIMD3(0.065 - 0.13 * u, -0.025 + 0.045 * u, 0.02 * u) // справа налево с подъёмом
        default: return SIMD3(-0.02 * u, 0, 0.13 - 0.13 * u)             // отъезд
        }
    }

    /// Положение камеры: сдвиг и взгляд на середину сцены (так движение похоже на облёт, а не на сдвиг картинки).
    static func cameraTransform(_ offset: SIMD3<Double>, look: Float) -> simd_float4x4 {
        let p = SIMD3<Float>(Float(offset.x), Float(offset.y), -Float(offset.z))
        let target = SIMD3<Float>(0, 0, -look)
        let forward = simd_normalize(target - p)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        return simd_float4x4(SIMD4(right, 0), SIMD4(up, 0), SIMD4(-forward, 0), SIMD4(p, 1))
    }

    /// Доворот камеры (рад) — для стрелки на мини‑карте.
    static func turn(_ offset: SIMD3<Double>, look: Float) -> Double {
        atan2(-offset.x, Double(look) - offset.z)
    }

    // MARK: Объёмный кадр

    struct Shot {
        let node: SCNNode
        /// Средняя глубина — туда смотрит камера.
        let look: Float
    }

    /// Сетка 160 точек по ширине: каждая точка — на своей глубине; текстура — сам кадр.
    static func shot(image: UIImage, depth: VisionGrid?, vfov: Double, exterior: Bool) -> Shot {
        let aspect = Float(image.size.width / max(1, image.size.height))
        let cols = 160
        let rows = max(40, Int((Float(cols) / max(0.3, aspect)).rounded()))
        let tanV = tanf(Float(vfov) * .pi / 360), tanH = tanV * aspect
        let farZ = far(exterior: exterior)
        let stride = cols + 1
        var near = [Float](repeating: 0.5, count: stride * (rows + 1))
        if let depth {
            for j in 0...rows {
                for i in 0...cols { near[j * stride + i] = depth.sample(Float(i) / Float(cols), Float(j) / Float(rows)) }
            }
            near = smooth(smooth(near, stride, rows + 1), stride, rows + 1)
        }
        var positions: [SCNVector3] = []
        var uv: [CGPoint] = []
        var depths: [Float] = []
        positions.reserveCapacity(near.count)
        uv.reserveCapacity(near.count)
        for j in 0...rows {
            for i in 0...cols {
                let u = Float(i) / Float(cols), v = Float(j) / Float(rows)
                let inverse = 1 / farZ + near[j * stride + i] * (1 - 1 / farZ)
                let z = 1 / inverse
                positions.append(SCNVector3((2 * u - 1) * tanH * z, (1 - 2 * v) * tanV * z, -z))
                uv.append(CGPoint(x: CGFloat(u), y: CGFloat(v)))
                depths.append(z)
            }
        }
        var indices: [Int32] = []
        indices.reserveCapacity(cols * rows * 6)
        for j in 0..<rows {
            for i in 0..<cols {
                let a = Int32(j * stride + i), b = a + 1, c = a + Int32(stride), d = c + 1
                indices += [a, c, b, b, c, d]
            }
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: positions), SCNGeometrySource(textureCoordinates: uv)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.diffuse.mipFilter = .linear
        material.diffuse.minificationFilter = .linear
        material.diffuse.magnificationFilter = .linear
        material.diffuse.wrapS = .clamp
        material.diffuse.wrapT = .clamp
        material.lightingModel = .constant
        material.isDoubleSided = true
        geometry.materials = [material]
        let sorted = depths.sorted()
        let look = min(farZ * 0.7, max(1.4, sorted[sorted.count / 2]))
        return Shot(node: SCNNode(geometry: geometry), look: look)
    }

    private static func smooth(_ values: [Float], _ w: Int, _ h: Int) -> [Float] {
        var out = values
        for y in 0..<h {
            for x in 0..<w {
                var sum: Float = 0, count: Float = 0
                for dy in -1...1 {
                    let yy = y + dy
                    guard yy >= 0, yy < h else { continue }
                    for dx in -1...1 {
                        let xx = x + dx
                        guard xx >= 0, xx < w else { continue }
                        sum += values[yy * w + xx]; count += 1
                    }
                }
                out[y * w + x] = sum / count
            }
        }
        return out
    }

    /// Камера сцены: кадр заполняет видео целиком, с запасом по краям на движение.
    static func setCamera(_ camera: SCNCamera, imageAspect: CGFloat, vfov: Double, size: CGSize, exterior: Bool) {
        let zoom = exterior ? 1.1 : 1.08
        let tanV = tan(vfov * .pi / 360), tanH = tanV * Double(imageAspect)
        if size.width / max(1, size.height) >= imageAspect {
            camera.projectionDirection = .horizontal
            camera.fieldOfView = 2 * atan(tanH / zoom) * 180 / .pi
        } else {
            camera.projectionDirection = .vertical
            camera.fieldOfView = 2 * atan(tanV / zoom) * 180 / .pi
        }
        camera.zNear = 0.05
        camera.zFar = 200
    }

    // MARK: Глубина кадров

    /// Глубина каждого кадра нейросетью iPhone (кадр без глубины тоже поедет — как плоский).
    static func depths(for frames: [PhotoTourFrame], progress: @escaping @MainActor (Double) -> Void) async -> [VisionGrid?] {
        var out: [VisionGrid?] = []
        for (index, frame) in frames.enumerated() {
            var grid: VisionGrid?
            if let cg = frame.image.uprightCGImage(maxSide: 1024) { grid = try? await OnDeviceVision.shared.depth(cg) }
            out.append(grid)
            await progress(Double(index + 1) / Double(max(1, frames.count)))
        }
        return out
    }

    static func saveDepths(_ depths: [VisionGrid?], to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, grid) in depths.enumerated() {
            if let grid { try? grid.data().write(to: folder.appendingPathComponent("depth-\(index).bin")) }
        }
    }

    static func loadDepths(count: Int, from folder: URL) -> [VisionGrid?] {
        (0..<count).map { index in
            (try? Data(contentsOf: folder.appendingPathComponent("depth-\(index).bin"))).flatMap(VisionGrid.init(data:))
        }
    }

    // MARK: Видео

    /// Сцена кино‑прогулки: объёмные кадры и камера; кадр видео в любой момент времени.
    @MainActor final class Stage {
        let shots: [Shot]
        let size: CGSize
        let exterior: Bool
        private let renderer: SCNRenderer
        private let format: UIGraphicsImageRendererFormat

        init(frames: [PhotoTourFrame], depths: [VisionGrid?], exterior: Bool, size: CGSize) throws {
            guard frames.count >= 1 else { throw CineParallax.Failure.frames }
            guard let device = MTLCreateSystemDefaultDevice() else { throw CineParallax.Failure.gpu }
            let vfov = exterior ? 48.0 : 74.0
            let scene = SCNScene()
            scene.background.contents = UIColor.black
            let cameraNode = SCNNode()
            let camera = SCNCamera()
            let aspect = frames[0].image.size.width / max(1, frames[0].image.size.height)
            CineParallax.setCamera(camera, imageAspect: aspect, vfov: vfov, size: size, exterior: exterior)
            cameraNode.camera = camera
            scene.rootNode.addChildNode(cameraNode)
            var shots: [Shot] = []
            for (index, frame) in frames.enumerated() {
                let made = CineParallax.shot(image: frame.image, depth: depths.indices.contains(index) ? depths[index] : nil, vfov: vfov, exterior: exterior)
                made.node.isHidden = true
                scene.rootNode.addChildNode(made.node)
                shots.append(made)
            }
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = scene
            renderer.pointOfView = cameraNode
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            self.renderer = renderer
            self.format = format
            self.shots = shots
            self.size = size
            self.exterior = exterior
        }

        /// Какие кадры видны в момент t: нижний, верхний и доля верхнего (перетекание).
        func position(at t: Double) -> (lower: Int, upper: Int, mix: Double) {
            let upper = min(shots.count - 1, Int(max(0, t) / CineParallax.step))
            let mixing = upper > 0 && t < Double(upper) * CineParallax.step + CineParallax.fade
            let mix = mixing ? WalkMap.smooth(min(1, max(0, (t - Double(upper) * CineParallax.step) / CineParallax.fade))) : 0
            return (mixing ? upper - 1 : upper, upper, mix)
        }

        /// Кадр видео в момент t.
        func picture(at t: Double) -> UIImage {
            let p = position(at: t)
            let base = snapshot(p.lower, at: t)
            guard p.lower != p.upper, p.mix > 0 else { return base }
            let top = snapshot(p.upper, at: t)
            let size = self.size
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                base.draw(in: CGRect(origin: .zero, size: size))
                top.draw(in: CGRect(origin: .zero, size: size), blendMode: .normal, alpha: CGFloat(p.mix))
            }
        }

        private func snapshot(_ index: Int, at t: Double) -> UIImage {
            let u = min(1, max(0, (t - Double(index) * CineParallax.step) / CineParallax.shotLength))
            for (k, shot) in shots.enumerated() { shot.node.isHidden = k != index }
            shots[index].node.simdTransform = simd_inverse(CineParallax.cameraTransform(CineParallax.motion(index, u: u, exterior: exterior), look: shots[index].look))
            let uhd = max(size.width, size.height) > 2000
            return renderer.snapshot(atTime: t, with: size, antialiasingMode: uhd ? .multisampling2X : .multisampling4X)
        }

        /// Смещение камеры для мини‑карты: вправо и вперёд (м), доворот (рад).
        func offsets(_ index: Int, at t: Double) -> [Double] {
            let u = min(1, max(0, (t - Double(index) * CineParallax.step) / CineParallax.shotLength))
            let o = CineParallax.motion(index, u: u, exterior: exterior)
            let scale = CineParallax.meters(exterior: exterior)
            return [o.x * scale, o.z * scale, CineParallax.turn(o, look: shots[index].look)]
        }
    }

    /// Снять видео. `overlays` — мини‑карта, подписи и знак приложения в самом видео (для соцсетей).
    /// Возвращает трек камеры для мини‑карты на экране.
    @MainActor
    static func render(frames: [PhotoTourFrame], depths: [VisionGrid?], map: WalkMap?, title: String, exterior: Bool,
                       size: CGSize, overlays: Bool, to url: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> CineTrack {
        guard frames.count >= 2 else { throw Failure.frames }
        let stage = try Stage(frames: frames, depths: depths, exterior: exterior, size: size)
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
        guard writer.canAdd(input) else { throw Failure.writer }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.writer }
        writer.startSession(atSourceTime: .zero)

        let total = duration(frames.count)
        let count = max(1, Int(total * Double(fps)))
        var samples: [CineTrack.Sample] = []
        for n in 0..<count {
            let t = Double(n) / Double(fps)
            let p = stage.position(at: t)
            let mixing = p.lower != p.upper
            let picture = stage.picture(at: t)
            if n % 3 == 0 {
                samples.append(CineTrack.Sample(t: t, shot: p.lower, mix: p.mix, a: stage.offsets(p.lower, at: t), b: mixing ? stage.offsets(p.upper, at: t) : nil))
            }
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 3_000_000) }
            guard let pool = adaptor.pixelBufferPool else { throw Failure.writer }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw Failure.writer }
            let fadeIn = min(1, t / 0.6), fadeOut = min(1, (Double(count - n) / Double(fps)) / 0.6)
            let dark = 1 - min(fadeIn, fadeOut)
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
                                         captionAlpha: item == nil ? 0 : alpha, vertical: size.height > size.width, title: title)
            } else if overlays {
                WalkthroughVideo.composePlain(buffer, size: size, frame: picture, dark: dark, vertical: size.height > size.width, title: title)
            } else {
                draw(picture, into: buffer, size: size, dark: dark)
            }
            _ = adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: CMTimeScale(fps)))
            if n % 3 == 0 { progress(Double(n) / Double(count)); await Task.yield() }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.writer }
        progress(1)
        let starts = (0..<frames.count).map { Double($0) * step }
        return CineTrack(duration: total, shotStarts: starts, shotLength: shotLength, fade: fade, samples: samples)
    }

    /// Кадр в буфер видео без надписей (затемнение в начале и в конце).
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
}
