import SwiftUI
import UserNotifications

// MARK: - Онбординг: план чертится и поднимается в 3D, цель человека, его возможности, город, «всё готово» с салютом.

enum OnboardingGoal: String, CaseIterable, Identifiable {
    case apartment, house, contractor, designer
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .apartment: "sofa.fill"
        case .house: "house.lodge.fill"
        case .contractor: "hammer.fill"
        case .designer: "paintpalette.fill"
        }
    }
    var title: String {
        switch self {
        case .apartment: "Ремонт квартиры"
        case .house: "Строю или ремонтирую дом"
        case .contractor: "Я прораб или подрядчик"
        case .designer: "Я дизайнер интерьера"
        }
    }
    var subtitle: String {
        switch self {
        case .apartment: "Увидеть ремонт заранее и не переплатить"
        case .house: "Обмер дома, кровля, фасад, участок"
        case .contractor: "Сметы, КП, тендеры и приёмка"
        case .designer: "Сканы, визуализации и 3D‑прогулка"
        }
    }
    var scene: FeatureSceneKind {
        switch self {
        case .apartment, .designer: .design
        case .house: .house
        case .contractor: .documents
        }
    }
    var features: [(icon: String, title: String, text: String)] {
        switch self {
        case .apartment: [
            ("camera.metering.matrix", "Точный план за минуту", "Обойдите комнату с iPhone — стены, окна, двери и площади."),
            ("figure.walk", "Ремонт виден заранее", "Дизайн по фото и кино‑прогулка по будущей квартире — фотореалистичное видео 4K."),
            ("checkmark.shield.fill", "Без переплат", "Смета по ценам вашего города, проверка сметы подрядчика и бюджет."),
        ]
        case .house: [
            ("house.lodge.fill", "3D‑обмер дома", "Стены, крыша, окна, площади кровли и фасада — за один обход."),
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
            ("video.fill", "3D‑прогулка для клиента", "Мини‑карта, «как сейчас / с дизайном» и видео тура в 4K."),
        ]
        }
    }
    var action: String {
        switch self {
        case .apartment: "Отсканировать комнату"
        case .house: "Обмерить дом"
        case .contractor: "Посчитать смету"
        case .designer: "Отсканировать помещение"
        }
    }
    var placeholder: String {
        switch self {
        case .apartment: "Например, квартира на Ленина"
        case .house: "Например, дом за городом"
        case .contractor: "Например, коттедж заказчика"
        case .designer: "Например, студия клиента"
        }
    }
    var presets: [String] {
        switch self {
        case .apartment: ["Квартира", "Студия", "Ремонт"]
        case .house: ["Дом", "Дача", "Баня"]
        case .contractor: ["Коттедж", "Квартира", "Офис"]
        case .designer: ["Квартира", "Студия", "Офис"]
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
    @State private var liveShown = false
    @FocusState private var focused: Bool
    private let steps = 5

    init(initialStep: Int = 0, initialLive: Bool = false, onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        _step = State(initialValue: initialStep)
        _liveShown = State(initialValue: initialLive)
        _goal = State(initialValue: initialStep > 1 ? .apartment : nil)
    }

    var body: some View {
        ZStack {
            Lux.backdrop.ignoresSafeArea()
            OnboardingDust().ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 0) {
                if step > 0 { topBar.transition(.opacity) }
                ZStack {
                    content
                        .id(step)
                        .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                                removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
                    guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    if v.translation.width < -70 { next() } else if v.translation.width > 70 { back() }
                })
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .sheet(isPresented: $pickCity) { RegionPickerView() }
    }

    // MARK: Навигация

    private var canAdvance: Bool { step != 1 || goal != nil }

    private func next() {
        guard canAdvance else { return }
        focused = false
        guard step < steps - 1 else { finish(start: true); return }
        Haptics.tap()
        forward = true
        withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { step += 1 }
    }

    private func back() {
        guard step > 0 else { return }
        focused = false
        forward = false
        withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { step -= 1 }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button { back() } label: {
                Image(systemName: "chevron.left").font(.headline).foregroundStyle(.white.opacity(0.85)).frame(width: 40, height: 40)
                    .background(.white.opacity(0.08), in: Circle()).tapArea(2)
            }
            .accessibilityLabel("Назад")
            HStack(spacing: 6) {
                ForEach(1..<steps, id: \.self) { i in
                    Capsule().fill(i <= step ? AnyShapeStyle(Lux.goldGradient) : AnyShapeStyle(Color.white.opacity(0.14)))
                        .frame(height: 5)
                }
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: step)
            Button("Пропустить") { finish(start: false) }
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 6)
    }

    @ViewBuilder private var content: some View {
        switch step {
        case 0: welcome
        case 1: goalStep
        case 2: powersStep
        case 3: placeStep
        default: doneStep
        }
    }

    // MARK: 1. Заставка

    private var welcome: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                // Чертёж квартиры рисуется золотом и превращается в живой 3D‑интерьер с дизайном.
                ZStack {
                    DemoApartmentVisual(showMap: true, restart: liveShown)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Lux.goldGradient, lineWidth: 1.2))
                        .shadow(color: Lux.goldMid.opacity(0.3), radius: 24, y: 10)
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .opacity(liveShown ? 1 : 0)
                        .scaleEffect(liveShown ? 1 : 0.94)
                    OnboardingBlueprintHero(reduceMotion: reduceMotion)
                        .opacity(liveShown ? 0 : 1)
                        .scaleEffect(liveShown ? 1.06 : 1)
                }
                .frame(height: min(400, geo.size.height * 0.5))
                .padding(.top, 10)
                .task {
                    try? await Task.sleep(for: .seconds(reduceMotion ? 0.3 : 4.6))
                    withAnimation(.easeInOut(duration: 1.3)) { liveShown = true }
                }
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        AppMark(size: 30)
                        Text(Brand.name).font(.system(.headline, design: .serif, weight: .bold)).foregroundStyle(Theme.goldLight)
                    }
                    Text("Ремонт и стройка,\nкоторые видно заранее")
                        .font(.system(size: 36, weight: .bold, design: .serif)).tracking(-0.8)
                        .foregroundStyle(LinearGradient(colors: [.white, Lux.goldBright], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .fixedSize(horizontal: false, vertical: true)
                        .overlay(OnboardingShine(reduceMotion: reduceMotion).mask {
                            Text("Ремонт и стройка,\nкоторые видно заранее").font(.system(size: 36, weight: .bold, design: .serif)).tracking(-0.8)
                        })
                    Text("Сканируйте, проектируйте, считайте и гуляйте по будущему ремонту — прямо на iPhone.")
                        .font(.body).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 26)
                Spacer(minLength: 10)
                OnboardingGoldButton(title: "Начать", icon: "arrow.right") { next() }
                    .padding(.horizontal, 24)
                Button("Я уже пользуюсь — пропустить") { finish(start: false) }
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.55)).padding(.top, 12).padding(.bottom, 14)
            }
        }
    }

    // MARK: 2. Цель

    private var goalStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header("ВАША ЦЕЛЬ", "Что вы делаете?", "Подстроим приложение под вас — всё остальное тоже будет под рукой.")
                ForEach(Array(OnboardingGoal.allCases.enumerated()), id: \.element) { index, item in
                    OnboardingGoalCard(goal: item, selected: goal == item, delay: Double(index) * 0.06) {
                        Haptics.tap()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { goal = item }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { next() }
                    }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 30)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
    }

    // MARK: 3. Возможности

    private var powersStep: some View {
        let g = goal ?? .apartment
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                powersVisual(g)
                    .frame(height: 230).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
                    .shadow(color: .black.opacity(0.4), radius: 24, y: 12)
                    .padding(.top, 6)
                header(g.title.tr.uppercased(), "Вот что вы получите", nil)
                ForEach(Array(g.features.enumerated()), id: \.offset) { index, f in
                    OnboardingFeatureRow(icon: f.icon, title: f.title, text: f.text, delay: 0.15 + Double(index) * 0.12)
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            OnboardingGoldButton(title: "Дальше", icon: "arrow.right") { next() }.padding(.horizontal, 24).padding(.bottom, 12)
        }
    }

    // MARK: 4. Город и объект

    private var placeStep: some View {
        let g = goal ?? .apartment
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header("ВАШ ОБЪЕКТ", "Где объект?", "Цены в сметах — по вашему городу, название — в PDF, чертежах и КП.")
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: "mappin.and.ellipse").font(.title3).foregroundStyle(Theme.goldLight)
                            .frame(width: 46, height: 46).background(.white.opacity(0.08), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Город для цен").font(.caption).foregroundStyle(.white.opacity(0.6))
                            Text(store.projectCity).font(.title3.weight(.bold)).foregroundStyle(.white)
                        }
                        Spacer()
                        if store.regionDetecting { ProgressView().tint(Theme.goldLight) }
                    }
                    HStack(spacing: 10) {
                        Button { Haptics.tap(); Task { _ = await store.detectRegion() } } label: {
                            Label("Определить", systemImage: "location.fill").onboardingChip()
                        }
                        .disabled(store.regionDetecting)
                        Button { pickCity = true } label: { Label("Выбрать город", systemImage: "list.bullet").onboardingChip() }
                    }
                }
                .padding(16).onboardingGlass()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Название объекта").font(.caption).foregroundStyle(.white.opacity(0.6))
                    TextField("", text: $objectName, prompt: Text(g.placeholder.tr).foregroundColor(.white.opacity(0.4)))
                        .focused($focused).submitLabel(.done).onSubmit { focused = false }
                        .font(.body.weight(.semibold)).foregroundStyle(.white).tint(Theme.goldLight)
                        .padding(15).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(focused ? Theme.goldLight.opacity(0.7) : .white.opacity(0.12), lineWidth: 1))
                    HStack(spacing: 8) {
                        ForEach(g.presets, id: \.self) { preset in
                            Button { objectName = preset.tr; Haptics.tap() } label: {
                                Text(preset.tr).font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8).tapArea(6, .vertical)
                                    .foregroundStyle(objectName == preset.tr ? Theme.ink : .white)
                                    .background(objectName == preset.tr ? AnyShapeStyle(Lux.goldGradient) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
                            }
                        }
                    }
                    Text("Можно пропустить — объект создадите позже. Данные хранятся на вашем iPhone.").font(.caption2).foregroundStyle(.white.opacity(0.5))
                }
                .padding(16).onboardingGlass()
            }
            .padding(.horizontal, 22).padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            OnboardingGoldButton(title: "Дальше", icon: "arrow.right") { next() }.padding(.horizontal, 24).padding(.bottom, 12)
        }
    }

    // MARK: 5. Всё готово

    private var doneStep: some View {
        let g = goal ?? .apartment
        return ScrollView {
            VStack(spacing: 16) {
                OnboardingSuccessBurst(reduceMotion: reduceMotion).frame(width: 190, height: 190).padding(.top, 14)
                Text("Всё готово!").font(.system(size: 34, weight: .bold, design: .serif)).foregroundStyle(.white)
                Text("Первый результат — уже через минуту.").font(.body).foregroundStyle(.white.opacity(0.7))
                VStack(alignment: .leading, spacing: 12) {
                    trust("gift.fill", "Калькуляторы, сканы, AR‑рулетка и 3D‑прогулка — бесплатно")
                    trust("arrow.uturn.backward.circle.fill", "Если ИИ не справился — кредиты вернутся сами")
                    trust("lock.fill", "Ваши сметы, сканы и фото видны только вам")
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).onboardingGlass()
                Button { askNotifications() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: notifications == true ? "bell.badge.fill" : "bell.fill").font(.title3).foregroundStyle(Theme.goldLight)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(notifications == true ? "Уведомления включены" : "Сообщать, когда готово").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                            Text("Смета считается 5–15 минут, обмер дома — 1–3. Можно закрыть приложение.").font(.caption).foregroundStyle(.white.opacity(0.6))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: notifications == true ? "checkmark.circle.fill" : "chevron.right").foregroundStyle(notifications == true ? Theme.goldLight : .white.opacity(0.5))
                    }
                    .padding(16).onboardingGlass()
                }
                .buttonStyle(PremiumCardPressStyle())
                .disabled(notifications == true)
            }
            .padding(.horizontal, 22).padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                OnboardingGoldButton(title: g.action, icon: "sparkles") { finish(start: true) }
                Button("Сначала осмотреться") { finish(start: false) }
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
            }
            .padding(.horizontal, 24).padding(.bottom, 12)
        }
    }

    /// Живой 3D там, где он есть: квартира с дизайном или дом с отделкой.
    @ViewBuilder private func powersVisual(_ g: OnboardingGoal) -> some View {
        switch g {
        case .apartment, .designer: DemoApartmentVisual(showMap: true)
        case .house: DemoHouseVisual()
        case .contractor: FeatureScene(kind: g.scene, fps: 30)
        }
    }

    private func trust(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Theme.goldLight).frame(width: 24)
            Text(text.tr).font(.subheadline).foregroundStyle(.white.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func header(_ eyebrow: String, _ title: String, _ text: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(eyebrow.tr).font(.caption.weight(.heavy)).tracking(1.6).foregroundStyle(Theme.goldLight)
            Text(title.tr).font(.system(size: 32, weight: .bold, design: .serif)).tracking(-0.6).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            if let text { Text(text.tr).font(.subheadline).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.top, 10).padding(.bottom, 4)
    }

    private func askNotifications() {
        Haptics.tap()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { notifications = granted } }
        }
    }

    /// `start` — сразу открыть первое дело по цели (скан, обмер дома, смету).
    private func finish(start: Bool) {
        focused = false
        let name = objectName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { store.passport.name = name }
        if let goal { UserDefaults.standard.set(goal.rawValue, forKey: OnboardingGoal.key) }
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
            }
        }
    }
}

