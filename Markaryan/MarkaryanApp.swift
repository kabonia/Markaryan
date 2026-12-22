import SwiftUI
import StoreKit
import Combine
import AVFoundation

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

/// Экран запуска «СтройПлан 3D» под значок «Комната‑студия» в стиле «Шёлк». Системный экран — только жемчужный фон
/// LaunchBackground (#E4E4E1, средний тон шёлка). Затем проявляется белый шёлк (`SilkBackdrop`, тот же фон, что
/// у приложения) и за 1,6 с собирается комната со значка — ролик `DemoRenders/splash-room.mp4` (960×960, 30 к/с,
/// без звука): скан — мятные точки и каркас на мраморной плите, 3D — белые стены, студия — дубовый пол, мебель, свет.
/// Ролик кончается ровно на картинке значка (`SplashRoom`). Под ним «СтройПлан 3D» («3D» зелёным) и шаги «Скан», «3D»,
/// «Студия»: загораются с галочкой в такт ролику, линейка заполняется. За роликом — мягкое белое свечение
/// (`SplashGlow`), края ролика растушёваны, поэтому квадрата не видно. «Уменьшение движения» — сразу готовая комната.
/// Экран запуска всегда шёлковый, как значок: тема «Эспрессо» включается уже в приложении.
struct SplashView: View {
    let revealed: Bool
    /// Снимок экрана для проверки: сразу готовая комната, без ролика.
    var still = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var progress: Double = 0
    @State private var started = false
    /// Ролик не открылся — показываем готовую комнату.
    @State private var clipFailed = false

    static let clipName = "splash-room"
    /// Длина ролика сборки, с.
    static let clipLength: Double = 1.6
    /// Сколько показывать экран запуска до перехода в приложение: ролик и 0,25 с готовой комнаты; без ролика — 1,2 с.
    static var showTime: Duration {
        UIAccessibility.isReduceMotionEnabled || !LiveClips.exists(clipName) ? .milliseconds(1200) : .milliseconds(1850)
    }

    private var animates: Bool { !still && !reduceMotion && !clipFailed && LiveClips.exists(Self.clipName) }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width - 32, 380)
            ZStack {
                Color("LaunchBackground")
                Image("SilkBackdrop").resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height).clipped()
                    .opacity(shown ? 1 : 0)
                VStack(spacing: 6) {
                    room(side: side)
                    VStack(spacing: 12) {
                        title.font(.system(size: 34, weight: .heavy)).tracking(-1.1)
                        SplashSteps(progress: progress)
                        SplashRuler(progress: progress).frame(width: 200, height: 18).padding(.top, 4)
                    }
                    .opacity(revealed ? 1 : 0).offset(y: revealed ? 0 : 10)
                }
                .offset(y: -side * 0.06)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Brand.name)
        .onAppear {
            QAPerf.firstFrame("splash")
            withAnimation(.easeOut(duration: 0.25)) { shown = true }
            if !animates { progress = 1 }
        }
        .task {
            guard animates else { return }
            // Шаги идут в такт ролику: старт — когда плеер пошёл; задержался — всё равно через 0,3 с.
            try? await Task.sleep(for: .milliseconds(300))
            begin()
        }
    }

    private func begin() {
        guard !started else { return }
        started = true
        withAnimation(.linear(duration: Self.clipLength)) { progress = 1 }
    }

    /// Комната: под роликом — его первый кадр (начало без мигания), без ролика — готовая комната со значка.
    private func room(side: CGFloat) -> some View {
        ZStack {
            Image(animates ? "SplashRoomStart" : "SplashRoom").resizable()
            if animates {
                SplashClipPlayer(name: Self.clipName, onStart: begin) {
                    clipFailed = true
                    progress = 1
                }
            }
        }
        .frame(width: side, height: side)
        .mask {
            RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
                .padding(side * 0.07)
                .blur(radius: side * 0.06)
        }
        .background {
            Image("SplashGlow").resizable()
                .frame(width: side * 2.4, height: side * 2.4)
                .allowsHitTesting(false)
        }
        .opacity(shown ? 1 : 0)
        .accessibilityHidden(true)
    }

    /// «СтройПлан» — графитом, «3D» — зелёным, как линии скана на значке.
    private var title: Text {
        Text(Brand.wordmark).foregroundStyle(SplashPalette.ink) + Text(verbatim: " 3D").foregroundStyle(SplashPalette.green)
    }
}

