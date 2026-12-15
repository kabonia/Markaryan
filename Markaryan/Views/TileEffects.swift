import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// «Живые» плитки функций: блик, появление пружинкой, редкий «вздох» одной выделенной плитки, нажатие с наклоном.
// Правила: эффекты никогда не ловят касания (allowsHitTesting(false)), не двигают раскладку (только scale/opacity/
// поворот), не крутятся постоянно. Общие часы — один таймер `TileIdleHighlight` (раз в 6–8 с), и только пока на экране
// есть выделенная плитка или метка «НОВОЕ». «Уменьшение движения» и режим энергосбережения — без «вздохов» и наклона;
// при «Уменьшении движения» ещё и без появления и блика.

// MARK: - Чистая математика (без главного потока)

enum TileFX {
    /// Снимки экрана: застывшая фаза блика 0…1 на всех плитках и метках (nil — живая анимация, без появления).
    nonisolated(unsafe) static var debugGloss: Double?

    /// Плитка в начале появления.
    static let popScale: CGFloat = 0.85
    /// Длительность прохода блика, с.
    static let glossDuration = 0.7

    /// Задержка появления плитки с номером `index` в «волне» (≤ 0,15 с — вся волна укладывается в 0,5 с).
    static func popDelay(_ index: Int) -> Double { min(Double(max(index, 0)) * 0.035, 0.15) }

    /// Прозрачность полосы блика: 0 на краях прохода, 1 посередине.
    static func glossOpacity(_ phase: Double) -> Double {
        guard phase > 0, phase < 1, phase.isFinite else { return 0 }
        return sin(Double.pi * phase)
    }

    /// Сдвиг полосы шириной `band` по плитке шириной `width`: из-за левого края за правый.
    static func glossOffset(phase: Double, width: CGFloat, band: CGFloat) -> CGFloat {
        let p = CGFloat(min(1, max(0, phase.isFinite ? phase : 0)))
        return -band + (width + band * 2) * p
    }

    /// Куда наклонить плитку: точка касания относительно середины, −1…1 по осям. nil — касание не на плитке.
    static func tiltVector(touch: CGPoint, frame: CGRect) -> CGVector? {
        guard frame.width > 1, frame.height > 1, frame.insetBy(dx: -16, dy: -16).contains(touch) else { return nil }
        let dx = (touch.x - frame.midX) / (frame.width / 2)
        let dy = (touch.y - frame.midY) / (frame.height / 2)
        return CGVector(dx: min(1, max(-1, dx)), dy: min(1, max(-1, dy)))
    }

    /// Углы наклона (градусы) вокруг осей x и y: край под пальцем «уходит» от зрителя. У самой середины — без
    /// наклона, только «утопление». Оси постоянные — углы анимируются без рывков.
    static func tiltAngles(_ vector: CGVector, max: Double) -> (x: Double, y: Double) {
        let dx = Double(vector.dx), dy = Double(vector.dy)
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0.12, length.isFinite else { return (0, 0) }
        return (x: -dy * max, y: dx * max)
    }

    /// Пауза до следующего «вздоха»: 6–8 с, слегка неровно, чтобы не было метронома.
    static func idleInterval(_ beat: Int) -> Double { 6 + Double((beat * 7) % 5) * 0.5 }
}

// MARK: - Окружение

private struct TilePressedKey: EnvironmentKey { static let defaultValue = false }
private struct TileFeaturedKey: EnvironmentKey { static let defaultValue = false }
private struct TileScopeKey: EnvironmentKey { static let defaultValue = "" }

extension EnvironmentValues {
    /// Кнопка с плиткой сейчас нажата (ставят `TiltPressStyle`, `PressScaleStyle`) — плитка пускает блик.
    var tilePressed: Bool {
        get { self[TilePressedKey.self] }
        set { self[TilePressedKey.self] = newValue }
    }

    /// Плитка выделена (рекомендованный шаг, «НОВОЕ») — участвует в редких «вздохах».
    var tileFeatured: Bool {
        get { self[TileFeaturedKey.self] }
        set { self[TileFeaturedKey.self] = newValue }
    }

