import SwiftUI

// MARK: - Первый запуск
// Вход (SignInView.swift) → одна комната за десять секунд проходит весь ремонт → «Что у вас?» — и человек в приложении. Город, камеру
// и уведомления здесь не спрашиваем: спросит само дело. Показывается один раз, новичку (`MarkaryanApp`); ещё раз — «Помощь» →
// «Знакомство ещё раз». Слова и порядок — Core/FirstRun.swift.

struct MaketOnboardingView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var login = LoginCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Открыли из «Помощи»: ни входа, ни вопроса.
    let again: Bool
    let onFinish: () -> Void

    @State private var page: FirstRun.Page
    /// Закрываем один раз: второе касание во время ухода экрана ничего не откроет.
    @State private var left = false

    init(again: Bool = false, page: FirstRun.Page = .signIn, onFinish: @escaping () -> Void) {
        self.again = again
        self.onFinish = onFinish
        _page = State(initialValue: again ? .show : page)
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch page {
            case .signIn: SignInView(.first) { entered($0) }.transition(.opacity)
            case .show, .home:
                FirstShow(asks: page == .home, again: again) { answer($0) }.transition(.opacity)
            }
        }
        .preferredColorScheme(page == .signIn ? .light : .dark)
        .holdsScreen(true)
        .task {
            await login.refresh()
            // Уже вошёл (приложение переустановили) — входить нечего.
            if page == .signIn, login.me != nil { turn(to: .show) }
        }
        .onAppear { QAPerf.firstFrame("onboarding") }
    }

    /// Новый человек знакомится дальше, а тот, кто вернулся, — сразу к своим объектам.
    private func entered(_ result: SignInResult) {
        switch result {
        case .known: finish(nil, "login")
        case .invited: finish(.joinByCode, "code")
        case .new, .guest, .linked: turn(to: .show)
        }
        if result == .known || result == .new { Task { await ObjectKeeper.shared.refresh(store, force: true) } }
    }

    private func turn(to next: FirstRun.Page) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) { page = next }
    }

    private func answer(_ home: FirstRun.Home?) {
        guard let home else { return finish(nil, again ? "again" : "skip") }
        OnboardingGoal.save(home.goal)
        if store.isActiveObjectBlank, let kind = ProjectKind(rawValue: home.kind) { store.setObjectKind(kind, source: .onboarding) }
        finish(nil, home.rawValue)
    }

    /// Навигатор откроет место, когда знакомство уйдёт с экрана.
    private func finish(_ place: AppPlace?, _ name: String) {
        guard !left else { return }
        left = true
        if OnboardingGoal.saved == nil, place != .joinByCode { OnboardingGoal.save(OnboardingGoal.apartment.rawValue) }
        store.track("onboarding_done_\(name)")
        Haptics.success()
        onFinish()
        if let place { AppNavigator.shared.go(place) }
    }
}

// MARK: - Комната проходит весь ремонт

