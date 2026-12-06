import SwiftUI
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

    /// Пиксель стены, пола, мебели — из панорамы, если его видно из точки съёмки; пол вне видимого — дорисованный сверху;
    /// иначе — 3D‑материал. `panoMix` 0…1 — плавное переключение «3D ↔ Рендер».
    static let projectShader = """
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
    float3 dv = wp - capPos;
    float dist = max(length(dv), 0.0001);
    float3 dn = dv / dist;
    float yaw = atan2(dn.x, -dn.z);
    float lat = asin(clamp(dn.y, -1.0, 1.0));
    float2 puv = float2(fract(yaw * 0.15915494), 0.5 - lat / panoVF);
    float2 gx = dfdx(puv);
    float2 gy = dfdy(puv);
    gx.x -= floor(gx.x + 0.5);
    gy.x -= floor(gy.x + 0.5);
    constexpr sampler linearWrap(coord::normalized, filter::linear, mip_filter::linear, address::repeat);
    constexpr sampler nearestClamp(coord::normalized, filter::nearest, address::clamp_to_edge);
    constexpr sampler linearClamp(coord::normalized, filter::linear, mip_filter::linear, address::clamp_to_edge);
    float3 panoColor = panoTex.sample(linearWrap, puv, gradient2d(gx, gy)).rgb;
    float2 fuv = float2((wp.x - floorRect.x) / max(0.001, floorRect.z - floorRect.x), (wp.z - floorRect.y) / max(0.001, floorRect.w - floorRect.y));
    float3 floorColor = floorTex.sample(linearClamp, fuv).rgb;
    float depthHere = depthTex.sample(nearestClamp, puv).r;
    bool seen = lat < latTop && lat > latBottom;
    if (seen && useDepth > 0.5) { seen = dist <= depthHere * 1.012 + 0.035; }
    float3 base = _output.color.rgb;
    float3 color = base;
    if (seen) {
        color = panoColor * tint;
    } else if (useFloor > 0.5 && nw.y > 0.7 && wp.y < 0.08 && fuv.x >= 0.0 && fuv.x <= 1.0 && fuv.y >= 0.0 && fuv.y <= 1.0) {
        color = floorColor * tint;
    }
    _output.color.rgb = mix(base, color, panoMix);
    """

    /// Дом снаружи: до пяти точек съёмки (четыре вокруг на высоте глаз и одна сверху — кровля). Каждый пиксель берёт панораму
    /// той точки, откуда он виден прямее и ближе; не видно ни из одной — 3D‑материал.
    static let projectShaderMulti: String = {
        var args = "#pragma arguments\nfloat panoMix;\nfloat spotCount;\nfloat panoVF;\nfloat3 tint;\n"
        var body = """
        #pragma body
        float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float3 nw = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        constexpr sampler linearWrap(coord::normalized, filter::linear, mip_filter::linear, address::repeat);
        constexpr sampler nearestClamp(coord::normalized, filter::nearest, address::clamp_to_edge);
        float best = 0.0;
        float3 picked = _output.color.rgb;

        """
        for i in 0..<5 {
            args += "texture2d<float> panoTex\(i);\ntexture2d<float> depthTex\(i);\nfloat3 capPos\(i);\nfloat useDepth\(i);\nfloat latTop\(i);\nfloat latBottom\(i);\n"
            body += """
            {
                float3 dv = wp - capPos\(i);
                float dist = max(length(dv), 0.0001);
                float3 dn = dv / dist;
                float lat = asin(clamp(dn.y, -1.0, 1.0));
                float2 puv = float2(fract(atan2(dn.x, -dn.z) * 0.15915494), 0.5 - lat / panoVF);
                float2 gx = dfdx(puv); float2 gy = dfdy(puv);
                gx.x -= floor(gx.x + 0.5); gy.x -= floor(gy.x + 0.5);
                float3 c = panoTex\(i).sample(linearWrap, puv, gradient2d(gx, gy)).rgb;
                float D = depthTex\(i).sample(nearestClamp, puv).r;
                bool seen = \(i).0 < spotCount && lat < latTop\(i) && lat > latBottom\(i) && (useDepth\(i) < 0.5 || dist <= D * 1.012 + 0.05);
                float w = seen ? (0.05 + abs(dot(nw, -dn))) / (dist * dist) : 0.0;
                if (w > best) { best = w; picked = c * tint; }
            }

            """
        }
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

    /// Одеть узлы точки в её рендер. Материалы копируются (у каждой комнаты свои), исходные стёкла запоминаются.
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
                guard let geometry = node.geometry?.copy() as? SCNGeometry else { return }
                geometry.materials = geometry.materials.map { original in
                    let m = (original.copy() as? SCNMaterial) ?? original
                    // Стекло окна — непрозрачная «картина»: вид за окном — с рендера этой комнаты.
                    if m.transparency < 0.99 { m.setValue(NSNumber(value: Float(m.transparency)), forKey: "live360Glass"); m.transparency = 1 }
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
                guard let geometry = node.geometry?.copy() as? SCNGeometry else { return }
                geometry.materials = geometry.materials.map { original in
                    let m = (original.copy() as? SCNMaterial) ?? original
                    if m.transparency < 0.99 { m.setValue(NSNumber(value: Float(m.transparency)), forKey: "live360Glass"); m.transparency = 1 }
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

    /// «3D ↔ Рендер» и вечерний тон: значения в уже одетых материалах; стекло — прозрачное в 3D, «картина» в рендере.
    static func set(_ materials: [SCNMaterial], mix: Float, evening: Bool) {
        let tint = evening ? SCNVector3(0.72, 0.66, 0.6) : SCNVector3(1, 1, 1)
        for m in materials {
            m.setValue(NSNumber(value: mix), forKey: "panoMix")
            m.setValue(NSValue(scnVector3: tint), forKey: "tint")
            if let glass = m.value(forKey: "live360Glass") as? NSNumber { m.transparency = mix > 0.5 ? 1 : CGFloat(glass.floatValue) }
        }
    }
}
