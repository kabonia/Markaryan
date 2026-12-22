import SwiftUI
import UIKit

// MARK: - Экран запуска: складной метр складывается в дом

/// Экран запуска «СтройПлан 3D» под значок «Складной метр». Системный экран — ровный фон `LaunchBackground` (жёлтый, при
/// тёмной теме iPhone — графит, как тёмный значок); первый кадр здесь точно такой же, затем появляется сложенный метр и
/// за 1,45 с складывается в дом: звенья поворачиваются в шарнирах. Под ним название и линейка загрузки. Ролик — раз в
/// день (`SplashDay`); в остальные запуски и при «Уменьшении движения» — сразу готовый дом, без ожидания.
struct SplashView: View {
    /// Метр и название на экране; до этого виден один фон.
    let revealed: Bool
    /// Сразу готовый дом, без ролика.
    var still = false
    /// Сколько уже загружено, 0…1 — линейка под названием.
    @State private var progress: Double = 0

    /// Длина складывания, с.
    static let foldLength: Double = 1.45
    /// Сколько показывать живую заставку до перехода в приложение: складывание и миг готового дома.
    static let playTime: Duration = .milliseconds(1750)

    private static let lastKey = "splash.lastPlayed"

    /// Показать живую заставку в этот запуск: первый за день и без «Уменьшения движения».
    static var isDue: Bool {
        guard !UIAccessibility.isReduceMotionEnabled else { return false }
        return SplashDay.isDue(last: UserDefaults.standard.object(forKey: lastKey) as? Date, now: Date())
    }

    static func markPlayed() { UserDefaults.standard.set(Date(), forKey: lastKey) }

    /// Тема в настройках iPhone, а не выбранная в приложении: системный экран запуска красится по ней, и первый кадр
    /// обязан с ним совпасть. Тема приложения стоит у окна, у сцены остаётся своя.
    private static var systemIsDark: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // Сцена ещё не подключилась — до окон приложения действуют настройки iPhone.
        let traits = scenes.first?.traitCollection ?? UITraitCollection.current
        return traits.userInterfaceStyle == .dark
    }

    var body: some View {
        let dark = Self.systemIsDark
        GeometryReader { geo in
            // Ширина дома: крупно на iPhone, на iPad и в альбоме — в меру.
            let base = min(geo.size.width * 0.564, geo.size.height * 0.27, 300)
            ZStack {
                Color("LaunchBackground")
                column(base: base, dark: dark)
                    .opacity(revealed ? 1 : 0)
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.47)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, dark ? .dark : .light)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Brand.name)
        .onAppear { QAPerf.firstFrame("splash") }
        .onChange(of: revealed) { _, shown in
            guard shown, !still else { return }
            withAnimation(.linear(duration: Self.foldLength)) { progress = 1 }
        }
    }

    private func column(base: CGFloat, dark: Bool) -> some View {
        VStack(spacing: 0) {
            RulerHouse(dark: dark, plays: !still, started: revealed)
                .frame(width: base * (1 + FoldingRuler.width), height: base * (FoldingRuler.rise + FoldingRuler.width))
            title(dark: dark).padding(.top, 30)
            SplashRuler(progress: still ? 1 : progress, dark: dark).frame(width: 210, height: 23).padding(.top, 18)
        }
    }

    /// Название: на жёлтом — графитом целиком, на графите «3D» жёлтое.
    private func title(dark: Bool) -> some View {
        let name = Text(Brand.wordmark).foregroundStyle(SplashPalette.ink(dark))
        let mark = Text(verbatim: " 3D").foregroundStyle(SplashPalette.action(dark))
        return (name + mark)
            .font(.system(size: 40, weight: .black)).tracking(-1.6)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 24)
    }
}

/// Цвета экрана запуска. Они не зависят от темы приложения: фон — как у системного экрана запуска.
enum SplashPalette {
    private static let graphite = Color(red: 0.090, green: 0.094, blue: 0.102)   // #17181A
    private static let light = Color(red: 0.961, green: 0.961, blue: 0.949)      // #F5F5F2
    private static let signal = Color(red: 1, green: 0.769, blue: 0)             // #FFC400

    static func ink(_ dark: Bool) -> Color { dark ? light : graphite }
    static func action(_ dark: Bool) -> Color { dark ? signal : graphite }
}

/// Линейка загрузки: деления сверху, полоса снизу. На жёлтом фоне полоса графитовая, на графите — жёлтая.
struct SplashRuler: View, Animatable {
    var progress: Double
    var dark = false
    var animatableData: Double { get { progress } set { progress = newValue } }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .bottomLeading) {
                SplashTicks().fill(SplashPalette.ink(dark))
                Rectangle().fill(SplashPalette.ink(dark).opacity(0.18)).frame(height: 7)
                Rectangle().fill(SplashPalette.action(dark)).frame(width: width * progress, height: 7)
            }
        }
    }
}

