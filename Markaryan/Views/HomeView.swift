import SwiftUI
import PhotosUI

struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @State private var appeared = false
    @State private var visible = true
    @State private var todayOpen: TodayStrip.Action?
    @State private var unsentScans = 0
    /// Какую функцию открыть (из живой витрины, шага или каталога) и какую живую витрину показать.
    @State private var launch: ShowcaseItem?
    @State private var watch: ShowcaseStart?
    @ObservedObject private var helper = HelperCenter.shared
    @State private var savedWalks: [PhotoTourStore.SavedWalk] = []
    /// «Начать свой проект»: лист с тремя понятными путями.
    @State private var showStart = false
    /// Последний готовый обмер дома — строка в «Продолжить».
    @State private var lastHouse: HouseScanUploader.Remote?
    @ObservedObject private var smeta = DocEstimateCenter.shared

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return "Доброе утро"
        case 12..<18: return "Добрый день"
        case 18..<23: return "Добрый вечер"
        default: return "Доброй ночи"
        }
    }

    var body: some View {
        content
            .task {
                unsentScans = HouseScanStore.pending().count
                await Task.detached(priority: .background) { HouseScanStore.cleanupUploaded() }.value
                await loadLastHouse()
            }
            .sheet(isPresented: $showStart) {
                ProjectStartSheet { id in startPath(id) }
            }
    }

    /// Последний готовый обмер дома с сервера (новые сверху); нет связи — строки просто не будет.
    private func loadLastHouse() async {
        guard let uploader = HouseScanUploader() else { return }
        guard let scans = try? await uploader.list() else { return }
        lastHouse = scans.first { $0.status == "ready" && $0.result != nil }
    }

    /// Путь из листа «С чего начнём?»: закрываем лист и открываем функцию тем же пультом, что и витрина.
    private func startPath(_ id: String) {
        showStart = false
        let item = ShowcaseItem.all.first { $0.id == id }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            launch = item
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                // Порядок сверху вниз — как человек идёт по приложению:
                // кто я и где → что ждёт сегодня → продолжить начатое → начать новое → путь проекта → посмотреть → инструменты.
                header
                    .reveal(appeared, delay: 0)
                    // Предложения подрядчиков и ответы поддержки — для полосы «Сегодня».
                    .task { await TenderCenter.shared.refresh(); await SupportCenter.shared.refresh() }

                TodayStrip { todayOpen = $0 }
                continueSection

                // Скан дома, который не дошёл до сервера (оборвалась связь) — не теряем: напоминаем и продолжаем загрузку.
                if unsentScans > 0 {
                    Button { store.showHouseScan = true } label: {
                        Label(unsentScans == 1 ? "Скан дома не отправлен — продолжить загрузку" : "Есть неотправленные сканы дома — продолжить загрузку",
                              systemImage: "icloud.and.arrow.up")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .panelCard(16)
                    }
                    .buttonStyle(PremiumPressStyle())
                }
                if let alert = store.priceAlert { PriceAlertBanner(text: alert) { store.priceAlert = nil } }

                VStack(alignment: .leading, spacing: 14) {
                    HomeSectionHeader(eyebrow: "Быстрый старт", title: "Частые действия")
                    quickActions
                }
                .reveal(appeared, delay: 0.03)

                // Путь проекта: 4 живых шага, у каждого — живая витрина его функций. Новичку — знакомство.
                HomeProjectPath(paused: !visible, onStep: { watch = ShowcaseStart(step: $0) },
                                onStart: { Haptics.tap(); showStart = true }, onWatchAll: { watch = ShowcaseStart() })
                    .reveal(appeared, delay: 0.05)

                VStack(alignment: .leading, spacing: 14) {
                    HomeSectionHeader(eyebrow: "Живая витрина", title: "Посмотрите вживую")
                    showcase
                }
                .reveal(appeared, delay: 0.07)

                VStack(alignment: .leading, spacing: 14) {
                    HomeSectionHeader(eyebrow: "Ещё", title: "Инструменты")
                    Button { store.showHouseScan = true } label: { HouseScanHomeCard(paused: !visible) }
                        .buttonStyle(PremiumCardPressStyle())
                    // Один список вместо сетки высоких карточек: значок, название, одна строка пользы.
                    VStack(spacing: 0) {
                        NavigationLink { PhotoScanHubView() } label: {
                            HomeToolRow(icon: "rotate.3d", title: "Фото‑3D скан", text: "Живая 3D‑копия чего угодно: замеры пальцем, объём кучи и стоимость вывоза, показ в комнате через камеру.", accent: Theme.sky, badge: "НОВОЕ")
                        }
                        Button { store.showAR = true } label: {
                            HomeToolRow(icon: "viewfinder", title: "AR‑рулетка", text: "Длины, площадь и периметр камерой телефона — без рулетки.", accent: Theme.success)
                        }
                        NavigationLink { AcceptanceView() } label: {
                            HomeToolRow(icon: "checkmark.seal.fill", title: "Приёмка ремонта", text: "iPhone Pro проверяет ровность стен и пола по нормам, ИИ находит дефекты — готовый акт.", accent: Theme.orange, badge: "НОВОЕ")
                        }
                        NavigationLink { QuoteCheckView() } label: {
                            HomeToolRow(icon: "checkmark.shield.fill", title: "Проверка сметы", text: "Фото сметы подрядчика → где завышено, переплата и что забыли.", accent: Theme.sky, badge: "НОВОЕ")
                        }
                        NavigationLink { ReceiptScanView() } label: {
                            HomeToolRow(icon: "receipt.fill", title: "Чек → в бюджет", text: "Фото чека — сумма сама в траты объекта, перерасход виден сразу.", accent: Color.orange, badge: "НОВОЕ", last: true)
                        }
                    }
                    .buttonStyle(HomeRowPressStyle())
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .panelCard(20)
                }
                .reveal(appeared, delay: 0.1)

                if !store.calculations.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .lastTextBaseline) {
                            HomeSectionHeader(eyebrow: "Недавнее", title: "Мои расчёты")
                            Spacer()
                            NavigationLink("Все") { CalculationHistoryView() }.font(.body)
                        }
                        ForEach(store.calculations.prefix(2)) { item in
                            NavigationLink { SavedCalculationView(item: item) } label: {
                                AppTabRow(icon: item.kind.icon, title: item.kind.title, subtitle: "\(item.object) · \(item.date.formatted(date: .abbreviated, time: .omitted))")
                            }
                            .buttonStyle(PremiumCardPressStyle())
                        }
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .background(HomeBackdrop())
        .toolbar(.hidden, for: .navigationBar)
        .helperScreen("Главная").featureIntro(.home)
        .refreshable { await store.refreshPriceBook(silent: true) }
        .navigationDestination(item: $todayOpen) { action in
            switch action {
            case .support: SupportView()
            case .tenders: TendersListView()
            case .tasks: ProjectTasksView()
            }
        }
        .modifier(FeatureLauncher(open: $launch, watch: $watch))
        // «Открой 3D‑студию» — помощник просит открыть функцию: тот же пульт, что у витрины и каталога.
        .onChange(of: helper.pendingFeature) { _, id in
            guard let id, let item = ShowcaseItem.all.first(where: { $0.id == id }) else { return }
            helper.pendingFeature = nil
            launch = item
        }
        .onAppear {
            visible = true
            savedWalks = PhotoTourStore.saved()
            if !appeared { withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { appeared = true } }
        }
        .onDisappear { visible = false }
    }

    /// Шапка: приветствие и баланс, крупный вопрос дня, под ним — город для цен и объект.
    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                AppMark(size: 36)
                VStack(alignment: .leading, spacing: 0) {
                    Text(Brand.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(greeting.tr).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 8)
                NavigationLink { BillingView() } label: { BalanceChip() }
                    .buttonStyle(PremiumPressStyle())
            }
            Text("Что строим сегодня?")
                .font(.system(size: 34, weight: .bold)).tracking(-0.8).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            NavigationLink { AppSearchView() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.subheadline.weight(.semibold))
                    Text("Поиск: функция, комната, смета").font(.subheadline)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 12).frame(height: 40)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(PremiumPressStyle())
            .accessibilityLabel("Поиск по приложению")
            HStack(spacing: 8) {
                Button { store.showRegionPicker = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "location.fill").font(.caption)
                        Text(store.projectCity).font(.caption.weight(.semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Theme.panel, in: Capsule())
                }
                .buttonStyle(PremiumPressStyle())
                .accessibilityLabel("Город для цен: \(store.projectCity)")
                ObjectContextChip()
            }
        }
    }

    // MARK: Продолжить — то, что человек начал: возврат одним нажатием

    @ViewBuilder private var continueSection: some View {
        let plan = store.floorPlans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
        let running = smeta.running.first
        if plan != nil || running != nil || !savedWalks.isEmpty || lastHouse != nil {
            VStack(alignment: .leading, spacing: 12) {
                HomeSectionHeader(eyebrow: "Продолжить", title: "Вы начали")
                if let running {
                    NavigationLink { DocEstimateHubView() } label: {
                        AppTabRow(icon: "doc.text.magnifyingglass", title: running.title, subtitle: "Смета считается — посмотреть ход")
                    }
                }
                if let plan {
                    NavigationLink { FloorPlanDetailView(planID: plan.id) } label: {
                        AppTabRow(icon: "cube.transparent", title: plan.name, subtitle: plan.proposals.isEmpty ? "Комната без дизайна — создать дизайн" : "Дизайн, 3D и прогулка")
                    }
                }
                if let walk = savedWalks.first {
                    NavigationLink { MyFilesView() } label: {
                        AppTabRow(icon: "figure.walk", title: walk.title, subtitle: "Прогулка сохранена — гулять бесплатно")
                    }
                }
                if let house = lastHouse {
                    NavigationLink { HouseResultView(scan: house) } label: {
                        AppTabRow(icon: "house.lodge.fill", title: "Обмер дома", subtitle: "3D‑модель и размеры готовы — открыть")
                    }
                }
            }
            .buttonStyle(PremiumCardPressStyle())
        }
    }

    // MARK: Быстрые действия и витрина

    private var quickActions: some View {
        HStack(spacing: 10) {
            quickTile("camera.metering.matrix", "Скан\nкомнаты") { store.showRoomScan = true }
            NavigationLink { PhotoDesignView() } label: { quickLabel("camera.aperture", "Дизайн\nпо фото") }
                .buttonStyle(PremiumCardPressStyle())
            NavigationLink { DocEstimateHubView() } label: { quickLabel("doc.text.magnifyingglass", "Смета по\nдокументам") }
                .buttonStyle(PremiumCardPressStyle())
            quickTile("house.lodge.fill", "3D‑обмер\nдома") { store.showHouseScan = true }
        }
    }

    private func quickTile(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { quickLabel(icon, title) }
            .buttonStyle(PremiumCardPressStyle())
    }

    private func quickLabel(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(Theme.orange)
                .frame(width: 50, height: 50).background(Theme.accentTint, in: Circle())
            Text(title.tr).font(.caption2.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .panelCard(20)
    }

    /// Витрина: самые яркие функции листаются сами и пальцем; карточка открывает живую витрину с этой функции.
    private var showcase: some View {
        let demo: Set<HomeShowcaseCarousel.Slide> = HomeLiveWalk.usesDemo(store) ? [.live360, .studio] : []
        return HomeShowcaseCarousel(paused: !visible, demo: demo) { slide in
            let id: String
            switch slide {
            case .cinema: id = "walk"
            case .live360: id = "live360"
            case .studio: id = "studio"
            case .house: id = "house"
            case .design: id = "design"
            case .finish: id = "finish"
            case .documents: id = "docs"
            case .count: id = "count"
            case .capture: id = "photoScan"
            }
            watch = ShowcaseStart(item: id)
        }
    }
}

