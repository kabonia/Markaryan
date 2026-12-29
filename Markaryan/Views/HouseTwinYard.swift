import SceneKit
import UIKit
import simd

// MARK: - Участок снятого дома
// Дом, который человек снял снаружи, стоит там же, где дом живой студии: та же трава, хвоя и кора (картинки — LiveStudio/t),
// небо и дымка того же часа, деревья вокруг. Всё это — только на экране: эскизу для ИИ и файлам 3D нужен один дом.

/// Числа вида снаружи — подобраны по снимкам.
enum TwinTune {
    static let exposure: CGFloat = 1, white: CGFloat = 2.2, contrast: CGFloat = 0.06, saturation: CGFloat = 1.04
    static let bloom: CGFloat = 0.12, shade: CGFloat = 0.8, shadeReach: CGFloat = 1.1
    /// Солнце, луна, свет неба со всех сторон.
    static let sun = 1300.0, moon = 300.0, around: CGFloat = 0.7
    /// Дымка: где начинается и где в ней уже ничего не видно, м от камеры.
    static let hazeFrom = 58.0, hazeTo = 290.0
}

// MARK: - Краски часа

/// Краски по высоте солнца: день, закат и ночь переходят друг в друга без ступеней.
struct TwinDaylight {
    let toSun: SIMD3<Float>
    /// 1 — день; солнце у горизонта; темно.
    let day: Float, low: Float, night: Float

    init(azimuth: Double, elevation: Double) {
        let way = TwinSun.vector(azimuth: azimuth, elevation: elevation)
        toSun = SIMD3(Float(way.x), Float(way.y), Float(way.z))
        func rise(_ a: Double, _ b: Double) -> Float {
            let x = max(0, min(1, (elevation - a) / (b - a)))
            return Float(x * x * (3 - 2 * x))
        }
        day = rise(-3, 16)
        low = 1 - rise(4, 30)
        night = 1 - rise(-5, 7)
        power = Double(rise(-1, 9))
    }

    private let power: Double

    /// Ночью светит луна — с постоянной стороны: дом не проваливается в темноту.
    var moonlit: Bool { night > 0.6 }
    var toLight: SIMD3<Float> { moonlit ? simd_normalize(SIMD3(-0.5, 0.8, 0.45)) : simd_normalize(SIMD3(toSun.x, max(0.035, toSun.y), toSun.z)) }
    var lightPower: Double { moonlit ? TwinTune.moon : TwinTune.sun * power }
    var lightColor: SIMD3<Float> { moonlit ? Self.rgb(0x8FB0FF) : simd_mix(Self.rgb(0xFFF3E2), Self.rgb(0xFFAE74), SIMD3(repeating: low)) }

    /// Свет неба со всех сторон: у низкого солнца он держит тени, иначе двор на закате чёрный.
    var around: CGFloat { TwinTune.around * CGFloat(1 + 0.9 * low * (1 - night)) }

    // Небо — таким, каким его видно на экране.
    var top: SIMD3<Float> { blend(blend(Self.rgb(0x070D1C), Self.rgb(0x5E97CE), day), Self.rgb(0x5B76A0), low * day * 0.6) }
    var edge: SIMD3<Float> { blend(blend(Self.rgb(0x16202F), Self.rgb(0xC6D3DA), day), Self.rgb(0xDDA27C), low * (1 - night) * 0.75) }
    var glow: SIMD3<Float> { blend(Self.rgb(0xFFF1DA), Self.rgb(0xFFA45C), low) * (1 - night) }

    private func blend(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ k: Float) -> SIMD3<Float> { a + (b - a) * k }

    static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float(hex >> 16 & 255), Float(hex >> 8 & 255), Float(hex & 255)) / 255
    }

    /// Какой яркости должна быть точка сцены, чтобы на экране вышел этот цвет: камера сжимает светлое, здесь — обратно.
    static func scene(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let white = Float(TwinTune.white * TwinTune.white), gain = powf(2, Float(TwinTune.exposure))
        func back(_ v: Float) -> Float {
            let t = v <= 0.04045 ? v / 12.92 : powf((min(1, v) + 0.055) / 1.055, 2.4)
            return white / 2 * (t - 1 + ((1 - t) * (1 - t) + 4 * t / white).squareRoot()) / gain
        }
        return SIMD3(back(c.x), back(c.y), back(c.z))
    }

    /// Цвет экрана — в цвет сцены, который SceneKit понимает (дымка, лес вдали).
    static func paint(_ c: SIMD3<Float>) -> UIColor {
        let v = scene(c)
        func code(_ x: Float) -> CGFloat { CGFloat(x <= 0.0031308 ? x * 12.92 : 1.055 * powf(min(1, x), 1 / 2.4) - 0.055) }
        return UIColor(red: code(v.x), green: code(v.y), blue: code(v.z), alpha: 1)
    }
}

// MARK: - Небо

/// Небо с облаками под солнце этого часа и то, что отражается в доме. Рисуется вне главного потока.
enum TwinSky {
    /// Шум облаков: случайные числа в узлах сетки 256 × 256.
    private static let lattice: [Float] = {
        var seed: UInt64 = 5
        return (0..<65_536).map { _ in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(seed >> 40) / 16_777_216
        }
    }()

    private static func cloud(_ x: Float, _ y: Float, _ grid: UnsafePointer<Float>) -> Float {
        var x = x, y = y, share: Float = 0.5, sum: Float = 0
        for _ in 0..<5 {
            let left = x.rounded(.down), up = y.rounded(.down)
            let i = Int(left) & 255, j = (Int(up) & 255) << 8, i1 = (i + 1) & 255, j1 = (j + 256) & 65_535
            var u = x - left, v = y - up
            u = u * u * (3 - 2 * u)
            v = v * v * (3 - 2 * v)
            let a = grid[j + i], b = grid[j + i1], c = grid[j1 + i], d = grid[j1 + i1]
            sum += share * (a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v)
            x = x * 2.03 + 7.1
            y = y * 2.03 + 7.1
            share *= 0.5
        }
        return sum
    }

