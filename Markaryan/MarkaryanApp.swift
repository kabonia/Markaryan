import SwiftUI
import StoreKit
import Combine

@main struct MarkaryanApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore.main()
    @Environment(\.scenePhase) private var scenePhase
    init() {
        // Числа в размерах и проверках — как принято в стране пользователя («1,5» / «1.5»).
        if !AppLanguage.isRussian {
            ParcelRules.locale = .current; RoomMaterials.locale = .current
            CalculationEngine.locale = .current
            // Цены в приложении — рубли (рынок городов России), без пересчёта: подпись «$» или «€» к ним вводила в заблуждение.
            CalculationEngine.currencySymbol = "₽"
        }
        // Сводка лидара (неровности, высоты) — в единицах, выбранных в приложении («м / ft»).
        FeatureText.imperial = { Units.imperial }
        Self.applyAppearance()
    }
    /// Системные части в тон светлой теме: крупные заголовки навигации — 34 heavy с плотным трекингом, точки страниц —
    /// изумрудные. Цвет текста не задаём: его берёт система (на тёмных экранах камеры заголовки остаются светлыми).
    private static func applyAppearance() {
        let nav = UINavigationBar.appearance()
        let large = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: UIFont.systemFont(ofSize: 34, weight: .heavy))
        nav.largeTitleTextAttributes = [.font: large, .kern: -1.1]
        nav.titleTextAttributes = [.font: UIFont.systemFont(ofSize: 17, weight: .semibold)]
        UIPageControl.appearance().currentPageIndicatorTintColor = UIColor(Theme.accent)
        UIPageControl.appearance().pageIndicatorTintColor = UIColor(Theme.ink).withAlphaComponent(0.18)
    }
    /// Карточка процесса: вкладка функции и «Что сейчас происходит» этого процесса (по номеру из ссылки). Кнопка в конце
    /// (&open=1) — сразу к результату. Старая ссылка без номера или процесс, о котором ничего не известно, — только вкладка.
    @MainActor private func openProcess(_ url: URL) {
        switch url.lastPathComponent {
        case "smeta": MoneyHubSection.estimate.open(in: store)
        case "walk", "render": store.tab = 2
        default: break
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let id = query.first(where: { $0.name == "id" })?.value, !id.isEmpty else { return }
        let tasks = TaskCenter.shared
        if query.contains(where: { $0.name == "open" && $0.value == "1" }), tasks.items.contains(where: { $0.id == id }) {
            tasks.open(id)
            return
        }
        // Чуть позже: вкладка успевает смениться, а лист профиля (если был открыт) — закрыться.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            tasks.showDetail(id)
        }
    }

    var body: some Scene {
        WindowGroup {
            // Тема — «День», «Вечер» или «Авто» по солнцу в городе проекта (AppearanceCenter, Views/AppChrome.swift).
            LaunchGateView().environmentObject(store).tint(Theme.accent).foregroundStyle(Theme.ink).appearanceRoot()
                .aiConsentSheet() // окно согласия на обработку нейросетью (AIConsent)
                // Крупный шрифт из настроек iPhone — да; самые огромные размеры ломают карточки — до xxxLarge.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                // Касание карточки процесса в Dynamic Island / на экране блокировки: smetapro://process/<вид>?id=<номер>.
                .onOpenURL { url in
                    // Файл резервной копии объекта (.smetapro) из «Файлов», AirDrop или почты — восстановить объект.
                    if url.isFileURL {
                        if url.pathExtension.lowercased() == SmetaProBackup.fileExtension { Task { await store.restoreBackupFile(url) } }
                        return
                    }
                    // Siri, виджеты, «Команды»: smetapro://voice, scan, estimate, demo, project?id=…, shopping, feature/<id>.
                    if DeepLinkCenter.shared.handle(url: url) { return }
                    guard url.scheme == "smetapro", url.host == "process" else { return }
                    openProcess(url)
                }
                .alert("Сохранение", isPresented: Binding(get: { store.storageError != nil }, set: { if !$0 { store.storageError = nil } })) {
                    Button("Понятно") { store.storageError = nil }
                } message: { Text(store.storageError ?? "") }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                // «Неактивно» (шторка, баннер, переключатель приложений) — запись в фоне, без подтормаживания;
                // уход в фон — дождаться записи: данные уже на диске, когда iOS остановит приложение.
                store.flush(wait: phase == .background)
                // Быстрые действия на значке приложения (долгое нажатие) — на языке приложения.
                QuickActions.install()
            }
            if phase == .active {
                Task { await store.refreshPriceBook(silent: true) }
                Task { await SupportCenter.shared.refresh() }
                // Возможности сервера ИИ — при каждом возвращении в приложение.
                Task { await store.refreshAICapabilities() }
                // Подлинность приложения для запросов к ИИ (App Attest) — тихо, в фоне, раз в несколько дней.
                Task { await AppIntegrity.refreshIfNeeded() }
                DocEstimateCenter.shared.resumeAll()
            }
        }
    }
}

