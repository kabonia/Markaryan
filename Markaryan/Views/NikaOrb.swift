//
//  NikaOrb.swift
//  Шар Ники — как в кликабельном демо (M27, решение владельца от 14 дек).
//
//  1. NikaOrb          — сам шар: янтарный, переливается.
//  2. NikaFloatingOrb  — шар на экране: без подложки и подписи, перетаскивается,
//                        прилипает к ближнему краю, место запоминается на всех экранах.
//  3. NikaVoiceOrb     — большой шар для разговора голосом.
//
//  Файл дизайнера (handoff/NikaOrb.swift.txt). Своё в нём: строки VoiceOver через `.tr` и имя помощника,
//  рамка шара для окна помощника (`NikaOrbFrameKey`) и место шара для выреза экскурсии (`restFrame`).
//

import Combine
import SwiftUI
import UIKit

// MARK: - Цвета: янтарь в графите

private extension Color {
    init(nikaHex hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

private enum NikaOrbPalette {
    static func colors(_ hexes: [UInt32]) -> [Color] { hexes.map { Color(nikaHex: $0) } }

    /// Кольцо маленького шара: светлый янтарь → мёд → сигнальный жёлтый → тёмный мёд.
    static let ring = colors([0xFFD84D, 0xE89A00, 0xFFC400, 0xB87200, 0xFFE27A, 0xFFD84D])
    /// Кольцо большого шара (чуть светлее).
    static let voice = colors([0xFFE27A, 0xF2A900, 0xFFC400, 0xC98200, 0xFFEFB8, 0xFFE27A])
    /// Свечение вокруг большого шара.
    static let halo = colors([0xFFC400, 0xFF9E00, 0xFFD84D, 0xFFB000, 0xFFC400])
    /// Тень внутри шара, справа внизу.
    static let deep = Color(nikaHex: 0x3D2300)
    static let glow = Color(nikaHex: 0xFFB000)
}

private func nikaPhase(_ time: TimeInterval, period: Double) -> Double {
    time.truncatingRemainder(dividingBy: period) / period
}

// MARK: - Когда шару двигаться

/// Шар Ники движется, только пока Ника слушает или говорит. В покое, в фоне, под системным окном и при «Уменьшении
/// движения» — стоит (ноль кадров); в режиме энергосбережения — 15 кадров/с вместо 30. Раньше каждый шар (на экране,
/// в панели вкладок, в шапке листа, в настройках) рисовал 30 кадров/с всегда — заметная часть фоновой нагрузки.
/// Публикует только смену состояния (не громкость), поэтому шары не перерисовываются лишний раз.
@MainActor final class NikaMotion: ObservableObject {
    static let shared = NikaMotion()

    /// Как часто двигаться большому шару звонка.
    enum Pace {
        /// 30 кадров/с (15 в энергосбережении): Ника слушает речь или говорит.
        case full
        /// 10 кадров/с (в энергосбережении стоит): звонок ждёт в тишине, Ника думает.
        case calm
        /// Стоит.
        case still
    }

    /// Ника слушает или говорит.
    @Published private(set) var lively = false
    /// Приложение на экране: не в фоне и не под системным окном (звонок, Пункт управления, запрос разрешения).
    @Published private(set) var onScreen = true
    /// Режим энергосбережения.
    @Published private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private var listening = false
    private var speaking = false
    private var observers: [NSObjectProtocol] = []
    private var speech: AnyCancellable?

    private init() {
        onScreen = UIApplication.shared.applicationState == .active
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setOnScreen(false) }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setOnScreen(true) }
        })
        observers.append(center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            let low = ProcessInfo.processInfo.isLowPowerModeEnabled
            MainActor.assumeIsolated {
                guard let self, self.lowPower != low else { return }
                self.lowPower = low
            }
        })
        // Голос звучит (ответ, ролик‑подсказка, «Послушать» в настройках) — шар движется.
        speech = HumanVoice.shared.$isSpeaking.removeDuplicates().sink { [weak self] speaking in
            MainActor.assumeIsolated {
                self?.speaking = speaking
                self?.update()
            }
        }
    }

    /// Ника слушает речь (звонок, задремавший в долгой тишине, — нет: шар отдыхает).
    func setListening(_ value: Bool) {
        guard listening != value else { return }
        listening = value
        update()
    }

    /// Шар сейчас движется: Ника слушает или говорит, приложение на экране, нет «Уменьшения движения».
    func moves(reduceMotion: Bool) -> Bool { lively && onScreen && !reduceMotion }

    /// Шаг кадров при движении: 30 в секунду, в режиме энергосбережения — 15.
    var frameInterval: Double { lowPower ? 1.0 / 15.0 : 1.0 / 30.0 }

    private func update() {
        let now = listening || speaking
        if lively != now { lively = now }
    }

    private func setOnScreen(_ value: Bool) {
        if onScreen != value { onScreen = value }
    }
}

