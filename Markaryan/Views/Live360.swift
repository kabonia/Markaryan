import SwiftUI
import os
import SceneKit
import Metal
import simd

// MARK: - «Живой рендер 360°»: ходите по 3D‑модели (скан LiDAR комнаты, квартиры или дома), одетой в фотореалистичный рендер.
//
// Как в демо прогулки по рендеру — тот же порядок и те же правила точности:
// 1) В точке съёмки (центр комнаты на высоте глаз или место у дома) iPhone снимает 360° эскиз‑подсказку из этой же
//    3D‑сцены: шесть граней куба → равнопромежуточная панорама 21:9 (360° по кругу, ±77° по вертикали, шаг по углам один).
// 2) Там же — карта расстояний до всего, что видно (стены, мебель, дом): по ней потом понятно, что видно из точки съёмки.
// 3) ИИ рисует по эскизу фотореалистичную панораму строго по контурам (правила точности добавляет сервер).
// 4) При ходьбе каждый пиксель стены, пола, мебели берётся из панорамы, если его видно из точки съёмки;
//    у «полюсов» панорамы (над головой и под ногами) ИИ ненадёжен — там пол дорисован ИИ ровной текстурой «сверху»,
//    остальное — 3D‑материал. Окна — вид с самого рендера (на стекле). Поэтому ничего не гнётся и не «плывёт».

enum Live360 {
    static let width = 3072, height = 1317                     // 21:9
    static let vf = 2 * Double.pi * Double(height) / Double(width) // вертикальный охват, рад
    static let depthWidth = 1536, depthHeight = 658
    static let faceSize = 1024
    static let maxDepth: Float = 64
    /// Выше 66° ИИ рисует лишние светильники, ниже −55° гнёт доски пола (внутри); снаружи — до края панорамы.
    static let latTopInside: Float = 1.152, latBottomInside: Float = -0.96
    static let latTopOutside: Float = 1.34, latBottomOutside: Float = -1.34

    // MARK: Грани куба: направление взгляда, «верх», правая ось и ортогональный верх камеры

