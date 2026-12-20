import SwiftUI
import UserNotifications

// MARK: - Онбординг в светлом стиле: четыре страницы на меше (знакомство с «Домом в соснах», обмер, дизайн,
// цель и город) и финал «Всё готово» с названием объекта и уведомлениями.

enum OnboardingGoal: String, CaseIterable, Identifiable {
    case apartment, house, contractor, designer, browse
    var id: String { rawValue }

    /// Что предлагаем на странице «Что планируете?». `designer` остаётся для ранее сохранённого выбора.
    static let pickable: [OnboardingGoal] = [.apartment, .house, .contractor, .browse]

    var icon: String {
        switch self {
        case .apartment: "sofa.fill"
        case .house: "house.lodge.fill"
        case .contractor: "doc.text.fill"
        case .designer: "paintpalette.fill"
        case .browse: "sparkles"
        }
    }
    var palette: IconPalette {
        switch self {
        case .apartment: .orange
        case .house: .green
        case .contractor: .blue
        case .designer: .pink
        case .browse: .violet
        }
    }
    var title: String {
        switch self {
        case .apartment: "Ремонт квартиры"
        case .house: "Строю дом"
        case .contractor: "Смета для клиента"
        case .designer: "Я дизайнер интерьера"
        case .browse: "Просто смотрю"
        }
    }
    var subtitle: String {
        switch self {
        case .apartment: "Обмер, дизайн, смета материалов и работ"
        case .house: "Проект, этажи, фундамент, кровля, бюджет"
        case .contractor: "Прорабам и дизайнерам: КП, тендеры, приёмка"
        case .designer: "Сканы, визуализации и прогулка"
        case .browse: "Готовые планировки, идеи и рендеры"
        }
    }
    var scene: FeatureSceneKind {
        switch self {
        case .apartment, .designer, .browse: .design
        case .house: .house
        case .contractor: .documents
        }
    }
    var features: [(icon: String, title: String, text: String)] {
        switch self {
        case .apartment: [
            ("camera.metering.matrix", "Точный план за минуту", "Обойдите комнату с iPhone — стены, окна, двери и площади."),
            ("figure.walk", "Ремонт виден заранее", "Дизайн по фото и видеоролик прогулки по будущему дому или квартире — фотореалистичное видео 4K."),
            ("checkmark.shield.fill", "Без переплат", "Смета по ценам вашего города, проверка сметы подрядчика и бюджет."),
        ]
        case .house: [
            ("house.lodge.fill", "Макет дома снаружи", "Стены, крыша, окна, площади кровли и фасада — за один обход."),
            ("sun.max.fill", "Цифровой двойник", "Солнце и тени, теплопотери, солнечные панели и рельеф участка."),
            ("list.bullet.rectangle.fill", "Ведомость и тендер", "Материалы для кровельщика и фасадчика, цены бригад по точной смете."),
        ]
        case .contractor: [
            ("doc.text.magnifyingglass", "Смета по документам", "АР, КР, ТЗ или Excel — объёмы, материалы и цены города за 5–15 минут."),
            ("signature", "КП с вашими реквизитами", "PDF для заказчика за минуту, проверка чужих смет по рынку."),
            ("checkmark.seal.fill", "Приёмка с iPhone Pro", "Ровность по нормам, дефекты по фото и акт в PDF."),
        ]
        case .designer: [
            ("cube.transparent.fill", "Скан и план помещения", "Точные размеры с iPhone Pro, чертежи А3 и развёртки."),
            ("wand.and.stars", "Визуализации с ИИ", "Фотореалистичный рендер по точной геометрии, ваши материалы."),
            ("video.fill", "Прогулка для клиента", "Мини‑карта, «как сейчас / с дизайном» и видео прогулки в 4K."),
        ]
        case .browse: [
            ("house.lodge.fill", "«Дом в соснах» — пример", "Все функции на готовом проекте: план, 3D, прогулка и смета."),
            ("square.grid.2x2.fill", "Идеи и планировки", "Готовые решения, стили и рендеры для вдохновения."),
            ("figure.walk", "Прогулка по дому", "Пройдитесь по комнатам от первого лица — бесплатно."),
        ]
        }
    }
    var action: String {
        switch self {
        case .apartment: "Отсканировать комнату"
        case .house: "Снять дом снаружи"
        case .contractor: "Посчитать смету"
        case .designer: "Отсканировать помещение"
        case .browse: "Посмотреть пример"
        }
    }
    var placeholder: String {
        switch self {
        case .apartment: "Например, квартира на Ленина"
        case .house: "Например, дом за городом"
        case .contractor: "Например, коттедж заказчика"
        case .designer: "Например, студия клиента"
        case .browse: "Например, мой будущий дом"
        }
    }
    var presets: [String] {
        switch self {
        case .apartment: ["Квартира", "Студия", "Ремонт"]
        case .house: ["Дом", "Дача", "Баня"]
        case .contractor: ["Коттедж", "Квартира", "Офис"]
        case .designer: ["Квартира", "Студия", "Офис"]
        case .browse: ["Дом", "Квартира", "Дача"]
        }
    }

    static let key = "onboarding.goal"
    static var saved: OnboardingGoal? { UserDefaults.standard.string(forKey: key).flatMap(OnboardingGoal.init(rawValue:)) }
}