// MARK: - 1. Шар

/// Шар Ники. Размер 54 pt на экране, 36 pt в шапке листа Ники, 18–28 pt в строках. Движется, только пока Ника слушает
/// или говорит (`NikaMotion`), иначе стоит.
struct NikaOrb: View {
    var size: CGFloat = 54
    /// ИИ выключен: шар серый и не движется.
    var isOff = false
    /// false — неподвижный шар (строки истории в листе Ники): не держать по таймлайну 30 кадров/с на каждый ответ.
    var animates = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NikaMotion.shared

    var body: some View {
        if isOff || !animates || !motion.moves(reduceMotion: reduceMotion) {
            // Неподвижный шар: кадр SwiftUI, без таймлайна. Ника не слушает и не говорит, приложение не на экране
            // или включено «Уменьшение движения» (`NikaMotion`).
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: true)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                let turn = Angle.degrees(nikaPhase(time, period: 4.5) * 360)
                // 0 → 1 → 0 за 2,6 с: свечение «дышит»
                let pulse = 0.5 - 0.5 * cos(nikaPhase(time, period: 2.6) * 2 * Double.pi)

                sphere(turn: turn)
                    .shadow(color: isOff ? Color.clear : NikaOrbPalette.glow.opacity(0.55 + 0.25 * pulse),
                            radius: CGFloat(5 + 4 * pulse))
            }
            .frame(width: size, height: size)
            .saturation(isOff ? 0 : 1)
            .opacity(isOff ? 0.45 : 1)
            .accessibilityHidden(true)
        } else {
            // Ника слушает или говорит: тот же рисунок, кольцо вращается (4,5 с) и свечение «дышит» (2,6 с) силами
            // Core Animation — главный поток свободен (раньше таймлайн 30 кадров/с держал его занятым).
            NikaOrbLayer(size: size)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    private func sphere(turn: Angle) -> some View {
        ZStack {
            Self.ringArt(turn: turn)
            Self.shadingArt(size: size)
        }
    }

    /// Кольцо: цвет идёт по кругу (поворот кольца — `turn`).
    fileprivate static func ringArt(turn: Angle) -> some View {
        Circle().fill(
            AngularGradient(gradient: Gradient(colors: NikaOrbPalette.ring), center: .center, angle: turn)
        )
    }

    /// Объём (тень справа внизу) и блик слева вверху — стоят на месте.
    fileprivate static func shadingArt(size: CGFloat) -> some View {
        ZStack {
            // объём: тень справа внизу
            Circle().fill(
                RadialGradient(gradient: Gradient(colors: [NikaOrbPalette.deep.opacity(0.55),
                                                           NikaOrbPalette.deep.opacity(0)]),
                               center: UnitPoint(x: 0.70, y: 0.78),
                               startRadius: 0, endRadius: size * 0.65)
            )
            // блик слева вверху, стоит на месте
            Circle().fill(
                RadialGradient(gradient: Gradient(stops: [
                    .init(color: Color.white.opacity(0.95), location: 0),
                    .init(color: Color.white.opacity(0.35), location: 0.48),
                    .init(color: Color.white.opacity(0), location: 1)
                ]),
                               center: UnitPoint(x: 0.34, y: 0.28),
                               startRadius: 0, endRadius: size * 0.45)
            )
        }
    }
}