    struct Face { let forward: SIMD3<Float>; let up: SIMD3<Float>; let right: SIMD3<Float>; let upOrtho: SIMD3<Float> }
    static let faces: [Face] = [
        (SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 1, 0)), (SIMD3<Float>(-1, 0, 0), SIMD3<Float>(0, 1, 0)),
        (SIMD3<Float>(0, 1, 0), SIMD3<Float>(0, 0, -1)), (SIMD3<Float>(0, -1, 0), SIMD3<Float>(0, 0, 1)),
        (SIMD3<Float>(0, 0, 1), SIMD3<Float>(0, 1, 0)), (SIMD3<Float>(0, 0, -1), SIMD3<Float>(0, 1, 0)),
    ].map { f, u in
        // Камера SceneKit смотрит вдоль −Z, правая ось +X = вперёд × верх, верх +Y.
        let right = simd_normalize(simd_cross(f, u))
        return Face(forward: f, up: u, right: right, upOrtho: simd_cross(right, f))
    }

    /// Направление для пикселя панорамы (u, v от левого верхнего угла, 0…1). yaw 0 — вдоль −Z, по часовой к +X.
    @inline(__always) static func direction(u: Double, v: Double) -> SIMD3<Float> {
        let yaw = u * 2 * Double.pi, lat = (0.5 - v) * vf
        return SIMD3<Float>(Float(sin(yaw) * cos(lat)), Float(sin(lat)), Float(-cos(yaw) * cos(lat)))
    }

    /// Где направление на гранях куба: номер грани и координаты −1…1 (x вправо, y вверх).
    @inline(__always) static func locate(_ d: SIMD3<Float>) -> (face: Int, x: Float, y: Float) {
        let ax = abs(d.x), ay = abs(d.y), az = abs(d.z)
        let face: Int
        if ax >= ay && ax >= az { face = d.x > 0 ? 0 : 1 } else if ay >= az { face = d.y > 0 ? 2 : 3 } else { face = d.z > 0 ? 4 : 5 }
        let f = faces[face], df = simd_dot(d, f.forward)
        return (face, simd_dot(d, f.right) / df, simd_dot(d, f.upOrtho) / df)
    }

    /// Пиксель панорамы для направления (как в шейдере): u по кругу, v сверху вниз.
    @inline(__always) static func uv(_ d: SIMD3<Float>) -> (u: Double, v: Double, lat: Double) {
        let yaw = atan2(Double(d.x), -Double(d.z)), lat = asin(max(-1, min(1, Double(d.y))))
        var u = yaw / (2 * Double.pi); u -= floor(u)
        return (u, 0.5 - lat / vf, lat)
    }

    // MARK: Снимок шести граней

    /// Шесть граней из точки `eye`; `prepare` настраивает камеру (свет, эффекты).
    @MainActor static func cube(scene: SCNScene, eye: SIMD3<Float>, device: MTLDevice, size: Int = faceSize, antialias: Bool,
                                camera template: SCNCamera?, background: Any? = nil) -> [CGImage] {
        let node = SCNNode()
        let camera = (template?.copy() as? SCNCamera) ?? SCNCamera()
        camera.fieldOfView = 90
        camera.projectionDirection = .vertical
        camera.zNear = 0.02; camera.zFar = 400
        // Эффекты экрана рисуются по каждой грани отдельно — на стыках были бы швы.
        camera.screenSpaceAmbientOcclusionIntensity = 0
        camera.vignettingIntensity = 0
        camera.bloomIntensity = 0
        camera.motionBlurIntensity = 0
        camera.wantsDepthOfField = false
        camera.wantsExposureAdaptation = false
        if !antialias { camera.wantsHDR = false }
        node.camera = camera
        scene.rootNode.addChildNode(node)
        defer { node.removeFromParentNode() }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = node
        let previousBackground = scene.background.contents
        if let background { scene.background.contents = background }
        defer { if background != nil { scene.background.contents = previousBackground } }
        return faces.compactMap { face in
            node.simdPosition = eye
            // Ориентация — прямо из осей грани (камера смотрит вдоль −Z): look(at:) вырождается, когда смотреть надо ровно
            // назад (+Z), и оставлял камеру смотреть вперёд — грань +Z снималась как −Z (проверка frames:live360).
            node.simdOrientation = simd_quatf(simd_float3x3(columns: (face.right, face.upOrtho, -face.forward)))
            return renderer.snapshot(atTime: 0, with: CGSize(width: size, height: size), antialiasingMode: antialias ? .multisampling4X : .none).cgImage
        }
    }

    // MARK: Пиксели

    /// Картинка → RGBA8 в sRGB (для эскиза‑подсказки).
    static func rgba(_ image: CGImage, size: Int) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: size * size * 4)
        data.withUnsafeMutableBytes { buf in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: buf.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        return data
    }

    /// Закодированное расстояние прямо из байтов снимка (без пересчёта цвета): красный — старшая часть, зелёный — младшая.
    /// Кадр бывает 8‑битным (sRGB) или 16‑битным с плавающей точкой (линейным) — читаем оба.
    static func depthFace(_ image: CGImage) -> [Float]? {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let w = image.width, h = image.height, row = image.bytesPerRow, bpp = image.bitsPerPixel / 8
        let info = image.bitmapInfo
        let float16 = info.contains(.floatComponents) && image.bitsPerComponent == 16
        guard float16 ? bpp == 8 : (image.bitsPerComponent == 8 && bpp == 4) else { return nil }
        let order = info.intersection(.byteOrderMask)
        let little = order == .byteOrder32Little || order == .byteOrder16Little
        let alphaFirst: Bool = {
            switch image.alphaInfo { case .first, .premultipliedFirst, .noneSkipFirst: return true; default: return false }
        }()
        // Где в пикселе красный и зелёный (8 бит): RGBA, ARGB, BGRA (младший байт первым), ABGR.
        let (ri, gi): (Int, Int) = little ? (alphaFirst ? (2, 1) : (3, 2)) : (alphaFirst ? (1, 2) : (0, 1))
        var out = [Float](repeating: .infinity, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let p = bytes + y * row + x * bpp
                let r: Float, g: Float
                if float16 {
                    let lo = UnsafeRawPointer(p)
                    let c0 = half(lo.loadUnaligned(fromByteOffset: (alphaFirst ? 1 : 0) * 2, as: UInt16.self))
                    let c1 = half(lo.loadUnaligned(fromByteOffset: (alphaFirst ? 2 : 1) * 2, as: UInt16.self))
                    r = encoded(c0); g = encoded(c1)
                } else {
                    r = Float(p[ri]) / 255; g = Float(p[gi]) / 255
                }
                let e = (r * 255).rounded() + g
                out[y * w + x] = e >= 255 ? .infinity : e / 255 * maxDepth
            }
        }
        return out
    }

    /// Линейное → sRGB (как кодирует буфер кадра).
    @inline(__always) static func encoded(_ linear: Float) -> Float { linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055 }

    /// Половинная точность → Float без типа Float16 (его нет на части симуляторов).
    @inline(__always) static func half(_ h: UInt16) -> Float {
        let sign: Float = (h & 0x8000) != 0 ? -1 : 1
        let exp = Int((h >> 10) & 0x1F), frac = Float(h & 0x3FF)
        if exp == 0 { return sign * frac * pow(2, -24) }
        if exp == 31 { return frac == 0 ? sign * .infinity : .nan }
        return sign * (1 + frac / 1024) * pow(2, Float(exp - 15))
    }

    // MARK: Шесть граней → панорама

    /// Эскиз‑подсказка: грани (RGBA8) → панорама 21:9 (RGBA8), билинейно.
    static func equirectPixels(_ faces: [[UInt8]], size: Int) -> [UInt8]? {
        guard faces.count == 6 else { return nil }
        let W = width, H = height
        var out = [UInt8](repeating: 255, count: W * H * 4)
        out.withUnsafeMutableBufferPointer { dst in
            let base = dst.baseAddress!
            DispatchQueue.concurrentPerform(iterations: H) { j in
                for i in 0..<W {
                    let d = direction(u: (Double(i) + 0.5) / Double(W), v: (Double(j) + 0.5) / Double(H))
                    let (f, x, y) = locate(d)
                    let fx = (x + 1) * 0.5 * Float(size) - 0.5, fy = (1 - y) * 0.5 * Float(size) - 0.5
                    let x0 = max(0, min(size - 1, Int(floor(fx)))), y0 = max(0, min(size - 1, Int(floor(fy))))
                    let x1 = min(size - 1, x0 + 1), y1 = min(size - 1, y0 + 1)
                    let tx = max(0, min(1, fx - Float(x0))), ty = max(0, min(1, fy - Float(y0)))
                    faces[f].withUnsafeBufferPointer { src in
                        for c in 0..<3 {
                            let a = Float(src[(y0 * size + x0) * 4 + c]), b = Float(src[(y0 * size + x1) * 4 + c])
                            let cc = Float(src[(y1 * size + x0) * 4 + c]), dd = Float(src[(y1 * size + x1) * 4 + c])
                            let v = (a * (1 - tx) + b * tx) * (1 - ty) + (cc * (1 - tx) + dd * tx) * ty
                            base[(j * W + i) * 4 + c] = UInt8(max(0, min(255, v.rounded())))
                        }
                    }
                }
            }
        }
        return out
    }

    /// Карта расстояний: грани → панорама (метры, ближайший пиксель — без смешивания соседних расстояний).
    static func depthEquirect(_ faces: [[Float]], size: Int) -> [Float] {
        let W = depthWidth, H = depthHeight
        var out = [Float](repeating: .infinity, count: W * H)
        out.withUnsafeMutableBufferPointer { dst in
            let base = dst.baseAddress!
            DispatchQueue.concurrentPerform(iterations: H) { j in
                for i in 0..<W {
                    let d = direction(u: (Double(i) + 0.5) / Double(W), v: (Double(j) + 0.5) / Double(H))
                    let (f, x, y) = locate(d)
                    let px = max(0, min(size - 1, Int((x + 1) * 0.5 * Float(size)))), py = max(0, min(size - 1, Int((1 - y) * 0.5 * Float(size))))
                    base[j * W + i] = faces[f][py * size + px]
                }
            }
        }
        return out
    }

    static func image(rgba: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Карта расстояний из точки съёмки

    /// Материал «расстояние до точки»: красный — целая часть (из 255 ступеней), зелёный — дробная.
    /// Буфер кадра в sRGB, поэтому числа заранее переводим в линейные — в пикселях окажутся ровно они.
    static let depthShader = """
    #pragma arguments
    float3 capPos;
    float maxDepth;
    #pragma body
    float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
    float e = clamp(length(wp - capPos) / maxDepth, 0.0, 0.99999) * 255.0;
    float3 enc = float3(floor(e) / 255.0, fract(e), 0.0);
    float3 lin = select(pow((enc + 0.055) / 1.055, float3(2.4)), enc / 12.92, enc <= 0.04045);
    _output.color = float4(lin, 1.0);
    """

    /// Расстояния во все стороны от `eye` до узлов `occluders` (копии с особым материалом — сцену прогулки не трогаем).
    @MainActor static func depth(occluders: [SCNNode], eye: SIMD3<Float>, device: MTLDevice) -> [Float]? {
        let scene = SCNScene()
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.shaderModifiers = [.fragment: depthShader]
        material.setValue(NSValue(scnVector3: SCNVector3(eye.x, eye.y, eye.z)), forKey: "capPos")
        material.setValue(NSNumber(value: maxDepth), forKey: "maxDepth")
        for source in occluders where !source.isHidden {
            let copy = source.clone()
            copy.enumerateHierarchy { node, _ in
                node.light = nil; node.camera = nil
                // Стекло глубина не видит (как проходы эскиза): за окном — расстояние до самой улицы.
                if let source = node.geometry, Live360Maker.isGlass(node, source) { node.isHidden = true; return }
                if let geometry = node.geometry?.copy() as? SCNGeometry { geometry.materials = [material]; node.geometry = geometry }
            }
            copy.simdWorldTransform = source.simdWorldTransform
            scene.rootNode.addChildNode(copy)
        }
        let camera = SCNCamera(); camera.wantsHDR = false
        // Небо и пустота — «очень далеко» (и в sRGB, и в линейном 1 остаётся 1).
        let faces = cube(scene: scene, eye: eye, device: device, size: 512, antialias: false, camera: camera, background: UIColor(red: 1, green: 1, blue: 0, alpha: 1))
        let decoded = faces.compactMap { depthFace($0) }
        guard decoded.count == 6, let size = faces.first?.width, decoded.allSatisfy({ $0.count == size * size }) else { return nil }
        // Проверка кодировки: прямо вниз — пол (или земля) на высоте глаз; не сходится — без карты расстояний.
        let down = decoded[3][(size / 2) * size + size / 2]
        guard down.isFinite, down > 0.05, down < eye.y + 0.6 else { return nil }
        return depthEquirect(decoded, size: size)
    }

    static func depthTexture(_ depth: [Float], device: MTLDevice) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: depthWidth, height: depthHeight, mipmapped: false)
        desc.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        let clamped = depth.map { $0.isFinite ? $0 : 1e6 }
        clamped.withUnsafeBytes { buf in
            texture.replace(region: MTLRegionMake2D(0, 0, depthWidth, depthHeight), mipmapLevel: 0, withBytes: buf.baseAddress!, bytesPerRow: depthWidth * 4)
        }
        return texture
    }

    // MARK: Пол «сверху»: что видно — из панорамы, остальное (под мебелью, под точкой съёмки) — дорисует ИИ

    struct Floor { let rect: SIMD4<Float>; let width: Int; let height: Int }

    /// Пол комнаты сверху: пиксели панорамы там, где пол видно; пурпурные дыры — где нет. nil — пол не нужен.
    static func floorTexture(pano: CGImage, depth: [Float]?, eye: SIMD3<Float>, rect: SIMD4<Float>, inside: (Double, Double) -> Bool, latBottom: Float) -> (CGImage, holes: Double, floor: Floor)? {
        let w = Double(rect.z - rect.x), h = Double(rect.w - rect.y)
        guard w > 0.3, h > 0.3 else { return nil }
        let density = min(140, 1100 / max(w, h))
        let W = max(64, Int(w * density)), H = max(64, Int(h * density))
        let pw = pano.width, ph = pano.height
        let panoPixels = rgbaAny(pano)
        var out = [UInt8](repeating: 255, count: W * H * 4)
        var holes = 0
        for j in 0..<H {
            for i in 0..<W {
                let x = Double(rect.x) + (Double(i) + 0.5) / Double(W) * w, z = Double(rect.y) + (Double(j) + 0.5) / Double(H) * h
                let o = (j * W + i) * 4
                let p = SIMD3<Float>(Float(x), 0, Float(z)), dv = p - eye, dist = simd_length(dv)
                let (u, v, lat) = uv(dv / dist)
                var seen = inside(x, z) && lat < -0.12 && lat > Double(latBottom)
                if seen, let depth {
                    let di = min(depthWidth - 1, Int(u * Double(depthWidth))), dj = max(0, min(depthHeight - 1, Int(v * Double(depthHeight))))
                    seen = dist <= depth[dj * depthWidth + di] * 1.012 + 0.035
                }
                if seen {
                    let px = min(pw - 1, Int(u * Double(pw))), py = max(0, min(ph - 1, Int(v * Double(ph))))
                    let s = (py * pw + px) * 4
                    out[o] = panoPixels[s]; out[o + 1] = panoPixels[s + 1]; out[o + 2] = panoPixels[s + 2]
                } else {
                    out[o] = 255; out[o + 1] = 0; out[o + 2] = 255; holes += 1
                }
            }
        }
        guard let image = image(rgba: out, width: W, height: H) else { return nil }
        return (image, Double(holes) / Double(W * H), Floor(rect: rect, width: W, height: H))
    }

    static func rgbaAny(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeMutableBytes { buf in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return data
    }

    /// Дорисованное ИИ кладём только в дыры (видимое остаётся как на рендере).
    static func composite(holes: CGImage, filled: CGImage) -> CGImage? {
        let w = holes.width, h = holes.height
        let a = rgbaAny(holes)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(filled, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let made = ctx.makeImage() else { return nil }
        var b = rgbaAny(made)
        for k in stride(from: 0, to: a.count, by: 4) where !(a[k] == 255 && a[k + 1] == 0 && a[k + 2] == 255) {
            b[k] = a[k]; b[k + 1] = a[k + 1]; b[k + 2] = a[k + 2]
        }
        return image(rgba: b, width: w, height: h)
    }

    // MARK: Проекция рендера на 3D

    /// Пиксель стены, пола, мебели — из панорамы, если его видно из точки съёмки (по точной глубине,
    /// `Live360Shading.probe`: на силуэте — пиксель своей стороны, без ореолов); пол вне видимого — дорисованный
    /// сверху; иначе — 3D‑материал. `panoMix` 0…1 — плавное переключение «3D ↔ Рендер».
    static let projectShader: String = {
        var body = """
        #pragma arguments
        texture2d<float> panoTex;
        texture2d<float> depthTex;
        texture2d<float> floorTex;
        float3 capPos;
        float4 floorRect;
        float panoMix;
        float useDepth;
        float useFloor;
        float panoVF;
        float latTop;
        float latBottom;
        float3 tint;
        #pragma body
        float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float3 nw = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        constexpr sampler linearClamp(coord::normalized, filter::linear, mip_filter::linear, address::clamp_to_edge);

        """
        body += Live360Shading.samplers
        body += Live360Shading.probe("P", pano: "panoTex", depth: "depthTex", eye: "capPos", latSpan: "panoVF", useDepth: "useDepth")
        body += """
        float2 fuv = float2((wp.x - floorRect.x) / max(0.001, floorRect.z - floorRect.x), (wp.z - floorRect.y) / max(0.001, floorRect.w - floorRect.y));
        float3 floorColor = floorTex.sample(linearClamp, fuv).rgb;
        bool seen = prP_lat < latTop && prP_lat > latBottom && prP_got.a > 0.25;
        float3 base = _output.color.rgb;
        float3 color = base;
        if (seen) {
            color = prP_got.rgb * tint;
        } else if (useFloor > 0.5 && nw.y > 0.7 && wp.y < 0.08 && fuv.x >= 0.0 && fuv.x <= 1.0 && fuv.y >= 0.0 && fuv.y <= 1.0) {
            color = floorColor * tint;
        }
        _output.color.rgb = mix(base, color, panoMix);

        """
        return body
    }()

    /// Дом снаружи: до пяти точек съёмки (четыре вокруг на высоте глаз и одна сверху — кровля). Каждый пиксель берёт панораму
    /// той точки, откуда он виден прямее и ближе (чисто видные — раньше видных только на силуэте); не видно ни из одной —
    /// 3D‑материал.
    static let projectShaderMulti: String = {
        var args = "#pragma arguments\nfloat panoMix;\nfloat spotCount;\nfloat panoVF;\nfloat3 tint;\n"
        var body = """
        #pragma body
        float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float3 nw = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        float multiClean = 0.0;
        float multiEdge = 0.0;
        float3 multiCleanColor = _output.color.rgb;
        float3 multiEdgeColor = _output.color.rgb;

        """
        body += Live360Shading.samplers
        for i in 0..<5 {
            args += "texture2d<float> panoTex\(i);\ntexture2d<float> depthTex\(i);\nfloat3 capPos\(i);\nfloat useDepth\(i);\nfloat latTop\(i);\nfloat latBottom\(i);\n"
            body += Live360Shading.probe("\(i)", pano: "panoTex\(i)", depth: "depthTex\(i)", eye: "capPos\(i)", latSpan: "panoVF",
                                         useDepth: "useDepth\(i)", active: "\(i).0 < spotCount")
            body += """
            {
                bool inside = pr\(i)_lat < latTop\(i) && pr\(i)_lat > latBottom\(i);
                float w = (0.05 + abs(dot(nw, -pr\(i)_dn))) / (pr\(i)_dist * pr\(i)_dist);
                if (inside && pr\(i)_got.a > 0.75) {
                    if (w > multiClean) { multiClean = w; multiCleanColor = pr\(i)_got.rgb * tint; }
                } else if (inside && pr\(i)_got.a > 0.25) {
                    if (w > multiEdge) { multiEdge = w; multiEdgeColor = pr\(i)_got.rgb * tint; }
                }
            }

            """
        }
        body += "float3 picked = multiClean > 0.0 ? multiCleanColor : (multiEdge > 0.0 ? multiEdgeColor : _output.color.rgb);\n"
        body += "_output.color.rgb = mix(_output.color.rgb, picked, panoMix);\n"
        return args + body
    }()

    // MARK: Промпты: эскиз 360° → фотореализм (сервер добавляет правила точности для 3D‑рендера)

    static let interiorPrompt = "The first image is an exact 360° equirectangular panorama (21:9, the full 360° horizontally) rendered from the 3D model of this room. Turn it into a photorealistic high-end interior architectural visualization panorama of the same room: real materials and textures in exactly the colours of the 3D render (floor, walls, ceiling, every piece of furniture), soft natural daylight from the windows, realistic lamps, soft shadows and global illumination, a pleasant natural view through the windows. Keep exactly the same equirectangular 360° projection, horizon and framing; every wall edge, corner, ceiling line, window, door, opening and every piece of furniture must stay at exactly the same pixel position with the same outline and size; do not add, remove, move, resize or reshape anything; no extra furniture, plants, lamps, pictures or decor. Inside those exact outlines render every object in rich realistic detail, as in a product photograph: sofas and armchairs with cushions, seams, piping and visible fabric weave or leather grain; tables, cabinets and doors with wood grain, edges, handles and legs; lamps with shades and fittings; TV and appliances with thin bezels and realistic reflections; curtains with folds; floor with distinct planks or tile joints; baseboards, window frames and sills. Tack-sharp focus everywhere, crisp edges, no blur, no smearing, no flat untextured surfaces. No people, no text, no watermark."
    static let exteriorPrompt = "The first image is an exact 360° equirectangular panorama (21:9, the full 360° horizontally) rendered from the 3D model of this house and plot. Turn it into a photorealistic high-end exterior architectural visualization panorama: real facade and roof materials in exactly the colours of the 3D render, realistic glass with soft reflections, a lush lawn and the plot as in the render, a warm late afternoon sky with soft clouds, soft natural shadows. Keep exactly the same equirectangular 360° projection, horizon and framing; every wall, roof edge, window, door, fence and object must stay at exactly the same pixel position with the same outline and size; do not add, remove, move or reshape anything. Inside those exact outlines render every object in rich realistic detail, as in an architectural photograph: plaster with fine texture, timber cladding with distinct slats and wood grain, roofing with visible seams or tiles, gutters and fascia, window frames, sills and mullions, the entrance door with its handle and threshold, terrace decking with separate boards and gaps, pergola beams, outdoor sofa and chairs with cushions, seams and fabric weave, tables with wood grain, planters with real plants, paving stones with joints, fence boards and posts, garden lamps with a warm glow, grass with individual blades and soft variation, trees and shrubs with distinct leaves, branches and bark. Tack-sharp focus everywhere, crisp edges, no blur, no smearing, no flat untextured surfaces. No people, no cars, no text, no watermark."
    static let floorPrompt = "This image is a top-down orthographic texture (seen straight from above) of the floor of a room. Replace ONLY the solid bright magenta (#FF00FF) areas with matching floor that continues the surroundings seamlessly: the same material, planks or tiles in the same direction and size, the same colour, lighting and soft shadows as right next to them. Keep every non-magenta pixel exactly unchanged, keep the same framing and size. No furniture, no objects, no text, no magenta left."
}

// MARK: - Точка съёмки и результат

/// Одна «камера 360°»: где стоит и что одевает её рендер.
struct Live360Spot {
    let id: Int
    let title: String
    let eye: SIMD3<Float>
    /// Что одевает рендер этой точки (комната целиком или дом с участком).
    let nodes: [SCNNode]
    /// Что заслоняет вид из точки (обычно — всё 3D вокруг).
    let occluders: [SCNNode]
    let exterior: Bool
    /// Пол комнаты сверху (minX, minZ, maxX, maxZ) и проверка «внутри» — для дорисовки невидимого пола; nil — не нужно.
    let floorRect: SIMD4<Float>?
    let inside: ((Double, Double) -> Bool)?
    /// Фото товаров в этой комнате — образцы для ИИ (рисует именно их).
    var references: [MaterialReference] = []
    /// Квартира: тип, этаж и вид за окнами для промпта (`ObjectSetting.interiorContextEnglish`); пусто — дом.
    var context: String = ""
}

/// Готовый рендер точки: панорама, карта расстояний, дорисованный пол.
struct Live360Result {
    let pano: UIImage
    let depth: [Float]?
    let floor: UIImage?
    let floorRect: SIMD4<Float>?
}

// MARK: - Хранение: оплачено один раз — повторно бесплатно

enum Live360Store {
    private static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Live360", isDirectory: true)
    }
    private static func folder(_ key: String) -> URL { root.appendingPathComponent(key.replacingOccurrences(of: "/", with: "-"), isDirectory: true) }
    private struct Meta: Codable { var rect: [Float]? }

    /// Запись на диск — по очереди и не на главном потоке (JPEG 4K‑панорамы — заметная пауза); чтение ждёт записи.
    private static let queue = DispatchQueue(label: "smetapro.live360-store", qos: .utility)

    static func save(_ result: Live360Result, key: String, spot: Int) {
        queue.async { write(result, key: key, spot: spot) }
    }

    private static func write(_ result: Live360Result, key: String, spot: Int) {
        let dir = folder(key)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? result.pano.jpegData(compressionQuality: 0.9)?.write(to: dir.appendingPathComponent("\(spot)-pano.jpg"))
        if let floor = result.floor { try? floor.jpegData(compressionQuality: 0.9)?.write(to: dir.appendingPathComponent("\(spot)-floor.jpg")) }
        if let depth = result.depth { try? depth.withUnsafeBytes { Data($0) }.write(to: dir.appendingPathComponent("\(spot)-depth.bin")) }
        let meta = Meta(rect: result.floorRect.map { [$0.x, $0.y, $0.z, $0.w] })
        try? JSONEncoder().encode(meta).write(to: dir.appendingPathComponent("\(spot)-meta.json"))
        DataLedger.record(.live360, key: key)
    }

    static func load(key: String, spot: Int) -> Live360Result? {
        queue.sync { read(key: key, spot: spot) }
    }

    private static func read(key: String, spot: Int) -> Live360Result? {
        let dir = folder(key)
        guard let pano = UIImage(contentsOfFile: dir.appendingPathComponent("\(spot)-pano.jpg").path) else { return nil }
        let floor = UIImage(contentsOfFile: dir.appendingPathComponent("\(spot)-floor.jpg").path)
        let depth: [Float]? = (try? Data(contentsOf: dir.appendingPathComponent("\(spot)-depth.bin"))).flatMap { data in
            guard data.count == Live360.depthWidth * Live360.depthHeight * 4 else { return nil }
            return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        let meta = (try? Data(contentsOf: dir.appendingPathComponent("\(spot)-meta.json"))).flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }
        let rect = meta?.rect.flatMap { $0.count == 4 ? SIMD4<Float>($0[0], $0[1], $0[2], $0[3]) : nil }
        return Live360Result(pano: pano, depth: depth, floor: floor, floorRect: rect)
    }

    /// Ключ рендера комнат — по тому, что нарисовано: стены и проёмы, пол, высота, предметы скана, мебель и отделка
    /// последней концепции. Поменяли хоть что‑то — рисуем заново: старый рендер лёг бы мимо новой модели.
    static func key(rooms: [FloorPlan]) -> String {
        struct Shape: Encodable {
            let segments: [PlanSegment]
            let polygon: [PlanPoint]
            let ceiling: Double
            let objects: [PlanObject]
            let furniture: [DesignFurniture]
            let finishes: [DesignFinish]
        }
        let shapes = rooms.map { plan in
            Shape(segments: plan.segments, polygon: plan.floorPolygon, ceiling: plan.ceilingHeight, objects: plan.objects,
                  furniture: plan.proposals.last?.furniture ?? [],
                  finishes: plan.proposals.last.map { [$0.floor, $0.walls, $0.ceiling] } ?? [])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return "rooms-" + digest((try? encoder.encode(shapes)) ?? Data())
    }

    /// Короткий отпечаток данных (FNV‑1a, 64 бита).
    static func digest(_ data: Data) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in data { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return String(hash, radix: 36)
    }

    static func exists(key: String, spots: Int) -> Bool {
        queue.sync { spots > 0 && (0..<spots).allSatisfy { FileManager.default.fileExists(atPath: folder(key).appendingPathComponent("\($0)-pano.jpg").path) } }
    }
}

// MARK: - Сборка рендера точки и наложение на сцену

@MainActor enum Live360Maker {
    /// Снимок точки (на iPhone, доли секунды): шесть граней эскиза и карта расстояний. Делается сразу, пока горит свет
    /// именно этой комнаты, — дальше (склейка, ИИ, пол) идёт параллельно с другими комнатами.
    struct Capture { let faces: [[UInt8]]; let depth: [Float]? }

    static func capture(_ spot: Live360Spot, scene: SCNScene, camera: SCNCamera?, device: MTLDevice) -> Capture? {
        let faces = Live360.cube(scene: scene, eye: spot.eye, device: device, antialias: true, camera: camera)
        guard faces.count == 6 else { return nil }
        let depth = Live360.depth(occluders: spot.occluders, eye: spot.eye, device: device)
        return Capture(faces: faces.map { Live360.rgba($0, size: Live360.faceSize) }, depth: depth)
    }

    /// Эскиз → ИИ‑панорама → пол сверху с дорисовкой невидимого.
    /// `key` — ключ рендера (Live360Store.key): по нему сервер помнит готовую панораму, повтор после обрыва — бесплатно;
    /// по нему же этапы точки видны на плашке задачи («Кухня · ИИ рисует фотореализм · 1:24»), а «Остановить» её останавливает.
    /// У панорамы — общий срок 10 минут активного времени, у пола — 3 (пол необязателен: без него — 3D‑материал).
    /// Тяжёлый счёт (склейка эскиза, пол сверху) — не на главном потоке: прогулка не замирает.
    /// `fillFloor: false` — пол под мебелью не ждём: панорама показывается сразу, пол дорисует `fillFloor(_:spot:store:key:)` потом.
    static func finish(_ capture: Capture, spot: Live360Spot, store: AppStore, key: String? = nil, fillFloor: Bool = true) async throws -> Live360Result {
        let item = "\(spot.id)", title = spot.title
        let report = { (step: RenderStep?) in
            if let key { LiveProgress.shared.renderStage(job: key, item: item, title: title, step: step) }
        }
        if RenderJobs.isStopped(key) { throw RenderStop.cancelled }
        report(.snapshot)
        do {
            let result = try await render(capture, spot: spot, store: store, key: key, item: item, fillFloor: fillFloor, report: report)
            report(.done)
            return result
        } catch {
            report(nil)
            throw error
        }
    }

    private static func render(_ capture: Capture, spot: Live360Spot, store: AppStore, key: String?, item: String, fillFloor: Bool,
                               report: @escaping (RenderStep?) -> Void) async throws -> Live360Result {
        let faces = capture.faces, size = Live360.faceSize
        let rgba: [UInt8]? = await Task.detached(priority: .userInitiated) { Live360.equirectPixels(faces, size: size) }.value
        guard let rgba, let guideCG = Live360.image(rgba: rgba, width: Live360.width, height: Live360.height) else {
            throw ClaudeError.api("Не удалось снять 3D для рендера.".tr)
        }
        let guide = UIImage(cgImage: guideCG)
        let interior = spot.context.isEmpty ? Live360.interiorPrompt : Live360.interiorPrompt + " " + spot.context
        let prompt = spot.exterior ? Live360.exteriorPrompt : interior, references = spot.references
        report(.drawing)
        let pano = try await RenderRetry.run(job: key, item: item, title: spot.title, track: false) {
            try await store.panoramaRender(guide, prompt: prompt, references: references, requestKey: key.map { "live360:\($0):\(spot.id):pano" })
        }
        let plain = Live360Result(pano: pano, depth: capture.depth, floor: nil, floorRect: spot.floorRect)
        guard spot.floorRect != nil, spot.inside != nil else { return plain }
        report(.floor)
        let made = await floorProjection(plain, spot: spot)
        if let made, made.holes < 0.002 {
            report(.saving)
            return Live360Result(pano: pano, depth: capture.depth, floor: UIImage(cgImage: made.image), floorRect: spot.floorRect)
        }
        guard fillFloor, let made else { report(.saving); return plain }
        let floor = await fillHoles(made.image, spot: spot, store: store, key: key, item: item)
        report(.saving)
        return Live360Result(pano: pano, depth: capture.depth, floor: floor, floorRect: spot.floorRect)
    }

    /// Пол сверху, спроецированный с панорамы (не на главном потоке); `holes` — доля невидимого (под мебелью).
    private static func floorProjection(_ result: Live360Result, spot: Live360Spot) async -> (image: CGImage, holes: Double)? {
        guard let rect = spot.floorRect, let inside = spot.inside, let panoCG = result.pano.cgImage else { return nil }
        let depth = result.depth, eye = spot.eye
        let latBottom = spot.exterior ? Live360.latBottomOutside : Live360.latBottomInside
        let made = await Task.detached(priority: .userInitiated) {
            Live360.floorTexture(pano: panoCG, depth: depth, eye: eye, rect: rect, inside: inside, latBottom: latBottom)
        }.value
        return made.map { (image: $0.0, holes: Double($0.holes)) }
    }

    /// Пол под мебелью дорисовывает ИИ — недолго и без лишних повторов: не вышло — nil (пол берётся из 3D).
    private static func fillHoles(_ holes: CGImage, spot: Live360Spot, store: AppStore, key: String?, item: String) async -> UIImage? {
        guard !RenderJobs.isStopped(key) else { return nil }
        let filled = try? await RenderRetry.run(attempts: 2, limit: RenderPolicy.floorLimit, job: key, item: item, title: spot.title, track: false) {
            try await store.textureFill(UIImage(cgImage: holes), prompt: Live360.floorPrompt, requestKey: key.map { "live360:\($0):\(spot.id):floor" })
        }
        guard let fcg = filled?.cgImage else { return nil }
        let merged = await Task.detached(priority: .userInitiated) { Live360.composite(holes: holes, filled: fcg) }.value
        return merged.map { UIImage(cgImage: $0) }
    }

    /// Пол комнаты, показанной без него (`finish(fillFloor: false)`): дорисовать под мебелью. nil — дорисовывать нечего
    /// или не вышло (остаётся пол из 3D).
    static func fillFloor(_ result: Live360Result, spot: Live360Spot, store: AppStore, key: String?) async -> Live360Result? {
        guard result.floor == nil, let made = await floorProjection(result, spot: spot), made.holes >= 0.002,
              let floor = await fillHoles(made.image, spot: spot, store: store, key: key, item: "\(spot.id)") else { return nil }
        return Live360Result(pano: result.pano, depth: result.depth, floor: floor, floorRect: result.floorRect)
    }

    /// Стекло окна (или узел только из прозрачных материалов): рендер на него не надевается — оно остаётся прозрачным,
    /// а за ним видна сама геометрия снаружи, одетая той же панорамой по глубине (глубина панорамы стекло не видит), —
    /// с настоящим параллаксом, а не плоской картинкой на стекле.
    static func isGlass(_ node: SCNNode, _ geometry: SCNGeometry) -> Bool {
        if SketchClass.of(RenderSketch.semantic(node)) == .glass { return true }
        return !geometry.materials.isEmpty && geometry.materials.allSatisfy { $0.transparency < 0.5 }
    }

    /// Одеть узлы точки в её рендер. Материалы копируются (у каждой комнаты свои); стекло остаётся прозрачным.
    static func apply(_ result: Live360Result, to spot: Live360Spot, device: MTLDevice, mix: Float) -> [SCNMaterial] {
        let pano = SCNMaterialProperty(contents: result.pano)
        pano.mipFilter = .linear; pano.minificationFilter = .linear; pano.magnificationFilter = .linear; pano.wrapS = .repeat; pano.maxAnisotropy = 8
        let depthTexture = result.depth.flatMap { Live360.depthTexture($0, device: device) }
        let depth = SCNMaterialProperty(contents: depthTexture ?? UIColor.white)
        let floor = SCNMaterialProperty(contents: result.floor ?? UIColor.gray)
        floor.mipFilter = .linear
        let rect = result.floorRect ?? SIMD4<Float>(0, 0, 1, 1)
        var materials: [SCNMaterial] = []
        for root in spot.nodes {
            root.enumerateHierarchy { node, _ in
                guard let source = node.geometry, !isGlass(node, source), let geometry = source.copy() as? SCNGeometry else { return }
                geometry.materials = geometry.materials.map { original in
                    let m = (original.copy() as? SCNMaterial) ?? original
                    m.shaderModifiers = [.fragment: Live360.projectShader]
                    m.setValue(pano, forKey: "panoTex")
                    m.setValue(depth, forKey: "depthTex")
                    m.setValue(floor, forKey: "floorTex")
                    m.setValue(NSValue(scnVector3: SCNVector3(spot.eye.x, spot.eye.y, spot.eye.z)), forKey: "capPos")
                    m.setValue(NSValue(scnVector4: SCNVector4(rect.x, rect.y, rect.z, rect.w)), forKey: "floorRect")
                    m.setValue(NSNumber(value: mix), forKey: "panoMix")
                    m.setValue(NSNumber(value: depthTexture == nil ? 0 : 1), forKey: "useDepth")
                    m.setValue(NSNumber(value: result.floor == nil ? 0 : 1), forKey: "useFloor")
                    m.setValue(NSNumber(value: Float(Live360.vf)), forKey: "panoVF")
                    m.setValue(NSNumber(value: spot.exterior ? Live360.latTopOutside : Live360.latTopInside), forKey: "latTop")
                    m.setValue(NSNumber(value: spot.exterior ? Live360.latBottomOutside : Live360.latBottomInside), forKey: "latBottom")
                    m.setValue(NSValue(scnVector3: SCNVector3(1, 1, 1)), forKey: "tint")
                    materials.append(m)
                    return m
                }
                node.geometry = geometry
            }
        }
        return materials
    }

    /// Одеть узлы рендерами нескольких точек (дом снаружи): у каждого пикселя — панорама лучшей точки.
    static func applyMulti(_ shots: [(result: Live360Result, spot: Live360Spot)], to roots: [SCNNode], device: MTLDevice, mix: Float) -> [SCNMaterial] {
        let used = Array(shots.prefix(5))
        let panos: [SCNMaterialProperty] = used.map { shot in
            let p = SCNMaterialProperty(contents: shot.result.pano)
            p.mipFilter = .linear; p.minificationFilter = .linear; p.magnificationFilter = .linear; p.wrapS = .repeat; p.maxAnisotropy = 8
            return p
        }
        let depths: [(SCNMaterialProperty, Bool)] = used.map { shot in
            let texture = shot.result.depth.flatMap { Live360.depthTexture($0, device: device) }
            return (SCNMaterialProperty(contents: texture ?? UIColor.white), texture != nil)
        }
        var materials: [SCNMaterial] = []
        for root in roots {
            root.enumerateHierarchy { node, _ in
                guard let source = node.geometry, !isGlass(node, source), let geometry = source.copy() as? SCNGeometry else { return }
                geometry.materials = geometry.materials.map { original in
                    let m = (original.copy() as? SCNMaterial) ?? original
                    m.shaderModifiers = [.fragment: Live360.projectShaderMulti]
                    m.setValue(NSNumber(value: mix), forKey: "panoMix")
                    m.setValue(NSNumber(value: Float(used.count)), forKey: "spotCount")
                    m.setValue(NSNumber(value: Float(Live360.vf)), forKey: "panoVF")
                    m.setValue(NSValue(scnVector3: SCNVector3(1, 1, 1)), forKey: "tint")
                    for i in 0..<5 {
                        let k = min(i, max(0, used.count - 1))
                        guard !used.isEmpty else { break }
                        let spot = used[k].spot
                        m.setValue(panos[k], forKey: "panoTex\(i)")
                        m.setValue(depths[k].0, forKey: "depthTex\(i)")
                        m.setValue(NSValue(scnVector3: SCNVector3(spot.eye.x, spot.eye.y, spot.eye.z)), forKey: "capPos\(i)")
                        m.setValue(NSNumber(value: depths[k].1 ? 1 : 0), forKey: "useDepth\(i)")
                        m.setValue(NSNumber(value: spot.exterior ? Live360.latTopOutside : Live360.latTopInside), forKey: "latTop\(i)")
                        m.setValue(NSNumber(value: spot.exterior ? Live360.latBottomOutside : Live360.latBottomInside), forKey: "latBottom\(i)")
                    }
                    materials.append(m)
                    return m
                }
                node.geometry = geometry
            }
        }
        return materials
    }

    /// «3D ↔ Рендер» и вечерний тон: значения в уже одетых материалах (стекло не одевается — оно всегда прозрачное).
    static func set(_ materials: [SCNMaterial], mix: Float, evening: Bool) {
        let tint = evening ? SCNVector3(0.72, 0.66, 0.6) : SCNVector3(1, 1, 1)
        for m in materials {
            m.setValue(NSNumber(value: mix), forKey: "panoMix")
            m.setValue(NSValue(scnVector3: tint), forKey: "tint")
        }
    }
}

// MARK: - Глубина любой формы для шейдеров (переходы 360°, кино‑прогулка)

extension Live360 {
    /// Карта расстояний `width` × `height` (метры, построчно) → текстура r32Float; небо и пустота — «очень далеко» (как
    /// у `depthTexture(_:device:)`).
    static func depthTexture(_ depth: [Float], width: Int, height: Int, device: MTLDevice) -> MTLTexture? {
        guard width > 0, height > 0, depth.count >= width * height else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: width, height: height, mipmapped: false)
        desc.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        let clamped: [Float] = depth[0..<(width * height)].map { $0.isFinite ? $0 : 1e6 }
        clamped.withUnsafeBytes { buf in
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: buf.baseAddress!, bytesPerRow: width * 4)
        }
        return texture
    }
}