/// Десять делений, крайние и среднее — длиннее.
private struct SplashTicks: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = (rect.width - 2) / 10
        for index in 0...10 {
            let tall: CGFloat = index % 5 == 0 ? 13 : 8
            path.addRect(CGRect(x: rect.minX + CGFloat(index) * step, y: rect.minY, width: 2, height: tall))
        }
        return path
    }
}

// MARK: - Метр

private struct RulerHouse: UIViewRepresentable {
    let dark: Bool
    /// Начать со сложенного метра (ролик) или сразу с готового дома.
    let plays: Bool
    let started: Bool

    func makeUIView(context: Context) -> RulerHouseView { RulerHouseView(dark: dark, folded: plays) }

    func updateUIView(_ view: RulerHouseView, context: Context) {
        if started { view.fold() }
    }
}

/// Метр нарисован слоями, а движение отдано системе анимации целиком: она крутит звенья сама, и ролик не дёргается,
/// пока приложение в это время загружается.
final class RulerHouseView: UIView {
    private enum Phase { case folded, house }

    private let dark: Bool
    private var phase: Phase
    /// Складывание попросили раньше, чем у вида появился размер.
    private var waits = false
    private var links: [CALayer] = []
    private var shadows: [CALayer] = []
    /// Шарниры по номеру конца звена (см. `FoldingRuler.Pose.joints`).
    private var rivets: [Int: CALayer] = [:]
    private var builtSize: CGSize = .zero

    /// Кто выше: левая стена, правая стена, правый скат, левый скат, пол — как у настоящего складного метра.
    private static let order: [(link: Int, rivets: [Int])] = [(0, []), (3, []), (2, [3]), (1, [2, 1]), (4, [4, 5])]

    init(dark: Bool, folded: Bool) {
        self.dark = dark
        phase = folded ? .folded : .house
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.size != builtSize else { return }
        builtSize = bounds.size
        build()
        if waits {
            waits = false
            fold()
        }
    }

    /// Сложить метр в дом (один раз).
    func fold() {
        guard phase == .folded else { return }
        guard !links.isEmpty else {
            waits = true
            return
        }
        phase = .house
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(FoldingRuler.pose(at: 1))
        CATransaction.commit()
        animate()
    }

    // MARK: Рисунок

    /// Ширина дома в точках.
    private var base: CGFloat { bounds.width / CGFloat(1 + FoldingRuler.width) }