// MARK: - Детали

private extension View {
    func onboardingGlass() -> some View {
        background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(LinearGradient(colors: [Theme.goldLight.opacity(0.4), .white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
    }
    func onboardingChip() -> some View {
        font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.white.opacity(0.1), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 1))
    }
}

struct OnboardingGoldButton: View {
    let title: String
    let icon: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button { action() } label: {
            HStack(spacing: 10) {
                Text(title.tr).font(.headline)
                Image(systemName: icon).font(.headline)
            }
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity).padding(.vertical, 18)
            .background(Lux.goldGradient, in: Capsule())
            .overlay(OnboardingShine(reduceMotion: reduceMotion).clipShape(Capsule()).allowsHitTesting(false))
            .shadow(color: Lux.goldMid.opacity(0.45), radius: 18, y: 8)
        }
        .buttonStyle(PremiumPressStyle())
    }
}

/// Световая полоса, пробегающая по золоту.
struct OnboardingShine: View {
    let reduceMotion: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let phase = (t.truncatingRemainder(dividingBy: 3.2)) / 3.2
            GeometryReader { geo in
                LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: geo.size.width * 0.35)
                    .rotationEffect(.degrees(18))
                    .offset(x: -geo.size.width * 0.5 + geo.size.width * 1.9 * phase)
                    .opacity(phase < 0.55 ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Золотая пыль на тёмном фоне.
struct OnboardingDust: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                for i in 0..<26 {
                    let seed = Double(i) * 12.9898
                    let x = (sin(seed) * 0.5 + 0.5) * size.width
                    let speed = 8 + (cos(seed * 1.7) * 0.5 + 0.5) * 14
                    let y = size.height - ((t * speed + Double(i) * 61).truncatingRemainder(dividingBy: size.height + 20))
                    let r = 0.7 + (sin(seed * 3.1) * 0.5 + 0.5) * 1.5
                    let alpha = 0.15 + 0.3 * (sin(t * 1.1 + seed) * 0.5 + 0.5)
                    ctx.fill(Path(ellipseIn: CGRect(x: x + 6 * sin(t * 0.5 + seed), y: y, width: r * 2, height: r * 2)), with: .color(Lux.goldBright.opacity(alpha)))
                }
            }
        }
    }
}