    /// Развёртка 2:1 для фона сцены: сверху небо, ниже горизонта — цвет дымки, в него уходит трава.
    static func image(_ light: TwinDaylight, width: Int, mapping: Live360Backdrop.Mapping) -> UIImage? {
        let height = width / 2
        let code = (0...1023).map { step -> UInt8 in
            let v = TwinDaylight.scene(SIMD3(repeating: Float(step) / 1023)).x
            return UInt8((255 * max(0, min(1, v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055))).rounded())
        }
        let top = light.top, edge = light.edge, glow = light.glow, sun = light.toSun, stars = light.night
        let puff = simd_mix(edge * 1.04, SIMD3(repeating: 0.12 + 0.86 * light.day) + glow * 0.06, SIMD3(repeating: 0.6))
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        pixels.withUnsafeMutableBufferPointer { out in
            lattice.withUnsafeBufferPointer { grid in
                let out = out.baseAddress!, grid = grid.baseAddress!
                DispatchQueue.concurrentPerform(iterations: height) { row in
                    let part = (Float(row) + 0.5) / Float(height), tilt = (0.5 - (mapping.flip ? 1 - part : part)) * Float.pi
                    let y = sinf(tilt), flat = cosf(tilt)
                    let base = y <= 0 ? edge : simd_mix(top, edge, SIMD3(repeating: powf(1 - y, 3.2)))
                    let clear = max(0, min(1, (y - 0.02) / 0.16))
                    for column in 0..<width {
                        var c = base
                        if y > 0 {
                            let turn = Float(mapping.sign) * ((Float(column) + 0.5) / Float(width) - Float(mapping.u0)) * 2 * Float.pi
                            let x = sinf(turn) * flat, z = -cosf(turn) * flat
                            let near = max(0, x * sun.x + y * sun.y + z * sun.z)
                            if near > 0.3 {
                                let seven = powf(near, 7)
                                c += glow * (seven * 0.16 + powf(near, 60) * 0.3 + powf(near, 1800))
                            }
                            if clear > 0 {
                                let k = 1.15 / (y + 0.12)
                                let n = max(0, min(1, (cloud(x * k + 40, z * k + 40, grid) - 0.47) / 0.35)), soft = n * n * (3 - 2 * n)
                                c = simd_mix(c, puff, SIMD3(repeating: soft * 0.74 * clear))
                                if stars > 0.3 {
                                    let i = Int((x / (y + 0.3) * 170).rounded(.down)) & 255, j = Int((z / (y + 0.3) * 170).rounded(.down)) & 255
                                    if grid[j << 8 | i] > 0.996 { c += SIMD3(repeating: stars * 0.4 * (1 - soft)) }
                                }
                            }
                        }
                        let at = (row * width + column) * 4
                        out[at] = code[Int(max(0, min(1, c.x)) * 1023)]
                        out[at + 1] = code[Int(max(0, min(1, c.y)) * 1023)]
                        out[at + 2] = code[Int(max(0, min(1, c.z)) * 1023)]
                    }
                }
            }
        }
        return SurfaceRelief.picture(pixels, width, height)
    }

    /// Свет со всех сторон и отражения в металле: небо, полоса деревьев, трава.
    static func around(_ light: TwinDaylight) -> UIImage? {
        let width = 128, height = 64
        let top = TwinDaylight.scene(light.top), edge = TwinDaylight.scene(light.edge)
        let lit = 0.12 + 0.88 * max(light.day, 0.7 * light.low * (1 - light.night)) * (1 - 0.2 * light.low)
        let grass = SIMD3<Float>(0.20, 0.22, 0.11) * lit, wood = SIMD3<Float>(0.05, 0.075, 0.035) * lit
        var view = [SIMD3<Float>](repeating: grass, count: width * height)
        for row in 0..<height {
            let tilt = (0.5 - (Float(row) + 0.5) / Float(height)) * Float.pi, y = sinf(tilt)
            for column in 0..<width {
                let turn = (Float(column) + 0.5) / Float(width) * 2 * Float.pi
                let crowns = 0.16 + 0.05 * sinf(turn * 7) + 0.04 * sinf(turn * 17 + 1.3)
                if y > crowns {
                    view[row * width + column] = simd_mix(top, edge, SIMD3(repeating: powf(1 - y, 3.2)))
                } else if y > -0.03 {
                    view[row * width + column] = wood
                }
            }
        }
        return StudioAround.image(view, width: width, height: height, scale: 1)
    }
}

// MARK: - Картинки

/// Картинки живой студии для SceneKit. Читаются один раз, вне главного потока.
enum TwinArt {
    static func image(_ name: String) -> UIImage? {
        if let ready = kept.object(forKey: name as NSString) { return ready }
        guard let url = Bundle.main.url(forResource: name, withExtension: "webp", subdirectory: "LiveStudio/t"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        let ready = image.preparingForDisplay() ?? image
        kept.setObject(ready, forKey: name as NSString)
        return ready
    }

    private static let kept: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 24
        return cache
    }()

    /// Дерево — одной картинкой: слева кора, справа ветка. `mask` — где листья есть.
    static let pine = tree(twig: "pine", bark: image("bark"))
    static let birch = tree(twig: "birch", bark: birchBark)
    static let tuft = tree(twig: "tuft", bark: nil)

