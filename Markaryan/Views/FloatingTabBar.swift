import SwiftUI
import UIKit
import Combine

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

    /// Верх панели в координатах экрана — измерен по настоящей раскладке (RootView); nil — ещё не измерили.
    @Published private(set) var barTop: CGFloat?
    /// Верх плашки задач над панелью в координатах экрана; nil — плашки нет.
    @Published private(set) var pillTop: CGFloat?

    func setBarTop(_ y: CGFloat?) { if Self.differs(barTop, y) { barTop = y } }
    func setPillTop(_ y: CGFloat?) { if Self.differs(pillTop, y) { pillTop = y } }

    /// Верхняя граница всего, что лежит поверх низа экрана: панель, шар над ней и плашка задач над шаром.
    /// Выше неё должен заканчиваться последний блок прокрутки. nil — панель ещё не измерили.
    var coverTop: CGFloat? {
        guard let barTop else { return nil }
        let orbTop = barTop - FloatingTabBar.orbLift
        guard let pillTop else { return orbTop }
        return min(orbTop, pillTop)
    }

    private static func differs(_ a: CGFloat?, _ b: CGFloat?) -> Bool {
        switch (a, b) {
        case let (a?, b?): return abs(a - b) > 0.5
        case (nil, nil): return false
        default: return true
        }
    }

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

/// Нижний отступ под плавающую панель. RootView сам ставит его на стек каждой вкладки (и всем экранам, открытым внутри
/// неё); пропадает, когда панель спрятана или открыта клавиатура.
///
/// Отступ — по настоящим размерам, а не по числам: низ области содержимого (над полоской «домой») и верх того, что
/// лежит поверх низа экрана — панель, шар над ней (выступает на `orbLift`), плашка задач над шаром. Последний блок
/// прокрутки и полоса прокрутки заканчиваются на `contentGap` выше шара — на маленьком iPhone SE и на большом одинаково.
struct FloatingTabBarInsetModifier: ViewModifier {
    var enabled = true
    @ObservedObject private var state = FloatingTabBarState.shared
    /// Низ области содержимого в координатах экрана (без нижней безопасной зоны) — до нашего отступа.
    @State private var contentBottom: CGFloat?

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear
                    .frame(height: inset)
                    .allowsHitTesting(false)
            }
            // Снаружи отступа: безопасная зона здесь — своя, без нашего отступа (иначе отступ мерил бы сам себя).
            .background {
                GeometryReader { geo in
                    let bottom = geo.frame(in: .global).maxY - geo.safeAreaInsets.bottom
                    Color.clear
                        .onAppear { contentBottom = bottom }
                        .onChange(of: bottom) { _, value in contentBottom = value }
                }
                .allowsHitTesting(false)
            }
    }

    private var inset: CGFloat {
        guard enabled, state.isVisible else { return 0 }
        guard let cover = state.coverTop, let contentBottom else { return FloatingTabBar.fallbackContentInset }
        return max(0, (contentBottom - cover + FloatingTabBar.contentGap).rounded(.up))
    }
}

/// Отступ под плавающую панель на уровне UIKit: ставит `additionalSafeAreaInsets.bottom` стеку навигации вкладки.
/// Отступ SwiftUI снаружи NavigationStack до экранов внутри стека доходит не всегда (последняя кнопка уходила
/// под панель), а безопасная зона UINavigationController достаётся каждому экрану стека — и корню, и открытым из него.
struct FloatingTabBarStackInset: UIViewControllerRepresentable {
    var enabled = true
    @ObservedObject private var state = FloatingTabBarState.shared

    init(enabled: Bool = true) { self.enabled = enabled }

    func makeUIViewController(context: Context) -> Probe { Probe() }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.wanted = { [state, enabled] window in
            guard enabled, state.isVisible else { return 0 }
            guard let window, let cover = state.coverTop else { return FloatingTabBar.fallbackContentInset }
            let contentBottom = window.bounds.height - window.safeAreaInsets.bottom
            return max(0, (contentBottom - cover + FloatingTabBar.contentGap).rounded(.up))
        }
        probe.apply()
    }

    final class Probe: UIViewController {
        var wanted: (UIWindow?) -> CGFloat = { _ in 0 }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            apply()
        }

        func apply() {
            guard let stack = navigationController else { return }
            let value = wanted(view.window ?? stack.view.window)
            guard abs(stack.additionalSafeAreaInsets.bottom - value) > 0.5 else { return }
            stack.additionalSafeAreaInsets.bottom = value
        }
    }
}