struct OnboardingGoalCard: View {
    let goal: OnboardingGoal
    let selected: Bool
    let delay: Double
    let action: () -> Void
    @State private var shown = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: goal.icon).font(.title2.weight(.semibold))
                    .foregroundStyle(selected ? Theme.ink : Theme.goldLight)
                    .frame(width: 56, height: 56)
                    .background(selected ? AnyShapeStyle(Lux.goldGradient) : AnyShapeStyle(Color.white.opacity(0.08)), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(goal.title.tr).font(.system(.headline, design: .serif, weight: .bold)).foregroundStyle(.white)
                    Text(goal.subtitle.tr).font(.caption).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(selected ? Theme.goldLight : .white.opacity(0.25))
            }
            .padding(16)
            .background(.white.opacity(selected ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(selected ? AnyShapeStyle(Lux.goldGradient) : AnyShapeStyle(Color.white.opacity(0.1)), lineWidth: selected ? 1.6 : 1))
            .shadow(color: selected ? Lux.goldMid.opacity(0.35) : .clear, radius: 16, y: 6)
            .scaleEffect(selected ? 1.02 : 1)
        }
        .buttonStyle(PremiumCardPressStyle())
        .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 18)
        .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.85).delay(delay)) { shown = true } }
    }
}

struct OnboardingFeatureRow: View {
    let icon: String
    let title: String
    let text: String
    let delay: Double
    @State private var shown = false
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                .frame(width: 48, height: 48).background(Lux.goldGradient, in: Circle())
                .shadow(color: Lux.goldMid.opacity(0.4), radius: 10, y: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(title.tr).font(.system(.headline, design: .serif, weight: .bold)).foregroundStyle(.white)
                Text(text.tr).font(.subheadline).foregroundStyle(.white.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16).onboardingGlass()
        .opacity(shown ? 1 : 0).offset(x: shown ? 0 : 40)
        .onAppear { withAnimation(.spring(response: 0.65, dampingFraction: 0.82).delay(delay)) { shown = true } }
    }
}

