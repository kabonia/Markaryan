import SwiftUI
import StoreKit

@main struct MarkaryanApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase
    init() {
        // Числа в размерах и проверках — как принято в стране пользователя («1,5» / «1.5»).
        if !AppLanguage.isRussian {
            ParcelRules.locale = .current; RoomMaterials.locale = .current
            CalculationEngine.locale = .current
            CalculationEngine.currencySymbol = Locale.current.currencySymbol ?? "$"
        }
    }
    var body: some Scene {
        WindowGroup {
            LaunchGateView().environmentObject(store).tint(Theme.orange).foregroundStyle(Theme.ink).preferredColorScheme(.dark).environment(\.colorScheme, .dark)
                // Крупный шрифт из настроек iPhone — да; самые огромные размеры ломают карточки — до xxxLarge.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                // Касание карточки процесса в Dynamic Island / на экране блокировки: smetapro://process/<вид>.
                .onOpenURL { url in
                    guard url.scheme == "smetapro", url.host == "process" else { return }
                    switch url.lastPathComponent {
                    case "smeta": store.tab = 1
                    case "walk", "render": store.tab = 2
                    default: break
                    }
                }
                .alert("Сохранение", isPresented: Binding(get: { store.storageError != nil }, set: { if !$0 { store.storageError = nil } })) {
                    Button("Понятно") { store.storageError = nil }
                } message: { Text(store.storageError ?? "") }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.flush() }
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

/// The launch screen continued: the same gold logo on the dark backdrop, the name appears and a gold ruler measures the load.
struct SplashView: View {
    let revealed: Bool
    @State private var measured = false
    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            Lux.backdrop.ignoresSafeArea().opacity(revealed ? 1 : 0)
            RadialGradient(colors: [Color.white.opacity(0.10), .clear], center: .center, startRadius: 0, endRadius: 260)
                .ignoresSafeArea().opacity(revealed ? 1 : 0)
            Image("LaunchLogo").resizable().frame(width: 240, height: 240)
                .scaleEffect(revealed ? 1.04 : 1)
            VStack(spacing: 10) {
                Text(Brand.name).font(.system(size: 34, weight: .bold)).tracking(-0.6).foregroundStyle(.white)
                Text("Сметы · замеры · дизайн").font(.subheadline).foregroundStyle(.white.opacity(0.6))
                SplashRuler(progress: measured ? 1 : 0).frame(width: 200, height: 18).padding(.top, 14)
            }
            .offset(y: 190)
            .opacity(revealed ? 1 : 0).offset(y: revealed ? 0 : 10)
        }
        .onAppear { withAnimation(.easeInOut(duration: 1.1).delay(0.1)) { measured = true } }
    }
}

/// A thin gold ruler that fills like a progress bar.
struct SplashRuler: View, Animatable {
    var progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.10)).frame(height: 3).frame(maxHeight: .infinity, alignment: .bottom)
                Capsule().fill(Theme.orange).frame(width: w * progress, height: 3).frame(maxHeight: .infinity, alignment: .bottom)
                ForEach(0...20, id: \.self) { i in
                    let x = w * Double(i) / 20
                    Rectangle().fill(Double(i) / 20 <= progress ? Theme.orange : Color.white.opacity(0.25))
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
    private static let onboardingCurrent = 2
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
            Task { await store.refreshPriceBook(silent: true) }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { revealsLogo = true }
            try? await Task.sleep(for: .milliseconds(1250))
            withAnimation(.easeInOut(duration: 0.45)) { opensApp = true }
            store.track("app_open")
        }
    }
}

struct PrimaryButton: View {
    let title: String
    var icon = "plus"
    let action: () -> Void
    var body: some View {
        // Главное действие экрана: одна заметная кнопка во всю ширину, подпись по центру.
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 8) { Text(title.tr).font(.headline); Image(systemName: icon).font(.subheadline.weight(.semibold)) }
                .frame(maxWidth: .infinity).frame(minHeight: 54).padding(.horizontal, 16).foregroundStyle(Theme.onAccent)
                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PremiumPressStyle())
    }
}
/// Secondary full-width action with the same geometry as PrimaryButton.
struct SecondaryActionLabel: View {
    let title: String
    let icon: String
    var body: some View {
        Label(title.tr, systemImage: icon).font(.headline).foregroundStyle(Theme.orange)
            .frame(maxWidth: .infinity).frame(minHeight: 54).padding(.horizontal, 16)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.orange.opacity(0.28), lineWidth: 1))
    }
}
struct PremiumPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.scaleEffect(configuration.isPressed ? 0.965 : 1).opacity(configuration.isPressed ? 0.9 : 1).animation(.spring(response: 0.26, dampingFraction: 0.68), value: configuration.isPressed) }
}
struct PremiumCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
struct SectionTitle: View {
    let eyebrow: String
    let title: String
    var body: some View { VStack(alignment: .leading, spacing: 4) { Text(eyebrow.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted); Text(title.tr).font(.title.bold()).tracking(-0.4).foregroundStyle(Theme.ink) }.accessibilityElement(children: .combine) }
}
struct InfoNote: View {
    let text: String
    var body: some View { Label { Text(text.tr).font(.footnote).foregroundStyle(Theme.muted) } icon: { Image(systemName: "info.circle.fill").foregroundStyle(Theme.muted.opacity(0.7)) }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.panelRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
}
struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var helper = HelperCenter.shared
    @ObservedObject private var support = SupportCenter.shared
    @ObservedObject private var tasks = TaskCenter.shared
    @Environment(\.requestReview) private var requestReview

