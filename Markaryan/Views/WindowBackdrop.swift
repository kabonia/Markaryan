import SwiftUI
import SceneKit
import CoreImage

// MARK: - Вид из окна квартиры в 3D: равнопромежуточная панорама (2:1) за окнами прогулки — двор, парк, город,
// панорама или море — снятая с высоты этажа. Фото из бандла (view-<вид>.jpg), иначе — процедурная панорама,
// нарисованная честно по высоте глаза: с 12 этажа двор внизу виден сверху, крыши соседних домов — ниже горизонта.
// Солнце сцены ставится туда же, где оно на панораме: тени от рам на полу совпадают с небом в окне.

@MainActor enum WindowBackdrop {
    /// Панорама 2048 × 1024 — 8 МБ: держим не больше четырёх (день и вечер двух уровней), при нехватке памяти система
    /// освобождает кэш сама.
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 34 << 20
        return cache
    }()

    /// Панорама для фона (2048 × 1024), уже повёрнутая серединой к главной стене с окнами.
    static func image(for plan: BackdropPlan, evening: Bool, width: Int = 2048) -> UIImage {
        let key = "\(plan.key)-\(plan.floor)-\(plan.seed)-\(Int(plan.roll * 1000))-\(evening)-\(width)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let base = bundled(plan, evening: evening, width: width) ?? WindowPanorama.draw(plan, evening: evening, width: width)
        let rolled = roll(base, by: plan.roll)
        cache.setObject(rolled, forKey: key, cost: width * width / 2 * 4)
        return rolled
    }

    /// Поставить фон, свет окружения и солнце в сцену прогулки.
    static func apply(_ plan: BackdropPlan, evening: Bool, to scene: SCNScene, sun: SCNNode) {
        let image = image(for: plan, evening: evening)
        scene.background.contents = image
        scene.lightingEnvironment.contents = image
        scene.lightingEnvironment.intensity = evening ? 0.06 : 0.42
        let s = plan.sunDirection
        // Направленный свет светит вдоль своей −Z: разворачиваем −Z от солнца к сцене (план y → сцена z).
        let toScene = -SIMD3<Float>(Float(s.x), Float(s.up), Float(s.y))
        sun.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 0, -1), to: simd_normalize(toScene))
    }

    /// Фото вида из бандла: «view-city.jpg» (или «backdrop-city.jpg»); вечер — то же фото, темнее и синее, с огнями.
    private static func bundled(_ plan: BackdropPlan, evening: Bool, width: Int) -> UIImage? {
        let url = Bundle.main.url(forResource: "view-\(plan.key)", withExtension: "jpg")
            ?? Bundle.main.url(forResource: "backdrop-\(plan.key)", withExtension: "jpg")
        guard let url, let photo = UIImage(contentsOfFile: url.path) else { return nil }
        let size = CGSize(width: width, height: width / 2)
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in photo.draw(in: CGRect(origin: .zero, size: size)) }
        return evening ? dusk(scaled, seed: plan.seed) : scaled
    }

    private static var format: UIGraphicsImageRendererFormat {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        return f
    }

    /// Вечер из дневного фото: темнее, синее, тёплые точки окон у горизонта.
    private static func dusk(_ image: UIImage, seed: UInt64) -> UIImage {
        guard let input = CIImage(image: image) else { return image }
        let filter = CIFilter(name: "CIColorControls")
        filter?.setValue(input, forKey: kCIInputImageKey)
        filter?.setValue(-0.32, forKey: kCIInputBrightnessKey)
        filter?.setValue(0.55, forKey: kCIInputSaturationKey)
        filter?.setValue(0.9, forKey: kCIInputContrastKey)
        let tint = CIFilter(name: "CIColorMatrix")
        tint?.setValue(filter?.outputImage, forKey: kCIInputImageKey)
        tint?.setValue(CIVector(x: 0.7, y: 0, z: 0, w: 0), forKey: "inputRVector")
        tint?.setValue(CIVector(x: 0, y: 0.78, z: 0, w: 0), forKey: "inputGVector")
        tint?.setValue(CIVector(x: 0, y: 0, z: 1.05, w: 0), forKey: "inputBVector")
        guard let output = tint?.outputImage, let cg = CIContext().createCGImage(output, from: input.extent) else { return image }
        let size = image.size
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIImage(cgImage: cg).draw(in: CGRect(origin: .zero, size: size))
            var random = SeededRandom(seed: seed)
            let context = ctx.cgContext
            for _ in 0..<260 {
                let x = random.next() * size.width, y = size.height * (0.5 + random.range(-0.02, 0.09))
                context.setFillColor(UIColor(red: 1, green: 0.8, blue: 0.5, alpha: random.range(0.5, 0.95)).cgColor)
                context.fill(CGRect(x: x, y: y, width: 2, height: 2))
            }
        }
    }

    /// Сдвиг панорамы по кругу на долю ширины (поворот вида вокруг вертикали).
    private static func roll(_ image: UIImage, by fraction: Double) -> UIImage {
        let shift = BackdropPlan.wrap(fraction)
        guard shift > 0.0005, shift < 0.9995 else { return image }
        let size = image.size, dx = size.width * shift
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(at: CGPoint(x: dx, y: 0))
            image.draw(at: CGPoint(x: dx - size.width, y: 0))
        }
    }
}