/// Quiet page behind the dashboard: the grouped grey with a faint wash of the accent at the very top.
struct HomeBackdrop: View {
    var body: some View {
        ZStack {
            Theme.background
            LinearGradient(colors: [Theme.orange.opacity(0.07), Theme.background.opacity(0)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))
        }
        .ignoresSafeArea()
    }
}

/// Заголовок раздела: тихая надстрочная подпись и крупное название.
struct HomeSectionHeader: View {
    let eyebrow: String
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(eyebrow.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            Text(title.tr).font(.title2.bold()).tracking(-0.4).foregroundStyle(Theme.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Строка инструмента в общем списке: цветной значок, название, польза в две строки, стрелка.
struct HomeToolRow: View {
    let icon: String
    let title: String
    let text: String
    let accent: Color
    var badge: String? = nil
    var last = false

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(Theme.onAccent)
                .frame(width: 40, height: 40)
                .background(accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.85)
                    if let badge {
                        Text(badge.tr).font(.system(size: 9, weight: .bold)).tracking(0.5).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Theme.accentTint, in: Capsule()).foregroundStyle(Theme.orange).fixedSize()
                    }
                }
                Text(text.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted.opacity(0.55))
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(Theme.stroke).frame(height: 0.5).padding(.leading, 68) }
        }
    }
}

