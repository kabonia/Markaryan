import SwiftUI
import SceneKit
import CoreImage

#if DEBUG
/// frames:passes — проходы эскиза и проверка геометрии без ИИ. Гостиная «Дома в соснах»: кадр 3D, рисунок линий,
/// классы (ложные цвета) и маска вида за окном; затем проверка кадра против самого себя и против намеренно испорченных
/// копий: сдвиг, бочка, размытие с шумом (должно пройти), блик, выдуманный тёмный прямоугольник на стене.
struct CIRenderPassesCheck: View {
    @State private var text = "Проходы эскиза: считаем…"

    init() {}

    var body: some View {
        ScrollView { Text(text).font(.footnote.monospaced()).padding() }.task { await run() }
    }

    @MainActor private func run() async {
        var report: [String] = []
        defer {
            text = report.joined(separator: "\n")
            CICheck.finish("passes", report: text)
        }
        guard let device = MTLCreateSystemDefaultDevice() else { report.append("нет Metal"); return }
        let villa = DemoContent.villa()
        guard let room = villa.rooms.first(where: { $0.name == "Гостиная" }) ?? villa.rooms.first(where: { !$0.proposals.isEmpty }) else {
            report.append("нет комнаты «Гостиная»"); return
        }
        let scene = Room3DBuilder.scene(plan: room, proposal: room.proposals.first, mode: .interior)
        guard let camera = scene.rootNode.childNode(withName: "camera", recursively: true) else { report.append("нет камеры"); return }
        let rig = SketchRig(scene: scene, device: device)
        let started = Date()
        // Как в задачах рендера: на главном потоке только снимки SceneKit, пиксели проходов — вне его.
        guard let passes = await rig.captureAsync(pointOfView: camera, size: CGSize(width: 1536, height: 1152)) else { report.append("проходы не сняты"); return }
        report.append(String(format: "комната: %@, проходы за %.2f с, экспозиция %.2f EV, угол %.1f°", room.name, Date().timeIntervalSince(started), passes.exposure, passes.fov))
        CICheck.save(passes.beauty, "passes-beauty")
        if let lines = passes.lines { CICheck.save(lines, "passes-lines") } else { report.append("нет рисунка линий") }
        if let outside = passes.outsideMask { CICheck.save(outside, "passes-outside") }
        let reference = passes.reference
        let density = Double(reference.values.filter { $0 > 0.5 }.count) / Double(max(1, reference.values.count))
        report.append(String(format: "сетка проверки %lld×%lld, рёбра геометрии %.1f%%, мир снаружи %.1f%%", reference.width, reference.height, density * 100, passes.outsideShare * 100))
        if let classes = passes.classes {
            CICheck.save(Self.falseColour(classes, width: reference.width, height: reference.height), "passes-classes")
            var counts = [Int](repeating: 0, count: 9)
            for code in classes { counts[Int(SketchClass.of(code).rawValue)] += 1 }
            let names = ["стена", "пол", "потолок", "стекло", "дверь", "мебель", "свет", "снаружи", "небо"]
            report.append("классы: " + zip(names, counts).map { String(format: "%@ %.1f%%", $0.0, Double($0.1) * 100 / Double(max(1, classes.count))) }.joined(separator: ", "))
        } else {
            report.append("нет карты классов")
        }
        if let depth = passes.depth {
            let finite = depth.values.filter { $0.isFinite }
            report.append(String(format: "глубина %lld×%lld: %.2f…%.2f м", depth.width, depth.height, finite.min() ?? 0, finite.max() ?? 0))
            CICheck.save(Self.depthImage(depth), "passes-depth")
        }

        // Испорченные копии кадра.
        guard let pixels = RenderSketch.rgba(passes.beauty, width: 1536, height: 1152) else { report.append("нет пикселей кадра"); return }
        let W = 1536, H = 1152
        let factor = Double(W) / Double(reference.width)
        let wall = Self.wallSquare(passes.classes, width: reference.width, height: reference.height)
        var cases: [(name: String, expectPass: Bool, image: UIImage?)] = []
        cases.append((name: "сам с собой", expectPass: true, image: passes.beauty))
        cases.append((name: "сдвиг на 12 px проверки", expectPass: false, image: Self.image(Self.shifted(pixels, width: W, height: H, dx: Int((12 * factor).rounded())), width: W, height: H)))
        cases.append((name: "бочка k=0,08", expectPass: false, image: Self.image(Self.barrel(pixels, width: W, height: H, k: 0.08), width: W, height: H)))
        cases.append((name: "размытие + шум + 0,8", expectPass: true, image: Self.image(Self.blurNoiseGain(passes.beauty, width: W, height: H), width: W, height: H)))
        if let wall {
            let center = CGPoint(x: (Double(wall.x) + Double(wall.size) / 2) * factor, y: (Double(wall.y) + Double(wall.size) / 2) * factor)
            let radius = CGFloat((0.03 * Double(W * H) / Double.pi).squareRoot())
            cases.append((name: "блик 3%", expectPass: false, image: Self.glare(passes.beauty, center: center, radius: radius)))
            let side = Double(wall.size) * factor * 0.7
            let rect = CGRect(x: center.x - side / 2, y: center.y - side * 0.35, width: side, height: side * 0.7)
            cases.append((name: "тёмный прямоугольник на стене", expectPass: false, image: Self.painted(passes.beauty, rect: rect)))
        } else {
            report.append("на кадре нет ровной стены — блик и прямоугольник не проверены")
        }
        var allGood = true
        let sketchGray = passes.sketchGray, classes = passes.classes
        for (index, item) in cases.enumerated() {
            // Проверка — вне главного потока, как в конвейере.
            let image = item.image
            let measured = await Task.detached(priority: .userInitiated) { () -> RenderScore? in
                guard let image, let candidate = RenderSketch.gray(image, width: reference.width, height: reference.height) else { return nil }
                return RenderVerifier.score(reference: reference, sketch: sketchGray, candidate: candidate, classes: classes, checkOutside: true)
            }.value
            guard let image, let score = measured else {
                report.append("\(item.name): картинка не получилась — FAIL"); allGood = false; continue
            }
            let passed = RenderVerifier.passes(score, .strict)
            let ok = passed == item.expectPass
            allGood = allGood && ok
            report.append(String(format: "%@: recall %.3f, выдумано %.4f, блик %.4f, вид %@, сдвиг %.0f/%.0f, масштаб %.3f → %@ (ожидали %@) — %@",
                                 item.name, score.recall, score.invented, score.glare, score.outsideMatch.map { String(format: "%.2f", $0) } ?? "—",
                                 score.dx, score.dy, score.scale, passed ? "принят" : "отклонён", item.expectPass ? "принят" : "отклонён", ok ? "PASS" : "FAIL"))
            if !passed, let fix = RenderVerifier.fixText(score) { report.append("   подсказка: \(fix)") }
            CICheck.save(image, "passes-case-\(index)")
        }
        report.append(allGood ? "итог: PASS" : "итог: FAIL")
    }