/// Продолжение экрана запуска — «ночной чертёж». Сначала ровно то же, что системный экран запуска (LaunchBackground +
/// LaunchLogo по центру экрана), затем проявляются градиент как у значка, сетка чертежа от центра и мятное свечение, по
/// домику сверху вниз проходит луч сканера, появляются «СтройПлан 3D» и подпись, линейка «измеряет» загрузку.
/// Тайминг прежний. Экран всегда тёмный, как значок: цвета свои (`SplashPalette`), не из темы.
struct SplashView: View {
    let revealed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var measured = false
    @State private var scanned = false
    private let logoSide: CGFloat = 240

    var body: some View {
        ZStack {
            Color("LaunchBackground")
            LinearGradient(colors: [SplashPalette.navy, SplashPalette.night, SplashPalette.emerald],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(revealed ? 1 : 0)
            // Сетка «разворачивается» от домика к краям экрана.
            BlueprintGrid()
                .mask {
                    RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 40, endRadius: 440)
                        .scaleEffect(revealed ? 1 : 0.2)
                }
                .opacity(revealed ? 1 : 0)
            RadialGradient(colors: [SplashPalette.mint.opacity(0.28), SplashPalette.mint.opacity(0)],
                           center: .center, startRadius: 0, endRadius: 220)
                .opacity(revealed ? 1 : 0)
            ZStack {
                Image("LaunchLogo").resizable().frame(width: logoSide, height: logoSide)
                SplashScanBeam(progress: scanned ? 1 : 0, side: logoSide)
            }
            .scaleEffect(revealed ? 1.04 : 1)
            VStack(spacing: 10) {
                title.font(.system(size: 34, weight: .heavy)).tracking(-1.1)
                Text("Планировка · 3D · смета").font(.subheadline.weight(.medium)).foregroundStyle(Color.white.opacity(0.64))
                SplashRuler(progress: measured ? 1 : 0).frame(width: 200, height: 18).padding(.top, 14)
            }
            .offset(y: 190)
            .opacity(revealed ? 1 : 0).offset(y: revealed ? 0 : 10)
        }
        // Как системный экран запуска (UIImageRespectsSafeAreaInsets = false): домик — точно в центре всего экрана.
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Brand.name)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).delay(0.1)) { measured = true }
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.05).delay(0.15)) { scanned = true }
        }
    }

    /// «СтройПлан» белым, «3D» — мятно‑золотым градиентом, как неон и крыша на значке.
    private var title: Text {
        let accent = LinearGradient(colors: [SplashPalette.mint, SplashPalette.gold], startPoint: .leading, endPoint: .trailing)
        return Text(Brand.wordmark).foregroundStyle(Color.white) + Text(verbatim: " 3D").foregroundStyle(accent)
    }
}

/// Цвета экрана запуска — из значка: ночной синий → тёмная бирюза → изумруд, мятный неон, золото крыши.
enum SplashPalette {
    static let navy = Color(red: 0.043, green: 0.071, blue: 0.145)     // #0B1225
    static let night = Color(red: 0.039, green: 0.106, blue: 0.169)    // #0A1B2B — как LaunchBackground
    static let emerald = Color(red: 0.051, green: 0.263, blue: 0.220)  // #0D4338
    static let mint = Color(red: 0.204, green: 0.941, blue: 0.706)     // #34F0B4
    static let gold = Color(red: 0.906, green: 0.714, blue: 0.353)     // #E7B65A
}

/// Сетка чертежа: тонкие мятные линии через 28 pt, каждая четвёртая ярче. Привязана к центру экрана, где стоит домик.
struct BlueprintGrid: View {
    var spacing: CGFloat = 28
    var body: some View {
        Canvas { context, size in
            var minor = Path()
            var major = Path()
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let columns = Int((size.width / 2 / spacing).rounded(.up))
            let rows = Int((size.height / 2 / spacing).rounded(.up))
            for i in -columns...columns {
                let x = center.x + CGFloat(i) * spacing
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                if i % 4 == 0 { major.addPath(line) } else { minor.addPath(line) }
            }
            for j in -rows...rows {
                let y = center.y + CGFloat(j) * spacing
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                if j % 4 == 0 { major.addPath(line) } else { minor.addPath(line) }
            }
            context.stroke(minor, with: .color(SplashPalette.mint.opacity(0.07)), lineWidth: 0.5)
            context.stroke(major, with: .color(SplashPalette.mint.opacity(0.15)), lineWidth: 0.8)
        }
        .allowsHitTesting(false)
    }
}