/// Рамка вида в координатах экрана (фоном: на раскладку не влияет) — так меряются панель вкладок и плашка задач.
struct ScreenFrameReader: View {
    let onChange: (CGRect) -> Void

    var body: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .global)
            Color.clear
                .onAppear { onChange(frame) }
                .onChange(of: frame) { _, value in onChange(value) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

/// Плавающая стеклянная панель узкого экрана (iPhone), пристыкована к низу во всю ширину, скруглён только верх.
/// Сверху — строка голосового помощника во всю ширину («Скажите Нике, что сделать»): касание — сразу голос (панель
/// разговора поверх экрана), шар в строке слушает и говорит, как прежний шар. Под ней — три вкладки: Дом, Работы, Деньги.
/// Студии (вкладка 2) и Профиля (4) в панели нет: Студию открывают ссылки и экраны, Профиль — аватар в шапке; пока
/// открыты они, ни одна вкладка не подсвечена. Выбранная вкладка — акцентный текст на капсуле акцента 10 %.
/// Ставит RootView поверх вкладок; экраны прячут её `.hidesFloatingTabBar()`. Первые два запуска над строкой помощника
/// появляется подсказка «Скажите: …» (на «Доме», после онбординга и экскурсии). Текстовый чат — в Профиле → Поддержка.
struct FloatingTabBar: View {
    @Binding var selection: Int
    /// Можно показать подсказку над строкой помощника (RootView: не во время экскурсии).
    var allowsHint = true

    /// Вкладки панели по порядку — номера `store.tab`: Дом, Работы, Деньги (как на макете; 3D‑студия — на главной
    /// в «Все возможности» и кнопкой «Править» на экране объекта).
    static let tabOrder = [0, 3, 1]
    /// Ширина вкладки в капсуле и размер круглой кнопки поиска (макет: 86 × 52 и 62).
    static let tabWidth: CGFloat = 86
    static let searchSize: CGFloat = 62

    /// От верха стекла до строки помощника.
    static let capsuleTop: CGFloat = 8
    /// Высота строки помощника.
    static let capsuleHeight: CGFloat = 46
    /// Зазор между строкой помощника и вкладками.
    static let capsuleGap: CGFloat = 4
    /// Высота ряда вкладок.
    static let rowHeight: CGFloat = 54
    /// Отступ строки помощника и ряда вкладок от краёв экрана.
    static let horizontalPadding: CGFloat = 12
    /// Высота панели над нижним отступом (`bottomPadding`): строка помощника, зазор и вкладки.
    /// Капсулы «Спросить Нику» над вкладками больше нет (по решению владельца — плавающий шар помощника), место под неё
    /// не оставляем: только вкладки с поиском.
    static let height: CGFloat = capsuleTop + rowHeight + 10
    static let cornerRadius: CGFloat = 26
    /// Панель пристыкована к низу экрана во всю ширину (без зазора), скруглён только верх.
    static let sideMargin: CGFloat = 0
    /// Шар помощника в строке «Скажите…».
    static let orbSize: CGFloat = 30
    /// На сколько что‑то выступает над верхом панели: ничего — шар живёт в строке помощника.
    static let orbLift: CGFloat = 0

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

    /// Сколько добавить к нижней безопасной зоне, чтобы своя плашка стояла над панелью (от него считается `overlayInset`).
    static var contentInset: CGFloat { max(bottomPadding + height + 10 - windowSafeBottom, 0) }

    /// Зазор между последним блоком прокрутки и верхом панели (или плашки задач).
    static let contentGap: CGFloat = 12

    /// Отступ прокрутки, пока панель ещё не измерена: панель и зазор (без плашки задач).
    static var fallbackContentInset: CGFloat { max(bottomPadding + height + orbLift + contentGap - windowSafeBottom, 0) }

    /// Отступ над нижней безопасной зоной для своих плашек над панелью (так поднята TaskPill и тост «Отменить»).
    static var overlayInset: CGFloat { contentInset + orbLift }

    /// Центр вкладки `tab` в панели на экране размера `size` (вырез экскурсии); nil — этой вкладки в панели нет.
    static func tabCenter(_ tab: Int, in size: CGSize) -> CGPoint? {
        guard let slot = tabOrder.firstIndex(of: tab) else { return nil }
        let x = sideMargin + horizontalPadding + 5 + tabWidth * (CGFloat(slot) + 0.5)
        return CGPoint(x: x, y: size.height - bottomPadding - rowHeight / 2)
    }

    /// Рамка строки помощника на экране размера `size` (вырез экскурсии).
    static func assistantFrame(in size: CGSize) -> CGRect {
        let inset = sideMargin + horizontalPadding
        let top = size.height - bottomPadding - height + capsuleTop
        return CGRect(x: inset, y: top, width: max(size.width - inset * 2, 0), height: capsuleHeight)
    }

    /// Подсказка над строкой помощника — не чаще раза за запуск.
    private static var hintShownThisLaunch = false

    @ObservedObject private var state = FloatingTabBarState.shared
    /// Своё имя помощника (пустое — «Ника» или «Макс» по голосу) — для «Скажите Нике…».
    @ObservedObject private var memory = AssistantMemory.shared
    @AppStorage(HumanVoice.voiceKey) private var voiceGender = "female"
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false
    @AppStorage("onboardingVersion") private var onboardingVersion = 0
    /// Сколько раз уже показали подсказку над строкой помощника (всего не больше двух).
    @AppStorage("voiceHintShows") private var hintShows = 0
    @State private var showsHint = false
    /// Помощник слушает — в строке «Слушаю…» (своя копия флага шины: громкость меняется 15–20 раз в секунду).
    @State private var listening = false
    @State private var bounces = [0, 0, 0, 0, 0]
    @Namespace private var namespace

    var body: some View {
        let visible = state.isVisible
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 0) {
                    tab(0, "Дом", "house")
                    tab(3, "Работы", "checklist")
                    tab(1, "Деньги", "banknote")
                }
                .padding(5)
                .glassSurface(in: Capsule())
                Spacer(minLength: 0)
                searchButton
            }
            .frame(height: Self.rowHeight + 10)
        }
        .padding(.top, Self.capsuleTop)
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.bottom, Self.bottomPadding - 5)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: selection)
        .padding(.horizontal, Self.sideMargin)
        .offset(y: visible ? 0 : Self.height + Self.bottomPadding + 24)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: visible)
        .task(id: hintAllowed) { await runHint() }
        .onReceive(AssistantBus.shared.$assistantListening.removeDuplicates()) { listening = $0 }
    }

    // MARK: Вкладки

    private func tab(_ index: Int, _ title: LocalizedStringKey, _ icon: String) -> some View {
        let on = selection == index
        return Button {
            guard selection != index else { return }
            if bounces.indices.contains(index) { bounces[index] += 1 }
            withAnimation(MaketMotion.tab) { selection = index }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .symbolEffect(.bounce, value: bounces.indices.contains(index) ? bounces[index] : 0)
                    .frame(height: 24)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(on ? Theme.accentDeep : Theme.muted)
            .frame(width: Self.tabWidth, height: Self.rowHeight)
            .background {
                if on {
                    Capsule().fill(Theme.accentTint)
                        .matchedGeometryEffect(id: "tab", in: namespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: icon) }
    }

    /// Поиск — круглая кнопка справа от вкладок (как на макете): открывает поиск на главной.
    private var searchButton: some View {
        Button {
            Haptics.tap()
            selection = 0
            HelperCenter.shared.pendingFeature = "maket.search"
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: Self.searchSize, height: Self.searchSize)
                .glassSurface(in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text("Поиск"))
    }

    // MARK: Строка помощника

    /// «Скажите Нике, что сделать» — имя в дательном падеже; своё имя помощника не склоняем — «помощнику».
    private var prompt: Text {
        switch AssistantNameForm.of(customName: memory.customName, voice: voiceGender) {
        case .nika: return Text("Скажите Нике, что сделать")
        case .max: return Text("Скажите Максу, что сделать")
        case .custom: return Text("Скажите помощнику, что сделать")
        }
    }

    /// «Спросить Нику» / «Спросить Макса»; своё имя помощника не склоняем — «Спросить помощника».
    private var askTitle: Text {
        if AIConsent.shared.record?.granted == false { return Text("Ника недоступна") }
        switch AssistantNameForm.of(customName: memory.customName, voice: voiceGender) {
        case .nika: return Text("Спросить Нику")
        case .max: return Text("Спросить Макса")
        case .custom: return Text("Спросить помощника")
        }
    }

    /// «Спросить Нику» (стиль «Макет»): капсула справа над вкладками — шар и подпись. Касание — панель разговора,
    /// помощник слушает. Место по высоте — прежнее (рамка строки помощника не меняется).
    private var assistantCapsule: some View {
        Button {
            dismissHint()
            VoiceOrbButton.openVoice()
        } label: {
            HStack(spacing: 8) {
                CapsuleOrb(size: Self.orbSize)
                Group {
                    if listening { Text("Слушаю…") } else { askTitle }
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(listening ? Theme.assistant : Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.opacity)
            }
            .padding(.leading, 6).padding(.trailing, 16)
            .frame(maxHeight: .infinity)
            .background(Theme.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
            .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 3)
            .contentShape(Capsule())
            .animation(.easeInOut(duration: 0.2), value: listening)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(prompt)
        .accessibilityHint(Text("Голосовой помощник сразу начнёт слушать"))
        .accessibilityAddTraits(.isButton)
        .accessibilityShowsLargeContentViewer {
            Label { prompt } icon: { Image(systemName: "mic.fill") }
        }
    }

    /// Подсказка над строкой помощника (хвостик — вниз, к строке).
    @ViewBuilder private var hintBubble: some View {
        if showsHint {
            VoiceHintBubble()
                .onTapGesture { dismissHint() }
                .alignmentGuide(.top) { d in d[.bottom] + 10 }
                .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Подсказка над строкой помощника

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
        guard !Task.isCancelled, hintAllowed, !FeatureIntro.presenting else { return }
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

/// Шар в строке помощника: волны идут за голосом, пока помощник слушает или говорит. Наблюдает шину сам — громкость
/// меняется 15–20 раз в секунду и не должна перерисовывать всю панель.
private struct CapsuleOrb: View {
    let size: CGFloat
    @ObservedObject private var bus = AssistantBus.shared
    @ObservedObject private var voice = HumanVoice.shared

    init(size: CGFloat) { self.size = size }

    var body: some View {
        VoiceOrb(size: size, listening: bus.assistantListening || voice.isSpeaking,
                 level: bus.assistantListening ? bus.assistantLevel : voice.level)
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
/// кольцо. 64 pt — в панели вкладок, 84 pt — в панели разговора. При «Уменьшении движения» не вращается и не пульсирует.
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
                .fill(Theme.panel.opacity(0.95))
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

/// Шар помощника как кнопка: одно касание — панель разговора поверх текущего экрана, помощник сразу слушает
/// (`AssistantBus.shared.listen()`). Пока помощник слушает или говорит, волны шара идут за голосом.
/// В панели вкладок, на широком экране и в студии.
struct VoiceOrbButton: View {
    var size: CGFloat = 64
    /// Шар виден, пока виден его экран (студия): тогда плавающий шар помощника не нужен. Шары панели вкладок и широкого
    /// экрана ставят false — их видимость знает FloatingTabBarState.
    var tracksVisibility = true
    /// Вызывается при нажатии (например, спрятать подсказку).
    var onActivate: (() -> Void)? = nil

    @ObservedObject private var bus = AssistantBus.shared
    @ObservedObject private var voice = HumanVoice.shared

    var body: some View {
        Button(action: activate) {
            VoiceOrb(size: size, listening: bus.assistantListening || voice.isSpeaking,
                     level: bus.assistantListening ? bus.assistantLevel : voice.level)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .background { if tracksVisibility { AssistantOrbProbe() } }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("Помощник"))
        .accessibilityHint(Text("Нажмите и скажите, что сделать"))
        .accessibilityAction { activate() }
    }

    private func activate() {
        onActivate?()
        Self.openVoice()
    }

    /// Одно касание: открыть панель разговора и слушать (если панель открыта — как касание её шара).
    static func openVoice() { VoiceAssistantModel.shared.orbTapped() }
}

/// Первая подсказка над строкой помощника: тёмный пузырь «Скажите: «Убери ковёр в спальне»» с хвостиком вниз
/// (тёмный и днём, и вечером).
struct VoiceHintBubble: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(OrbPalette.hintMint)
            Text("Скажите:")
                .foregroundStyle(Color.white)
            Text("«Убери ковёр в спальне»")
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
                .fill(Theme.Day.ink)
                .frame(width: 14, height: 14)
                .rotationEffect(.degrees(45))
                .offset(y: 6)
        }
        .background(Theme.Day.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: Color.black.opacity(0.35), radius: 15, x: 0, y: 14)
        .accessibilityElement(children: .combine)
    }
}