    private static func tree(twig name: String, bark: UIImage?) -> (color: UIImage, mask: UIImage)? {
        guard let twig = image(name)?.cgImage else { return nil }
        let w = 1024, h = 512, half = CGRect(x: 512, y: 0, width: 512, height: 512)
        guard var leaves = pixels(w, h, { $0.draw(twig, in: half) }) else { return nil }
        // Цвет веток — без тёмной каймы: прозрачное вокруг получает средний цвет листвы.
        var sum = SIMD3<Float>(repeating: 0), count: Float = 0
        for i in stride(from: 0, to: leaves.count, by: 4) where leaves[i + 3] > 200 {
            sum += SIMD3(Float(leaves[i]), Float(leaves[i + 1]), Float(leaves[i + 2]))
            count += 1
        }
        let mean = sum / max(1, count)
        var mask = [UInt8](repeating: 255, count: w * h * 4)
        for i in stride(from: 0, to: leaves.count, by: 4) {
            let alpha = Float(leaves[i + 3]), cover = min(1, alpha / 60)
            for k in 0..<3 {
                let own = alpha > 0 ? min(255, Float(leaves[i + k]) * 255 / alpha) : 0
                leaves[i + k] = UInt8(mean[k] + (own - mean[k]) * cover)
                mask[i + k] = i / 4 % w < 512 ? 255 : UInt8(alpha)
            }
            leaves[i + 3] = 255
        }
        guard let plain = SurfaceRelief.picture(leaves, w, h)?.cgImage, let cut = SurfaceRelief.picture(mask, w, h),
              let full = pixels(w, h, { context in
                  context.draw(plain, in: CGRect(x: 0, y: 0, width: w, height: h))
                  if let bark = bark?.cgImage { context.draw(bark, in: CGRect(x: 0, y: 0, width: 508, height: 512)) }
              }), let color = SurfaceRelief.picture(full, w, h) else { return nil }
        return (color, cut)
    }

    private static func pixels(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = data.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            draw(context)
            return true
        }
        return drawn ? data : nil
    }

    private static let birchBark: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 508, height: 512), format: format).image { context in
            UIColor(red: 0.91, green: 0.90, blue: 0.87, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 508, height: 512))
            var dice = TwinDice(5)
            for _ in 0..<70 {
                UIColor(white: 0.11, alpha: CGFloat(0.4 + dice.next() * 0.5)).setFill()
                context.fill(CGRect(x: Double(dice.next()) * 508, y: Double(dice.next()) * 512, width: 16 + Double(dice.next()) * 70, height: 2 + Double(dice.next()) * 7))
            }
        }
    }()

    /// Фотография штукатурки или кирпича в цвет дома: рисунок и швы — со снимка, цвет — выбранный.
    static func toned(_ name: String, _ color: UIColor) -> UIImage? {
        guard let source = image(name)?.cgImage else { return nil }
        let w = source.width, h = source.height
        guard var data = pixels(w, h, { $0.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h)) }) else { return nil }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: nil)
        let tint = SIMD3(Float(r), Float(g), Float(b)) * 255
        var mean: Float = 0
        for i in stride(from: 0, to: data.count, by: 4) { mean += Float(data[i]) * 0.3 + Float(data[i + 1]) * 0.6 + Float(data[i + 2]) * 0.1 }
        mean /= Float(w * h)
        for i in stride(from: 0, to: data.count, by: 4) {
            let own = SIMD3(Float(data[i]), Float(data[i + 1]), Float(data[i + 2]))
            let light = (own.x * 0.3 + own.y * 0.6 + own.z * 0.1) / mean
            // Шов кирпичной кладки серый — серым и остаётся.
            let clay = name == "brick" ? max(0, min(1, ((own.max() - own.min()) / max(1, own.max()) - 0.12) / 0.16)) : 1
            let made = simd_mix(own, tint * (1 + (light - 1) * 0.9), SIMD3(repeating: clay))
            for k in 0..<3 { data[i + k] = UInt8(max(0, min(255, made[k]))) }
        }
        return SurfaceRelief.picture(data, w, h)
    }
}

/// Те же числа при каждом открытии: деревья стоят на своих местах.
struct TwinDice {
    private var seed: Int
    init(_ seed: Int) { self.seed = seed }
    mutating func next() -> Float {
        seed = seed * 16_807 % 2_147_483_647
        return Float(Double(seed) / 2_147_483_647)
    }
}

// MARK: - Деревья