/// Луч сканера по домику: progress 0 → 1 — сверху вниз. Светлая полоса видна только на самом домике (маска — его же
/// картинка), тонкая лазерная линия шире домика — как на значке. У начала и конца пути луч плавно гаснет.
struct SplashScanBeam: View, Animatable {
    var progress: Double
    let side: CGFloat
    var animatableData: Double { get { progress } set { progress = newValue } }
    var body: some View {
        let y = side * CGFloat(progress - 0.5) * 0.9
        let fade = max(0, min(1, min(progress, 1 - progress) * 6))
        ZStack {
            LinearGradient(colors: [.clear, SplashPalette.mint.opacity(0.8), .white, SplashPalette.mint.opacity(0.8), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: side, height: 28)
                .offset(y: y)
                .frame(width: side, height: side)
                .mask { Image("LaunchLogo").resizable().frame(width: side, height: side) }
                .blendMode(.plusLighter)
                .opacity(0.75)
            LinearGradient(colors: [SplashPalette.mint.opacity(0), SplashPalette.mint, SplashPalette.mint.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: side * 1.4, height: 1.5)
                .shadow(color: SplashPalette.mint, radius: 6)
                .offset(y: y)
                .opacity(0.85)
        }
        .opacity(fade)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Тонкая линейка на тёмном фоне, которая заполняется мятно‑золотым светом как полоса загрузки.
struct SplashRuler: View, Animatable {
    var progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12)).frame(height: 3).frame(maxHeight: .infinity, alignment: .bottom)
                Capsule().fill(LinearGradient(colors: [SplashPalette.mint, SplashPalette.gold], startPoint: .leading, endPoint: .trailing))
                    .frame(width: w * progress, height: 3)
                    .shadow(color: SplashPalette.mint.opacity(0.6), radius: 4)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                ForEach(0...20, id: \.self) { i in
                    let x = w * Double(i) / 20
                    Rectangle().fill(Double(i) / 20 <= progress ? SplashPalette.mint : Color.white.opacity(0.22))
                        .frame(width: 1, height: i % 5 == 0 ? 12 : 6)
                        .position(x: x, y: geo.size.height - 3 - (i % 5 == 0 ? 6 : 3))
                }
            }
        }
    }
}

/// Short branded splash. The price book is refreshed in the background, so a slow network never blocks the launch.
struct LaunchGateView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false
    /// Новый онбординг (версия 2) показывается один раз и тем, кто уже пользовался приложением.
    @AppStorage("onboardingVersion") private var onboardingVersion = 0
    /// Текущая версия онбординга (её же проверяет подсказка над шаром помощника: не показываться поверх онбординга).
    static let onboardingCurrent = 2
    @State private var revealsLogo = false
    @State private var opensApp = false
    private var mainApp: some View {
        RootView()
            .transition(.opacity.combined(with: .scale(scale: 1.015)))
            .fullScreenCover(isPresented: Binding(get: { !onboardingCompleted || onboardingVersion < Self.onboardingCurrent },
                                                  set: { if !$0 { onboardingCompleted = true; onboardingVersion = Self.onboardingCurrent } })) {
                OnboardingView {
                    let firstTime = !onboardingCompleted
                    onboardingCompleted = true
                    onboardingVersion = Self.onboardingCurrent
                    if firstTime { HelperCenter.shared.offerTour() }
                }
                .environmentObject(store)
            }
    }
    var body: some View {
        ZStack {
            if opensApp {
                #if DEBUG
                if let route = ScreenshotRoute.current, ScreenshotRoute.tab == nil {
                    NavigationStack { ScreenshotRoute.screen(route) }
                } else {
                    mainApp.onAppear { if let tab = ScreenshotRoute.tab { store.tab = tab } }
                }
                #else
                mainApp
                #endif
            } else {
                SplashView(revealed: revealsLogo)
                    .transition(.opacity)
            }
        }
        .background(KeyboardDismissInstaller().frame(width: 0, height: 0))
        .task {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "screenshotLandscape"),
               let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
            }
            #endif
            KeyboardHelper.install()
            BudgetActivityCenter.shared.attach(store)
            Task { await store.refreshPriceBook(silent: true) }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { revealsLogo = true }
            try? await Task.sleep(for: .milliseconds(1250))
            withAnimation(.easeInOut(duration: 0.45)) { opensApp = true }
            store.track("app_open")
        }
    }
}

