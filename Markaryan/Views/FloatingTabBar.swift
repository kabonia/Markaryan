import SwiftUI
import UIKit

// MARK: - Состояние панели

/// Видимость плавающей панели вкладок. Экраны просят спрятать её (`.hidesFloatingTabBar()`), при клавиатуре она
/// уходит сама. Одна на всё приложение.
@MainActor final class FloatingTabBarState: ObservableObject {
    static let shared = FloatingTabBarState()

    /// Сколько экранов на виду попросили спрятать панель.
    @Published private(set) var hideRequests = 0
    /// Клавиатура на экране.
    @Published private(set) var keyboardShown = false

    /// Панель видна: никто не просил её спрятать и клавиатуры нет.
    var isVisible: Bool { hideRequests == 0 && !keyboardShown }

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setKeyboard(true) }
        }
        center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setKeyboard(false) }
        }
    }

    /// Экран просит спрятать панель (парный вызов — `releaseHide()`; удобнее модификатором `.hidesFloatingTabBar()`).
    func requestHide() { hideRequests += 1 }
    /// Экран больше не просит прятать панель.
    func releaseHide() { hideRequests = max(0, hideRequests - 1) }

    private func setKeyboard(_ shown: Bool) {
        guard keyboardShown != shown else { return }
        keyboardShown = shown
    }
}

/// Прячет плавающую панель, пока экран на виду. Сам считает свои просьбы, поэтому повторные onAppear не ломают счёт.
struct HidesFloatingTabBarModifier: ViewModifier {
    var hidden = true
    @State private var holding = false
    @State private var onScreen = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                onScreen = true
                sync(onScreen: true, hidden: hidden)
            }
            .onDisappear {
                onScreen = false
                sync(onScreen: false, hidden: hidden)
            }
            .onChange(of: hidden) { _, newValue in sync(onScreen: onScreen, hidden: newValue) }
    }

    private func sync(onScreen: Bool, hidden: Bool) {
        let hold = onScreen && hidden
        guard hold != holding else { return }
        holding = hold
        if hold { FloatingTabBarState.shared.requestHide() } else { FloatingTabBarState.shared.releaseHide() }
    }
}

/// Нижний отступ под плавающую панель. RootView сам ставит его на стек каждой вкладки; пропадает, когда панель
/// спрятана или открыта клавиатура.
struct FloatingTabBarInsetModifier: ViewModifier {
    var enabled = true
    @ObservedObject private var state = FloatingTabBarState.shared

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear
                .frame(height: enabled && state.isVisible ? FloatingTabBar.contentInset : 0)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Прячет плавающую панель вкладок, пока экран на виду: редакторы, студия, камера, экраны со своим нижним доком.
    /// `hidesFloatingTabBar(false)` — вернуть панель, не снимая модификатор.
    func hidesFloatingTabBar(_ hidden: Bool = true) -> some View { modifier(HidesFloatingTabBarModifier(hidden: hidden)) }

    /// Нижний отступ под плавающую панель — только для своих корневых контейнеров вне вкладок RootView
    /// (внутри вкладок отступ уже есть, второй не добавляйте).
    func floatingTabBarInset(_ enabled: Bool = true) -> some View { modifier(FloatingTabBarInsetModifier(enabled: enabled)) }
}

// MARK: - Панель вкладок

/// Плавающая стеклянная панель вкладок узкого экрана (iPhone): по 12 pt от краёв, над нижней безопасной зоной,
/// высота 66, радиус 26. Порядок: Главная, Смета, [шар «Помощник»], Дизайн, Проект. Выбранная вкладка — акцентный
/// текст на капсуле акцента 10 %. Ставит RootView поверх вкладок; экраны прячут её `.hidesFloatingTabBar()`.
/// Первые два запуска над шаром появляется подсказка «Скажите: …» (на Главной, после онбординга и экскурсии).
struct FloatingTabBar: View {
    @Binding var selection: Int
    /// Можно показать подсказку над шаром (RootView: не во время экскурсии).
    var allowsHint = true

    static let height: CGFloat = 66
    static let cornerRadius: CGFloat = 26
    /// Панель пристыкована к низу экрана во всю ширину (без зазора), скруглён только верх.
    static let sideMargin: CGFloat = 0
    static let orbSize: CGFloat = 64
    /// На сколько шар выступает над верхом панели.
    static let orbLift: CGFloat = 34

    /// Нижняя безопасная зона окна (полоска «домой»); 0 — у iPhone с кнопкой «Домой».
    static var windowSafeBottom: CGFloat {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        return (windows.first { $0.isKeyWindow } ?? windows.first)?.safeAreaInsets.bottom ?? 0
    }