struct OnboardingView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onFinish: () -> Void
    @State private var step: Int
    @State private var forward = true
    @State private var goal: OnboardingGoal?
    @State private var objectName = ""
    @State private var pickCity = false
    @State private var notifications: Bool?
    /// Пока тянут ползунок света на странице «Дизайн», свайп не листает страницы.
    @State private var sliderActive = false
    @FocusState private var focused: Bool
    /// Страницы с точками (0…3) и финал «Всё готово» (4).
    private let pages = 4
    private let steps = 5

    /// `initialLive` — прежний параметр маршрутов снимков экрана; заставка теперь сразу живая.
    init(initialStep: Int = 0, initialLive: Bool = false, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        _step = State(initialValue: min(max(initialStep, 0), 4))
        _goal = State(initialValue: initialStep >= 3 ? .apartment : nil)
    }

    var body: some View {
        ZStack {
            MeshBackground()
            VStack(spacing: 0) {
                topBar
                ZStack {
                    content
                        .id(step)
                        .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                                removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
                    guard !sliderActive, abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    if v.translation.width < -70 { next() } else if v.translation.width > 70 { back() }
                })
                bottomBar
            }
        }
        .interactiveDismissDisabled()
        .sheet(isPresented: $pickCity) { RegionPickerView() }
    }

    // MARK: Навигация

    private var canAdvance: Bool { step != pages - 1 || goal != nil }

    private func next() {
        guard canAdvance else { return }
        focused = false
        guard step < steps - 1 else { finish(start: true); return }
        Haptics.tap()
        forward = true
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { step += 1 }
    }

    private func back() {
        guard step > 0 else { return }
        focused = false
        forward = false
        Haptics.selection()
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { step -= 1 }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if step > 0 {
                Button { back() } label: {
                    Label("Назад", systemImage: "chevron.left")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .glassSurface(in: Capsule(), interactive: true)
                }
                .buttonStyle(.pressScale)
                .transition(.scale.combined(with: .opacity))
            } else {
                AppMark(size: 32)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(Brand.name).font(.headline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                // Сколько шагов и где мы.
                Text(String(format: "Шаг %lld из %lld".tr, step + 1, steps))
                    .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            if step < steps - 1 {
                Button { finish(start: false) } label: {
                    Text("Пропустить").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .glassSurface(in: Capsule(), interactive: true)
                }
                .buttonStyle(.pressScale)
                .accessibilityHint(Text("Закрыть знакомство и перейти на главную"))
            }
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 8)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: step)
    }

    @ViewBuilder private var bottomBar: some View {
        if step >= pages {
            doneActions
        } else {
            VStack(alignment: .trailing, spacing: 8) {
                if !canAdvance {
                    // Почему «Начать» недоступна и что сделать.
                    MaketDisabledReason("Выберите, что планируете, — или нажмите «Пропустить» вверху.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 16) {
                    OnboardingPageDots(count: pages, index: step)
                    Spacer(minLength: 0)
                    PrimaryButton(title: step == pages - 1 ? "Начать" : "Далее", icon: "arrow.right") { next() }
                        .frame(maxWidth: step == pages - 1 ? 230 : 172)
                        .disabled(!canAdvance)
                }
            }
            .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 10)
            .readableWidth(620)
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case 0: welcomePage
        case 1: scanPage
        case 2: designPage
        case 3: goalPage
        default: doneStep
        }
    }

    // MARK: 1–3. Рассказ: картинка + кикер + большой заголовок

    private func storyPage<Visual: View>(kicker: String, icon: String, title: String, text: String,
                                         @ViewBuilder visual: () -> Visual) -> some View {
        let picture = visual()
        return GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    picture
                        .frame(height: min(470, max(250, geo.size.height - 310)))
                        .padding(.horizontal, 4)
                    VStack(alignment: .leading, spacing: 12) {
                        KickerLabel(kicker, icon: icon).appearStagger(index: 1, step: 0.08)
                        Text(title.tr).font(.system(size: 34, weight: .heavy)).tracking(-1.1).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .appearStagger(index: 2, step: 0.08)
                        Text(text.tr).font(.body).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .appearStagger(index: 3, step: 0.08)
                    }
                    .padding(.horizontal, 10)
                }
                .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 12)
                .readableWidth(620)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var welcomePage: some View {
        storyPage(kicker: "Добро пожаловать", icon: "sparkles", title: "Дом мечты — от обмера до сметы",
                  text: "Снимите комнаты, расставьте мебель, погуляйте по дому и сразу узнайте, сколько стоит каждый шаг.") {
            OnboardingPhotoCard { PinesHeroVisual(paused: reduceMotion) }
                .overlay(alignment: .topLeading) {
                    OnboardingFloatChip(symbol: "viewfinder", palette: .blue, title: "Обмер лидаром", subtitle: "комната за 2 минуты", index: 0)
                        .offset(x: -12, y: 36)
                }
                .overlay(alignment: .trailing) {
                    OnboardingFloatChip(symbol: "rublesign", palette: .green, title: "Смета 31,4 млн ₽", subtitle: "цены вашего города", index: 1)
                        .offset(x: 12, y: 24)
                }
                .overlay(alignment: .bottomLeading) {
                    OnboardingFloatChip(symbol: "figure.walk", palette: .violet, title: "Прогулка в 3D", subtitle: "до стройки", index: 2)
                        .offset(x: 8, y: -20)
                }
        }
    }

    private var scanPage: some View {
        storyPage(kicker: "Обмер", icon: "viewfinder", title: "Комната за 2 минуты. Просто пройдитесь",
                  text: "Ведите iPhone вдоль стен: приложение выпрямит углы и найдёт окна, двери, колонны и пилоны. Без лидара — по фото.") {
            OnboardingPhotoCard { OnboardingScanVisual(reduceMotion: reduceMotion) }
                .overlay(alignment: .topTrailing) {
                    OnboardingFloatChip(symbol: "checkmark", palette: .green, title: "Углы ровно 90°", subtitle: "стены сшиты", index: 0)
                        .offset(x: 12, y: 26)
                }
                .overlay(alignment: .bottomLeading) {
                    OnboardingFloatChip(symbol: "building.columns.fill", palette: .slate, title: "Колонны и пилоны", subtitle: "находим сами", index: 1)
                        .offset(x: -12, y: -56)
                }
        }
    }

    private var designPage: some View {
        storyPage(kicker: "Дизайн", icon: "paintbrush.pointed.fill", title: "Расставьте мебель и прогуляйтесь по дому",
                  text: "Каталог мебели и отделки, свет по времени суток, фото‑рендер и прогулка от первого лица.") {
            OnboardingDesignVisual(reduceMotion: reduceMotion) { editing in
                if editing { sliderActive = true } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { sliderActive = false }
                }
            }
        }
    }

    // MARK: 4. Цель и город

    private var goalPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Что планируете?").font(.system(size: 34, weight: .heavy)).tracking(-1.1).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Настроим главный экран и подсказки под вашу задачу.").font(.body).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 6)
                ForEach(Array(OnboardingGoal.pickable.enumerated()), id: \.element) { index, item in
                    OnboardingGoalCard(goal: item, selected: goal == item) {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { goal = item }
                    }
                    .appearStagger(index: index, step: 0.06)
                }
                regionCard
                    .padding(.top, 10)
                    .appearStagger(index: 4, step: 0.06)
            }
            .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 16)
            .readableWidth(620)
        }
        .scrollIndicators(.hidden)
    }

    private var regionCard: some View {
        HStack(spacing: 14) {
            GradientIconTile(store.userRegion?.source == .location ? "location.fill" : "mappin.and.ellipse", palette: .green, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                // Город не выбран — не «Ваш город: Сочи» (запасной город цен — не город человека).
                Text(store.projectCityOrNil.map { String(format: "Ваш город: %@".tr, $0) } ?? "Выберите город для цен".tr)
                    .font(.headline).foregroundStyle(Theme.ink)
                    .lineLimit(2).minimumScaleFactor(0.8)
                Text("Цены материалов и работ по региону").font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 8) {
                Button { pickCity = true } label: {
                    HStack(spacing: 3) {
                        Text((store.projectCityOrNil == nil ? "Выбрать" : "Изменить").tr)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                    .tapArea(8)
                }
                Button { Haptics.tap(); Task { _ = await store.detectRegion() } } label: {
                    Group {
                        if store.regionDetecting {
                            ProgressView().controlSize(.small).tint(Theme.accent)
                        } else {
                            Label("Определить", systemImage: "location.fill")
                        }
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Theme.panelRaised, in: Capsule())
                }
                .disabled(store.regionDetecting)
            }
            .buttonStyle(.pressScale)
        }
        .padding(16)
        .softCard()
    }

    // MARK: 5. Всё готово

    private var doneStep: some View {
        let g = goal ?? .apartment
        return ScrollView {
            VStack(spacing: 16) {
                OnboardingSuccessBurst(reduceMotion: reduceMotion).frame(width: 170, height: 170).padding(.top, 4)
                VStack(spacing: 6) {
                    Text("Всё готово!").font(.system(size: 34, weight: .heavy)).tracking(-1.1).foregroundStyle(Theme.ink)
                    Text("Первый результат — уже через минуту.").font(.body).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.center)
                featuresCard(g)
                objectCard(g)
                notificationsCard
                trustCard
            }
            .padding(.horizontal, 22).padding(.bottom, 16)
            .readableWidth(620)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var doneActions: some View {
        let g = goal ?? .apartment
        return VStack(spacing: 10) {
            PrimaryButton(title: g.action, icon: "sparkles") { finish(start: true) }
            Button("Сначала осмотреться") { finish(start: false) }
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .tapArea(8)
        }
        .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 10)
        .readableWidth(620)
    }

    private func featuresCard(_ g: OnboardingGoal) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                GradientIconTile(g.icon, palette: g.palette, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(g.title.tr).font(.headline).foregroundStyle(Theme.ink)
                    Text("Вот что вы получите").font(.caption.weight(.medium)).foregroundStyle(Theme.muted)
                }
            }
            ForEach(Array(g.features.enumerated()), id: \.offset) { index, f in
                OnboardingFeatureRow(icon: f.icon, title: f.title, text: f.text, palette: IconPalette.cycle(index + 1))
                    .appearStagger(index: index + 1, step: 0.08)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func objectCard(_ g: OnboardingGoal) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Название объекта").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            TextField("", text: $objectName, prompt: Text(g.placeholder.tr).foregroundColor(Theme.faint))
                .focused($focused).submitLabel(.done).onSubmit { focused = false }
                .font(.body.weight(.semibold)).foregroundStyle(Theme.ink).tint(Theme.accent)
                .padding(15)
                .fieldSurface(14, focused: focused)
            HStack(spacing: 8) {
                ForEach(g.presets, id: \.self) { preset in
                    GlassChip(preset, selected: objectName == preset.tr) { objectName = preset.tr }
                }
            }
            Text("Можно не заполнять — назовёте позже. Объект хранится на вашем iPhone.").font(.caption).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private var notificationsCard: some View {
        Button { askNotifications() } label: {
            HStack(spacing: 12) {
                GradientIconTile(notifications == true ? "bell.badge.fill" : "bell.fill", palette: .orange, size: 44)
                    .symbolEffect(.bounce, value: notifications == true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notifications == true ? "Уведомления включены" : "Сообщать, когда готово").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    Text("Смета считается 5–15 минут, макет дома — 1–3 минуты. Можно закрыть приложение.").font(.caption).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: notifications == true ? "checkmark.circle.fill" : "chevron.right")
                    .foregroundStyle(notifications == true ? Theme.success : Theme.faint)
            }
            .padding(16)
            .softCard()
        }
        .buttonStyle(PremiumCardPressStyle())
        .disabled(notifications == true)
    }

    private var trustCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            trust("gift.fill", "Калькуляторы, сканы, AR‑рулетка и прогулка — бесплатно")
            trust("arrow.uturn.backward.circle.fill", "Если ИИ не справился — кредиты вернутся сами")
            HStack(alignment: .top, spacing: 2) {
                trust("hand.raised.fill", "Фото и документы уходят ИИ только с вашего согласия")
                MaketInfoButton("Что видит ИИ", text: "Фото, документы и ваши вопросы ИИ получает, только когда вы сами запускаете функцию с ИИ и согласились на это. Без согласия на сервер уходят лишь названия и количество работ и материалов и ваш город — чтобы подобрать рыночные цены для сметы.")
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .softCard(fill: Theme.accentTint)
    }

    private func trust(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 24)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func askNotifications() {
        Haptics.tap()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { notifications = granted } }
        }
    }

    /// `start` — сразу открыть первое дело по цели (скан, обмер дома, смету, пример).
    private func finish(start: Bool) {
        focused = false
        let name = objectName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { store.passport.name = name }
        if let goal { UserDefaults.standard.set(goal.rawValue, forKey: OnboardingGoal.key) }
        // «Ремонт квартиры» / «Строю дом» — тип первого объекта (в прогулке: вид из окна или улица и фасад).
        // Объект, где тип уже выбрал человек, не трогаем.
        if store.inObject, store.passport.kindSource?.isChoice != true {
            if goal == .apartment { store.setObjectKind(.apartment, source: .onboarding) }
            if goal == .house { store.setObjectKind(.house, source: .onboarding) }
        }
        store.track("onboarding_done_\(goal?.rawValue ?? "skip")")
        Haptics.success()
        let target = start ? goal : nil
        onFinish()
        guard let target else { return }
        // Экран онбординга сначала закрывается — потом открываем первое дело.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            switch target {
            case .house: store.showHouseScan = true
            case .contractor: store.tab = 1
            case .apartment, .designer: store.tab = 2
            case .browse: store.tab = 0
            }
        }
    }
}