// MARK: - «Живой рендер 360°» v2: точка съёмки → шесть проверенных граней ИИ → куб без растяжек
//
// Рендер показывается только из той точки, откуда снят (как у Matterport): никаких натяжек панорамы на 3D.
// В точке — шесть перспективных кадров точного эскиза (100°, 1:1, общая экспозиция), каждый рисует ИИ через общий
// конвейер с проверкой геометрии (`GeometryLockedRender`); затем грани сводятся в куб 90° (`CubeStitch`) и панораму
// для переходов. Точная глубина — из тех же проходов эскиза.

/// Точка съёмки 360°: где глаз, что за вид (изнутри или снаружи), факты сцены для ИИ и фото товаров.
struct Live360Point {
    let id: String
    let title: String
    let eye: SIMD3<Float>
    let view: RenderView
    let facts: String
    let products: [MaterialReference]

    init(id: String, title: String, eye: SIMD3<Float>, view: RenderView, facts: String, products: [MaterialReference] = []) {
        self.id = id
        self.title = title
        self.eye = eye
        self.view = view
        self.facts = facts
        self.products = products
    }
}

/// Готовый куб точки: шесть граней 90° (1536 px, порядок `CubeStitch`), панорама 2048 × 1024 (для переходов)
/// и точная глубина 1024 × 512 (метры, из 3D).
/// Готовые кубы точек, которые рисуются параллельно (`renderPoints` прогулки): задача точки кладёт куб сюда,
/// а не возвращает его из группы задач (результат группы должен быть Sendable).
@MainActor final class Live360CubeBox {
    var items: [Int: Live360Cube] = [:]
}

