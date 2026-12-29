import SwiftUI
import UIKit

// MARK: - Экран загрузки: складной метр складывается в дом

/// Ход одного запуска: его видят и первый кадр в окне приложения, и окно поверх (`SplashCurtain`).
@MainActor final class SplashRun: ObservableObject {
    /// Готовый дом без ролика: «Уменьшение движения» и снимки других экранов.
    let still: Bool
    /// Кадр для снимка: доля ролика, на которой всё стоит. nil — обычный запуск.
    let frozen: Double?
    /// Первый кадр на экране — метр складывается.
    @Published private(set) var started = false
    /// Приложение загрузилось: столько секунд полосе до конца.
    @Published private(set) var finish: Double?
    private(set) var tapped = false
    private var rest: Task<Void, Never>?
    private var began: ContinuousClock.Instant?

    init() {
        still = UIAccessibility.isReduceMotionEnabled || ScreenshotMode.active
        frozen = Self.route
    }

    /// Снимки `splash` (середина ролика) и `splash-end` (готовый дом).
    static var route: Double? {
        #if DEBUG
        switch ScreenshotRoute.current {
        case "splash": return 0.55
        case "splash-end": return 1
        default: return nil
        }
        #else
        return nil
        #endif
    }

    func start() {
        began = ContinuousClock.now
        started = true
    }

    private var elapsed: Double {
        guard let began else { return 0 }
        let passed = (ContinuousClock.now - began).components
        return Double(passed.seconds) + Double(passed.attoseconds) / 1e18
    }

    /// Приложение готово: полоса доходит до конца, ролик доигрывает. Касание — сразу дальше.
    func loaded() async {
        let elapsed = elapsed
        finish = SplashPlan.finish(elapsed: elapsed, tapped: tapped, still: still)
        guard !SplashPlan.opens(ready: true, elapsed: elapsed, tapped: tapped, still: still) else { return }
        let left = Task { _ = try? await Task.sleep(for: .seconds(SplashPlan.length - elapsed)) }
        rest = left
        await left.value
    }

    /// Коснулись экрана: приложение готово — открываем, нет — откроем, как только загрузится, не дожидаясь ролика.
    func tap() {
        tapped = true
        rest?.cancel()
    }
}

/// Два мига запуска, которых ждут остальные. Приложение собирается под заставкой по‑настоящему, поэтому «собрано» и «на
/// виду» — не одно и то же.
@MainActor enum AppLaunch {
    /// Главный экран собран, возможно ещё под заставкой: ему уже можно отдавать ссылки и файлы.
    static var built = false
    /// Заставка ушла. В этом процессе её больше не будет: ни при возврате в приложение, ни в новом окне iPad.
    static var done = false

    /// Ссылка или файл пришли раньше главного экрана — дождаться его.
    static func whenBuilt() async { await wait { built } }

    /// Дождаться, пока приложение на виду: для того, что звучит или должно быть увидено с самого начала (Ника слушает, макет
    /// в знакомстве собирается).
    static func shown() async { await wait { done } }

    private static func wait(_ ready: () -> Bool) async {
        while !ready() {
            guard (try? await Task.sleep(for: .milliseconds(15))) != nil else { return }
        }
    }
}

/// Экран загрузки «СтройПлан 3D» под значок «Складной метр» — при каждом холодном запуске. Системный экран (Info.plist,
/// UILaunchScreen) показывает картинку `LaunchMark` — сложенный метр, название и пустую линейку — на фоне `LaunchBackground`
/// (жёлтый, при тёмной теме iPhone — графит). Первый кадр здесь — та же картинка на том же месте, поэтому пустого экрана не
/// бывает и подмены не видно; с неё метр складывается в дом. Пока приложение загружается, линейка под названием заполняется.
struct SplashView: View {
    @ObservedObject var run: SplashRun

    /// Тема в настройках iPhone, а не выбранная в приложении: системный экран запуска красится по ней, и первый кадр
    /// обязан с ним совпасть. Тема приложения стоит у окна, у сцены остаётся своя.
    static var systemIsDark: Bool {
        #if DEBUG
        // Симулятор всегда светлый: вечерний снимок заставки просит маршрут.
        if SplashRun.route != nil { return ScreenshotRoute.evening }
        #endif
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // Сцена ещё не подключилась — до окон приложения действуют настройки iPhone.
        let traits = scenes.first?.traitCollection ?? UITraitCollection.current
        return traits.userInterfaceStyle == .dark
    }