// MARK: - Детали

/// Точки страниц: текущая — вытянутая изумрудная капсула.
private struct OnboardingPageDots: View {
    let count: Int
    let index: Int
    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == index ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.ink.opacity(0.14)))
                    .frame(width: i == index ? 26 : 8, height: 8)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: index)
        .accessibilityElement()
        .accessibilityLabel(Text(String(format: "%lld из %lld".tr, index + 1, count)))
    }
}

/// Большая карточка‑картинка страницы: скругление 30, белый блик по краю, приподнятая тень.
private struct OnboardingPhotoCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.6), lineWidth: 1))
            .shadow(color: Theme.raisedShadowTight, radius: 4, y: 2)
            .shadow(color: Theme.raisedShadow, radius: 20, y: 18)
    }
}

/// Стеклянный чип с объёмной иконкой, «парящий» над краем картинки.
private struct OnboardingFloatChip: View {
    let symbol: String
    let palette: IconPalette
    let title: String
    let subtitle: String
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var bob = false

    var body: some View {
        HStack(spacing: 10) {
            GradientIconTile(symbol, palette: palette, size: 36)
                .symbolEffect(.bounce, value: shown)
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                Text(subtitle.tr).font(.caption.weight(.medium)).foregroundStyle(Theme.muted)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.vertical, 9).padding(.leading, 9).padding(.trailing, 14)
        .glassCard(radius: 20)
        .scaleEffect(shown ? 1 : 0.82)
        .opacity(shown ? 1 : 0)
        .offset(y: bob ? -4 : 4)
        .accessibilityElement(children: .combine)
        .onAppear {
            let delay = 0.25 + Double(index) * 0.16
            withAnimation(.spring(response: 0.5, dampingFraction: 0.72).delay(reduceMotion ? 0 : delay)) { shown = true }
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.4 + Double(index) * 0.5).repeatForever(autoreverses: true).delay(delay)) { bob = true }
        }
    }
}