struct Live360Cube {
    let id: String
    let eye: SIMD3<Float>
    let faces: [UIImage]
    let pano: UIImage
    let depth: [Float]
    let verified: Bool
}

@MainActor enum Live360V2 {
    nonisolated static let faceFOV: Double = 100
    /// Эскиз грани для ИИ (2K) и грань куба после склейки (с полем 90° — те же пиксели на градус).
    nonisolated static let captureSize = 2048
    nonisolated static let faceSize = 1536
    nonisolated static let panoWidth = 2048
    nonisolated static let depthWidth = 1024, depthHeight = 512
    /// Боковые грани (+X, −X, +Z, −Z): по ним — общая экспозиция точки.
    nonisolated static let sideFaces = [0, 1, 4, 5]
    /// Срок одной грани со всеми попытками. Точка ждёт самую медленную из шести граней: раньше одна грань могла
    /// занять до 3 попыток × 10 минут, и «Улица в 360°» (до 9 точек по очереди) шла больше часа. Теперь грань,
    /// не успевшая за срок или упавшая с ошибкой сервера, — точный 3D: точка готова за 1–3 минуты и видна в прогулке,
    /// а «Фото 360°» ещё раз дорисует только такие грани (готовые оплаченные сервер отдаст из кэша по ключу).
    nonisolated static let faceBudget: TimeInterval = 180

