import SwiftUI
import PhotosUI
import MapKit

struct HomeView: View {
    @EnvironmentObject private var store: AppStore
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
    /// Картинка героя «Продолжить»: обложка прогулки или иллюстрация дизайна комнаты.
    @State private var heroImage: UIImage?
    /// Прогулка по своему проекту — из героя.
    @State private var heroWalk: HomeLiveWalk?
    /// Смета примера «Дом в соснах».
    @State private var showPinesEstimate = false

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return "Доброе утро"
        case 12..<18: return "Добрый день"
        case 18..<23: return "Добрый вечер"
        default: return "Доброй ночи"
        }
    }

    /// Самый свежий план — «активный проект» в герое.
    private var latestPlan: FloorPlan? {
        store.floorPlans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
    }

    var body: some View {
        content
            .task {
                unsentScans = HouseScanStore.pending().count
                await Task.detached(priority: .background) { HouseScanStore.cleanupUploaded() }.value
                await loadLastHouse()
            }
            .task(id: latestPlan.map(ObjectModelSnapshot.key)) { await loadHeroImage() }
            .sheet(isPresented: $showStart) {
                ProjectStartSheet { id in startPath(id) }
            }
            .sheet(isPresented: $showPinesEstimate) {
                PinesEstimateSheet()
            }
            .fullScreenCover(item: $heroWalk) { walk in
                if let plan = walk.plan { WalkthroughView(plan: plan) } else { WalkHouseView.any(walk.apartment) }
            }
    }

    /// Последний готовый обмер дома с сервера (новые сверху); нет связи — строки просто не будет.
    private func loadLastHouse() async {
        guard let uploader = HouseScanUploader() else { return }
        guard let scans = try? await uploader.list() else { return }
        let hidden = DataLedger.hiddenKeys(.houseScan)
        lastHouse = scans.first { $0.status == "ready" && $0.result != nil && !hidden.contains($0.id) }
    }

    /// Обложка героя — по факту: рендер этой комнаты/объекта → кадр сохранённой прогулки → 3D‑модель комнаты
    /// (снимок рисуется вне главного потока; пока рисуется — её план).
    private func loadHeroImage() async {
        guard let plan = latestPlan else { heroImage = nil; return }
        if let render = await ObjectVisuals.latestRender(object: store.activeProjectID, plans: [plan]) {
            withAnimation(.easeOut(duration: 0.35)) { heroImage = render }
            return
        }
        if let walk = PhotoTourStore.saved().first, let cover = await PhotoTourStore.cover(walk) {
            withAnimation(.easeOut(duration: 0.35)) { heroImage = cover }
            return
        }
        if let cached = ObjectModelSnapshot.cached(plan) {
            withAnimation(.easeOut(duration: 0.35)) { heroImage = cached }
            return
        }
        withAnimation(.easeOut(duration: 0.35)) { heroImage = ObjectVisuals.planDrawing(plan, size: CGSize(width: 380, height: 322)) }
        let model = await Task.detached(priority: .utility) { ObjectModelSnapshot.make(plan) }.value
        guard !Task.isCancelled, let model else { return }
        withAnimation(.easeOut(duration: 0.45)) { heroImage = model }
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

    /// Открыть функцию витрины по её id тем же пультом.
    private func open(_ id: String) {
        Haptics.tap()
        launch = ShowcaseItem.all.first { $0.id == id }
    }

    /// Только для скриншотов: сдвиг ленты вверх, чтобы снять главную целиком по частям.
    static var screenshotShift: CGFloat = 0

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                // Порядок сверху вниз — как человек идёт по приложению:
                // кто я и где → мой проект → начать новое → недавнее → сегодня → путь проекта → посмотреть → инструменты.
                VStack(alignment: .leading, spacing: 14) {
                    header
                    Text("Мои проекты").screenTitleStyle()
                        .fixedSize(horizontal: false, vertical: true)
                    searchRow
                }
                .wowRise(index: 0)
                // Предложения подрядчиков и ответы поддержки — для полосы «Сегодня».
                .task { await TenderCenter.shared.refresh(); await SupportCenter.shared.refresh() }

                heroSection.wowRise(index: 1)

                newProjectSection.wowRise(index: 2)

                recentSection.wowRise(index: 3)

                TodayStrip { todayOpen = $0 }.wowRise(index: 4)

                // Скан дома, который не дошёл до сервера (оборвалась связь) — не теряем: напоминаем и продолжаем загрузку.
                if unsentScans > 0 {
                    Button { store.showHouseScan = true } label: {
                        HStack(spacing: 12) {
                            GradientIconTile("icloud.and.arrow.up", palette: .amber, size: 40)
                            Text(unsentScans == 1 ? "Скан дома не отправлен — продолжить загрузку" : "Есть неотправленные сканы дома — продолжить загрузку")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .softCard(radius: 20)
                    }
                    .buttonStyle(PremiumPressStyle())
                }
                if let alert = store.priceAlert { PriceAlertBanner(text: alert) { store.priceAlert = nil } }

                // Путь проекта: 4 живых шага, у каждого — живая витрина его функций. Новичку — знакомство.
                HomeProjectPath(paused: !visible, onStep: { watch = ShowcaseStart(step: $0) },
                                onStart: { Haptics.tap(); showStart = true }, onWatchAll: { watch = ShowcaseStart() })
                    .wowRise(index: 5)

                toolsSection.wowRise(index: 7)

                if !store.calculations.isEmpty { calculationsSection }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8 - Self.screenshotShift)
            .padding(.bottom, 24)
            .tileScope("home")
            .readableWidth()
        }
        .screenBackground()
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
        }
        .onDisappear { visible = false }
        // Удалили объект, прогулку, обмер или файл — «Недавние» и герой перечитываются сразу.
        .onReceive(NotificationCenter.default.publisher(for: DataDeletion.changed)) { _ in
            savedWalks = PhotoTourStore.saved()
            Task { await loadLastHouse(); await loadHeroImage() }
        }
    }

    // MARK: Шапка: логотип, город и приветствие, баланс, профиль

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            AppMark(size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(Brand.name).font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
                Button { Haptics.tap(); store.showRegionPicker = true } label: {
                    // Не влезает «Город · приветствие» — остаётся только город, без многоточий в обоих словах.
                    ViewThatFits(in: .horizontal) {
                        cityLine(greeting: true)
                        cityLine(greeting: false)
                    }
                    .foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                // Город не выбран — не «Сочи» (запасной город цен), а «Выбрать город».
                .accessibilityLabel(store.projectCityOrNil.map { String(format: "Город для цен: %@".tr, $0) } ?? "Выбрать город".tr)
            }
            Spacer(minLength: 8)
            NavigationLink { BillingView() } label: { BalanceChip() }
                .buttonStyle(PremiumPressStyle())
            ProfileAvatarButton(size: 44)
        }
    }

    private func cityLine(greeting withGreeting: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "mappin.and.ellipse").font(.caption.weight(.semibold))
            Text(store.projectCityOrNil ?? "Выбрать город".tr).font(.footnote.weight(.semibold)).lineLimit(1)
            if withGreeting {
                Text("·").font(.footnote)
                Text(greeting.tr.lowercased()).font(.footnote).lineLimit(1).fixedSize()
            }
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
        }
        .fixedSize(horizontal: withGreeting, vertical: false)
    }

    /// Поиск по приложению и объект, к которому всё сохраняется.
    private var searchRow: some View {
        HStack(spacing: 8) {
            NavigationLink { AppSearchView() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.subheadline.weight(.semibold))
                    Text("Поиск: функция, комната, смета").font(.subheadline).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 14).frame(height: 44)
                .glassSurface(in: Capsule(), interactive: true)
            }
            .buttonStyle(PremiumPressStyle())
            .accessibilityLabel("Поиск по приложению")
            ObjectContextChip()
        }
    }

    // MARK: Герой: активный проект или пример «Дом в соснах»

    @ViewBuilder private var heroSection: some View {
        if let plan = latestPlan {
            VStack(alignment: .leading, spacing: 18) {
                projectHero(plan)
                pinesSecondary
            }
        } else {
            pinesHero
        }
    }

    private func projectHero(_ plan: FloorPlan) -> some View {
        let apartment = plan.apartmentID.flatMap { id in store.apartments.first { $0.id == id } }
        let name = apartment?.name ?? plan.name
        let progress = Double(ProjectPath.done(store: store, links: ObjectLinks.shared, smeta: smeta).count) / Double(ShowcaseStep.allCases.count)
        return ZStack {
            if let heroImage {
                HeroImageCard(image: Image(uiImage: heroImage), title: name, subtitle: projectFacts(plan, apartment: apartment), tag: "Продолжить",
                              accessory: { ProgressRing(progress: progress, size: 64, lineWidth: 4, caption: "готово", onPhoto: true) },
                              actions: { projectActions(plan, apartment: apartment) })
                    .transition(.opacity)
            } else {
                SkeletonBlock(height: 322, radius: Theme.Radius.hero)
            }
        }
        .contextMenu {
            NavigationLink { FloorPlanDetailView(planID: plan.id) } label: { Label("Открыть проект", systemImage: "folder") }
        }
    }

    @ViewBuilder private func projectActions(_ plan: FloorPlan, apartment: Apartment?) -> some View {
        HeroButton("Прогулка", icon: "figure.walk", primary: true) {
            Haptics.tap()
            if let apartment { heroWalk = HomeLiveWalk(apartment: apartment, plan: nil) }
            else { heroWalk = HomeLiveWalk(apartment: DemoContent.apartment(), plan: plan) }
        }
        HeroButton("3D", icon: "cube") {
            Haptics.tap()
            if let apartment { AssistantBus.shared.openStudio(apartmentID: apartment.id, mode: .inside) }
            else { AssistantBus.shared.openStudio(planID: plan.id, mode: .inside) }
        }
        HeroButton("Смета", icon: "rublesign") { open("roomMaterials") }
    }

    private func projectFacts(_ plan: FloorPlan, apartment: Apartment?) -> String {
        var parts: [String] = []
        if let apartment, apartment.rooms.count > 1 { parts.append(String(format: "Помещений: %lld".tr, apartment.rooms.count)) }
        let area = apartment?.area ?? plan.area
        if area > 0.5 { parts.append(Units.area(area, digits: 0)) }
        if store.budgetPlanned > 0 { parts.append(String(format: "смета %@".tr, CalculationEngine.money(store.budgetPlanned))) }
        else { parts.append(plan.proposals.isEmpty ? "Комната без дизайна — создать дизайн".tr : "Дизайн, 3D и прогулка".tr) }
        return parts.joined(separator: " · ")
    }

    /// Новичку — главный герой: реалистичный «Дом в соснах», на котором видно все функции.
    /// Фото лежит под карточкой и медленно «дышит» (наезд и параллакс), по метке «Пример» пробегает блик.
    private var pinesHero: some View {
        HeroImageCard(image: WowAssets.clear, title: "Дом в соснах — пример всех функций",
                      subtitle: "2 этажа · 19 комнат · 432 м² · смета 31,4 млн ₽", tag: nil, height: 360,
                      accessory: { PinesBadge() },
                      actions: { pinesActions })
            .overlay(alignment: .topLeading) { HeroTag(title: "Пример").wowShimmer().padding(14).allowsHitTesting(false) }
            .background { pinesHeroPhoto }
            .accessibilityHint("Пример проекта: прогулка, 3D и смета")
    }

    private var pinesHeroPhoto: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
        return PinesShowcaseCarousel(paused: !visible, captionPadding: EdgeInsets(top: 54, leading: 14, bottom: 0, trailing: 14))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
            .background(shape.fill(Theme.panelRaised).shadow(color: Theme.raisedShadow, radius: 16, y: 14))
    }

    @ViewBuilder private var pinesActions: some View {
        HeroButton("Прогулка", icon: "figure.walk", primary: true) { open("walk") }
        HeroButton("3D", icon: "cube") { Haptics.tap(); AssistantBus.shared.openStudio(demo: true, mode: .inside) }
        HeroButton("Смета", icon: "rublesign") { Haptics.tap(); showPinesEstimate = true }
    }

    /// Есть свой проект — пример «Дом в соснах» крупной второй карточкой под героем.
    private var pinesSecondary: some View {
        Button { Haptics.tap(); AssistantBus.shared.openStudio(demo: true, mode: .inside) } label: {
            ZStack(alignment: .bottomLeading) {
                PinesHeroVisual(paused: !visible)
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: Theme.heroShade, location: 1)], startPoint: .top, endPoint: .bottom)
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HeroTag(title: "Пример всех функций".tr)
                        Text("Дом в соснах").font(.title2.weight(.heavy)).tracking(-0.6).foregroundStyle(.white)
                        Text("2 этажа · 19 комнат · 432 м² · смета 31,4 млн ₽").font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "cube.fill").font(.headline).foregroundStyle(Theme.ink)
                        .frame(width: 46, height: 46).background(.white, in: Circle())
                        .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                }
                .padding(16)
            }
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card + 4, style: .continuous))
            .shadow(color: Theme.raisedShadow, radius: 20, y: 14)
        }
        .buttonStyle(.pressScale)
        .contextMenu {
            Button { open("walk") } label: { Label("Прогулка", systemImage: "figure.walk") }
            Button { AssistantBus.shared.openStudio(demo: true, mode: .inside) } label: { Label("3D", systemImage: "cube") }
            Button { showPinesEstimate = true } label: { Label("Смета", systemImage: "rublesign") }
        }
        .accessibilityLabel("Дом в соснах — пример всех функций")
    }

    // MARK: Новый проект — 4 объёмные плитки и ещё 4 способа

    private var newProjectSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader("Новый проект", actionTitle: "Все способы") { Haptics.tap(); showStart = true }
            LazyVGrid(columns: AdaptiveGrid.quad, spacing: 10) {
                IconTileButton("Скан лидаром", symbol: "viewfinder", palette: .blue, lead: "2 мин", caption: "точный план", featured: true) { store.showRoomScan = true }
                    .appearStagger(index: 0)
                NavigationLink { ManualRoomView() } label: {
                    IconTileLabel(title: "Ввести размеры комнаты", symbol: "pencil.and.ruler", palette: .orange, lead: "3 числа", caption: "стены, окна, двери")
                }
                .buttonStyle(TiltPressStyle(haptic: true))
                .appearStagger(index: 1)
                NavigationLink { PhotoDesignView() } label: {
                    IconTileLabel(title: "Дизайн по фото", symbol: "photo.artframe", palette: .violet, lead: "1 фото", caption: "новый стиль")
                }
                .buttonStyle(TiltPressStyle(haptic: true))
                // Долгое нажатие — «живое фото» функции.
                .livePeek(clip: "clip-design", title: "Дизайн по фото")
                .appearStagger(index: 2)
                IconTileButton("Готовый шаблон", symbol: "square.grid.2x2.fill", palette: .green, lead: "Смета", caption: "по площади") { open("fullEstimate") }
                    .appearStagger(index: 3)
            }
            // Частые действия, которые были здесь раньше: смета по документам, обмер дома, размеры по фото, AR‑рулетка.
            LazyVGrid(columns: AdaptiveGrid.quad, spacing: 10) {
                NavigationLink { DocEstimateHubView() } label: {
                    IconTileLabel(title: "Смета по документам", symbol: "doc.text.magnifyingglass", palette: .teal, lead: "PDF, DWG", caption: "объёмы и цены")
                }
                .buttonStyle(TiltPressStyle(haptic: true))
                .livePeek(clip: "clip-docs", title: "Смета по документам")
                IconTileButton("Макет дома снаружи", symbol: "house.lodge.fill", palette: .amber, lead: "Обход", caption: "стены и крыша") { store.showHouseScan = true }
                    .livePeek(clip: "clip-house", title: "Макет дома снаружи") { store.showHouseScan = true }
                NavigationLink { PhotoRoomView() } label: {
                    IconTileLabel(title: "Размеры по фото", symbol: "camera.aperture", palette: .pink, lead: "Без лидара", caption: "любой iPhone")
                }
                .buttonStyle(TiltPressStyle(haptic: true))
                IconTileButton("AR‑рулетка", symbol: "ruler", palette: .slate, lead: "Камерой", caption: "длина и площадь") { store.showAR = true }
            }
        }
    }

    // MARK: Недавние — то, что человек начал: возврат одним нажатием

    @ViewBuilder private var recentSection: some View {
        let recent = recentItems
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Недавние", actionTitle: "Все") { Haptics.tap(); store.tab = 3 }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, item in
                            NavigationLink { recentDestination(item) } label: { recentCard(item) }
                                .buttonStyle(PremiumCardPressStyle())
                                .appearStagger(index: index)
                                .deleteMenu(deletable(item), title: recentTitle(item))
                        }
                    }
                    .padding(.vertical, 8)
                }
                .padding(.horizontal, -20)
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollClipDisabled()
            }
        }
    }

    private var recentItems: [HomeRecent] {
        var out: [HomeRecent] = []
        if let running = smeta.running.first { out.append(.smeta(running.title)) }
        let plans = store.floorPlans.sorted { ($0.editedAt ?? $0.createdAt) > ($1.editedAt ?? $1.createdAt) }
        out += plans.prefix(4).map { HomeRecent.plan($0) }
        if let walk = savedWalks.first { out.append(.walk(walk)) }
        if let house = lastHouse { out.append(.house(house)) }
        return out
    }

    /// Что удалить по карточке «Недавних» (долгое нажатие → «Удалить»): оплаченное уходит в «Оплаченные».
    private func deletable(_ item: HomeRecent) -> DeletableItem? {
        switch item {
        case .smeta: return smeta.running.first.map { .docEstimate(id: $0.id, title: $0.title) }
        case .plan(let plan): return .plan(plan.id)
        case .walk(let walk): return .walk(key: walk.key, title: walk.title)
        case .house(let house): return .houseScan(id: house.id, result: house.result)
        }
    }

    private func recentTitle(_ item: HomeRecent) -> String {
        switch item {
        case .smeta(let title): return title
        case .plan(let plan): return plan.name
        case .walk(let walk): return walk.title
        case .house: return "Макет дома".tr
        }
    }

    @ViewBuilder private func recentDestination(_ item: HomeRecent) -> some View {
        switch item {
        case .smeta: DocEstimateHubView()
        case .plan(let plan): FloorPlanDetailView(planID: plan.id)
        case .walk: MyFilesView()
        case .house(let house): HouseResultView(scan: house)
        }
    }

    @ViewBuilder private func recentCard(_ item: HomeRecent) -> some View {
        switch item {
        case .smeta(let title):
            HomeRecentCard(title: title, subtitle: "Смета считается — посмотреть ход", symbol: "doc.text.magnifyingglass", palette: .teal)
        case .plan(let plan):
            HomeRecentCard(title: plan.name, subtitle: plan.proposals.isEmpty ? "Комната без дизайна — создать дизайн" : "Дизайн, 3D и прогулка",
                           symbol: "cube.transparent", palette: .orange, plan: plan)
        case .walk(let walk):
            HomeRecentCard(title: walk.title, subtitle: "Прогулка сохранена — гулять бесплатно", symbol: "figure.walk", palette: .violet, walk: walk)
        case .house:
            HomeRecentCard(title: "Макет дома", subtitle: "3D‑модель и размеры готовы — открыть", symbol: "house.lodge.fill", palette: .green)
        }
    }

    // MARK: Витрина и инструменты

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

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader("Инструменты")
            // Карусель инструментов: макет дома снаружи, смета по документам, скан предметов и участка, дизайн по фото.
            ToolsCarousel(paused: !visible) { slide in
                launch = ShowcaseItem.all.first { $0.id == slide.featureID }
            }
            // Один список вместо сетки высоких карточек: объёмный значок, название, одна строка пользы.
            VStack(spacing: 0) {
                NavigationLink { PhotoScanHubView() } label: {
                    HomeToolRow(icon: "rotate.3d", title: "Скан предметов и участка", text: "3D‑копия предмета, кучи или двора: замеры пальцем, объём кучи и стоимость вывоза, показ в комнате через камеру.", accent: Theme.sky, badge: "НОВОЕ", palette: .blue)
                }
                Button { store.showAR = true } label: {
                    HomeToolRow(icon: "viewfinder", title: "AR‑рулетка", text: "Длины, площадь и периметр камерой телефона — без рулетки.", accent: Theme.success, palette: .teal)
                }
                NavigationLink { AcceptanceView() } label: {
                    HomeToolRow(icon: "checkmark.seal.fill", title: "Приёмка ремонта", text: "iPhone Pro проверяет ровность стен и пола по нормам, ИИ находит дефекты — готовый акт.", accent: Theme.orange, badge: "НОВОЕ", palette: .green)
                }
                NavigationLink { QuoteCheckView() } label: {
                    HomeToolRow(icon: "checkmark.shield.fill", title: "Проверка сметы", text: "Фото сметы подрядчика → где завышено, переплата и что забыли.", accent: Theme.sky, badge: "НОВОЕ", palette: .violet)
                }
                NavigationLink { ReceiptScanView() } label: {
                    HomeToolRow(icon: "receipt.fill", title: "Чек → в бюджет", text: "Фото чека — сумма сама в траты объекта, перерасход виден сразу.", accent: Color.orange, badge: "НОВОЕ", palette: .orange)
                }
                // Кино‑рендер отдельной строкой: в карусели его не находили. Открывает витрину — пример видео, кадры, шаги и цена.
                Button { watch = ShowcaseStart(item: "walk") } label: {
                    HomeToolRow(icon: "film.stack", title: "Видеоролик прогулки", text: "Видео‑рендер вашего ремонта, как в кино: пример ролика и кадров, как снять своё и сколько стоит.", accent: Theme.assistant, badge: "НОВОЕ", palette: .violet)
                }
                NavigationLink { IdeasGalleryView() } label: {
                    HomeToolRow(icon: "photo.on.rectangle.angled", title: "Галерея идей", text: "Фотореалистичные кадры и стили — «Сделать так у себя» по фото комнаты.", accent: Theme.assistant, palette: .pink, last: true)
                }
            }
            .buttonStyle(HomeRowPressStyle())
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .softCard()
        }
    }

    private var calculationsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                HomeSectionHeader(eyebrow: "Недавнее", title: "Мои расчёты")
                Spacer()
                NavigationLink("Все") { CalculationHistoryView() }.font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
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