/// Живой шар Ники силами Core Animation. Рисунок — готовые картинки того же кода SwiftUI (`ringArt`, `shadingArt`
/// и тень `.shadow`), отрисованные один раз на размер: кольцо вращается за 4,5 с, объём с бликом стоят, свечение
/// «дышит» за 2,6 с — плавная смена картинки свечения на «выдохе» (радиус 5, прозрачность 0,55) и на «вдохе»
/// (9; 0,8). Системе остаются только поворот и смешивание двух картинок: ни размытия, ни масок на каждом кадре.
/// Фаза — от абсолютного времени, как у таймлайна: все шары на экране вращаются и «дышат» вместе.
private struct NikaOrbLayer: UIViewRepresentable {
    let size: CGFloat

    func makeUIView(context: Context) -> NikaOrbLayerView { NikaOrbLayerView() }

    func updateUIView(_ view: NikaOrbLayerView, context: Context) {
        view.configure(size: size, art: NikaOrbArt.art(size: size, scale: context.environment.displayScale))
    }
}

/// Готовые картинки живого шара (на размер и масштаб экрана — один раз).
@MainActor enum NikaOrbArt {
    struct Art {
        let ring: CGImage
        let shading: CGImage
        let glowLow: CGImage
        let glowHigh: CGImage
    }

    private struct Key: Hashable {
        let size: CGFloat
        let scale: CGFloat
    }

    private static var cache: [Key: Art] = [:]
    /// Поле вокруг шара под свечение (радиус тени до 9 pt).
    static let glowPad: CGFloat = 24

    static func art(size: CGFloat, scale: CGFloat) -> Art? {
        let key = Key(size: size, scale: scale)
        if let art = cache[key] { return art }
        func render<V: View>(_ view: V) -> CGImage? {
            let renderer = ImageRenderer(content: view)
            renderer.scale = max(scale, 1)
            renderer.isOpaque = false
            return renderer.cgImage
        }
        guard let ring = render(NikaOrb.ringArt(turn: .zero).frame(width: size, height: size)),
              let shading = render(NikaOrb.shadingArt(size: size).frame(width: size, height: size)),
              let low = render(glow(size: size, pulse: 0)),
              let high = render(glow(size: size, pulse: 1)) else { return nil }
        let art = Art(ring: ring, shading: shading, glowLow: low, glowHigh: high)
        cache[key] = art
        return art
    }

    /// Свечение — та же тень, что у живого кадра SwiftUI (`.shadow` шара), на «выдохе» (0) и на «вдохе» (1).
    /// Круг под тенью закрыт шаром.
    private static func glow(size: CGFloat, pulse: Double) -> some View {
        Circle().fill(NikaOrbPalette.glow)
            .frame(width: size, height: size)
            .shadow(color: NikaOrbPalette.glow.opacity(0.55 + 0.25 * pulse), radius: CGFloat(5 + 4 * pulse))
            .padding(glowPad)
    }
}