    /// Свободная память процесса (байт) — сколько точек 360° и кадров прогулки рисовать одновременно (`RenderSpeed`).
    nonisolated static func availableMemory() -> UInt64 { UInt64(os_proc_available_memory()) }

    /// Остановили вручную (плашка «Стоп», уход с экрана) — в отличие от срока грани и ошибки сервера.
    static func isStop(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let stop = error as? RenderStop, stop == .cancelled { return true }
        if let url = error as? URLError, url.code == .cancelled { return true }
        return false
    }

    /// Цена точек: шесть кадров 2K на точку (с запасом на проверочные повторы — его считает `credits`).
    static func price(points: Int) -> Int? {
        GeometryLockedRender.credits(frames: 6 * max(0, points))
    }

    /// Ожидаемая цена (по точной цене кадра) — для «≈ N · не больше M».
    static func approx(points: Int) -> Int? {
        GeometryLockedRender.approxCredits(frames: 6 * max(0, points))
    }

    /// Камера грани `face` в точке `eye`: оси `CubeStitch.basis` (камера смотрит вдоль своей −Z), квадратный кадр.
    static func faceCamera(eye: SIMD3<Float>, face: Int, fov: Double, template: SCNCamera?) -> SCNNode {
        let node = SCNNode()
        let camera = RenderSketch.sketchCamera(from: template, fov: fov)
        // Камера прогулки в режиме 360° видит только «небо» куба — грани снимают всю сцену.
        camera.categoryBitMask = -1
        camera.zNear = 0.02
        node.camera = camera
        node.name = "live360Face\(face)"
        let b = CubeStitch.basis(face)
        let f = SIMD3<Float>(Float(b.forward.x), Float(b.forward.y), Float(b.forward.z))
        let u = SIMD3<Float>(Float(b.up.x), Float(b.up.y), Float(b.up.z))
        let r = SIMD3<Float>(Float(b.right.x), Float(b.right.y), Float(b.right.z))
        node.simdPosition = eye
        node.simdOrientation = simd_quatf(simd_float3x3(columns: (r, u, -f)))
        return node
    }