    /// Экран для появления плиток «раз за запуск»: «home», «design», «calc»…
    var tileScope: String {
        get { self[TileScopeKey.self] }
        set { self[TileScopeKey.self] = newValue }
    }
}

extension View {
    /// Выделенная плитка: раз в 6–8 с одна из видимых выделенных плиток «вздыхает» (значок + блик).
    func tileFeatured(_ on: Bool = true) -> some View { environment(\.tileFeatured, on) }

    /// Плитки внутри появляются пружинкой один раз за запуск для этого экрана.
    func tileScope(_ key: String) -> some View { environment(\.tileScope, key) }

    /// Блик по форме кнопки при нажатии (кнопка в `TiltPressStyle` или `PressScaleStyle`).
    func tilePressGloss<S: Shape>(_ shape: S, color: Color = .white, intensity: Double = 0.5) -> some View {
        modifier(TilePressGlossModifier(shape: shape, color: color, intensity: intensity))
    }
}

// MARK: - Появление «раз за запуск»

/// Какие плитки уже появлялись за этот запуск и «волна» появления (номер для поочерёдности). Только главный поток.
enum TilePopRegistry {
    nonisolated(unsafe) private static var firstSeen: [String: Date] = [:]
    nonisolated(unsafe) private static var lastClaim = Date.distantPast
    nonisolated(unsafe) private static var waveIndex = 0
    /// Плитки, появившиеся в одну «волну» в пределах этого окна, анимируются вместе.
    private static let window = 0.6
    /// Больше плиток в волне — остальные сразу на месте (длинные списки).
    private static let maxPerWave = 16

    /// Будет ли плитка появляться (только чтение — для первого кадра).
    static func wouldPop(_ key: String) -> Bool {
        guard TileFX.debugGloss == nil else { return false }
        guard let seen = firstSeen[key] else { return true }
        return Date().timeIntervalSince(seen) < window
    }

    /// Плитка показалась: задержка появления в волне или nil — показать сразу.
    static func claim(_ key: String) -> Double? {
        guard TileFX.debugGloss == nil else { return nil }
        let now = Date()
        if let seen = firstSeen[key], now.timeIntervalSince(seen) >= window { return nil }
        if firstSeen[key] == nil { firstSeen[key] = now }
        if now.timeIntervalSince(lastClaim) > 0.25 { waveIndex = 0 }
        lastClaim = now
        let index = waveIndex
        waveIndex += 1
        return index < maxPerWave ? TileFX.popDelay(index) : nil
    }
}

// MARK: - Блик

/// Светлая косая полоса на фазе `phase` (0…1). Рисуется только во время прохода; касания не ловит.
struct TileGloss: View {
    var phase: Double
    var color: Color = .white
    var intensity: Double = 0.55

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let band = max(18, width * 0.5)
            LinearGradient(stops: [
                Gradient.Stop(color: color.opacity(0), location: 0),
                Gradient.Stop(color: color.opacity(intensity), location: 0.5),
                Gradient.Stop(color: color.opacity(0), location: 1)
            ], startPoint: .leading, endPoint: .trailing)
                .frame(width: band, height: height * 1.8)
                .rotationEffect(.degrees(18))
                .offset(x: TileFX.glossOffset(phase: phase, width: width, band: band), y: -height * 0.4)
                .opacity(TileFX.glossOpacity(phase))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Проход блика по форме при каждой смене `trigger`. В покое ничего не рисует.
struct TileGlossSweep<S: Shape>: ViewModifier {
    let shape: S
    let trigger: Int
    var color: Color = .white
    var intensity: Double = 0.55
    var duration: Double = TileFX.glossDuration