struct OnboardingGoalCard: View {
    let goal: OnboardingGoal
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                GradientIconTile(goal.icon, palette: goal.palette, size: 58, selected: selected)
                VStack(alignment: .leading, spacing: 3) {
                    Text(goal.title.tr).font(.system(.headline, weight: .bold)).foregroundStyle(Theme.ink)
                    Text(goal.subtitle.tr).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                ZStack {
                    Circle().strokeBorder(Theme.ink.opacity(0.16), lineWidth: 2)
                        .opacity(selected ? 0 : 1)
                    Circle().fill(Theme.accentGradient)
                        .overlay(Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(.white))
                        .scaleEffect(selected ? 1 : 0.3)
                        .opacity(selected ? 1 : 0)
                }
                .frame(width: 28, height: 28)
            }
            .padding(14)
            .softCard(raised: selected)
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.accent, lineWidth: selected ? 2 : 0))
            .scaleEffect(selected ? 1.015 : 1)
        }
        .buttonStyle(PremiumCardPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct OnboardingFeatureRow: View {
    let icon: String
    let title: String
    let text: String
    var palette: IconPalette = .green

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile(icon, palette: palette, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                Text(text.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Страница «Обмер»: комната «в камере» и линии лидара, которые сами её размечают

private struct OnboardingScanVisual: View {
    let reduceMotion: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                OnboardingScanCanvas(reduceMotion: reduceMotion)
                // Подписи разметки: дверь и длина стены.
                Text(String(format: "Дверь · %@".tr, Units.length(0.9, digits: 2)))
                    .font(.caption.weight(.heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Theme.accentGradient, in: Capsule())
                    .position(x: w * 0.42, y: h * 0.355)
                Text(Units.length(4.8, digits: 2))
                    .font(.caption.weight(.heavy)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .glassSurface(in: Capsule(), tone: .dark)
                    .position(x: w * 0.66, y: h * 0.19)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Обмер комнаты: стены, дверь и размеры"))
    }
}

private struct OnboardingScanCanvas: View {
    let reduceMotion: Bool
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 3.4 : context.date.timeIntervalSince(start)
            Canvas { ctx, size in Self.draw(&ctx, size: size, t: t) }
        }
        .onAppear { start = Date() }
    }

    private static func ease(_ v: Double) -> Double { let x = min(max(v, 0), 1); return x * x * (3 - 2 * x) }
    private static func c(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }

    private static func poly(_ pts: [CGPoint]) -> Path {
        var p = Path()
        guard let first = pts.first else { return p }
        p.move(to: first)
        for q in pts.dropFirst() { p.addLine(to: q) }
        p.closeSubpath()
        return p
    }

    private static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let w = size.width, h = size.height
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * w, y: y * h) }
        // Задняя стена и углы комнаты (перспектива с точкой схода чуть левее центра).
        let btl = pt(0.24, 0.24), btr = pt(0.92, 0.22), bbr = pt(0.92, 0.66), bbl = pt(0.24, 0.69)
        let ceiling = poly([pt(0, 0), pt(1, 0), pt(1, 0.2), btr, btl])
        let back = poly([btl, btr, bbr, bbl])
        let left = poly([pt(0, 0), btl, bbl, pt(0, 1)])
        let right = poly([pt(1, 0.2), pt(1, 0.7), bbr, btr])
        let floor = poly([bbl, bbr, pt(1, 0.7), pt(1, 1), pt(0, 1)])
        ctx.fill(ceiling, with: .linearGradient(Gradient(colors: [c(0.93, 0.90, 0.86), c(0.97, 0.95, 0.92)]), startPoint: pt(0.5, 0), endPoint: pt(0.5, 0.24)))
        ctx.fill(back, with: .linearGradient(Gradient(colors: [c(0.95, 0.91, 0.85), c(0.88, 0.82, 0.73)]), startPoint: btl, endPoint: bbl))
        ctx.fill(left, with: .linearGradient(Gradient(colors: [c(0.80, 0.72, 0.62), c(0.88, 0.81, 0.71)]), startPoint: pt(0, 0.5), endPoint: pt(0.24, 0.5)))
        ctx.fill(right, with: .color(c(0.90, 0.85, 0.77)))
        ctx.fill(floor, with: .linearGradient(Gradient(colors: [c(0.77, 0.60, 0.42), c(0.56, 0.40, 0.26)]), startPoint: pt(0.5, 0.68), endPoint: pt(0.5, 1)))
        // Доски пола сходятся к задней стене.
        var planks = Path()
        for i in 0...10 {
            let u = Double(i) / 10
            planks.move(to: pt(-0.3 + u * 1.6, 1))
            planks.addLine(to: CGPoint(x: bbl.x + (bbr.x - bbl.x) * u, y: bbl.y + (bbr.y - bbl.y) * u))
        }
        ctx.stroke(planks, with: .color(.black.opacity(0.07)), lineWidth: 1)
        // Окно с соснами и тёплый свет на полу.
        let win = CGRect(x: w * 0.60, y: h * 0.30, width: w * 0.24, height: h * 0.27)
        ctx.fill(Path(roundedRect: win, cornerRadius: 3), with: .linearGradient(Gradient(colors: [c(0.78, 0.88, 0.93), c(0.55, 0.70, 0.55)]), startPoint: CGPoint(x: win.midX, y: win.minY), endPoint: CGPoint(x: win.midX, y: win.maxY)))
        for k in 0..<4 {
            let x = win.minX + win.width * (0.15 + Double(k) * 0.24)
            let top = win.minY + win.height * (0.25 + 0.1 * Double(k % 2))
            ctx.fill(poly([CGPoint(x: x, y: top), CGPoint(x: x + win.width * 0.11, y: win.maxY), CGPoint(x: x - win.width * 0.11, y: win.maxY)]), with: .color(c(0.20, 0.36, 0.25).opacity(0.85)))
        }
        ctx.stroke(Path(roundedRect: win, cornerRadius: 3), with: .color(.white), lineWidth: 3)
        var mullion = Path(); mullion.move(to: CGPoint(x: win.midX, y: win.minY)); mullion.addLine(to: CGPoint(x: win.midX, y: win.maxY))
        ctx.stroke(mullion, with: .color(.white), lineWidth: 2)
        ctx.fill(poly([pt(0.56, 0.74), pt(0.86, 0.73), pt(0.98, 0.9), pt(0.48, 0.92)]), with: .color(c(1, 0.93, 0.78).opacity(0.28)))
        // Проём двери в кухню.
        let door = CGRect(x: w * 0.35, y: h * 0.40, width: w * 0.13, height: h * 0.285)
        ctx.fill(Path(door), with: .linearGradient(Gradient(colors: [c(0.36, 0.44, 0.40), c(0.62, 0.55, 0.45)]), startPoint: CGPoint(x: door.midX, y: door.minY), endPoint: CGPoint(x: door.midX, y: door.maxY)))
        // Растение слева и диван справа.
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.04, y: h * 0.74, width: w * 0.14, height: h * 0.13), cornerRadius: 6), with: .color(c(0.93, 0.90, 0.85)))
        for (dx, dy, r) in [(0.11, 0.66, 0.085), (0.06, 0.70, 0.06), (0.16, 0.70, 0.065), (0.11, 0.60, 0.06)] {
            ctx.fill(Path(ellipseIn: CGRect(x: w * (dx - r), y: h * dy - w * r, width: w * r * 2, height: w * r * 2)), with: .color(c(0.27, 0.45, 0.25)))
        }
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.50, y: h * 0.72, width: w * 0.56, height: h * 0.12), cornerRadius: 14), with: .color(c(0.70, 0.40, 0.30)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.46, y: h * 0.80, width: w * 0.62, height: h * 0.2), cornerRadius: 16), with: .color(c(0.80, 0.48, 0.37)))
        // Светильники.
        for x in [0.45, 0.72] {
            let p = pt(x, 0.11)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 30, y: p.y - 14, width: 60, height: 28)), with: .radialGradient(Gradient(colors: [.white.opacity(0.9), .clear]), center: p, startRadius: 0, endRadius: 30))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 3, width: 16, height: 6)), with: .color(.white))
        }

        // Разметка лидара: цикл 7 с — стены чертятся, проявляются сетка и дверь, луч проходит по комнате.
        let local = t.truncatingRemainder(dividingBy: 7) / 7
        let drawn = ease(local / 0.4)
        let fade = 1 - ease((local - 0.92) / 0.08)
        var edges = Path()
        edges.move(to: pt(0, 0.04)); edges.addLine(to: btl); edges.addLine(to: btr); edges.addLine(to: pt(1, 0.19))
        edges.move(to: pt(0, 0.97)); edges.addLine(to: bbl); edges.addLine(to: bbr); edges.addLine(to: pt(1, 0.71))
        edges.move(to: btl); edges.addLine(to: bbl)
        edges.move(to: btr); edges.addLine(to: bbr)
        let trimmed = edges.trimmedPath(from: 0, to: drawn)
        ctx.stroke(trimmed, with: .color(.white.opacity(0.35 * fade)), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
        ctx.stroke(trimmed, with: .color(.white.opacity(0.95 * fade)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        if drawn > 0.95 {
            for p in [btl, btr, bbr, bbl] {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.white.opacity(fade)))
            }
        }
        // Сетка на задней стене.
        let grid = ease((local - 0.3) / 0.2) * fade
        if grid > 0 {
            var lines = Path()
            for i in 1..<8 {
                let x = btl.x + (btr.x - btl.x) * Double(i) / 8
                lines.move(to: CGPoint(x: x, y: btl.y + (btr.y - btl.y) * Double(i) / 8))
                lines.addLine(to: CGPoint(x: x, y: bbl.y + (bbr.y - bbl.y) * Double(i) / 8))
            }
            for j in 1..<5 {
                let v = Double(j) / 5
                lines.move(to: CGPoint(x: btl.x, y: btl.y + (bbl.y - btl.y) * v))
                lines.addLine(to: CGPoint(x: btr.x, y: btr.y + (bbr.y - btr.y) * v))
            }
            ctx.stroke(lines, with: .color(.white.opacity(0.45 * grid)), lineWidth: 1)
        }
        // Дверь: мятная рамка со свечением.
        let found = ease((local - 0.45) / 0.15) * fade
        if found > 0 {
            let frame = Path(door.insetBy(dx: -2, dy: -2))
            ctx.stroke(frame, with: .color(Theme.mint.opacity(0.35 * found)), lineWidth: 9)
            ctx.stroke(frame, with: .color(Theme.mint.opacity(found)), lineWidth: 3)
        }
        // Луч сканирования.
        if local < 0.6 {
            let x = w * (local / 0.6 * 1.4 - 0.2)
            let band = CGRect(x: x - w * 0.12, y: 0, width: w * 0.24, height: h)
            ctx.fill(Path(band), with: .linearGradient(Gradient(colors: [.clear, Theme.mint.opacity(0.22), .white.opacity(0.35), Theme.mint.opacity(0.22), .clear]),
                                                     startPoint: CGPoint(x: band.minX, y: 0), endPoint: CGPoint(x: band.maxX, y: 0)))
        }
    }
}