    /// Камера‑образец сцены (настройки света и тона прогулки или двойника дома).
    static func templateCamera(in scene: SCNScene) -> SCNCamera? {
        scene.rootNode.childNodes.first { $0.camera != nil && !($0.name ?? "").hasPrefix("live360Face") }?.camera
    }

    /// Проходы шести граней точки (синхронно, на главном потоке): общая экспозиция по боковым граням.
    /// Зритель 360° этой сцены на время снимка убирается (`Live360Viewer.liveScene`).
    static func capture(_ point: Live360Point, scene: SCNScene, rig: SketchRig, hidden: [SCNNode], size: Int) -> [SketchPasses]? {
        Live360Viewer.liveScene(scene) {
            let template = templateCamera(in: scene)
            let cameras = (0..<6).map { faceCamera(eye: point.eye, face: $0, fov: faceFOV, template: template) }
            let square = CGSize(width: size, height: size)
            let exposure = rig.autoExposure(pointsOfView: sideFaces.map { cameras[$0] }, size: square, hidden: hidden)
            var passes: [SketchPasses] = []
            for camera in cameras {
                guard let shot = rig.capture(pointOfView: camera, size: square, exposure: exposure, hidden: hidden, interior: point.view == .interior) else { return nil }
                passes.append(shot)
            }
            return passes
        }
    }

    /// Проходы шести граней точки без разбора пикселей на главном потоке: на главном — только снимки SceneKit (грань за
    /// гранью, каждая — в состоянии сцены `state`: дизайн, свет комнаты, улица за окнами), глубина, нормали, рёбра,
    /// классы и маски — вне его. Грани разбираются по одной: в памяти — снимки одной грани, а не шести (2K × 6 —
    /// сотни мегабайт). Общая экспозиция — по боковым граням, один раз на точку.
    static func captureSketches(_ point: Live360Point, scene: SCNScene, rig: SketchRig, hidden: [SCNNode], size: Int,
                                state: (() -> Void) -> Void = { $0() }) async -> Live360Sketches? {
        let square = CGSize(width: size, height: size)
        let interior = point.view == .interior
        var exposure: Float?
        var passes: [SketchPasses] = []
        for k in 0..<6 {
            if Task.isCancelled { return nil }
            var shot: SketchSnapshot?
            state {
                Live360Viewer.liveScene(scene) {
                    let template = templateCamera(in: scene)
                    if exposure == nil {
                        let sides = sideFaces.map { faceCamera(eye: point.eye, face: $0, fov: faceFOV, template: template) }
                        exposure = rig.autoExposure(pointsOfView: sides, size: square, hidden: hidden)
                    }
                    let camera = faceCamera(eye: point.eye, face: k, fov: faceFOV, template: template)
                    shot = rig.snapshot(pointOfView: camera, size: square, exposure: exposure, hidden: hidden, interior: interior)
                }
            }
            guard let shot, let analyzed = await SketchRig.analyzeDetached(shot) else { return nil }
            passes.append(analyzed)
        }
        return await Live360Sketches.make(passes)
    }

    /// Шесть граней ИИ по проходам эскиза → куб (проходы — массивом: держатся, пока идёт рендер точки; в долгих задачах —
    /// `render(_:sketches:…)`, где эскиз грани отпускается сразу после её проверки).
    static func render(_ point: Live360Point, passes: [SketchPasses], key: String, job: RenderJobState, app: AppStore, recipe: RenderRecipe,
                       composeOutside: Bool, outsidePlates: [UIImage]? = nil, run: RenderRun? = nil, nonce: String? = nil,
                       report: @escaping (RenderStep?) -> Void) async throws -> Live360Cube {
        guard passes.count == 6, let sketches = await Live360Sketches.make(passes) else { throw ClaudeError.api("Не удалось снять 3D для рендера.".tr) }
        return try await render(point, sketches: sketches, key: key, job: job, app: app, recipe: recipe, composeOutside: composeOutside,
                                outsidePlates: outsidePlates, run: run, nonce: nonce, report: report)
    }

    private static func kind(_ recipe: RenderRecipe) -> String {
        switch recipe.feature {
        case .street360: return "street360"
        case .house360: return "house360"
        default: return "live360"
        }
    }

    /// Точка, оборванная на полпути (кончились кредиты, пропала связь, «Стоп»), дорисовывается с прежней меткой запуска:
    /// уже оплаченные грани сервер отдаёт из кэша, а не рисует и не списывает второй раз. Метка живёт, пока куб не сохранён.
    private static func pendingID(_ point: Live360Point, key: String, recipe: RenderRecipe) -> String {
        "\(kind(recipe)):\(key):" + (recipe.feature == .windowPlate ? "plate" : point.id)
    }

    /// Запрос одной грани точки — один и тот же сейчас и для «свернули приложение» (`enlist`).
    private static func faceRequest(_ point: Live360Point, face k: Int, sketch: SketchPasses, key: String, recipe: RenderRecipe,
                                    composeOutside: Bool, outsidePlates: [UIImage]?, run: RenderRun?, nonce: String?) -> LockedRenderRequest {
        var recipe = recipe
        let kind = kind(recipe), pendingID = pendingID(point, key: key, recipe: recipe)
        // Метка — у каждой грани своя: повтор после искажённой грани рисует заново только её, хорошие отдаёт кэш.
        let launch = nonce.map { $0.isEmpty ? "" : Live360Pending.nonce("\(pendingID):f\(k)", fresh: $0) } ?? ""
        let item = (recipe.feature == .windowPlate ? "plate" : point.id) + (launch.isEmpty ? "" : "-" + launch)
        recipe.fov = faceFOV
        recipe.aspect = "1:1"
        recipe.resolution = "2K"
        var request = LockedRenderRequest(sketch: sketch, recipe: recipe, facts: point.facts)
        request.products = point.products
        // Вид за окном — только грани, где через стекло правда видно улицу (не потолку, полу и глухим стенам).
        request.outsidePlate = sketch.outsideShare > 0.002 ? outsidePlates.flatMap { $0.indices.contains(k) ? $0[k] : nil } : nil
        request.requestKey = "\(kind):\(key):\(item)-f\(k)"
        request.composeOutside = composeOutside
        request.run = run
        request.timeBudget = faceBudget
        return request
    }

    /// Шесть граней точки — запросами на диск: свернут приложение, их отправит сама iOS (Core/FrameCourier.swift).
    static func enlist(_ point: Live360Point, sketches: Live360Sketches, key: String, title: String, job: RenderJobState, app: AppStore,
                       recipe: RenderRecipe, composeOutside: Bool, outsidePlates: [UIImage]?, nonce: String) async {
        for k in 0..<6 {
            guard !Task.isCancelled, let sketch = sketches.take(k) else { return }
            await GeometryLockedRender.enlist(faceRequest(point, face: k, sketch: sketch, key: key, recipe: recipe, composeOutside: composeOutside,
                                                          outsidePlates: outsidePlates, run: nil, nonce: nonce),
                                              title: title, job: job, store: app)
        }
    }