/// Карточка ленты «Недавние»: картинка сверху (обложка прогулки, иллюстрация дизайна или рендер), подпись снизу.
enum HomeRecent: Identifiable {
    case smeta(String)
    case plan(FloorPlan)
    case walk(PhotoTourStore.SavedWalk)
    case house(HouseScanUploader.Remote)

    var id: String {
        switch self {
        case .smeta: return "smeta"
        case .plan(let plan): return "plan-" + plan.id.uuidString
        case .walk(let walk): return "walk-" + walk.key
        case .house: return "house"
        }
    }
}

struct HomeRecentCard: View {
    let title: String
    let subtitle: String
    let symbol: String
    let palette: IconPalette
    var roomPalette: [String]? = nil
    var walk: PhotoTourStore.SavedWalk? = nil
    var pines = false
    /// Комната: на обложке её рендер, а если его ещё нет — её же план (не пример).
    var plan: FloorPlan? = nil
    @State private var cover: UIImage?
    @State private var render: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            media
                .frame(width: 236, height: 148)
                .clipped()
                .overlay(alignment: .topLeading) { GradientIconTile(symbol, palette: palette, size: 38).padding(10) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).lineLimit(1)
                Text(subtitle.tr).font(.captionSmall).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(width: 236, alignment: .leading)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .softCard()
        .task { if let walk, cover == nil { cover = await PhotoTourStore.cover(walk) } }
        .task(id: plan.map(ObjectModelSnapshot.key)) {
            guard let plan else { return }
            if let found = await ObjectVisuals.latestRender(object: nil, plans: [plan]) { render = found }
            else { render = ObjectModelSnapshot.cached(plan) }
        }
    }

    @ViewBuilder private var media: some View {
        if let cover {
            Image(uiImage: cover).resizable().scaledToFill()
        } else if let render {
            Image(uiImage: render).resizable().scaledToFill()
        } else if let plan {
            FloorPlanCanvas(plan: plan, proposal: plan.proposals.last, showDimensions: false, compact: true)
                .padding(.top, 34).padding(.horizontal, 10).padding(.bottom, 8)
                .background(Color(red: 0.984, green: 0.984, blue: 0.988))
        } else if pines {
            Image("DemoPinesHero").resizable().scaledToFill()
        } else if let roomPalette {
            StyleRoomIllustration(palette: roomPalette)
        } else {
            ZStack {
                palette.gradient.opacity(0.22)
                Image(systemName: symbol).font(.system(size: 54, weight: .semibold)).foregroundStyle(palette.gradient).opacity(0.5)
            }
        }
    }
}

