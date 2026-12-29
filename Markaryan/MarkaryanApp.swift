import SwiftUI
import StoreKit
import Combine

@main struct MarkaryanApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var start = AppStart()
    @Environment(\.scenePhase) private var scenePhase
    /// Пока данные не прочитаны, приложение для своих дел ещё «не на экране»: дела возвращения начнутся вместе с ним.
    private var phase: ScenePhase { start.store == nil ? .background : scenePhase }
    init() {
        #if DEBUG
        ScreenshotRoute.prepare()  // снимки: каждый маршрут — с чистого листа
        #endif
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
        // «Участок»: дом, снятый с улицы, предлагаем готовой постройкой.
        ParcelHouse.measured = { object in HouseScanCenter.shared.latest(in: object).flatMap { HouseScanCenter.result($0.scan) } }
        Self.applyAppearance()
        QAPerf.mark("app_init_done")
    }
    /// Системные части в тон вида: названия в системной полосе — тем же шрифтом, что в своих шапках (`MaketTopBar`,
    /// `WindowHeader`): 21, слева, рядом с круглой кнопкой; точки страниц — цвета
    /// действия, выбранный системный сегмент — жёлтый с чёрным. Цвет заголовков не задаём: его берёт система (на тёмных
    /// экранах камеры они остаются светлыми).
    private static func applyAppearance() {
        let nav = UINavigationBar.appearance()
        let large = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: UIFont.systemFont(ofSize: 21, weight: .semibold), maximumPointSize: 27)
        nav.largeTitleTextAttributes = [.font: large, .kern: -0.5]
        let small = UIFontMetrics(forTextStyle: .title3).scaledFont(for: UIFont.systemFont(ofSize: 20, weight: .semibold), maximumPointSize: 25)
        nav.titleTextAttributes = [.font: small, .kern: -0.5]
        // Длинное название сжимается, как в своих шапках, а не обрывается многоточием.
        let label = UILabel.appearance(whenContainedInInstancesOf: [UINavigationBar.self])
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        UIPageControl.appearance().currentPageIndicatorTintColor = UIColor(Theme.accent)
        UIPageControl.appearance().pageIndicatorTintColor = UIColor(Theme.track)
        let segments = UISegmentedControl.appearance()
        segments.selectedSegmentTintColor = UIColor(Theme.fill)
        segments.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 14, weight: .bold),
                                         .foregroundColor: UIColor(Theme.onAccent)], for: .selected)
        segments.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 14, weight: .semibold),
                                         .foregroundColor: UIColor(Theme.ink)], for: .normal)
    }
    /// Карточка процесса в Dynamic Island: идёт — «Что сейчас происходит», готово — сразу результат (TaskCenter.openProcess).
    @MainActor private func openProcess(_ url: URL) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let id = query.first { $0.name == "id" }?.value
        let open = query.contains { $0.name == "open" && $0.value == "1" }
        Task {
            // Приложение только запускается — карточка дождётся главного экрана, как и остальные ссылки.
            await AppLaunch.whenBuilt()
            TaskCenter.shared.openProcess(kind: url.lastPathComponent, id: id, open: open)
        }
    }
    /// Резервная копия объекта из «Файлов», AirDrop или почты: восстановить, когда главный экран собран.
    @MainActor private func restore(_ file: URL) {
        Task {
            await AppLaunch.whenBuilt()
            await start.open().restoreBackupFile(file)
        }
    }

    var body: some Scene {
        WindowGroup {
            // Тема — «День», «Вечер» или «Авто» по солнцу в городе проекта (AppearanceCenter, Views/AppChrome.swift).
            LaunchGateView(start: start).tint(Theme.accent).foregroundStyle(Theme.ink).appearanceRoot()
                .aiConsentSheet() // окно согласия на обработку нейросетью (AIConsent)
                // Крупный шрифт из настроек iPhone — да; самые огромные размеры ломают карточки — до xxxLarge.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                // Касание карточки процесса в Dynamic Island / на экране блокировки: smetapro://process/<вид>?id=<номер>.
                .onOpenURL { url in
                    // Файл резервной копии объекта (.smetapro) из «Файлов», AirDrop или почты — восстановить объект.
                    if url.isFileURL {
                        if url.pathExtension.lowercased() == SmetaProBackup.fileExtension { restore(url) }
                        return
                    }
                    // Siri, виджеты, «Команды»: smetapro://voice, scan, estimate, demo, project?id=…, shopping, feature/<id>.
                    if DeepLinkCenter.shared.handle(url: url) { return }
                    guard url.scheme == "smetapro", url.host == "process" else { return }
                    openProcess(url)
                }
        }
        .onChange(of: phase) { _, phase in
            guard let store = start.store else { return }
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
                // «Удалённое»: чей месяц вышел — стереть.
                store.emptyExpiredTrash()
                Task { await store.refreshPriceBook(silent: true) }
                Task { await SupportCenter.shared.refresh() }
                // Кто вошёл и что лежит в аккаунте: правки с другого телефона.
                Task {
                    await LoginCenter.shared.refresh()
                    await ObjectKeeper.shared.refresh(store)
                }
                // Мастера прислали цены — видно в «Ждут вас», даже если сравнение никто не открывал.
                Task { await TenderCenter.shared.refreshIfNeeded() }
                // Оплата прошла, а сервер тогда не ответил — дослать покупку сейчас.
                Task { await BillingCenter.shared.resendUnfinished() }
                // Возможности сервера ИИ — при каждом возвращении в приложение.
                Task { await store.refreshAICapabilities() }
                // Подлинность приложения для запросов к ИИ (App Attest) — тихо, в фоне, раз в несколько дней.
                Task { await AppIntegrity.refreshIfNeeded() }
                DocEstimateCenter.shared.resumeAll()
                // Оплаченные файлы для программ, которых не дождались на экране, — в телефон.
                Task { await CADJobCollector.refresh() }
                HouseScanCenter.shared.resume()
                // Сцена могла смениться (iPad, раскладной экран) — окно сообщений переезжает к ней.
                NoticeWindow.shared.install()
            }
        }
        // «Электрика и трубы» отдельным окном на iPad: схема объекта рядом с главным окном (Split View, Stage Manager).
        WindowGroup("Электрика и трубы", id: EngineeringWindow.id, for: UUID.self) { $objectID in
            EngineeringWindowGate(start: start, objectID: objectID)
                .tint(Theme.accent).foregroundStyle(Theme.ink).appearanceRoot()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }
}