// MARK: - Вау‑заставка: план чертится золотом и поднимается в 3D, по комнатам идёт точка с конусом взгляда

struct OnboardingBlueprintHero: View {
    let reduceMotion: Bool
    @State private var start = Date()

    /// Чертёж той же демо‑квартиры, что потом оживает в 3D: стены, окна, мебель, маршрут взгляда — метры плана.
    private struct Geo {
        var walls: [(Double, Double, Double, Double)] = []
        var windows: [(Double, Double, Double, Double)] = []
        var furniture: [(Double, Double, Double, Double, Double)] = []
        var floors: [[PlanPoint]] = []
        var route: [(Double, Double)] = []
        var width = 1.0, depth = 1.0, area = 0.0
    }
    private static let geo: Geo = {
        var g = Geo()
        let layout = DemoContent.apartment().layout
        g.width = max(1, layout.bounds.maxX - layout.bounds.minX)
        g.depth = max(1, layout.bounds.maxY - layout.bounds.minY)
        for room in layout.rooms {
            g.area += room.area
            g.floors.append(room.plan.outline)
            for (a, z) in WalkMap.solidParts(of: room.plan) { g.walls.append((a.x, a.y, z.x, z.y)) }
            for w in room.plan.windows { g.windows.append((w.start.x, w.start.y, w.end.x, w.end.y)) }
            for f in room.plan.proposals.last?.furniture ?? [] {
                let h: Double
                switch f.kind {
                case "sofa": h = 0.8
                case "bed": h = 0.55
                case "table", "desk": h = 0.75
                case "chair": h = 0.9
                case "storage": h = 1.9
                case "kitchen": h = 0.9
                case "tv": h = 0.7
                case "plant": h = 1.1
                default: continue
                }
                let turned = Int((f.rotation / 90).rounded()) % 2 != 0
                let w = turned ? f.depth : f.width, d = turned ? f.width : f.depth
                g.furniture.append((f.x - w / 2, f.y - d / 2, w, d, h))
            }
        }
        let map = WalkMap(layout: layout)
        var route: [(Double, Double)] = []
        for (k, step) in map.tourOrder().enumerated() {
            let shot = map.shot(room: step.room, door: step.door, corner: 0)
            if k > 0, let door = step.door { let m = (door.start + door.end) * 0.5; route.append((m.x, m.y)) }
            route.append((shot.from.x, shot.from.y))
            route.append((shot.to.x, shot.to.y))
        }
        g.route = route.count > 1 ? route + route.reversed().dropFirst() : [(g.width / 2, g.depth / 2), (g.width / 2 + 0.5, g.depth / 2)]
        return g
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { context in
            let elapsed = reduceMotion ? 6 : context.date.timeIntervalSince(start)
            Canvas { ctx, size in Self.draw(&ctx, size: size, t: elapsed) }
        }
        .onAppear { start = Date() }
        .accessibilityHidden(true)
    }