// MARK: - Процедурная панорама

/// Рисует вид из окна в равнопромежуточной проекции: каждый дом, дерево, дорога — по своим расстояниям и высотам,
/// глаз на высоте этажа. Мир вокруг глаза: x — вправо, y — «к себе»; середина панорамы смотрит на −y.
enum WindowPanorama {
    struct RGB {
        var r, g, b: Double
        init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
        func mix(_ o: RGB, _ t: Double) -> RGB {
            let k = min(1, max(0, t))
            return RGB(r + (o.r - r) * k, g + (o.g - g) * k, b + (o.b - b) * k)
        }
        func scaled(_ k: Double) -> RGB { RGB(min(1, r * k), min(1, g * k), min(1, b * k)) }
        func cg(_ alpha: Double = 1) -> CGColor { UIColor(red: r, green: g, blue: b, alpha: alpha).cgColor }
    }

    /// Дом: прямоугольник на земле (центр, размеры, поворот), высота, цвет фасада.
    struct Block {
        var cx, cy, w, d, angle, height: Double
        var color: RGB
        var windows = true
    }

    struct Tree {
        var x, y, crown, height: Double
        var color: RGB
    }

    /// Всё, что видно: дома, деревья, плоские пятна на земле (газон, дорога, вода).
    struct World {
        var blocks: [Block] = []
        var trees: [Tree] = []
        var patches: [(points: [PlanPoint], color: RGB)] = []
        var cars: [(x: Double, y: Double, angle: Double, color: RGB)] = []
    }

    /// Холст: перевод (u, высота над горизонтом) в пиксели, заливки с переходом через шов панорамы.
    struct Canvas {
        let cg: CGContext
        let w: Double
        let h: Double
        let eye: Double
        let sun: (u: Double, e: Double)
        let evening: Bool
        let haze: RGB
        let visibility: Double

        func x(_ u: Double) -> Double { u * w }
        func y(_ e: Double) -> Double { h * (0.5 - e / Double.pi) }

        /// u и высота (радианы) точки мира.
        func project(_ px: Double, _ py: Double, _ z: Double) -> (u: Double, e: Double, d: Double) {
            let d = max(0.05, hypot(px, py))
            return (BackdropPlan.wrap(0.5 + atan2(px, -py) / (2 * Double.pi)), atan2(z - eye, d), d)
        }

        /// Дымка: дальше — светлее и ближе к цвету неба у горизонта.
        func fog(_ c: RGB, _ distance: Double) -> RGB { c.mix(haze, 1 - exp(-distance / visibility)) }

        /// Многоугольник в (u, e); точки идут подряд, u «разворачивается» через шов.
        func fill(_ points: [(u: Double, e: Double)], _ color: CGColor) {
            guard points.count >= 3 else { return }
            var us: [Double] = [points[0].u]
            for p in points.dropFirst() {
                var u = p.u
                let prev = us[us.count - 1]
                while u - prev > 0.5 { u -= 1 }
                while prev - u > 0.5 { u += 1 }
                us.append(u)
            }
            let lo = us.min() ?? 0, hi = us.max() ?? 0
            cg.setFillColor(color)
            for shift in [-1.0, 0, 1] where hi + shift > 0 && lo + shift < 1 {
                cg.beginPath()
                for (i, p) in points.enumerated() {
                    let point = CGPoint(x: x(us[i] + shift), y: y(p.e))
                    if i == 0 { cg.move(to: point) } else { cg.addLine(to: point) }
                }
                cg.closePath()
                cg.fillPath()
            }
        }

        func ellipse(u: Double, e: Double, radius: Double, _ color: CGColor) {
            let ry = radius / Double.pi * h
            let rx = ry / max(0.15, cos(e))
            cg.setFillColor(color)
            for shift in [-1.0, 0, 1] {
                let cx = x(u + shift)
                guard cx + rx > 0, cx - rx < w else { continue }
                cg.fillEllipse(in: CGRect(x: cx - rx, y: y(e) - ry, width: rx * 2, height: ry * 2))
            }
        }
    }

    // MARK: Рисование

    static func draw(_ plan: BackdropPlan, evening: Bool, width: Int) -> UIImage {
        let size = CGSize(width: width, height: width / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var random = SeededRandom(seed: plan.seed)
        let world = makeWorld(plan, random: &random)
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let haze = evening ? RGB(0.2, 0.22, 0.34) : RGB(0.8, 0.86, 0.92)
            let visibility: Double = plan.view == .courtyard ? 900 : 1800
            let canvas = Canvas(cg: ctx.cgContext, w: Double(size.width), h: Double(size.height), eye: plan.eyeHeight,
                                sun: (plan.sunU, plan.sunElevation * Double.pi / 180), evening: evening, haze: haze, visibility: visibility)
            sky(canvas, random: &random)
            ground(canvas, plan: plan)
            if plan.view == .sea { sea(canvas, random: &random) }
            for item in world.patches { patch(canvas, item.points, canvas.fog(item.color, centerDistance(item.points))) }
            scene(canvas, world: world, random: &random)
        }
    }