/// Нажатие на строку списка: лёгкая подсветка, как в системных списках.
struct HomeRowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Theme.panelRaised.opacity(0.6) : Color.clear)
    }
}

/// The big card on top: greeting and the most impressive feature.
struct HomeHeroCard: View {
    let greeting: String
    @State private var glow = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Theme.heroGradient
            Glow(color: .white.opacity(0.16), size: 340).opacity(glow ? 1 : 0.55).offset(x: 190, y: -150)
            Glow(color: Theme.goldLight.opacity(0.28), size: 320).opacity(glow ? 1 : 0.5).offset(x: -60, y: 120)
            HStack(spacing: -40) {
                StyleRoomIllustration(palette: ["#F4F2EE", "#D8C3A5", "#7B8C83", "#C9714A"])
                    .frame(width: 120, height: 88).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .rotationEffect(.degrees(-8)).offset(y: 14)
                StyleRoomIllustration(palette: ["#1F3B3A", "#C8A15A", "#EDE3D1", "#6B2D3A"])
                    .frame(width: 128, height: 94).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .rotationEffect(.degrees(6))
                    .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 18).padding(.trailing, -18)
            VStack(alignment: .leading, spacing: 10) {
                Text(greeting.uppercased()).font(.caption.weight(.bold)).tracking(1.8).foregroundStyle(Theme.goldLight)
                Text("Ремонт и стройка,\nкоторые видно заранее").font(.system(.title, design: .default, weight: .bold)).tracking(-0.4).foregroundStyle(.white)
                Text("Сфотографируйте комнату — ИИ покажет её в новом стиле.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Image(systemName: "camera.aperture")
                    Text("Попробовать дизайн по фото").font(.subheadline.weight(.semibold))
                    Image(systemName: "arrow.right").font(.caption.weight(.bold))
                }
                .foregroundStyle(Theme.onAccent).padding(.horizontal, 14).padding(.vertical, 11)
                .background(Theme.orange, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                .padding(.top, 4)
            }
            .padding(22)
        }
        .frame(maxWidth: .infinity, minHeight: 330, alignment: .bottomLeading)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
        .shadow(color: Theme.orange.opacity(0.25), radius: 24, y: 12)
        .onAppear { withAnimation(.easeInOut(duration: 3).repeatForever(autoreverses: true)) { glow = true } }
    }
}

/// A tool on the dashboard: what it is and what it does, in one look.
struct HomeToolCard: View {
    let icon: String
    let title: String
    let text: String
    let accent: Color
    var badge: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(accent)
                    .frame(width: 46, height: 46)
                    .background(accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(accent.opacity(0.18), lineWidth: 0.6))
                Spacer(minLength: 0)
                if let badge {
                    Text(badge).font(.system(size: 9, weight: .heavy)).tracking(0.8).padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Theme.goldTint, in: Capsule()).foregroundStyle(Theme.gold)
                        .overlay(Capsule().strokeBorder(Theme.gold.opacity(0.25), lineWidth: 0.5))
                }
            }
            Text(title.tr).font(.system(.subheadline, design: .default, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.85)
            Text(text.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(4).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
        .panelCard(22)
    }
}

struct HomeWideToolCard: View {
    let icon: String
    let title: String
    let text: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(Theme.onAccent)
                .frame(width: 48, height: 48).background(Theme.orange, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                Text(text.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
        }
        .padding(15)
        .panelCard(22)
    }
}

struct HomeCalculatorChip: View {
    let kind: CalculationKind
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: kind.icon).font(.body.weight(.semibold)).foregroundStyle(Theme.orange)
                .frame(width: 36, height: 36).background(Theme.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            Text(kind.title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
            Text(kind.summary.tr).font(.caption2).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 148, height: 140, alignment: .topLeading)
        .panelCard(18)
    }
}

extension View {
    /// Fades and lifts the dashboard blocks in one after another on the first appearance.
    func reveal(_ shown: Bool, delay: Double) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .animation(.spring(response: 0.55, dampingFraction: 0.86).delay(delay), value: shown)
    }
}