/// Главное действие экрана: кнопка во всю ширину (54 pt, скругление 18), изумрудный градиент, белый текст,
/// цветная тень и «утопление» при нажатии. Выключенная (`.disabled`) — серая.
struct PrimaryButton: View {
    let title: String
    var icon = "plus"
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        // Главное действие экрана: одна заметная кнопка во всю ширину, подпись по центру.
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 8) { Text(title.tr).font(.headline); Image(systemName: icon).font(.subheadline.weight(.semibold)) }
                .frame(maxWidth: .infinity).frame(minHeight: 54).padding(.horizontal, 16).foregroundStyle(Theme.onAccent)
                .background {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Theme.accentGradient.shadow(.inner(color: Color.white.opacity(0.35), radius: 0, x: 0, y: 1)))
                        .shadow(color: Theme.accent.opacity(isEnabled ? 0.4 : 0), radius: 13, x: 0, y: 12)
                }
                .saturation(isEnabled ? 1 : 0)
                .opacity(isEnabled ? 1 : 0.55)
                .tilePressGloss(RoundedRectangle(cornerRadius: 18, style: .continuous), intensity: 0.4)
        }
        .buttonStyle(TiltPressStyle(scale: 0.97, maxTilt: 3))
    }
}
/// Второе действие той же геометрии, что PrimaryButton: изумрудный текст на мятной подложке.
struct SecondaryActionLabel: View {
    let title: String
    let icon: String
    var body: some View {
        Label(title.tr, systemImage: icon).font(.headline).foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity).frame(minHeight: 54).padding(.horizontal, 16)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.accent.opacity(0.14), lineWidth: 1))
    }
}
/// Нажатие кнопок: лёгкое «утопление» на пружине.
struct PremiumPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .environment(\.tilePressed, configuration.isPressed)
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.68), value: configuration.isPressed)
    }
}
/// Нажатие карточек: мягче, чем у кнопок.
struct PremiumCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .environment(\.tilePressed, configuration.isPressed)
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .brightness(configuration.isPressed ? -0.015 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
/// Заголовок экрана с «кикером»: изумрудная надпись капсом и крупный заголовок 28 heavy.
struct SectionTitle: View {
    let eyebrow: String
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(eyebrow.tr).font(.caption.weight(.heavy)).textCase(.uppercase).tracking(0.6).foregroundStyle(Theme.accent)
            Text(title.tr).font(.title.weight(.heavy)).tracking(-0.8).foregroundStyle(Theme.ink)
        }
        .accessibilityElement(children: .combine)
    }
}
/// Тихая заметка: значок «i» и серый текст на светло‑серой подложке.
struct InfoNote: View {
    let text: String
    var body: some View {
        Label { Text(text.tr).font(.footnote).foregroundStyle(Theme.muted) } icon: { Image(systemName: "info.circle.fill").foregroundStyle(Theme.sky.opacity(0.75)) }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Корень приложения: вкладки, плавающая панель со строкой помощника, листы и полноэкранные окна поверх всего.
///
/// Почему одна TabView и на iPhone: стеки NavigationStack всех вкладок живут всё время (TabView хранит их стек экранов,
/// прокрутку и состояние, как раньше), работают onAppear/onDisappear вкладок (помощник знает экран,
/// `.hidesFloatingTabBar()` считает экраны), а при смене ширины (iPad, раскладной экран) ничего не пересоздаётся.
/// На узком экране системная полоса вкладок скрыта — её место занимает FloatingTabBar.
struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var helper = HelperCenter.shared
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var tasks = TaskCenter.shared
    @Environment(\.requestReview) private var requestReview
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Последняя основная вкладка (0…3): сюда возвращаемся, когда закрыли профиль на iPhone.
    @State private var lastMainTab = 0
    /// Экскурсия показала профиль страницей вкладки — лист профиля не открываем, пока не уйдём с неё.
    @State private var profileSheetSuppressed = false

    /// Узкий экран (iPhone, iPad в Slide Over): своя плавающая панель вместо системной.
    private var compact: Bool { sizeClass != .regular }
    /// Профиль (вкладка 4) на узком экране — лист поверх вкладок; во время экскурсии — страница (карточку тура видно).
    private var profileAsSheet: Bool { compact && store.tab == 4 && helper.tourStep == nil }

    /// Выбор страницы TabView: профиль‑лист не переключает страницу под ним.
    private var tabSelection: Binding<Int> {
        Binding(get: { profileAsSheet ? lastMainTab : store.tab }, set: { store.tab = $0 })
    }

    private var detailShown: Binding<Bool> {
        Binding(get: { tasks.detailID != nil }, set: { if !$0 { tasks.detailID = nil } })
    }

    private var profileSheetShown: Binding<Bool> {
        Binding(get: { profileAsSheet && !profileSheetSuppressed },
                set: { shown in if !shown && store.tab == 4 { store.tab = lastMainTab } })
    }

    /// Вкладки (номера `store.tab`): 0 «Дом», 3 «Работы», 1 «Деньги», 2 «Студия», 4 «Профиль». На iPhone — без системной
    /// полосы: её заменяет FloatingTabBar (Дом, Студия, Работы, Деньги и строка помощника; Профиль — аватар в шапке). На широком экране (iPad, разложенный iPhone Duo) — боковая панель со всеми пятью.
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: tabSelection) {
                Tab("Дом", systemImage: "house.fill", value: 0) { tabStack { LiveHomeView() } }
                Tab("Работы", systemImage: "hammer.fill", value: 3) { tabStack { WorkHubView() } }
                Tab("Деньги", systemImage: "rublesign.circle.fill", value: 1) { tabStack { MoneyHubView() } }
                Tab("Студия", systemImage: "paintbrush.pointed.fill", value: 2) { tabStack(chrome: false) { FloorPlansView() } }
                Tab("Профиль", systemImage: "person.crop.circle", value: 4) { tabStack(chrome: false) { ProfileTabView() } }
                    .badge(support.unread)
            }
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: tabSelection) {
                tabStack { LiveHomeView() }
                    .tabItem { Label("Дом", systemImage: "house.fill") }
                    .tag(0)
                tabStack { WorkHubView() }
                    .tabItem { Label("Работы", systemImage: "hammer.fill") }
                    .tag(3)
                tabStack { MoneyHubView() }
                    .tabItem { Label("Деньги", systemImage: "rublesign.circle.fill") }
                    .tag(1)
                tabStack(chrome: false) { FloorPlansView() }
                    .tabItem { Label("Студия", systemImage: "paintbrush.pointed.fill") }
                    .tag(2)
                tabStack(chrome: false) { ProfileTabView() }
                    .tabItem { Label("Профиль", systemImage: "person.crop.circle") }
                    .badge(support.unread)
                    .tag(4)
            }
        }
    }

    /// Стек вкладки. На узком экране системная полоса вкладок скрыта для всего стека, а снизу — отступ под
    /// плавающую панель (пропадает, когда экран прячет панель или открыта клавиатура). `chrome` — шапка корня:
    /// аватар профиля слева и баланс справа (TabRootChrome); у Студии своя шапка, у Профиля она не нужна.
    private func tabStack<Content: View>(chrome: Bool = true, @ViewBuilder _ root: () -> Content) -> some View {
        let content = root()
        return NavigationStack {
            content.toolbar(compact ? .hidden : .automatic, for: .tabBar)
                .modifier(TabRootChrome(enabled: chrome))
                // Отступ под панель — безопасной зоной самого стека: достаётся и корню, и всем открытым из него экранам.
                .background(FloatingTabBarStackInset(enabled: compact).frame(width: 0, height: 0).accessibilityHidden(true))
        }
        .toolbar(compact ? .hidden : .automatic, for: .tabBar)
    }

    /// Вкладки с панелью, шаром и реакцией на смену вкладки (отдельно от листов — короче выражения для компилятора).
    private var shell: some View {
        tabs
        .tint(Theme.accent)
        .toolbarBackground(.regularMaterial, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .overlay { floatingBar }
        .overlay(alignment: .bottomTrailing) { regularOrb }
        .onChange(of: store.tab) { old, tab in tabChanged(from: old, to: tab) }
        .deepLinkRouting()
        .onChange(of: helper.tourStep) { _, step in tourChanged(step) }
        .onChange(of: store.meaningfulActions) { _, _ in
            if store.shouldAskForReview {
                Task { try? await Task.sleep(for: .seconds(1.2)); requestReview() }
            }
        }
    }

    /// Щелчок при смене вкладки (закрытие профиль‑листа на iPhone — без второго щелчка); запоминаем основную вкладку.
    private func tabChanged(from old: Int, to tab: Int) {
        if !(compact && old == 4) { Haptics.tap() }
        if tab != 4 {
            lastMainTab = tab
            profileSheetSuppressed = false
        }
    }

    /// Экскурсия показывает профиль страницей; когда она кончилась на профиле — возвращаемся на основную вкладку.
    private func tourChanged(_ step: Int?) {
        if step != nil {
            profileSheetSuppressed = true
        } else if compact && store.tab == 4 {
            store.tab = lastMainTab
        } else {
            profileSheetSuppressed = false
        }
    }

    var body: some View {
        shell
        .sheet(isPresented: $store.showRegionPicker) { RegionPickerView() }
        // Текстовый помощник поддержки и оператор (голосовой помощник — в своём окне поверх всего, AssistantOverlay).
        .sheet(isPresented: $helper.isOpen) { SupportAssistantView().presentationDragIndicator(.visible) }
        .sheet(isPresented: profileSheetShown) { profileSheet }
        // Свёрнутые задачи (прогулка, 360°, рендеры, смета): ход и «Открыть» — поверх приложения, над панелью и шаром.
        .overlay(alignment: .bottomLeading) { LiftedTaskPill(compact: compact) }
        // «Что сейчас происходит»: касание плашки задачи или карточки процесса в Dynamic Island.
        .sheet(isPresented: detailShown) { ProcessDetailView(startID: tasks.detailID) }
        .fullScreenCover(item: $tasks.presented) { screen in
            switch screen {
            case .walk(let map, let bodies, let title): WalkthroughView(map: map, bodies: bodies, title: title)
            case .house(let twin, let look):
                NavigationStack {
                    HouseTwinView(twin: twin, look: look, initialTab: .model) {}
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { tasks.presented = nil } } }
                }
            }
        }
        // «Авто» в оформлении: восход и закат — в точке объекта или в городе проекта.
        .modifier(AppearancePlaceSync())
        .onAppear {
            // Голосовой помощник: плавающий шар и панель разговора над всеми экранами и листами.
            AssistantOverlay.shared.install()
            if store.tab < 4 { lastMainTab = store.tab }
            tasks.openKind = { kind in
                switch kind {
                case "smeta": MoneyHubSection.estimate.open(in: store)
                case "walk", "render": store.tab = 2
                default: break
                }
            }
        }
        .overlay(alignment: .top) { HelperNoticeBanner().padding(.top, 4).animation(.spring(response: 0.4), value: helper.notice) }
        .overlay { HelperTourOverlay().animation(.easeInOut(duration: 0.2), value: helper.tourStep) }
        // Студия по запросу помощника (AssistantBus).
        .modifier(AssistantPresentations())
        .fullScreenCover(isPresented: $store.showAR) { ARMeasureView() }
        .fullScreenCover(isPresented: $store.showRoomScan) { RoomScanView() }
        .fullScreenCover(isPresented: $store.showHouseScan) { HouseScanView() }
        // «Отменить» после удаления и быстрых отметок; «Итог разговора» после звонка; итог восстановления копии.
        .modifier(RootHosts())
        .onChange(of: store.planToOpen) { _, id in if id != nil { store.tab = 2 } }
        // Помощник открывает функцию с главной (там общий пульт функций).
        .onChange(of: helper.pendingFeature) { _, id in if id != nil { store.tab = 0 } }
        .onChange(of: store.apartmentToOpen) { _, id in if id != nil { store.tab = 2 } }
        .sheet(item: $store.arTransfer) { transfer in
            NavigationStack { CalculatorView(kind: transfer.kind, initialValues: [transfer.key: String(format: "%.2f", transfer.value)], measurementNote: "Размер передан из AR и является приблизительным. Перепроверьте его рулеткой перед закупкой.")
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { store.arTransfer = nil } } } }
        }
    }

    /// Плавающая панель вкладок со строкой помощника — только на узком экране; уходит вниз под клавиатуру и не двигается с ней.
    @ViewBuilder private var floatingBar: some View {
        if compact {
            // Гибкий контейнер во весь экран: только он реально растягивается в нижнюю безопасную зону, и панель
            // встаёт вплотную к краю экрана (сама панель фиксированной высоты в зону не «выходит» — был зазор 34 pt).
            VStack(spacing: 0) {
                Spacer(minLength: 0).allowsHitTesting(false)
                FloatingTabBar(selection: tabSelection, allowsHint: helper.tourStep == nil)
                    // Настоящий верх панели (без сдвига при скрытии) — по нему вкладки оставляют место внизу прокрутки.
                    .background(ScreenFrameReader { FloatingTabBarState.shared.setBarTop($0.minY) })
            }
            .ignoresSafeArea([.container, .keyboard], edges: .bottom)
        }
    }

    /// Шар помощника на широком экране: плавает внизу справа (над системной полосой вкладок iOS 17).
    @ViewBuilder private var regularOrb: some View {
        if !compact { RegularOrb() }
    }

    /// Профиль на iPhone — лист с кнопкой «Готово».
    private var profileSheet: some View {
        NavigationStack {
            ProfileTabView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Готово") { store.tab = lastMainTab } }
                }
        }
        .presentationDragIndicator(.visible)
    }
}