/// Цвета экрана запуска под значок «Шёлк»: графит на белом шёлке, зелёный — как линии скана на значке
/// (тёмнее мятного, чтобы читался на белом).
enum SplashPalette {
    static let ink = Color(red: 0.090, green: 0.098, blue: 0.110)                // #17191C — графит
    static let ink2 = Color(red: 0.090, green: 0.098, blue: 0.110).opacity(0.62) // графит, приглушённый
    static let green = Color(red: 0.055, green: 0.561, blue: 0.431)              // #0E8F6E — зелёный «Макета»
    static let line = Color.black.opacity(0.12)
}

/// Ролик экрана запуска: играет один раз, без звука, и стоит на последнем кадре (картинка значка). Свой плеер, не из
/// пула роликов: экран живёт 2 с, и плеер отдаётся вместе с ним.
private struct SplashClipPlayer: UIViewRepresentable {
    let name: String
    let onStart: () -> Void
    let onFail: () -> Void

    func makeUIView(context: Context) -> SplashClipView {
        let view = SplashClipView()
        view.onStart = onStart
        view.onFail = onFail
        if let url = LiveClips.url(name) { view.load(url) } else { DispatchQueue.main.async(execute: onFail) }
        return view
    }

    func updateUIView(_ view: SplashClipView, context: Context) {}

    static func dismantleUIView(_ view: SplashClipView, coordinator: ()) {
        view.stop()
    }
}

final class SplashClipView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var onStart: (() -> Void)?
    var onFail: (() -> Void)?
    private var observations: [NSKeyValueObservation] = []

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        playerLayer.videoGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func load(_ url: URL) {
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .pause
        player.preventsDisplaySleepDuringVideoPlayback = false
        playerLayer.player = player
        // KVO может прийти не на главном потоке: замыкания не привязаны к MainActor, на него переходим явно.
        observations = [
            player.observe(\.timeControlStatus, options: [.new]) { @Sendable [weak self] player, _ in
                guard player.timeControlStatus == .playing else { return }
                Task { @MainActor [weak self] in self?.fire(\.onStart) }
            },
            item.observe(\.status, options: [.new]) { @Sendable [weak self] item, _ in
                guard item.status == .failed else { return }
                Task { @MainActor [weak self] in self?.fire(\.onFail) }
            },
        ]
        if window != nil { player.play() }
    }

    /// Каждое событие — один раз.
    private func fire(_ key: ReferenceWritableKeyPath<SplashClipView, (() -> Void)?>) {
        let action = self[keyPath: key]
        self[keyPath: key] = nil
        action?()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, let player = playerLayer.player, player.currentTime() == .zero { player.play() }
    }

    func stop() {
        observations.forEach { $0.invalidate() }
        observations = []
        playerLayer.player?.pause()
        playerLayer.player = nil
    }
}

/// Три шага под названием — «Скан», «3D», «Студия»: загораются мятным с галочкой в такт ролику сборки
/// (статус — цветом, значком и словом, как везде в «Макете»).
struct SplashSteps: View, Animatable {
    var progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }

    var body: some View {
        HStack(spacing: 6) {
            step("Скан", done: progress >= 0.26)
            chevron
            step("3D", done: progress >= 0.49)
            chevron
            step("Студия", done: progress >= 0.97)
        }
        .font(.subheadline.weight(.medium))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(SplashPalette.ink2.opacity(0.5))
    }

    private func step(_ title: LocalizedStringKey, done: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
            Text(title)
        }
        .foregroundStyle(done ? SplashPalette.green : SplashPalette.ink2)
    }
}