/// Данные приложения открываются после первого кадра. Раньше их читала сама сцена, и сразу за ними, ещё до первого кадра,
/// собирался первый экран: пока главный поток был занят, на экране стоял пустой жёлтый экран системы.
@MainActor final class AppStart: ObservableObject {
    /// Siri или уведомление могли поднять приложение раньше экрана — тогда данные уже открыты.
    @Published private(set) var store: AppStore? = AppStore.opened

    @discardableResult func open() -> AppStore {
        if let store { return store }
        let ready = AppStore.main()
        store = ready
        return ready
    }
}

/// «Инженерные сети» могут открыться раньше главного окна (iPad восстанавливает окна сам).
private struct EngineeringWindowGate: View {
    @ObservedObject var start: AppStart
    let objectID: UUID?

    var body: some View {
        if let store = start.store {
            EngineeringWindowRoot(objectID: objectID).environmentObject(store)
        } else {
            Color.clear.screenBackground().task {
                await ScreenFrame.shown()
                start.open()
            }
        }
    }
}

/// Не записалось на iPhone — сообщением: системное окно прервало бы съёмку и закрыло набранное.
private struct StorageTrouble: ViewModifier {
    @ObservedObject var store: AppStore

    func body(content: Content) -> some View {
        content.onChange(of: store.storageError, initial: true) { _, text in
            guard let text else { return }
            store.storageError = nil
            HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "storage", title: "Не сохранилось".tr, text: text, buttons: [], at: Date()))
        }
    }
}

/// Приложение после загрузки: вкладки, а новичку — знакомство. Отдельно от запуска: следит за данными.
private struct MainAppView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage(FirstRun.doneKey) private var onboardingCompleted = false
    /// Какое знакомство прошли; у обновившихся прежнее засчитывается, заново не показываем.
    @AppStorage("onboardingVersion") private var onboardingVersion = 0
    private static let gate = UUID()

    private var onboarding: Bool { Self.greets(store, done: onboardingCompleted) }

    /// В объектах уже что‑то есть — приложением пользовались, а отметки нет: данные приехали из копии iCloud.
    static func greets(_ store: AppStore, done: Bool) -> Bool {
        FirstRun.shows(done: done, used: !store.calculations.isEmpty || !store.projectWorkspaces.allSatisfy(\.isBlank))
    }

    private func finishOnboarding() {
        onboardingCompleted = true
        onboardingVersion = LaunchGateView.onboardingCurrent
    }

    /// Знакомство — только новичкам. Экскурсию «Что где» следом не предлагаем: человек выбрал, с чего начать; она — в «Помощи».
    var body: some View {
        RootView()
            .fullScreenCover(isPresented: Binding(get: { onboarding },
                                                  set: { if !$0 { finishOnboarding() } })) {
                MaketOnboardingView { finishOnboarding() }.environmentObject(store)
            }
            // Идёт знакомство — ссылка или Siri откроются после него.
            .onChange(of: onboarding, initial: true) { _, on in AppNavigator.shared.hold(Self.gate, on) }
            .onAppear { if onboardingVersion < LaunchGateView.onboardingCurrent, !onboarding { finishOnboarding() } }
    }
}