/// Сетка дерева: ствол с ветками или карточки листвы. Форма — как у деревьев живой студии.
struct TwigMesh {
    private var points: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], places: [SIMD2<Float>] = [], shades: [SIMD3<Float>] = []
    private var faces: [UInt32] = []

    /// Сосна: облака хвои на концах веток, между ними просветы.
    static func pine(height h: Float, seed: Int) -> TwigMesh {
        var tree = TwigMesh(), dice = TwinDice(seed)
        let bend = (dice.next() - 0.5) * 0.7, girth = 0.19 * h / 14
        func lean(_ y: Float) -> Float { sinf(y / h * 2.4) * bend }
        tree.tube((0...9).map { step in
            let y = h * Float(step) / 9 * 0.95
            return (SIMD3(lean(y), y - (step == 0 ? 0.2 : 0), 0), girth * (1 - 0.86 * Float(step) / 9) * (step == 0 ? 1.3 : 1))
        }, sides: 9)
        let clouds = 25
        for i in 0..<clouds {
            let u = Float(i) / Float(clouds - 1), y = h * (0.5 + 0.5 * powf(u, 0.85)), a = Float(i) * 2.39996 + dice.next() * 0.9
            let wide = sinf(Float.pi * min(1, 0.2 + (1 - u) * 0.72))
            let reach = (i == clouds - 1 ? 0.05 : (0.9 + 2.1 * wide) * (0.62 + dice.next() * 0.5)) * h / 15
            let at = SIMD3(lean(y) + cosf(a) * reach, y + reach * 0.16 + (dice.next() - 0.5) * 0.3, sinf(a) * reach)
            let size = (1.15 + 1.05 * wide * (0.6 + dice.next() * 0.6)) * h / 15
            tree.tube([(SIMD3(lean(y - 0.6), y - 0.45 - reach * 0.18, 0), 0.05 * h / 14 * (1.2 - u * 0.7)), (at - SIMD3(0, 0.12, 0), 0.018)], sides: 5)
            let middle = SIMD3(at.x * 0.82, at.y - size * 0.45, at.z * 0.82)
            for k in 0..<5 {
                let w = size * (1.25 + dice.next() * 0.5)
                let tilt = k < 2 ? -Float.pi / 2 + (dice.next() - 0.5) * 0.55 : (dice.next() - 0.5) * 0.5
                let turn = Float(k) * 1.26 + dice.next()
                let shift = SIMD3((dice.next() - 0.5) * size * 0.55, (dice.next() - 0.35) * size * 0.34, (dice.next() - 0.5) * size * 0.55)
                tree.card(w, w * (k < 2 ? 0.95 : 0.8), tilt: tilt, roll: 0, turn: turn, at: at + shift, middle: middle, reach: size * 0.95,
                           light: 0.66 + 0.42 * u, spread: 0.5, dice: &dice)
            }
        }
        return tree
    }

    /// Берёза: пониклые пряди, рваный край.
    static func birch(height h: Float, seed: Int) -> TwigMesh {
        var tree = TwigMesh(), dice = TwinDice(seed)
        for stem in 0..<3 {
            let a = Float(stem) * 2.1 + dice.next(), long = h * (stem == 0 ? 0.9 : 0.62), lift = stem == 0 ? 0 : h * 0.24
            tree.tube((0...6).map { step in
                let y = long * Float(step) / 6, t = y / h, off = stem == 0 ? sinf(t * 3) * 0.12 : t * t * 1.9
                return (SIMD3(cosf(a) * off, y + lift - (step == 0 && stem == 0 ? 0.2 : 0), sinf(a) * off), (stem == 0 ? 0.1 : 0.045) * (1 - 0.8 * Float(step) / 6))
            }, sides: 7)
        }
        for i in 0..<38 {
            let u = (Float(i) + 0.5) / 38, a = Float(i) * 2.39996 + dice.next() * 0.8, wide = sinf(Float.pi * (0.14 + 0.82 * powf(1 - u, 0.85)))
            let reach = h * 0.25 * wide * (0.45 + 0.65 * dice.next()), y = h * (0.34 + 0.62 * u)
            let size = h * (0.068 + 0.056 * wide) * (0.7 + dice.next() * 0.6)
            let at = SIMD3(cosf(a) * reach, y, sinf(a) * reach)
            tree.tube([(SIMD3(0, y - reach * 0.55, 0), 0.022), (at, 0.006)], sides: 4)
            let middle = SIMD3(at.x * 0.25, h * 0.27 + y * 0.45, at.z * 0.25)
            for k in 0..<6 {
                let w = size * (0.85 + dice.next() * 0.5), tall = w * (1.3 + dice.next() * 0.5)
                let tilt = (dice.next() - 0.5) * 0.9, roll = (dice.next() - 0.5) * 0.9, turn = Float(k) * 1.05 + dice.next()
                let shift = SIMD3((dice.next() - 0.5) * size * 1.25, -size * (0.1 + dice.next() * 0.95), (dice.next() - 0.5) * size * 1.25)
                tree.card(w, tall, tilt: tilt, roll: roll, turn: turn, at: at + shift, middle: middle, reach: h * 0.27,
                           light: 0.72 + 0.34 * u * (0.5 + 0.8 * dice.next()), spread: 0.75, dice: &dice)
            }
        }
        return tree
    }

    static func bush(width w: Float, height h: Float, seed: Int) -> TwigMesh {
        var tree = TwigMesh(), dice = TwinDice(seed)
        let middle = SIMD3<Float>(0, h * 0.35, 0)
        for _ in 0..<36 {
            let a = dice.next() * 6.28, u = dice.next(), r = w * 0.44 * dice.next().squareRoot() * (0.8 + 0.25 * sinf(a * 3))
            let size = h * 0.44 * (0.7 + dice.next() * 0.7), tilt = (dice.next() - 0.5) * 0.9, turn = dice.next() * 6.28
            tree.card(size, size, tilt: tilt, roll: 0, turn: turn, at: SIMD3(cosf(a) * r, h * (0.25 + 0.55 * u * (1 - r / w * 0.8)), sinf(a) * r),
                       middle: middle, reach: w * 0.5, light: 0.6 + 0.5 * u, spread: 0.45, dice: &dice)
        }
        return tree
    }

    /// Кочка: пять пучков травы веером.
    mutating func tuft(at p: SIMD3<Float>, size: Float, turn: Float, light: Float) {
        for k in 0..<5 {
            let a = turn + Float(k) * 1.257, out = SIMD3(cosf(a), 0, sinf(a)), side = SIMD3(-out.z, 0, out.x) * (size * 0.36)
            let foot = p + out * (size * 0.04), tip = p + out * (size * 0.5) + SIMD3(0, size * 0.5, 0), base = UInt32(points.count)
            for (corner, place) in [(tip - side * 1.3, SIMD2<Float>(0.505, 0.01)), (tip + side * 1.3, SIMD2<Float>(0.995, 0.01)),
                                    (foot - side, SIMD2<Float>(0.505, 0.99)), (foot + side, SIMD2<Float>(0.995, 0.99))] {
                points.append(corner)
                normals.append(simd_normalize(SIMD3(out.x * 0.3, 1, out.z * 0.3)))
                places.append(place)
                shades.append(SIMD3(repeating: light))
            }
            face(base)
        }
    }

    /// Карточка с веткой: видна с обеих сторон, свет на ней — как на круглом облаке листвы вокруг `middle`.
    private mutating func card(_ w: Float, _ h: Float, tilt: Float, roll: Float, turn: Float, at: SIMD3<Float>, middle: SIMD3<Float>, reach: Float,
                               light: Float, spread: Float, dice: inout TwinDice) {
        let spin = simd_quatf(angle: turn, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: roll, axis: SIMD3(0, 0, 1)) * simd_quatf(angle: tilt, axis: SIMD3(1, 0, 0))
        let jitter = SIMD3(dice.next() - 0.5, dice.next() - 0.5, dice.next() - 0.5) * spread
        let base = UInt32(points.count)
        for (x, y) in [(Float(-0.5), Float(0.5)), (0.5, 0.5), (-0.5, -0.5), (0.5, -0.5)] {
            let p = spin.act(SIMD3(x * w, y * h, 0)) + at, away = p - middle, long = max(0.001, simd_length(away)), out = away / long
            points.append(p)
            normals.append(simd_normalize(SIMD3(out.x, out.y * 0.8 + 0.35, out.z) + jitter))
            places.append(SIMD2(0.754 + x * 0.484, 0.5 - y * 0.97))
            let shade = light * (0.55 + 0.45 * min(1, long / reach))
            shades.append(SIMD3(shade, shade, shade * 0.95))
        }
        face(base)
    }

    private mutating func face(_ base: UInt32) {
        for k in [0, 2, 1, 1, 2, 3, 0, 1, 2, 1, 3, 2] as [UInt32] { faces.append(base + k) }
    }

    /// Ствол или ветка: кольца точек вдоль линии.
    private mutating func tube(_ line: [(at: SIMD3<Float>, radius: Float)], sides: Int) {
        let base = UInt32(points.count)
        for (i, ring) in line.enumerated() {
            let along = simd_normalize(line[min(i + 1, line.count - 1)].at - line[max(0, i - 1)].at)
            let right = simd_normalize(simd_cross(along, abs(along.z) > 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 0, 1))), front = simd_cross(right, along)
            for k in 0...sides {
                let a = Float(k % sides) / Float(sides) * 2 * Float.pi, n = right * cosf(a) + front * sinf(a), part = Float(k) / Float(sides)
                points.append(ring.at + n * ring.radius)
                normals.append(n)
                // Кора обходит ствол туда и обратно — без шва.
                places.append(SIMD2((part < 0.5 ? part : 1 - part) * 0.96 + 0.006, ring.at.y / 1.4))
                shades.append(SIMD3(repeating: 1))
            }
        }
        let row = UInt32(sides + 1)
        for i in 0..<UInt32(line.count - 1) {
            for k in 0..<UInt32(sides) {
                let a = base + i * row + k, b = a + 1, c = a + row, d = c + 1
                faces += [a, c, b, b, c, d]
            }
        }
    }

    func geometry(_ material: SCNMaterial) -> SCNGeometry {
        func source<T>(_ list: [T], _ semantic: SCNGeometrySource.Semantic, _ parts: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: list.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: semantic, vectorCount: list.count, usesFloatComponents: true,
                              componentsPerVector: parts, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: MemoryLayout<T>.stride)
        }
        let geometry = SCNGeometry(sources: [source(points, .vertex, 3), source(normals, .normal, 3), source(places, .texcoord, 2), source(shades, .color, 3)],
                                   elements: [SCNGeometryElement(indices: faces, primitiveType: .triangles)])
        geometry.materials = [material]
        return geometry
    }
}