/// Тонкая линейка, которая заполняется зелёным как полоса загрузки.
struct SplashRuler: View, Animatable {
    var progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(SplashPalette.line).frame(height: 3).frame(maxHeight: .infinity, alignment: .bottom)
                Capsule().fill(SplashPalette.green).frame(width: w * progress, height: 3).frame(maxHeight: .infinity, alignment: .bottom)
                ForEach(0...20, id: \.self) { i in
                    let x = w * Double(i) / 20
                    Rectangle().fill(Double(i) / 20 <= progress ? SplashPalette.green : SplashPalette.ink.opacity(0.18))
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
    @AppStorage(FirstRun.doneKey) private var onboardingCompleted = false
    /// Какое знакомство прошли; у обновившихся прежнее засчитывается, заново не показываем.
    @AppStorage("onboardingVersion") private var onboardingVersion = 0
    @AppStorage(FirstRun.movedHintKey) private var movedHintSeen = false
    /// Текущая версия онбординга (её же проверяет подсказка над шаром помощника: не показываться поверх онбординга).
    static let onboardingCurrent = 3
    @State private var revealsLogo = false
    @State private var opensApp = false
    /// В объектах уже что‑то есть: приложением пользовались, а отметки нет (данные приехали из копии iCloud).
    private var used: Bool {
        !store.calculations.isEmpty || store.projectWorkspaces.contains { !$0.floorPlans.isEmpty || !$0.tasks.isEmpty || !$0.projectPhotos.isEmpty }
    }
    private func finishOnboarding() {
        onboardingCompleted = true
        onboardingVersion = Self.onboardingCurrent
    }
    /// Новичок прошёл знакомство: «Ваши объекты теперь здесь» — не ему, у него ничего не переезжало.
    private func greeted() {
        movedHintSeen = true
        finishOnboarding()
    }
    /// Знакомство — только новичкам. Экскурсию «Что где» следом не предлагаем: человек выбрал, с чего начать; она — в «Помощи».
    private var mainApp: some View {
        RootView()
            .transition(.opacity.combined(with: .scale(scale: 1.015)))
            .fullScreenCover(isPresented: Binding(get: { FirstRun.shows(done: onboardingCompleted, used: used) },
                                                  set: { if !$0 { greeted() } })) {
                MaketOnboardingView { greeted() }.environmentObject(store)
            }
            .onAppear { if onboardingVersion < Self.onboardingCurrent, !FirstRun.shows(done: onboardingCompleted, used: used) { finishOnboarding() } }
    }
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
            // Экран запуска: ролик сборки комнаты и миг готового значка (SplashView.showTime).
            try? await Task.sleep(for: SplashView.showTime)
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
        // Шар Ники не закрывает главную кнопку экрана — встаёт над ней.
        .nikaOrbAvoids()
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

/// Корень приложения: вкладки, плавающая панель вкладок, листы и полноэкранные окна поверх всего (шар Ники — в окне помощника).
///
/// Почему одна TabView и на iPhone: стеки NavigationStack всех вкладок живут всё время (TabView хранит их стек экранов,
/// прокрутку и состояние, как раньше), работают onAppear/onDisappear вкладок (помощник знает экран,
/// `.hidesFloatingTabBar()` считает экраны), а при смене ширины (iPad, раскладной экран) ничего не пересоздаётся.
/// На узком экране системная полоса вкладок скрыта — её место занимает FloatingTabBar.
struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var helper = HelperCenter.shared
    @ObservedObject private var support = SupportCenter.shared
    @Environment(\.requestReview) private var requestReview
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Последняя основная вкладка (не профиль): сюда возвращаемся, когда закрыли профиль на iPhone.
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

    private var profileSheetShown: Binding<Bool> {
        Binding(get: { profileAsSheet && !profileSheetSuppressed },
                set: { shown in if !shown && store.tab == 4 { store.tab = lastMainTab } })
    }

    /// Вкладки (номера `store.tab`): 0 «Дом», 3 «Работы», 1 «Деньги», 5 «Объекты», 2 «Студия», 4 «Профиль». На iPhone —
    /// без системной полосы: её заменяет FloatingTabBar (Дом, Работы, Деньги, Объекты и поиск; Студия — кнопкой «3D» на
    /// главной, Профиль — аватар в шапке). На широком экране (iPad, разложенный iPhone Duo) — боковая панель со всеми.
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: tabSelection) {
                Tab("Дом", systemImage: "house.fill", value: 0) { tabStack { LiveHomeView() } }
                Tab("Работы", systemImage: "hammer.fill", value: 3) { tabStack { WorksTabView() } }
                Tab("Деньги", systemImage: "rublesign.circle.fill", value: 1) { tabStack { MoneyHubView() } }
                Tab("Объекты", systemImage: "square.grid.2x2.fill", value: 5) { tabStack(chrome: false) { MaketObjectsView() } }
                Tab("Студия", systemImage: "paintbrush.pointed.fill", value: 2) { tabStack(chrome: false) { FloorPlansView() } }
                Tab("Профиль", systemImage: "person.crop.circle", value: 4) { tabStack(chrome: false) { MaketProfileView() } }
                    .badge(support.unread)
            }
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: tabSelection) {
                tabStack { LiveHomeView() }
                    .tabItem { Label("Дом", systemImage: "house.fill") }
                    .tag(0)
                tabStack { WorksTabView() }
                    .tabItem { Label("Работы", systemImage: "hammer.fill") }
                    .tag(3)
                tabStack { MoneyHubView() }
                    .tabItem { Label("Деньги", systemImage: "rublesign.circle.fill") }
                    .tag(1)
                tabStack(chrome: false) { MaketObjectsView() }
                    .tabItem { Label("Объекты", systemImage: "square.grid.2x2.fill") }
                    .tag(5)
                tabStack(chrome: false) { FloorPlansView() }
                    .tabItem { Label("Студия", systemImage: "paintbrush.pointed.fill") }
                    .tag(2)
                tabStack(chrome: false) { MaketProfileView() }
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

    /// Экран камеры открывает корень приложения, а поверх него уже стоит лист профиля: убираем лист и открываем камеру следом.
    private func liftOverProfile(_ flag: ReferenceWritableKeyPath<AppStore, Bool>) {
        guard profileSheetShown.wrappedValue else { return }
        let store = store
        store[keyPath: flag] = false
        store.tab = lastMainTab
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(550))
            store[keyPath: flag] = true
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
        // «Что сейчас происходит» и экраны задач — в своём модификаторе: тики прогресса не перерисовывают RootView.
        .modifier(TaskPresentations())
        // «Авто» в оформлении: восход и закат — в точке объекта или в городе проекта.
        .modifier(AppearancePlaceSync())
        .onAppear {
            QAPerf.firstFrame("main")
            // Голосовой помощник: плавающий шар и панель разговора над всеми экранами и листами.
            AssistantOverlay.shared.install()
            if store.tab != 4 { lastMainTab = store.tab }
            TaskCenter.shared.openKind = { kind in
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
        // Скан или рулетка из профиля‑листа («Что умеет приложение», «Мои объекты»): сначала закрыть лист — под ним камера не откроется.
        .modifier(CameraOverProfile(lift: liftOverProfile))
        // «Отменить» после удаления и быстрых отметок; «Итог разговора» после звонка; итог восстановления копии.
        .modifier(RootHosts())
        .onChange(of: store.planToOpen) { _, id in if id != nil { store.tab = 2 } }
        // Скан или план сделан без объекта — «Куда сохранить?» (объект, новый объект или оставить «Без объекта»).
        .modifier(PlanSaveWhereHost())
        // Помощник открывает функцию с главной (там общий пульт функций).
        .onChange(of: helper.pendingFeature) { _, id in if id != nil { store.tab = 0 } }
        .onChange(of: store.apartmentToOpen) { _, id in if id != nil { store.tab = 2 } }
        .sheet(item: $store.arTransfer) { transfer in
            NavigationStack { CalculatorView(kind: transfer.kind, initialValues: [transfer.key: String(format: "%.2f", transfer.value)], measurementNote: "Размер передан из AR и является приблизительным. Перепроверьте его рулеткой перед закупкой.")
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { store.arTransfer = nil } } } }
        }
    }

    /// Плавающая панель вкладок — только на узком экране; уходит вниз под клавиатуру и не двигается с ней.
    @ViewBuilder private var floatingBar: some View {
        if compact {
            // Гибкий контейнер во весь экран: только он реально растягивается в нижнюю безопасную зону, и панель
            // встаёт вплотную к краю экрана (сама панель фиксированной высоты в зону не «выходит» — был зазор 34 pt).
            VStack(spacing: 0) {
                Spacer(minLength: 0).allowsHitTesting(false)
                FloatingTabBar(selection: tabSelection)
                    // Настоящий верх панели (без сдвига при скрытии) — по нему вкладки оставляют место внизу прокрутки.
                    .background(ScreenFrameReader { FloatingTabBarState.shared.setBarTop($0.minY) })
            }
            .ignoresSafeArea([.container, .keyboard], edges: .bottom)
        }
    }

    /// Профиль на iPhone — лист с кнопкой «Готово».
    private var profileSheet: some View {
        NavigationStack {
            MaketProfileView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Готово") { store.tab = lastMainTab } }
                }
        }
        .presentationDragIndicator(.visible)
    }
}

/// Скан, обход дома и рулетка, открытые из листа профиля, — см. `RootView.liftOverProfile`. Отдельно — короче выражение тела.
private struct CameraOverProfile: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let lift: (ReferenceWritableKeyPath<AppStore, Bool>) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: store.showRoomScan) { _, on in if on { lift(\.showRoomScan) } }
            .onChange(of: store.showHouseScan) { _, on in if on { lift(\.showHouseScan) } }
            .onChange(of: store.showAR) { _, on in if on { lift(\.showAR) } }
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
                Image(systemName: "arrow.uturn.backward.circle.fill").font(.title3).foregroundStyle(Theme.accentTint)
                    .accessibilityHidden(true)
                Text(verbatim: item.message.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.panel)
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