/// Пять шагов сами сменяют друг друга, на каждый раскрывается звено метра. Коснулись справа или слева — листает человек. В конце метр
/// складывается в дом, и под ним один вопрос.
private struct FirstShow: View {
    @State var asks: Bool
    let again: Bool
    let done: (FirstRun.Home?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var step = 1
    /// Где комната: 0 — голые стены, дальше — номер шага.
    @State private var value = 0.0
    @State private var byHand = false
    @State private var picked: FirstRun.Home?

    private var last: Int { FirstRun.stops.count }
    private var stop: FirstRun.Stop { FirstRun.stops[step - 1] }

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .top) {
                if !asks {
                    show(box).transition(.opacity)
                } else {
                    question(box).transition(.opacity)
                }
                RulerDrawing(pose: pose(box), light: true)
            }
        }
        .foregroundStyle(Theme.onScene)
        .environment(\.colorScheme, .dark)
        .task { await play() }
    }

    /// Во время показа метр лежит линейкой над словами, перед вопросом — стоит домом вверху.
    private func pose(_ box: GeometryProxy) -> RulerPose {
        let width = min(box.size.width, 560), side = (box.size.width - width) / 2
        guard !asks else { return RulerFigure.house.pose(in: CGRect(x: side, y: 14, width: width, height: crown(box))) }
        return RulerFigure.opened(step).pose(in: CGRect(x: side, y: box.size.height - 268, width: width, height: 60))
    }

    private func crown(_ box: GeometryProxy) -> CGFloat { min(max(box.size.height * 0.15, 72), 128) }

    // MARK: Показ

    private func show(_ box: GeometryProxy) -> some View {
        ZStack(alignment: .bottom) {
            FirstRoom(value: value)
                .overlay {
                    // Фото кончается на 0,74 высоты: чернота приходит раньше, края не видно. На iPad оно длиннее — и чернота ниже:
                    // метки у пола остаются на свету.
                    let low = FirstRoom.end(box.size.width, box.size.height + box.safeAreaInsets.top + box.safeAreaInsets.bottom) - FirstRoom.share
                    LinearGradient(stops: [.init(color: Color.black.opacity(0.4), location: 0), .init(color: Color.black.opacity(0), location: 0.2),
                                           .init(color: Color.black.opacity(0.1), location: 0.48 + low), .init(color: Color.black.opacity(0.82), location: 0.68 + low),
                                           .init(color: Color.black, location: 0.735 + low)], startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle()).frame(width: box.size.width * 0.33).onTapGesture { move(-1) }
                Color.clear.contentShape(Rectangle()).onTapGesture { move(1) }
            }
            .accessibilityHidden(true)
            VStack(spacing: 0) {
                VStack(spacing: 6) {
                    Text(verbatim: stop.title.tr.held).maketFont(38, .semibold, relativeTo: .largeTitle).tracking(-1.4).lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: stop.note.tr.held).font(.title3).foregroundStyle(Theme.onScene.opacity(0.82)).lineLimit(2).minimumScaleFactor(0.8)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .id(step)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 18).combined(with: .opacity), removal: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityAdjustableAction { move($0 == .increment ? 1 : -1) }
                .allowsHitTesting(false)
                .frame(height: 118, alignment: .top)
                Button { Haptics.tap(); finish() } label: { MaketButtonFace(title: again ? "Понятно" : "Начать", kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(.horizontal, 20).padding(.bottom, 12)
            .readableWidth(560)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
    }

    private func play() async {
        guard !asks else { return }
        #if DEBUG
        if ScreenshotMode.active { return still() }
        #endif
        await AppLaunch.shown()
        guard !reduceMotion, !voiceOver else { return go(to: 2) }
        go(to: 1)
        while !byHand, !asks {
            guard (try? await Task.sleep(for: .seconds(FirstRun.pace))) != nil, !byHand, !asks else { return }
            if step < last { go(to: step + 1) } else { return finish() }
        }
    }

    #if DEBUG
    private func still() {
        byHand = true
        step = FirstShowRoute.step
        value = Double(step)
    }
    #endif

    private func move(_ way: Int) {
        Haptics.selection()
        byHand = true
        if step + way > last { finish() } else { go(to: max(step + way, 1)) }
    }

    private func go(to next: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 1)) { value = Double(next) }
        withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8)) { step = next }
    }

    private func finish() {
        guard !again else { return done(nil) }
        withAnimation(reduceMotion ? nil : .spring(response: 0.75, dampingFraction: 0.84)) { asks = true }
    }

    // MARK: Вопрос

    private func question(_ box: GeometryProxy) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: crown(box) + 22)
            Text("Что у вас?").maketFont(36, .semibold, relativeTo: .largeTitle).tracking(-1.3).accessibilityAddTraits(.isHeader)
            Text(verbatim: "Настроим под вас. Потом можно поменять".tr.held).font(.body).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center)
                .padding(.top, 5).padding(.bottom, 18)
            VStack(spacing: 12) {
                ForEach(FirstRun.Home.allCases) { home in
                    if picked == nil || picked == home { card(home).transition(.opacity) }
                }
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 14)
        .readableWidth(560)
    }

    private func card(_ home: FirstRun.Home) -> some View {
        Button { choose(home) } label: {
            Color.clear.overlay { Image(home.picture).resizable().scaledToFill() }
                .overlay { LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.78)], startPoint: UnitPoint(x: 0.5, y: 0.3), endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(home.title.tr).maketFont(27, .semibold, relativeTo: .title).tracking(-0.8).lineLimit(1)
                        Text(home.note.tr).font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.82)).lineLimit(2)
                    }
                    .multilineTextAlignment(.leading).minimumScaleFactor(0.7)
                    .padding(.horizontal, 18).padding(.bottom, 14)
                }
                .overlay(alignment: .bottomTrailing) {
                    if picked == home {
                        Image(systemName: "checkmark").font(.headline.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .frame(width: 44, height: 44).background(Theme.sceneAccent, in: Circle()).padding(14).transition(.scale.combined(with: .opacity))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .frame(minHeight: 96, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Выбранная карточка занимает место остальных — и открывается приложение.
    private func choose(_ home: FirstRun.Home) {
        guard picked == nil else { return }
        Haptics.success()
        withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.86)) { picked = home }
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 200 : 620))
            done(home)
        }
    }
}

/// Слои комнаты: голые стены, размеры, дизайн, цены, работа, готово. Рисунок — в поле 390 × 500 снимка.
private struct FirstRoom: View, Animatable {
    var value: Double

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    private static let field = CGSize(width: 390, height: 500)
    /// Комната стоит в верхних двух третях экрана: ниже — слова.
    static let share: CGFloat = 0.74