/// Шар помощника на широком экране (iPad): внизу справа. Экраны со своим нижним доком (`.hidesFloatingTabBar()`)
/// и клавиатура прячут его так же, как панель на iPhone, — чтобы шар не закрывал инструменты.
private struct RegularOrb: View {
    @ObservedObject private var bar = FloatingTabBarState.shared

    var body: some View {
        let visible = bar.isVisible
        VoiceOrbButton(size: 60, tracksVisibility: false)
            .padding(.trailing, 28)
            .padding(.bottom, bottom)
            .opacity(visible ? 1 : 0)
            .scaleEffect(visible ? 1 : 0.6)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .animation(.spring(response: 0.4, dampingFraction: 0.86), value: visible)
    }

    private var bottom: CGFloat {
        if #available(iOS 18.0, *) { return 24 }
        return 64
    }
}

/// TaskPill над плавающей панелью (выше строки помощника); когда панель спрятана — у нижнего края.
private struct LiftedTaskPill: View {
    let compact: Bool
    @ObservedObject private var bar = FloatingTabBarState.shared

    var body: some View {
        TaskPill()
            .padding(.leading, 12)
            .padding(.trailing, compact ? 12 : 100)
            .padding(.bottom, bottom)
            .animation(.spring(response: 0.4, dampingFraction: 0.86), value: bar.isVisible)
    }