    private static func ease(_ v: Double) -> Double { let x = min(max(v, 0), 1); return x * x * (3 - 2 * x) }
    private static func back(_ v: Double) -> Double { let x = min(max(v, 0), 1); let c = 1.7; return 1 + (c + 1) * pow(x - 1, 3) + c * pow(x - 1, 2) }

    private static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let g = geo
        let span = g.width + g.depth
        let s = min(size.width / (span * 0.866 + 1.6), size.height / (span * 0.5 + 4.4))
        let cx = size.width / 2, cy = size.height * 0.6
        let angle = 0.13 * sin(t * 0.25)
        let c = cos(angle), sn = sin(angle)
        let mx = g.width / 2, my = g.depth / 2
        func p(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
            let dx = x - mx, dy = y - my
            let xr = dx * c - dy * sn, yr = dx * sn + dy * c
            return CGPoint(x: cx + (xr - yr) * 0.866 * s, y: cy + (xr + yr) * 0.5 * s - z * s)
        }
        let drawn = ease(t / 1.8)
        let rise = ease((t - 1.6) / 1.5)
        let height = 2.6 * rise
        // Свечение под планом.
        ctx.fill(Path(ellipseIn: CGRect(x: cx - span * 0.45 * s, y: cy - span * 0.2 * s, width: span * 0.9 * s, height: span * 0.42 * s)),
                 with: .radialGradient(Gradient(colors: [Lux.goldMid.opacity(0.22), .clear]), center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: span * 0.45 * s))
        // Полы комнат.
        for floor in g.floors where floor.count >= 3 {
            var path = Path()
            path.move(to: p(floor[0].x, floor[0].y, 0))
            for q in floor.dropFirst() { path.addLine(to: p(q.x, q.y, 0)) }
            path.closeSubpath()
            ctx.fill(path, with: .color(.white.opacity(0.05 + 0.06 * rise)))
        }
        // Сетка 1 м.
        var grid = Path()
        for x in stride(from: 1.0, to: g.width, by: 1) { grid.move(to: p(x, 0, 0)); grid.addLine(to: p(x, g.depth, 0)) }
        for y in stride(from: 1.0, to: g.depth, by: 1) { grid.move(to: p(0, y, 0)); grid.addLine(to: p(g.width, y, 0)) }
        ctx.stroke(grid, with: .color(Lux.goldBright.opacity(0.05 * drawn)), lineWidth: 0.5)
        // Стены: дальние рисуем первыми.
        let order = g.walls.indices.sorted { depth(g.walls[$0], c, sn, mx, my) < depth(g.walls[$1], c, sn, mx, my) }
        let count = Double(max(1, g.walls.count))
        for (k, i) in order.enumerated() {
            let w = g.walls[i]
            let local = min(1, max(0, drawn * count * 0.6 - Double(k) * 0.35))
            guard local > 0 else { continue }
            let ex = w.0 + (w.2 - w.0) * local, ey = w.1 + (w.3 - w.1) * local
            if height > 0.01 {
                var face = Path()
                face.move(to: p(w.0, w.1, 0)); face.addLine(to: p(ex, ey, 0)); face.addLine(to: p(ex, ey, height)); face.addLine(to: p(w.0, w.1, height)); face.closeSubpath()
                ctx.fill(face, with: .linearGradient(Gradient(colors: [.white.opacity(0.16), Lux.goldMid.opacity(0.10)]), startPoint: p(w.0, w.1, height), endPoint: p(w.0, w.1, 0)))
                var top = Path(); top.move(to: p(w.0, w.1, height)); top.addLine(to: p(ex, ey, height))
                ctx.stroke(top, with: .color(Lux.goldBright.opacity(0.9)), lineWidth: 1.6)
            }
            var base = Path(); base.move(to: p(w.0, w.1, 0)); base.addLine(to: p(ex, ey, 0))
            ctx.stroke(base, with: .color(Lux.goldBright.opacity(0.95)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        // Окна.
        let glass = ease((t - 2.6) / 0.8)
        for wnd in g.windows where glass > 0 {
            var line = Path()
            line.move(to: p(wnd.0, wnd.1, 0.3 * rise)); line.addLine(to: p(wnd.2, wnd.3, 0.3 * rise))
            line.move(to: p(wnd.0, wnd.1, 2.4 * rise)); line.addLine(to: p(wnd.2, wnd.3, 2.4 * rise))
            ctx.stroke(line, with: .color(Color(red: 0.55, green: 0.85, blue: 1).opacity(0.85 * glass)), lineWidth: 1.4)
        }
        // Мебель появляется с пружинкой.
        for (k, f) in g.furniture.enumerated() {
            let pop = back((t - 3.0 - Double(k) * 0.12) / 0.55)
            guard pop > 0.01 else { continue }
            box(&ctx, p, x: f.0, y: f.1, w: f.2, d: f.3, h: f.4 * pop, k: k)
        }
        // Точка с конусом взгляда идёт по комнатам — как в 3D‑прогулке.
        let walk = t - 4.0
        if walk > 0, g.route.count > 1 {
            let segs = g.route.count - 1
            let total = Double(segs) * 2.2
            let u = (walk.truncatingRemainder(dividingBy: total)) / total * Double(segs)
            let i = min(segs - 1, Int(u)), f = ease(u - Double(i))
            let a = g.route[i], b = g.route[i + 1]
            let x = a.0 + (b.0 - a.0) * f, y = a.1 + (b.1 - a.1) * f
            let yaw = atan2(b.1 - a.1, b.0 - a.0)
            let alpha = ease(walk / 0.6)
            var cone = Path()
            cone.move(to: p(x, y, 0.02))
            for k in 0...12 {
                let ang = yaw - 0.5 + Double(k) / 12
                cone.addLine(to: p(x + cos(ang) * 1.8, y + sin(ang) * 1.8, 0.02))
            }
            cone.closeSubpath()
            ctx.fill(cone, with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.78, blue: 0.3).opacity(0.55 * alpha), .clear]), center: p(x, y, 0.02), startRadius: 0, endRadius: 1.6 * s))
            let dot = p(x, y, 0.02)
            ctx.fill(Path(ellipseIn: CGRect(x: dot.x - 9, y: dot.y - 9, width: 18, height: 18)), with: .color(Color(red: 1, green: 0.62, blue: 0.2).opacity(0.35 * alpha)))
            ctx.fill(Path(ellipseIn: CGRect(x: dot.x - 5, y: dot.y - 5, width: 10, height: 10)), with: .color(Color(red: 1, green: 0.66, blue: 0.22).opacity(alpha)))
            ctx.stroke(Path(ellipseIn: CGRect(x: dot.x - 5, y: dot.y - 5, width: 10, height: 10)), with: .color(.white.opacity(alpha)), lineWidth: 1.2)
        }
        // Размеры и площадь.
        let labels = ease((t - 3.4) / 0.7)
        if labels > 0 {
            ctx.opacity = labels
            ctx.draw(Text(Units.length(g.width, digits: 1)).font(.system(size: 12, weight: .bold, design: .rounded)).foregroundColor(Lux.goldBright), at: p(g.width / 2, -0.9, 0))
            ctx.draw(Text(Units.length(g.depth, digits: 1)).font(.system(size: 12, weight: .bold, design: .rounded)).foregroundColor(Lux.goldBright), at: p(g.width + 0.9, g.depth / 2, 0))
            let chip = p(mx, my, 3.8)
            let label = ctx.resolve(Text("3D · " + Units.area(g.area)).font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundColor(Theme.ink))
            let box = label.measure(in: CGSize(width: 300, height: 40))
            ctx.fill(Path(roundedRect: CGRect(x: chip.x - box.width / 2 - 10, y: chip.y - box.height / 2 - 5, width: box.width + 20, height: box.height + 10), cornerRadius: (box.height + 10) / 2),
                     with: .linearGradient(Gradient(colors: [Lux.goldBright, Lux.goldMid]), startPoint: CGPoint(x: chip.x - box.width / 2, y: chip.y), endPoint: CGPoint(x: chip.x + box.width / 2, y: chip.y)))
            ctx.draw(label, at: chip)
            ctx.opacity = 1
        }
    }

    private static func depth(_ w: (Double, Double, Double, Double), _ c: Double, _ sn: Double, _ mx: Double, _ my: Double) -> Double {
        let dx = (w.0 + w.2) / 2 - mx, dy = (w.1 + w.3) / 2 - my
        return (dx * c - dy * sn) + (dx * sn + dy * c)
    }

    private static func box(_ ctx: inout GraphicsContext, _ p: (Double, Double, Double) -> CGPoint, x: Double, y: Double, w: Double, d: Double, h: Double, k: Int) {
        let colors: [Color] = [Color(red: 0.78, green: 0.39, blue: 0.31), Lux.goldMid, Color(red: 0.9, green: 0.88, blue: 0.84), Color(red: 0.55, green: 0.42, blue: 0.3), Color(red: 0.36, green: 0.55, blue: 0.5)]
        let color = colors[k % colors.count]
        let corners = [(x, y), (x + w, y), (x + w, y + d), (x, y + d)]
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            var side = Path()
            side.move(to: p(a.0, a.1, 0)); side.addLine(to: p(b.0, b.1, 0)); side.addLine(to: p(b.0, b.1, h)); side.addLine(to: p(a.0, a.1, h)); side.closeSubpath()
            ctx.fill(side, with: .color(color.opacity(0.55)))
        }
        var top = Path()
        top.move(to: p(corners[0].0, corners[0].1, h))
        for q in corners.dropFirst() { top.addLine(to: p(q.0, q.1, h)) }
        top.closeSubpath()
        ctx.fill(top, with: .color(color.opacity(0.95)))
        ctx.stroke(top, with: .color(.white.opacity(0.5)), lineWidth: 0.8)
    }
}