    /// Шесть граней ИИ по эскизам точки → куб. Грани рисуются параллельно; каждая — со своим ключом запроса
    /// («<вид>:<ключ>:<точка>[-<запуск>]-f<k>»: повтор после обрыва внутри запуска — тот же кадр, бесплатно; `nonce` —
    /// метка запуска, который начал человек: перерисовка не получает из кэша сервера прежний, отвергнутый кадр).
    /// `outsidePlates` — вид за окном (грани «плашки» окна) как образец для ИИ. `run` — запуск функции
    /// (`RenderJobState.begin`): перерисовки граней берутся из его запаса, и другая функция того же дома его не сбросит.
    /// Эскиз грани отпускается, как только её кадр готов и проверен. Готовый куб сохраняется (`Live360Store.saveV2`).
    static func render(_ point: Live360Point, sketches: Live360Sketches, key: String, job: RenderJobState, app: AppStore, recipe: RenderRecipe,
                       composeOutside: Bool, outsidePlates: [UIImage]? = nil, run: RenderRun? = nil, nonce: String? = nil,
                       report: @escaping (RenderStep?) -> Void) async throws -> Live360Cube {
        let pendingID = pendingID(point, key: key, recipe: recipe)
        // Ход точки — по самой медленной грани (этапы граней на плашке ведёт сам конвейер по ключу запроса).
        let progress = Live360FaceProgress(report: report)
        // Первая ошибка граней — причина, если ни одна грань не нарисована.
        let firstError = Live360FirstError()
        report(.drawing)
        let results: [Int: LockedRenderResult] = try await withThrowingTaskGroup(of: (Int, LockedRenderResult).self) { group in
            for k in 0..<6 {
                // Эскиз грани забирается из точки: дальше его держит только задача грани (и отпускает после проверки).
                guard let sketch = sketches.take(k) else { throw ClaudeError.api("Не удалось снять 3D для рендера.".tr) }
                let sent = faceRequest(point, face: k, sketch: sketch, key: key, recipe: recipe, composeOutside: composeOutside,
                                       outsidePlates: outsidePlates, run: run, nonce: nonce)
                group.addTask { @MainActor in
                    do {
                        let result = try await GeometryLockedRender.render(sent, job: job, store: app) { step in progress.step(k, step) }
                        return (k, result)
                    } catch {
                        // «Стоп» останавливает всю точку; срок грани и ошибка сервера — только эту грань: точный 3D.
                        if Self.isStop(error) { throw error }
                        if firstError.error == nil { firstError.error = error }
                        progress.step(k, .done)
                        return (k, LockedRenderResult(image: sent.sketch.beauty, verified: false, fallback: true, score: nil,
                                                      engine: nil, attempts: 0))
                    }
                }
            }
            var out: [Int: LockedRenderResult] = [:]
            for try await (k, result) in group { out[k] = result }
            return out
        }
        guard results.count == 6 else { throw ClaudeError.api("Не удалось нарисовать фото 360°.".tr) }
        // Ни одна грань не нарисована ИИ (сервер не отвечает, кредиты кончились): точку не сохраняем как готовую —
        // ошибка с причиной, «Фото 360°» ещё раз попробует её снова.
        if results.values.allSatisfy({ $0.fallback && $0.attempts == 0 }) {
            throw Live360Unanswered(underlying: firstError.error)
        }
        report(.stitching)
        let ordered = (0..<6).compactMap { results[$0] }
        let cube = try await assemble(point, images: ordered.map(\.image), depth: sketches.depth, verified: ordered.allSatisfy { $0.verified && !$0.fallback })
        report(.saving)
        // Движок — закреплённый за домом (он закрепляется только строго проверенным кадром и снимается, если сервер
        // его отверг), а не движок первой грани: та могла пройти мягко или запасным движком, и после перезапуска
        // `restore` закрепил бы движок, который проверку не прошёл или которого на сервере уже нет.
        let meta = Live360Store.V2Meta(eye: [point.eye.x, point.eye.y, point.eye.z], verified: ordered.map(\.verified), fallback: ordered.map(\.fallback),
                                       scores: ordered.map(\.score), engine: job.engine, createdAt: Date())
        Live360Store.saveV2(cube, meta: meta, key: key)
        // Грань, не дождавшаяся ответа (срок, ошибка сервера), могла дорисоваться на сервере и быть оплаченной:
        // метка запуска остаётся — «Фото 360°» ещё раз заберёт её из кэша, а не нарисует и не спишет снова.
        // Все грани хорошие — точка закончена, метки не нужны; искажённая грань получит новую метку и нарисуется заново.
        let finished = !ordered.contains(where: \.fallback)
        for (k, face) in ordered.enumerated() where finished || (face.fallback && face.attempts > 0) { Live360Pending.clear("\(pendingID):f\(k)") }
        report(.done)
        return cube
    }

    /// Рендер точки целиком: снимок шести граней (на главном потоке — только SceneKit) и ИИ по ним. `run` и `nonce` —
    /// как у `render`: запас перерисовок запуска и метка запуска в ключе запроса.
    static func make(_ point: Live360Point, scene: SCNScene, rig: SketchRig, key: String, job: RenderJobState, app: AppStore, recipe: RenderRecipe,
                     composeOutside: Bool = false, hidden: [SCNNode] = [], run: RenderRun? = nil, nonce: String? = nil,
                     report: @escaping (RenderStep?) -> Void) async throws -> Live360Cube {
        if RenderJobs.isStopped(key) { throw RenderStop.cancelled }
        report(.snapshot)
        guard let sketches = await captureSketches(point, scene: scene, rig: rig, hidden: hidden, size: captureSize) else {
            report(nil)
            throw ClaudeError.api("Не удалось снять 3D для рендера.".tr)
        }
        do {
            return try await render(point, sketches: sketches, key: key, job: job, app: app, recipe: recipe, composeOutside: composeOutside,
                                    run: run, nonce: nonce, report: report)
        } catch {
            report(nil)
            throw error
        }
    }

    /// Готовый куб точки с диска (оплачен раньше — бесплатно); nil — не весь на месте.
    static func load(_ id: String, key: String) -> Live360Cube? { Live360Store.loadV2(id, key: key) }

    /// То же, не держа главный поток: ждёт очередь хранилища (и запись только что нарисованной точки) без блокировки.
    static func loadAsync(_ id: String, key: String) async -> Live360Cube? { await Live360Store.loadV2Async(id, key: key) }

    /// Куб точно из 3D, без ИИ (проверки CI, превью): те же камеры, экспозиция и склейка.
    static func exact(_ point: Live360Point, scene: SCNScene, rig: SketchRig, hidden: [SCNNode] = []) -> Live360Cube? {
        exact(point, scene: scene, rig: rig, hidden: hidden, captureSize: captureSize)
    }

    /// То же с размером эскиза `captureSize` (грань куба — 3/4 его: с поля 100° на 90° без потери чёткости).
    static func exact(_ point: Live360Point, scene: SCNScene, rig: SketchRig, hidden: [SCNNode] = [], captureSize: Int) -> Live360Cube? {
        guard let passes = capture(point, scene: scene, rig: rig, hidden: hidden, size: captureSize) else { return nil }
        let out = max(16, captureSize * 3 / 4)
        guard let faces = rgbaFaces(passes.map(\.beauty)) else { return nil }
        let depth = depthPano(passes)
        return cube(point, faces: faces, size: out, depth: depth, verified: false)
    }

    /// Склейка не на главном потоке: грани ИИ → куб 90° (1536 px) и панорама; глубина — из проходов эскиза.
    static func assemble(_ point: Live360Point, images: [UIImage], passes: [SketchPasses], verified: Bool) async throws -> Live360Cube {
        let depthFaces = passes.map { $0.depth }
        let depth = await Task.detached(priority: .userInitiated) { Self.depthPano(depthFaces) }.value
        return try await assemble(point, images: images, depth: depth, verified: verified)
    }

    /// То же с готовой точной глубиной точки (`Live360Sketches.depth`).
    static func assemble(_ point: Live360Point, images: [UIImage], depth: [Float], verified: Bool) async throws -> Live360Cube {
        let size = faceSize, width = panoWidth, fov = faceFOV
        // Грани и панорама — сразу в картинки (вне главного потока): массивы пикселей склейки не переживают этот шаг.
        let made: (faces: [UIImage], pano: UIImage)? = await Task.detached(priority: .userInitiated) {
            guard let faces = Self.rgbaFaces(images) else { return nil }
            let cube = CubeStitch.stitch(faces, fov: fov, size: size)
            guard cube.count == 6 else { return nil }
            let images = cube.compactMap { Self.image($0) }
            guard images.count == 6, let pano = Self.image(CubeStitch.equirect(cube, width: width)) else { return nil }
            return (images, pano)
        }.value
        guard let made else { throw ClaudeError.api("Не удалось собрать фото 360°.".tr) }
        return Live360Cube(id: point.id, eye: point.eye, faces: made.faces, pano: made.pano, depth: depth, verified: verified)
    }

    /// Куб из граней эскиза (синхронно): склейка, панорама, готовая глубина.
    private static func cube(_ point: Live360Point, faces: [RGBAImage], size: Int, depth: [Float], verified: Bool) -> Live360Cube? {
        let stitched = CubeStitch.stitch(faces, fov: faceFOV, size: size)
        let images = stitched.compactMap { image($0) }
        guard images.count == 6, let pano = image(CubeStitch.equirect(stitched, width: panoWidth)) else { return nil }
        return Live360Cube(id: point.id, eye: point.eye, faces: images, pano: pano, depth: depth, verified: verified)
    }

    /// Пиксели граней (все — одного квадратного размера, по самой крупной).
    nonisolated static func rgbaFaces(_ images: [UIImage]) -> [RGBAImage]? {
        guard images.count == 6 else { return nil }
        let side = images.map { Int(max($0.size.width * $0.scale, $0.size.height * $0.scale).rounded()) }.max() ?? 0
        guard side > 8 else { return nil }
        var out: [RGBAImage] = []
        for image in images {
            guard let pixels = RenderSketch.rgba(image, width: side, height: side) else { return nil }
            out.append(RGBAImage(width: side, height: side, pixels: pixels))
        }
        return out
    }

    /// Точная глубина точки: панорама 1024 × 512 из глубин шести граней (ближайший пиксель).
    nonisolated static func depthPano(_ passes: [SketchPasses]) -> [Float] { depthPano(passes.map { $0.depth }) }

    nonisolated static func depthPano(_ maps: [GrayMap?]) -> [Float] {
        let maps = maps.compactMap { $0 }
        guard maps.count == 6, let side = maps.first?.width, side > 0, maps.allSatisfy({ $0.width == side && $0.height == side }) else {
            return [Float](repeating: .infinity, count: depthWidth * depthHeight)
        }
        // Глубина эскиза — половинного размера, тексель i = пиксель 2i полного кадра: его центр — (i + 0,25)/размер.
        return CubeStitch.equirectNearest(maps.map(\.values), faceSize: side, fov: faceFOV, width: depthWidth, sampleOffset: 0.25)
    }

    nonisolated static func image(_ rgba: RGBAImage) -> UIImage? {
        Live360.image(rgba: rgba.pixels, width: rgba.width, height: rgba.height).map { UIImage(cgImage: $0) }
    }
}

