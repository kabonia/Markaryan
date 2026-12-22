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

/// Панель вкладок узкого экрана (iPhone): графитовая плашка с вкладками Дом, Работы, Деньги, Объекты и рядом такая же
/// плашка поиска. Выбранная вкладка — жёлтая с чёрным, как всё выбранное в приложении. Профиля (4) в панели нет — он под
/// плиткой в шапке; пока он открыт, ни одна вкладка не подсвечена.
/// Ставит RootView поверх вкладок; экраны прячут её `.hidesFloatingTabBar()`. Помощника в панели нет: шар Ники
/// (`NikaFloatingOrb`) плавает над ней в окне помощника — на всех экранах один. Текстовый чат — в профиле, «Поддержка».
struct FloatingTabBar: View {
    @Binding var selection: Int
    /// Открыт поиск — его плашка жёлтая, вкладка не подсвечена.
    var searching = false

    /// Вкладка панели: номер `store.tab`, подпись (русский ключ) и значок.
    struct Item: Identifiable {
        let id: Int
        let title: String
        let icon: String
    }

    /// Вкладки по порядку — единственное место, где задан их состав.
    static let items = [Item(id: 0, title: "Дом", icon: "house"), Item(id: 3, title: "Работы", icon: "checklist"),
                        Item(id: 1, title: "Деньги", icon: "banknote"), Item(id: 5, title: "Объекты", icon: "square.grid.2x2")]
    static var tabOrder: [Int] { items.map(\.id) }

    /// От верха плашки до содержимого экрана над ней.
    static let topPadding: CGFloat = 8
    /// Высота графитовой плашки и размер плашки поиска.
    static let barHeight: CGFloat = 70
    /// Отступ плашек от краёв экрана, зазор между ними и поле внутри.
    static let horizontalPadding: CGFloat = 14
    static let gap: CGFloat = 10
    static let innerPadding: CGFloat = 6
    /// Высота панели над нижним отступом (`bottomPadding`).
    static let height: CGFloat = topPadding + barHeight
    static let cornerRadius: CGFloat = 20
    /// На сколько что‑то выступает над верхом панели: ничего — шар Ники плавает отдельно, в окне помощника.
    static let orbLift: CGFloat = 0
    /// Шар Ники над вкладками, пока его не двигали: от низа безопасной зоны до шара.
    static let nikaOrbBottom: CGFloat = 70

    /// Нижняя безопасная зона окна (полоска «домой»); 0 — у iPhone с кнопкой «Домой».
    static var windowSafeBottom: CGFloat {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        return (windows.first { $0.isKeyWindow } ?? windows.first)?.safeAreaInsets.bottom ?? 0
    }

    /// Зазор от плашек до низа экрана: они стоят чуть выше полоски «домой»; у iPhone с кнопкой «Домой» — 8.
    static var bottomPadding: CGFloat {
        let safe = windowSafeBottom
        return safe > 0 ? max(safe - 14, 8) : 8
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
        let bar = size.width - horizontalPadding * 2 - gap - barHeight
        let tabWidth = (bar - innerPadding * 2) / CGFloat(tabOrder.count)
        let x = horizontalPadding + innerPadding + tabWidth * (CGFloat(slot) + 0.5)
        return CGPoint(x: x, y: size.height - bottomPadding - barHeight / 2)
    }

    /// Рамка шара Ники на экране размера `size` (вырез экскурсии): там, где он стоит над вкладками.
    static func assistantFrame(in size: CGSize) -> CGRect {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        let insets = (windows.first { $0.isKeyWindow } ?? windows.first)?.safeAreaInsets ?? .zero
        return NikaFloatingOrb.restFrame(screen: size, insets: insets, defaultBottom: nikaOrbBottom)
    }

    @ObservedObject private var state = FloatingTabBarState.shared
    /// Сколько раз выбирали вкладку — от этого подпрыгивает её значок.
    @State private var bounces: [Int: Int] = [:]
    @Namespace private var namespace

    var body: some View {
        let visible = state.isVisible
        HStack(spacing: Self.gap) {
            HStack(spacing: 0) {
                ForEach(Self.items) { tab($0) }
            }
            .padding(Self.innerPadding)
            .frame(height: Self.barHeight)
            .background { plate(Theme.bar) }
            searchButton
        }
        .padding(.top, Self.topPadding)
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.bottom, Self.bottomPadding)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: selection)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .offset(y: visible ? 0 : Self.height + Self.bottomPadding + 24)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: visible)
    }

    /// Графитовая плашка вкладок и поиска.
    private func plate(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous).fill(color)
            .shadow(color: Theme.raisedShadowTight, radius: 6, x: 0, y: 2)
    }

    // MARK: Вкладки

    private func tab(_ item: Item) -> some View {
        let on = selection == item.id && !searching
        return Button {
            guard selection != item.id else { return }
            bounces[item.id, default: 0] += 1
            withAnimation(MaketMotion.tab) { selection = item.id }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.icon)
                    .font(.system(size: 21, weight: .semibold))
                    .symbolEffect(.bounce, value: bounces[item.id] ?? 0)
                    .frame(height: 26)
                Text(item.title.tr)
                    .maketFont(13, .bold, relativeTo: .footnote)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.onBar)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if on {
                    MaketPlate().fill(Theme.fill)
                        .matchedGeometryEffect(id: "tab", in: namespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(item.title.tr, systemImage: item.icon) }
    }

    /// Поиск — отдельная плашка справа от вкладок: открывает поиск на главной.
    private var searchButton: some View {
        Button {
            Haptics.tap()
            selection = 0
            HelperCenter.shared.pendingFeature = "maket.search"
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(searching ? Theme.onAccent : Theme.onScene)
                .frame(width: Self.barHeight, height: Self.barHeight)
                .background { plate(searching ? Theme.fill : Theme.bar) }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text("Поиск"))
    }
}

// MARK: - Шар помощника

/// Цвета шара помощника: янтарь в графите (имена прежние).
enum OrbPalette {
    static let indigo = Color(red: 0.557, green: 0.361, blue: 0.000)    // #8E5C00 — глубина и тень
    static let violet = Color(red: 1.000, green: 0.769, blue: 0.000)    // #FFC400 — свечение
    static let hintMint = Color(red: 1.000, green: 0.769, blue: 0.000)  // #FFC400 — акцент тёмной подсказки
}

/// Голосовой шар помощника — тот же янтарный шар Ники (`NikaOrb`) на всех экранах. Пока помощник
/// слушает или говорит (`listening`), шар чуть растёт за громкостью `level` (0…1). ИИ выключен — шар серый и не движется.
/// При «Уменьшении движения» не вращается.
struct VoiceOrb: View {
    var size: CGFloat = 64
    var listening = false
    var level: Double = 0

    @ObservedObject private var consent = AIConsent.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let loud = listening && !reduceMotion ? CGFloat(min(max(level, 0), 1)) : 0
        NikaOrb(size: size, isOff: consent.record?.granted == false)
            .scaleEffect(1 + 0.08 * loud)
            .animation(.easeOut(duration: 0.12), value: loud)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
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