    /// Картинка на iPad крупнее — так же нарисована и сама картинка каталога.
    private static var zoom: CGFloat { UIDevice.current.userInterfaceIdiom == .pad ? CGFloat(LaunchMark.pad) : 1 }

    /// Метр рисует приложение: ролик пошёл, стоит готовый дом или кадр для снимка. До этого — картинка целиком.
    private var draws: Bool { run.started || run.still || run.frozen != nil }

    var body: some View {
        let dark = Self.systemIsDark
        ZStack {
            Color("LaunchBackground")
            GeometryReader { screen in fitted(dark: dark, screen: screen.size) }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, dark ? .dark : .light)
        .contentShape(Rectangle())
        .onTapGesture { run.tap() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Brand.name)
        .onAppear { QAPerf.firstFrame("splash") }
    }

    /// По центру экрана, как её ставит система. В узком окне iPad картинка шире окна — уменьшаем её целиком.
    private func fitted(dark: Bool, screen: CGSize) -> some View {
        let zoom = Self.zoom
        let share: CGFloat = screen.width / (CGFloat(LaunchMark.width) * zoom)
        let fit: CGFloat = min(1, max(share, 0.1))
        return mark(dark: dark, zoom: zoom)
            .scaleEffect(fit)
            .position(x: screen.width / 2, y: screen.height / 2)
    }

    private func mark(dark: Bool, zoom: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            picture(zoom: zoom)
            if draws { house(dark: dark, zoom: zoom) }
            track(dark: dark, zoom: zoom)
        }
        .frame(width: LaunchMark.width * zoom, height: LaunchMark.height * zoom, alignment: .topLeading)
    }

    /// Сама картинка; когда метр рисует приложение, от неё видны только название и линейка.
    private func picture(zoom: CGFloat) -> some View {
        let hidden = draws ? LaunchMark.titleTop * zoom : 0
        return Image("LaunchMark").mask { Rectangle().padding(.top, hidden) }
    }

    private func house(dark: Bool, zoom: CGFloat) -> some View {
        let width = LaunchMark.base * (1 + FoldingRuler.width) * zoom
        let height = LaunchMark.houseHeight * zoom
        return RulerHouse(dark: dark, stands: run.frozen ?? (run.still ? 1 : nil))
            .frame(width: width, height: height)
            .offset(x: (LaunchMark.width * zoom - width) / 2, y: LaunchMark.houseTop * zoom)
    }

    private func track(dark: Bool, zoom: CGFloat) -> some View {
        let width = LaunchMark.trackWidth * zoom
        return SplashTrack(dark: dark, started: run.started, frozen: run.frozen, finish: run.finish)
            .frame(width: width, height: LaunchMark.trackHeight * zoom)
            .offset(x: (LaunchMark.width * zoom - width) / 2, y: LaunchMark.trackTop * zoom)
    }
}

/// Экран загрузки — своим окном поверх всего. Приложение собирается под ним по‑настоящему: ставит шар Ники, открывает
/// знакомство, место из ссылки или уведомления — и ничего из этого не выскакивает поверх ролика.
@MainActor final class SplashCurtain {
    private var window: UIWindow?

