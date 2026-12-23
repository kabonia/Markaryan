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
    /// Верх плашки Ники, пока она стоит внизу — над вкладками или у края экрана; nil — Ника шаром, её подняли выше или под ней
    /// закреплённая кнопка (там место оставляет `maketPinned`).
    @Published private(set) var nikaTop: CGFloat?

    func setNikaTop(_ y: CGFloat?) { if Self.differs(nikaTop, y) { nikaTop = y } }
    func setBarTop(_ y: CGFloat?) { if Self.differs(barTop, y) { barTop = y } }
    func setPillTop(_ y: CGFloat?) { if Self.differs(pillTop, y) { pillTop = y } }

    /// Верхняя граница всего, что лежит поверх низа экрана: панель, плашка Ники над ней и плашка задач.
    /// Выше неё должен заканчиваться последний блок прокрутки. nil — панель ещё не измерили.
    var coverTop: CGFloat? {
        guard let barTop else { return nil }
        return [barTop - FloatingTabBar.orbLift, pillTop, nikaTop].compactMap { $0 }.min()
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

    /// Кто сейчас просит спрятать панель — по владельцам, а не счётчиком: лишний или пропавший onDisappear его не собьёт.
    private var hiders: Set<UUID> = []
    func hide(_ id: UUID, _ on: Bool) {
        if on { hiders.insert(id) } else { hiders.remove(id) }
        if hideRequests != hiders.count { hideRequests = hiders.count }
    }

    private func setKeyboard(_ shown: Bool) {
        guard keyboardShown != shown else { return }
        keyboardShown = shown
    }
}

/// Просьба «спрятать панель» живёт вместе с экраном: экран убрали без onDisappear — просьба снимается сама.
@MainActor private final class BarHider: ObservableObject {
    private let id = UUID()
    func set(_ on: Bool) { FloatingTabBarState.shared.hide(id, on) }
    deinit { let id = id; Task { @MainActor in FloatingTabBarState.shared.hide(id, false) } }
}

/// Прячет плавающую панель, пока экран на виду.
struct HidesFloatingTabBarModifier: ViewModifier {
    var hidden = true
    @StateObject private var hider = BarHider()
    @State private var onScreen = false

    func body(content: Content) -> some View {
        content
            .onAppear { onScreen = true; hider.set(hidden) }
            .onDisappear { onScreen = false; hider.set(false) }
            .onChange(of: hidden) { _, now in hider.set(onScreen && now) }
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
    var rail: PlaceRail?
    @ObservedObject private var state = FloatingTabBarState.shared

    init(enabled: Bool = true, rail: PlaceRail? = nil) { self.enabled = enabled; self.rail = rail }

    func makeUIViewController(context: Context) -> Probe {
        let probe = Probe()
        rail?.probe = probe
        return probe
    }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.wanted = { [state, enabled] window in
            guard enabled, state.isVisible || state.nikaTop != nil else { return 0 }
            // Вкладок нет, а плашка Ники внизу: место нужно только ей.
            guard let window, let cover = state.isVisible ? state.coverTop : state.nikaTop else { return FloatingTabBar.fallbackContentInset }
            let contentBottom = window.bounds.height - window.safeAreaInsets.bottom
            return max(0, (contentBottom - cover + FloatingTabBar.contentGap).rounded(.up))
        }
        probe.apply()
    }

    final class Probe: UIViewController {
        var wanted: (UIWindow?) -> CGFloat = { _ in 0 }
        private let edgeSwipe = EdgeSwipe()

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
            edgeSwipe.serve(stack)
            let value = wanted(view.window ?? stack.view.window)
            guard abs(stack.additionalSafeAreaInsets.bottom - value) > 0.5 else { return }
            stack.additionalSafeAreaInsets.bottom = value
        }
    }
}

/// Жест «назад» от левого края. У экранов со своей шапкой системной полосы нет, и UIKit без неё жест гасит; здесь он
/// возвращён один раз на весь стек. Занятый экран (`holdsScreen`) жестом не закрыть.
@MainActor private final class EdgeSwipe: NSObject, UIGestureRecognizerDelegate {
    private weak var stack: UINavigationController?

