import SwiftUI

// MARK: - Знакомство: три экрана
// Ролик «Как это работает» → «Что у вас?» → «С чего начнём?» и город. Что спросить, с чего советовать и какие способы умеет этот
// iPhone — Core/FirstRun.swift; те же четыре способа — на пустом «Доме». Камеру и уведомления здесь не просим: спросит само дело.
// Показывается один раз, новичку (`MarkaryanApp`); ещё раз — «Помощь» → «Знакомство ещё раз».

struct MaketOnboardingView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private let onFinish: () -> Void

    @State private var page: FirstRun.Page
    @State private var home = FirstRun.Home.apartment
    @State private var picked: FirstRun.Way?
    /// Закрываем один раз: второе касание во время ухода экрана ничего не откроет.
    @State private var left = false

    init(initialStep: Int = 0, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        _page = State(initialValue: FirstRun.Page(rawValue: min(max(initialStep, 0), FirstRun.Page.allCases.count - 1)) ?? .film)
    }

    private var phone: FirstRun.Phone { .this }
    private var ways: [FirstRun.Way] { FirstRun.ways(home, phone: phone) }
    /// Выбран первый, пока человек не выбрал сам.
    private var way: FirstRun.Way { picked.flatMap { ways.contains($0) ? $0 : nil } ?? ways[0] }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                top
                content.id(page).transition(.opacity)
            }
            .screenBackground()
            .toolbar(.hidden, for: .navigationBar)
        }
        .holdsScreen(true)
        .task { if billing.me == nil { await billing.refreshBalance() } }
        .onAppear { QAPerf.firstFrame("onboarding") }
    }

    // MARK: Шапка: назад, «2 из 3», «Пропустить»

    private var top: some View {
        HStack(spacing: 12) {
            if page != .film {
                CircleGlassButton("chevron.left", label: "Назад") { turn(to: FirstRun.Page(rawValue: page.rawValue - 1) ?? .film) }
            }
            Text(String(format: "%lld из %lld".tr, page.rawValue + 1, FirstRun.Page.allCases.count))
                .font(.headline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.muted)
            Spacer()
            Button { finish(nil) } label: { Text("Пропустить").font(.subheadline.weight(.bold)).maketHeaderPill() }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityHint(Text("Закрыть знакомство и открыть «Дом»"))
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .readableWidth(720)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .film: film
        case .home: homes
        case .start: start
        }
    }

    private func column<Content: View>(_ title: String, _ note: String, @ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title.tr).screenTitleStyle().accessibilityAddTraits(.isHeader)
                    Text(note.tr).font(.body).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                content()
            }
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 20)
            .readableWidth(720)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: 1. Ролик

    private var film: some View {
        column("Весь ремонт — в телефоне", "Снимите комнату — получите план, дизайн и смету. Деньги, сроки и мастера — здесь же.") {
            HowItWorksCard { _ in turn(to: .home) }
        }
        .maketPinned { PrimaryButton(title: "Дальше", icon: "arrow.right") { turn(to: .home) } }
    }

    // MARK: 2. «Что у вас?»

    private var homes: some View {
        column("Что у вас?", "От ответа зависят этапы и подсказки. Поменять можно в любой момент.") {
            MaketActionGroup {
                ForEach(FirstRun.Home.allCases) { item in
                    MaketActionRow(symbol: item.symbol, title: item.title, detail: item.note, separator: item != .browse, clip: Self.clip(item)) { answer(item) }
                }
            }
        }
    }

    private static func clip(_ home: FirstRun.Home) -> String {
        switch home {
        case .apartment: return "apartment"
        case .house: return "house"
        case .invited: return "team"
        case .browse: return "tour"
        }
    }

    private func answer(_ item: FirstRun.Home) {
        guard !left else { return }
        home = item
        OnboardingGoal.save(item.goal)
        switch item.next {
        case .start:
            // Объект уже чем‑то заполнен (знакомство открыли ещё раз) — его тип не трогаем.
            if store.isActiveObjectBlank, let kind = item.kind.flatMap(ProjectKind.init(rawValue:)) { store.setObjectKind(kind, source: .onboarding) }
            picked = nil
            turn(to: .start)
        case .code: finish(.joinByCode, "code")
        case .example: finish(.example, "example")
        }
    }

    // MARK: 3. «С чего начнём?»

    private var start: some View {
        column("С чего начнём?", "Выберите, что сделать первым. Остальное — на «Доме».") {
            tiles
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: CreditGift.line(billing.me) ?? "Кредиты нужны только для ИИ.".tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: CreditGift.meaning(rate: billing.rate)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
            MaketActionGroup {
                NavigationLink { PlaceView(.city) } label: {
                    MaketActionRowLabel(symbol: "mappin.and.ellipse", title: "Город и цены", detail: store.projectCityOrNil ?? "не выбран — цены средние")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .maketPinned {
            PrimaryButton(title: way.button, icon: way.needsCamera ? "camera.fill" : "arrow.right") { finish(Self.place(way), way.rawValue) }
            MaketLink("Осмотреться самому", chevron: false) { finish(nil) }
        }
    }

    /// Две в ряд; на крупном шрифте — столбиком.
    private var tiles: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(ways) { tile($0) }
        }
    }

    private func tile(_ item: FirstRun.Way) -> some View {
        let on = item == way
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return MaketTile(clip: Self.film(item), title: item.title, note: item.note(phone), credits: item.work == nil ? 0 : nil, tag: price(item)) {
            Haptics.selection()
            withAnimation(.snappy(duration: 0.2)) { picked = item }
        }
        .overlay { shape.strokeBorder(on ? Theme.fill : Color.clear, lineWidth: 3).allowsHitTesting(false) }
        .overlay(alignment: .topTrailing) {
            if on { MaketCheckMark(on: true).padding(8).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .overlay(alignment: .topLeading) {
            if item == ways.first { MaketTag("Советуем", kind: .photo).padding(.leading, 8).padding(.top, 70).allowsHitTesting(false) }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Цена работы ИИ на плитке; прайс ещё не пришёл — плитка без метки, а не с чужим числом.
    private func price(_ item: FirstRun.Way) -> String? {
        guard let work = item.work else { return nil }
        let price = billing.price(work)
        switch price {
        case .credits, .pack, .free: return price.text
        case .loading, .failed, .atLaunch: return nil
        }
    }

    private static func film(_ way: FirstRun.Way) -> String {
        switch way {
        case .scanRoom: return "shelf-scan"
        case .planPhoto: return "shelf-planfoto"
        case .drawRoom: return "shelf-draw"
        case .designPhoto: return "shelf-dphoto"
        case .houseOutside: return "shelf-housescan"
        case .facade: return "shelf-facade"
        case .roomBySize: return "shelf-ruler"
        }
    }

    private static func place(_ way: FirstRun.Way) -> AppPlace {
        switch way {
        case .scanRoom: return .scanRoom
        case .planPhoto: return .planPhoto
        case .drawRoom: return .drawRoom
        case .designPhoto: return .designPhoto
        case .houseOutside: return .houseOutside
        case .facade: return .facade
        case .roomBySize: return .roomBySize
        }
    }

    // MARK: Переходы

    private func turn(to next: FirstRun.Page) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { page = next }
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
