import SwiftUI

// MARK: - Вход и знакомство
// Приветствие с роликом → линейка ремонта (одна комната от голых стен до готовой) → «Что у вас?» → «Что с ремонтом?» → «Где ремонт?» →
// «С чего начнём?». Что спросить, с чего советовать и какие способы умеет этот iPhone — Core/FirstRun.swift. Камеру и уведомления здесь не
// просим: спросит само дело. Вход — по номеру и почте (SignInView.swift): кнопка есть, когда сервер говорит, что способ работает; нет ни
// одного — «Начать» и приглашение. Показывается один раз, новичку (`MarkaryanApp`); ещё раз — «Помощь» → «Знакомство ещё раз».

struct MaketOnboardingView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var login = LoginCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let onFinish: () -> Void

    @State private var page: FirstRun.Page
    @State private var home = FirstRun.Home.apartment
    @State private var stage = FirstRun.Stage.planning
    @State private var picked: FirstRun.Way?
    @State private var otherCity = false
    /// Открытый вход: номер или почта.
    @State private var signIn: LoginKind?
    @State private var asGuest = false
    /// Закрываем один раз: второе касание во время ухода экрана ничего не откроет.
    @State private var left = false

    init(initialStep: Int = 0, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        _page = State(initialValue: FirstRun.Page(rawValue: min(max(initialStep, 0), FirstRun.Page.allCases.count - 1)) ?? .hello)
    }

    private var phone: FirstRun.Phone { .this }
    private var ways: [FirstRun.Way] { FirstRun.ways(home, stage, phone: phone) }
    /// Выбран первый, пока человек не выбрал сам.
    private var way: FirstRun.Way { picked.flatMap { ways.contains($0) ? $0 : nil } ?? ways[0] }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.background.ignoresSafeArea()
            if let signIn {
                SignInFlow(signIn) { turn(signIn: nil) } done: { entered($0) }.id(signIn).transition(.opacity)
            } else {
                content.id(page).transition(.opacity)
                if page != .hello { top }
            }
        }
        .environment(\.colorScheme, .dark)
        // Часы и заряд — белые и на светлой теме: под ними всегда тёмный снимок.
        .preferredColorScheme(.dark)
        .holdsScreen(true)
        .sheet(isPresented: $otherCity) { RegionPickerView().environmentObject(store) }
        .sheet(isPresented: $asGuest) { GuestSheet { turn(to: .story) } }
        .task { if billing.me == nil { await billing.refreshBalance() } }
        .task { await login.refresh() }
        .onAppear { QAPerf.firstFrame("onboarding") }
    }

    // MARK: Шапка: назад, линейка, «Пропустить»

    private var top: some View {
        HStack(spacing: 14) {
            CircleGlassButton("chevron.left", label: "Назад", tone: .dark) { turn(by: -1) }
            if let progress = page.progress {
                MaketRuler(progress: progress, marks: 4, minor: 4, height: 16, tint: Theme.onScene)
                    .accessibilityLabel(Text(verbatim: String(format: "%lld из %lld".tr, page.rawValue - 1, 4)))
            } else {
                Spacer(minLength: 0)
            }
            Button { finish(nil) } label: {
                Text("Пропустить").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(Theme.photoTag.opacity(0.7), in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .accessibilityHint(Text("Закрыть знакомство и открыть «Главную»"))
        }
        .padding(.horizontal, 20).padding(.top, 6)
        .readableWidth(720)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .hello: hello
        case .story: EntryStory { turn(to: .home) }
        case .home: homes
        case .stage: stages
        case .city: city
        case .start: start
        }
    }

    // MARK: 1. Приветствие

    private var hello: some View {
        EntryPage(clip: "home-login", share: 1, title: "Весь ремонт в вашем телефоне", note: "От голых стен до последнего чека") {
            if login.state.works, login.me == nil {
                VStack(spacing: 10) {
                    if login.state.hasPhone { MaketButton(title: "Продолжить по номеру", icon: "iphone", fill: true) { turn(signIn: .phone) } }
                    if login.state.hasMail { MaketButton(title: "Продолжить по почте", icon: "envelope", primary: !login.state.hasPhone, fill: true) { turn(signIn: .email) } }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { others }
                        VStack(spacing: 0) { others }
                    }
                    legal
                }
            } else {
                begin
            }
        } options: { EmptyView() }
    }

    /// Без входа: гостем или сразу к чужому объекту.
    @ViewBuilder private var others: some View {
        plain("Войти как гость") { Haptics.tap(); asGuest = true }
        plain("По приглашению") { finish(.joinByCode, "code") }
    }

    private func plain(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).lineLimit(1).fixedSize()
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private var begin: some View {
        Group {
            VStack(spacing: 10) {
                Button { Haptics.tap(); turn(to: .story) } label: { MaketButtonFace(title: "Начать", kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                Button { finish(.joinByCode, "code") } label: {
                    MaketButtonFace(title: "Меня пригласили", icon: "person.2", kind: .second)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                Button { finish(.example, "example") } label: {
                    Text("Посмотреть готовый дом").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                legal
            }
        }
    }

    /// Новый человек идёт знакомиться дальше, а тот, кто вернулся, — сразу к своим объектам.
    private func entered(_ result: SignInResult) {
        if result == .known { finish(nil, "login") } else { turn(signIn: nil); turn(to: .story) }
        Task { await ObjectKeeper.shared.refresh(store, force: true) }
    }

    private func turn(signIn next: LoginKind?) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { signIn = next }
    }

    @ViewBuilder private var legal: some View {
        VStack(spacing: 2) {
            Text("Продолжая, вы принимаете").foregroundStyle(Theme.muted)
            HStack(spacing: 6) {
                Link(destination: BillingView.termsURL) { Text("условия").underline() }
                if let privacy = BillingView.privacyURL {
                    Text("и").foregroundStyle(Theme.muted)
                    Link(destination: privacy) { Text("политику данных").underline() }
                }
            }
            .foregroundStyle(Theme.inkSecondary)
        }
        .font(.footnote)
    }

    // MARK: 3. «Что у вас?»

    private var homes: some View {
        EntryPage(clip: ["home-kitchen", "", "home-shop"][FirstRun.Home.allCases.firstIndex(of: home) ?? 0], picture: home == .house ? "house-lit" : nil,
                  title: "Что у вас?", note: "Подскажем этапы и посчитаем деньги") {
            next { answer(home) }
        } options: {
            EntryChoices(items: FirstRun.Home.allCases.map { .init(id: $0.id, symbol: $0.symbol, title: $0.title, note: $0.note) }, picked: home.id) { id in
                home = FirstRun.Home(rawValue: id) ?? .apartment
            }
        }
    }

    // MARK: 4. «Что с ремонтом?»

    private var stages: some View {
        EntryPage(clip: Self.clip(stage), title: "Что с ремонтом?", note: "От этого зависит, что покажем первым") {
            next { stage.save(); picked = nil; turn(to: .city) }
        } options: {
            EntryChoices(items: FirstRun.Stage.allCases.map { .init(id: $0.id, symbol: $0.symbol, title: $0.title, note: $0.note) }, picked: stage.id) { id in
                stage = FirstRun.Stage(rawValue: id) ?? .planning
            }
        }
    }

    private static func clip(_ stage: FirstRun.Stage) -> String {
        switch stage {
        case .planning: return "home-plan"
        case .bare: return "home-bare"
        case .going: return "home-crew"
        case .finishing: return "home-living"
        }
    }

    // MARK: 5. «Где ремонт?»

    private static let cities = ["Москва", "Санкт-Петербург", "Казань", "Екатеринбург", "Новосибирск", "Краснодар"]

    private var city: some View {
        EntryPage(clip: "", picture: "house-above", title: "Где ремонт?", note: "Цены на работу и материалы местные") {
            next(store.projectCityOrNil == nil ? "Выберу потом" : "Дальше") { turn(to: .start) }
        } options: {
            VStack(spacing: 14) {
                Button {
                    Haptics.tap()
                    Task { _ = await store.detectRegion() }
                } label: {
                    HStack(spacing: 8) {
                        if store.regionDetecting { ProgressView().tint(Theme.accent) } else { Image(systemName: "location") }
                        Text("Определить по месту")
                    }
                    .font(.headline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .disabled(store.regionDetecting)
                if store.locationDenied {
                    Text("Геопозиция выключена — выберите город из списка").font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                FlowLayout(spacing: 8, centered: true) {
                    ForEach(chips, id: \.self) { name in
                        let on = store.projectCityOrNil == name
                        Button { choose(name) } label: { Text(name.tr).font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(minHeight: 44).maketChoice(on) }
                            .buttonStyle(PressScaleStyle(scale: 0.96))
                            .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    Button { Haptics.tap(); otherCity = true } label: {
                        Text("Другой город").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(minHeight: 44).maketChoice(false)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                }
            }
        }
    }

    /// Крупные города, а выбранный в списке или по месту — первым.
    private var chips: [String] {
        guard let mine = store.projectCityOrNil, !Self.cities.contains(mine) else { return Self.cities }
        return [mine] + Self.cities.dropLast()
    }

    private func choose(_ name: String) {
        guard let region = UserRegion.cities.first(where: { $0.city == name }) else { return }
        Haptics.selection()
        withAnimation(.snappy(duration: 0.2)) { store.setRegion(region) }
    }

    // MARK: 6. «С чего начнём?»

    private var start: some View {
        EntryPage(clip: Self.film(way), picture: way == .designPhoto ? "room-after" : (way == .facade || way == .houseOutside ? "house-lit" : nil),
                  title: "С чего начнём?", note: CreditGift.line(billing.me) ?? "Нужно одно дело, остальные потом".tr) {
            VStack(spacing: 4) {
                next(way.button) { finish(AppPlace(way), way.rawValue) }
                MaketLink("Осмотреться самому", chevron: false) { finish(nil) }
            }
        } options: {
            EntryChoices(items: ways.map { .init(id: $0.id, symbol: Self.symbol($0), title: $0.title, note: $0.note(phone), price: price($0)) }, picked: way.id) { id in
                picked = FirstRun.Way(rawValue: id)
            }
        }
    }

    /// Цена работы ИИ; прайс ещё не пришёл — без цены, а не с чужим числом.
    private func price(_ item: FirstRun.Way) -> String? {
        guard let work = item.work else { return nil }
        let price = billing.price(work)
        switch price {
        case .credits, .pack: return price.text
        case .free, .loading, .failed, .atLaunch: return nil
        }
    }

    private static func film(_ way: FirstRun.Way) -> String {
        switch way {
        case .scanRoom: return "home-walk"
        case .planPhoto: return "home-plan"
        case .drawRoom: return "home-draw"
        case .roomBySize: return "home-tape"
        case .scanReceipt: return "home-receipt"
        case .schedule: return "home-contract"
        case .acceptance, .newRemark: return "home-crew"
        case .designPhoto, .houseOutside, .facade: return ""
        }
    }

    private static func symbol(_ way: FirstRun.Way) -> String {
        switch way {
        case .scanRoom: return "viewfinder"
        case .planPhoto: return "doc.text.image"
        case .drawRoom: return "pencil"
        case .designPhoto: return "wand.and.stars"
        case .houseOutside: return "house"
        case .facade: return "building"
        case .roomBySize: return "ruler"
        case .scanReceipt: return "receipt"
        case .schedule: return "calendar"
        case .acceptance: return "checkmark.seal"
        case .newRemark: return "camera"
        }
    }

    // MARK: Переходы

    private func next(_ title: String = "Дальше", _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { MaketButtonFace(title: title, kind: .primary) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func answer(_ item: FirstRun.Home) {
        OnboardingGoal.save(item.goal)
        // Объект уже чем‑то заполнен (знакомство открыли ещё раз) — его тип не трогаем.
        if store.isActiveObjectBlank, let kind = ProjectKind(rawValue: item.kind) { store.setObjectKind(kind, source: .onboarding) }
        picked = nil
        turn(to: .stage)
    }

    private func turn(by step: Int) { turn(to: FirstRun.Page(rawValue: page.rawValue + step) ?? .hello) }

    private func turn(to next: FirstRun.Page) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { page = next }
    }

    /// Закрыть знакомство и открыть первое дело: навигатор дождётся, пока оно уйдёт с экрана.
    private func finish(_ place: AppPlace?, _ name: String = "skip") {
        guard !left else { return }
        left = true
        if OnboardingGoal.saved == nil, place != .joinByCode { OnboardingGoal.save(OnboardingGoal.apartment.rawValue) }
        store.track("onboarding_done_\(name)")
        Haptics.success()
        onFinish()
        if let place { AppNavigator.shared.go(place) }
    }
}

// MARK: - Страница входа: ролик сверху, слова и ответы снизу

private struct EntryPage<Options: View, Actions: View>: View {
    /// Ролик `DemoRenders/<clip>.mp4` с кадром того же имени; пусто — стоит `picture`.
    let clip: String
    var picture: String?
    /// Какую часть высоты занимает картинка.
    var share: CGFloat
    let title: String
    let note: String
    let actions: Actions
    let options: Options
    @Environment(\.dynamicTypeSize) private var textSize

    init(clip: String, picture: String? = nil, share: CGFloat = 0.6, title: String, note: String,
         @ViewBuilder actions: () -> Actions, @ViewBuilder options: () -> Options) {
        self.clip = clip
        self.picture = picture
        self.share = share
        self.title = title
        self.note = note
        self.actions = actions()
        self.options = options()
    }

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .top) {
                media.frame(width: box.size.width, height: box.size.height * share + 60).clipped().ignoresSafeArea(edges: .top)
                ScrollView {
                    VStack(spacing: 18) {
                        Spacer(minLength: 120)
                        VStack(spacing: 18) {
                            VStack(spacing: 8) {
                                Text(verbatim: title.tr.held).maketFont(34, .semibold, relativeTo: .largeTitle).tracking(-1.1).foregroundStyle(Theme.ink)
                                    .accessibilityAddTraits(.isHeader)
                                Text(verbatim: note.tr.held).font(.body).foregroundStyle(Theme.inkSecondary)
                            }
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            options
                            actions
                        }
                        .background { if textSize > .xLarge { wordsShade } }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 10)
                    .readableWidth(560)
                    // Помещается — слова и кнопки внизу под пальцем; крупный шрифт — прокрутка.
                    .frame(minHeight: box.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
            }
        }
    }

    /// Крупные слова поднимаются на светлую часть картинки — под ними своя тень.
    private var wordsShade: some View {
        LinearGradient(stops: [.init(color: Theme.background.opacity(0), location: 0), .init(color: Theme.background.opacity(0.72), location: 0.22),
                               .init(color: Theme.background.opacity(0.86), location: 1)], startPoint: .top, endPoint: .bottom)
            .padding(.top, -90).padding(.horizontal, -400).padding(.bottom, -200)
            .accessibilityHidden(true)
    }

    private var media: some View {
        ZStack {
            Group {
                if let picture {
                    Color.clear.overlay { Image(picture).resizable().scaledToFill() }
                } else {
                    MaketClipPicture(clip: clip)
                }
            }
            .id(picture ?? clip)
            .transition(.opacity)
            LinearGradient(stops: [.init(color: Color.black.opacity(0.4), location: 0), .init(color: Color.black.opacity(0), location: 0.25),
                                   .init(color: Theme.background.opacity(0), location: 0.4), .init(color: Theme.background, location: share == 1 ? 0.92 : 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.35), value: picture ?? clip)
        .accessibilityHidden(true)
    }
}

/// Ответы одним списком: значок, слова, галочка справа.
private struct EntryChoices: View {
    struct Item: Identifiable {
        let id: String
        let symbol: String
        /// Русские ключи.
        let title: String
        let note: String
        var price: String? = nil
    }

    let items: [Item]
    let picked: String
    let choose: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                let on = item.id == picked
                Button { Haptics.selection(); withAnimation(.snappy(duration: 0.2)) { choose(item.id) } } label: { row(item, on: on) }
                    .buttonStyle(PressScaleStyle(scale: 0.99))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(on ? .isSelected : [])
                if item.id != items.last?.id { Divider().overlay(Theme.hairline).padding(.leading, 58) }
            }
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private func row(_ item: Item, on: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: item.symbol).font(.title3.weight(.medium)).foregroundStyle(on ? Theme.accent : Theme.inkSecondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                HStack(spacing: 6) {
                    Text(item.note.tr).foregroundStyle(Theme.muted)
                    if let price = item.price { Text(verbatim: "· " + price).foregroundStyle(Theme.accent) }
                }
                .font(.subheadline)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                Circle().strokeBorder(on ? Color.clear : Theme.faint, lineWidth: 1.5)
                if on {
                    Circle().fill(Theme.fill)
                    Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
                }
            }
            .frame(width: 27, height: 27)
        }
        .padding(.horizontal, 15).padding(.vertical, 10)
        .frame(minHeight: 62)
        .background(on ? Theme.panelRaised : Color.clear)
        .contentShape(Rectangle())
    }
}

// MARK: - Линейка ремонта: одна комната от голых стен до готовой

private struct EntryStory: View {
    let onNext: () -> Void
    /// Место на линейке, 0…6.
    @State private var value: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stop: FirstRun.Stop { FirstRun.stops[Int(value.rounded())] }

    var body: some View {
        GeometryReader { box in
            let photo = min(box.size.height * 0.6, 620)
            VStack(spacing: 0) {
                EntryRoom(value: value).frame(width: box.size.width, height: photo + 60).clipped()
                    .overlay {
                        LinearGradient(stops: [.init(color: Color.black.opacity(0.4), location: 0), .init(color: Color.black.opacity(0), location: 0.25),
                                               .init(color: Theme.background.opacity(0), location: 0.62), .init(color: Theme.background, location: 1)],
                                       startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
                    }
                    .padding(.top, -60)
                    .accessibilityHidden(true)
                VStack(spacing: 18) {
                    EntryScrubber(value: $value)
                    VStack(spacing: 6) {
                        Text(stop.title.tr).maketFont(32, .semibold, relativeTo: .largeTitle).tracking(-1).foregroundStyle(Theme.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(verbatim: stop.note.tr.held).font(.body).foregroundStyle(Theme.inkSecondary)
                    }
                    .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: stop.id)
                    Button { Haptics.tap(); onNext() } label: { MaketButtonFace(title: "Начать со своей комнаты", kind: .primary) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                }
                .padding(.horizontal, 20).padding(.bottom, 10)
                .readableWidth(560)
            }
        }
        // Показать, что линейка живая: сама доезжает до «Размеров».
        .task {
            guard !reduceMotion, value == 0 else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, value == 0 else { return }
            withAnimation(.easeInOut(duration: 1.4)) { value = 1 }
        }
    }
}

/// Слои комнаты: голые стены, размеры, дизайн, цены, закупка, работа, готово. Рисунок — в поле 390 × 500 снимка.
private struct EntryRoom: View, Animatable {
    var value: Double

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    private static let field = CGSize(width: 390, height: 500)

    var body: some View {
        GeometryReader { box in
            let k = max(box.size.width / Self.field.width, box.size.height / Self.field.height)
            let size = CGSize(width: Self.field.width * k, height: Self.field.height * k)
            ZStack {
                photo("room-before")
                sizes(k).opacity(min(FirstRun.reveal(value, 0.35, 0.95), 1 - FirstRun.reveal(value, 1.05, 1.5)))
                layer(FirstRun.reveal(value, 1.05, 1.95), size) { photo("room-after") }
                prices(k).opacity(min(FirstRun.reveal(value, 2.4, 2.95), 1 - FirstRun.reveal(value, 3.05, 3.5)))
                layer(FirstRun.reveal(value, 3.05, 3.95), size) { MaketClipPicture(clip: "home-cart", playing: value > 3.4 && value < 4.6) }
                layer(FirstRun.reveal(value, 4.05, 4.95), size) { MaketClipPicture(clip: "home-crew", playing: value > 4.4 && value < 5.6) }
                layer(FirstRun.reveal(value, 5.05, 5.95), size) { MaketClipPicture(clip: "home-living", playing: value > 5.4) }
            }
            .frame(width: size.width, height: size.height)
            .position(x: box.size.width / 2, y: box.size.height / 2)
        }
    }

    private func photo(_ name: String) -> some View {
        Color.clear.overlay { Image(name).resizable().scaledToFill() }.clipped()
    }

    /// Слой открывается слева направо, на краю — белая линия.
    @ViewBuilder private func layer<Content: View>(_ share: Double, _ size: CGSize, @ViewBuilder _ content: () -> Content) -> some View {
        if share > 0 {
            Color.clear.overlay { content() }.clipped()
                .mask(alignment: .leading) { Rectangle().frame(width: size.width * share) }
                .overlay(alignment: .leading) {
                    if share < 1 { Rectangle().fill(Theme.onScene).frame(width: 2).offset(x: size.width * share - 1) }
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
    }

    private func tag(_ text: String, _ x: CGFloat, _ y: CGFloat, _ k: CGFloat, main: Bool = false) -> some View {
        Text(verbatim: text).font(.subheadline.weight(.semibold)).foregroundStyle(main ? Theme.onAccent : Theme.onScene).lineLimit(1)
            .padding(.horizontal, 13).padding(.vertical, 7)
            .background(main ? Theme.sceneAccent : Theme.photoTag.opacity(0.85), in: Capsule())
            .fixedSize()
            .position(x: x * k, y: y * k)
    }
}

/// Метр с белой ручкой: семь остановок, отпустили — встаёт на ближайшую.
private struct EntryScrubber: View {
    @Binding var value: Double
    @State private var start: Double?
    @State private var mark = 0

    private var last: Double { Double(FirstRun.stops.count - 1) }
    private static let knob: CGFloat = 46

    var body: some View {
        VStack(spacing: 7) {
            GeometryReader { box in
                let way = box.size.width - Self.knob, x = Self.knob / 2 + way * value / last
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.panel).frame(height: 36)
                    ruler(way).frame(height: 36)
                    Circle().fill(Theme.onScene)
                        .overlay { HStack(spacing: 5) {
                                Image(systemName: "chevron.left")
                                Image(systemName: "chevron.right")
                            }
                            .font(.caption.weight(.bold)).foregroundStyle(Theme.photoTag) }
                        .frame(width: Self.knob, height: Self.knob)
                        .shadow(color: Color.black.opacity(0.4), radius: 8, y: 2)
                        .position(x: x, y: Self.knob / 2)
                }
                .frame(height: Self.knob)
                .contentShape(Rectangle())
                .gesture(drag(way))
            }
            .frame(height: Self.knob)
            labels
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Время ремонта"))
        .accessibilityValue(Text(FirstRun.stops[Int(value.rounded())].title.tr))
        .accessibilityAdjustableAction { way in
            let next = value.rounded() + (way == .increment ? 1 : -1)
            value = min(max(next, 0), last)
        }
    }

    private func ruler(_ way: CGFloat) -> some View {
        Canvas { context, size in
            let steps = Int(last) * 6
            for index in 0...steps {
                let x = Self.knob / 2 + way * CGFloat(index) / CGFloat(steps), big = index % 6 == 0
                let passed = Double(index) / 6 <= value + 0.01
                let height: CGFloat = big ? 14 : 7
                context.fill(Path(CGRect(x: x - (big ? 1 : 0.5), y: (size.height - height) / 2, width: big ? 2 : 1, height: height)),
                             with: .color(passed ? Theme.sceneAccent : Theme.onScene.opacity(big ? 0.5 : 0.28)))
            }
        }
        .allowsHitTesting(false)
    }

    private var labels: some View {
        HStack(spacing: 0) {
            ForEach(FirstRun.stops) { stop in
                let on = stop.id == Int(value.rounded())
                Text(stop.mark.tr).font(.caption2.weight(on ? .semibold : .regular)).foregroundStyle(on ? Theme.ink : Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private func drag(_ way: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                let next = min(max(Double((drag.location.x - Self.knob / 2) / max(way, 1)) * last, 0), last)
                // Взяли не за ручку — она подъезжает к пальцу, а не прыгает.
                if start == nil { start = value; withAnimation(.easeOut(duration: 0.18)) { value = next } } else { value = next }
                let now = Int(value.rounded())
                if now != mark { mark = now; Haptics.selection() }
            }
            .onEnded { _ in
                start = nil
                withAnimation(.snappy(duration: 0.3)) { value = value.rounded() }
            }
    }
}
