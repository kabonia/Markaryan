import SwiftUI
import StoreKit
import Combine

@main struct MarkaryanApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore.main()
    @Environment(\.scenePhase) private var scenePhase
    init() {
        QAPerf.start()  // замеры UI‑прогона: только с -qaPerf YES
        QAPerf.mark("app_init")
        // «Удалить аккаунт»: стереть данные до того, как их прочтёт хранилище.
        AccountData.wipeIfPending()
        // Числа в размерах и проверках — как принято в стране пользователя («1,5» / «1.5»).
        if !AppLanguage.isRussian {
            ParcelRules.locale = .current; RoomMaterials.locale = .current
            CalculationEngine.locale = .current
            // Цены в приложении — рубли (рынок городов России), без пересчёта: подпись «$» или «€» к ним вводила в заблуждение.
            CalculationEngine.currencySymbol = "₽"
        }
        // Сводка лидара (неровности, высоты) — в единицах, выбранных в приложении («м / ft»).
        FeatureText.imperial = { Units.imperial }
        PlanEditor.translate = { $0.tr }
        Self.applyAppearance()
        QAPerf.mark("app_init_done")
    }
    /// Системные части в тон вида: крупные заголовки навигации — 34, самые жирные и плотные, точки страниц — цвета
    /// действия, выбранный системный сегмент — жёлтый с чёрным. Цвет заголовков не задаём: его берёт система (на тёмных
    /// экранах камеры они остаются светлыми).
    private static func applyAppearance() {
        let nav = UINavigationBar.appearance()
        let large = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: UIFont.systemFont(ofSize: 34, weight: .black))
        nav.largeTitleTextAttributes = [.font: large, .kern: -1.1]
        nav.titleTextAttributes = [.font: UIFont.systemFont(ofSize: 17, weight: .bold)]
        UIPageControl.appearance().currentPageIndicatorTintColor = UIColor(Theme.accent)
        UIPageControl.appearance().pageIndicatorTintColor = UIColor(Theme.track)
        let segments = UISegmentedControl.appearance()
        segments.selectedSegmentTintColor = UIColor(Theme.fill)
        segments.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 14, weight: .bold),
                                         .foregroundColor: UIColor(Theme.onAccent)], for: .selected)
        segments.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 14, weight: .semibold),
                                         .foregroundColor: UIColor(Theme.ink)], for: .normal)
    }
    /// Карточка процесса: «Что сейчас происходит» этого процесса (по номеру из ссылки). Кнопка в конце (&open=1) — сразу
    /// к результату. Старая ссылка без номера или процесс, о котором ничего не известно, — экран, где его результат.
    @MainActor private func openProcess(_ url: URL) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let id = query.first { $0.name == "id" }?.value ?? ""
        let nav = AppNavigator.shared, tasks = TaskCenter.shared
        let here = tasks.items.contains { $0.id == id }
        if here, query.contains(where: { $0.name == "open" && $0.value == "1" }) {
            Task { if await nav.closeWindows() { tasks.open(id) } }
        } else if here || LiveProgress.shared.snapshot(id) != nil {
            nav.go(.process(id))
        } else {
            nav.go(url.lastPathComponent == "smeta" ? .estimate : .tab(.design))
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
                // Вернулись из «Настроек» с доступом к камере — туда, откуда ушли.
                MaketCamera.resume()
                store.adoptMeasureMethods()
                Task { await store.refreshPriceBook(silent: true) }
                Task { await SupportCenter.shared.refresh() }
                // Оплата прошла, а сервер тогда не ответил — дослать покупку сейчас.
                Task { await BillingCenter.shared.resendUnfinished() }
                // Возможности сервера ИИ — при каждом возвращении в приложение.
                Task { await store.refreshAICapabilities() }
                // Подлинность приложения для запросов к ИИ (App Attest) — тихо, в фоне, раз в несколько дней.
                Task { await AppIntegrity.refreshIfNeeded() }
                DocEstimateCenter.shared.resumeAll()
            }
        }
        // «Инженерные сети» отдельным окном на iPad: схема объекта рядом с главным окном (Split View, Stage Manager).
        WindowGroup("Инженерные сети", id: EngineeringWindow.id, for: UUID.self) { $objectID in
            EngineeringWindowRoot(objectID: objectID)
                .environmentObject(store).tint(Theme.accent).foregroundStyle(Theme.ink).appearanceRoot()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }
}