struct PriceAlertBanner: View {
    let text: String
    let onClose: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").font(.title3).foregroundStyle(Theme.orange)
            VStack(alignment: .leading, spacing: 5) { Text("Цены обновились").font(.headline); Text(text.tr).font(.caption).foregroundStyle(Theme.muted) }
            Spacer()
            Button(action: onClose) { Image(systemName: "xmark").foregroundStyle(Theme.muted).padding(4) }.accessibilityLabel("Скрыть")
        }
        .padding(16).background(Theme.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct HomeProjectCard: View {
    let name: String
    let stage: String
    let progress: Double
    let next: String?
    let planned: Double
    let actual: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("ТЕКУЩИЙ ОБЪЕКТ").font(.caption2.weight(.bold)).tracking(1.25).foregroundStyle(.white.opacity(0.62))
                Spacer()
                Text("\(Int(progress * 100))%").font(.headline.bold()).monospacedDigit().foregroundStyle(.white)
            }
            Text(name).font(.title3.bold()).foregroundStyle(.white)
            ProgressView(value: progress).tint(Theme.orange)
            HStack(spacing: 7) {
                Circle().fill(Theme.success).frame(width: 7, height: 7)
                Text(next.map { "Этап: \(stage) · далее: \($0)" } ?? "Все этапы закрыты").font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
            }
            if planned > 0 {
                HStack {
                    Text("Бюджет \(CalculationEngine.money(planned))").font(.caption).foregroundStyle(Theme.muted)
                    Spacer()
                    Text("потрачено \(CalculationEngine.money(actual))").font(.caption).foregroundStyle(actual > planned ? Theme.danger : Theme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.orange.opacity(0.18), lineWidth: 1))
    }
}

struct HomeActionCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(accent)
                .frame(width: 40, height: 40).background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Spacer(minLength: 4)
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
            Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .padding(16)
        .panelCard(19)
    }
}

struct HomeMetric: View {
    let value: String
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value).font(.title2.bold()).monospacedDigit().foregroundStyle(Theme.ink)
            Text(caption.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .panelCard(16)
    }
}

struct ObjectPassportView: View {
    @EnvironmentObject private var store: AppStore
    private let stages = ["Планирование", "Подготовка", "Фундамент", "Коробка", "Кровля", "Отделка", "Сдан"]
    var body: some View {
        Form {
            Section("Объект") {
                TextField("Название объекта", text: $store.passport.name)
                TextField("Адрес или район", text: $store.passport.address)
                TextField("Площадь, м²", text: $store.passport.area).keyboardType(.decimalPad)
                Picker("Текущий этап", selection: $store.passport.stage) { ForEach(stages, id: \.self) { Text($0) } }
            }
            Section("Заметка") { TextEditor(text: $store.passport.notes).frame(minHeight: 110) }
            Section("Рабочие инструменты") {
                NavigationLink { ChecklistView() } label: { Label("Чек-лист контроля", systemImage: "checklist") }
                NavigationLink { ProjectBudgetTrackerView() } label: { Label("Бюджет по этапам", systemImage: "rublesign.circle") }
                NavigationLink { ConstructionDiaryView() } label: { Label("Журнал решений", systemImage: "book.closed") }
            }
            Section { Text("Паспорт, чек-листы и дневник хранятся только на этом iPhone.").font(.footnote).foregroundStyle(Theme.muted) }
        }.scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Паспорт объекта").helperScreen("Паспорт объекта")
    }
}