    /// Вкладки: на iPhone — внизу; на широком экране (iPad, разложенный iPhone Duo) — боковая панель.
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $store.tab) {
                Tab("Главная", systemImage: "house.fill", value: 0) { NavigationStack { HomeView() } }
                Tab("Смета", systemImage: "doc.text.fill", value: 1) { NavigationStack { CalculatorsView() } }
                Tab("Дизайн", systemImage: "paintbrush.pointed.fill", value: 2) { NavigationStack { FloorPlansView() } }
                Tab("Проект", systemImage: "folder.fill", value: 3) { NavigationStack { ProjectsTabView() } }
                Tab("Профиль", systemImage: "person.crop.circle", value: 4) { NavigationStack { ProfileTabView() } }
                    .badge(support.unread)
            }
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: $store.tab) {
                NavigationStack { HomeView() }
                    .tabItem { Label("Главная", systemImage: "house.fill") }
                    .tag(0)
                NavigationStack { CalculatorsView() }
                    .tabItem { Label("Смета", systemImage: "doc.text.fill") }
                    .tag(1)
                NavigationStack { FloorPlansView() }
                    .tabItem { Label("Дизайн", systemImage: "paintbrush.pointed.fill") }
                    .tag(2)
                NavigationStack { ProjectsTabView() }
                    .tabItem { Label("Проект", systemImage: "folder.fill") }
                    .tag(3)
                NavigationStack { ProfileTabView() }
                    .tabItem { Label("Профиль", systemImage: "person.crop.circle") }
                    .badge(support.unread)
                    .tag(4)
            }
        }
    }

    var body: some View {
        tabs
        .tint(Theme.orange)
        .toolbarBackground(.regularMaterial, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarColorScheme(.light, for: .tabBar)
        .onChange(of: store.tab) { _, _ in Haptics.tap() }
        .onChange(of: store.meaningfulActions) { _, _ in
            if store.shouldAskForReview {
                Task { try? await Task.sleep(for: .seconds(1.2)); requestReview() }
            }
        }
        .sheet(isPresented: $store.showRegionPicker) { RegionPickerView() }
        .sheet(isPresented: $helper.isOpen) { HelperChatView().presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
        .overlay(alignment: .bottomTrailing) { if helper.tourStep == nil { HelperButton().padding(.trailing, 18).padding(.bottom, 92) } }
        // Свёрнутые задачи (прогулка, 360°, рендеры, смета): ход и «Открыть» — поверх приложения, над вкладками.
        .overlay(alignment: .bottomLeading) { TaskPill().padding(.leading, 12).padding(.trailing, 84).padding(.bottom, 90) }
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
        .onAppear {
            tasks.openKind = { kind in
                switch kind {
                case "smeta": store.tab = 1
                case "walk", "render": store.tab = 2
                default: break
                }
            }
        }
        .overlay(alignment: .top) { HelperNoticeBanner().padding(.top, 4).animation(.spring(response: 0.4), value: helper.notice) }
        .overlay { HelperTourOverlay().animation(.easeInOut(duration: 0.2), value: helper.tourStep) }
        .fullScreenCover(isPresented: $store.showAR) { ARMeasureView() }
        .fullScreenCover(isPresented: $store.showRoomScan) { RoomScanView() }
        .fullScreenCover(isPresented: $store.showHouseScan) { HouseScanView() }
        .onChange(of: store.planToOpen) { _, id in if id != nil { store.tab = 2 } }
        // Помощник открывает функцию с главной (там общий пульт функций).
        .onChange(of: helper.pendingFeature) { _, id in if id != nil { store.tab = 0 } }
        .onChange(of: store.apartmentToOpen) { _, id in if id != nil { store.tab = 2 } }
        .sheet(item: $store.arTransfer) { transfer in
            NavigationStack { CalculatorView(kind: transfer.kind, initialValues: [transfer.key: String(format: "%.2f", transfer.value)], measurementNote: "Размер передан из AR и является приблизительным. Перепроверьте его рулеткой перед закупкой.")
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { store.arTransfer = nil } } } }
        }
    }
}