/// Запуск: короткая заставка (`SplashView`), затем приложение. Цены обновляются в фоне — медленная сеть запуск не держит.
struct LaunchGateView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false
    /// Новый онбординг (версия 2) показывается один раз и тем, кто уже пользовался приложением.
    @AppStorage("onboardingVersion") private var onboardingVersion = 0
    /// Текущая версия онбординга (её же проверяет подсказка над шаром помощника: не показываться поверх онбординга).
    static let onboardingCurrent = 3
    /// Живая заставка в этот запуск — раз в день; в остальные разы сразу готовая картинка и приложение без ожидания.
    @State private var playsSplash = SplashView.isDue
    @State private var revealsSplash = false
    @State private var opensApp = false
    private var mainApp: some View {
        RootView()
            .transition(.opacity.combined(with: .scale(scale: 1.015)))
            .fullScreenCover(isPresented: Binding(get: { !onboardingCompleted || onboardingVersion < Self.onboardingCurrent },
                                                  set: { if !$0 { onboardingCompleted = true; onboardingVersion = Self.onboardingCurrent } })) {
                MaketOnboardingView {
                    let firstTime = !onboardingCompleted
                    onboardingCompleted = true
                    onboardingVersion = Self.onboardingCurrent
                    if firstTime { HelperCenter.shared.offerTour() }
                }
                .environmentObject(store)
            }
            // Идёт знакомство — ссылка или Siri откроются после него.
            .onChange(of: onboarding, initial: true) { _, on in AppNavigator.shared.hold(Self.gate, on) }
    }
    private static let gate = UUID()
    private var onboarding: Bool { !onboardingCompleted || onboardingVersion < Self.onboardingCurrent }
    var body: some View {
        ZStack {
            if opensApp {
                #if DEBUG
                if let route = ScreenshotRoute.current, ScreenshotRoute.tab == nil {
                    NavigationStack { ScreenshotRoute.screen(route) }
                        .onAppear { AppearanceCenter.shared.mode = ScreenshotRoute.evening ? .evening : .day }
                } else {
                    mainApp.onAppear { if let tab = ScreenshotRoute.tab { store.tab = tab } }
                }
                #else
                mainApp
                #endif
            } else {
                SplashView(revealed: revealsSplash || !playsSplash, still: !playsSplash)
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
            if playsSplash {
                SplashView.markPlayed()
                withAnimation(.easeOut(duration: 0.18)) { revealsSplash = true }
                try? await Task.sleep(for: SplashView.playTime)
            }
            withAnimation(.easeInOut(duration: playsSplash ? 0.45 : 0.3)) { opensApp = true }
            store.track("app_open")
        }
    }
}

/// Главное действие экрана: жёлтая кнопка во всю ширину, 60 pt, чёрная надпись 19. Одна на экран.
/// Выключенная (`.disabled`) — тихая серая с плотным серым текстом; причину пишут под ней (`MaketDisabledReason`).
struct PrimaryButton: View {
    let title: String
    var icon = "plus"
    let action: () -> Void
    var body: some View {
        Button { Haptics.tap(); action() } label: { MaketButtonFace(title: title, icon: icon) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            // Шар Ники не закрывает главную кнопку экрана — встаёт над ней.
            .nikaOrbAvoids()
    }
}
/// Второе действие той же геометрии, что PrimaryButton: белая кнопка с графитовой линией (вечером — светлой).
struct SecondaryActionLabel: View {
    let title: String
    let icon: String
    var body: some View { MaketButtonFace(title: title, icon: icon, kind: .second) }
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
/// Заголовок экрана с короткой строкой над ним: 15 обычными буквами и крупный заголовок 28, самый жирный.
struct SectionTitle: View {
    let eyebrow: String
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !eyebrow.isEmpty {
                Text(eyebrow.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            Text(title.tr).font(.title.weight(.black)).tracking(-0.9).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
        }
        .accessibilityElement(children: .combine)
    }
}
/// Тихая заметка: значок «i» и серый текст 15 на светлой подложке.
struct InfoNote: View {
    let text: String
    var body: some View {
        Label { Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted) } icon: { Image(systemName: "info.circle.fill").foregroundStyle(Theme.muted) }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Корень приложения: вкладки, плавающая панель вкладок, листы и полноэкранные окна поверх всего (шар Ники — в окне помощника).
///
/// Почему одна TabView и на iPhone: стеки NavigationStack всех вкладок живут всё время (TabView хранит их стек экранов,
/// прокрутку и состояние, как раньше), работают onAppear/onDisappear вкладок (помощник знает экран,
/// `.hidesFloatingTabBar()` считает экраны), а при смене ширины (iPad, раскладной экран) ничего не пересоздаётся.
/// На узком экране системная полоса вкладок скрыта — её место занимает FloatingTabBar.
struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var nav = AppNavigator.shared
    @ObservedObject private var helper = HelperCenter.shared
    @ObservedObject private var support = SupportCenter.shared
    @Environment(\.requestReview) private var requestReview
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Узкий экран (iPhone, iPad в Slide Over): своя плавающая панель вместо системной.
    private var compact: Bool { sizeClass != .regular }