    private var bottom: CGFloat {
        guard compact else { return 90 }
        return bar.isVisible ? FloatingTabBar.overlayInset + 8 : 12
    }
}

/// Корневые «хозяева» (по одному на приложение): тост «Отменить», «Итог разговора» после звонка из приложения
/// и окно с итогом восстановления резервной копии объекта (.smetapro).
private struct RootHosts: ViewModifier {
    @EnvironmentObject private var store: AppStore

    func body(content: Content) -> some View {
        content
            .undoToastHost()
            .callSummaryHost()
            .alert("Резервная копия", isPresented: noticeShown) {
                Button("Понятно") { store.backupNotice = nil }
            } message: {
                Text(verbatim: store.backupNotice ?? "")
            }
    }

    private var noticeShown: Binding<Bool> {
        Binding(get: { store.backupNotice != nil }, set: { if !$0 { store.backupNotice = nil } })
    }
}

/// Студия поверх приложения — по AssistantBus (помощник открывает её сам, когда просьба про мебель, стены, отделку).
/// Держит свою копию запроса, а не наблюдает за шиной целиком: громкость микрофона меняется 15–20 раз в секунду
/// и не должна перерисовывать всё приложение. Панель разговора живёт в своём окне и студии не мешает.
private struct AssistantPresentations: ViewModifier {
    @State private var studio: StudioRequest?