    /// Высота подложки под кнопками до низа экрана: кнопки стоят над полоской «домой», а сама панель
    /// (стекло) доходит до края экрана — без зазора.
    static var bottomPadding: CGFloat {
        let safe = windowSafeBottom
        return safe > 0 ? max(safe - 8, 4) : 4
    }

    /// Сколько добавить к нижней безопасной зоне корневых прокруток, чтобы последний блок не уходил под панель.
    static var contentInset: CGFloat { max(bottomPadding + height + 10 - windowSafeBottom, 0) }

    /// Отступ над нижней безопасной зоной для своих плашек над панелью — выше шара (так поднята TaskPill).
    static var overlayInset: CGFloat { contentInset + orbLift }

    /// Подсказка над шаром — не чаще раза за запуск.
    private static var hintShownThisLaunch = false

    @ObservedObject private var state = FloatingTabBarState.shared
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false
    @AppStorage("onboardingVersion") private var onboardingVersion = 0
    /// Сколько раз уже показали подсказку над шаром (всего не больше двух).
    @AppStorage("voiceHintShows") private var hintShows = 0
    @State private var showsHint = false
    @State private var bounces = [0, 0, 0, 0]
    @Namespace private var namespace

    var body: some View {
        let visible = state.isVisible
        HStack(spacing: 0) {
            tab(0, "Главная", "house.fill")
            tab(1, "Смета", "doc.text.fill")
            orbLabel
            tab(2, "Дизайн", "paintbrush.pointed.fill")
            tab(3, "Проект", "folder.fill")
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .padding(.bottom, Self.bottomPadding)
        .glassSurface(in: UnevenRoundedRectangle(topLeadingRadius: Self.cornerRadius, bottomLeadingRadius: 0,
                                                 bottomTrailingRadius: 0, topTrailingRadius: Self.cornerRadius,
                                                 style: .continuous))
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: selection)
        .overlay(alignment: .top) { orbStack }
        .padding(.horizontal, Self.sideMargin)
        .offset(y: visible ? 0 : Self.height + Self.orbLift + Self.bottomPadding + 24)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: visible)
        .task(id: hintAllowed) { await runHint() }
    }

    // MARK: Вкладки

    private func tab(_ index: Int, _ title: LocalizedStringKey, _ icon: String) -> some View {
        let on = selection == index
        return Button {
            guard selection != index else { return }
            bounces[index] += 1
            selection = index
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .symbolEffect(.bounce, value: bounces[index])
                    .frame(height: 24)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(on ? Theme.accent : Theme.tabInactive)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Theme.accent.opacity(0.10))
                        .matchedGeometryEffect(id: "tab", in: namespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: icon) }
    }

    /// Место шара в ряду вкладок: подпись «Помощник» снизу (сам шар — над панелью).
    private var orbLabel: some View {
        Text("Помощник")
            .font(.system(size: 10.5, weight: .heavy))
            .foregroundStyle(Theme.assistant)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.bottom, 7)
            .frame(width: 78, height: 54, alignment: .bottom)
            .contentShape(Rectangle())
            .onTapGesture {
                dismissHint()
                Haptics.tap()
                VoiceOrbButton.openVoice()
            }
            .accessibilityHidden(true)
    }

    /// Шар над центром панели (верх шара — на 34 pt выше панели) и подсказка над ним.
    private var orbStack: some View {
        let below = Self.orbSize - Self.orbLift
        return VStack(spacing: 12) {
            if showsHint {
                VoiceHintBubble()
                    .onTapGesture { dismissHint() }
                    .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
            }
            VoiceOrbButton(size: Self.orbSize) { dismissHint() }
        }
        .alignmentGuide(.top) { d in d[.bottom] - below }
    }

    // MARK: Подсказка над шаром

    private var hintAllowed: Bool {
        allowsHint && state.isVisible && selection == 0
            && onboardingCompleted && onboardingVersion >= LaunchGateView.onboardingCurrent
    }

    private func runHint() async {
        guard hintAllowed else {
            dismissHint()
            return
        }
        guard !Self.hintShownThisLaunch, hintShows < 2 else { return }
        try? await Task.sleep(nanoseconds: 1_600_000_000)
        guard !Task.isCancelled, hintAllowed else { return }
        Self.hintShownThisLaunch = true
        hintShows += 1
        withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) { showsHint = true }
        try? await Task.sleep(nanoseconds: 7_000_000_000)
        guard !Task.isCancelled else { return }
        dismissHint()
    }

    private func dismissHint() {
        guard showsHint else { return }
        withAnimation(.easeOut(duration: 0.25)) { showsHint = false }
    }
}