final class NikaOrbLayerView: UIView {
    private let glow = CALayer()
    private let ring = CALayer()
    private let shading = CALayer()
    private var size: CGFloat = 0
    private var art: NikaOrbArt.Art?
    private var laidOut: CGSize = .zero
    private var foreground: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = false
        for part in [glow, ring, shading] {
            part.contentsGravity = .resize
            layer.addSublayer(part)
        }
        foreground = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ensureRunning() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let foreground { NotificationCenter.default.removeObserver(foreground) }
    }

    func configure(size: CGFloat, art: NikaOrbArt.Art?) {
        guard size != self.size || art?.ring !== self.art?.ring else { return }
        self.size = size
        self.art = art
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.contents = art?.ring
        shading.contents = art?.shading
        glow.contents = art?.glowLow
        CATransaction.commit()
        laidOut = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard size > 0, bounds.size != laidOut else { return }
        laidOut = bounds.size
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let side = size + NikaOrbArt.glowPad * 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for part in [ring, shading] {
            part.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            part.position = center
        }
        glow.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        glow.position = center
        CATransaction.commit()
        startLoops()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        ensureRunning()
    }

    private func ensureRunning() {
        guard window != nil, laidOut != .zero, ring.animation(forKey: "turn") == nil else { return }
        startLoops()
    }

    /// Вращение кольца и «дыхание» свечения; фаза — от абсолютного времени (как `nikaPhase` в таймлайне).
    private func startLoops() {
        ring.removeAllAnimations()
        glow.removeAllAnimations()
        guard window != nil, let art else { return }
        let now = Date().timeIntervalSinceReferenceDate
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = Double.pi * 2
        turn.duration = 4.5
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        turn.timeOffset = nikaPhase(now, period: 4.5) * 4.5
        ring.add(turn, forKey: "turn")

        // «Выдох» → «вдох» → «выдох» за 2,6 с: плавная смена картинки свечения (как 0,5 − 0,5·cos).
        let breath = CAKeyframeAnimation(keyPath: "contents")
        breath.values = [art.glowLow, art.glowHigh, art.glowLow]
        breath.keyTimes = [0, 0.5, 1]
        breath.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        breath.duration = 2.6
        breath.repeatCount = .infinity
        breath.isRemovedOnCompletion = false
        breath.timeOffset = nikaPhase(now, period: 2.6) * 2.6
        glow.add(breath, forKey: "breath")
    }
}

// MARK: - 2. Шар на экране: перетаскивается и прилипает к краю

/// Где сейчас шар на экране (зона нажатия 60 pt, глобальные координаты): окно помощника ловит касания только здесь.
struct NikaOrbFrameKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() { value = next }
    }
}

/// Кладётся поверх экрана на всю безопасную зону (overlay). Пустое место нажатия пропускает.
/// Когда шар прятать (камера, клавиатура, листы с ценой) — решает тот, кто его показывает; правила прежние.
struct NikaFloatingOrb: View {
    var isOff = false
    /// От низа безопасной зоны до шара, пока его не двигали: над вкладками — 70, без вкладок — 16.
    var defaultBottom: CGFloat = 70
    /// Шар начали тащить (спрятать подсказку над ним).
    var onDragStart: (() -> Void)? = nil
    var action: () -> Void

    static let onLeftKey = "nika.orb.onLeft"
    static let yKey = "nika.orb.y"

    @AppStorage(NikaFloatingOrb.onLeftKey) private var onLeft = false
    /// Доля высоты 0…1; −1 — шар ещё не двигали, стоит по умолчанию.
    @AppStorage(NikaFloatingOrb.yKey) private var storedY: Double = -1
    /// Своё имя помощника и голос — для «Спросить Нику» / «Спросить Макса».
    @ObservedObject private var memory = AssistantMemory.shared
    @AppStorage(HumanVoice.voiceKey) private var voiceGender = "female"

    @State private var drag: CGSize = .zero
    @State private var dragging = false
    @State private var snapTick = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let touch: CGFloat = 60   // зона нажатия
    private let orb: CGFloat = 54     // видимый шар
    static let edge: CGFloat = 12     // отступ от края после прилипания
    private var touch: CGFloat { Self.touch }

    init(isOff: Bool = false, defaultBottom: CGFloat = 70, onDragStart: (() -> Void)? = nil, action: @escaping () -> Void) {
        self.isOff = isOff
        self.defaultBottom = defaultBottom
        self.onDragStart = onDragStart
        self.action = action
    }