/// Запуск по порядку: первый кадр (`SplashView`, такой же, как системный экран) → ролик пошёл → под ним читаются данные и
/// собирается приложение → ролик доиграл и всё готово — приложение на экране. Всё тяжёлое — после первого кадра. Цены
/// обновляются в фоне — медленная сеть запуск не держит. Ссылка, уведомление, Siri и кнопка на значке идут так же: место
/// открывается под заставкой.
struct LaunchGateView: View {
    @ObservedObject var start: AppStart
    /// Текущая версия онбординга (её же проверяет подсказка над шаром помощника: не показываться поверх онбординга).
    static let onboardingCurrent = 3
    @StateObject private var splash = SplashRun()
    @State private var curtain: SplashCurtain?
    /// Приложение собрано (возможно, ещё под заставкой).
    @State private var mounted = AppLaunch.done
    /// Заставка снята.
    @State private var opensApp = AppLaunch.done
    /// Запуск уже идёт: система может показать корень повторно, второй заставки не нужно.
    @State private var launching = false

    @ViewBuilder private func content(_ store: AppStore) -> some View {
        #if DEBUG
        if let route = ScreenshotRoute.current {
            ScreenshotStage(route: route).onAppear { QAPerf.firstFrame("route") }
        } else {
            MainAppView()
        }
        #else
        MainAppView()
        #endif
    }

    var body: some View {
        ZStack {
            if mounted, let store = start.store {
                content(store)
                    .environmentObject(store)
                    .modifier(StorageTrouble(store: store))
            }
            // Накладка стоит своим окном — здесь заставка больше не нужна.
            if !opensApp, curtain == nil {
                SplashView(run: splash)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .background(KeyboardDismissInstaller().frame(width: 0, height: 0))
        .task { await launch() }
    }

    private func launch() async {
        guard !opensApp, !launching else { return }
        launching = true
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "screenshotLandscape"),
           let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
        }
        #endif
        // Сначала — кадр на экран, потом всё остальное: чтение данных и сборка первого экрана занимают главный поток.
        await ScreenFrame.shown()
        QAPerf.mark("splash_shown")
        // Снимок самой заставки: стоит на своём кадре, приложение под ней не открываем.
        if splash.frozen != nil { return }
        let cover = SplashCurtain(splash)
        splash.start()
        // Ролик ушёл системе анимации — дальше он идёт сам, даже пока читаются данные.
        await ScreenFrame.shown()
        curtain = cover
        let store = start.open()
        KeyboardHelper.install()
        BudgetActivityCenter.shared.attach(store)
        Task { await store.refreshPriceBook(silent: true) }
        mounted = true
        // Первый экран собран и показан (под заставкой), место из ссылки или уведомления открыто — приложение готово.
        await ScreenFrame.shown()
        await AppNavigator.shared.settled(within: 1)
        QAPerf.mark("app_ready")
        await splash.loaded()
        QAPerf.mark("app_opens")
        AppLaunch.done = true
        let fade = 0.35, greets = MainAppView.greets(store, done: UserDefaults.standard.bool(forKey: FirstRun.doneKey))
        withAnimation(.easeInOut(duration: fade)) { opensApp = true }
        // Новичку дом с заставки остаётся на экране входа; коснулись раньше — дом ещё не сложен.
        cover?.lift(fade, opening: !greets && !splash.still && !splash.tapped)
        #if DEBUG
        // Съёмка (tools/mac-shots.sh) ждёт этот файл, а не секунды вслепую: на загруженной машине заставка стоит дольше.
        if ScreenshotRoute.current != nil, let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? Data().write(to: folder.appendingPathComponent("shot-ready"))
        }
        #endif
        store.track("app_open")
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