// MARK: - Шар помощника

/// Цвета шара помощника.
enum OrbPalette {
    /// Конический градиент: изумруд → голубой → индиго → фиолетовый → розовый → янтарный → снова изумруд.
    static let colors: [Color] = [
        Color(red: 0.098, green: 0.706, blue: 0.549),   // #19B48C
        Color(red: 0.184, green: 0.659, blue: 1.000),   // #2FA8FF
        Color(red: 0.357, green: 0.361, blue: 1.000),   // #5B5CFF
        Color(red: 0.635, green: 0.302, blue: 1.000),   // #A24DFF
        Color(red: 1.000, green: 0.373, blue: 0.635),   // #FF5FA2
        Color(red: 1.000, green: 0.702, blue: 0.278),   // #FFB347
        Color(red: 0.098, green: 0.706, blue: 0.549)    // #19B48C
    ]
    static let indigo = Color(red: 0.357, green: 0.361, blue: 1.000)    // #5B5CFF — тень под шаром
    static let violet = Color(red: 0.635, green: 0.302, blue: 1.000)    // #A24DFF — свечение
    static let ring = Color(red: 0.486, green: 0.361, blue: 1.000)      // #7C5CFF — кольца и ореол
    static let depth = Color(red: 0.078, green: 0.039, blue: 0.235)     // #140A3C — глубина снизу
    static let hintMint = Color(red: 0.608, green: 0.906, blue: 0.812)  // #9BE7CF — акцент тёмной подсказки
}

/// Голосовой шар помощника: конический градиент, белый блик и шесть белых полосок‑волн. В покое медленно вращается
/// и мягко «дышит» свечением; при `listening` полоски следуют `level` (0…1, громкость микрофона), вокруг пульсирует
/// кольцо. 64 pt — в панели вкладок, 124 pt — в листе помощника. При «Уменьшении движения» не вращается и не пульсирует.
struct VoiceOrb: View {
    var size: CGFloat = 64
    var listening = false
    var level: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinning = false
    @State private var breathing = false

    private static let baseHeights: [CGFloat] = [8, 16, 24, 14, 20, 10]

    var body: some View {
        ZStack {
            glow
            if listening { OrbPulseRing(size: size) }
            sphere
        }
        .frame(width: size, height: size)
        .onAppear {
            spinning = true
            breathing = true
        }
        .accessibilityHidden(true)
    }

    /// Мягкий ореол вокруг шара: «дышит» в покое.
    private var glow: some View {
        Circle()
            .fill(RadialGradient(colors: [OrbPalette.ring.opacity(0.42), OrbPalette.ring.opacity(0)],
                                 center: .center, startRadius: size * 0.3, endRadius: size * 0.9))
            .frame(width: size * 1.8, height: size * 1.8)
            .scaleEffect(breathing ? 1.06 : 0.92)
            .opacity(breathing ? 1 : 0.6)
            .animation(reduceMotion ? nil : .easeInOut(duration: 2.6).repeatForever(autoreverses: true), value: breathing)
            .allowsHitTesting(false)
    }