    // MARK: Картинки отчёта

    private static func falseColour(_ classes: [UInt8], width: Int, height: Int) -> UIImage {
        let palette: [(UInt8, UInt8, UInt8)] = [(150, 150, 150), (150, 100, 50), (235, 235, 250), (60, 200, 230), (200, 60, 60),
                                                 (240, 170, 40), (255, 255, 0), (60, 170, 60), (110, 160, 255)]
        let scale = 4
        var bytes = [UInt8](repeating: 255, count: width * scale * height * scale * 4)
        for y in 0..<(height * scale) {
            for x in 0..<(width * scale) {
                let code = classes[(y / scale) * width + x / scale]
                var c = palette[Int(SketchClass.of(code).rawValue)]
                if SketchClass.isOutsideWorld(code) && SketchClass.of(code) != .outside && SketchClass.of(code) != .sky {
                    c = (UInt8((Int(c.0) + 255) / 2), UInt8((Int(c.1) + 255) / 2), UInt8((Int(c.2) + 255) / 2))
                }
                let i = (y * width * scale + x) * 4
                bytes[i] = c.0; bytes[i + 1] = c.1; bytes[i + 2] = c.2
            }
        }
        return image(bytes, width: width * scale, height: height * scale) ?? UIImage()
    }

    private static func depthImage(_ depth: GrayMap) -> UIImage {
        var bytes = [UInt8](repeating: 255, count: depth.width * depth.height * 4)
        for i in 0..<(depth.width * depth.height) {
            let d = depth.values[i]
            let v: UInt8 = d.isFinite ? UInt8(max(0, min(255, 255 - Double(d) / 12 * 255))) : 0
            bytes[i * 4] = v; bytes[i * 4 + 1] = v; bytes[i * 4 + 2] = d.isFinite ? v : 120
        }
        return image(bytes, width: depth.width, height: depth.height) ?? UIImage()
    }