struct ChecklistView: View {
    @EnvironmentObject private var store: AppStore
    private let groups: [(title: String, items: [(String, String)])] = [
        ("Перед стартом", [
            ("start-1", "Уточнить границы участка и разрешённое использование"),
            ("start-2", "Согласовать смету, договор и график оплаты"),
            ("start-3", "Проверить подъезд, место для материалов и техники"),
            ("start-4", "Сделать геологию или хотя бы шурф под фундамент"),
            ("start-5", "Решить вопрос временного электричества и воды")
        ]),
        ("Во время работ", [
            ("work-1", "Фиксировать скрытые работы на фото до закрытия"),
            ("work-2", "Сверять этап с проектом и сметой"),
            ("work-3", "Проверять паспорта на бетон и арматуру"),
            ("work-4", "Подписывать акты по каждому этапу"),
            ("work-5", "Вести бюджет: план, факт и остаток")
        ]),
        ("Перед приёмкой", [
            ("finish-1", "Проверить геометрию, уровни и вертикали"),
            ("finish-2", "Протестировать электрику, воду и канализацию"),
            ("finish-3", "Собрать исполнительную и гарантийную документацию")
        ])
    ]
    private var allIDs: [String] { groups.flatMap { $0.items.map(\.0) } }
    var done: Int { allIDs.filter { store.checklistDone.contains($0) }.count }
    var body: some View {
        List {
            Section { VStack(alignment: .leading, spacing: 8) { Text("\(done) из \(allIDs.count) пунктов").font(.title3.bold()); ProgressView(value: Double(done), total: Double(max(1, allIDs.count))).tint(Theme.orange) }.padding(.vertical, 4) }
            ForEach(groups, id: \.title) { group in
                Section(group.title.tr) {
                    ForEach(group.items, id: \.0) { item in
                        let checked = store.checklistDone.contains(item.0)
                        Button { Haptics.tap(); store.toggleChecklist(item.0) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: checked ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(checked ? Theme.orange : Theme.muted)
                                Text(item.1).foregroundStyle(checked ? Theme.muted : Theme.ink).strikethrough(checked, color: Theme.muted)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(checked ? .isSelected : [])
                    }
                }
            }
            Section { Text("Это личный список контроля. Он не заменяет проект, технадзор и условия договора.").font(.footnote).foregroundStyle(Theme.muted) }
        }.scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Чек-листы").helperScreen("Чек-листы")
    }
}

struct ConstructionDiaryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var entry = ""
    var body: some View {
        List {
            Section("Новая запись") {
                TextEditor(text: $entry).frame(minHeight: 100)
                Button("Сохранить запись") { store.addDiary(entry); entry = ""; Haptics.success() }.disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section("История") {
                if store.diary.isEmpty { Text("Добавьте первую запись: встреча, решение или выполненный этап.").foregroundStyle(Theme.muted) }
                else { ForEach(store.diary) { item in VStack(alignment: .leading, spacing: 6) { Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Theme.orange); Text(item.text).textSelection(.enabled) } }.onDelete { store.diary.remove(atOffsets: $0) } }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Журнал решений").helperScreen("Журнал решений")
        .toolbar { if !store.diary.isEmpty { ShareLink(item: diaryText) { Image(systemName: "square.and.arrow.up") } } }
    }
    private var diaryText: String {
        (["Журнал решений · \(store.projectDisplayName)", ""] + store.diary.map { "\($0.date.formatted(date: .numeric, time: .shortened)) — \($0.text)" } + ["", Brand.shareFooter]).joined(separator: "\n")
    }
}
struct AboutAppView: View {
    var body: some View {
        List {
            Section { Text(Brand.name).font(.title2.bold()); Text(Brand.tagline) }
            Section("Ваши данные") {
                Text("Расчёты, сметы, объекты, планировки, фото и журнал хранятся только на вашем iPhone. Удаление приложения удаляет их.")
                Text("Город нужен, чтобы подставлять рыночные цены вашего региона. Определяется по геопозиции только с вашего разрешения или выбирается вручную; точные координаты не сохраняются.")
                Text("Камера используется для AR‑замеров, скана помещения и съёмки. Фото уходит на сервер ИИ только после нажатия кнопки — для одного ответа или одной картинки.")
                Text("Вопросы ИИ‑помощнику и прикреплённые фото передаются через сервер приложения поставщику модели только для ответа.")
                Text("Анонимные технические события (открытие экранов, ошибки) помогают нам исправлять проблемы и не содержат личных данных.")
            }.font(.footnote)
            Section { Text("Версия \(Brand.appVersion)").foregroundStyle(Theme.muted) }
        }.scrollContentBackground(.hidden).background(Theme.background).navigationTitle("О приложении").helperScreen("О приложении")
    }
}

struct ProjectHubView: View {
    @EnvironmentObject private var store: AppStore
    private var complete: Int { store.milestones.filter(\.completed).count }
    private var projectReport: String {
        var lines = ["ОТЧЁТ ПО ОБЪЕКТУ · \(store.projectDisplayName.uppercased())"]
        if !store.passport.address.isEmpty { lines.append("Адрес: \(store.passport.address)") }
        if !store.passport.area.isEmpty { lines.append("Площадь: \(store.passport.area) м²") }
        lines += ["Этап: \(store.passport.stage) · готовность \(Int(store.projectProgress * 100))%", "", "ДОРОЖНАЯ КАРТА"]
        lines += store.milestones.map { "\($0.completed ? "✓" : "○") \($0.title)" }
        let budget = store.budgetItems.filter { $0.included && ($0.planned > 0 || $0.actual > 0) }
        if !budget.isEmpty {
            lines += ["", "БЮДЖЕТ (план / факт)"] + budget.map { "\($0.title): \(CalculationEngine.money($0.planned)) / \(CalculationEngine.money($0.actual))" }
            lines.append("Итого: \(CalculationEngine.money(store.budgetPlanned)) / \(CalculationEngine.money(store.budgetActual))")
        }
        if let last = store.diary.first { lines += ["", "Последнее решение (\(last.date.formatted(date: .numeric, time: .omitted))): \(last.text)"] }
        lines += ["", Brand.shareFooter]
        return lines.joined(separator: "\n")
    }
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) {
            SectionTitle(eyebrow: "Личный кабинет объекта", title: store.projectDisplayName)
            Text(store.passport.address.isEmpty ? "Добавьте район или адрес — он попадёт в PDF‑сметы и чертежи." : store.passport.address).font(.subheadline).foregroundStyle(Theme.muted)
            VStack(alignment: .leading, spacing: 14) {
                HStack { VStack(alignment: .leading, spacing: 4) { Text("Готовность проекта").font(.caption).foregroundStyle(Theme.muted); Text("\(complete) из \(store.milestones.count) этапов").font(.title3.bold()) }; Spacer(); Text("\(Int(store.projectProgress * 100))%").font(.title.bold()).monospacedDigit().foregroundStyle(Theme.orange).contentTransition(.numericText()) }
                ProgressView(value: store.projectProgress).tint(Theme.orange)
                Text(store.nextMilestone.map { "Следующий шаг: \($0.title)" } ?? "Все этапы закрыты — поздравляем!").font(.caption.weight(.medium)).foregroundStyle(Theme.ink)
            }.padding(20).panelCard(22)
            if let alert = store.priceAlert { PriceAlertBanner(text: alert) { store.priceAlert = nil } }
            HStack(spacing: 12) {
                ProjectMetric(value: CalculationEngine.money(store.budgetPlanned), title: "План")
                ProjectMetric(value: CalculationEngine.money(store.budgetActual), title: "Потрачено", alert: store.budgetActual > store.budgetPlanned && store.budgetPlanned > 0)
            }
            NavigationLink { ProjectPlanView() } label: { ProjectHubRow(icon: "checklist.checked", title: "План стройки", subtitle: "Этапы, контрольные точки и готовность") }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ProjectTasksView() } label: {
                ProjectHubRow(icon: "checklist", title: "Задачи команды", subtitle: store.projectTasks.isEmpty ? "Поставьте задачу и укажите ответственного" : "Открыто: \(store.projectTasks.filter { $0.status != .done }.count) · готово: \(store.projectTasks.filter { $0.status == .done }.count)")
            }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ProjectBudgetTrackerView() } label: { ProjectHubRow(icon: "chart.line.uptrend.xyaxis", title: "Бюджет объекта", subtitle: "План, факт и остаток по каждому этапу") }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ProjectPhotoDiaryView() } label: { ProjectHubRow(icon: "photo.stack", title: "Фото‑дневник", subtitle: store.projectPhotos.isEmpty ? "Фиксируйте этапы и скрытые работы" : "Фото на объекте: \(store.projectPhotos.count)") }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ObjectPassportView() } label: { ProjectHubRow(icon: "house.and.flag", title: "Данные объекта", subtitle: "Название, район, площадь и текущий этап") }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ConstructionDiaryView() } label: { ProjectHubRow(icon: "text.book.closed", title: "Журнал решений", subtitle: store.diary.isEmpty ? "Договорённости, даты, комментарии" : "Записей: \(store.diary.count)") }.buttonStyle(PremiumCardPressStyle())
            NavigationLink { ChecklistView() } label: { ProjectHubRow(icon: "checkmark.shield", title: "Чек‑листы контроля", subtitle: "Перед стартом, во время работ и при приёмке") }.buttonStyle(PremiumCardPressStyle())
            ShareLink(item: projectReport, subject: Text("Отчёт по объекту")) { SecondaryActionLabel(title: "Поделиться отчётом по объекту", icon: "square.and.arrow.up") }
            InfoNote(text: "Проект, бюджет и фото хранятся на этом iPhone. Они отправляются исполнителям только после вашего действия.")
        }.padding(20) }.background(Theme.background).navigationTitle("Мой проект").helperScreen("Мой проект").navigationBarTitleDisplayMode(.inline)
    }
}