    func body(content: Content) -> some View {
        content
            .onReceive(AssistantBus.shared.$studioRequest.removeDuplicates()) { studio = $0 }
            .fullScreenCover(item: studioShown) { request in
                ProStudioScreen(request: request)
            }
    }

    private var studioShown: Binding<StudioRequest?> {
        Binding(get: { studio },
                set: { request in if request == nil { AssistantBus.shared.studioRequest = nil } })
    }
}

// MARK: - «Отменить»: последнее действие можно вернуть

/// Тост «Отменить» у нижнего края: одно последнее действие (удаление, быстрая отметка, копия объекта). 5 секунд,
/// с VoiceOver — 10: тост объявляется голосом, и до кнопки нужно дойти. Новое действие заменяет прежний тост.
@MainActor final class UndoCenter: ObservableObject {
    static let shared = UndoCenter()

    struct Item: Identifiable, Equatable {
        let id = UUID()
        let message: String
        static func == (lhs: Item, rhs: Item) -> Bool { lhs.id == rhs.id }
    }

    @Published private(set) var current: Item?
    private var undoAction: (() -> Void)?
    private var timer: Task<Void, Never>?

    /// Показать тост; `undo` выполнится, если человек нажмёт «Отменить» до того, как тост уйдёт.
    func offer(_ message: String, undo: @escaping () -> Void) {
        timer?.cancel()
        let item = Item(message: message)
        undoAction = undo
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { current = item }
        UIAccessibility.post(notification: .announcement, argument: message.tr + ". " + "Можно отменить".tr)
        let seconds: Double = UIAccessibility.isVoiceOverRunning ? 10 : 5
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.dismiss(item.id)
        }
    }

    /// «Отменить»: вернуть последнее действие и убрать тост.
    func undoCurrent() {
        guard current != nil, let action = undoAction else { return }
        timer?.cancel()
        undoAction = nil
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { current = nil }
        Haptics.tap()
        action()
    }

    /// Убрать тост (время вышло или смахнули вниз); действие остаётся в силе.
    func dismiss(_ id: UUID? = nil) {
        guard let shown = current, id == nil || shown.id == id else { return }
        undoAction = nil
        withAnimation(.easeOut(duration: 0.25)) { current = nil }
    }
}