/// Метка примера на герое: «бесплатно» на стеклянной капсуле.
private struct PinesBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "gift.fill").font(.caption.weight(.bold))
            Text("Бесплатно").font(.caption.weight(.bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .glassSurface(in: Capsule(), tone: .photo)
    }
}

/// Смета примера «Дом в соснах»: итог и разделы под ключ — живые полосы, сумма «набегает».
struct PinesEstimateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var shown = false
    private let facts = ReelFacts.pineHouse(AppLanguage.isRussian ? .ru : .en)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HeroImageCard(image: Image("DemoPinesHero"), title: "Дом в соснах", subtitle: "2 этажа · 19 комнат · 432 м² · смета 31,4 млн ₽", tag: "Пример", height: 220)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Смета под ключ").captionStyle()
                        Text(CalculationEngine.money(shown ? (facts.estimateTotal ?? 0) : 0))
                            .font(.system(size: 38, weight: .heavy)).monospacedDigit().tracking(-1)
                            .foregroundStyle(Theme.ink)
                            .contentTransition(.numericText(value: shown ? (facts.estimateTotal ?? 0) : 0))
                    }
                    VStack(spacing: 14) {
                        ForEach(Array(facts.sections.enumerated()), id: \.offset) { index, section in
                            sectionRow(section, index: index)
                        }
                    }
                    .padding(16)
                    .softCard()
                    InfoNote(text: "Это пример: цены — по рынку, разделы — как в полной смете дома. Свою смету посчитаете по своему проекту.")
                    Button {
                        Haptics.tap()
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { AssistantBus.shared.openStudio(demo: true, mode: .inside) }
                    } label: {
                        SecondaryActionLabel(title: "Открыть дом в 3D", icon: "cube")
                    }
                    .buttonStyle(PremiumPressStyle())
                }
                .padding(20)
            }
            .screenBackground()
            .navigationTitle("Смета примера").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .onAppear { withAnimation(.spring(response: 0.9, dampingFraction: 0.9).delay(0.2)) { shown = true } }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func sectionRow(_ section: ReelFacts.Section, index: Int) -> some View {
        let total = max(1, facts.estimateTotal ?? 1)
        let share = section.amount / total
        let palette = IconPalette.cycle(index)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(section.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Text(CalculationEngine.money(section.amount)).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.panelRaised)
                    Capsule().fill(palette.gradient).frame(width: geo.size.width * (shown ? share : 0))
                        .animation(.spring(response: 0.7, dampingFraction: 0.85).delay(0.08 * Double(index)), value: shown)
                }
            }
            .frame(height: 8)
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
            Text(eyebrow.tr.uppercased()).font(.caption.weight(.heavy)).tracking(1).foregroundStyle(Theme.accent)
            Text(title.tr).sectionTitleStyle()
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
    /// Палитра объёмной плитки; без неё — плитка цвета `accent`.
    var palette: IconPalette? = nil
    var last = false

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if let palette {
                GradientIconTile(icon, palette: palette, size: 44)
                    .tileFeatured(badge != nil)
            } else {
                Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 44, height: 44)
                    .background(accent.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.85)
                    if let badge {
                        TileBadge(badge)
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
            if !last { Rectangle().fill(Theme.stroke).frame(height: 0.5).padding(.leading, 72) }
        }
    }
}