    /// Окна поставить некуда (экрана ещё нет) — nil: заставка остаётся обычным видом внутри приложения.
    init?(_ run: SplashRun) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let here = scenes.filter { $0.session.role == .windowApplication }
        // Больше одного окна (iPad восстановил прежние): чьё это — не угадать, обходимся без накладки.
        guard here.count == 1, let scene = here.first else { return nil }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 50)
        window.backgroundColor = .clear
        let host = SplashHost(rootView: SplashView(run: run))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        // VoiceOver не читает то, что собирается под заставкой.
        window.accessibilityViewIsModal = true
        window.isHidden = false
        self.window = window
    }

    /// Снять заставку: под ней уже стоит нужный экран. `opening` — проём дома растёт во весь экран, и человек входит в приложение
    /// сквозь него; иначе заставка растворяется.
    func lift(_ duration: Double, opening: Bool) {
        guard let window else { return }
        self.window = nil
        window.isUserInteractionEnabled = false
        let away = {
            window.isHidden = true
            window.rootViewController = nil
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        if opening, let view = window.rootViewController?.view {
            Self.open(view, then: away)
        } else {
            UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut], animations: { window.alpha = 0 }) { _ in away() }
        }
    }

    private static func open(_ view: UIView, then away: @escaping () -> Void) {
        let zoom = UIDevice.current.userInterfaceIdiom == .pad ? LaunchMark.pad : 1, base = LaunchMark.base * zoom
        // Середина проёма относительно середины экрана: дом на картинке стоит выше.
        let low = (LaunchMark.houseTop + LaunchMark.houseHeight / 2 - LaunchMark.height / 2) * zoom
        let centre = CGPoint(x: view.bounds.midX, y: view.bounds.midY + low)
        func sheet(_ share: CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.addRect(view.bounds.insetBy(dx: -40, dy: -40))
            path.addLines(between: FoldingRuler.opening.map { CGPoint(x: centre.x + $0.x * base * share, y: centre.y - $0.y * base * share) })
            path.closeSubpath()
            return path
        }
        func grown(_ scale: CGFloat) -> CATransform3D {
            CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(0, low, 0), scale, scale, 1), 0, -low, 0)
        }
        let mask = CAShapeLayer()
        mask.fillRule = .evenOdd
        mask.path = sheet(1)
        view.layer.mask = mask
        CATransaction.begin()
        CATransaction.setCompletionBlock(away)
        func run(_ key: String, _ from: Any, _ to: Any, _ time: (from: Double, length: Double), _ curve: CAMediaTimingFunction, on layer: CALayer) {
            let motion = CABasicAnimation(keyPath: key)
            motion.fromValue = from
            motion.toValue = to
            motion.beginTime = CACurrentMediaTime() + time.from
            motion.duration = time.length
            motion.timingFunction = curve
            motion.fillMode = .both
            motion.isRemovedOnCompletion = false
            layer.add(motion, forKey: key)
        }
        run("path", sheet(0.02), sheet(1), (0, 0.24), CAMediaTimingFunction(name: .easeOut), on: mask)
        run("transform", NSValue(caTransform3D: grown(1)), NSValue(caTransform3D: grown(10)), (0.08, 0.56), CAMediaTimingFunction(controlPoints: 0.7, 0, 0.9, 0.4), on: view.layer)
        run("opacity", 1, 0, (0.5, 0.14), CAMediaTimingFunction(name: .linear), on: view.layer)
        CATransaction.commit()
    }
}

/// Часы и связь сверху — в тон заставке, а не теме приложения: она может быть другой.
private final class SplashHost: UIHostingController<SplashView> {
    override var preferredStatusBarStyle: UIStatusBarStyle { SplashView.systemIsDark ? .lightContent : .darkContent }
}

/// Дождаться, что кадр действительно на экране. Работа, начатая сразу в `onAppear` или `.task`, встаёт перед первым
/// кадром: главный поток занят ею, и человек всё это время видит системный экран запуска.
@MainActor final class ScreenFrame: NSObject {
    private var link: CADisplayLink?
    private var left = 2
    private var done: (() -> Void)?

    /// Экрана нет (приложение поднято в фоне) — часы экрана стоят: дольше полсекунды не ждём.
    static func shown() async {
        let frame = ScreenFrame()
        await withCheckedContinuation { (next: CheckedContinuation<Void, Never>) in
            frame.wait { next.resume() }
        }
    }

    private func wait(_ done: @escaping () -> Void) {
        self.done = done
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            self.finish()
        }
    }

    /// Первый такт — перед отправкой кадра, второй — уже после неё.
    @objc private func tick() {
        left -= 1
        if left <= 0 { finish() }
    }

    private func finish() {
        link?.invalidate()
        link = nil
        let ready = done
        done = nil
        ready?()
    }
}

/// Полоса загрузки: на жёлтом фоне графитовая, на графите — жёлтая. Движение отдано системе анимации целиком: полоса идёт,
/// даже пока главный поток собирает первый экран.
private struct SplashTrack: UIViewRepresentable {
    let dark: Bool
    let started: Bool
    let frozen: Double?
    let finish: Double?

    func makeUIView(context: Context) -> SplashTrackView { SplashTrackView(color: UIColor(SplashPalette.action(dark))) }

