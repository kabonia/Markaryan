import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// Отклик плиток на касание: лёгкое «утопление» и наклон к пальцу. Бликов и «вздохов» в виде «Площадка» нет — живыми
// остаются ролики функций. Правила: эффекты никогда не ловят касания (allowsHitTesting(false)), не двигают раскладку.
// «Уменьшение движения» и энергосбережение — без наклона.

// MARK: - Чистая математика (без главного потока)

enum TileFX {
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
}

// MARK: - Окружение

private struct TilePressedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Кнопка с плиткой сейчас нажата (ставят `TiltPressStyle`, `PressScaleStyle`).
    var tilePressed: Bool {
        get { self[TilePressedKey.self] }
        set { self[TilePressedKey.self] = newValue }
    }
}

extension View {
    // «Вздохи», появление пружинкой и блик прежнего вида убраны: эти три вызова ничего не меняют и оставлены, чтобы
    // старые экраны собирались. В новом коде их не ставьте.
    func tileFeatured(_ on: Bool = true) -> some View { self }
    func tileScope(_ key: String) -> some View { self }
    func tilePressGloss<S: Shape>(_ shape: S, color: Color = .white, intensity: Double = 0.5) -> some View { self }
}

// MARK: - Метка «Новое»

/// Маленькая жёлтая метка в углу плитки («Новое», «ИИ»): чёрный текст 13, без бликов. `size` оставлен для старых вызовов.
struct TileBadge: View {
    let title: String
    var size: CGFloat = 13

    init(_ title: String, size: CGFloat = 13) {
        self.title = title
        self.size = size
    }

    var body: some View { MaketTag(title, kind: .action) }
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

/// Нажатие плитки: «утопление» 0.96 и лёгкий 3D‑наклон к пальцу.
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

// MARK: - Снимок «tiles-wow»: общие детали вида на одном экране

/// Экран для снимков: плитки, строки, метки, линейка, тёмная карточка и кнопки вида «Площадка».
struct TilesWowShowcase: View {
    private let tiles: [(String, String, String, String)] = [
        ("Скан комнаты", "viewfinder", "2 мин", "точный план"),
        ("Нарисовать план", "pencil.and.ruler", "Пальцем", "стены и окна"),
        ("Дизайн по фото", "photo.artframe", "1 фото", "новый стиль"),
        ("Готовый шаблон", "square.grid.2x2.fill", "Смета", "по площади"),
        ("Смета по документам", "doc.text.magnifyingglass", "PDF, DWG", "объёмы и цены"),
        ("Рулетка", "ruler", "Камерой", "длина и площадь")
    ]
    @State private var mode = "3d"
    @State private var on = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Новый проект", note: "6")
                LazyVGrid(columns: AdaptiveGrid.quad, spacing: 10) {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { index, tile in
                        IconTileButton(tile.0, symbol: tile.1, lead: tile.2, caption: tile.3, badge: index == 2 ? "ИИ" : nil) {}
                    }
                }
                hero
                PillSegmented(selection: $mode, segments: [PillSegment("2D", value: "2d"), PillSegment("3D", value: "3d"),
                                                           PillSegment("Снаружи", value: "out")], style: .neutral)
                VStack(spacing: 0) {
                    MaketActionRow(symbol: "sparkles", title: "Рендер", detail: "картинка, похожая на фото", value: "4 кредита",
                                   valueKind: .assistant, separator: true, clip: "render") {}
                    MaketActionRow(symbol: "gearshape", title: "Настройки", detail: "строка без ролика") {}
                    Toggle(isOn: $on) { Text("Уведомления").font(.headline) }.padding(.vertical, 12)
                }
                .padding(.horizontal, 14)
                .softCard()
                HStack(spacing: 8) { MaketPriceTag(credits: nil); MaketPriceTag(credits: 4); StatusTag("В работе", kind: .warning) }
                PrimaryButton(title: "Открыть в редакторе", icon: "pencil") {}
                MaketButton(title: "Позже", primary: false, fill: true) {}
                PrimaryButton(title: "Рассчитать смету", icon: "sum") {}.disabled(true)
            }
            .padding(20)
        }
        .screenBackground()
        .toggleStyle(MaketToggleStyle())
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "33 %").maketFont(44, .semibold).foregroundStyle(Theme.ink)
            MaketRuler(progress: 0.33)
            Text("Готово").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
        }
        .maketHero()
    }
}