// MARK: - Страница «Дизайн»: дом в 2D и 3D, кресло из каталога и свет по времени суток

private struct OnboardingDesignVisual: View {
    let reduceMotion: Bool
    /// Ползунок света тянут — родитель на это время отключает перелистывание свайпом.
    let onSliderEditing: (Bool) -> Void
    @State private var mode = 1
    @State private var light = 0.75
    @State private var added = false

    /// 8:00 … 22:00.
    private var hour: Double { 8 + light * 14 }
    private var timeText: String {
        let minutes = Int((hour * 60 / 10).rounded()) * 10
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }
    private var warmth: Double { max(0, 1 - abs(hour - 19) / 3) }
    private var night: Double { max(0, min(1, (hour - 19.5) / 2.5)) }

    var body: some View {
        OnboardingPhotoCard {
            ZStack {
                PinesHeroVisual(paused: reduceMotion, focus: UnitPoint(x: 0.42, y: 0.55), sunGlint: night < 0.3)
                Color(red: 1, green: 0.62, blue: 0.3).opacity(0.32 * warmth).blendMode(.multiply)
                Color(red: 0.06, green: 0.10, blue: 0.26).opacity(0.55 * night).blendMode(.multiply)
                if mode == 0 {
                    OnboardingPlanSketch().transition(.opacity.combined(with: .scale(scale: 1.04)))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: light)
        }
        .overlay(alignment: .topTrailing) {
            PillSegmented(selection: $mode, segments: [PillSegment("2D", value: 0, icon: "square.grid.2x2"),
                                                       PillSegment("3D", value: 1, icon: "cube")])
                .fixedSize()
                .padding(.top, 18).offset(x: 10)
        }
        .overlay(alignment: .leading) { chairCard.offset(x: -12, y: -30) }
        .overlay(alignment: .bottomTrailing) { lightCard.padding(.bottom, 22).offset(x: 10) }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: mode)
    }