    private static func centerDistance(_ points: [PlanPoint]) -> Double {
        points.map { hypot($0.x, $0.y) }.min() ?? 0
    }

    /// Небо: градиент, солнце со свечением, облака (у горизонта — плоские и плотнее); вечер — сумерки и звёзды.
    private static func sky(_ c: Canvas, random: inout SeededRandom) {
        let zenith = c.evening ? RGB(0.05, 0.08, 0.2) : RGB(0.25, 0.5, 0.84)
        let horizon = c.evening ? RGB(0.42, 0.34, 0.45) : RGB(0.82, 0.89, 0.96)
        let colors = [zenith.cg(), zenith.mix(horizon, 0.55).cg(), horizon.cg()] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.6, 1]) {
            c.cg.saveGState()
            c.cg.clip(to: CGRect(x: 0, y: 0, width: c.w, height: c.h / 2 + 1))
            c.cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: c.h / 2), options: [])
            c.cg.restoreGState()
        }
        if c.evening {
            // Закатная полоса со стороны солнца и звёзды.
            for shift in [-1.0, 0, 1] {
                let cx = c.x(c.sun.u + shift)
                let glow = [RGB(0.95, 0.55, 0.32).cg(0.55), RGB(0.95, 0.55, 0.32).cg(0)] as CFArray
                if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glow, locations: [0, 1]) {
                    c.cg.saveGState()
                    c.cg.clip(to: CGRect(x: 0, y: 0, width: c.w, height: c.h / 2))
                    c.cg.scaleBy(x: 1, y: 0.35)
                    c.cg.drawRadialGradient(g, startCenter: CGPoint(x: cx, y: c.h / 2 / 0.35), startRadius: 0,
                                            endCenter: CGPoint(x: cx, y: c.h / 2 / 0.35), endRadius: c.w * 0.22, options: [])
                    c.cg.restoreGState()
                }
            }
            c.cg.setFillColor(UIColor.white.withAlphaComponent(0.75).cgColor)
            for _ in 0..<140 {
                let x = random.next() * c.w, y = random.next() * c.h * 0.3
                c.cg.fillEllipse(in: CGRect(x: x, y: y, width: 1.6, height: 1.6))
            }
        } else {
            // Солнце и свечение вокруг.
            let sx = c.x(c.sun.u), sy = c.y(c.sun.e)
            let glow = [UIColor(white: 1, alpha: 0.85).cgColor, UIColor(red: 1, green: 0.97, blue: 0.88, alpha: 0.3).cgColor,
                        UIColor(red: 1, green: 0.97, blue: 0.88, alpha: 0).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glow, locations: [0, 0.25, 1]) {
                c.cg.drawRadialGradient(g, startCenter: CGPoint(x: sx, y: sy), startRadius: 0, endCenter: CGPoint(x: sx, y: sy),
                                        endRadius: c.w * 0.06, options: [])
            }
            c.cg.setFillColor(UIColor(red: 1, green: 0.99, blue: 0.95, alpha: 1).cgColor)
            c.cg.fillEllipse(in: CGRect(x: sx - c.w * 0.0045, y: sy - c.w * 0.0045, width: c.w * 0.009, height: c.w * 0.009))
        }
        // Облака: кучки мягких эллипсов.
        let cloud = c.evening ? RGB(0.55, 0.45, 0.55) : RGB(1, 1, 1)
        let shade = c.evening ? RGB(0.3, 0.28, 0.4) : RGB(0.84, 0.88, 0.94)
        for _ in 0..<26 {
            let u = random.next(), e = random.range(0.04, 0.55)
            let flat = 0.25 + e * 1.1
            let count = 4 + Int(random.next() * 5)
            let size = random.range(0.012, 0.03) * (1.3 - e)
            for k in 0..<count {
                let du = (Double(k) - Double(count) / 2) * size * 0.9 + random.range(-0.004, 0.004)
                let de = random.range(-0.3, 0.6) * size * flat * 2.4
                let r = size * random.range(0.7, 1.25)
                ellipseCloud(c, u: u + du, e: e + de - r * 0.3, rx: r, ry: r * flat, color: shade.cg(0.5))
                ellipseCloud(c, u: u + du, e: e + de, rx: r, ry: r * flat, color: cloud.cg(c.evening ? 0.35 : 0.72))
            }
        }
    }

    private static func ellipseCloud(_ c: Canvas, u: Double, e: Double, rx: Double, ry: Double, color: CGColor) {
        c.cg.setFillColor(color)
        let w = rx * c.w / max(0.2, cos(e)), h = ry * c.h * 2
        for shift in [-1.0, 0, 1] {
            let cx = c.x(u + shift)
            guard cx + w > 0, cx - w < c.w else { continue }
            c.cg.fillEllipse(in: CGRect(x: cx - w, y: c.y(e) - h / 2, width: w * 2, height: h))
        }
    }

    /// Земля под горизонтом: вдали — дымка, внизу — цвет вида (газон двора, кроны парка, город).
    private static func ground(_ c: Canvas, plan: BackdropPlan) {
        let near: RGB
        switch plan.view {
        case .courtyard: near = RGB(0.36, 0.44, 0.28)
        case .park: near = RGB(0.24, 0.38, 0.2)
        case .city, .skyline: near = RGB(0.42, 0.42, 0.42)
        case .sea: near = RGB(0.36, 0.42, 0.3)
        }
        let base = c.evening ? near.scaled(0.25) : near
        let colors = [c.haze.cg(), c.fog(base, 700).cg(), base.cg()] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.08, 0.6]) {
            c.cg.saveGState()
            c.cg.clip(to: CGRect(x: 0, y: c.h / 2, width: c.w, height: c.h / 2))
            c.cg.drawLinearGradient(g, start: CGPoint(x: 0, y: c.h / 2), end: CGPoint(x: 0, y: c.h), options: [])
            c.cg.restoreGState()
        }
    }

    /// Море на полкруга перед окнами, до горизонта; горы — по сторонам и сзади.
    private static func sea(_ c: Canvas, random: inout SeededRandom) {
        let shore = 165.0
        let deep = c.evening ? RGB(0.05, 0.1, 0.18) : RGB(0.12, 0.36, 0.52)
        let far = c.evening ? RGB(0.25, 0.25, 0.38) : RGB(0.62, 0.76, 0.86)
        // Береговая линия — прямая y = −shore перед окнами.
        var points: [(u: Double, e: Double)] = []
        for i in 0...40 {
            let x = -2400 + Double(i) * 120
            let p = c.project(x, -shore - 30 * sin(Double(i) * 0.7), 0)
            points.append((p.u, p.e))
        }
        let left = points.first!.u, right = points.last!.u
        var poly = points
        poly.append((right, -0.0001))
        poly.append((left, -0.0001))
        c.fill(poly, deep.mix(far, 0.35).cg())
        // Полоса у горизонта светлее; блики солнца на воде.
        c.fill([(left, -0.0001), (right, -0.0001), (right, -0.03), (left, -0.03)], far.cg(0.8))
        if !c.evening {
            for _ in 0..<160 {
                let u = c.sun.u + random.range(-0.03, 0.03), e = -random.range(0.002, 0.12)
                guard u > left && u < right else { continue }
                c.ellipse(u: u, e: e, radius: random.range(0.0006, 0.0018), UIColor(white: 1, alpha: random.range(0.4, 0.9)).cgColor)
            }
        }
        // Горы: три гряды, дальние — светлее; занимают другую половину круга.
        let layers: [(height: Double, color: RGB)] = c.evening
            ? [(0.24, RGB(0.16, 0.17, 0.27)), (0.17, RGB(0.11, 0.13, 0.2)), (0.1, RGB(0.07, 0.09, 0.13))]
            : [(0.24, RGB(0.6, 0.68, 0.76)), (0.17, RGB(0.42, 0.53, 0.5)), (0.1, RGB(0.3, 0.42, 0.3))]
        for (index, layer) in layers.enumerated() {
            let phase = random.range(0, 6.28)
            var ridge: [(u: Double, e: Double)] = []
            let from = right - 0.02, to = left + 1 + 0.02
            for i in 0...120 {
                let u = from + (to - from) * Double(i) / 120
                let t = Double(i) / 120
                let fade = sin(t * Double.pi)
                let e = layer.height * fade * (0.6 + 0.25 * sin(t * 13 + phase) + 0.15 * sin(t * 37 + phase * 2)) * (1 - 0.15 * Double(index))
                ridge.append((u, max(0, e)))
            }
            ridge.append((to, -0.004))
            ridge.append((from, -0.004))
            c.fill(ridge, layer.color.cg())
        }
    }

    private static func patch(_ c: Canvas, _ points: [PlanPoint], _ color: RGB) {
        // Пятно под самим окном обернулось бы вокруг всей панорамы — таких в мире нет, но на всякий случай пропускаем.
        guard !PlanMath.contains(points, PlanPoint(x: 0, y: 0)) else { return }
        // Длинные стороны дробим: прямая на земле в панораме — кривая.
        var out: [(u: Double, e: Double)] = []
        for (i, a) in points.enumerated() {
            let b = points[(i + 1) % points.count]
            let steps = max(1, Int(a.distance(to: b) / 6))
            for k in 0..<steps {
                let p = a + (b - a) * (Double(k) / Double(steps))
                let q = c.project(p.x, p.y, 0)
                out.append((q.u, q.e))
            }
        }
        c.fill(out, (c.evening ? color.scaled(0.3) : color).cg())
    }

    /// Дома, деревья и машины — от дальних к ближним.
    private static func scene(_ c: Canvas, world: World, random: inout SeededRandom) {
        enum Item { case block(Block), tree(Tree), car(Int) }
        var items: [(distance: Double, item: Item)] = []
        for b in world.blocks { items.append((max(1, hypot(b.cx, b.cy) - min(b.w, b.d) / 2), .block(b))) }
        for t in world.trees { items.append((hypot(t.x, t.y), .tree(t))) }
        for (i, car) in world.cars.enumerated() { items.append((hypot(car.x, car.y), .car(i))) }
        for entry in items.sorted(by: { $0.distance > $1.distance }) {
            switch entry.item {
            case .block(let b): block(c, b, random: &random)
            case .tree(let t): tree(c, t)
            case .car(let i): car(c, world.cars[i])
            }
        }
    }

    private static func corners(_ b: Block) -> [PlanPoint] {
        let ca = cos(b.angle), sa = sin(b.angle)
        return [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { sx, sy in
            let lx = sx * b.w / 2, ly = sy * b.d / 2
            return PlanPoint(x: b.cx + lx * ca - ly * sa, y: b.cy + lx * sa + ly * ca)
        }
    }

    /// Дом: крыша (если глаз выше), видные стены полосами по 1,5–3 м, окна по этажам.
    private static func block(_ c: Canvas, _ b: Block, random: inout SeededRandom) {
        let pts = corners(b)
        let center = PlanPoint(x: b.cx, y: b.cy)
        let distance = max(1, center.length - min(b.w, b.d) / 2)
        if c.eye > b.height + 0.3 {
            let roof = pts.map { c.project($0.x, $0.y, b.height) }
            let roofColor = c.fog(RGB(0.4, 0.4, 0.42).mix(b.color, 0.15), distance)
            c.fill(roof.map { ($0.u, $0.e) }, (c.evening ? roofColor.scaled(0.3) : roofColor).cg())
        }
        // Солнце в мире: откуда светит (для яркости стен).
        let sunDir = BackdropPlan.direction(u: c.sun.u)
        for i in 0..<4 {
            let a = pts[i], z = pts[(i + 1) % 4]
            let mid = (a + z) * 0.5
            let edge = z - a, length = edge.length
            guard length > 0.1 else { continue }
            var normal = PlanPoint(x: edge.y / length, y: -edge.x / length)
            if normal.dot(mid - center) < 0 { normal = normal * -1 }
            // Видна, если смотрит на глаз.
            guard normal.dot(mid) < 0 else { continue }
            let light = 0.78 + 0.3 * max(0, normal.dot(sunDir))
            let wall = c.fog(b.color.scaled(light), distance)
            let wallColor = c.evening ? wall.scaled(0.22) : wall
            let floors = max(1, Int(b.height / 3))
            let bays = max(1, Int(length / 3.2))
            let pxPerFloor = 3 / max(1, distance) / Double.pi * c.h
            let showWindows = b.windows && pxPerFloor > 1.6
            let glass = c.fog(RGB(0.32, 0.4, 0.5).mix(RGB(0.75, 0.85, 0.95), max(0, -normal.dot(sunDir)) * 0.4), distance)
            for k in 0..<bays {
                let p0 = a + edge * (Double(k) / Double(bays)), p1 = a + edge * (Double(k + 1) / Double(bays))
                let t0 = c.project(p0.x, p0.y, b.height), t1 = c.project(p1.x, p1.y, b.height)
                let g0 = c.project(p0.x, p0.y, 0), g1 = c.project(p1.x, p1.y, 0)
                c.fill([(t0.u, t0.e), (t1.u, t1.e), (g1.u, g1.e), (g0.u, g0.e)], wallColor.cg())
                guard showWindows else { continue }
                let w0 = p0 + (p1 - p0) * 0.28, w1 = p0 + (p1 - p0) * 0.72
                for f in 0..<floors {
                    let z0 = Double(f) * 3 + 0.9, z1 = z0 + 1.45
                    guard z1 < b.height - 0.3 else { continue }
                    let lit = c.evening && random.next() < 0.42
                    let color: CGColor
                    if c.evening {
                        color = lit ? RGB(1, 0.78, 0.45).mix(RGB(1, 0.92, 0.75), random.next()).cg() : RGB(0.06, 0.07, 0.11).cg()
                    } else {
                        color = glass.scaled(0.9 + random.next() * 0.2).cg()
                    }
                    let q = [c.project(w0.x, w0.y, z1), c.project(w1.x, w1.y, z1), c.project(w1.x, w1.y, z0), c.project(w0.x, w0.y, z0)]
                    c.fill(q.map { ($0.u, $0.e) }, color)
                }
            }
        }
    }

    /// Дерево: ствол и крона из нескольких кругов — светлая сторона к солнцу, тень с другой.
    private static func tree(_ c: Canvas, _ t: Tree) {
        let d = max(1, hypot(t.x, t.y))
        let crownZ = t.height - t.crown
        let base = c.project(t.x, t.y, 0), top = c.project(t.x, t.y, crownZ)
        let trunk = c.fog(RGB(0.3, 0.25, 0.2), d)
        let half = 0.18 / d / (2 * Double.pi)
        c.fill([(base.u - half, base.e), (base.u + half, base.e), (top.u + half, top.e), (top.u - half, top.e)], (c.evening ? trunk.scaled(0.25) : trunk).cg())
        let crown = c.project(t.x, t.y, crownZ)
        let r = atan2(t.crown, d)
        let leaf = c.fog(t.color, d)
        let dark = c.evening ? leaf.scaled(0.18) : leaf.scaled(0.72)
        let light = c.evening ? leaf.scaled(0.3) : leaf.mix(RGB(0.75, 0.85, 0.45), 0.25)
        // Сторона к солнцу — светлее (сдвиг в долях ширины панорамы: радианы / 2π, растянутые у полюсов).
        let side = (BackdropPlan.wrap(c.sun.u - crown.u + 0.5) - 0.5) > 0 ? 1.0 : -1.0
        let du = r / (2 * Double.pi) / max(0.3, cos(crown.e))
        c.ellipse(u: crown.u, e: crown.e, radius: r, dark.cg())
        c.ellipse(u: crown.u - side * du * 0.35, e: crown.e - r * 0.3, radius: r * 0.72, dark.scaled(0.88).cg())
        c.ellipse(u: crown.u + side * du * 0.3, e: crown.e + r * 0.22, radius: r * 0.6, light.cg())
    }

    private static func car(_ c: Canvas, _ car: (x: Double, y: Double, angle: Double, color: RGB)) {
        let d = max(1, hypot(car.x, car.y))
        let body = Block(cx: car.x, cy: car.y, w: 4.3, d: 1.8, angle: car.angle, height: 1.45, color: car.color, windows: false)
        let pts = corners(body)
        let roof = pts.map { c.project($0.x, $0.y, body.height) }
        let color = c.fog(car.color, d)
        let ground = pts.map { c.project($0.x, $0.y, 0) }
        // Бока — от земли до крыши, сверху — крыша.
        for i in 0..<4 {
            let j = (i + 1) % 4
            c.fill([(roof[i].u, roof[i].e), (roof[j].u, roof[j].e), (ground[j].u, ground[j].e), (ground[i].u, ground[i].e)],
                   (c.evening ? color.scaled(0.18) : color.scaled(0.8)).cg())
        }
        c.fill(roof.map { ($0.u, $0.e) }, (c.evening ? color.scaled(0.25) : color).cg())
        let glass = pts.map { p -> (u: Double, e: Double) in
            let q = PlanPoint(x: car.x + (p.x - car.x) * 0.55, y: car.y + (p.y - car.y) * 0.75)
            let r = c.project(q.x, q.y, body.height + 0.01)
            return (r.u, r.e)
        }
        c.fill(glass, RGB(0.15, 0.18, 0.22).cg(0.85))
    }

    // MARK: Мир вида

    private static let facades = [RGB(0.86, 0.8, 0.7), RGB(0.9, 0.9, 0.88), RGB(0.82, 0.66, 0.58), RGB(0.7, 0.74, 0.8),
                                  RGB(0.93, 0.86, 0.74), RGB(0.76, 0.62, 0.5)]
    private static let leaves = [RGB(0.3, 0.46, 0.22), RGB(0.36, 0.52, 0.26), RGB(0.26, 0.4, 0.22), RGB(0.42, 0.55, 0.3)]
    private static let paints = [RGB(0.85, 0.85, 0.86), RGB(0.15, 0.16, 0.18), RGB(0.6, 0.12, 0.12), RGB(0.2, 0.3, 0.5),
                                 RGB(0.55, 0.56, 0.58), RGB(0.9, 0.9, 0.92)]

    static func makeWorld(_ plan: BackdropPlan, random r: inout SeededRandom) -> World {
        var world = World()
        func facade() -> RGB { facades[Int(r.next() * Double(facades.count)) % facades.count] }
        func leaf() -> RGB { leaves[Int(r.next() * Double(leaves.count)) % leaves.count] }
        func paint() -> RGB { paints[Int(r.next() * Double(paints.count)) % paints.count] }
        func rect(_ cx: Double, _ cy: Double, _ w: Double, _ d: Double, _ color: RGB) {
            world.patches.append(([PlanPoint(x: cx - w / 2, y: cy - d / 2), PlanPoint(x: cx + w / 2, y: cy - d / 2),
                                   PlanPoint(x: cx + w / 2, y: cy + d / 2), PlanPoint(x: cx - w / 2, y: cy + d / 2)], color))
        }
        /// Дальний город у горизонта: много домов без окон.
        func skyline(count: Int, from: Double, to: Double, heights: ClosedRange<Double>) {
            for _ in 0..<count {
                let a = r.range(0, 2 * Double.pi), dist = r.range(from, to)
                world.blocks.append(Block(cx: dist * sin(a), cy: -dist * cos(a), w: r.range(15, 45), d: r.range(12, 30), angle: r.range(0, 1.5),
                                          height: r.range(heights.lowerBound, heights.upperBound), color: facade(), windows: false))
            }
        }
        /// Городские кварталы: сетка улиц, в кварталах — дома разной высоты.
        func city(radius: Double, step: Double, heights: ClosedRange<Double>, clear: Double) {
            let n = Int(radius / step)
            for i in -n...n {
                // Улицы — полосами асфальта.
                rect(Double(i) * step - step / 2, 0, 14, radius * 2, RGB(0.36, 0.37, 0.39))
                rect(0, Double(i) * step - step / 2, radius * 2, 14, RGB(0.36, 0.37, 0.39))
            }
            for i in -n...n {
                for j in -n...n {
                    let cx = Double(i) * step, cy = Double(j) * step
                    let dist = hypot(cx, cy)
                    guard dist > clear, dist < radius else { continue }
                    let count = 1 + Int(r.next() * 3)
                    for k in 0..<count {
                        let off = (Double(k) - Double(count - 1) / 2) * step / Double(count)
                        let tall = r.next() < 0.18
                        let height = tall ? r.range(heights.upperBound * 0.7, heights.upperBound * 1.4) : r.range(heights.lowerBound, heights.upperBound * 0.7)
                        world.blocks.append(Block(cx: cx + off, cy: cy + r.range(-8, 8), w: step / Double(count) - 10, d: r.range(14, step - 26),
                                                  angle: 0, height: height, color: facade()))
                    }
                    // Дворы кварталов: газон и деревья.
                    rect(cx, cy, step - 20, step - 20, RGB(0.4, 0.47, 0.32))
                    for _ in 0..<3 where r.next() < 0.8 {
                        world.trees.append(Tree(x: cx + r.range(-35, 35), y: cy + r.range(-35, 35), crown: r.range(3, 4.5), height: r.range(9, 13), color: leaf()))
                    }
                }
            }
        }

        /// Свой двор под окнами: газоны, парковка и деревья вокруг дома.
        func yard(_ size: Double) {
            let ring = size * 0.8
            rect(0, -ring / 2 - 12, ring * 2, ring - 14, RGB(0.4, 0.48, 0.3))
            rect(0, ring / 2 + 12, ring * 2, ring - 14, RGB(0.4, 0.48, 0.3))
            rect(-ring / 2 - 12, 0, ring - 14, 20, RGB(0.42, 0.43, 0.44))
            rect(ring / 2 + 12, 0, ring - 14, 20, RGB(0.42, 0.43, 0.44))
            for _ in 0..<26 {
                let a = r.range(0, 2 * Double.pi), d = r.range(16, size)
                world.trees.append(Tree(x: d * sin(a), y: -d * cos(a), crown: r.range(2.5, 4), height: r.range(9, 14), color: leaf()))
            }
            for k in 0..<8 where r.next() < 0.7 {
                let x = ring / 2 + 12 + (Double(k) - 3.5) * 4
                world.cars.append((x, Double(k % 2 == 0 ? -4 : 4), Double.pi / 2, paint()))
                world.cars.append((-x, Double(k % 2 == 0 ? 4 : -4), Double.pi / 2, paint()))
            }
        }

        switch plan.view {
        case .courtyard:
            // Двор квартала: дома по кругу в 35–55 м, дорожки, газоны, площадка напротив окон, машины, березы и клёны.
            rect(0, -26, 70, 40, RGB(0.42, 0.5, 0.3))
            rect(-28, 4, 22, 50, RGB(0.42, 0.5, 0.3))
            rect(28, 4, 22, 50, RGB(0.42, 0.5, 0.3))
            rect(0, -12, 80, 7, RGB(0.45, 0.45, 0.46))
            rect(-18, 0, 6, 60, RGB(0.45, 0.45, 0.46))
            rect(18, 0, 6, 60, RGB(0.45, 0.45, 0.46))
            rect(0, -28, 18, 12, RGB(0.78, 0.55, 0.38))
            for (x, y, color) in [(-5.0, -28.0, RGB(0.9, 0.3, 0.25)), (3, -26, RGB(0.95, 0.75, 0.2)), (5, -31, RGB(0.25, 0.55, 0.85))] {
                world.blocks.append(Block(cx: x, cy: y, w: 2.4, d: 2.4, angle: 0.3, height: 2.2, color: color, windows: false))
            }
            let floors9 = 27.0
            world.blocks.append(Block(cx: 0, cy: -48, w: 90, d: 13, angle: 0, height: floors9, color: facade()))
            world.blocks.append(Block(cx: -50, cy: -8, w: 13, d: 70, angle: 0, height: r.next() < 0.5 ? 15 : floors9, color: facade()))
            world.blocks.append(Block(cx: 52, cy: -6, w: 13, d: 66, angle: 0, height: floors9, color: facade()))
            world.blocks.append(Block(cx: 0, cy: 44, w: 80, d: 13, angle: 0, height: 15, color: facade()))
            skyline(count: 40, from: 160, to: 700, heights: 30...60)
            for _ in 0..<34 {
                let a = r.range(0, 2 * Double.pi), d = r.range(8, 34)
                world.trees.append(Tree(x: d * sin(a), y: -d * cos(a) - 4, crown: r.range(2.2, 3.6), height: r.range(8, 14), color: leaf()))
            }
            for k in 0..<12 {
                let x = -36 + Double(k) * 6.2
                guard r.next() < 0.75 else { continue }
                world.cars.append((x, -9.2, 0, paint()))
            }
            for k in 0..<6 where r.next() < 0.7 {
                world.cars.append((-14.6, -18 + Double(k) * 5.5, Double.pi / 2, paint()))
            }
        case .park:
            // Парк под окнами: кроны сверху, дорожки, пруд напротив; вдали — пятиэтажки и город.
            rect(0, -120, 500, 200, RGB(0.28, 0.42, 0.22))
            world.patches.append(((0..<24).map { i in
                let a = Double(i) / 24 * 2 * Double.pi
                return PlanPoint(x: 40 * cos(a), y: -150 + 22 * sin(a))
            }, RGB(0.36, 0.5, 0.6)))
            rect(0, -81, 6, 118, RGB(0.76, 0.7, 0.58))
            rect(0, -95, 220, 5, RGB(0.76, 0.7, 0.58))
            rect(0, -14, 260, 12, RGB(0.42, 0.42, 0.43))
            for _ in 0..<520 {
                let x = r.range(-260, 260), y = r.range(-300, -22)
                guard abs(x) > 4 || y < -140, hypot(x, y + 150) > 45 else { continue }
                world.trees.append(Tree(x: x, y: y, crown: r.range(3.5, 6), height: r.range(12, 20), color: leaf()))
            }
            for _ in 0..<14 { world.cars.append((r.range(-120, 120), r.range(-17, -11), 0, paint())) }
            for side in [-1.0, 1.0] {
                for k in 0..<3 {
                    world.blocks.append(Block(cx: side * r.range(70, 160), cy: Double(k) * 60 - 40, w: 14, d: 50, angle: 0, height: 15, color: facade()))
                }
            }
            skyline(count: 70, from: 350, to: 1500, heights: 15...45)
        case .city:
            yard(60)
            city(radius: 520, step: 95, heights: 18...54, clear: 60)
            skyline(count: 110, from: 600, to: 2600, heights: 30...110)
        case .skyline:
            yard(110)
            city(radius: 900, step: 120, heights: 18...60, clear: 120)
            skyline(count: 170, from: 950, to: 4000, heights: 40...180)
            world.patches.append(([PlanPoint(x: -3000, y: -1400), PlanPoint(x: 3000, y: -1650), PlanPoint(x: 3000, y: -1820), PlanPoint(x: -3000, y: -1560)],
                                  RGB(0.42, 0.55, 0.66)))
        case .sea:
            // Город у моря ниже окон: крыши, кипарисы и пальмы; море — дальше берега.
            yard(40)
            rect(0, -150, 1400, 12, RGB(0.4, 0.4, 0.41))
            rect(0, -158, 1400, 6, RGB(0.85, 0.8, 0.66))
            for _ in 0..<160 {
                let x = r.range(-500, 500), y = r.range(-140, 260)
                guard hypot(x, y) > 40 else { continue }
                world.blocks.append(Block(cx: x, cy: y, w: r.range(12, 30), d: r.range(10, 22), angle: r.range(-0.2, 0.2),
                                          height: r.range(6, 24), color: facade()))
            }
            for _ in 0..<200 {
                let x = r.range(-450, 450), y = r.range(-145, 200)
                guard hypot(x, y) > 25 else { continue }
                world.trees.append(Tree(x: x, y: y, crown: r.range(2.2, 4), height: r.range(7, 15), color: leaf()))
            }
        }
        return world
    }
}