    var body: some View {
        GeometryReader { geo in
            let rest = Self.restPoint(in: geo.size, onLeft: onLeft, storedY: storedY, defaultBottom: defaultBottom)
            let point = dragging
                ? Self.clamped(CGPoint(x: rest.x + drag.width, y: rest.y + drag.height), in: geo.size, edge: 6)
                : rest

            NikaOrb(size: orb, isOff: isOff)
                .nikaFlight("orb")
                .frame(width: touch, height: touch)
                .contentShape(Circle())
                .scaleEffect(dragging ? 1.1 : 1)
                .background(GeometryReader { frame in
                    Color.clear.preference(key: NikaOrbFrameKey.self, value: frame.frame(in: .global))
                })
                .position(point)
                .animation(dragging || reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78), value: point)
                .onTapGesture(perform: action)
                .gesture(
                    DragGesture(minimumDistance: 7)
                        .onChanged { value in
                            if !dragging { onDragStart?() }
                            dragging = true
                            drag = value.translation
                        }
                        .onEnded { value in
                            let end = Self.clamped(CGPoint(x: rest.x + value.translation.width,
                                                           y: rest.y + value.translation.height),
                                                   in: geo.size, edge: 6)
                            // сторона — по тому, куда шар летел (учитывает бросок)
                            let landingX = rest.x + value.predictedEndTranslation.width
                            onLeft = landingX < geo.size.width / 2
                            storedY = Double(end.y / max(geo.size.height, 1))
                            drag = .zero
                            dragging = false
                            snapTick += 1
                        }
                )
                .sensoryFeedback(.impact(flexibility: .soft), trigger: snapTick)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: label))
                .accessibilityHint(Text(verbatim: "Откроется «Чем помочь?»: подсказки, поле и микрофон".tr))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { action() }
                .accessibilityAction(named: Text(verbatim: "Переставить к другому краю".tr)) { onLeft.toggle() }
        }
    }

    /// «Спросить Нику» / «Спросить Макса»; своё имя помощника не склоняем — «Спросить помощника».
    private var label: String {
        if isOff { return "Ника недоступна".tr }
        switch AssistantNameForm.of(customName: memory.customName, voice: voiceGender) {
        case .nika: return "Спросить Нику".tr
        case .max: return "Спросить Макса".tr
        case .custom: return "Спросить помощника".tr
        }
    }

    static func restPoint(in size: CGSize, onLeft: Bool, storedY: Double, defaultBottom: CGFloat) -> CGPoint {
        let x = onLeft ? edge + touch / 2 : size.width - edge - touch / 2
        // Ниже своего места шар не опускается: перетащенный раньше к самому низу, он лёг бы на панель вкладок.
        let lowest = size.height - defaultBottom - touch / 2
        let y = storedY < 0 ? lowest : min(CGFloat(storedY) * size.height, lowest)
        return clamped(CGPoint(x: x, y: y), in: size, edge: edge)
    }

    /// Шар не выходит за безопасную зону: не под строку состояния и не под полоску «домой».
    static func clamped(_ point: CGPoint, in size: CGSize, edge: CGFloat) -> CGPoint {
        let half = touch / 2
        let minX = half + edge
        let maxX = max(minX, size.width - half - edge)
        let minY = half + 8
        let maxY = max(minY, size.height - half - 8)
        return CGPoint(x: min(max(point.x, minX), maxX), y: min(max(point.y, minY), maxY))
    }

    /// Где шар стоит (зона нажатия) на экране `screen` с безопасными отступами `insets` — для выреза экскурсии.
    static func restFrame(screen: CGSize, insets: UIEdgeInsets, defaultBottom: CGFloat) -> CGRect {
        let defaults = UserDefaults.standard
        let safe = CGSize(width: max(screen.width - insets.left - insets.right, 0),
                          height: max(screen.height - insets.top - insets.bottom, 0))
        let point = restPoint(in: safe, onLeft: defaults.bool(forKey: onLeftKey),
                              storedY: defaults.object(forKey: yKey) as? Double ?? -1, defaultBottom: defaultBottom)
        return CGRect(x: insets.left + point.x - touch / 2, y: insets.top + point.y - touch / 2, width: touch, height: touch)
    }
}

// MARK: - 3. Большой шар для разговора голосом