    private var chairCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                GradientIconTile("chair.lounge.fill", palette: .amber, size: 74)
                Button {
                    Haptics.tap()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { added.toggle() }
                } label: {
                    Image(systemName: added ? "checkmark" : "plus")
                        .font(.subheadline.weight(.heavy)).foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 30, height: 30)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .tapArea(6)
                }
                .buttonStyle(.pressScale)
                .offset(x: 8, y: 8)
                .accessibilityLabel(added ? "Убрать из сметы" : "Добавить в смету")
            }
            .padding(.bottom, 4)
            Text("Кресло «Луна»").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
            Text(added ? String(format: "%@ · в смете".tr, CalculationEngine.money(21400)) : CalculationEngine.money(21400))
                .font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(added ? Theme.accent : Theme.muted)
                .contentTransition(.numericText())
        }
        .padding(12)
        .glassCard(radius: 22)
    }

    private var lightCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: night > 0.5 ? "moon.stars.fill" : "sun.max.fill")
                    .foregroundStyle(night > 0.5 ? Theme.sky : Color.orange)
                    .contentTransition(.symbolEffect(.replace))
                Text("Свет").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(timeText).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.accent)
                    .contentTransition(.numericText())
            }
            Slider(value: $light, in: 0...1, onEditingChanged: { onSliderEditing($0) })
                .tint(Theme.accent)
                .accessibilityLabel("Время суток")
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: 196)
        .glassCard(radius: 20)
        .animation(.snappy, value: timeText)
    }
}