struct ProjectMetric: View {
    let value: String
    let title: String
    var alert = false
    var body: some View { VStack(alignment: .leading, spacing: 6) { Text(title.tr.uppercased()).font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(Theme.muted); Text(value).font(.headline.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(alert ? Theme.danger : Theme.ink) }.frame(maxWidth: .infinity, alignment: .leading).padding(16).panelCard(18) }
}
struct ProjectHubRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var body: some View { HStack(spacing: 14) { Image(systemName: icon).font(.title3).foregroundStyle(Theme.orange).frame(width: 32); VStack(alignment: .leading, spacing: 4) { Text(title.tr).font(.headline).foregroundStyle(Theme.ink); Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted) }; Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted) }.padding(18).panelCard(18) }
}

struct ProjectPlanView: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        List {
            Section { Text("Отмечайте закрытые этапы. Карточка «Мой проект» покажет общий прогресс и поможет не потерять следующий шаг.").font(.footnote).foregroundStyle(Theme.muted) }
            Section("Дорожная карта") { ForEach($store.milestones) { $milestone in
                Button { Haptics.tap(); withAnimation(.snappy) { milestone.completed.toggle() } } label: { HStack(spacing: 14) { Image(systemName: milestone.completed ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(milestone.completed ? Theme.orange : Theme.muted); VStack(alignment: .leading, spacing: 4) { Text(milestone.title.tr).foregroundStyle(Theme.ink); Text(milestone.subtitle.tr).font(.caption).foregroundStyle(Theme.muted) }; Spacer() } }.buttonStyle(.plain)
            } }
        }.scrollContentBackground(.hidden).background(Theme.background).navigationTitle("План стройки").helperScreen("План стройки")
    }
}

struct ProjectBudgetTrackerView: View {
    @EnvironmentObject private var store: AppStore
    @State private var newTitle = ""
    private var remaining: Double { store.budgetPlanned - store.budgetActual }
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack { Text("План"); Spacer(); Text(CalculationEngine.money(store.budgetPlanned)).monospacedDigit() }
                    HStack { Text("Потрачено"); Spacer(); Text(CalculationEngine.money(store.budgetActual)).monospacedDigit().foregroundStyle(Theme.orange) }
                    if store.budgetPlanned > 0 { ProgressView(value: min(store.budgetActual, store.budgetPlanned), total: store.budgetPlanned).tint(remaining < 0 ? Theme.danger : Theme.orange) }
                    HStack {
                        Text(remaining < 0 ? "Перерасход" : "Остаток").fontWeight(.semibold)
                        Spacer()
                        Text(CalculationEngine.money(abs(remaining))).fontWeight(.bold).monospacedDigit().foregroundStyle(remaining < 0 ? Theme.danger : Theme.ink)
                    }
                }.font(.subheadline)
            }
            Section("Этапы") {
                ForEach(store.budgetItems.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(store.budgetItems[index].title, isOn: Binding(
                            get: { store.budgetItems.indices.contains(index) && store.budgetItems[index].included },
                            set: { if store.budgetItems.indices.contains(index) { store.budgetItems[index].included = $0 } }))
                        if store.budgetItems[index].included {
                            HStack { budgetField("План, ₽", index: index, keyPath: \.planned); budgetField("Факт, ₽", index: index, keyPath: \.actual) }
                            if store.budgetItems[index].actual > store.budgetItems[index].planned && store.budgetItems[index].planned > 0 {
                                Text("Перерасход \(CalculationEngine.money(store.budgetItems[index].actual - store.budgetItems[index].planned))").font(.caption).foregroundStyle(Theme.danger)
                            }
                        }
                    }
                }
                .onDelete { store.budgetItems.remove(atOffsets: $0) }
                HStack {
                    TextField("Новая статья, например «Забор»", text: $newTitle)
                    Button { addItem() } label: { Image(systemName: "plus.circle.fill").accessibilityLabel("Добавить").font(.title3).tapArea(10) }.disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section { Text("Совет: в полной смете нажмите «В бюджет проекта» — плановые суммы заполнятся автоматически. Фактические суммы не передаются на сервер.").font(.footnote).foregroundStyle(Theme.muted) }
        }
        .scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Бюджет").helperScreen("Бюджет")
        .scrollDismissesKeyboard(.interactively)
    }
    private func addItem() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        store.budgetItems.append(ProjectBudgetItem(id: "budget-\(UUID().uuidString)", title: title))
        newTitle = ""
        Haptics.success()
    }
    /// Whole rubles only: avoids the broken decimal-comma editing of the previous version.
    private func budgetField(_ title: String, index: Int, keyPath: WritableKeyPath<ProjectBudgetItem, Double>) -> some View {
        TextField(title, text: Binding(
            get: {
                guard store.budgetItems.indices.contains(index) else { return "" }
                let value = store.budgetItems[index][keyPath: keyPath]
                return value == 0 ? "" : CalculationEngine.format(value.rounded())
            },
            set: { text in
                guard store.budgetItems.indices.contains(index) else { return }
                store.budgetItems[index][keyPath: keyPath] = Double((text.components(separatedBy: CharacterSet(charactersIn: ",.")).first ?? text).filter(\.isNumber)) ?? 0
            }))
            .keyboardType(.numberPad)
            .padding(10).background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct ProjectPhotoDiaryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var item: PhotosPickerItem?
    @State private var caption = ""
    @State private var error: String?
    @State private var showCamera = false
    @State private var cameraImage: UIImage?
    @State private var pendingDelete: ProjectPhoto?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SectionTitle(eyebrow: "Объект в динамике", title: "Фото‑дневник")
                Text("Добавляйте фото выполненных этапов, скрытых работ и согласованных решений. Они останутся на вашем iPhone.").font(.subheadline).foregroundStyle(Theme.muted)
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Подпись к фото, например: армирование плиты", text: $caption).padding(14).panelCard(14)
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $item, matching: .images) { Label("Из галереи", systemImage: "photo.badge.plus").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(15).foregroundStyle(Theme.onAccent).background(Theme.orange, in: RoundedRectangle(cornerRadius: 15, style: .continuous)) }.buttonStyle(.plain)
                        Button { showCamera = true } label: { Label("Снять", systemImage: "camera.fill").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(15).foregroundStyle(Theme.ink).panelCard(15, fill: Theme.panelRaised) }
                            .buttonStyle(.plain)
                            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    }
                }
                if let error { Label(error.tr, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Theme.danger) }
                if store.projectPhotos.isEmpty { ContentUnavailableView("Пока нет фото", systemImage: "photo.on.rectangle", description: Text("Сохраните первый этап, чтобы вести историю объекта.")) }
                else {
                    LazyVStack(spacing: 16) {
                        ForEach(store.projectPhotos) { photo in
                            VStack(alignment: .leading, spacing: 10) {
                                LocalThumbnail(url: store.projectPhotoURL(photo), maxPixel: 1000)
                                    .frame(height: 220).frame(maxWidth: .infinity).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) { Text(photo.caption.isEmpty ? "Этап строительства" : photo.caption).font(.headline); Text(photo.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Theme.muted) }
                                    Spacer()
                                    if let url = store.projectPhotoURL(photo) { ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }.padding(.trailing, 6) }
                                    Button(role: .destructive) { pendingDelete = photo } label: { Image(systemName: "trash").tapArea(12) }.accessibilityLabel("Удалить фото")
                                }
                            }.padding(12).panelCard(20)
                        }
                    }
                }
            }.padding(20)
            .readableWidth()
        }.background(Theme.background).navigationTitle("Фото‑дневник").helperScreen("Фото‑дневник").navigationBarTitleDisplayMode(.inline)
            .onChange(of: item) { _, selected in Task { await importPhoto(selected) } }
            .sheet(isPresented: $showCamera) { CameraCaptureView(image: $cameraImage).ignoresSafeArea() }
            .onChange(of: cameraImage) { _, image in
                guard let image else { return }
                save(image); cameraImage = nil
            }
            .confirmationDialog("Удалить фото из дневника?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let photo = pendingDelete, let index = store.projectPhotos.firstIndex(where: { $0.id == photo.id }) { store.deleteProjectPhotos(at: IndexSet(integer: index)) }
                    pendingDelete = nil
                }
            }
    }
    private func save(_ image: UIImage) {
        do { try store.addProjectPhoto(image, caption: caption); caption = ""; error = nil; Haptics.success() }
        catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
    }
    private func importPhoto(_ selected: PhotosPickerItem?) async {
        guard let selected else { return }
        do {
            guard let data = try await selected.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw ProjectPhotoError.encoding }
            save(image); item = nil
        } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
    }
}