/// Финал: золотое кольцо рисуется, внутри — галочка, вокруг — салют из золотых искр.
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
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 1.6, y: c.y - r * 1.6, width: r * 3.2, height: r * 3.2)), with: .radialGradient(
                    Gradient(colors: [Lux.goldMid.opacity(0.35), .clear]), center: c, startRadius: 0, endRadius: r * 1.6))
                var arc = Path()
                arc.addArc(center: c, radius: r, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * ring), clockwise: false)
                ctx.stroke(arc, with: .linearGradient(Gradient(colors: [Lux.goldBright, Lux.goldMid, Lux.goldBright]), startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                let check = min(1, max(0, (t - 0.55) / 0.35))
                if check > 0 {
                    let a = CGPoint(x: c.x - r * 0.42, y: c.y + r * 0.02), b = CGPoint(x: c.x - r * 0.1, y: c.y + r * 0.32), e = CGPoint(x: c.x + r * 0.45, y: c.y - r * 0.3)
                    var path = Path(); path.move(to: a); path.addLine(to: b); path.addLine(to: e)
                    ctx.stroke(path.trimmedPath(from: 0, to: check), with: .color(.white), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                }
                // Салют: искры летят из кольца и гаснут.
                let burst = t - 0.8
                if burst > 0 && burst < 2.2 {
                    for i in 0..<28 {
                        let seed = Double(i) * 2.399
                        let dir = seed.truncatingRemainder(dividingBy: 2 * .pi)
                        let speed = r * (1.4 + (sin(seed * 3.7) * 0.5 + 0.5) * 1.2)
                        let d = speed * (1 - exp(-burst * 2.4))
                        let x = c.x + cos(dir) * (r + d), y = c.y + sin(dir) * (r + d) + 18 * burst * burst
                        let alpha = max(0, 1 - burst / 2.2)
                        let size = 2.5 + (sin(seed * 5.3) * 0.5 + 0.5) * 3
                        ctx.fill(Path(ellipseIn: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)),
                                 with: .color((i % 3 == 0 ? Color.white : Lux.goldBright).opacity(alpha)))
                    }
                }
            }
        }
        .onAppear { start = Date(); Haptics.success() }
        .accessibilityHidden(true)
    }
}