    /// Страница TabView. Номер, для которого страницы нет, — «Главная»: пустого экрана не бывает. На iPhone касания приносит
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
                Tab(AppTab.objects.name, systemImage: "square.grid.2x2.fill", value: 5) { stack(.objects) { ObjectsTabView().tabRoot(.objects) } }
                Tab(AppTab.money.name, systemImage: "rublesign.circle.fill", value: 1) { stack(.money) { MoneyHubView().tabRoot(.money) } }
                Tab(AppTab.works.name, systemImage: "hammer.fill", value: 3) { stack(.works) { WorksTabView().tabRoot(.works) } }
                // На iPad — одной лупой: шесть длинных имён в полосу не помещаются, «Профиль» открывает каска и боковая панель.
                Tab(AppTab.search.name, systemImage: "magnifyingglass", value: 6, role: compact ? nil : .search) { stack(.search) { AppSearchView() } }
                if !compact {
                    Tab(AppTab.profile.name, systemImage: "person.crop.circle", value: 4) { stack(.profile) { MaketProfileView() } }
                        .badge(support.unread)
                        .defaultVisibility(.hidden, for: .tabBar)
                }
            }
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: pageNumber) {
                stack(.home) { HomeRootView().tabRoot(.home) }.tabItem { Label(AppTab.home.name, systemImage: "house.fill") }.tag(0)
                stack(.objects) { ObjectsTabView().tabRoot(.objects) }.tabItem { Label(AppTab.objects.name, systemImage: "square.grid.2x2.fill") }.tag(5)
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
                if store.shouldAskForReview { Task { await askForReview() } }
            }
    }

    /// Просьба оценить — только когда сверху ничего нет: ни окна, ни сообщения, ни «Отменить». Занято — в другой раз.
    private func askForReview() async {
        try? await Task.sleep(for: .seconds(1.2))
        await nav.idle()
        guard !AssistantOverlay.shared.rootPresents, helper.notices.current == nil, UndoCenter.shared.current == nil else { return }
        requestReview()
    }

    var body: some View {
        shell
        .sheet(item: $nav.window) { _ in AppWindow(rail: nav.windowRail) }
        .modifier(WalkPresentations())
        .modifier(ExamplePresentation())
        .sheet(isPresented: $store.showRegionPicker) { RegionPickerView() }
        .sheet(isPresented: $helper.isOpen) { SupportAssistantView().presentationDragIndicator(.visible) }
        .overlay(alignment: .bottomLeading) { LiftedTaskPill(compact: compact).modifier(AboveNika()) }
        .modifier(TaskPresentations())
        .modifier(AppearancePlaceSync())
        .onAppear {
            QAPerf.firstFrame("main")
            // Прежний запрос «открой раздел Денег» хранился в настройках: застрявший открыл бы раздел сам.
            UserDefaults.standard.removeObject(forKey: "moneyHub.open")
            AssistantOverlay.shared.install()
            // Сообщения и «Удалено · Отменить» — своим окном: видны и над студией, и над любым листом.
            NoticeWindow.shared.install()
            TaskCenter.shared.openKind = { kind in nav.go(kind == "smeta" ? .estimate : .pictures) }
            AppLaunch.built = true
        }
        .overlay { HelperTourOverlay().animation(.easeInOut(duration: 0.2), value: helper.tourStep) }
        .modifier(AssistantPresentations())
        // VoiceOver: двойное касание двумя пальцами — говорить с Никой или остановиться.
        .accessibilityAction(.magicTap) { VoiceAssistantModel.shared.magicTap() }
        .fullScreenCover(isPresented: $store.showAR) { ARMeasureView() }
        .fullScreenCover(isPresented: $store.showRoomScan) { RoomScanView() }
        .fullScreenCover(isPresented: $store.showHouseScan) { HouseScanView() }
        .callSummaryHost() // «Итог разговора» после звонка из приложения
        .modifier(PlanSaveWhereHost())
        .sheet(item: $store.arTransfer) { transfer in
            NavigationStack { CalculatorView(kind: transfer.kind, initialValues: transfer.extra.merging([transfer.key: transfer.value]) { _, main in main }.mapValues { String(format: "%.2f", $0) }, measurementNote: "Размер передан из AR и является приблизительным. Перепроверьте его рулеткой перед закупкой.")
                    .windowBar { store.arTransfer = nil } }
        }
    }

    @ViewBuilder private var floatingBar: some View {
        if compact {
            VStack(spacing: 0) {
                Spacer(minLength: 0).allowsHitTesting(false)
                SceneTabBar(current: nav.page) { nav.tap($0) }
                    .background(ScreenFrameReader { FloatingTabBarState.shared.setBarTop($0.minY) })
            }
            // iPad: окно стало широким, панели больше нет — и места под неё тоже.
            .onDisappear { FloatingTabBarState.shared.setBarTop(nil) }
            .ignoresSafeArea([.container, .keyboard], edges: .bottom)
        }
    }
}

