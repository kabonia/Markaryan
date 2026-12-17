import SwiftUI
import UIKit

// MARK: - Постоянное движение «Стекла» силами Core Animation
//
// Пятна фона плывут, по значкам пробегает блик — всё время, пока экран открыт. Анимации SwiftUI (`repeatForever`,
// `phaseAnimator`) считаются в самом приложении на каждом кадре: главный поток не отдыхал, и в простое на главной
// процессор был занят наполовину. Здесь те же движения — те же пути, длительности и кривые (`easeInOut` SwiftUI —
// это `easeInEaseOut` Core Animation), — отданы Core Animation: кадры считает система, приложение в покое не работает.
// Анимации заново ставятся, если система их сняла (экран ушёл из окна, приложение было в фоне).

/// Бесконечная петля одного свойства слоя: туда за `duration` и (если `autoreverses`) обратно.
struct GlassLoop {
    let keyPath: String
    let from: Any
    let to: Any
    let duration: CFTimeInterval

    func animation(begin: CFTimeInterval) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.isRemovedOnCompletion = false
        a.beginTime = begin
        return a
    }
}

/// Пятна под стеклом: слои с картинкой или радиальным градиентом и их петли; `containerLoops` — общие для всех
/// (увеличение всего фона от центра). Расстановку считает `build` по размеру вида.
final class GlassDriftView: UIView {
    struct Blob {
        let layer: CALayer
        let loops: [GlassLoop]
    }

    private let container = CALayer()
    private var blobs: [Blob] = []
    private var containerLoops: [GlassLoop] = []
    private var key: AnyHashable?
    private var builtSize: CGSize = .zero
    private var build: (@MainActor (CGSize) -> (blobs: [Blob], container: [GlassLoop]))?
    private var foreground: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .clear
        layer.addSublayer(container)
        foreground = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ensureRunning() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let foreground { NotificationCenter.default.removeObserver(foreground) }
    }

    /// Новая расстановка: `key` — всё, от чего она зависит, кроме размера (цвета, сила, движение).
    func configure(key: AnyHashable, build: @escaping @MainActor (CGSize) -> (blobs: [Blob], container: [GlassLoop])) {
        self.build = build
        guard key != self.key else { return }
        self.key = key
        rebuild()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != builtSize { rebuild() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        ensureRunning()
    }

    private func rebuild() {
        guard let build, bounds.width > 0, bounds.height > 0 else { return }
        builtSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.removeAllAnimations()
        container.sublayers?.forEach { $0.removeFromSuperlayer() }
        container.bounds = CGRect(origin: .zero, size: bounds.size)
        container.position = CGPoint(x: bounds.midX, y: bounds.midY)
        let made = build(bounds.size)
        blobs = made.blobs
        containerLoops = made.container
        for blob in blobs { container.addSublayer(blob.layer) }
        CATransaction.commit()
        startLoops()
    }

    /// Петли сняты (ушли из окна, фон) — поставить заново, все с одного момента, чтобы шли вместе.
    private func ensureRunning() {
        guard window != nil else { return }
        let missing = containerLoops.contains { container.animation(forKey: $0.keyPath) == nil }
            || blobs.contains { blob in blob.loops.contains { blob.layer.animation(forKey: $0.keyPath) == nil } }
        if missing { startLoops() }
    }

    private func startLoops() {
        guard window != nil else { return }
        let begin = CACurrentMediaTime()
        container.removeAllAnimations()
        for loop in containerLoops { container.add(loop.animation(begin: begin), forKey: loop.keyPath) }
        for blob in blobs {
            blob.layer.removeAllAnimations()
            for loop in blob.loops { blob.layer.add(loop.animation(begin: begin), forKey: loop.keyPath) }
        }
    }
}

/// Пятна фона главной и «Объектов» (`MaketGlassBackground`): размытые эллипсы. Размытие считается один раз —
/// картинкой (тем же рендером SwiftUI, что и раньше на экране), дальше её только двигает Core Animation.
struct GlassBlurredBlobs: UIViewRepresentable {
    /// Пятно: размер, центр (x от левого края или, если `fromTrailing`, от правого; y от верха), сдвиг в конце петли.
    /// Числа — по отдельности: так `Hashable` не зависит от версии SDK (у CGSize его раньше не было).
    struct Spot: Hashable {
        let color: Color
        let width: CGFloat
        let height: CGFloat
        let x: CGFloat
        let y: CGFloat
        var fromTrailing = false
        let moveX: CGFloat
        let moveY: CGFloat

        var size: CGSize { CGSize(width: width, height: height) }
    }

    let spots: [Spot]
    let blur: CGFloat
    /// Увеличение всего фона от центра в конце петли.
    let grow: CGFloat
    let period: CFTimeInterval
    let animated: Bool

