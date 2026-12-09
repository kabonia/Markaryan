import SwiftUI
import UIKit

// «Вау»‑эффекты внутри приложения: короткие (≤ 0,9 с), 60 к/с, никогда не держат касания.
// При «Уменьшении движения» — простые появления без сдвигов, полётов и пружин.
// Кривые и расписания — в Core/WowMath.swift (с тестами).

// MARK: - Появление блоков «по запуску»

/// Время первого показа экрана за запуск: блоки поднимаются только при первом появлении,
/// при возврате на экран — сразу на месте. Только главный поток.
enum WowLaunch {
    nonisolated(unsafe) private static var starts: [String: Date] = [:]
    /// Снимки экрана: застывшее мгновение появления (с от начала), nil — живая анимация.
    nonisolated(unsafe) static var debugFreeze: Double?

    static func willAnimate(_ key: String) -> Bool {
        WowMath.shouldAnimate(firstStart: starts[key], now: Date())
    }

    static func register(_ key: String) {
        if starts[key] == nil { starts[key] = Date() }
    }
}

/// Блок поднимается снизу и проявляется; номер `index` — место в очереди (шаг 0,06 с, не больше 0,4 с).
struct WowRiseModifier: ViewModifier {
    let index: Int
    let key: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Bool

    init(index: Int, key: String) {
        self.index = index
        self.key = key
        _shown = State(initialValue: !WowLaunch.willAnimate(key))
    }

    private var delay: Double { WowMath.stagger(index, step: 0.06) }

    private var progress: Double {
        if let freeze = WowLaunch.debugFreeze {
            return WowMath.easeOutCubic(WowMath.local(freeze, start: delay, duration: 0.5))
        }
        return shown ? 1 : 0
    }

    func body(content: Content) -> some View {
        let p = progress
        let lift = reduceMotion ? 0 : CGFloat(1 - p) * 18
        return content
            .opacity(p)
            .offset(y: lift)
            .scaleEffect(reduceMotion ? 1 : 0.985 + 0.015 * CGFloat(p), anchor: .top)
            .onAppear(perform: appear)
    }

    private func appear() {
        guard !shown else { return }
        WowLaunch.register(key)
        let animation: Animation = reduceMotion
            ? .easeOut(duration: 0.25).delay(delay * 0.5)
            : .spring(response: 0.5, dampingFraction: 0.86).delay(delay)
        withAnimation(animation) { shown = true }
    }
}

// MARK: - Блик по метке

/// Мягкий светлый блик пробегает по метке раз в несколько секунд (первый — через полсекунды).
struct WowShimmerModifier: ViewModifier {
    var period: Double = 3.4
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .overlay { if !reduceMotion { band.mask(content).allowsHitTesting(false) } }
            .onAppear {
                guard !reduceMotion else { return }
                let sweep = Animation.easeInOut(duration: 0.9).delay(max(0.5, period - 0.9)).repeatForever(autoreverses: false)
                withAnimation(sweep) { phase = 1 }
            }
    }

    private var band: some View {
        GeometryReader { geo in
            let width = max(24, geo.size.width * 0.55)
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.7), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                .frame(width: width)
                .rotationEffect(.degrees(14))
                .offset(x: -width + (geo.size.width + width * 2) * phase)
                .blendMode(.plusLighter)
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Поочерёдный подъём блока при первом показе экрана за запуск: `.wowRise(index: 2)`.
    func wowRise(index: Int, key: String = "home") -> some View { modifier(WowRiseModifier(index: index, key: key)) }

    /// Пробегающий блик (метка «Пример», бейджи).
    func wowShimmer(period: Double = 3.4) -> some View { modifier(WowShimmerModifier(period: period)) }

    /// Карточка каталога — откуда полетит миниатюра (кадр запоминается по ключу).
    func wowFlySource(_ key: String) -> some View { modifier(WowFlySourceModifier(key: key)) }
}

// MARK: - Медленный наезд на фото героя

/// Фото героя: при появлении «садится» (1.12 → 1 за 0,9 с), затем очень медленно дышит (Ken Burns, 14 с)
/// и смещается при прокрутке (параллакс).
struct WowKenBurns: View {
    let image: Image
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false
    @State private var drift = false

    var body: some View {
        image.resizable().scaledToFill()
            .scaleEffect(settled || reduceMotion ? 1 : 1.12)
            .scaleEffect(drift ? 1.06 : 1)
            .offset(x: drift ? -10 : 0, y: drift ? -6 : 0)
            .scrollTransition(.interactive) { content, phase in
                content
                    .scaleEffect(1 + abs(phase.value) * 0.06)
                    .offset(y: phase.value * 18)
            }
            .onAppear(perform: start)
            .accessibilityHidden(true)
    }