    @ViewBuilder func body(content: Content) -> some View {
        if let frozen = TileFX.debugGloss {
            content.overlay { TileGloss(phase: frozen, color: color, intensity: intensity).clipShape(shape) }
        } else {
            content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, phase in
                view.overlay {
                    if phase > 0.001 && phase < 0.999 {
                        TileGloss(phase: phase, color: color, intensity: intensity).clipShape(shape)
                    }
                }
            } keyframes: { _ in
                KeyframeTrack {
                    MoveKeyframe(0.0)
                    CubicKeyframe(1.0, duration: duration)
                }
            }
        }
    }
}

/// Блик по кнопке при нажатии: смотрит на `tilePressed` из стиля кнопки.
struct TilePressGlossModifier<S: Shape>: ViewModifier {
    let shape: S
    var color: Color = .white
    var intensity: Double = 0.5
    @Environment(\.tilePressed) private var pressed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = 0

    func body(content: Content) -> some View {
        content
            .modifier(TileGlossSweep(shape: shape, trigger: sweep, color: color, intensity: intensity))
            .onChange(of: pressed) { _, now in
                if now && !reduceMotion { sweep += 1 }
            }
    }
}

// MARK: - Редкий «вздох» одной плитки (общие часы)

/// Один таймер на всё приложение: раз в 6–8 с выбирает ОДНУ видимую выделенную плитку или метку «НОВОЕ»
/// (по кругу). Таймер живёт, только пока такие плитки/метки на экране. Не тикает при
/// «Уменьшении движения», энергосбережении и в фоне.
@MainActor final class TileIdleHighlight: ObservableObject {
    static let shared = TileIdleHighlight()

    struct Beat: Equatable {
        var target: UUID?
        var count: Int
    }

    @Published private(set) var beat = Beat(target: nil, count: 0)
    private var tiles: [UUID] = []
    private var badges: Set<UUID> = []
    private var timer: Timer?
    private var cursor = 0

    func register(_ id: UUID, tile: Bool) {
        if tile {
            if !tiles.contains(id) { tiles.append(id) }
        } else {
            badges.insert(id)
        }
        reschedule()
    }

    func unregister(_ id: UUID) {
        tiles.removeAll { $0 == id }
        badges.remove(id)
        reschedule()
    }

    static var idleAllowed: Bool {
        !UIAccessibility.isReduceMotionEnabled
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && UIApplication.shared.applicationState == .active
            && TileFX.debugGloss == nil
    }

    private func reschedule() {
        if tiles.isEmpty && badges.isEmpty {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let next = Timer(timeInterval: TileFX.idleInterval(beat.count), repeats: false) { [weak self] _ in
                Task { @MainActor in self?.fire() }
            }
            next.tolerance = 0.5
            RunLoop.main.add(next, forMode: .common)
            timer = next
        }
    }

    private func fire() {
        timer = nil
        if Self.idleAllowed {
            var target: UUID?
            if !tiles.isEmpty {
                cursor = (cursor + 1) % tiles.count
                target = tiles[cursor]
            }
            beat = Beat(target: target, count: beat.count + 1)
        }
        reschedule()
    }
}

/// Подписка на общие часы: плитка (`tile: true`) реагирует, только когда выбрана она; метка — на каждый удар.
struct TileIdleBeatModifier: ViewModifier {
    let tile: Bool
    /// false — без подписки и регистрации (обычные плитки в длинных списках ничего не стоят).
    var active = true
    let onBeat: () -> Void
    @State private var id = UUID()
    @State private var handled: Int?

    @ViewBuilder func body(content: Content) -> some View {
        if active {
            subscribed(content)
        } else {
            content
        }
    }

    private func subscribed(_ content: Content) -> some View {
        content
            .onAppear { TileIdleHighlight.shared.register(id, tile: tile) }
            .onDisappear { TileIdleHighlight.shared.unregister(id) }
            .onReceive(TileIdleHighlight.shared.$beat) { beat in
                // Первое значение при подписке — только отметка, без эффекта.
                guard let last = handled else { handled = beat.count; return }
                guard beat.count != last else { return }
                handled = beat.count
                if !tile || beat.target == id { onBeat() }
            }
    }
}

// MARK: - Метка «НОВОЕ» с мягким бликом

