import SwiftUI
import UIKit

/// Вкладка «Дом» в стиле «Макет» — «Мои объекты»: карусель объектов с гипсовым макетом квартиры, путь из шести
/// этапов и «Дальше»; «Создать» (скан, план по фото, по размерам, дизайн по фото); «Попробуйте на примере»
/// («Дом в соснах»); «Идеи»; «Все возможности». Первый запуск — «Добро пожаловать» с крупными способами начать.
/// Аватар и баланс — в шапке вкладки (оболочка). Все прежние входы на месте: смета, траты, студия, прогулка, скан,
/// задачи, поиск, город, «День / Вечер», каталог функций.
struct LiveHomeView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var helper = HelperCenter.shared
    @ObservedObject private var smeta = DocEstimateCenter.shared
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var appearance = AppearanceCenter.shared
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Функция витрины — открывается тем же пультом, что у каталога, поиска и помощника.
    @State private var launch: ShowcaseItem? = nil
    @State private var watch: ShowcaseStart? = nil
    /// Прогулка по своему объекту.
    @State private var liveWalk: HomeLiveWalk? = nil
    @State private var showPinesEstimate = false
    @State private var showStart = false
    @State private var showTasks = false
    @State private var showCatalog = false
    @State private var showIdeas = false
    @State private var showObject = false
    @State private var showPlanFromImage = false
    @State private var showManualRoom = false
    @State private var showPhotoDesign = false
    @State private var showPhotoRoom = false
    @State private var showSearch = false
    @State private var showDemo = false
    @State private var showMedia = false
    @State private var joining = false
    @ObservedObject private var billing = BillingCenter.shared
    @State private var cameraBlocked = false
    @ObservedObject private var network = MaketNetwork.shared
    @ObservedObject private var consent = AIConsent.shared
    @State private var newObject = false
    @State private var newName = ""
    @State private var unsentScans = 0
    /// Карточка карусели в центре.
    @State private var page: UUID?

    /// Что открыть кнопкой «Дальше».
    private enum NowAction {
        case tasks, start, scan
        case feature(String)
        case tab(Int)
        case object
    }

    /// Самая свежая комната — с неё 3D и прогулка.
    private var latestPlan: FloorPlan? {
        store.floorPlans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
    }

    /// Пустой объект: ни комнат, ни задач, ни бюджета, ни фото, ни закрытых этапов.
    private var isBlank: Bool {
        store.floorPlans.isEmpty && store.projectTasks.isEmpty && store.budgetPlanned <= 0 && store.budgetActual <= 0
            && store.projectPhotos.isEmpty && !store.milestones.contains(where: \.completed)
    }

    /// Первый запуск: ни в одном объекте ещё ничего нет.
    private var firstRun: Bool {
        isBlank && store.objects.allSatisfy { $0.id == store.activeProjectID || MaketPath(workspace: $0).isEmpty }
    }

    /// Объекты карусели: открытый — первым.
    private var carouselObjects: [ProjectWorkspace] {
        let all = store.objects
        guard let active = store.activeProjectID, let index = all.firstIndex(where: { $0.id == active }) else { return all }
        var out = all
        out.insert(out.remove(at: index), at: 0)
        return out
    }

    var body: some View {
        let blank = isBlank
        let first = firstRun
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header(first: first).maketAppear(0)
                if !network.online { MaketOfflineBanner() }

                if first {
                    welcomeGrid.maketAppear(1)
                } else {
                    carousel(blank: blank)
                        .maketAppear(1)
                }

                // Скан дома, который не дошёл до сервера (оборвалась связь) — напоминаем и продолжаем загрузку.
                if unsentScans > 0 { unsentBanner }
                if let alert = store.priceAlert { PriceAlertBanner(text: alert) { store.priceAlert = nil } }

                if !first { createSection.maketAppear(2) }
                exampleSection(first: first).maketAppear(3)
                ideasSection.maketAppear(4)
                allFeaturesSection.maketAppear(5)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 28)
            .tileScope("liveHome")
            .readableWidth()
        }
        .background { Theme.background.ignoresSafeArea() }
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Главная")
        .featureIntro(.home)
        .refreshable { await store.refreshPriceBook(silent: true) }
        .task {
            unsentScans = HouseScanStore.pending().count
            await Task.detached(priority: .background) { HouseScanStore.cleanupUploaded() }.value
        }
        .navigationDestination(isPresented: $showTasks) { ProjectTasksView() }
        .navigationDestination(isPresented: $showCatalog) { MaketCapabilitiesView() }
        .navigationDestination(isPresented: $showIdeas) { IdeasGalleryView() }
        .navigationDestination(isPresented: $showObject) { ObjectScreenView() }
        .navigationDestination(isPresented: $showPlanFromImage) { PlanFromImageView() }
        .navigationDestination(isPresented: $showManualRoom) { MaketManualRoomView() }
        .navigationDestination(isPresented: $showPhotoDesign) { PhotoDesignView() }
        .navigationDestination(isPresented: $showPhotoRoom) { PhotoRoomView() }
        .navigationDestination(isPresented: $showSearch) { AppSearchView() }
        .navigationDestination(isPresented: $showDemo) { MaketDemoObjectView() }
        .navigationDestination(isPresented: $showMedia) { ObjectMediaView() }
        .sheet(isPresented: $joining) { MaketJoinByCodeSheet() }
        .modifier(MaketScanGate(blocked: $cameraBlocked, manual: { showManualRoom = true }, scan: { store.showRoomScan = true }))
        .modifier(FeatureLauncher(open: $launch, watch: $watch))
        // «Открой 3D‑студию», ссылка feature/<id> — помощник просит открыть функцию: тот же пульт.
        .onChange(of: helper.pendingFeature) { _, id in openPending(id) }
        .onAppear { openPending(helper.pendingFeature) }
        // Удалили объект, комнату или файл — напоминание о скане перечитывается сразу.
        .onReceive(NotificationCenter.default.publisher(for: DataDeletion.changed)) { _ in
            unsentScans = HouseScanStore.pending().count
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

    // MARK: Шапка: «Мои объекты» / «Добро пожаловать», город, поиск, «День / Вечер»

    private func header(first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text((first ? "Добро пожаловать" : "Мои объекты").tr)
                    .font(.largeTitle.weight(.heavy)).tracking(-1.1)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                // Как на макете: баланс кредитов и профиль (поиск — круглая кнопка у вкладок, тема — в профиле).
                if !first, let credits = billing.me?.enabled == true ? billing.me?.credits : nil {
                    NavigationLink { MaketCreditsView() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.accentDeep)
                            Text(String(format: "%lld кр.".tr, credits)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        }
                        .padding(.horizontal, 10).frame(height: 36)
                        .background(Theme.panel, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
                        .shadow(color: Theme.cardShadow, radius: 6, x: 0, y: 3)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.95))
                }
                roundButton("person", label: "Профиль") { store.tab = 4 }
            }
            if first {
                Text("Начните со своей квартиры или дома — или откройте готовый пример.")
                    .font(.body).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.ink)
                .frame(width: 36, height: 36)
                .background(Theme.panel, in: Circle())
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.75))
                .shadow(color: Theme.cardShadow, radius: 6, x: 0, y: 3)
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text(label.tr))
    }

    private var cityButton: some View {
        Button { Haptics.tap(); store.showRegionPicker = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "mappin.and.ellipse").font(.caption.weight(.semibold))
                Text(store.projectCityOrNil ?? "Выбрать город".tr).font(.footnote.weight(.semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .foregroundStyle(Theme.muted)
            .frame(minHeight: 40)
        }
        .buttonStyle(.plain)
        // Город не выбран — не запасной город цен, а «Выбрать город».
        .accessibilityLabel(store.projectCityOrNil.map { String(format: "Город для цен: %@".tr, $0) } ?? "Выбрать город".tr)
    }

    // MARK: Карусель объектов

    private func carousel(blank: Bool) -> some View {
        let objects = carouselObjects
        let width = sizeClass == .regular ? 420 : max(280, (UIScreen.main.bounds.width - 40) * 0.88)
        return VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(objects) { workspace in
                        objectCard(workspace, blank: blank)
                            .frame(width: width)
                            .id(workspace.id)
                    }
                    newObjectCard.frame(width: width * 0.62).id(Self.newCardID)
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $page)
            .padding(.horizontal, -20)
            if objects.count > 1 { pageDots(objects) }
        }
    }

    private static let newCardID = UUID()

    private func pageDots(_ objects: [ProjectWorkspace]) -> some View {
        HStack(spacing: 6) {
            ForEach(objects) { workspace in
                let on = (page ?? objects.first?.id) == workspace.id
                Capsule().fill(on ? Theme.inkSecondary : Theme.track)
                    .frame(width: on ? 22 : 7, height: 7)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: page)
        .accessibilityHidden(true)
    }

    private func objectCard(_ workspace: ProjectWorkspace, blank: Bool) -> some View {
        let active = workspace.id == store.activeProjectID
        let plans = active ? store.floorPlans : workspace.floorPlans
        let tasks = active ? store.projectTasks : workspace.tasks
        let path = active ? MaketPath.active(store) : MaketPath(workspace: workspace)
        let rooms = MaketRoomInfo.all(plans: plans, tasks: tasks)
        let layout = MaketLayout(plans: plans)
        let next = active ? nowStep(blank: blank) : nil
        let nextDue = tasks.filter { $0.status != .done }.compactMap(\.dueDate).min()
        let name = workspace.displayName
        return VStack(alignment: .leading, spacing: 0) {
            Button { openObject(workspace) } label: {
                ZStack(alignment: .topLeading) {
                    Theme.panelRaised
                    if layout.isEmpty {
                        MaketEmptyPlot(size: 150).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        MaketModelView(layout: layout, rooms: rooms, threeD: true, selected: .constant(nil),
                                       compactChips: true, chipIDs: Set(rooms.filter { $0.status != .idle }.prefix(3).map(\.id)),
                                       interactive: false)
                    }
                    Label("3D", systemImage: "cube")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .padding(.leading, 8).padding(.trailing, 10).frame(height: 32)
                        .glassSurface(in: Capsule())
                        .padding(12)
                }
                .frame(height: 160)
                .clipped()
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(summary(path)).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right").font(.headline).foregroundStyle(Theme.muted)
                    }
                    MaketSegmentBar(done: path.doneCount, current: path.current.map { path.progress($0) } ?? 0)
                    HStack {
                        Text(path.stepLine).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer(minLength: 6)
                        if path.planned > 0 {
                            Text(String(format: "%@ из %@".tr, LiveHomeMoney.short(path.spent), LiveHomeMoney.short(path.planned)))
                                .font(.caption).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 14)
            }
            .buttonStyle(PremiumCardPressStyle())
            .accessibilityLabel(Text(verbatim: name + ", " + path.stepLine))
            .accessibilityHint(Text("Открыть объект"))

            Button {
                if let next { run(next.action) } else { openObject(workspace) }
            } label: {
                HStack(spacing: 12) {
                    MaketIcon(asset: (path.current ?? .priemka).asset, symbol: (path.current ?? .priemka).symbol, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(nextDue.map { String(format: "Дальше · %@".tr, $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) } ?? "Дальше".tr)
                            .font(.caption2.weight(.medium)).foregroundStyle(Theme.faint)
                        Text(next?.item.title ?? (path.current?.title.tr ?? "Открыть объект".tr))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(next?.item.alert == true ? Theme.danger : Theme.ink).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                .padding(.leading, 8).padding(.trailing, 10).padding(.vertical, 8)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 16)
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
        .shadow(color: Theme.cardShadowTight, radius: 1, x: 0, y: 1)
        .shadow(color: Theme.raisedShadow, radius: 18, x: 0, y: 12)
    }

    /// «74 м² · комнат: 3» или «Новый объект».
    private func summary(_ path: MaketPath) -> String {
        guard path.rooms > 0 else { return "Новый объект · пока без комнат".tr }
        return String(format: "%@ · комнат: %lld".tr, Units.area(path.area, digits: 0), path.rooms)
    }

    private var newObjectCard: some View {
            VStack(spacing: 12) {
                Image(systemName: "plus").font(.title.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 60, height: 60)
                    .background(Theme.accentTint, in: Circle())
                Text("Новый объект").font(.headline).foregroundStyle(Theme.ink)
                Text("Скан, фото или размеры").font(.footnote).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                Button { Haptics.tap(); joining = true } label: {
                    Label("Открыть по коду", systemImage: "key")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(Theme.accentTint, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 360)
            .background {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
            }
            .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            // Вся карточка — «Новый объект»; кнопка «Открыть по коду» внутри — своё касание.
            .onTapGesture { Haptics.tap(); newObject = true }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isButton)
    }

    private func openObject(_ workspace: ProjectWorkspace) {
        Haptics.tap()
        if workspace.id != store.activeProjectID { store.selectProject(workspace.id) }
        showObject = true
    }

    // MARK: Быстрые входы: прогулка, 3D‑студия, смета, траты, задачи

    private func quickRow(blank: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                quick("Прогулка", symbol: "figure.walk") { openWalk() }
                quick("3D‑студия", symbol: "cube") {
                    if let plan = latestPlan { openStudio(plan) } else { AssistantBus.shared.openStudio(demo: true, mode: .inside) }
                }
                quick("Смета", symbol: "doc.text") {
                    if blank { showPinesEstimate = true } else { MoneyHubSection.estimate.open(in: store) }
                }
                quick("Траты", symbol: "creditcard") { MoneyHubSection.spending.open(in: store) }
                quick("Задачи", symbol: "checklist") { showTasks = true }
                quick("Скан", symbol: "viewfinder") { scan() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
        }
        .padding(.horizontal, -20)
    }

    private func quick(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            }
            .padding(.horizontal, 14).frame(minHeight: 40)
            .background(Theme.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
            .shadow(color: Theme.cardShadow, radius: 6, x: 0, y: 3)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
    }

    // MARK: «Создать»

    /// ИИ выключен (человек не дал согласия): только бесплатные способы, крупно.
    private var aiOff: Bool { consent.record?.granted == false }

    private var createSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Создать").font(.title2.weight(.heavy)).tracking(-0.6).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            if aiOff {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    welcomeCard("Скан комнаты", asset: "i3d_scan", symbol: "viewfinder", note: "LiDAR · 2 минуты", ai: false, badge: "Советуем") { scan() }
                    welcomeCard("По размерам", asset: "i3d_dims", symbol: "ruler", note: "Вручную · бесплатно", ai: false) { showManualRoom = true }
                }
            } else {
                // Четыре в ряд с ценой под названием, как на макете.
                HStack(alignment: .top, spacing: 10) {
                    createTile("Скан комнаты", asset: "i3d_scan", symbol: "viewfinder", note: "2 мин", ai: false) { scan() }
                    createTile("План по фото", asset: "i3d_plan_image", symbol: "doc.viewfinder", note: MaketPrice.label(MaketPrice.credits(.planPhoto)), ai: true) { showPlanFromImage = true }
                    createTile("По размерам", asset: "i3d_dims", symbol: "ruler", note: "бесплатно", ai: false) { showManualRoom = true }
                    createTile("Дизайн по фото", asset: "i3d_photo_design", symbol: "photo.artframe", note: MaketPrice.label(MaketPrice.credits(.photoDesign)), ai: true) { showPhotoDesign = true }
                }
            }
        }
    }

    private func createTile(_ title: String, asset: String, symbol: String, note: String, ai: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 6) {
                MaketIcon(asset: asset, symbol: symbol, size: 80)
                Text(title.tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                aiNote(note, ai: ai).font(.caption2.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(TiltPressStyle(haptic: false))
    }

    /// «ИИ · по фото плана» — «ИИ» фиолетовым, как на макете.
    private func aiNote(_ note: String, ai: Bool) -> Text {
        if ai { return Text("ИИ").foregroundColor(Theme.assistant).bold() + Text(verbatim: " · ").foregroundColor(Theme.muted) + Text(note.tr).foregroundColor(Theme.muted) }
        return Text(note.tr).foregroundColor(Theme.muted)
    }

    // MARK: Первый запуск: «Добро пожаловать»

    private var welcomeGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
            welcomeCard("Скан комнаты", asset: "i3d_scan", symbol: "viewfinder", note: "LiDAR · 2 минуты", ai: false, badge: "Советуем") { scan() }
            welcomeCard("План по фото", asset: "i3d_plan_image", symbol: "doc.viewfinder", note: String(format: "читает план · %@".tr, MaketPrice.label(MaketPrice.credits(.planPhoto))), ai: true) { showPlanFromImage = true }
            welcomeCard("По размерам", asset: "i3d_dims", symbol: "ruler", note: "Вручную · бесплатно", ai: false) { showManualRoom = true }
            welcomeCard("Дизайн по фото", asset: "i3d_photo_design", symbol: "photo.artframe", note: String(format: "подберёт стиль · %@".tr, MaketPrice.label(MaketPrice.credits(.photoDesign))), ai: true) { showPhotoDesign = true }
        }
    }

    private func welcomeCard(_ title: String, asset: String, symbol: String, note: String, ai: Bool, badge: String? = nil,
                             action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    MaketIcon(asset: asset, symbol: symbol, size: 64)
                    Spacer(minLength: 4)
                    if let badge {
                        Text(badge.tr).font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Theme.accentTint, in: Capsule())
                    }
                }
                Text(title.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                aiNote(note, ai: ai).font(.footnote).lineLimit(2)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
            .softCard(radius: 26)
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    // MARK: «Попробуйте на примере» — «Дом в соснах»

    private func exampleSection(first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text((first ? "Или попробуйте на примере" : "Попробуйте на примере").tr)
                .font(.title2.weight(.heavy)).tracking(-0.6).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                Button { Haptics.tap(); showDemo = true } label: {
                    ZStack(alignment: .topLeading) {
                        PinesHeroVisual(paused: false)
                        Label("Пример", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold)).foregroundStyle(Color.white)
                            .padding(.horizontal, 12).frame(minHeight: 34)
                            .background(Theme.heroShade, in: Capsule())
                            .padding(14)
                    }
                    .frame(height: 190)
                    .clipped()
                }
                .buttonStyle(PremiumCardPressStyle())
                .accessibilityLabel(Text("Дом в соснах — пример всех функций"))
                VStack(alignment: .leading, spacing: 12) {
                    Text("Дом в соснах").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                    Text("Готовый объект: макет, смета, этапы и ремонт. Нажимайте что угодно — ничего не сломается.")
                        .font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        MaketButton(title: "Открыть пример", icon: "play.fill", fill: true) { showDemo = true }
                        MaketButton(title: "Смета", primary: false) { showPinesEstimate = true }
                    }
                }
                .padding(16)
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
            .shadow(color: Theme.cardShadow, radius: 12, x: 0, y: 8)
        }
    }

    // MARK: «Идеи»

    private var ideaPictures: [UIImage] {
        var out: [UIImage] = []
        if let demo = DemoRenders.apartment { out += demo.frames.prefix(4).map(\.image) }
        if out.count < 4, let house = DemoRenders.house { out += house.prefix(4 - out.count).map(\.image) }
        return out
    }

    private var ideasSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Идеи для дома").font(.title2.weight(.heavy)).tracking(-0.6).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Все") { showIdeas = true }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(ideaPictures.enumerated()), id: \.offset) { _, image in
                        Button { Haptics.tap(); showIdeas = true } label: {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: 150, height: 190)
                                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                                .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 5)
                        }
                        .buttonStyle(PremiumCardPressStyle())
                        .accessibilityLabel(Text("Идеи для ремонта"))
                    }
                    if ideaPictures.isEmpty {
                        Button { showIdeas = true } label: {
                            MaketRow(asset: "i3d_gallery", symbol: "photo.on.rectangle", title: "Галерея идей".tr,
                                     subtitle: "Фотореалистичные кадры и стили".tr) { EmptyView() }
                                .padding(.horizontal, 14).softCard()
                        }
                        .buttonStyle(PremiumCardPressStyle())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
            }
            .padding(.horizontal, -20)
        }
    }

    // MARK: «Все возможности»

    /// «Все возможности»: восемь крупных функций плиткой 4 × 2, как на макете; остальное — «Все функции».
    private var allFeaturesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Все возможности").font(.title2.weight(.heavy)).tracking(-0.6).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Все функции") { showCatalog = true }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 14) {
                featureTile("3D‑студия", asset: "i3d_studio", symbol: "cube") {
                    if let plan = latestPlan { openStudio(plan) } else { AssistantBus.shared.openStudio(demo: true, mode: .inside) }
                }
                featureTile("Каталог", asset: "i3d_materials", symbol: "square.grid.2x2") { open("materials") }
                featureTile("Прогулка", asset: "i3d_walk", symbol: "figure.walk") { openWalk() }
                featureTile("Медиатека", asset: "i3d_gallery", symbol: "photo.on.rectangle") { showMedia = true }
                featureTile("Смета", asset: "i3d_estimate", symbol: "doc.text") { MoneyHubSection.estimate.open(in: store) }
                featureTile("Закупка", asset: "i3d_cart", symbol: "cart") { MoneyHubSection.shopping.open(in: store) }
                featureTile("Приёмка", asset: "i3d_acceptance", symbol: "checkmark.shield") { open("acceptance") }
                if !aiOff { featureTile("Ника", asset: "i3d_voice", symbol: "waveform") { VoiceOrbButton.openVoice() } }
            }
        }
    }

    private func featureTile(_ title: String, asset: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 7) {
                MaketIcon(asset: asset, symbol: symbol, size: 66)
                Text(title.tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(TiltPressStyle(haptic: false))
    }

    private func featureRow(_ title: String, subtitle: String, asset: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            MaketRow(asset: asset, symbol: symbol, title: title.tr, subtitle: subtitle.tr) {
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
        }
        .buttonStyle(PremiumPressStyle())
    }

    // MARK: Студия, прогулка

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

    /// Прогулка по своему объекту; комнат нет — пример.
    private func openWalk() {
        guard let plan = latestPlan else { open("walk"); return }
        if let apartment = apartment(of: plan) {
            liveWalk = HomeLiveWalk(apartment: apartment, plan: nil)
        } else {
            liveWalk = HomeLiveWalk(apartment: DemoContent.apartment(), plan: plan)
        }
    }

    // MARK: «Дальше» — одно дело

    /// Ближайшая открытая задача со сроком → иначе пустой объект — начать проект → иначе следующий этап пути.
    private func nowStep(blank: Bool) -> (item: LiveHomeNowItem, action: NowAction) {
        let dated = store.projectTasks.filter { $0.status != .done && $0.dueDate != nil }
        if let task = dated.min(by: { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }), let due = task.dueDate {
            let overdue = due < Calendar.current.startOfDay(for: .now)
            let when = Calendar.current.isDateInToday(due) ? "Сегодня".tr.lowercased() : due.formatted(date: .abbreviated, time: .omitted)
            return (LiveHomeNowItem(symbol: "checklist", palette: .orange, title: task.title,
                                    subtitle: String(format: "Срок: %@".tr, when), alert: overdue, button: "Открыть"), .tasks)
        }
        if blank {
            return (LiveHomeNowItem(symbol: "viewfinder", palette: .blue, title: "Снимите первую комнату".tr,
                                    subtitle: "Выберите, что у вас. Дальше приложение поведёт по шагам.".tr, button: "Начать"), .scan)
        }
        let path = MaketPath.active(store)
        guard let stage = path.current else {
            return (LiveHomeNowItem(symbol: "checkmark.seal.fill", palette: .green, title: "Все этапы пройдены".tr,
                                    subtitle: store.projectDisplayName, button: "Открыть проект"), .object)
        }
        let title = String(format: "%@ · %@".tr, stage.title.tr, path.detail(stage))
        switch stage {
        case .obmer: return (LiveHomeNowItem(symbol: "viewfinder", palette: .blue, title: title, subtitle: "", button: "Сканировать"), .scan)
        case .dizain: return (LiveHomeNowItem(symbol: "sparkles", palette: .violet, title: title, subtitle: "", button: "Дизайн"), .feature("roomDesign"))
        case .smeta: return (LiveHomeNowItem(symbol: "rublesign", palette: .green, title: title, subtitle: "", button: "Смета"), .tab(1))
        default: return (LiveHomeNowItem(symbol: "building.2.fill", palette: .amber, title: title, subtitle: "", button: "Открыть"), .object)
        }
    }

    private func run(_ action: NowAction) {
        switch action {
        case .tasks: showTasks = true
        case .start: showStart = true
        case .scan: scan()
        case .feature(let id): open(id)
        case .tab(let tab): if tab == 1 { MoneyHubSection.estimate.open(in: store) } else { store.tab = tab }
        case .object: showObject = true
        }
    }

    private var unsentBanner: some View {
        Button { store.showHouseScan = true } label: {
            HStack(spacing: 12) {
                MaketIcon(asset: "i3d_house_scan", symbol: "icloud.and.arrow.up", size: 44)
                Text((unsentScans == 1 ? "Скан дома не отправлен — продолжить загрузку" : "Есть неотправленные сканы дома — продолжить загрузку").tr)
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

    /// Скан комнаты; камера запрещена — «Нет доступа к камере» с настройками и вводом размеров.
    private func scan() {
        if MaketCamera.gate { cameraBlocked = true } else { store.showRoomScan = true }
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
        // Первое дело из знакомства («С чего начнём?»): экраны «Макета», которых нет в витрине.
        switch id {
        case "maket.planPhoto": helper.pendingFeature = nil; showPlanFromImage = true; return
        case "maket.manual": helper.pendingFeature = nil; showManualRoom = true; return
        case "maket.demo": helper.pendingFeature = nil; showDemo = true; return
        case "maket.camera": helper.pendingFeature = nil; cameraBlocked = true; return
        case "maket.search": helper.pendingFeature = nil; showSearch = true; return
        default: break
        }
        guard let id, let item = ShowcaseItem.all.first(where: { $0.id == id }) else { return }
        helper.pendingFeature = nil
        launch = item
    }
}

/// Пустой участок под будущую квартиру: гипсовая плита с пунктиром и сканом в центре.
struct MaketEmptyPlot: View {
    var size: CGFloat = 220

    var body: some View {
        ZStack {
            Diamond().fill(Theme.Model.wallTop)
                .shadow(color: Theme.Model.shadow, radius: 10, x: 0, y: 10)
            Diamond().fill(Theme.Model.floor).padding(size * 0.06)
            Diamond().stroke(Theme.Model.edge, style: StrokeStyle(lineWidth: 2, dash: [8, 7])).padding(size * 0.2)
            MaketIcon(asset: "i3d_scan", symbol: "viewfinder", size: size * 0.34)
        }
        .frame(width: size * 1.6, height: size)
        .accessibilityHidden(true)
    }

    private struct Diamond: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            p.closeSubpath()
            return p
        }
    }
}