/// Вкладки. Над тёмной сценой «Главной» они тёмные и в светлой теме.
private struct SceneTabBar: View {
    let current: AppTab
    let tap: (AppTab) -> Void
    @ObservedObject private var photo = HeaderPhoto.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        FloatingTabBar(current: current, tap: tap).environment(\.colorScheme, photo.tabs.contains(current) ? .dark : scheme)
    }
}

/// «Прогулка» во весь экран и пояснение «Это пример» перед чужим домом — по просьбе навигатора.
private struct WalkPresentations: ViewModifier {
    @ObservedObject private var nav = AppNavigator.shared

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $nav.walk) { walk in
                if let id = walk.together { WalkJoinView(id: id) } else if let plan = walk.plan { WalkthroughView(plan: plan) } else { WalkHouseView.any(walk.apartment) }
            }
            .sheet(item: $nav.note) { kind in
                LauncherNoteSheet(kind: kind, onOpen: { nav.open($0) }, onContinue: { nav.watchDemo(kind) })
            }
    }
}

/// Функция на «Доме в соснах» — во весь экран поверх вкладок.
private struct ExamplePresentation: ViewModifier {
    @ObservedObject private var example = ExampleHouse.shared

    func body(content: Content) -> some View {
        content.fullScreenCover(item: Binding(get: { example.run }, set: { if $0 == nil { example.leave() } })) { ExampleStage(run: $0) }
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

/// Плашка задачи над вкладками, а на экране с закреплённой кнопкой — над ней. С той стороны, где шар Ники, оставлено ему
/// место — плашка не уходит под шар.
private struct LiftedTaskPill: View {
    let compact: Bool
    @ObservedObject private var bar = FloatingTabBarState.shared
    @ObservedObject private var overlay = AssistantOverlay.shared
    @AppStorage(NikaFloatingOrb.onLeftKey) private var orbOnLeft = false

    var body: some View {
        GeometryReader { geo in
            TaskPill()
                .frame(maxWidth: 520)
                .padding(.leading, orbOnLeft ? 84 : 12)
                .padding(.trailing, orbOnLeft ? 12 : (compact ? 84 : 100))
                .padding(.bottom, bottom(geo))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: orbOnLeft ? .bottomTrailing : .bottomLeading)
                .animation(.spring(response: 0.4, dampingFraction: 0.86), value: bar.isVisible)
        }
    }

    private func bottom(_ geo: GeometryProxy) -> CGFloat {
        let base: CGFloat = !compact ? 90 : bar.isVisible ? FloatingTabBar.overlayInset + 8 : 12
        // Под листом плашки не видно — его кнопки её не двигают.
        guard !overlay.rootPresents else { return base }
        return OrbPlacement.bottom(base: base, over: overlay.orbAvoid.map(\.minY), inset: geo.safeAreaInsets.top, height: geo.size.height)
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
            // Готовое прошлого запуска: удалённое — с плашки, остальное ждёт.
            .task {
                try? await Task.sleep(for: .seconds(1.5))
                tasks.refreshReady()
            }
            .fullScreenCover(item: $tasks.presented) { screen in
                switch screen {
                case .walk(let map, let bodies, let house, let level, let title):
                    if let house {
                        WalkHouseView(house: house, title: title, level: level)
                    } else {
                        WalkthroughView(map: map, bodies: bodies, title: title)
                    }
                case .house(let twin, let look):
                    NavigationStack {
                        HouseOutsideView(twin: twin, look: look)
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
            // Закрыли вместе с её прогулкой — «студии больше нет» скажет только отсюда: сама она уже была скрыта.
            .fullScreenCover(item: studioShown, onDismiss: { AssistantBus.shared.studioClosed() }) { request in
                ProStudioScreen(request: request)
            }
    }

    private var studioShown: Binding<StudioRequest?> {
        Binding(get: { studio },
                set: { request in if request == nil { AssistantBus.shared.studioRequest = nil } })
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