/// Маленькая изумрудная метка («НОВОЕ», «ИИ»): градиент акцента, белый текст; блик пробегает при появлении и
/// на общих часах, когда очередь дошла до неё.
struct TileBadge: View {
    let title: String
    var size: CGFloat = 9
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = 0

    init(_ title: String, size: CGFloat = 9) {
        self.title = title
        self.size = size
    }

    var body: some View {
        Text(title.tr)
            .font(.system(size: size, weight: .heavy)).tracking(0.6)
            .foregroundStyle(Color.white)
            .padding(.horizontal, size * 0.7).padding(.vertical, size * 0.34)
            .background {
                Capsule().fill(Theme.accentGradient)
                    .shadow(color: Theme.accent.opacity(0.28), radius: 3, x: 0, y: 2)
            }
            .modifier(TileGlossSweep(shape: Capsule(), trigger: sweep, intensity: 0.7, duration: 0.9))
            .fixedSize()
            // Метки — в общей очереди с выделенными плитками: за один «удар» оживает что‑то одно на экране
            // (в списках с несколькими метками они не мигают хором).
            .modifier(TileIdleBeatModifier(tile: true) { if !reduceMotion { sweep += 1 } })
            .task {
                guard !reduceMotion, TileFX.debugGloss == nil else { return }
                try? await Task.sleep(nanoseconds: 550_000_000)
                if !Task.isCancelled { sweep += 1 }
            }
    }
}

// MARK: - Нажатие с наклоном к пальцу

/// Где палец коснулся экрана в последний раз (координаты окна = `.global`). Распознаватель на окне сразу
/// «проваливается»: ничего не задерживает и не отменяет — кнопки, прокрутка и жесты работают как раньше.
@MainActor enum TileTouchTracker {
    private static var point: CGPoint?
    private static var time: TimeInterval = 0
    private static var windows = Set<ObjectIdentifier>()

    static func installIfNeeded() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where !windows.contains(ObjectIdentifier(window)) {
                windows.insert(ObjectIdentifier(window))
                let recognizer = TileTouchDownRecognizer(target: nil, action: nil)
                recognizer.cancelsTouchesInView = false
                recognizer.delaysTouchesBegan = false
                recognizer.delaysTouchesEnded = false
                window.addGestureRecognizer(recognizer)
            }
        }
    }

    static func note(_ location: CGPoint, at timestamp: TimeInterval) {
        point = location
        time = timestamp
    }

    /// Последнее касание, если оно было меньше секунды назад.
    static func recentTouch() -> CGPoint? {
        guard let point, ProcessInfo.processInfo.systemUptime - time < 1 else { return nil }
        return point
    }
}

/// Только запоминает точку касания и сразу отказывается — никогда не мешает другим жестам.
final class TileTouchDownRecognizer: UIGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first {
            TileTouchTracker.note(touch.location(in: nil), at: touch.timestamp)
        }
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// Нажатие плитки: «утопление» 0.96, лёгкий 3D‑наклон к пальцу и блик по плитке внутри (через `tilePressed`).
/// Только `configuration.isPressed` — своих жестов нет, кнопка срабатывает с первого касания.
/// `haptic` — лёгкий отклик при нажатии (для `NavigationLink`; у `Button` отклик обычно в действии).
struct TiltPressStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    var maxTilt: Double = 7
    var haptic = false

    func makeBody(configuration: Configuration) -> some View {
        TiltPressBody(configuration: configuration, scale: scale, maxTilt: maxTilt, haptic: haptic)
    }
}

extension ButtonStyle where Self == TiltPressStyle {
    /// `.buttonStyle(.tiltPress)` — плитки функций.
    static var tiltPress: TiltPressStyle { TiltPressStyle() }
}

private struct TiltPressBody: View {
    let configuration: ButtonStyleConfiguration
    let scale: CGFloat
    let maxTilt: Double
    let haptic: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tilt = CGVector.zero