    func makeUIView(context: Context) -> GlassDriftView { GlassDriftView() }

    func updateUIView(_ view: GlassDriftView, context: Context) {
        let env = context.environment
        let resolved = spots.map { $0.color.resolve(in: env) }
        let key = AnyHashable([AnyHashable(resolved), AnyHashable(spots), AnyHashable(animated), AnyHashable(blur), AnyHashable(grow)])
        view.configure(key: key) { size in
            let blobs: [GlassDriftView.Blob] = zip(spots, resolved).map { spot, color in
                let layer = CALayer()
                let pad = GlassBlobImages.padding(blur: blur)
                layer.contents = GlassBlobImages.ellipse(color: color, size: spot.size, blur: blur)
                let center = CGPoint(x: spot.fromTrailing ? size.width - spot.x : spot.x, y: spot.y)
                layer.bounds = CGRect(x: 0, y: 0, width: spot.size.width + pad * 2, height: spot.size.height + pad * 2)
                layer.position = center
                let moved = CGPoint(x: center.x + spot.moveX, y: center.y + spot.moveY)
                let loops = animated ? [GlassLoop(keyPath: "position", from: NSValue(cgPoint: center), to: NSValue(cgPoint: moved), duration: period)] : []
                return GlassDriftView.Blob(layer: layer, loops: loops)
            }
            let container = animated ? [GlassLoop(keyPath: "transform.scale", from: 1.0, to: Double(grow), duration: period)] : []
            return (blobs, container)
        }
    }
}

/// Размытые эллипсы для фона: рендер SwiftUI один раз на цвет и размер (в половинном масштабе — после размытия
/// мелких деталей нет, а картинка в 36 раз меньше), дальше — из памяти.
@MainActor enum GlassBlobImages {
    private struct Key: Hashable {
        let color: Color.Resolved
        let width: CGFloat
        let height: CGFloat
        let blur: CGFloat
    }

    private static var cache: [Key: CGImage] = [:]

    /// Поле вокруг эллипса, куда уходит размытие (3 радиуса: дальше оно уже незаметно).
    static func padding(blur: CGFloat) -> CGFloat { blur * 3 }

    static func ellipse(color: Color.Resolved, size: CGSize, blur: CGFloat) -> CGImage? {
        let key = Key(color: color, width: size.width, height: size.height, blur: blur)
        if let image = cache[key] { return image }
        let content = Ellipse().fill(Color(color))
            .frame(width: size.width, height: size.height)
            .blur(radius: blur)
            .padding(padding(blur: blur))
        let renderer = ImageRenderer(content: content)
        renderer.scale = 0.5
        renderer.isOpaque = false
        guard let image = renderer.cgImage else { return nil }
        cache[key] = image
        return image
    }
}

/// Пятна фона «Стекла» на остальных экранах (`MeshBackground`): радиальные градиенты; каждое плывёт и растёт
/// со своим периодом.
struct GlassMeshBlobs: UIViewRepresentable {
    /// Пятно: центр (cx, cy) в координатах макета 390×844, радиусы (rx, ry), период петли, сдвиг влево‑вверх.
    struct Spot: Hashable {
        let color: Color
        let cx: CGFloat
        let cy: CGFloat
        let rx: CGFloat
        let ry: CGFloat
        let period: Double
        let reverse: Bool
    }

    let spots: [Spot]
    let intensity: Double
    let animated: Bool

    func makeUIView(context: Context) -> GlassDriftView { GlassDriftView() }

    func updateUIView(_ view: GlassDriftView, context: Context) {
        let env = context.environment
        let resolved = spots.map { $0.color.resolve(in: env) }
        let key = AnyHashable([AnyHashable(resolved), AnyHashable(spots), AnyHashable(intensity), AnyHashable(animated)])
        view.configure(key: key) { size in
            let scale = min(max(size.width / 390, 1), 2.2)
            let blobs: [GlassDriftView.Blob] = zip(spots, resolved).map { spot, color in
                let layer = CAGradientLayer()
                layer.type = .radial
                // Как EllipticalGradient(…, endRadiusFraction: 0.5): эллипс до краёв рамки.
                layer.startPoint = CGPoint(x: 0.5, y: 0.5)
                layer.endPoint = CGPoint(x: 1, y: 1)
                let alphas: [Double] = [1, 0.84, 0.5, 0.16, 0]
                layer.colors = alphas.map { a -> CGColor in
                    var c = color
                    c.opacity = Float(Double(color.opacity) * a * intensity)
                    return c.cgColor
                }
                layer.locations = [0, 0.35, 0.56, 0.78, 1]
                layer.bounds = CGRect(x: 0, y: 0, width: (spot.rx + 120) * 2 * scale, height: (spot.ry + 120) * 2 * scale)
                layer.position = CGPoint(x: spot.cx / 390 * size.width, y: spot.cy / 844 * size.height)
                var loops: [GlassLoop] = []
                if animated {
                    let shift = CGSize(width: (spot.reverse ? -40 : 40) * scale, height: (spot.reverse ? -22 : 22) * scale)
                    // Как .scaleEffect(1,12).offset(shift): сначала рост от своего центра, потом сдвиг.
                    loops = [
                        GlassLoop(keyPath: "transform.scale", from: 1.0, to: 1.12, duration: spot.period),
                        GlassLoop(keyPath: "transform.translation", from: NSValue(cgSize: .zero), to: NSValue(cgSize: shift), duration: spot.period)
                    ]
                }
                return GlassDriftView.Blob(layer: layer, loops: loops)
            }
            return (blobs, [])
        }
    }
}