    private func start() {
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.9)) { settled = true }
        withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) { drift = true }
    }
}

@MainActor enum WowAssets {
    /// Прозрачная картинка 1×1: карточка героя рисует подписи и кнопки, а фото с наездом лежит под ней.
    static let clear: Image = {
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in }
        return Image(uiImage: image)
    }()
}

// MARK: - Полёт предмета из каталога на план

/// Полёты миниатюр каталога: откуда (кадр карточки) и куда (точка предмета в 3D или середина сцены).
@MainActor final class WowFly: ObservableObject {
    static let shared = WowFly()

    struct Flight: Identifiable, Equatable {
        let id = UUID()
        let symbol: String
        let from: CGRect
        let to: CGPoint
    }

    /// Полёт миниатюры, с.
    static let duration = 0.45
    /// Задержка падения предмета в 3D — он «принимает» миниатюру.
    static let dropDelay = 0.3

    @Published private(set) var flights: [Flight] = []
    private var sources: [String: CGRect] = [:]
    /// Середина сцены в глобальных координатах — если точку предмета не узнать (2D, предмет за кадром).
    var fallbackTarget: CGPoint = .zero

    func noteSource(_ key: String, frame: CGRect) {
        guard frame.width > 1, frame.height > 1 else { return }
        sources[key] = frame
    }

    /// Можно ли лететь от этой карточки (кадр известен, движение не уменьшено).
    func canFly(_ key: String) -> Bool { sources[key] != nil && !UIAccessibility.isReduceMotionEnabled }

    func launch(symbol: String, from key: String, to point: CGPoint?) {
        guard let from = sources[key], !UIAccessibility.isReduceMotionEnabled else { return }
        let target = point ?? fallbackTarget
        guard target != .zero else { return }
        let flight = Flight(symbol: symbol, from: from, to: target)
        flights.append(flight)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((Self.dropDelay + 0.3) * 1_000_000_000))
            Haptics.tap()
            try? await Task.sleep(nanoseconds: 200_000_000)
            self?.flights.removeAll { $0.id == flight.id }
        }
    }
}

struct WowFlySourceModifier: ViewModifier {
    let key: String

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { WowFly.shared.noteSource(key, frame: geo.frame(in: .global)) }
                    .onChange(of: geo.frame(in: .global)) { _, frame in WowFly.shared.noteSource(key, frame: frame) }
            }
        }
    }
}

/// Слой полётов поверх сцены студии: касания проходят насквозь.
struct WowFlyLayer: View {
    @ObservedObject private var fly = WowFly.shared