/// Тост «Отменить» над плавающей панелью вкладок (на широком экране — над системной полосой).
private struct UndoToast: View {
    @ObservedObject private var center = UndoCenter.shared
    @ObservedObject private var bar = FloatingTabBarState.shared
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if let item = center.current {
            HStack(spacing: 10) {
                Image(systemName: "arrow.uturn.backward.circle.fill").font(.title3).foregroundStyle(Theme.accentTint)
                    .accessibilityHidden(true)
                Text(verbatim: item.message.tr).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Button { center.undoCurrent() } label: {
                    Text("Отменить").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.accentTint)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PremiumPressStyle())
                .accessibilityHint(Text("Возвращает последнее действие"))
            }
            .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 4)
            .background(Theme.ink.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 16, x: 0, y: 8)
            .frame(maxWidth: 520)
            .padding(.horizontal, 16)
            .padding(.bottom, bottom)
            .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                if value.translation.height > 16 { center.dismiss() }
            })
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(item.id)
            .accessibilityElement(children: .contain)
        }
    }

    private var bottom: CGFloat {
        guard sizeClass != .regular else { return 90 }
        return bar.isVisible ? FloatingTabBar.overlayInset + 8 : 12
    }
}

extension View {
    /// Тост «Отменить» поверх экрана (ставится один раз у корня приложения).
    func undoToastHost() -> some View {
        overlay(alignment: .bottom) { UndoToast() }
    }
}

// MARK: - Быстрые действия на значке приложения

/// Долгое нажатие на значок: скан комнаты, голос, список покупок, смета — те же ссылки smetapro://, что у Siri и виджетов.
@MainActor enum QuickActions {
    private static let items: [(type: String, title: String, symbol: String, link: String)] = [
        ("scan", "Сканировать комнату", "camera.viewfinder", "smetapro://scan"),
        ("voice", "Сказать голосом", "mic.fill", "smetapro://voice"),
        ("shopping", "Список покупок", "cart.fill", "smetapro://shopping"),
        ("estimate", "Смета объекта", "doc.text.fill", "smetapro://estimate"),
    ]

    /// Записать действия (подписи — на текущем языке приложения).
    static func install() {
        UIApplication.shared.shortcutItems = items.map { item in
            UIApplicationShortcutItem(type: "com.sochiart.markaryan.quick." + item.type,
                                      localizedTitle: item.title.tr,
                                      localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(systemImageName: item.symbol),
                                      userInfo: ["url": item.link as NSString])
        }
    }

    /// Открыть экран действия; RootView заберёт ссылку, когда появится (и при холодном запуске).
    @discardableResult static func handle(_ shortcut: UIApplicationShortcutItem) -> Bool {
        let stored = (shortcut.userInfo?["url"] as? NSString).map { $0 as String }
        let fallback = items.first { "com.sochiart.markaryan.quick." + $0.type == shortcut.type }?.link
        guard let link = stored ?? fallback, let url = URL(string: link) else { return false }
        return DeepLinkCenter.shared.handle(url: url)
    }
}

/// Делегат сцены только ради быстрых действий, когда приложение уже запущено (окна и всё остальное — у SwiftUI).
final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        Task { @MainActor in
            completionHandler(QuickActions.handle(shortcutItem))
        }
    }
}