    func serve(_ stack: UINavigationController) {
        self.stack = stack
        guard let swipe = stack.interactivePopGestureRecognizer, swipe.delegate !== self else { return }
        swipe.delegate = self
        swipe.isEnabled = true
    }

    func gestureRecognizerShouldBegin(_ swipe: UIGestureRecognizer) -> Bool {
        guard let stack, stack.viewControllers.count > 1 else { return false }
        return stack.transitionCoordinator == nil && !AppNavigator.shared.busy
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

/// Панель вкладок узкого экрана (iPhone): графитовая плашка с вкладками Дом, Дизайн, Деньги, Работы и рядом такая же
/// плашка поиска. Выбранное — жёлтое с чёрным, как всё выбранное в приложении. Профиль — окном из шапки.
/// Ставит RootView поверх вкладок; экраны прячут её `.hidesFloatingTabBar()`. Помощника в панели нет: шар Ники
/// (`NikaFloatingOrb`) плавает над ней в окне помощника — на всех экранах один. Текстовый чат — в профиле, «Поддержка».
struct FloatingTabBar: View {
    /// Страница на экране; «Поиск» — тоже страница, тогда жёлтая его плашка.
    let current: AppTab
    let tap: (AppTab) -> Void

    /// Вкладка панели: страница и значок; подпись — `AppTab.name`.
    struct Item: Identifiable {
        let id: AppTab
        let icon: String
    }

    /// Вкладки по порядку: состав — `AppTab.bar`, здесь только значки.
    static let items = AppTab.bar.map { tab in
        switch tab {
        case .design: return Item(id: tab, icon: "paintbrush.pointed")
        case .money: return Item(id: tab, icon: "banknote")
        case .works: return Item(id: tab, icon: "checklist")
        default: return Item(id: tab, icon: "house")
        }
    }
    static var tabOrder: [Int] { items.map(\.id.rawValue) }

    /// От верха плашки до содержимого экрана над ней.
    static let topPadding: CGFloat = 8
    /// Высота графитовой плашки.
    static let barHeight: CGFloat = 70
    /// Поле внутри плашки вкладок.
    static let innerPadding: CGFloat = 6

    /// Размеры по ширине экрана: на узком (iPhone SE, увеличенный экран) поля и зазор — 8, плашка поиска уже — панель
    /// помещается целиком, вкладки делят остаток поровну.
    struct Sizes {
        let edge: CGFloat
        let gap: CGFloat
        let search: CGFloat

        init(width: CGFloat) {
            let narrow = width < 360
            edge = narrow ? 8 : 14
            gap = narrow ? 8 : 10
            search = narrow ? 58 : 70
        }
    }
    /// Высота панели над нижним отступом (`bottomPadding`).
    static let height: CGFloat = topPadding + barHeight
    static let cornerRadius: CGFloat = 20
    /// На сколько что‑то выступает над верхом панели: ничего — шар Ники плавает отдельно, в окне помощника.
    static let orbLift: CGFloat = 0
    /// Шар Ники над вкладками, пока его не двигали: от низа безопасной зоны до шара. Считается от панели: на iPhone с
    /// кнопкой «Домой» прежние 70 ставили шар на её верхний край.
    static var nikaOrbBottom: CGFloat { bottomPadding + height - windowSafeBottom + 8 }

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
        let sizes = Sizes(width: size.width)
        let y = size.height - bottomPadding - barHeight / 2
        if tab == AppTab.search.rawValue { return CGPoint(x: size.width - sizes.edge - sizes.search / 2, y: y) }
        guard let slot = tabOrder.firstIndex(of: tab) else { return nil }
        let bar = size.width - sizes.edge * 2 - sizes.gap - sizes.search
        let tabWidth = (bar - innerPadding * 2) / CGFloat(tabOrder.count)
        return CGPoint(x: sizes.edge + innerPadding + tabWidth * (CGFloat(slot) + 0.5), y: y)
    }

    /// Рамка шара Ники на экране размера `size` (вырез экскурсии): там, где он стоит над вкладками.
    static func assistantFrame(in size: CGSize) -> CGRect {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        let insets = (windows.first { $0.isKeyWindow } ?? windows.first)?.safeAreaInsets ?? .zero
        return NikaFloatingOrb.restFrame(screen: size, insets: insets, defaultBottom: nikaOrbBottom)
    }

    @ObservedObject private var state = FloatingTabBarState.shared
    /// Сколько раз выбирали вкладку — от этого подпрыгивает её значок.
    @State private var bounces: [AppTab: Int] = [:]
    /// Ширина экрана: от неё — поля и размер плашки поиска.
    @State private var width: CGFloat = 390
    @Namespace private var namespace
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let visible = state.isVisible
        let sizes = Sizes(width: width)
        return HStack(spacing: sizes.gap) {
            HStack(spacing: 0) {
                ForEach(Self.items) { tab($0) }
            }
            .padding(Self.innerPadding)
            .frame(height: Self.barHeight)
            .background { plate(Theme.bar) }
            searchButton(sizes.search)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .accessibilityLabel(Text("Разделы"))
        .padding(.top, Self.topPadding)
        .padding(.horizontal, sizes.edge)
        .padding(.bottom, Self.bottomPadding)
        .frame(maxWidth: .infinity)
        .background(ScreenFrameReader { width = $0.width })
        .background { melt }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: current)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .offset(y: visible ? 0 : Self.height + Self.bottomPadding + 24)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: visible)
    }

    /// Графитовая плашка вкладок и поиска. Вечером она почти того же цвета, что карточка под ней, — край держит тонкая линия.
    private func plate(_ color: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        return shape.fill(color)
            .overlay { if scheme == .dark { shape.strokeBorder(Theme.stroke, lineWidth: 1) } }
            .shadow(color: Theme.raisedShadowTight, radius: 6, x: 0, y: 2)
    }

    /// Содержимое под панелью тает в цвет страницы: плашек две, и без этого между ними и под ними торчали куски подписей и
    /// карточек. Тает в зазоре над панелью (`contentGap` и верхнее поле) — последнюю строку страницы, которая заканчивается
    /// выше зазора, не задевает; за самими плашками и ниже — уже ровный фон. Он берёт касания на себя: того, что под ним, не
    /// видно, и промах мимо вкладки не должен ничего нажать.
    private var melt: some View {
        let fade = Self.contentGap + Self.topPadding
        return VStack(spacing: 0) {
            LinearGradient(stops: Self.meltStops, startPoint: .top, endPoint: .bottom).frame(height: fade).allowsHitTesting(false)
            Theme.background.contentShape(Rectangle())
        }
        .padding(.top, -Self.contentGap)
        .accessibilityHidden(true)
    }

    /// Мягкое начало и конец — без видимой границы.
    private static let meltStops: [Gradient.Stop] = [
        .init(color: Theme.background.opacity(0), location: 0),
        .init(color: Theme.background.opacity(0.35), location: 0.35),
        .init(color: Theme.background.opacity(0.85), location: 0.75),
        .init(color: Theme.background, location: 1)
    ]

    // MARK: Вкладки

    private func tab(_ item: Item) -> some View {
        let on = current == item.id
        return Button {
            // Второе касание — в начало вкладки, ещё одно — наверх: решает AppNavigator.
            if !on { bounces[item.id, default: 0] += 1 }
            withAnimation(MaketMotion.tab) { tap(item.id) }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.icon)
                    .font(.system(size: 21, weight: .semibold))
                    .symbolEffect(.bounce, value: bounces[item.id] ?? 0)
                    .frame(height: 26)
                Text(verbatim: item.id.name)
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
        .accessibilityShowsLargeContentViewer { Label(item.id.name, systemImage: item.icon) }
    }

    /// Поиск — отдельная плашка справа от вкладок: своя страница, вкладки остаются где были.
    private func searchButton(_ side: CGFloat) -> some View {
        let searching = current == .search
        return Button { tap(.search) } label: {
            VStack(spacing: 2) {
                Image(systemName: "magnifyingglass").font(.system(size: 21, weight: .semibold)).frame(height: 26)
                Text("Поиск").maketFont(13, .bold, relativeTo: .footnote).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(searching ? Theme.onAccent : Theme.onBar)
            .padding(.horizontal, 4)
            .frame(width: side, height: Self.barHeight)
            .background { plate(searching ? Theme.fill : Theme.bar) }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .tourSpot(.search)
        .accessibilityLabel(Text("Поиск"))
        .accessibilityAddTraits(searching ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label("Поиск", systemImage: "magnifyingglass") }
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
