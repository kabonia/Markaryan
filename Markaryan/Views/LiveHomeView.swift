import SwiftUI
import UIKit

/// Вкладка «Дом», вариант A «ваш рендер оживает»: объект и его переключатель, «День / Вечер», поиск;
/// герой — свежий рендер объекта с ярлыками комнат и их статусами; цифры проекта; три большие кнопки;
/// одно дело «Сейчас»; «Новый проект». Аватар и баланс — в панели вкладки (оболочка), здесь их нет.
struct LiveHomeView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var helper = HelperCenter.shared
    @ObservedObject private var smeta = DocEstimateCenter.shared
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var appearance = AppearanceCenter.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Функция витрины — открывается тем же пультом, что у каталога, поиска и помощника.
    @State private var launch: ShowcaseItem? = nil
    @State private var watch: ShowcaseStart? = nil
    /// Картинка героя: рендер → 3D‑модель → план (nil — ещё грузится).
    @State private var visual: ObjectHeroVisual? = nil
    /// Прогулка по своему объекту.
    @State private var liveWalk: HomeLiveWalk? = nil
    @State private var showPinesEstimate = false
    @State private var showStart = false
    @State private var showTasks = false
    @State private var showCatalog = false
    @State private var newObject = false
    @State private var newName = ""
    @State private var unsentScans = 0
    @State private var visible = true

    /// Что открыть кнопкой «Сейчас».
    private enum NowAction {
        case tasks, start, scan
        case feature(String)
        case tab(Int)
    }

    /// Самая свежая комната — с неё 3D и прогулка.
    private var latestPlan: FloorPlan? {
        store.floorPlans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
    }

    /// Герой перерисовывается при смене объекта и правке комнат (концепции, мебель).
    private var heroKey: String {
        (store.activeProjectID?.uuidString ?? "-") + "|" + store.floorPlans.map(ObjectModelSnapshot.key).joined(separator: ",")
    }

    /// Пустой объект: ни комнат, ни задач, ни бюджета, ни фото, ни закрытых этапов.
    private var isBlank: Bool {
        store.floorPlans.isEmpty && store.projectTasks.isEmpty && store.budgetPlanned <= 0 && store.budgetActual <= 0
            && store.projectPhotos.isEmpty && !store.milestones.contains(where: \.completed)
    }

    private var heroHeight: CGFloat { sizeClass == .regular ? 380 : 300 }

    var body: some View {
        let blank = isBlank
        let now = nowStep(blank: blank)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    searchRow
                }
                .wowRise(index: 0, key: "liveHome")

                heroSection.wowRise(index: 1, key: "liveHome")

                if showMetrics { metrics.wowRise(index: 2, key: "liveHome") }

                bigActions(blank: blank).wowRise(index: 3, key: "liveHome")

                LiveHomeNowCard(item: now.item) { run(now.action) }
                    .wowRise(index: 4, key: "liveHome")

                // Скан дома, который не дошёл до сервера (оборвалась связь) — напоминаем и продолжаем загрузку.
                if unsentScans > 0 { unsentBanner }
                if let alert = store.priceAlert { PriceAlertBanner(text: alert) { store.priceAlert = nil } }

                newProjectSection.wowRise(index: 5, key: "liveHome")
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .tileScope("liveHome")
            .readableWidth()
        }
        .screenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Главная")
        .featureIntro(.home)
        .refreshable { await store.refreshPriceBook(silent: true) }
        .task {
            unsentScans = HouseScanStore.pending().count
            await Task.detached(priority: .background) { HouseScanStore.cleanupUploaded() }.value
        }
        .task(id: heroKey) { await loadHero() }
        .onChange(of: store.activeProjectID) { _, _ in visual = nil }
        .navigationDestination(isPresented: $showTasks) { ProjectTasksView() }
        .navigationDestination(isPresented: $showCatalog) { AllFeaturesView() }
        .modifier(FeatureLauncher(open: $launch, watch: $watch))
        // «Открой 3D‑студию», ссылка feature/<id> — помощник просит открыть функцию: тот же пульт.
        .onChange(of: helper.pendingFeature) { _, id in openPending(id) }
        .onAppear {
            visible = true
            openPending(helper.pendingFeature)
        }
        .onDisappear { visible = false }
        // Удалили объект, комнату или файл — герой и напоминание о скане перечитываются сразу.
        .onReceive(NotificationCenter.default.publisher(for: DataDeletion.changed)) { _ in
            unsentScans = HouseScanStore.pending().count
            Task { await loadHero() }
        }
        .sheet(isPresented: $showStart) {
            ProjectStartSheet { id in startPath(id) }
        }
        .sheet(isPresented: $showPinesEstimate) {
            PinesEstimateSheet()
        }
        .fullScreenCover(item: $liveWalk) { walk in
            if let plan = walk.plan { WalkthroughView(plan: plan) } else { WalkHouseView.any(walk.apartment) }
        }
        .alert("Новый объект", isPresented: $newObject) {
            TextField("Например, дача", text: $newName)
            Button("Создать") { store.createProject(name: newName, address: ""); newName = "" }
            Button("Отмена", role: .cancel) { newName = "" }
        } message: {
            Text("Всё, что вы сделаете дальше, сохранится в этот объект.")
        }
    }

    // MARK: Шапка: объект и переключатель, город, «День / Вечер», поиск

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                projectMenu
                cityButton
            }
            Spacer(minLength: 8)
            DayEveningChip()
        }
    }

    private var projectMenu: some View {
        Menu {
            Button { store.workWithoutObject() } label: {
                Label("Без объекта", systemImage: store.inObject ? "tray" : "checkmark")
            }
            ForEach(store.objects) { object in
                Button { store.selectProject(object.id) } label: {
                    Label(objectTitle(object), systemImage: object.id == store.activeProjectID ? "checkmark" : "building.2")
                }
            }
            Divider()
            Button { newObject = true } label: { Label("Новый объект", systemImage: "plus") }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(store.inObject ? store.projectDisplayName : "Без объекта".tr)
                    .font(.title2.weight(.heavy)).tracking(-0.5)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2).minimumScaleFactor(0.8)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.muted)
            }
        }
        .accessibilityLabel(store.inObject ? String(format: "Объект: %@".tr, store.projectDisplayName) : "Работа без объекта".tr)
    }

    private func objectTitle(_ object: ProjectWorkspace) -> String {
        let name = object.passport.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == "Мой объект" ? "Мой объект".tr : name
    }

    private var cityButton: some View {
        Button { Haptics.tap(); store.showRegionPicker = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "mappin.and.ellipse").font(.caption.weight(.semibold))
                Text(store.projectCityOrNil ?? "Выбрать город".tr).font(.footnote.weight(.semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .foregroundStyle(Theme.muted)
        }
        .buttonStyle(.plain)
        // Город не выбран — не запасной город цен, а «Выбрать город».
        .accessibilityLabel(store.projectCityOrNil.map { String(format: "Город для цен: %@".tr, $0) } ?? "Выбрать город".tr)
    }

    /// Поиск по приложению (пустой запрос — функции списком) и каталог всех функций.
    private var searchRow: some View {
        HStack(spacing: 10) {
            NavigationLink { AppSearchView() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.subheadline.weight(.semibold))
                    Text("Поиск: функция, комната, смета").font(.subheadline).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .glassSurface(in: Capsule(), interactive: true)
            }
            .buttonStyle(PremiumPressStyle())
            .accessibilityLabel("Поиск по приложению")
            CircleGlassButton("square.grid.2x2", label: "Все функции") { showCatalog = true }
        }
    }

    // MARK: Герой «ваш рендер оживает»

    @ViewBuilder private var heroSection: some View {
        if let visual, visual.kind != .empty, let image = visual.image {
            let rooms = LiveHomeRooms.labels(plans: store.floorPlans, tasks: store.projectTasks)
            let hasPlan = latestPlan != nil
            LiveHomeHero(image: image, kind: visual.kind, rooms: rooms.shown, more: rooms.more,
                         evening: appearance.isEvening, minHeight: heroHeight,
                         symbol: hasPlan ? "cube.fill" : "figure.walk",
                         accessibility: hasPlan ? "Открыть 3D‑студию" : "Открыть прогулку") { openHero() }
        } else if visual == nil, latestPlan != nil {
            // Своя картинка ещё грузится — не мелькаем примером.
            SkeletonBlock(height: heroHeight, radius: Theme.Radius.hero)
        } else {
            LiveHomeHero(image: nil, kind: nil, rooms: LiveHomeRoomLabel.demo,
                         evening: appearance.isEvening, paused: !visible, minHeight: heroHeight,
                         symbol: "figure.walk", accessibility: "Дом в соснах — пример всех функций") { openHero() }
        }
    }

    /// Лучшее, что есть у объекта: рендер → 3D‑модель последней комнаты (снимок из кэша или рисуется вне главного
    /// потока, а пока — чертёж плана) → ничего (пример).
    private func loadHero() async {
        if let render = await ObjectVisuals.latestRender(object: store.activeProjectID, plans: store.floorPlans) {
            withAnimation(.easeInOut(duration: 0.3)) { visual = ObjectHeroVisual(image: render, kind: .render) }
            return
        }
        guard let plan = latestPlan else {
            withAnimation(.easeInOut(duration: 0.3)) { visual = ObjectHeroVisual(image: nil, kind: .empty) }
            return
        }
        if let cached = ObjectModelSnapshot.cached(plan) {
            visual = ObjectHeroVisual(image: cached, kind: .model)
            return
        }
        visual = ObjectHeroVisual(image: ObjectVisuals.planDrawing(plan), kind: .plan)
        let model = await Task.detached(priority: .utility) { ObjectModelSnapshot.make(plan) }.value
        guard !Task.isCancelled, let model else { return }
        withAnimation(.easeInOut(duration: 0.45)) { visual = ObjectHeroVisual(image: model, kind: .model) }
    }

    /// Герой: есть комната — 3D‑студия; нет — прогулка (пример).
    private func openHero() {
        if let plan = latestPlan { openStudio(plan) } else { open("walk") }
    }

    private func openStudio(_ plan: FloorPlan) {
        if let apartment = apartment(of: plan) {
            AssistantBus.shared.openStudio(apartmentID: apartment.id, mode: .inside)
        } else {
            AssistantBus.shared.openStudio(planID: plan.id, mode: .inside)
        }
    }

    private func apartment(of plan: FloorPlan) -> Apartment? {
        guard let id = plan.apartmentID else { return nil }
        return store.apartments.first { $0.id == id }
    }

    // MARK: Цифры проекта

    private var showMetrics: Bool {
        !store.floorPlans.isEmpty || store.budgetPlanned > 0 || store.budgetActual > 0
            || (CalculationEngine.parse(store.passport.area) ?? 0) > 0
    }

    private var metricItems: [LiveHomeMetric] {
        let plans = store.floorPlans
        var area = plans.reduce(0) { $0 + $1.area }
        if area < 0.5, let typed = CalculationEngine.parse(store.passport.area) { area = typed }
        let planned = store.budgetPlanned
        let spent = store.budgetActual
        return [
            LiveHomeMetric(id: "area", value: area >= 0.5 ? Units.area(area, digits: 0) : "—", title: "Площадь", tab: 2),
            LiveHomeMetric(id: "rooms", value: plans.isEmpty ? "—" : String(plans.count), title: "Комнаты", tab: 2),
            LiveHomeMetric(id: "budget", value: LiveHomeMoney.short(planned), title: "Бюджет", tab: 1),
            LiveHomeMetric(id: "spent", value: LiveHomeMoney.short(spent), title: "Потрачено",
                           alert: planned > 0 && spent > planned, tab: 1),
        ]
    }

    @ViewBuilder private var metrics: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: sizeClass == .regular ? 4 : 2)
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(metricItems) { metric in
                Button {
                    Haptics.tap()
                    if metric.tab == 1 { MoneyHubSection.spending.open(in: store) } else { store.tab = metric.tab }
                } label: { LiveHomeMetricTile(metric: metric) }
                    .buttonStyle(PremiumCardPressStyle())
            }
        }
    }

    // MARK: Три большие кнопки

    @ViewBuilder private func bigActions(blank: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            LiveHomeBigAction(title: "Прогулка", symbol: "figure.walk", palette: .blue) { openWalk() }
            LiveHomeBigAction(title: "3D", symbol: "cube.fill", palette: .violet) {
                if let plan = latestPlan { openStudio(plan) } else { AssistantBus.shared.openStudio(demo: true, mode: .inside) }
            }
            LiveHomeBigAction(title: "Смета", symbol: "rublesign", palette: .green) {
                if blank { showPinesEstimate = true } else { MoneyHubSection.estimate.open(in: store) }
            }
        }
    }

    /// Прогулка по своему объекту; комнат нет — пример.
    private func openWalk() {
        guard let plan = latestPlan else { open("walk"); return }
        if let apartment = apartment(of: plan) {
            liveWalk = HomeLiveWalk(apartment: apartment, plan: nil)
        } else {
            liveWalk = HomeLiveWalk(apartment: DemoContent.apartment(), plan: plan)
        }
    }

    // MARK: «Сейчас» — одно дело

    /// Ближайшая открытая задача со сроком → иначе пустой объект — начать проект → иначе следующий шаг пути проекта.
    private func nowStep(blank: Bool) -> (item: LiveHomeNowItem, action: NowAction) {
        let dated = store.projectTasks.filter { $0.status != .done && $0.dueDate != nil }
        if let task = dated.min(by: { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }), let due = task.dueDate {
            let overdue = due < Calendar.current.startOfDay(for: .now)
            let when = Calendar.current.isDateInToday(due) ? "Сегодня".tr.lowercased() : due.formatted(date: .abbreviated, time: .omitted)
            return (LiveHomeNowItem(symbol: "checklist", palette: .orange, title: task.title,
                                    subtitle: String(format: "Срок: %@".tr, when), alert: overdue, button: "Открыть"), .tasks)
        }
        if blank {
            return (LiveHomeNowItem(symbol: "sparkles", palette: .green, title: "Начать свой проект".tr,
                                    subtitle: "Выберите, что у вас. Дальше приложение поведёт по шагам.".tr, button: "Начать"), .start)
        }
        let done = ProjectPath.done(store: store, links: links, smeta: smeta)
        guard let step = ShowcaseStep.allCases.first(where: { !done.contains($0) }) else {
            return (LiveHomeNowItem(symbol: "checkmark.seal.fill", palette: .green, title: "Все 4 шага пройдены — объект под контролем".tr,
                                    subtitle: store.projectDisplayName, button: "Открыть проект"), .tab(3))
        }
        let title = String(format: "Шаг %lld · %@".tr, step.number, step.title.tr)
        switch step {
        case .measure:
            return (LiveHomeNowItem(symbol: "viewfinder", palette: .blue, title: "Снимите первую комнату".tr,
                                    subtitle: step.lead.tr, button: "Сканировать", buttonIcon: "viewfinder"), .scan)
        case .design:
            return (LiveHomeNowItem(symbol: "sparkles", palette: .violet, title: title,
                                    subtitle: step.lead.tr, button: "Дизайн комнаты"), .feature("roomDesign"))
        case .smeta:
            return (LiveHomeNowItem(symbol: "rublesign", palette: .green, title: title,
                                    subtitle: step.lead.tr, button: "Посчитать смету"), .tab(1))
        case .object:
            return (LiveHomeNowItem(symbol: "building.2.fill", palette: .amber, title: title,
                                    subtitle: step.lead.tr, button: "Открыть проект"), .tab(3))
        }
    }

    private func run(_ action: NowAction) {
        switch action {
        case .tasks: showTasks = true
        case .start: showStart = true
        case .scan: store.showRoomScan = true
        case .feature(let id): open(id)
        case .tab(let tab): if tab == 1 { MoneyHubSection.estimate.open(in: store) } else { store.tab = tab }
        }
    }

    // MARK: Новый проект

    private var newProjectSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader("Новый проект", actionTitle: "Все способы") { showCatalog = true }
            LazyVGrid(columns: AdaptiveGrid.quad, spacing: 10) {
                // Без лидара экран скана сам предложит контур камерой — как и раньше.
                IconTileButton("Скан лидаром", symbol: "viewfinder", palette: .blue, lead: "2 мин", caption: "точный план", featured: true) {
                    store.showRoomScan = true
                }
                .appearStagger(index: 0)
                NavigationLink { PhotoRoomView() } label: {
                    IconTileLabel(title: "Размеры по фото", symbol: "camera.aperture", palette: .pink, lead: "Без лидара", caption: "любой iPhone")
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
                IconTileButton("Шаблон", symbol: "square.grid.2x2.fill", palette: .green, lead: "Смета", caption: "по площади") {
                    open("fullEstimate")
                }
                .appearStagger(index: 3)
            }
        }
    }

    private var unsentBanner: some View {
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

    // MARK: Пульт функций

    /// Открыть функцию витрины по её id тем же пультом.
    private func open(_ id: String) {
        launch = ShowcaseItem.all.first { $0.id == id }
    }

    /// Путь из листа «С чего начнём?»: закрываем лист и открываем функцию.
    private func startPath(_ id: String) {
        showStart = false
        let item = ShowcaseItem.all.first { $0.id == id }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            launch = item
        }
    }

    private func openPending(_ id: String?) {
        guard let id, let item = ShowcaseItem.all.first(where: { $0.id == id }) else { return }
        helper.pendingFeature = nil
        launch = item
    }
}