// MARK: - Стекло

/// Окно снаружи: тёмное, а в нём — небо и верхушки деревьев. Вечером за стеклом горит свет.
enum TwinGlass {
    static func material() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: 0.12, green: 0.14, blue: 0.16, alpha: 1)
        m.roughness.contents = NSNumber(value: 0.08)
        m.metalness.contents = NSNumber(value: 0)
        m.shaderModifiers = [.fragment: """
        #pragma arguments
        float3 paneTop;
        float3 paneEdge;
        float3 paneWood;
        float3 paneLamp;
        #pragma body
        float3 paneAt = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float3 paneLook = normalize(paneAt - scn_frame.inverseViewTransform[3].xyz);
        float3 paneFace = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        paneFace = normalize(paneFace + 0.012 * float3(sin(paneAt.y * 2.1 + paneAt.x), sin(paneAt.x * 1.7 + paneAt.z * 1.3), sin(paneAt.y * 1.9 - paneAt.z)));
        float3 paneWay = reflect(paneLook, paneFace);
        float paneUp = abs(paneWay.y);
        float paneTurn = atan2(paneWay.z, paneWay.x);
        float paneCrown = 0.2 + 0.05 * sin(paneTurn * 7.0 + 0.6) + 0.06 * abs(sin(paneTurn * 29.0)) + 0.045 * abs(sin(paneTurn * 61.0 + 1.0))
            + 0.03 * abs(sin(paneTurn * 143.0 + 2.0)) + 0.015 * abs(sin(paneTurn * 311.0));
        float paneLeaf = 0.5 + 0.5 * sin(paneTurn * 97.0 + paneUp * 43.0) * sin(paneTurn * 41.0 - paneUp * 71.0);
        float3 paneSky = mix(paneTop, paneEdge, 0.45 + 0.55 * pow(1.0 - paneUp, 2.0));
        paneSky *= 0.88 + 0.12 * sin(paneTurn * 5.0 + paneUp * 14.0) * sin(paneTurn * 11.0 - paneUp * 9.0);
        float3 paneSeen = mix(mix(paneWood * 0.8, paneWood * 2.0, paneLeaf) + paneEdge * 0.12, paneSky, smoothstep(-0.02, 0.03, paneUp - paneCrown));
        float paneThin = pow(1.0 - saturate(abs(dot(paneLook, paneFace))), 4.0);
        float paneRoom = 0.8 + 0.3 * sin(paneAt.x * 0.9 + paneAt.z * 1.1) * sin(paneAt.y * 1.6 + 0.6);
        _output.color.rgb += paneSeen * mix(0.26, 0.95, paneThin) + paneLamp * paneRoom;
        """]
        return m
    }

    static func light(_ m: SCNMaterial, _ light: TwinDaylight) {
        let lit = 0.12 + 0.88 * light.day * (1 - 0.35 * light.low), lamp = max(0, light.night - 0.25) / 0.75
        for (name, value) in [("paneTop", TwinDaylight.scene(light.top)), ("paneEdge", TwinDaylight.scene(light.edge)),
                              ("paneWood", SIMD3<Float>(0.045, 0.065, 0.032) * lit), ("paneLamp", SIMD3<Float>(0.62, 0.34, 0.13) * lamp)] {
            m.setValue(NSValue(scnVector3: SCNVector3(value.x, value.y, value.z)), forKey: name)
        }
    }
}