    var body: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .global)
            ZStack(alignment: .topLeading) {
                ForEach(fly.flights) { flight in
                    WowFlyingThumb(flight: flight, origin: frame.origin)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .onAppear { WowFly.shared.fallbackTarget = CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.4) }
            .onChange(of: frame) { _, f in WowFly.shared.fallbackTarget = CGPoint(x: f.midX, y: f.minY + f.height * 0.4) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Миниатюра в полёте: дуга от карточки к точке, уменьшается и тает в конце.
private struct WowFlyingThumb: View {
    let flight: WowFly.Flight
    let origin: CGPoint
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { context in
            let t = WowMath.local(context.date.timeIntervalSince(start), start: 0, duration: WowFly.duration)
            thumb(t)
        }
    }

    private func thumb(_ t: Double) -> some View {
        let k = CGFloat(WowMath.cameraBlend(t))
        let a = CGPoint(x: flight.from.midX - origin.x, y: flight.from.midY - origin.y)
        let b = CGPoint(x: flight.to.x - origin.x, y: flight.to.y - origin.y)
        let arc = CGFloat(sin(Double.pi * t)) * min(120, abs(b.x - a.x) * 0.25 + 50)
        let side = min(96, max(48, flight.from.width))
        let size = side * (1 - 0.55 * k)
        return thumbFace(size)
            .opacity(t < 0.82 ? 1 : max(0, 1 - (t - 0.82) / 0.18))
            .position(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k - arc)
    }

    private func thumbFace(_ size: CGFloat) -> some View {
        Image(systemName: flight.symbol)
            .font(.system(size: size * 0.42, weight: .regular))
            .foregroundStyle(Theme.inkSecondary)
            .frame(width: size, height: size)
            .background(Color.white, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(Theme.accent.opacity(0.55), lineWidth: 1.5))
            .shadow(color: Theme.raisedShadow, radius: 14, y: 10)
    }
}

// MARK: - Проверка скана: стены рисуются и выпрямляются, галочки на углах, колонны «выпрыгивают»

/// Поверх `ScanReviewPlan` (тот же кадр и вписывание): изумрудная линия обегает контур и выпрямляется
/// из «как снял iPhone» в ровный, на углах по очереди ставятся галочки, колонны и пилоны появляются пружинкой.
/// Касания проходят насквозь; всё укладывается в 0,9 с. Галочки на углах остаются. Детали помещения (короба, балки,
/// ступени, розетки…) приходят позже — когда найдутся, каждая вспыхивает на своём месте.
struct WowScanReveal: View {
    let plan: FloorPlan
    let rawOutline: [PlanPoint]
    /// Контур уже выровнен (идёт поиск колонн или готово) — пора показывать.
    let ready: Bool
    /// Снимки экрана: застывшее мгновение (с), nil — живая анимация.
    nonisolated(unsafe) static var debugFreeze: Double?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?
    @State private var done = false
    /// Когда появились найденные детали помещения (вспышка на 0,9 с).
    @State private var featuresStart: Date?

    var body: some View {
        GeometryReader { geo in
            let outline = plan.outline
            let fit = ScanReviewPlan.Fit(points: outline + rawOutline + plan.columns.flatMap(\.footprint), size: geo.size)
            layer(fit: fit, outline: outline)
            if let featuresStart {
                let features = plan.features
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSince(featuresStart)
                    Canvas { canvas, _ in Self.drawFeatures(&canvas, t: t, fit: fit, features: features) }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { if ready { begin() } }
        .onChange(of: ready) { _, now in if now { begin() } }
        .onChange(of: plan.features.count) { old, now in if old == 0, now > 0 { flashFeatures() } }
    }

    private func flashFeatures() {
        guard !reduceMotion, Self.debugFreeze == nil else { return }
        let now = Date()
        featuresStart = now
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((WowMath.maxDuration + 0.1) * 1_000_000_000))
            if featuresStart == now { featuresStart = nil }
        }
    }

    @ViewBuilder private func layer(fit: ScanReviewPlan.Fit, outline: [PlanPoint]) -> some View {
        if let freeze = Self.debugFreeze {
            drawing(at: freeze, fit: fit, outline: outline)
        } else if done {
            drawing(at: WowMath.maxDuration, fit: fit, outline: outline).transition(.opacity)
        } else if let start {
            TimelineView(.animation) { context in
                drawing(at: context.date.timeIntervalSince(start), fit: fit, outline: outline)
            }
        }
    }

    private func begin() {
        guard start == nil, !done else { return }
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.3)) { done = true }
            return
        }
        start = Date()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((WowMath.maxDuration + 0.05) * 1_000_000_000))
            done = true
        }
    }

    private func drawing(at t: Double, fit: ScanReviewPlan.Fit, outline: [PlanPoint]) -> some View {
        let raw = rawOutline
        let columns = plan.columns
        return Canvas { context, _ in
            guard outline.count >= 3 else { return }
            Self.drawPen(&context, t: t, fit: fit, outline: outline, raw: raw)
            Self.drawColumns(&context, t: t, fit: fit, columns: columns)
            Self.drawTicks(&context, t: t, fit: fit, outline: outline)
        }
    }

    // MARK: Рисование (чистые функции от времени)

    nonisolated private static func drawPen(_ context: inout GraphicsContext, t: Double, fit: ScanReviewPlan.Fit, outline: [PlanPoint], raw: [PlanPoint]) {
        let fade = 1 - WowMath.local(t, start: 0.6, duration: 0.3)
        guard fade > 0 else { return }
        let drawn = WowMath.easeInOutCubic(WowMath.local(t, start: 0, duration: 0.55))
        let snap = WowMath.easeOutCubic(WowMath.local(t, start: 0.1, duration: 0.45))
        let from = raw.map { SIMD2<Double>($0.x, $0.y) }
        let to = outline.map { SIMD2<Double>($0.x, $0.y) }
        let points = WowMath.morph(from: from, to: to, t: snap).map { PlanPoint(x: $0.x, y: $0.y) }
        let full = fit.path(points)
        let pen = full.trimmedPath(from: 0, to: CGFloat(drawn))
        let accent = Theme.accent.opacity(fade)
        context.stroke(pen, with: .color(Theme.mint.opacity(0.35 * fade)), style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
        context.stroke(pen, with: .color(accent), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        if drawn < 1, let tip = pen.currentPoint {
            let r: CGFloat = 6
            context.fill(Path(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)), with: .color(.white))
            context.stroke(Path(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)), with: .color(Theme.accent), lineWidth: 2.5)
        }
    }

    nonisolated private static func drawColumns(_ context: inout GraphicsContext, t: Double, fit: ScanReviewPlan.Fit, columns: [PlanColumn]) {
        for (index, column) in columns.enumerated() {
            let begin = 0.45 + WowMath.stagger(index, step: 0.07, cap: 0.2)
            let local = WowMath.local(t, start: begin, duration: 0.25)
            guard local > 0 else { continue }
            let fade = 1 - WowMath.local(t, start: begin + 0.25, duration: 0.15)
            guard fade > 0 else { continue }
            let s = CGFloat(WowMath.easeOutBack(local, overshoot: 2.2))
            let c = fit(column.center)
            let grow = CGAffineTransform(translationX: c.x, y: c.y).scaledBy(x: s, y: s).translatedBy(x: -c.x, y: -c.y)
            let shape = fit.path(column.footprint).applying(grow)
            context.fill(shape, with: .color(Theme.accent.opacity(fade)))
            context.stroke(shape, with: .color(Theme.mint.opacity(0.6 * fade)), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
        }
    }

    /// Детали вспыхивают по очереди: контур детали в настоящем размере пружинкой и изумрудное кольцо (мелкие — розетки,
    /// точки света — видны по кольцу), затем гаснут — остаются знаки плана под ними.
    nonisolated private static func drawFeatures(_ context: inout GraphicsContext, t: Double, fit: ScanReviewPlan.Fit, features: [PlanFeature]) {
        for (index, feature) in features.enumerated() {
            guard let rect = PlanFeatureShape.rect(feature) else { continue }
            let begin = WowMath.stagger(index, step: 0.05, cap: 0.4)
            let local = WowMath.local(t, start: begin, duration: 0.25)
            guard local > 0 else { continue }
            let fade = 1 - WowMath.local(t, start: begin + 0.25, duration: 0.2)
            guard fade > 0 else { continue }
            let s = CGFloat(WowMath.easeOutBack(local, overshoot: 2.2))
            let c = fit(rect.center)
            let grow = CGAffineTransform(translationX: c.x, y: c.y).scaledBy(x: s, y: s).translatedBy(x: -c.x, y: -c.y)
            let shape = fit.path(rect.corners).applying(grow)
            context.fill(shape, with: .color(Theme.accent.opacity(0.85 * fade)))
            let r = 10 * s
            context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                           with: .color(Theme.mint.opacity(0.7 * fade)), lineWidth: 3)
        }
    }

    nonisolated private static func drawTicks(_ context: inout GraphicsContext, t: Double, fit: ScanReviewPlan.Fit, outline: [PlanPoint]) {
        let times = WowMath.tickTimes(count: outline.count, start: 0.35, end: 0.72)
        for (corner, begin) in zip(outline, times) {
            let local = WowMath.local(t, start: begin, duration: 0.16)
            guard local > 0 else { continue }
            let s = CGFloat(WowMath.easeOutBack(local, overshoot: 2.4))
            let p = fit(corner)
            let r = 9 * s
            let disc = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            context.fill(disc, with: .color(Theme.accent))
            context.stroke(disc, with: .color(.white), lineWidth: 2)
            var check = Path()
            check.move(to: CGPoint(x: p.x - r * 0.42, y: p.y + r * 0.02))
            check.addLine(to: CGPoint(x: p.x - r * 0.1, y: p.y + r * 0.34))
            check.addLine(to: CGPoint(x: p.x + r * 0.45, y: p.y - r * 0.3))
            let tick = check.trimmedPath(from: 0, to: CGFloat(WowMath.local(t, start: begin + 0.05, duration: 0.12)))
            context.stroke(tick, with: .color(.white), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - Демо для снимков экрана и видео

/// Студия на примере: открывается в 2D и через мгновение сама переходит в 3D — видно камеру «сверху → в перспективу»
/// и подъём стен.
struct WowStudioDemo: View {
    var body: some View {
        let demo = StudioDemo.project()
        let first = demo.plans.first
        ProStudioView(plans: demo.plans, focus: first.map { ($0.id, nil) }, title: demo.title, house: demo.house,
                      startOutside: false, persist: false, startMode: .plan, isDemo: true) { studio in
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { studio.mode = .inside }
        }
    }
}