/// Главная: крупная карточка «3D‑обмер дома» с живой анимацией и описанием под ней.
struct HouseScanHomeCard: View {
    var paused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                DemoHouseVisual(paused: paused).frame(height: 190)
                Text("НОВОЕ").font(.caption2.weight(.heavy)).tracking(1.2).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 9).padding(.vertical, 4).background(Lux.goldGradient, in: Capsule())
                    .padding(14)
            }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("3D‑обмер дома").font(.system(.title3, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                    Spacer()
                    Image(systemName: "arrow.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.orange)
                }
                Text("Обойдите дом с iPhone — получите 3D‑модель с точными размерами стен и крыши, площади кровли и фасадов для сметы.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    Label("5–10 мин обход", systemImage: "figure.walk")
                    Label("до сантиметров", systemImage: "scope")
                    Label("крыша и фасады", systemImage: "house")
                }
                .font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(16)
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
    }
}

// MARK: - Витрина‑карусель на главной: функции листаются сами (раз в 7 с; свайп перезапускает отсчёт) и пальцем.
// Играет только видимый слайд — остальные стоят (батарея и плавность). С «Уменьшением движения» и VoiceOver сама не листает.

/// Что открыть по «Живому рендеру 360°» с главной: последняя квартира с дизайном, иначе комната с дизайном, иначе пример.
struct HomeLiveWalk: Identifiable {
    let id = UUID()
    var apartment: Apartment
    var plan: FloorPlan?
    /// Открываем не своё, а образец: своих комнат с дизайном ещё нет.
    var isDemo = false

    /// Своих комнат с дизайном нет — «Живой рендер 360°» и «3D‑студия» покажут пример (без сборки самого примера).
    @MainActor static func usesDemo(_ store: AppStore) -> Bool {
        if store.apartments.contains(where: { $0.rooms.contains { !$0.proposals.isEmpty } }) { return false }
        if store.floorPlans.contains(where: { $0.apartmentID == nil && !$0.proposals.isEmpty }) { return false }
        return true
    }

    @MainActor static func latest(_ store: AppStore) -> HomeLiveWalk {
        if let apartment = store.apartments.first(where: { $0.rooms.contains { !$0.proposals.isEmpty } }) {
            return HomeLiveWalk(apartment: apartment, plan: nil)
        }
        if let plan = store.floorPlans.first(where: { $0.apartmentID == nil && !$0.proposals.isEmpty }) {
            return HomeLiveWalk(apartment: DemoContent.apartment(), plan: plan)
        }
        return HomeLiveWalk(apartment: DemoContent.apartment(), plan: nil, isDemo: true)
    }
}