    var body: some View {
        let pressed = configuration.isPressed
        let canTilt = maxTilt > 0 && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
        let angles = pressed && canTilt ? TileFX.tiltAngles(tilt, max: maxTilt) : (x: 0.0, y: 0.0)
        configuration.label
            .environment(\.tilePressed, pressed)
            .scaleEffect(pressed ? scale : 1)
            .rotation3DEffect(.degrees(angles.x), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .rotation3DEffect(.degrees(angles.y), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .brightness(pressed ? -0.012 : 0)
            .background {
                if pressed && canTilt {
                    TiltProbe { tilt = $0 }
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: pressed)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: tilt)
            .onAppear { if maxTilt > 0 { TileTouchTracker.installIfNeeded() } }
            .onChange(of: pressed) { _, now in
                if now && haptic { Haptics.tap() }
                // Следующее нажатие не должно стартовать с наклона прошлого касания.
                if !now { tilt = .zero }
            }
    }
}

/// Живёт только пока кнопка нажата: узнаёт кадр кнопки и точку касания, отдаёт вектор наклона.
private struct TiltProbe: View {
    let onVector: (CGVector) -> Void

    var body: some View {
        GeometryReader { geo in
            Color.clear.onAppear {
                let frame = geo.frame(in: .global)
                let vector = TileTouchTracker.recentTouch().flatMap { TileFX.tiltVector(touch: $0, frame: frame) }
                onVector(vector ?? .zero)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Снимок «tiles-wow»: сетка плиток с застывшим бликом

/// Экран для снимков: плитки «Нового проекта», строки инструментов, метки и кнопки героя — блик застыл
/// посередине прохода (`TileFX.debugGloss`).
struct TilesWowShowcase: View {
    private let tiles: [(String, String, IconPalette, String, String)] = [
        ("Скан лидаром", "viewfinder", .blue, "2 мин", "точный план"),
        ("Нарисовать план", "pencil.and.ruler", .orange, "Пальцем", "стены и окна"),
        ("Дизайн по фото", "photo.artframe", .violet, "1 фото", "новый стиль"),
        ("Готовый шаблон", "square.grid.2x2.fill", .green, "Смета", "по площади"),
        ("Смета по документам", "doc.text.magnifyingglass", .teal, "PDF, DWG", "объёмы и цены"),
        ("Макет дома снаружи", "house.lodge.fill", .amber, "Обход", "стены и крыша"),
        ("Размеры по фото", "camera.aperture", .pink, "Без лидара", "любой iPhone"),
        ("AR‑рулетка", "ruler", .slate, "Камерой", "длина и площадь")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SectionHeader("Новый проект")
                LazyVGrid(columns: AdaptiveGrid.quad, spacing: 10) {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { index, tile in
                        IconTileButton(tile.0, symbol: tile.1, palette: tile.2, lead: tile.3, caption: tile.4,
                                       featured: index == 0, badge: index == 5 ? "НОВОЕ" : nil) {}
                    }
                }
                SectionHeader("Инструменты")
                VStack(spacing: 0) {
                    HomeToolRow(icon: "rotate.3d", title: "Скан предметов и участка", text: "3D‑копия предмета, кучи или двора: замеры пальцем, объём кучи и стоимость вывоза, показ в комнате через камеру.", accent: Theme.sky, badge: "НОВОЕ", palette: .blue)
                    HomeToolRow(icon: "checkmark.seal.fill", title: "Приёмка ремонта", text: "iPhone Pro проверяет ровность стен и пола по нормам, ИИ находит дефекты — готовый акт.", accent: Theme.orange, badge: "НОВОЕ", palette: .green, last: true)
                }
                .softCard()
                HStack(spacing: 10) {
                    HeroButton("Прогулка", icon: "figure.walk", primary: true) {}
                    HeroButton("3D", icon: "cube") {}
                }
                .padding(14)
                .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                PrimaryButton(title: "Открыть в редакторе", icon: "pencil") {}
            }
            .padding(20)
        }
        .tileScope("tiles-wow")
        .screenBackground()
    }
}