    private static func image(_ rgba: [UInt8], width: Int, height: Int) -> UIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                               shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: Порча кадра

    private static func shifted(_ src: [UInt8], width: Int, height: Int, dx: Int) -> [UInt8] {
        var out = src
        for y in 0..<height {
            for x in 0..<width {
                let sx = min(width - 1, max(0, x - dx))
                let o = (y * width + x) * 4, s = (y * width + sx) * 4
                out[o] = src[s]; out[o + 1] = src[s + 1]; out[o + 2] = src[s + 2]
            }
        }
        return out
    }

    /// Бочка: пиксель на радиусе r берётся с радиуса r·(1 + k·r²) (r — в половинах высоты кадра).
    private static func barrel(_ src: [UInt8], width: Int, height: Int, k: Double) -> [UInt8] {
        var out = src
        let cx = Double(width - 1) / 2, cy = Double(height - 1) / 2, unit = Double(height) / 2
        for y in 0..<height {
            for x in 0..<width {
                let nx = (Double(x) - cx) / unit, ny = (Double(y) - cy) / unit
                let f = 1 + k * (nx * nx + ny * ny)
                let sx = Int((cx + nx * f * unit).rounded()), sy = Int((cy + ny * f * unit).rounded())
                let o = (y * width + x) * 4
                guard sx >= 0, sy >= 0, sx < width, sy < height else { out[o] = 0; out[o + 1] = 0; out[o + 2] = 0; continue }
                let s = (sy * width + sx) * 4
                out[o] = src[s]; out[o + 1] = src[s + 1]; out[o + 2] = src[s + 2]
            }
        }
        return out
    }

    /// Размытие (2 px), яркость ×0,8 и шум ±8 уровней — как фото с другой камеры: геометрия та же.
    private static func blurNoiseGain(_ image: UIImage, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        if let cg = image.cgImage {
            let input = CIImage(cgImage: cg)
            let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: 2).cropped(to: input.extent)
            let context = CIContext()
            if let out = context.createCGImage(blurred, from: input.extent), let rgba = RenderSketch.rgba(UIImage(cgImage: out), width: width, height: height) {
                pixels = rgba
            }
        }
        var state: UInt64 = 12345
        for i in 0..<(width * height) {
            for c in 0..<3 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let noise = Double(state >> 33) / Double(1 << 31) - 0.5
                let v = Double(pixels[i * 4 + c]) * 0.8 + noise * 16
                pixels[i * 4 + c] = UInt8(max(0, min(255, v.rounded())))
            }
        }
        return pixels
    }

    private static func glare(_ image: UIImage, center: CGPoint, radius: CGFloat) -> UIImage {
        let size = CGSize(width: 1536, height: 1152)
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            image.draw(in: CGRect(origin: .zero, size: size))
            let colors = [UIColor.white.cgColor, UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.85, 1]) else { return }
            ctx.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }
    }

    private static func painted(_ image: UIImage, rect: CGRect) -> UIImage {
        let size = CGSize(width: 1536, height: 1152)
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            image.draw(in: CGRect(origin: .zero, size: size))
            ctx.cgContext.setFillColor(UIColor(white: 0.18, alpha: 1).cgColor)
            ctx.cgContext.fill(rect)
        }
    }

    /// Самый большой квадрат ровной стены (класс «стена», не снаружи) на сетке проверки.
    private static func wallSquare(_ classes: [UInt8]?, width: Int, height: Int) -> (x: Int, y: Int, size: Int)? {
        guard let classes, classes.count == width * height else { return nil }
        var dp = [Int](repeating: 0, count: width * height)
        var best = (x: 0, y: 0, size: 0)
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let code = classes[i]
                guard SketchClass.of(code) == .structure, !SketchClass.isOutsideWorld(code) else { continue }
                let v = (x > 0 && y > 0) ? min(dp[i - 1], dp[i - width], dp[i - width - 1]) + 1 : 1
                dp[i] = v
                if v > best.size { best = (x - v + 1, y - v + 1, v) }
            }
        }
        return best.size >= 12 ? best : nil
    }
}
#endif