    /// Где кончается снимок, доля высоты экрана. На широком iPad он длиннее, но под слова (нижние 210 точек) не заходит.
    static func end(_ width: CGFloat, _ height: CGFloat) -> CGFloat {
        let tall = max(height, 1)
        return max(share, min(width / field.width * field.height / tall, 1.07 - 210 / tall))
    }

    var body: some View {
        GeometryReader { box in
            let k = max(box.size.width / Self.field.width, box.size.height * Self.share / Self.field.height)
            let size = CGSize(width: Self.field.width * k, height: Self.field.height * k)
            ZStack {
                photo("room-before")
                sizes(k).opacity(min(FirstRun.reveal(value, 0.35, 0.95), 1 - FirstRun.reveal(value, 1.05, 1.5)))
                layer(FirstRun.reveal(value, 1.05, 1.95), size) { photo("room-after") }
                prices(k).opacity(min(FirstRun.reveal(value, 2.4, 2.95), 1 - FirstRun.reveal(value, 3.05, 3.5)))
                layer(FirstRun.reveal(value, 3.05, 3.95), size) { MaketClipPicture(clip: "home-crew", playing: value > 3.4 && value < 4.6) }
                layer(FirstRun.reveal(value, 4.05, 4.95), size) { MaketClipPicture(clip: "home-living", playing: value > 4.4) }
            }
            .frame(width: size.width, height: size.height)
            .position(x: box.size.width / 2, y: size.height / 2)
        }
        .background(Color.black)
    }

    private func photo(_ name: String) -> some View {
        Color.clear.overlay { Image(name).resizable().scaledToFill() }.clipped()
    }

    /// Слой открывается слева направо, на краю — жёлтая линия.
    @ViewBuilder private func layer<Content: View>(_ share: Double, _ size: CGSize, @ViewBuilder _ content: () -> Content) -> some View {
        if share > 0 {
            Color.clear.overlay { content() }.clipped()
                .mask(alignment: .leading) { Rectangle().frame(width: size.width * share) }
                .overlay(alignment: .leading) {
                    if share < 1 { Rectangle().fill(Theme.sceneAccent).frame(width: 3).offset(x: size.width * share - 1.5) }
                }
        }
    }

    private func sizes(_ k: CGFloat) -> some View {
        ZStack {
            Path { path in
                func line(_ points: [(CGFloat, CGFloat)]) { path.addLines(points.map { CGPoint(x: $0.0 * k, y: $0.1 * k) }) }
                line([(28, 344), (28, 122), (363, 122), (363, 344), (28, 344)])
                line([(28, 344), (-60, 402)]); line([(363, 344), (452, 402)])
                line([(28, 122), (-60, 62)]); line([(363, 122), (452, 62)])
                line([(94, 342), (94, 147), (296, 147), (296, 342)])
            }
            .trim(from: 0, to: FirstRun.reveal(value, 0.3, 1))
            .stroke(Theme.sceneAccent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            tag("4,10 м".tr, 195, 372, k, main: true)
            tag("2,70 м".tr, 70, 235, k, main: true)
            tag("окно 2,45 м".tr, 195, 246, k)
        }
    }

    private func prices(_ k: CGFloat) -> some View {
        ZStack {
            tag("диван 89 000 ₽".tr, 195, 392, k, main: true)
            tag("свет 12 400 ₽".tr, 195, 196, k)
            tag("шторы 24 000 ₽".tr, 100, 262, k)
            tag("стены 41 000 ₽".tr, 290, 306, k)
        }
        // Подписи стоят на своих местах картинки: крупнее они ушли бы за край.
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private func tag(_ text: String, _ x: CGFloat, _ y: CGFloat, _ k: CGFloat, main: Bool = false) -> some View {
        Text(verbatim: text).font(.subheadline.weight(.semibold)).foregroundStyle(main ? Theme.onAccent : Theme.onScene).lineLimit(1)
            .padding(.horizontal, 13).padding(.vertical, 7)
            .background(main ? Theme.sceneAccent : Theme.photoTag.opacity(0.85), in: Capsule())
            .fixedSize()
            .position(x: x * k, y: y * k)
    }
}

#if DEBUG
/// «maket-onboarding-0» — вход, «-1»…«-5» — шаги показа, «-6» — вопрос.
struct FirstShowRoute: View {
    nonisolated(unsafe) static var step = 1
    let number: Int
    @EnvironmentObject private var store: AppStore

    init(route: String) {
        number = Int(route.split { $0 == ":" || $0 == "-" }.last ?? "0") ?? 0
        Self.step = min(max(number, 1), FirstRun.stops.count)
    }

    /// Как в приложении — поверх остального: у корня своя тема, и часы на жёлтом стояли белыми.
    var body: some View {
        Theme.background.ignoresSafeArea().fullScreenCover(isPresented: .constant(true)) {
            MaketOnboardingView(page: number == 0 ? .signIn : number > FirstRun.stops.count ? .home : .show) {}.environmentObject(store)
        }
    }
}
#endif