/// Нажатие на строку списка: лёгкая подсветка, как в системных списках.
struct HomeRowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .environment(\.tilePressed, configuration.isPressed)
            .background(configuration.isPressed ? Theme.panelRaised.opacity(0.6) : Color.clear)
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
            Button(action: onClose) { Image(systemName: "xmark").foregroundStyle(Theme.muted).padding(4).tapArea(10) }.accessibilityLabel("Скрыть")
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
            ProgressView(value: progress).tint(Theme.mint)
            HStack(spacing: 7) {
                Circle().fill(Theme.mint).frame(width: 7, height: 7)
                Text(next.map { "Этап: \(stage) · далее: \($0)" } ?? "Все этапы закрыты").font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
            }
            if planned > 0 {
                HStack {
                    Text("Бюджет \(CalculationEngine.money(planned))").font(.caption).foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Text("потрачено \(CalculationEngine.money(actual))").font(.caption.weight(actual > planned ? .bold : .regular))
                        .foregroundStyle(actual > planned ? Color(red: 1, green: 0.78, blue: 0.78) : .white.opacity(0.75))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.card + 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card + 2, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
        .shadow(color: Theme.accent.opacity(0.28), radius: 20, y: 12)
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
    private var stages: [String] { store.objectKind.stages(keeping: store.passport.stage) }
    /// Объект в совместном доступе: паспорт, чек‑листы и дневник уходят участникам через сервер.
    private var shared: Bool { store.activeProjectID.flatMap { ObjectSync.code($0) } != nil }
    var body: some View {
        Form {
            Section("Объект") {
                TextField("Название объекта", text: $store.passport.name)
                TextField("Площадь, м²", text: $store.passport.area).keyboardType(.decimalPad)
                Picker("Текущий этап", selection: $store.passport.stage) { ForEach(stages, id: \.self) { Text($0.tr).tag($0) } }
            }
            PassportAddressSection()
            ObjectKindPassportSection()
            Section("Заметка") { TextEditor(text: $store.passport.notes).frame(minHeight: 110) }
            Section("Рабочие инструменты") {
                NavigationLink { ChecklistView() } label: { Label("Чек‑листы контроля", systemImage: "checklist") }
                NavigationLink { ProjectBudgetTrackerView() } label: { Label("Бюджет по этапам", systemImage: "rublesign.circle") }
                NavigationLink { ConstructionDiaryView() } label: { Label("Журнал решений", systemImage: "book.closed") }
            }
            Section {
                Text((shared ? "Совместный доступ включён: паспорт, чек‑листы и дневник видят участники объекта через сервер приложения. Фото остаются на этом iPhone."
                             : "Паспорт, чек-листы и дневник хранятся только на этом iPhone.").tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }.scrollContentBackground(.hidden).background { MeshBackground() }.navigationTitle("Паспорт объекта").helperScreen("Паспорт объекта")
    }
}

/// Подсказки адреса от Apple Карт (на iPhone, без ключей): до 5 вариантов, ближе к городу пользователя.
@MainActor final class AddressCompleter: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    private var completer: MKLocalSearchCompleter?

    func update(_ query: String, near center: CLLocationCoordinate2D?) {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 3 else { clear(); return }
        let completer = self.completer ?? makeCompleter()
        if let center { completer.region = MKCoordinateRegion(center: center, latitudinalMeters: 80_000, longitudinalMeters: 80_000) }
        completer.queryFragment = clean
    }

    func clear() {
        completer?.cancel()
        results = []
    }

    private func makeCompleter() -> MKLocalSearchCompleter {
        let completer = MKLocalSearchCompleter()
        completer.resultTypes = .address
        completer.delegate = self
        self.completer = completer
        return completer
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let found = Array(completer.results.prefix(5))
        Task { @MainActor in self.results = found }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.results = [] }
    }
}

/// Адрес объекта: подсказки при вводе, точка на карте (для погоды и маршрута), «Маршрут» и «Отправить адрес».
private struct PassportAddressSection: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL
    @StateObject private var completer = AddressCompleter()
    @FocusState private var focused: Bool
    @State private var resolving = false
    @State private var notFound = false
    /// Адрес, к которому найдена точка: пока текст тот же, координаты верны.
    @State private var located: String?

    private var address: String { store.passport.address.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var coordinate: CLLocationCoordinate2D? {
        guard let lat = store.passport.latitude, let lon = store.passport.longitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
    private var regionCenter: CLLocationCoordinate2D? {
        guard let lat = store.userRegion?.latitude, let lon = store.userRegion?.longitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var body: some View {
        Section {
            TextField("Начните вводить адрес", text: $store.passport.address)
                .focused($focused)
                .textContentType(.fullStreetAddress)
                .submitLabel(.done)
                .onChange(of: store.passport.address) { _, text in edited(text) }
                // Ушли из поля, не выбрав подсказку, — ищем точку по набранному тексту.
                .onChange(of: focused) { _, now in
                    if !now, located != store.passport.address { Task { await locateTyped() } }
                }
            if focused {
                ForEach(completer.results, id: \.self) { result in
                    Button { pick(result) } label: { suggestion(result) }
                }
            }
            if resolving { ProgressView().frame(maxWidth: .infinity) }
            if notFound {
                Label("Адрес не найден — проверьте написание", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.danger)
            }
            if !address.isEmpty {
                routeMenu
                ShareLink(item: shareText) { Label("Отправить адрес", systemImage: "square.and.arrow.up") }
            }
        } header: {
            Text("Адрес объекта")
        }
    }

    private func suggestion(_ result: MKLocalSearchCompletion) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "mappin.circle.fill").foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title).font(.subheadline).foregroundStyle(Theme.ink)
                if !result.subtitle.isEmpty { Text(result.subtitle).font(.caption).foregroundStyle(Theme.muted) }
            }
        }
    }

    private var routeMenu: some View {
        Menu {
            Button { open(appleRoute) } label: { Label("Apple Карты", systemImage: "map") }
            Button { open(yandexRoute) } label: { Label("Яндекс Карты", systemImage: "map") }
            Button { open(twoGisRoute) } label: { Label("2ГИС", systemImage: "map") }
        } label: {
            Label("Маршрут", systemImage: "arrow.triangle.turn.up.right.diamond")
        }
    }

    // MARK: Ссылки: по точке, если она есть, иначе — поиск по тексту адреса.

    private static func number(_ value: Double) -> String { String(format: "%.6f", value) }

    private static func query(_ text: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private static func pathPart(_ text: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private var appleRoute: URL? {
        if let c = coordinate { return URL(string: "https://maps.apple.com/?daddr=\(Self.number(c.latitude)),\(Self.number(c.longitude))&dirflg=d") }
        return URL(string: "https://maps.apple.com/?daddr=\(Self.query(address))&dirflg=d")
    }

    private var yandexRoute: URL? {
        if let c = coordinate { return URL(string: "https://yandex.ru/maps/?rtext=~\(Self.number(c.latitude)),\(Self.number(c.longitude))&rtt=auto") }
        return URL(string: "https://yandex.ru/maps/?text=\(Self.query(address))")
    }

    private var twoGisRoute: URL? {
        if let c = coordinate { return URL(string: "https://2gis.ru/routeSearch/rsType/car/to/\(Self.number(c.longitude)),\(Self.number(c.latitude))") }
        return URL(string: "https://2gis.ru/search/\(Self.pathPart(address))")
    }

    private var shareText: String {
        let link: String
        if let c = coordinate {
            link = "https://maps.apple.com/?ll=\(Self.number(c.latitude)),\(Self.number(c.longitude))&q=\(Self.query(store.projectDisplayName))"
        } else {
            link = "https://maps.apple.com/?q=\(Self.query(address))"
        }
        return String(format: "Адрес объекта: %@".tr, address) + "\n" + link
    }

    private func open(_ url: URL?) {
        guard let url else { return }
        Haptics.tap()
        openURL(url)
    }

    // MARK: Поиск точки

    /// Правка рукой: подсказки по новому тексту, старая точка больше не соответствует адресу.
    private func edited(_ text: String) {
        guard focused else { return }
        notFound = false
        if text != located, store.passport.latitude != nil {
            store.passport.latitude = nil
            store.passport.longitude = nil
        }
        completer.update(text, near: regionCenter)
    }

    private func pick(_ result: MKLocalSearchCompletion) {
        let full = result.subtitle.isEmpty ? result.title : result.title + ", " + result.subtitle
        located = full
        store.passport.address = full
        focused = false
        completer.clear()
        Haptics.selection()
        Task { await locate(MKLocalSearch.Request(completion: result), text: full) }
    }

    /// Ищем точку по набранному адресу (без выбранной подсказки).
    private func locateTyped() async {
        completer.clear()
        let text = address
        guard !text.isEmpty, coordinate == nil, !resolving else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.resultTypes = .address
        if let center = regionCenter { request.region = MKCoordinateRegion(center: center, latitudinalMeters: 200_000, longitudinalMeters: 200_000) }
        await locate(request, text: store.passport.address)
    }

    private func locate(_ request: MKLocalSearch.Request, text: String) async {
        resolving = true
        defer { resolving = false }
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else {
            notFound = store.passport.address == text
            return
        }
        // Пока искали, адрес могли поменять — точку не ставим.
        guard store.passport.address == text else { return }
        let point = item.placemark.coordinate
        located = text
        notFound = false
        store.passport.latitude = point.latitude
        store.passport.longitude = point.longitude
    }
}

/// Чек‑листы контроля: пункты по типу объекта (дом — участок и фундамент, квартира — УК, соседи и согласования).
struct ChecklistView: View {
    @EnvironmentObject private var store: AppStore
    private var groups: [ControlChecklistGroup] { store.objectKind.checklist }
    private var allIDs: [String] { groups.flatMap { $0.items.map(\.key) } }
    var done: Int { allIDs.filter { store.checklistDone.contains($0) }.count }
    /// Часы шумных работ по закону Москвы № 42 показываем только для Москвы.
    private var inMoscow: Bool {
        let text = (store.userRegion?.city ?? "") + " " + store.passport.address
        return text.contains("Москва") || text.localizedCaseInsensitiveContains("Moscow")
    }
    var body: some View {
        List {
            Section { VStack(alignment: .leading, spacing: 8) { Text("\(done) из \(allIDs.count) пунктов").font(.title3.bold()); ProgressView(value: Double(done), total: Double(max(1, allIDs.count))).tint(Theme.orange) }.padding(.vertical, 4) }
            ForEach(groups, id: \.title) { group in
                Section(group.title.tr) {
                    ForEach(group.items, id: \.key) { item in row(item) }
                }
            }
            Section { Text("Это личный список контроля. Он не заменяет проект, технадзор и условия договора.").font(.footnote).foregroundStyle(Theme.muted) }
        }.scrollContentBackground(.hidden).background { MeshBackground() }.navigationTitle("Чек‑листы контроля").helperScreen("Чек-листы")
    }

    private func row(_ item: ControlChecklistItem) -> some View {
        let checked = store.checklistDone.contains(item.key)
        return Button { Haptics.tap(); store.toggleChecklist(item.key) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(checked ? Theme.orange : Theme.muted)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title.tr).foregroundStyle(checked ? Theme.muted : Theme.ink).strikethrough(checked, color: Theme.muted)
                    if item.isNoiseRule {
                        Text("Проверьте правила вашего региона").font(.caption).foregroundStyle(Theme.muted)
                        if inMoscow {
                            Text("В Москве шумный ремонт — 9:00–19:00 с перерывом 13:00–15:00, в воскресенье и праздники — нельзя (закон № 42).")
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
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
                else {
                    ForEach(store.diary) { item in
                        VStack(alignment: .leading, spacing: 6) { Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Theme.orange); Text(item.text).textSelection(.enabled) }
                            .swipeActions { Button(role: .destructive) { delete(item.id) } label: { Label("Удалить", systemImage: "trash") } }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background { MeshBackground() }.navigationTitle("Журнал решений").helperScreen("Журнал решений")
        .toolbar { if !store.diary.isEmpty { ShareLink(item: diaryText) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Поделиться") } }
    }
    private var diaryText: String {
        (["Журнал решений · \(store.projectDisplayName)", ""] + store.diary.map { "\($0.date.formatted(date: .numeric, time: .shortened)) — \($0.text)" } + ["", Brand.shareFooter]).joined(separator: "\n")
    }

    /// Удалить запись и 5 секунд дать «Отменить» — она вернётся на своё место.
    private func delete(_ id: UUID) {
        guard let index = store.diary.firstIndex(where: { $0.id == id }) else { return }
        let object = store.activeProjectID
        let removed = store.diary[index]
        withAnimation(.snappy) { _ = store.diary.remove(at: index) }
        UndoCenter.shared.offer("Запись удалена".tr) {
            guard store.activeProjectID == object, !store.diary.contains(where: { $0.id == removed.id }) else { return }
            withAnimation(.snappy) { store.diary.insert(removed, at: min(index, store.diary.count)) }
        }
    }
}
struct AboutAppView: View {
    var body: some View {
        List {
            Section { Text(Brand.name).font(.title2.bold()); Text(Brand.tagline) }
            Section("Ваши данные") {
                Text("Расчёты, сметы, объекты, планировки, фото и журнал хранятся на вашем iPhone. Удаление приложения удаляет их.")
                Text("Если включить «Совместный доступ» для объекта, его паспорт, задачи, бюджет, чек‑листы и журнал (без фото) передаются участникам через сервер приложения.")
                Text("Контакты мастеров и магазинов хранятся только на этом iPhone. Удалить их все можно в «Профиль → Мои мастера и магазины».")
                Text("Город нужен, чтобы подставлять рыночные цены вашего региона. Определяется по геопозиции только с вашего разрешения или выбирается вручную; точные координаты не сохраняются.")
                Text("Камера используется для AR‑замеров, скана помещения и съёмки. Фото уходит на сервер ИИ только после нажатия кнопки — для одного ответа или одной картинки.")
                Text("Вопросы ИИ‑помощнику и прикреплённые фото передаются через сервер приложения поставщику модели только для ответа.")
                Text("Анонимные технические события (открытие экранов, ошибки) помогают нам исправлять проблемы и не содержат личных данных.")
            }.font(.footnote)
            Section { Text("Версия \(Brand.appVersion)").foregroundStyle(Theme.muted) }
        }.scrollContentBackground(.hidden).background { MeshBackground() }.navigationTitle("О приложении").helperScreen("О приложении")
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
            SmetaSiriTipCard()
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
        }.padding(20) }.background { MeshBackground() }.navigationTitle("Мой проект").helperScreen("Мой проект").navigationBarTitleDisplayMode(.inline)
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
            Section("Дорожная карта") { ForEach(rows: $store.milestones) { $milestone in
                Button { Haptics.tap(); withAnimation(.snappy) { milestone.completed.toggle() } } label: { HStack(spacing: 14) { Image(systemName: milestone.completed ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(milestone.completed ? Theme.orange : Theme.muted); VStack(alignment: .leading, spacing: 4) { Text(milestone.title.tr).foregroundStyle(Theme.ink); Text(milestone.subtitle.tr).font(.caption).foregroundStyle(Theme.muted) }; Spacer() }.contentShape(Rectangle()) }.buttonStyle(.plain)
            } }
        }.scrollContentBackground(.hidden).background { MeshBackground() }.navigationTitle("План стройки").helperScreen("План стройки")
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
                ForEach(store.budgetItems) { item in budgetRow(item) }
                    .onDelete { offsets in delete(offsets.compactMap { store.budgetItems.indices.contains($0) ? store.budgetItems[$0].id : nil }) }
                HStack {
                    TextField("Новая статья, например «Забор»", text: $newTitle)
                    Button { addItem() } label: { Image(systemName: "plus.circle.fill").accessibilityLabel("Добавить").font(.title3).tapArea(10) }.disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section {
                Text("Совет: в смете нажмите «В бюджет объекта» — плановые суммы заполнятся автоматически.").font(.footnote).foregroundStyle(Theme.muted)
                Text((shared ? "Совместный доступ включён: бюджет, включая фактические суммы, видят участники объекта."
                             : "Суммы бюджета хранятся на этом iPhone.").tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .scrollContentBackground(.hidden).background { MeshBackground() }.navigationTitle("Бюджет").helperScreen("Бюджет")
        .scrollDismissesKeyboard(.interactively)
    }

    private var shared: Bool { store.activeProjectID.flatMap { ObjectSync.code($0) } != nil }
    /// Встроенные статьи переводим, названия пользователя показываем как есть.
    private static let builtInTitles = Set(ProjectKind.allCases.flatMap(\.budgetTitles))
    private func displayTitle(_ item: ProjectBudgetItem) -> String {
        Self.builtInTitles.contains(item.title) ? item.title.tr : item.title
    }

    /// Строка статьи читает и пишет данные по id: после удаления или синхронизации старый индекс не уронит приложение.
    private func budgetRow(_ item: ProjectBudgetItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: binding(item.id, \.included, fallback: false)) { Text(displayTitle(item)) }
            if item.included {
                HStack {
                    budgetField(String(format: "План, %@".tr, CalculationEngine.currencySymbol), id: item.id, keyPath: \.planned)
                    budgetField(String(format: "Факт, %@".tr, CalculationEngine.currencySymbol), id: item.id, keyPath: \.actual)
                }
                if item.actual > item.planned && item.planned > 0 {
                    Text("Перерасход \(CalculationEngine.money(item.actual - item.planned))").font(.caption).foregroundStyle(Theme.danger)
                }
            }
        }
    }

    private func binding<Value>(_ id: String, _ keyPath: WritableKeyPath<ProjectBudgetItem, Value>, fallback: Value) -> Binding<Value> {
        Binding(
            get: { store.budgetItems.first(where: { $0.id == id })?[keyPath: keyPath] ?? fallback },
            set: { value in
                guard let index = store.budgetItems.firstIndex(where: { $0.id == id }) else { return }
                store.budgetItems[index][keyPath: keyPath] = value
            })
    }

    private func addItem() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        store.budgetItems.append(ProjectBudgetItem(id: "budget-\(UUID().uuidString)", title: title))
        newTitle = ""
        Haptics.success()
    }

    /// Удалить статьи и 5 секунд дать «Отменить»: статьи с суммами вернутся на свои места.
    private func delete(_ ids: [String]) {
        let removed = store.budgetItems.enumerated().filter { ids.contains($0.element.id) }.map { (index: $0.offset, item: $0.element) }
        guard !removed.isEmpty else { return }
        let object = store.activeProjectID
        withAnimation(.snappy) { store.budgetItems.removeAll { ids.contains($0.id) } }
        UndoCenter.shared.offer("Статья удалена".tr) {
            guard store.activeProjectID == object else { return }
            withAnimation(.snappy) {
                for entry in removed where !store.budgetItems.contains(where: { $0.id == entry.item.id }) {
                    store.budgetItems.insert(entry.item, at: min(entry.index, store.budgetItems.count))
                }
            }
        }
    }

    /// Целые рубли: разделители групп («12,500», «12.500» в английском и испанском) — не дробная часть; не больше 12 цифр.
    /// Whole rubles only: avoids the broken decimal-comma editing of the previous version.
    private func budgetField(_ title: String, id: String, keyPath: WritableKeyPath<ProjectBudgetItem, Double>) -> some View {
        TextField(title, text: Binding(
            get: {
                guard let value = store.budgetItems.first(where: { $0.id == id })?[keyPath: keyPath] else { return "" }
                return value == 0 ? "" : CalculationEngine.format(value.rounded())
            },
            set: { text in
                guard let index = store.budgetItems.firstIndex(where: { $0.id == id }) else { return }
                store.budgetItems[index][keyPath: keyPath] = Double(String(text.filter { $0.isASCII && $0.isNumber }.prefix(12))) ?? 0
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
        }.background { MeshBackground() }.navigationTitle("Фото‑дневник").helperScreen("Фото‑дневник").navigationBarTitleDisplayMode(.inline)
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

/// Главная: крупная карточка «Макет дома снаружи» с живой анимацией и описанием под ней.
struct HouseScanHomeCard: View {
    var paused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                PinesHeroVisual(paused: paused, focus: UnitPoint(x: 0.5, y: 0.45)).frame(height: 200)
                HouseScanSweep(paused: paused)
                TileBadge("НОВОЕ", size: 11)
                    .padding(14)
            }
            .frame(height: 200)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.card, topTrailingRadius: Theme.Radius.card, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    GradientIconTile("house.lodge.fill", palette: .green, size: 40)
                        .tileFeatured()
                    Text("Макет дома снаружи").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                    Spacer()
                    Image(systemName: "arrow.right").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(Theme.accentGradient, in: Circle())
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
        .softCard()
    }
}

/// Луч «сканера» поверх рендера дома: светлая полоса проходит сверху вниз, точки обмера загораются.
private struct HouseScanSweep: View {
    var paused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: paused || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let phase = t.truncatingRemainder(dividingBy: 4.0) / 4.0
            GeometryReader { geo in
                let y = geo.size.height * phase
                ZStack(alignment: .topLeading) {
                    LinearGradient(colors: [Theme.mint.opacity(0), Theme.mint.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 60).offset(y: y - 60)
                    Rectangle().fill(Theme.mint).frame(height: 1.5).shadow(color: Theme.mint, radius: 6).offset(y: y)
                    ForEach(0..<5, id: \.self) { i in
                        let px = geo.size.width * [0.22, 0.38, 0.55, 0.7, 0.84][i]
                        let py = geo.size.height * [0.52, 0.4, 0.46, 0.38, 0.56][i]
                        Circle().fill(.white).frame(width: 6, height: 6)
                            .overlay(Circle().strokeBorder(Theme.mint, lineWidth: 2).frame(width: 14, height: 14))
                            .position(x: px, y: py)
                            .opacity(y > py ? 1 : 0)
                    }
                }
            }
            .opacity(reduceMotion ? 0 : 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
        // Пример — весь «Дом в соснах»: прогулка идёт по обоим этажам, через проём лестницы.
        return HomeLiveWalk(apartment: DemoContent.villa(), plan: nil, isDemo: true)
    }
}

struct HomeShowcaseCarousel: View {
    enum Slide: Int, CaseIterable, Identifiable, Hashable {
        case house, cinema, live360, studio, design, finish, documents, capture, count
        var id: Int { rawValue }
        var kicker: String {
            switch self {
            case .cinema: "КИНО‑ПРОГУЛКА"
            case .live360: "ЖИВОЙ РЕНДЕР 360°"
            case .studio: "3D‑СТУДИЯ НА ВЕСЬ ЭКРАН"
            case .house: "МАКЕТ ДОМА СНАРУЖИ"
            case .design: "ДИЗАЙН ПО ФОТО"
            case .finish: "ПРИМЕРКА ОТДЕЛКИ"
            case .documents: "СМЕТА ПО ДОКУМЕНТАМ"
            case .capture: "СКАН ПРЕДМЕТОВ И УЧАСТКА"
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
            .frame(height: 318)
            .padding(.horizontal, -inset)
            HStack(spacing: 6) {
                ForEach(Slide.allCases) { slide in
                    Capsule()
                        .fill(slide.rawValue == index ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.muted.opacity(0.3)))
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
        case .cinema: PinesHeroVisual(paused: !active, focus: UnitPoint(x: 0.4, y: 0.55))
        case .live360: PinesHeroVisual(paused: !active, focus: UnitPoint(x: 0.7, y: 0.45))
        case .studio: FeatureScene(kind: .design, paused: !active, fps: 15)
        case .house: PinesHeroVisual(paused: !active, focus: UnitPoint(x: 0.55, y: 0.5))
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
        return VStack(alignment: .leading, spacing: 0) {
            visual(slide, active: active).accessibilityHidden(true)
                .frame(height: 176)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 6) {
                        HeroTag(title: slide.kicker)
                        if isDemo { DemoBadge() }
                    }
                    .padding(12)
                }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(slide.title.tr).font(.headline.weight(.heavy)).tracking(-0.3).foregroundStyle(Theme.ink)
                        .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                    Text(caption.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: slide.icon).font(.title2).foregroundStyle(Theme.accent)
                    .symbolEffect(.bounce, value: active)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 290)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card + 2, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card + 2, style: .continuous))
        .shadow(color: Theme.cardShadowTight, radius: 1, y: 1)
        .shadow(color: Theme.cardShadow, radius: 14, y: 8)
    }
}