    /// Страница TabView. Номер, для которого страницы нет, — «Дом»: пустого экрана не бывает. На iPhone касания приносит
    /// своя панель; ту же вкладку, которую система повторит сама, не считаем вторым касанием — иначе экран закрылся бы.
    private var pageNumber: Binding<Int> {
        Binding(get: { AppTab.page(store.tab, last: nav.last, compact: compact).rawValue },
                set: { raw in
                    guard let tab = AppTab(rawValue: raw), !compact || tab != nav.page else { return }
                    nav.tap(tab)
                })
    }

    /// На узком экране — ровно пять страниц: с шестой система прячет лишние под «Ещё» со своей шапкой.
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: pageNumber) {
                Tab(AppTab.home.name, systemImage: "house.fill", value: 0) { stack(.home) { HomeRootView().tabRoot(.home) } }
                Tab(AppTab.design.name, systemImage: "paintbrush.pointed.fill", value: 2) { stack(.design) { DesignRootView().tabRoot(.design) } }
                Tab(AppTab.money.name, systemImage: "rublesign.circle.fill", value: 1) { stack(.money) { MoneyHubView().tabRoot(.money) } }
                Tab(AppTab.works.name, systemImage: "hammer.fill", value: 3) { stack(.works) { WorksTabView().tabRoot(.works) } }
                Tab(AppTab.search.name, systemImage: "magnifyingglass", value: 6) { stack(.search) { AppSearchView() } }
                if !compact {
                    Tab(AppTab.profile.name, systemImage: "person.crop.circle", value: 4) { stack(.profile) { MaketProfileView() } }
                        .badge(support.unread)
                }
            }
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: pageNumber) {
                stack(.home) { HomeRootView().tabRoot(.home) }.tabItem { Label(AppTab.home.name, systemImage: "house.fill") }.tag(0)
                stack(.design) { DesignRootView().tabRoot(.design) }.tabItem { Label(AppTab.design.name, systemImage: "paintbrush.pointed.fill") }.tag(2)
                stack(.money) { MoneyHubView().tabRoot(.money) }.tabItem { Label(AppTab.money.name, systemImage: "rublesign.circle.fill") }.tag(1)
                stack(.works) { WorksTabView().tabRoot(.works) }.tabItem { Label(AppTab.works.name, systemImage: "hammer.fill") }.tag(3)
                stack(.search) { AppSearchView() }.tabItem { Label(AppTab.search.name, systemImage: "magnifyingglass") }.tag(6)
                if !compact {
                    stack(.profile) { MaketProfileView() }.tabItem { Label(AppTab.profile.name, systemImage: "person.crop.circle") }.tag(4)
                }
            }
        }
    }

    private func stack<Root: View>(_ tab: AppTab, @ViewBuilder _ root: @escaping () -> Root) -> some View {
        TabStack(rail: nav.rail(tab), compact: compact, root: root)
    }

    /// Вкладки, панель и прежние способы открыть экран — все ведут в AppNavigator (отдельно от окон: короче выражения).
    private var shell: some View {
        tabs
            .tint(Theme.accent)
            .toolbarBackground(Theme.panel, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .modifier(PausesClipsUnderWindows())
            .overlay { floatingBar }
            .onChange(of: compact, initial: true) { _, now in nav.widthChanged(compact: now) }
            .onChange(of: store.tab) { _, tab in nav.tabChanged(to: tab) }
            .onChange(of: store.activeProjectID) { _, _ in nav.objectChanged() }
            .modifier(OldWays())
            .deepLinkRouting()
            .onChange(of: store.meaningfulActions) { _, _ in
                if store.shouldAskForReview {
                    Task { try? await Task.sleep(for: .seconds(1.2)); requestReview() }
                }
            }
    }

    var body: some View {
        shell
        .sheet(item: $nav.window) { _ in AppWindow(rail: nav.windowRail) }
        .modifier(WalkPresentations())
        .sheet(isPresented: $store.showRegionPicker) { RegionPickerView() }
        .sheet(isPresented: $helper.isOpen) { SupportAssistantView().presentationDragIndicator(.visible) }
        .overlay(alignment: .bottomLeading) { LiftedTaskPill(compact: compact) }
        .modifier(TaskPresentations())
        .modifier(AppearancePlaceSync())
        .onAppear {
            QAPerf.firstFrame("main")
            // Прежний запрос «открой раздел Денег» хранился в настройках: застрявший открыл бы раздел сам.
            UserDefaults.standard.removeObject(forKey: "moneyHub.open")
            AssistantOverlay.shared.install()
            TaskCenter.shared.openKind = { kind in nav.go(kind == "smeta" ? .estimate : .tab(.design)) }
        }
        .overlay(alignment: .top) { HelperNoticeBanner().padding(.top, 4).animation(.spring(response: 0.4), value: helper.notice) }
        .overlay { HelperTourOverlay().animation(.easeInOut(duration: 0.2), value: helper.tourStep) }
        .modifier(AssistantPresentations())
        .fullScreenCover(isPresented: $store.showAR) { ARMeasureView() }
        .fullScreenCover(isPresented: $store.showRoomScan) { RoomScanView() }
        .fullScreenCover(isPresented: $store.showHouseScan) { HouseScanView() }
        .modifier(RootHosts())
        .modifier(PlanSaveWhereHost())
        .sheet(item: $store.arTransfer) { transfer in
            NavigationStack { CalculatorView(kind: transfer.kind, initialValues: transfer.extra.merging([transfer.key: transfer.value]) { _, main in main }.mapValues { String(format: "%.2f", $0) }, measurementNote: "Размер передан из AR и является приблизительным. Перепроверьте его рулеткой перед закупкой.")
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { store.arTransfer = nil } } } }
        }
    }

    @ViewBuilder private var floatingBar: some View {
        if compact {
            VStack(spacing: 0) {
                Spacer(minLength: 0).allowsHitTesting(false)
                FloatingTabBar(current: nav.page) { nav.tap($0) }
                    .background(ScreenFrameReader { FloatingTabBarState.shared.setBarTop($0.minY) })
            }
            .ignoresSafeArea([.container, .keyboard], edges: .bottom)
        }
    }
}