struct HomeShowcaseCarousel: View {
    enum Slide: Int, CaseIterable, Identifiable, Hashable {
        case cinema, live360, studio, house, design, finish, documents, capture, count
        var id: Int { rawValue }
        var kicker: String {
            switch self {
            case .cinema: "КИНО‑ПРОГУЛКА"
            case .live360: "ЖИВОЙ РЕНДЕР 360°"
            case .studio: "3D‑СТУДИЯ НА ВЕСЬ ЭКРАН"
            case .house: "3D‑ОБМЕР ДОМА"
            case .design: "ДИЗАЙН ПО ФОТО"
            case .finish: "ПРИМЕРКА ОТДЕЛКИ"
            case .documents: "СМЕТА ПО ДОКУМЕНТАМ"
            case .capture: "ФОТО‑3D СКАН"
            case .count: "ПОДСЧЁТ ПО ФОТО"
            }
        }
        var title: String {
            switch self {
            case .cinema: "Ваш будущий ремонт — как в кино"
            case .live360: "Ходите по рендеру, как по своей квартире"
            case .studio: "Как отдельное профессиональное приложение"
            case .house: "Дом снаружи — в 3D с размерами"
            case .design: "Сфотографируйте комнату — увидите её в новом стиле"
            case .finish: "Краска, пол и потолок — на фото вашей комнаты"
            case .documents: "Чертежи и ТЗ — точная смета с ценами"
            case .capture: "Живая 3D‑копия чего угодно"
            case .count: "Сколько в пачке — по одному фото"
            }
        }
        var text: String {
            switch self {
            case .cinema: "Скан → дизайн → фотореалистичная прогулка и видео 4K"
            case .live360: "Скан LiDAR → дизайн → ИИ рисует каждую комнату в 360° точно по 3D"
            case .studio: "Мебель, стены, отделка и замеры — внутри и снаружи"
            case .house: "Обойдите дом с iPhone: стены, крыша, площади фасадов и кровли"
            case .design: "Новый стиль за минуту — стены и окна на своих местах"
            case .finish: "Было → стало, со светом и тенями как в жизни"
            case .documents: "ИИ‑сметчики читают листы, считают объёмы и цены рынка"
            case .capture: "Замеры пальцем, объём кучи и стоимость вывоза"
            case .count: "Арматура, трубы, профиль — ИИ считает торцы за секунды"
            }
        }
        var icon: String { self == .cinema ? "play.circle.fill" : "arrow.right.circle.fill" }
    }

    var paused = false
    /// Слайды, которые сейчас откроют пример, а не своё: на карточке метка «Пример».
    var demo: Set<Slide> = []
    let open: (Slide) -> Void
    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// Поля страницы = поля главной (20): карточка во всю ширину экрана при листании, и тени есть где лечь.
    private let inset: CGFloat = 20
    private var count: Int { Slide.allCases.count }

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $index) {
                ForEach(Slide.allCases) { slide in
                    Button { Haptics.tap(); open(slide) } label: { card(slide, active: slide.rawValue == index && !paused) }
                        .buttonStyle(PremiumCardPressStyle())
                        .padding(.horizontal, inset).padding(.top, 6).padding(.bottom, 20)
                        .tag(slide.rawValue)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 276)
            .padding(.horizontal, -inset)
            HStack(spacing: 6) {
                ForEach(Slide.allCases) { slide in
                    Capsule()
                        .fill(slide.rawValue == index ? Theme.ink : Theme.muted.opacity(0.3))
                        .frame(width: slide.rawValue == index ? 20 : 6, height: 6)
                }
            }
            .animation(.snappy, value: index)
            .accessibilityElement()
            .accessibilityLabel(Text("Витрина функций"))
            .accessibilityValue(Text(String(format: "%lld из %lld".tr, index + 1, count)))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: index = min(index + 1, count - 1)
                case .decrement: index = max(index - 1, 0)
                @unknown default: break
                }
            }
        }
        .padding(.top, -6)
        // Сам листает раз в 7 секунд; свайп пользователя перезапускает отсчёт (task пересоздаётся при смене index).
        // Без своего жеста поверх TabView — иначе ломается вертикальная прокрутка главной.
        .task(id: paused || reduceMotion || voiceOver ? -1 : index) {
            guard !paused, !reduceMotion, !voiceOver else { return }
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.6)) { index = (index + 1) % count }
        }
    }

    @ViewBuilder private func visual(_ slide: Slide, active: Bool) -> some View {
        switch slide {
        case .cinema: DemoApartmentVisual(showMap: true, paused: !active)
        case .live360: DemoApartmentVisual(showMap: false, paused: !active)
        case .studio: FeatureScene(kind: .design, paused: !active, fps: 15)
        case .house: DemoHouseVisual(paused: !active)
        case .design: FeatureScene(kind: .design, paused: !active, fps: 15)
        case .finish: BeforeAfterWipe(paused: !active)
        case .documents: FeatureScene(kind: .documents, paused: !active, fps: 15)
        case .capture: FeatureScene(kind: .capture, paused: !active, fps: 15)
        case .count: FeatureScene(kind: .count, paused: !active, fps: 15)
        }
    }

    private func card(_ slide: Slide, active: Bool) -> some View {
        let isDemo = demo.contains(slide)
        let caption: String = isDemo ? "Это пример: отсканируйте свою комнату — рендер будет по ней" : slide.text
        return ZStack(alignment: .bottomLeading) {
            visual(slide, active: active).accessibilityHidden(true)
            LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 6) {
                Text(slide.kicker.tr).font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.8))
                Text(slide.title.tr).font(.system(.title3, design: .default, weight: .bold)).foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    Text(caption.tr).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Image(systemName: slide.icon).font(.title2).foregroundStyle(.white).accessibilityHidden(true)
                }
            }
            .padding(16)
        }
        .frame(height: 250)
        .overlay(alignment: .topLeading) {
            if isDemo { DemoBadge().padding(14) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 12, y: 6)
    }
}