/// Эскизы шести граней точки для рендера: точная глубина точки считается сразу, а эскиз каждой грани забирается
/// задачей этой грани (`take`) — и отпускается, как только её кадр ИИ готов и проверен (2K‑проходы шести граней —
/// сотни мегабайт, держать их до конца рендера точки незачем).
final class Live360Sketches: @unchecked Sendable {
    private let lock = NSLock()
    private var faces: [SketchPasses?]
    /// Точная глубина точки 1024 × 512 (метры) из глубин граней.
    let depth: [Float]

    private init(faces: [SketchPasses], depth: [Float]) {
        self.faces = faces.map { Optional($0) }
        self.depth = depth
    }

    /// Шесть граней → эскизы точки (глубина — вне главного потока); nil — граней не шесть.
    static func make(_ passes: [SketchPasses]) async -> Live360Sketches? {
        guard passes.count == 6 else { return nil }
        let maps = passes.map(\.depth)
        let depth = await Task.detached(priority: .userInitiated) { Live360V2.depthPano(maps) }.value
        return Live360Sketches(faces: passes, depth: depth)
    }

    /// Эскиз грани `k` — один раз: дальше его держит только тот, кто забрал.
    func take(_ k: Int) -> SketchPasses? {
        lock.lock()
        defer { lock.unlock() }
        guard faces.indices.contains(k) else { return nil }
        let sketch = faces[k]
        faces[k] = nil
        return sketch
    }
}

/// Ход шести граней точки: на экран — этап самой медленной грани (не прыгает назад).
@MainActor private final class Live360FaceProgress {
    private var stages = [Double](repeating: 0, count: 6)
    private var shown: RenderStep? = .drawing
    private let report: (RenderStep?) -> Void

    init(report: @escaping (RenderStep?) -> Void) { self.report = report }

    func step(_ face: Int, _ step: RenderStep?) {
        guard let step, stages.indices.contains(face) else { return }
        stages[face] = max(stages[face], step == .done ? 1 : step.fraction)
        let slowest = stages.min() ?? 0
        let order: [RenderStep] = [.drawing, .checking]
        let pick = order.last { $0.fraction <= slowest + 1e-9 } ?? .drawing
        if pick != shown { shown = pick; report(pick) }
    }
}

// MARK: - Хранение v2: в той же папке Live360/<ключ>/ (удаление объекта и платный архив работают как раньше)

extension Live360Store {
    /// Что известно о точке: проверена ли каждая грань, не заменена ли точным 3D, оценки, движок, когда нарисована.
    struct V2Meta: Codable {
        var v: Int = 2
        var eye: [Float]
        var verified: [Bool]
        var fallback: [Bool]
        var scores: [RenderScore?]
        var engine: String?
        var createdAt: Date
    }

    private static func v2(_ dir: URL, _ id: String, _ suffix: String) -> URL { dir.appendingPathComponent("v2-\(id)-\(suffix)") }
    private static func v2Files(_ dir: URL, _ id: String) -> [URL] {
        (0..<6).map { v2(dir, id, "face\($0).jpg") } + [v2(dir, id, "pano.jpg"), v2(dir, id, "depth.bin"), v2(dir, id, "meta.json")]
    }

    /// Сохранить куб точки (по очереди, не на главном потоке); описание пишется последним — по нему точка «готова».
    static func saveV2(_ cube: Live360Cube, meta: V2Meta, key: String) {
        queue.async {
            let dir = folder(key)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (k, face) in cube.faces.enumerated() {
                try? face.jpegData(compressionQuality: 0.9)?.write(to: v2(dir, cube.id, "face\(k).jpg"), options: .atomic)
            }
            try? cube.pano.jpegData(compressionQuality: 0.9)?.write(to: v2(dir, cube.id, "pano.jpg"), options: .atomic)
            try? cube.depth.withUnsafeBytes { Data($0) }.write(to: v2(dir, cube.id, "depth.bin"), options: .atomic)
            try? JSONEncoder().encode(meta).write(to: v2(dir, cube.id, "meta.json"), options: .atomic)
            DataLedger.record(.live360, key: key)
        }
    }

    /// Куб точки; nil — хоть одного файла нет (или он не читается).
    static func loadV2(_ id: String, key: String) -> Live360Cube? {
        queue.sync { readV2(id, key: key) }
    }

    /// То же, не блокируя вызывающий поток: чтение — в очереди хранилища после всех записей, поставленных раньше
    /// (вернулся куб — сохранение этой точки уже закончено).
    static func loadV2Async(_ id: String, key: String) async -> Live360Cube? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Live360Cube?, Never>) in
            queue.async { continuation.resume(returning: readV2(id, key: key)) }
        }
    }

    /// Чтение куба точки с диска (только внутри `queue`).
    private static func readV2(_ id: String, key: String) -> Live360Cube? {
        let dir = folder(key)
        guard v2Files(dir, id).allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }),
              let meta = (try? Data(contentsOf: v2(dir, id, "meta.json"))).flatMap({ try? JSONDecoder().decode(V2Meta.self, from: $0) }),
              meta.eye.count == 3 else { return nil }
        let faces = (0..<6).compactMap { UIImage(contentsOfFile: v2(dir, id, "face\($0).jpg").path) }
        guard faces.count == 6, let pano = UIImage(contentsOfFile: v2(dir, id, "pano.jpg").path),
              let data = try? Data(contentsOf: v2(dir, id, "depth.bin")),
              data.count == Live360V2.depthWidth * Live360V2.depthHeight * 4 else { return nil }
        let depth = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let verified = !meta.verified.isEmpty && meta.verified.allSatisfy { $0 } && !meta.fallback.contains(true)
        return Live360Cube(id: id, eye: SIMD3<Float>(meta.eye[0], meta.eye[1], meta.eye[2]), faces: faces, pano: pano, depth: depth, verified: verified)
    }

    /// Все файлы точки на месте (без чтения картинок).
    static func hasV2(_ id: String, key: String) -> Bool {
        queue.sync { v2Files(folder(key), id).allSatisfy { FileManager.default.fileExists(atPath: $0.path) } }
    }

    static func metaV2(_ id: String, key: String) -> V2Meta? {
        queue.sync {
            (try? Data(contentsOf: v2(folder(key), id, "meta.json"))).flatMap { try? JSONDecoder().decode(V2Meta.self, from: $0) }
        }
    }

    /// Одна грань сохранённой точки (опорный кадр для ИИ после перезапуска).
    static func faceV2(_ id: String, face: Int, key: String) -> UIImage? {
        queue.sync { UIImage(contentsOfFile: v2(folder(key), id, "face\(face).jpg").path) }
    }

    /// Точки v2, у которых есть описание (готовые), — по именам файлов.
    static func idsV2(key: String) -> [String] {
        queue.sync {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(key).path)) ?? []
            return names.compactMap { name -> String? in
                guard name.hasPrefix("v2-"), name.hasSuffix("-meta.json") else { return nil }
                return String(name.dropFirst(3).dropLast("-meta.json".count))
            }.sorted()
        }
    }

    /// Граф переходов точек этого рендера (v2-graph.json).
    static func saveGraph(_ graph: CaptureGraph, key: String) {
        queue.async {
            let dir = folder(key)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? JSONEncoder().encode(graph).write(to: dir.appendingPathComponent("v2-graph.json"), options: .atomic)
        }
    }

    static func loadGraph(key: String) -> CaptureGraph? {
        queue.sync {
            (try? Data(contentsOf: folder(key).appendingPathComponent("v2-graph.json"))).flatMap { try? JSONDecoder().decode(CaptureGraph.self, from: $0) }
        }
    }

    /// Есть ли старый (v1) рендер точки — панорама 21:9.
    static func hasV1(key: String, spot: Int) -> Bool {
        queue.sync { FileManager.default.fileExists(atPath: folder(key).appendingPathComponent("\(spot)-pano.jpg").path) }
    }
}

/// Метка запуска недорисованной точки 360°: пока куб точки не сохранён, следующий запуск берёт ту же метку — ключи
/// запросов граней совпадают, и сервер отдаёт уже оплаченные грани из кэша результатов (он хранит их три часа).
enum Live360Pending {
    /// Чуть меньше срока кэша сервера: после него прежние грани уже не вернуть — нужна новая метка.
    private static let life: TimeInterval = 2.5 * 3600
    private static func slot(_ id: String) -> String { "live360.pending." + id }

    static func nonce(_ id: String, fresh: String) -> String {
        let defaults = UserDefaults.standard
        let now = Date().timeIntervalSince1970
        if let saved = defaults.dictionary(forKey: slot(id)), let value = saved["nonce"] as? String, !value.isEmpty,
           let at = saved["at"] as? Double, now - at < life || FrameCourier.shared.isAnswered(launch: value) { return value }
        defaults.set(["nonce": fresh, "at": now], forKey: slot(id))
        return fresh
    }

    static func clear(_ id: String) { UserDefaults.standard.removeObject(forKey: slot(id)) }
}

/// Первая ошибка граней точки (грани рисуются параллельно на главном потоке).
/// Ни одна из шести граней точки не нарисована ИИ (сервер не отвечает, кредиты кончились, нет сети): следующие точки
/// не начинаем — каждая ждала бы тот же срок впустую. Текст — причина первой грани (кроме срока: он про 10 минут).
struct Live360Unanswered: LocalizedError {
    let underlying: Error?
    var errorDescription: String? {
        if let underlying, !(underlying is RenderStop) { return underlying.localizedDescription }
        return "Сервер ИИ не ответил вовремя. Нажмите «Фото 360°» ещё раз — дорисуем недостающее.".tr
    }
    /// Кончились кредиты — показать «Пополнить».
    var needsTopUp: Bool { (underlying as? ClaudeError)?.needsTopUp ?? false }
}

@MainActor final class Live360FirstError {
    /// Сама ошибка, а не текст: «не хватает кредитов» (`ClaudeError.credits`) несёт кнопку «Пополнить».
    var error: Error?
}