/// «Прогулка» во весь экран и пояснение «Это пример» перед чужим домом — по просьбе навигатора.
private struct WalkPresentations: ViewModifier {
    @ObservedObject private var nav = AppNavigator.shared

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $nav.walk) { walk in
                if let plan = walk.plan { WalkthroughView(plan: plan) } else { WalkHouseView.any(walk.apartment) }
            }
            .sheet(item: $nav.note) { kind in
                LauncherNoteSheet(kind: kind, onScan: { nav.open(.scanRoom) }, onContinue: { nav.watchDemo(kind) })
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
    }
}

/// Прежние просьбы «открой» — флагами магазина и помощника — в AppNavigator. Кто их ставит, менять не обязательно.
private struct OldWays: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var helper = HelperCenter.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: store.planToOpen) { _, id in if let id { show(.room(id)) } }
            .onChange(of: store.apartmentToOpen) { _, id in if let id { show(.apartment(id)) } }
            .onChange(of: helper.pendingFeature, initial: true) { _, id in
                guard let id else { return }
                helper.pendingFeature = nil
                AppNavigator.shared.go(.feature(id))
            }
            // Камера поверх окна не откроется: сначала закрыть окно. Нет доступа или датчика глубины — навигатор знает, что взамен.
            .onChange(of: store.showRoomScan) { _, on in lift(on, \.showRoomScan, .scanRoom) }
            .onChange(of: store.showHouseScan) { _, on in lift(on, \.showHouseScan, .houseOutside) }
            .onChange(of: store.showAR) { _, on in lift(on, \.showAR, .ruler) }
    }

    /// Готовая комната. Ждём миг: приёмка по LiDAR забирает свой скан сама и гасит просьбу (AsBuiltCheckView, swallowOpenRequest).
    private func show(_ place: AppPlace) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            switch place {
            case .room(let id, _) where store.planToOpen == id: store.planToOpen = nil
            case .apartment(let id) where store.apartmentToOpen == id: store.apartmentToOpen = nil
            default: return
            }
            AppNavigator.shared.go(place)
        }
    }

    private func lift(_ on: Bool, _ flag: ReferenceWritableKeyPath<AppStore, Bool>, _ place: AppPlace) {
        guard on, AppNavigator.shared.window != nil || place == .scanRoom && !AppNavigator.scansHere else { return }
        store[keyPath: flag] = false
        AppNavigator.shared.open(place)
    }
}