// MARK: - Участок

/// Всё вокруг снятого дома: трава, деревья, лес вдали, небо. Одно на сцену дома; собирается в фоне, пока дом уже на экране.
@MainActor final class TwinYard {
    /// Бит узлов участка: касание и щипок камеры их не замечают.
    nonisolated static let bit = 1 << 5
    let root = SCNNode()
    let glade = TwinGlade()
    /// Лужайка до горизонта и её материал — он же на снятом рельефе. Картинка лежит в метрах.
    let lawn: SCNGeometry
    let grass = TwinYard.lawnPaint()
    private var living: [SCNMaterial] = []
    private var forest: [SCNMaterial] = []

    /// Готовое из фона.
    struct Kit: @unchecked Sendable {
        let trees: [SCNGeometry]
        let tufts: SCNGeometry?
        let leaves: [SCNMaterial]
        let grass: UIImage?, bumps: UIImage?, forest: UIImage?
        let places: [(kind: Int, at: SIMD2<Float>, scale: Float, turn: Float)]
    }

    init() {
        let far: Float = 700, corners = [SIMD2(-far, -far), SIMD2(-far, far), SIMD2(far, far), SIMD2(far, -far)]
        lawn = SCNGeometry(sources: [SCNGeometrySource(vertices: corners.map { SCNVector3($0.x, 0, $0.y) }),
                                     SCNGeometrySource(normals: corners.map { _ in SCNVector3(0, 1, 0) }),
                                     SCNGeometrySource(textureCoordinates: corners.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })],
                           elements: [SCNGeometryElement(indices: [0, 1, 2, 0, 2, 3] as [Int32], primitiveType: .triangles)])
        lawn.materials = [grass]
    }

    /// Прямоугольник двора в плане: внутри него ничего своего не ставим.
    struct Plot: Sendable { var x0: Double, z0: Double, x1: Double, z1: Double }

    nonisolated static func kit(plot: Plot) -> Kit {
        let leaves = [foliage(TwinArt.pine, tint: SIMD3(1.5, 1.6, 1.15), glow: 0.35), foliage(TwinArt.birch, tint: SIMD3(0.66, 0.62, 0.5), glow: 0.3),
                      foliage(TwinArt.tuft, tint: SIMD3(1.1, 0.88, 1.3), glow: 0.1)]
        let shapes = [TwigMesh.pine(height: 15, seed: 17), TwigMesh.pine(height: 17, seed: 23), TwigMesh.pine(height: 13.5, seed: 31),
                      TwigMesh.birch(height: 9, seed: 41), TwigMesh.birch(height: 7.6, seed: 47),
                      TwigMesh.bush(width: 2.2, height: 1.7, seed: 53), TwigMesh.bush(width: 1.5, height: 1.2, seed: 59)]
        let trees = shapes.enumerated().map { index, shape in shape.geometry(leaves[index < 3 ? 0 : 1]) }
        // Сосны стоят лесом, ближе к двору — берёзы и кусты.
        var dice = TwinDice(99), places: [(kind: Int, at: SIMD2<Float>, scale: Float, turn: Float)] = []
        let x0 = Float(plot.x0), z0 = Float(plot.z0), x1 = Float(plot.x1), z1 = Float(plot.z1)
        func gap(_ p: SIMD2<Float>) -> Float {
            simd_length(SIMD2(max(x0 - p.x, 0, p.x - x1), max(z0 - p.y, 0, p.y - z1)))
        }
        func plant(_ kinds: Range<Int>, count: Int, from near: Float, to far: Float, apart: Float) {
            var left = count, tries = 0
            while left > 0, tries < 3000 {
                tries += 1
                let p = SIMD2(x0 - far + dice.next() * (x1 - x0 + far * 2), z0 - far + dice.next() * (z1 - z0 + far * 2)), away = gap(p)
                let kind = kinds.lowerBound + min(kinds.count - 1, Int(dice.next() * Float(kinds.count)))
                guard away > near, away < far, !places.contains(where: { simd_distance($0.at, p) < apart }) else { continue }
                places.append((kind, p, 0.86 + dice.next() * 0.32, dice.next() * 6.28))
                left -= 1
            }
        }
        plant(3..<5, count: 7, from: 1.5, to: 9, apart: 6)
        plant(0..<3, count: 52, from: 2.5, to: 46, apart: 3.8)
        plant(5..<7, count: 22, from: 0.8, to: 14, apart: 1.8)
        var tufts = TwigMesh()
        for _ in 0..<420 {
            let p = SIMD2(x0 - 24 + dice.next() * (x1 - x0 + 48), z0 - 24 + dice.next() * (z1 - z0 + 48))
            guard gap(p) > 0.8 else { continue }
            tufts.tuft(at: SIMD3(p.x, -0.02, p.y), size: 0.3 + dice.next() * 0.35, turn: dice.next() * 6.28, light: 0.6 + dice.next() * 0.35)
        }
        return Kit(trees: trees, tufts: tufts.geometry(leaves[2]), leaves: leaves, grass: TwinArt.image("grass"), bumps: TwinArt.image("grass_n"),
                   forest: TwinArt.image("forest"), places: places)
    }

    /// Поставить готовое на участок с уровнем земли `ground`.
    func build(_ kit: Kit, plot: Plot, ground: Float) {
        Self.lay(kit.grass, kit.bumps, on: grass)
        living = kit.leaves
        let middle = SIMD2(Float(plot.x0 + plot.x1) / 2, Float(plot.z0 + plot.z1) / 2)
        var standing: [(SCNNode, SIMD2<Float>, Float)] = []
        for place in kit.places {
            let tree = SCNNode(geometry: kit.trees[place.kind])
            tree.position = SCNVector3(place.at.x, ground, place.at.y)
            tree.eulerAngles.y = place.turn
            tree.scale = SCNVector3(place.scale, place.scale, place.scale)
            tree.name = "tree"
            root.addChildNode(tree)
            standing.append((tree, place.at, place.kind < 3 ? 2.6 : place.kind < 5 ? 2.2 : 0.8))
        }
        glade.plant(standing, middle: middle)
        if let tufts = kit.tufts {
            let node = SCNNode(geometry: tufts)
            node.position.y = ground
            node.castsShadow = false
            node.name = "tree-tufts"
            root.addChildNode(node)
        }
        let far = Float(max(plot.x1 - plot.x0, plot.z1 - plot.z0)) / 2
        for (radius, height, turns) in [(far + 62, Float(21), Float(4)), (far + 84, Float(27), Float(5))] {
            let ring = SCNNode(geometry: Self.ring(radius: radius, height: height, turns: turns, shift: turns * 0.13, picture: kit.forest))
            ring.position = SCNVector3(middle.x, ground - 1.2, middle.y)
            ring.castsShadow = false
            ring.renderingOrder = turns > 4 ? 40 : 41
            ring.name = "tree-forest"
            root.addChildNode(ring)
            if let paint = ring.geometry?.firstMaterial { forest.append(paint) }
        }
        root.enumerateHierarchy { node, _ in node.categoryBitMask = Self.bit }
    }

    /// Свет часа — на листву, траву и лес вдали.
    func light(_ light: TwinDaylight) {
        let way = light.toLight, back = light.lightColor * Float(light.lightPower / 1000) * (light.moonlit ? 0.2 : 1)
        for material in living {
            material.setValue(NSValue(scnVector3: SCNVector3(way.x, way.y, way.z)), forKey: "sunWay")
            material.setValue(NSValue(scnVector3: SCNVector3(back.x, back.y, back.z)), forKey: "sunGlow")
        }
        let tone = TwinDaylight.rgb(0x18202B) + (TwinDaylight.rgb(0xE6EAD2) - TwinDaylight.rgb(0x18202B)) * light.day
        let warm = tone + (TwinDaylight.rgb(0xE0A878) - tone) * (light.low * (1 - light.night) * 0.35)
        for paint in forest { paint.multiply.contents = UIColor(red: CGFloat(warm.x), green: CGFloat(warm.y), blue: CGFloat(warm.z), alpha: 1) }
    }

    // MARK: Материалы

    /// Трава вблизи и до горизонта: две раскладки одной фотографии, пятна в три размера — повтор не виден. У дома — полосы покоса,
    /// за двором газон переходит в лесную землю.
    private static func lawnPaint() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: 0.29, green: 0.46, blue: 0.18, alpha: 1)
        m.multiply.contents = UIColor(red: 0.29, green: 0.46, blue: 0.18, alpha: 1)
        m.roughness.contents = NSNumber(value: 0.95)
        m.metalness.contents = NSNumber(value: 0)
        m.shaderModifiers = [.surface: """
        #pragma arguments
        float4 plot;
        #pragma body
        float2 lawnAt = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xz;
        float3 lawn = mix(_surface.diffuse.rgb, _surface.multiply.rgb, 0.45);
        _surface.multiply = float4(1.0);
        float lawnSpot[3];
        for (int k = 0; k < 3; k++) {
            float2 at = lawnAt * (k == 0 ? 0.11 : k == 1 ? 0.42 : 1.7) + float(k) * 7.0;
            float2 cell = floor(at);
            float2 part = fract(at);
            part = part * part * (3.0 - 2.0 * part);
            float a = dot(cell, float2(127.1, 311.7));
            float4 h = fract(sin(float4(a, a + 127.1, a + 311.7, a + 438.8)) * 43758.5453);
            lawnSpot[k] = mix(mix(h.x, h.y, part.x), mix(h.z, h.w, part.x), part.y);
        }
        float2 lawnOut = max(plot.xy - lawnAt, lawnAt - plot.zw);
        float wild = smoothstep(0.0, 5.0, max(lawnOut.x, lawnOut.y));
        float stripe = smoothstep(0.42, 0.58, abs(fract(lawnAt.x / 2.6) - 0.5) * 2.0);
        lawn *= mix(mix(0.92, 1.08, stripe), 1.0, wild);
        lawn *= mix(float3(0.84, 0.88, 0.74), float3(1.1, 1.08, 0.92), lawnSpot[0]) * mix(0.86, 1.1, lawnSpot[1]) * mix(0.92, 1.06, lawnSpot[2]);
        lawn *= mix(float3(1.6, 1.15, 1.0), float3(1.3, 0.92, 0.8), wild);
        float3 lawnWood = mix(float3(0.1, 0.09, 0.045), float3(0.13, 0.16, 0.06), lawnSpot[1]) * (0.75 + 0.5 * lawnSpot[2]);
        _surface.diffuse.rgb = mix(lawn, lawnWood, 0.6 * smoothstep(6.0, 30.0, max(lawnOut.x, lawnOut.y)));
        """]
        return m
    }

    /// Фотографии травы на свою раскладку: 1,9 м и повёрнутая 5,3 м.
    private static func lay(_ grass: UIImage?, _ bumps: UIImage?, on m: SCNMaterial) {
        guard let grass else { return }
        m.diffuse.contents = grass
        m.multiply.contents = grass
        m.normal.contents = bumps
        m.normal.intensity = 0.8
        let near = SCNMatrix4MakeScale(1 / 1.9, 1 / 1.9, 1)
        m.diffuse.contentsTransform = near
        m.normal.contentsTransform = near
        m.multiply.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeScale(1 / 5.3, 1 / 5.3, 1), SCNMatrix4MakeRotation(0.64, 0, 0, 1))
        for property in [m.diffuse, m.multiply, m.normal] {
            property.wrapS = .repeat
            property.wrapT = .repeat
            property.mipFilter = .linear
            property.maxAnisotropy = 8
        }
    }

    func setPlot(_ plot: Plot) {
        grass.setValue(NSValue(scnVector4: SCNVector4(Float(plot.x0), Float(plot.z0), Float(plot.x1), Float(plot.z1))), forKey: "plot")
    }

    /// Листва: вырез по картинке, свет солнца сквозь листья. Матовость материала занята вырезом: так он остаётся непрозрачным,
    /// и деревья не надо раскладывать по дальности.
    nonisolated private static func foliage(_ art: (color: UIImage, mask: UIImage)?, tint: SIMD3<Float>, glow: Float) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = art?.color ?? UIColor(red: 0.2, green: 0.3, blue: 0.14, alpha: 1)
        m.roughness.contents = art?.mask ?? UIColor.white
        m.metalness.contents = NSNumber(value: 0)
        for property in [m.diffuse, m.roughness] {
            property.wrapS = .clamp
            property.wrapT = .repeat
            property.mipFilter = .linear
            property.maxAnisotropy = 4
        }
        m.shaderModifiers = [.surface: """
        float leafCut = mix(0.42, 0.2, saturate(length(_surface.position) / 90.0));
        float leafSide = abs(dot(normalize(cross(dfdx(_surface.position), dfdy(_surface.position))), normalize(_surface.position)));
        if (_surface.diffuseTexcoord.x > 0.5) { leafCut = mix(0.9, leafCut, smoothstep(0.04, 0.26, leafSide)); }
        if (_surface.roughness < leafCut) { discard_fragment(); }
        _surface.roughness = 0.95;
        if (_surface.diffuseTexcoord.x > 0.5) { _surface.diffuse.rgb *= float3(\(tint.x), \(tint.y), \(tint.z)); }
        """, .fragment: """
        #pragma arguments
        float3 sunWay;
        float3 sunGlow;
        #pragma body
        float3 leafLook = normalize((scn_frame.inverseViewTransform * float4(_surface.position, 0.0)).xyz);
        float leafBack = pow(saturate(dot(leafLook, sunWay)), 3.0);
        _output.color.rgb += _surface.diffuse.rgb * float3(1.05, 1.1, 0.45) * sunGlow * leafBack * \(glow);
        """]
        return m
    }

    /// Лес вдали: снимок опушки по кругу, виден изнутри.
    private static func ring(radius: Float, height: Float, turns: Float, shift: Float, picture: UIImage?) -> SCNGeometry {
        let steps = 64
        var points: [SCNVector3] = [], places: [CGPoint] = [], faces: [Int32] = []
        for k in 0...steps {
            let part = Float(k) / Float(steps), a = part * 2 * Float.pi
            for up in [Float(0), 1] {
                points.append(SCNVector3(cosf(a) * radius, height * up, sinf(a) * radius))
                places.append(CGPoint(x: CGFloat(part * turns + shift), y: CGFloat(1 - up)))
            }
            if k < steps {
                let b = Int32(k * 2)
                faces += [b, b + 2, b + 1, b + 1, b + 2, b + 3]
            }
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: points), SCNGeometrySource(textureCoordinates: places)],
                                   elements: [SCNGeometryElement(indices: faces, primitiveType: .triangles)])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = picture ?? UIColor.clear
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .clamp
        m.diffuse.mipFilter = .linear
        m.writesToDepthBuffer = false
        geometry.materials = [m]
        return geometry
    }
}