/// План дома «на бумаге» для режима 2D.
private struct OnboardingPlanSketch: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.975, green: 0.978, blue: 0.985)))
            var grid = Path()
            stride(from: 0.0, through: w, by: 18).forEach { x in grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: h)) }
            stride(from: 0.0, through: h, by: 18).forEach { y in grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: w, y: y)) }
            ctx.stroke(grid, with: .color(Theme.ink.opacity(0.05)), lineWidth: 0.6)
            let plan = CGRect(x: w * 0.14, y: h * 0.2, width: w * 0.72, height: h * 0.62)
            func r(_ x: Double, _ y: Double, _ rw: Double, _ rh: Double) -> CGRect {
                CGRect(x: plan.minX + plan.width * x, y: plan.minY + plan.height * y, width: plan.width * rw, height: plan.height * rh)
            }
            let rooms: [(CGRect, Color)] = [
                (r(0, 0, 0.58, 0.6), Color(red: 0.89, green: 0.96, blue: 0.93)),
                (r(0.58, 0, 0.42, 0.45), Color(red: 1, green: 0.95, blue: 0.88)),
                (r(0.58, 0.45, 0.42, 0.55), Color(red: 0.93, green: 0.92, blue: 1)),
                (r(0, 0.6, 0.58, 0.4), Color(red: 0.91, green: 0.95, blue: 1)),
            ]
            for (rect, color) in rooms { ctx.fill(Path(rect), with: .color(color)) }
            var walls = Path(plan)
            walls.move(to: CGPoint(x: r(0.58, 0, 0, 0).minX, y: plan.minY)); walls.addLine(to: CGPoint(x: r(0.58, 0, 0, 0).minX, y: plan.maxY))
            walls.move(to: CGPoint(x: plan.minX, y: r(0, 0.6, 0, 0).minY)); walls.addLine(to: CGPoint(x: r(0.58, 0, 0, 0).minX, y: r(0, 0.6, 0, 0).minY))
            walls.move(to: CGPoint(x: r(0.58, 0, 0, 0).minX, y: r(0, 0.45, 0, 0).minY)); walls.addLine(to: CGPoint(x: plan.maxX, y: r(0, 0.45, 0, 0).minY))
            ctx.stroke(walls, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 5, lineCap: .square))
            // Мебель.
            let items: [(CGRect, Color)] = [
                (r(0.06, 0.08, 0.3, 0.12), Color(red: 0.80, green: 0.48, blue: 0.37)),
                (r(0.2, 0.3, 0.2, 0.14), Color(red: 0.36, green: 0.55, blue: 0.50)),
                (r(0.66, 0.08, 0.26, 0.22), Color(red: 0.85, green: 0.78, blue: 0.66)),
                (r(0.68, 0.56, 0.24, 0.3), Color(red: 0.72, green: 0.68, blue: 0.86)),
                (r(0.06, 0.7, 0.4, 0.08), Color(red: 0.62, green: 0.70, blue: 0.82)),
            ]
            for (rect, color) in items { ctx.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(color)) }
            // Размер по верхней стене.
            var dim = Path()
            dim.move(to: CGPoint(x: plan.minX, y: plan.minY - 16)); dim.addLine(to: CGPoint(x: plan.maxX, y: plan.minY - 16))
            ctx.stroke(dim, with: .color(Theme.accent), lineWidth: 1.2)
            ctx.draw(Text(Units.length(12.4, digits: 1)).font(.caption2.weight(.bold)).foregroundColor(Theme.accent),
                     at: CGPoint(x: plan.midX, y: plan.minY - 28))
        }
        .accessibilityHidden(true)
    }
}