/// TaskPill над плавающей панелью; когда панель спрятана — у нижнего края. С той стороны, где шар Ники, оставлено
/// ему место — плашка не уходит под шар.
private struct LiftedTaskPill: View {
    let compact: Bool
    @ObservedObject private var bar = FloatingTabBarState.shared
    @AppStorage(NikaFloatingOrb.onLeftKey) private var orbOnLeft = false

    var body: some View {
        TaskPill()
            .padding(.leading, orbOnLeft ? 84 : 12)
            .padding(.trailing, orbOnLeft ? 12 : (compact ? 84 : 100))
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
/// Листы задач (TaskCenter): «Что сейчас происходит» и прогулка / дом на весь экран. Своя подписка на TaskCenter —
/// прогресс задач (360°, рендеры, прогулка) меняет `items` много раз в секунду и раньше перерисовывал весь RootView.
private struct TaskPresentations: ViewModifier {
    @ObservedObject private var tasks = TaskCenter.shared

    func body(content: Content) -> some View {
        content
            // «Что сейчас происходит»: касание плашки задачи или карточки процесса в Dynamic Island.
            .sheet(isPresented: Binding(get: { tasks.detailID != nil }, set: { if !$0 { tasks.detailID = nil } })) {
                ProcessDetailView(startID: tasks.detailID)
            }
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
    }
}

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
                Image(systemName: "arrow.uturn.backward").font(.headline.weight(.bold)).foregroundStyle(Theme.sceneAccent)
                    .accessibilityHidden(true)
                Text(verbatim: item.message.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Button { center.undoCurrent() } label: {
                    Text("Отменить").font(.headline.weight(.heavy)).foregroundStyle(Theme.sceneAccent)
                        .padding(.horizontal, 14).frame(minHeight: 52)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PremiumPressStyle())
                .accessibilityHint(Text("Возвращает последнее действие"))
            }
            .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 4)
            .background(Theme.bar, in: MaketPlate())
            .shadow(color: Theme.raisedShadow, radius: 12, x: 0, y: 6)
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

/// Долгое нажатие на значок — то, что нужно на объекте одной рукой: чек, замечание, рулетка, голос. Те же ссылки
/// smetapro://, что у Siri и виджетов.
@MainActor enum QuickActions {
    private static let items: [(type: String, title: String, symbol: String, link: String)] = [
        ("receipt", "Снять чек", "doc.viewfinder", "smetapro://receipt"),
        ("remark", "Замечание с фото", "exclamationmark.bubble", "smetapro://remark"),
        ("ruler", "Рулетка", "ruler", "smetapro://scan/ar"),
        ("voice", "Спросить Нику", "mic.fill", "smetapro://voice"),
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