    private func build() {
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        links = Array(repeating: CALayer(), count: FoldingRuler.lengths.count)
        shadows = links
        rivets = [:]
        for item in Self.order {
            let length = CGFloat(FoldingRuler.lengths[item.link]) * base
            let shadow = shadowLayer(length: length)
            let link = linkLayer(length: length)
            shadows[item.link] = shadow
            links[item.link] = link
            layer.addSublayer(shadow)
            layer.addSublayer(link)
            for joint in item.rivets {
                let rivet = rivetLayer()
                rivets[joint] = rivet
                layer.addSublayer(rivet)
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(FoldingRuler.pose(at: phase == .folded ? 0 : 1))
        CATransaction.commit()
    }

    /// Звено: полоса с круглыми концами и делениями по обоим краям. Ось поворота — в начале звена.
    private func linkLayer(length: CGFloat) -> CALayer {
        let width = CGFloat(FoldingRuler.width) * base
        let size = CGSize(width: length + width, height: width)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            draw(length: length, size: size, in: context.cgContext)
        }
        let link = CALayer()
        link.contents = image.cgImage
        link.bounds = CGRect(origin: .zero, size: size)
        link.anchorPoint = CGPoint(x: width / 2 / size.width, y: 0.5)
        return link
    }

    private func draw(length: CGFloat, size: CGSize, in context: CGContext) {
        // Полточки прозрачного края: у повёрнутого звена граница остаётся гладкой, без зубцов.
        let edge = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
        let body = UIBezierPath(roundedRect: edge, cornerRadius: edge.height / 2)
        context.saveGState()
        body.addClip()
        // Мягкая грань: сверху чуть светлее, снизу темнее.
        let tones: [UIColor] = dark
            ? [Self.color(0xFFD24A), Self.color(0xFCC21A), Self.color(0xF2B300), Self.color(0xC99200)]
            : [Self.color(0x3A3C40), Self.color(0x2A2C2F), Self.color(0x212326), Self.color(0x17181A)]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: tones.map(\.cgColor) as CFArray,
                                     locations: [0, 0.08, 0.9, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        context.restoreGState()
        drawTicks(length: length, size: size, in: context)
    }

    /// Деления: каждое пятое длиннее, каждое десятое — самое длинное.
    private func drawTicks(length: CGFloat, size: CGSize, in context: CGContext) {
        let tick = dark ? Self.color(0x17181A) : Self.color(0xF5F5F0).withAlphaComponent(0.92)
        context.setFillColor(tick.cgColor)
        let step = 0.02 * base
        let count = Int((length - 0.15 * base) / step)
        let start = size.height / 2 + (length - CGFloat(count) * step) / 2
        let edge = 0.0125 * base
        for index in 0...max(count, 0) {
            let place = abs(index - count / 2)
            let tall: CGFloat = (place % 10 == 0 ? 0.058 : place % 5 == 0 ? 0.040 : 0.024) * base
            let thick: CGFloat = (place % 10 == 0 ? 0.0062 : 0.0044) * base
            let x = start + CGFloat(index) * step - thick / 2
            context.fill(CGRect(x: x, y: edge, width: thick, height: tall))
            context.fill(CGRect(x: x, y: size.height - edge - tall, width: thick, height: tall))
        }
    }

    /// Тень звена отдельным слоем: свет не поворачивается вместе с метром, тень всегда падает вниз и вправо.
    private func shadowLayer(length: CGFloat) -> CALayer {
        let width = CGFloat(FoldingRuler.width) * base
        let size = CGSize(width: length + width, height: width)
        let shadow = CALayer()
        shadow.bounds = CGRect(origin: .zero, size: size)
        shadow.anchorPoint = CGPoint(x: width / 2 / size.width, y: 0.5)
        shadow.shadowPath = UIBezierPath(roundedRect: shadow.bounds, cornerRadius: width / 2).cgPath
        shadow.shadowColor = dark ? UIColor.black.cgColor : Self.color(0x5A3700).cgColor
        shadow.shadowOpacity = dark ? 0.6 : 0.42
        shadow.shadowRadius = base * 0.02
        shadow.shadowOffset = .zero
        return shadow
    }

    /// Заклёпка: тёмная шайба, стальная шляпка с круговым бликом и ямка.
    private func rivetLayer() -> CALayer {
        let radius = 0.056 * base
        let washer = disc(radius: radius, color: dark ? Self.color(0x2A2C2F) : Self.color(0x0E0F10))
        let cap = CAGradientLayer()
        cap.type = .conic
        cap.startPoint = CGPoint(x: 0.5, y: 0.5)
        cap.endPoint = CGPoint(x: 1, y: 0.16)
        let tones: [UInt32] = [0xF4F4F2, 0x9A9DA1, 0xD9DADB, 0x7D8084, 0xEDEDEC, 0x94979B, 0xCFD0D2, 0x76797D, 0xF4F4F2]
        cap.colors = tones.map { Self.color($0).cgColor }
        let face = radius * 0.8
        cap.frame = CGRect(x: radius - face, y: radius - face, width: face * 2, height: face * 2)
        cap.cornerRadius = face
        cap.masksToBounds = true
        washer.addSublayer(cap)
        let pit = disc(radius: radius * 0.3, color: Self.color(0x17181A).withAlphaComponent(0.28))
        pit.position = CGPoint(x: radius, y: radius)
        washer.addSublayer(pit)
        return washer
    }

    private func disc(radius: CGFloat, color: UIColor) -> CALayer {
        let disc = CALayer()
        disc.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        disc.cornerRadius = radius
        disc.backgroundColor = color.cgColor
        return disc
    }

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    // MARK: Движение

    private func point(_ joint: FoldingRuler.Point) -> CGPoint {
        CGPoint(x: bounds.midX + CGFloat(joint.x) * base, y: bounds.midY - CGFloat(joint.y) * base)
    }

    private func shadowPoint(_ joint: FoldingRuler.Point) -> CGPoint {
        let point = point(joint)
        return CGPoint(x: point.x + base * 0.017, y: point.y + base * 0.034)
    }

    /// У экрана ось y вниз, поэтому угол — с обратным знаком.
    private func turn(_ degrees: Double) -> CGFloat { CGFloat(-degrees * .pi / 180) }

    private func place(_ pose: FoldingRuler.Pose) {
        for index in links.indices {
            let turned = CGAffineTransform(rotationAngle: turn(pose.angles[index]))
            links[index].setAffineTransform(turned)
            links[index].position = point(pose.joints[index])
            shadows[index].setAffineTransform(turned)
            shadows[index].position = shadowPoint(pose.joints[index])
        }
        for (joint, rivet) in rivets { rivet.position = point(pose.joints[joint]) }
    }

    private func animate() {
        let steps = 96
        let poses = (0...steps).map { FoldingRuler.pose(at: Double($0) / Double(steps)) }
        for index in links.indices {
            let turns: [CGFloat] = poses.map { turn($0.angles[index]) }
            run("transform.rotation.z", turns, on: links[index])
            run("transform.rotation.z", turns, on: shadows[index])
            run("position", poses.map { NSValue(cgPoint: point($0.joints[index])) }, on: links[index])
            run("position", poses.map { NSValue(cgPoint: shadowPoint($0.joints[index])) }, on: shadows[index])
        }
        for (joint, rivet) in rivets {
            run("position", poses.map { NSValue(cgPoint: point($0.joints[joint])) }, on: rivet)
        }
    }

    private func run(_ key: String, _ values: [Any], on target: CALayer) {
        let motion = CAKeyframeAnimation(keyPath: key)
        motion.values = values
        motion.duration = SplashView.foldLength
        target.add(motion, forKey: key)
    }
}