/// Дерево между камерой и домом уходит с дороги, остальные стоят по краям кадра. Считает поток рендера.
final class TwinGlade: @unchecked Sendable {
    private let lock = NSLock()
    private var trees: [(node: SCNNode, at: SIMD2<Float>, wide: Float, away: Bool)] = []
    private var middle = SIMD2<Float>(0, 0)
    /// Предметы человека: дерево на них не стоит.
    private var busy: [(at: SIMD2<Float>, reach: Float)] = []

    func plant(_ list: [(SCNNode, SIMD2<Float>, Float)], middle: SIMD2<Float>) {
        lock.withLock {
            trees = list.map { ($0.0, $0.1, $0.2, false) }
            self.middle = middle
        }
    }

    func keepClear(_ busy: [(at: SIMD2<Float>, reach: Float)]) { lock.withLock { self.busy = busy } }

    func part(from eye: SIMD3<Float>, animated: Bool = true) {
        lock.withLock {
            let way = SIMD2(eye.x, eye.z) - middle, long = max(0.1, simd_length(way)), to = way / long, half = min(9, 2.5 + long * 0.16)
            var changed: [(SCNNode, CGFloat)] = []
            for i in trees.indices {
                let p = trees[i].at - middle, along = simd_dot(p, to), aside = abs(p.x * to.y - p.y * to.x)
                let blocks = along > 5 && along < long + 5 && aside < half * (0.35 + 0.65 * along / long) + trees[i].wide
                let away = blocks || busy.contains { simd_distance($0.at, trees[i].at) < $0.reach + trees[i].wide }
                if away != trees[i].away {
                    trees[i].away = away
                    changed.append((trees[i].node, away ? 0 : 1))
                }
            }
            guard !changed.isEmpty else { return }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = animated ? 0.3 : 0
            for (node, opacity) in changed { node.opacity = opacity }
            SCNTransaction.commit()
        }
    }
}