// MARK: - Тип объекта в прогулке, студии и промптах

extension ObjectSetting {
    /// Пример квартиры для снимков экрана: 12 этаж 17‑этажного дома в Казани (вид на город).
    static let sampleApartment = ObjectSetting(kind: .apartment, floor: 12, floors: 17, city: "Казань")
    /// Пример квартиры у моря: 9 этаж в Сочи (море и горы).
    static let sampleSeaside = ObjectSetting(kind: .apartment, floor: 9, floors: 18, city: "Сочи")

    /// Снимок для прогулки по этим комнатам: «Дом в соснах» (пример) — всегда дом, иначе — активный объект.
    static func forRooms(_ plans: [FloorPlan]) -> ObjectSetting {
        if plans.contains(where: { $0.apartmentID == DemoVilla.apartmentID }) { return .demoHouse }
        return .current
    }

    static func forMap(_ map: WalkMap) -> ObjectSetting { forRooms(map.rooms.map(\.plan)) }

    /// Вид с учётом моря у приморских городов (`BackdropPlan`).
    var scenery: BackdropPlan.Scenery { BackdropPlan.view(for: self, floor: floorNumber) }

    /// «7 этаж · вид на двор» на языке интерфейса.
    var windowViewLocalized: String {
        let level = floorNumber <= 0 ? "Цоколь".tr : String(format: "%lld этаж".tr, floorNumber)
        return level + " · " + scenery.phrase.tr
    }

    /// «Квартира · 7 этаж · вид на двор» (у дома — «Дом»).
    var subtitleLocalized: String {
        kind.inBuilding ? kind.title.tr + " · " + windowViewLocalized : kind.title.tr
    }

    /// Фраза для промптов интерьера: тип объекта, этаж и что за окном (у моря — море и горы).
    var interiorContextEnglish: String {
        guard kind.inBuilding, let sea = scenery.english else { return windowViewEnglish }
        let height = Int(eyeAboveGround.rounded())
        return "Context: " + promptContextEnglish.replacingOccurrences(of: "This is", with: "this is").replacingOccurrences(of: "These are", with: "these are")
            + " The view through the windows is \(sea), seen from about \(height) m above ground: keep exactly this view and this height as in the render."
            + " Never show a private garden, lawn, fence, terrace or countryside at ground level outside. Do not add a balcony unless it is in the render."
    }
}