    func updateUIView(_ view: SplashTrackView, context: Context) {
        view.frozen = frozen
        if started { view.start() }
        if let finish { view.finish(in: finish) }
    }
}

final class SplashTrackView: UIView {
    var frozen: Double? { didSet { if frozen != oldValue { setNeedsLayout() } } }
    private let fill = CALayer()
    private var started: CFTimeInterval?
    private var finished = false
    /// Дальше этого, с, полоса без ответа приложения уже почти не движется.
    private static let span = 20.0

    init(color: UIColor) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        fill.backgroundColor = color.cgColor
        fill.anchorPoint = .zero
        layer.addSublayer(fill)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Ширина известна только здесь: начатое раньше начинаем с того же места.
        if finished { place(1) } else if let frozen { place(frozen) } else if let started { creep(since: started) } else { place(0) }
    }

    func start() {
        guard started == nil else { return }
        started = CACurrentMediaTime()
        setNeedsLayout()
    }

    /// Приложение готово — до конца за `seconds` с того места, где полоса сейчас.
    func finish(in seconds: Double) {
        guard !finished else { return }
        finished = true
        let from = fill.presentation()?.bounds.width ?? fill.bounds.width
        place(1)
        let motion = CABasicAnimation(keyPath: "bounds.size.width")
        motion.fromValue = from
        motion.toValue = bounds.width
        motion.duration = seconds
        motion.timingFunction = CAMediaTimingFunction(name: .linear)
        fill.add(motion, forKey: "load")
    }

    private func place(_ share: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.position = .zero
        fill.bounds = CGRect(x: 0, y: 0, width: bounds.width * CGFloat(share), height: bounds.height)
        CATransaction.commit()
    }

    /// Пока приложение не готово: доли по `SplashPlan.fill`.
    private func creep(since start: CFTimeInterval) {
        guard bounds.width > 0 else { return }
        place(SplashPlan.fill(at: Self.span))
        let count = 200
        let shares: [Double] = (0...count).map { SplashPlan.fill(at: Self.span * Double($0) / Double(count)) }
        let motion = CAKeyframeAnimation(keyPath: "bounds.size.width")
        motion.values = shares.map { bounds.width * CGFloat($0) }
        motion.duration = Self.span
        motion.beginTime = fill.convertTime(start, from: nil)
        fill.add(motion, forKey: "load")
    }
}

/// Цвета экрана запуска. Они не зависят от темы приложения: фон — как у системного экрана запуска.
enum SplashPalette {
    private static let graphite = Color(red: 0.090, green: 0.094, blue: 0.102)   // #17181A
    private static let signal = Color(red: 1, green: 0.769, blue: 0)             // #FFC400

    static func action(_ dark: Bool) -> Color { dark ? signal : graphite }
}

// MARK: - Метр

/// Метр, который складывается в дом; ролик начинается, как только вид получил размер.
private struct RulerHouse: UIViewRepresentable {
    let dark: Bool
    /// Стоит на этой доле ролика и не движется; nil — складывается.
    let stands: Double?

    func makeUIView(context: Context) -> RulerHouseView { RulerHouseView(dark: dark, stands: stands) }
    func updateUIView(_ view: RulerHouseView, context: Context) {}
}

/// Метр нарисован слоями, а движение отдано системе анимации целиком: она крутит звенья сама, и ролик не дёргается,
/// пока приложение в это время загружается.
final class RulerHouseView: UIView {
    private let dark: Bool
    private let stands: Double?
    private var played = false
    private var links: [CALayer] = []
    private var shadows: [CALayer] = []
    /// Шарниры по номеру конца звена (см. `FoldingRuler.Pose.joints`).
    private var rivets: [Int: CALayer] = [:]
    private var builtSize: CGSize = .zero

    /// Кто выше: левая стена, правая стена, правый скат, левый скат, пол — как у настоящего складного метра.
    private static let order: [(link: Int, rivets: [Int])] = [(0, []), (3, []), (2, [3]), (1, [2, 1]), (4, [4, 5])]

    init(dark: Bool, stands: Double?) {
        self.dark = dark
        self.stands = stands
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
        if !played, stands == nil {
            played = true
            animate()
        }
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
        place(FoldingRuler.pose(at: stands ?? 1))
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
        let steps = 120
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
        motion.duration = SplashPlan.length
        target.add(motion, forKey: key)
    }
}