// MARK: - Блик‑полоса

/// Косая светлая полоса пробегает по виду слева направо: ждёт `delay`, бежит `duration`, затем (`tail`) стоит за
/// краем — и снова. Полоса шириной `band` от ширины вида, высотой во весь вид, повёрнута на `angle` градусов;
/// её левый край идёт от `from` до `to` (доли ширины). `cornerRadius` — обрезка по скруглённому краю.
struct GlassSweep: UIViewRepresentable {
    let color: Color
    var band: CGFloat = 0.4
    var angle: Double = 18
    var from: CGFloat = -0.6
    var to: CGFloat = 1.3
    let delay: Double
    let duration: Double
    var tail: Double = 0
    var cornerRadius: CGFloat = 0

    func makeUIView(context: Context) -> GlassSweepView { GlassSweepView() }

    func updateUIView(_ view: GlassSweepView, context: Context) {
        let peak = color.resolve(in: context.environment)
        var clear = peak
        clear.opacity = 0
        view.configure(GlassSweepView.Spec(peak: peak, clear: clear, band: band, angle: angle, from: from, to: to,
                                           delay: delay, duration: duration, tail: tail, cornerRadius: cornerRadius))
    }
}

final class GlassSweepView: UIView {
    struct Spec: Equatable {
        let peak: Color.Resolved
        let clear: Color.Resolved
        let band: CGFloat
        let angle: Double
        let from: CGFloat
        let to: CGFloat
        let delay: Double
        let duration: Double
        let tail: Double
        let cornerRadius: CGFloat
    }

    private let stripe = CAGradientLayer()
    private var spec: Spec?
    private var laidOut: CGSize = .zero
    private var foreground: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.masksToBounds = true
        layer.cornerCurve = .continuous
        stripe.startPoint = CGPoint(x: 0, y: 0.5)
        stripe.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(stripe)
        foreground = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ensureRunning() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let foreground { NotificationCenter.default.removeObserver(foreground) }
    }

    func configure(_ new: Spec) {
        guard new != spec else { return }
        spec = new
        layer.cornerRadius = new.cornerRadius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stripe.colors = [new.clear.cgColor, new.peak.cgColor, new.clear.cgColor]
        CATransaction.commit()
        laidOut = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOut, spec != nil else { return }
        laidOut = bounds.size
        place()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        ensureRunning()
    }

    private func ensureRunning() {
        guard window != nil, spec != nil, laidOut != .zero, stripe.animation(forKey: "sweep") == nil else { return }
        startSweep()
    }

    /// Полоса за левым краем (как в покое) и петля пробега.
    private func place() {
        guard let spec else { return }
        let w = bounds.width, h = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stripe.bounds = CGRect(x: 0, y: 0, width: w * spec.band, height: h)
        stripe.position = CGPoint(x: w * spec.band / 2 + w * spec.from, y: h / 2)
        stripe.setAffineTransform(CGAffineTransform(rotationAngle: spec.angle * .pi / 180))
        CATransaction.commit()
        startSweep()
    }

    private func startSweep() {
        guard let spec, window != nil, bounds.width > 0 else { return }
        let w = bounds.width
        let run = CABasicAnimation(keyPath: "position.x")
        run.fromValue = w * spec.band / 2 + w * spec.from
        run.toValue = w * spec.band / 2 + w * spec.to
        run.beginTime = spec.delay
        run.duration = spec.duration
        run.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let cycle = CAAnimationGroup()
        cycle.animations = [run]
        cycle.duration = spec.delay + spec.duration + spec.tail
        cycle.repeatCount = .infinity
        cycle.isRemovedOnCompletion = false
        cycle.beginTime = CACurrentMediaTime()
        stripe.removeAnimation(forKey: "sweep")
        stripe.add(cycle, forKey: "sweep")
    }
}