    private var sphere: some View {
        ZStack {
            Circle()
                .fill(AngularGradient(colors: OrbPalette.colors, center: .center, startAngle: .degrees(120), endAngle: .degrees(480)))
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .animation(reduceMotion ? nil : .linear(duration: 12).repeatForever(autoreverses: false), value: spinning)
            Circle()
                .fill(RadialGradient(colors: [OrbPalette.depth.opacity(0.35), OrbPalette.depth.opacity(0)],
                                     center: UnitPoint(x: 0.5, y: 1.2), startRadius: 0, endRadius: size * 0.715))
            Circle()
                .fill(RadialGradient(
                    stops: [
                        Gradient.Stop(color: Color.white.opacity(0.95), location: 0),
                        Gradient.Stop(color: Color.white.opacity(0.95), location: 0.16),
                        Gradient.Stop(color: Color.white.opacity(0), location: 1)
                    ],
                    center: UnitPoint(x: 0.34, y: 0.28), startRadius: 0, endRadius: size * 0.31
                ))
            waves
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .background {
            Circle()
                .fill(Color.white.opacity(0.95))
                .padding(size > 90 ? -6 : -4)
                .shadow(color: OrbPalette.indigo.opacity(0.55), radius: size * 0.23, x: 0, y: size * 0.25)
                .shadow(color: OrbPalette.violet.opacity(0.35), radius: size * 0.27, x: 0, y: 0)
        }
    }

    /// Шесть белых полосок‑волн; когда помощник слушает — их высота следует громкости.
    private var waves: some View {
        let scale = size / 64
        let barWidth: CGFloat = size > 90 ? 6 : 3.4 * scale
        let spacing: CGFloat = size > 90 ? 5 : 3 * scale
        return HStack(spacing: spacing) {
            ForEach(0..<6, id: \.self) { index in
                Capsule()
                    .fill(Color.white)
                    .frame(width: barWidth, height: barHeight(index) * scale)
                    .shadow(color: Color.white.opacity(0.8), radius: 3)
            }
        }
        .animation(.easeOut(duration: 0.12), value: level)
        .animation(.spring(response: 0.45, dampingFraction: 0.7), value: listening)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        let base = Self.baseHeights[index]
        guard listening else { return base }
        let loud = min(max(level, 0), 1)
        let wobble = 0.55 + 0.45 * abs(sin(Double(index) * 1.9 + loud * 7.3))
        return max(5, base * CGFloat(0.45 + 1.05 * loud * wobble))
    }
}

/// Пульсирующее кольцо вокруг шара, пока помощник слушает.
private struct OrbPulseRing: View {
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanding = false

    var body: some View {
        Circle()
            .stroke(OrbPalette.ring.opacity(0.35), lineWidth: 2)
            .frame(width: size * 1.28, height: size * 1.28)
            .scaleEffect(expanding ? 1.22 : 0.96)
            .opacity(expanding ? 0 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 1.2).repeatForever(autoreverses: false), value: expanding)
            .onAppear { expanding = !reduceMotion }
            .allowsHitTesting(false)
    }
}

/// Шар помощника как кнопка. Нажатие — голосовой лист (`AssistantBus.shared.assistantOpen = true`, лист сразу
/// слушает); долгое нажатие — текстовый чат помощника (HelperChatView). В панели вкладок и на широком экране.
struct VoiceOrbButton: View {
    var size: CGFloat = 64
    /// Вызывается при любом нажатии (например, спрятать подсказку).
    var onActivate: (() -> Void)? = nil

    @ObservedObject private var bus = AssistantBus.shared
    @GestureState private var pressing = false

    var body: some View {
        VoiceOrb(size: size, listening: bus.assistantListening, level: bus.assistantLevel)
            .scaleEffect(pressing ? 0.92 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: pressing)
            .contentShape(Circle())
            .gesture(orbGesture)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text("Помощник"))
            .accessibilityHint(Text("Нажмите и скажите, что сделать. Удерживайте, чтобы написать."))
            .accessibilityAction { activateVoice() }
            .accessibilityAction(named: Text("Написать")) { activateChat() }
    }

    /// Долгое нажатие важнее касания: удержали 0,45 с — чат, отпустили раньше — голос.
    private var orbGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.45, maximumDistance: 24)
            .updating($pressing) { current, state, _ in state = current }
            .exclusively(before: TapGesture())
            .onEnded { result in
                switch result {
                case .first: activateChat()
                case .second: activateVoice()
                }
            }
    }

    private func activateVoice() {
        Haptics.tap()
        onActivate?()
        Self.openVoice()
    }

    private func activateChat() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onActivate?()
        Self.openChat()
    }

    /// Открыть голосовой лист помощника.
    static func openVoice() { AssistantBus.shared.assistantOpen = true }

    /// Открыть текстовый чат помощника (если открыт голосовой лист — сначала закрыть его).
    static func openChat() {
        if AssistantBus.shared.assistantOpen {
            AssistantBus.shared.switchToTextChat()
        } else {
            HelperCenter.shared.open()
        }
    }
}

/// Первая подсказка над шаром: тёмный пузырь «Скажите: «Посчитай плитку для ванной»» с хвостиком вниз.
struct VoiceHintBubble: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(OrbPalette.hintMint)
            Text("Скажите:")
                .foregroundStyle(Color.white)
            Text("«Посчитай плитку для ванной»")
                .fontWeight(.heavy)
                .foregroundStyle(OrbPalette.hintMint)
        }
        .font(.footnote.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Theme.ink)
                .frame(width: 14, height: 14)
                .rotationEffect(.degrees(45))
                .offset(y: 6)
        }
        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: Color.black.opacity(0.35), radius: 15, x: 0, y: 14)
        .accessibilityElement(children: .combine)
    }
}