/// 200 pt, по центру листа Ники. Свечение выходит за рамку на 34 pt с каждой стороны — не обрезайте.
struct NikaVoiceOrb: View {
    var size: CGFloat = 200
    /// Идёт речь (человек говорит или Ника отвечает): шар «дышит» чаще.
    var isSpeaking = false
    /// Как часто двигаться: звонок в тишине и «думаю» — реже (`NikaMotion.Pace`).
    var pace: NikaMotion.Pace = .full

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NikaMotion.shared

    /// Стоит: «Уменьшение движения», приложение не на экране, пауза; в энергосбережении — и в тишине.
    private var paused: Bool {
        reduceMotion || !motion.onScreen || pace == .still || pace == .calm && motion.lowPower
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: pace == .calm ? 1.0 / 10.0 : motion.frameInterval, paused: paused)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let turn = Angle.degrees(nikaPhase(time, period: 3.2) * 360)
            let haloTurn = Angle.degrees(-nikaPhase(time, period: 6.0) * 360)
            let glintTurn = Angle.degrees(-nikaPhase(time, period: 2.2) * 360)
            let breath = reduceMotion ? 1 : breathScale(nikaPhase(time, period: isSpeaking ? 0.55 : 1.7))

            ZStack {
                // свечение вокруг
                Circle()
                    .fill(AngularGradient(gradient: Gradient(colors: NikaOrbPalette.halo), center: .center, angle: haloTurn))
                    .frame(width: size + 68, height: size + 68)
                    .blur(radius: 30)
                    .opacity(0.65)

                // сам шар
                ZStack {
                    Rectangle()
                        .fill(AngularGradient(gradient: Gradient(colors: NikaOrbPalette.voice), center: .center, angle: turn))
                        .frame(width: size * 1.5, height: size * 1.5)
                        .blur(radius: 14)
                    Circle().fill(
                        RadialGradient(gradient: Gradient(colors: [NikaOrbPalette.deep.opacity(0.55),
                                                                   NikaOrbPalette.deep.opacity(0)]),
                                       center: UnitPoint(x: 0.72, y: 0.82),
                                       startRadius: 0, endRadius: size * 0.65)
                    )
                    Circle().fill(
                        RadialGradient(gradient: Gradient(stops: [
                            .init(color: Color.white.opacity(0.95), location: 0),
                            .init(color: Color.white.opacity(0.30), location: 0.45),
                            .init(color: Color.white.opacity(0), location: 1)
                        ]),
                                       center: UnitPoint(x: 0.33, y: 0.26),
                                       startRadius: 0, endRadius: size * 0.44)
                    )
                    // бегущий отсвет
                    Circle()
                        .fill(AngularGradient(gradient: Gradient(stops: [
                            .init(color: Color.white.opacity(0), location: 0),
                            .init(color: Color.white.opacity(0.5), location: 0.17),
                            .init(color: Color.white.opacity(0), location: 0.35),
                            .init(color: Color.white.opacity(0), location: 1)
                        ]), center: .center, angle: glintTurn))
                        .padding(18)
                        .blur(radius: 6)
                        .blendMode(.softLight)
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
                .shadow(color: Color(nikaHex: 0x3C5AFF, opacity: 0.35), radius: 20, x: 0, y: 10)
                .scaleEffect(breath)
            }
            .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// 1 → 1,06 → 0,97 → 1 за период, плавно.
    private func breathScale(_ phase: Double) -> CGFloat {
        func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
        let value: Double
        if phase < 0.3 {
            value = 1 + 0.06 * smooth(phase / 0.3)
        } else if phase < 0.6 {
            value = 1.06 - 0.09 * smooth((phase - 0.3) / 0.3)
        } else {
            value = 0.97 + 0.03 * smooth((phase - 0.6) / 0.4)
        }
        return CGFloat(value)
    }
}

// MARK: - Проверка глазами

#Preview("Шар на экране") {
    ZStack {
        Color(nikaHex: 0xF4F2EE).ignoresSafeArea()
        NikaFloatingOrb(action: {})
    }
}

#Preview("Голос") {
    NikaVoiceOrb(isSpeaking: true)
        .padding(60)
}