/// Финал: изумрудный круг наполняется, рисуется белая галочка, вокруг — салют из цветных искр.
struct OnboardingSuccessBurst: View {
    let reduceMotion: Bool
    @State private var start = Date()
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { context in
            let t = reduceMotion ? 3 : context.date.timeIntervalSince(start)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = min(size.width, size.height) * 0.3
                let ring = min(1, max(0, t / 0.7))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 1.7, y: c.y - r * 1.7, width: r * 3.4, height: r * 3.4)), with: .radialGradient(
                    Gradient(colors: [Theme.mint.opacity(0.28), .clear]), center: c, startRadius: 0, endRadius: r * 1.7))
                let fill = r * (0.6 + 0.4 * ring)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - fill, y: c.y - fill, width: fill * 2, height: fill * 2)),
                         with: .linearGradient(Gradient(colors: [Theme.orangeSoft, Theme.accent, Theme.accentDeep]),
                                               startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r)))
                var arc = Path()
                arc.addArc(center: c, radius: r * 1.18, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * ring), clockwise: false)
                ctx.stroke(arc, with: .color(Theme.accent.opacity(0.35)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                let check = min(1, max(0, (t - 0.55) / 0.35))
                if check > 0 {
                    let a = CGPoint(x: c.x - r * 0.42, y: c.y + r * 0.02), b = CGPoint(x: c.x - r * 0.1, y: c.y + r * 0.32), e = CGPoint(x: c.x + r * 0.45, y: c.y - r * 0.3)
                    var path = Path(); path.move(to: a); path.addLine(to: b); path.addLine(to: e)
                    ctx.stroke(path.trimmedPath(from: 0, to: check), with: .color(.white), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                }
                // Салют: искры летят из круга и гаснут.
                let burst = t - 0.8
                if burst > 0 && burst < 2.2 {
                    let colors: [Color] = [Theme.accent, Theme.mint, IconPalette.amber.deep, IconPalette.blue.deep, IconPalette.pink.deep]
                    for i in 0..<28 {
                        let seed = Double(i) * 2.399
                        let dir = seed.truncatingRemainder(dividingBy: 2 * .pi)
                        let speed = r * (1.4 + (sin(seed * 3.7) * 0.5 + 0.5) * 1.2)
                        let d = speed * (1 - exp(-burst * 2.4))
                        let x = c.x + cos(dir) * (r + d), y = c.y + sin(dir) * (r + d) + 18 * burst * burst
                        let alpha = max(0, 1 - burst / 2.2)
                        let size = 3 + (sin(seed * 5.3) * 0.5 + 0.5) * 3.5
                        ctx.fill(Path(ellipseIn: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)),
                                 with: .color(colors[i % colors.count].opacity(alpha)))
                    }
                }
            }
        }
        .onAppear { start = Date(); Haptics.success() }
        .accessibilityHidden(true)
    }
}
