import SwiftUI
import UIKit

/// Вкладка «Дом» в стиле «Стекло» (вариант B): «Добро пожаловать», большая карточка «Как это работает» с роликом
/// и четыре плашки с роликами — способы начать; под ними полки «Всё для объекта», ниже «Попробуйте на примере» и «Все функции».
/// Всё про объект — ход ремонта, «Сейчас на объекте», «Дальше» и пять полок по смыслу (обмер и 3D, дизайн,
/// смета и покупки, ремонт, помощники) — во вкладке «Объекты» под открытым объектом: `LiveHomeView(part: .object)`.
/// Все прежние входы на месте: смета, закупка, студия, прогулка, скан, задачи, поиск, медиатека.
struct LiveHomeView: View {
    /// Что показать: главную или блок открытого объекта (во вкладке «Объекты»).
    enum Part { case home, object }

    var part: Part = .home

    /// Что показать сразу под макетом объекта (во вкладке «Объекты» — открыть, участники, поделиться, в архив).
    private var belowHero: AnyView?

    init(part: Part = .home, belowHero: AnyView? = nil) {
        self.part = part
        self.belowHero = belowHero
    }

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
    @State private var showSketch = false
    @State private var showPhotoDesign = false
    @State private var showPhotoRoom = false
    @State private var showSearch = false
    @State private var showDemo = false
    @State private var showMedia = false
    @State private var showDocs = false
    @State private var showRenders = false
    @State private var showVariants = false
    @State private var show3D = false
    @State private var showTeam = false
    @State private var sending = false
    @ObservedObject private var billing = BillingCenter.shared
    @State private var cameraBlocked = false
    @ObservedObject private var network = MaketNetwork.shared
    @ObservedObject private var consent = AIConsent.shared
    @State private var unsentScans = 0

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

    var body: some View {
        switch part {
        case .home: homeBody
        case .object: routes(objectBlock)
        }
    }

    /// Блок открытого объекта для вкладки «Объекты»: ход ремонта, «Сейчас на объекте», «Дальше», пять полок.
    private var objectBlock: some View {
        let blank = isBlank
        let path = MaketPath.active(store)
        return VStack(alignment: .leading, spacing: 14) {
            hero(path).maketAppear(1)
            if let belowHero { belowHero.maketAppear(2) }
            MaketOnSiteRow()
            nextCard(blank: blank).maketAppear(3)
            MaketNikaHint()
            if let alert = store.priceAlert { PriceAlertBanner(text: alert) { store.priceAlert = nil } }
            shelves(path, blank: blank)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    /// Только для снимков экрана: к какому месту главной прокрутить при открытии (`maket-home-shelves`).
    @MainActor static var shotScrollTarget: String?

    private var homeBody: some View {
        let first = firstRun
        let blank = isBlank
        let path = MaketPath.active(store)
        return routes(ScrollViewReader { scroll in ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(first: first).maketAppear(0)
                if !network.online { MaketOfflineBanner() }

                HowItWorksCard { openHowTo($0) }.maketAppear(1)
                welcomeGrid.maketAppear(1)

                // «Всё для объекта» — пять полок сразу под четырьмя плашками (как во вкладке «Объекты»).
                shelves(path, blank: blank).id("homeShelves").padding(.top, 6)

                // Скан дома, который не дошёл до сервера (оборвалась связь) — напоминаем и продолжаем загрузку.
                if unsentScans > 0 { unsentBanner }

                exampleSection(first: first).padding(.top, 14).maketAppear(9)
                allFunctionsLink.maketAppear(11)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 28)
            .tileScope("liveHome")
            .readableWidth()
        }
        .onAppear {
            guard let target = Self.shotScrollTarget else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { scroll.scrollTo(target, anchor: .top) }
        }
        }
        .scrollIndicators(.hidden)
        .background { MaketGlassBackground() }
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Главная")
        .featureIntro(.home))
        .refreshable { await store.refreshPriceBook(silent: true) }
        .task {
            unsentScans = HouseScanStore.pending().count
            await Task.detached(priority: .background) { HouseScanStore.cleanupUploaded() }.value
        }
        // «Открой 3D‑студию», ссылка feature/<id> — помощник просит открыть функцию: тот же пульт. Только у главной,
        // чтобы блок объекта во вкладке «Объекты» не открыл ту же функцию второй раз.
        .onChange(of: helper.pendingFeature) { _, id in openPending(id) }
        .onAppear { openPending(helper.pendingFeature) }
        // Удалили объект, комнату или файл — напоминание о скане перечитывается сразу.
        .onReceive(NotificationCenter.default.publisher(for: DataDeletion.changed)) { _ in
            unsentScans = HouseScanStore.pending().count
        }
    }

    /// Переходы, листы и пульт функций — общие у главной и у блока объекта.
    private func routes<Content: View>(_ content: Content) -> some View {
        content
        .navigationDestination(isPresented: $showTasks) { ProjectTasksView() }
        .navigationDestination(isPresented: $showCatalog) { MaketCapabilitiesView() }
        .navigationDestination(isPresented: $showIdeas) { IdeasGalleryView() }
        .navigationDestination(isPresented: $showObject) { ObjectScreenView() }
        .navigationDestination(isPresented: $showPlanFromImage) { PlanFromImageView() }
        .navigationDestination(isPresented: $showManualRoom) { MaketManualRoomView() }
        .navigationDestination(isPresented: $showSketch) { PlanSketchView() }
        .navigationDestination(isPresented: $showPhotoDesign) { PhotoDesignView() }
        .navigationDestination(isPresented: $showPhotoRoom) { PhotoRoomView() }
        .navigationDestination(isPresented: $showSearch) { AppSearchView() }
        .navigationDestination(isPresented: $showDemo) { MaketDemoObjectView() }
        .navigationDestination(isPresented: $showMedia) { ObjectMediaView() }
        .navigationDestination(isPresented: $showDocs) { MaketObjectDocsView() }
        .navigationDestination(isPresented: $showRenders) { MaketObjectRendersView() }
        .navigationDestination(isPresented: $showVariants) { MaketObjectVariantsView() }
        .navigationDestination(isPresented: $showTeam) { MaketRouteScreen(route: .team) }
        .sheet(isPresented: $sending) { ExportSendSheet(planID: nil) }
        // «3D» на карточке квартиры — макет на весь экран с выбором комнаты.
        .fullScreenCover(isPresented: $show3D) {
            MaketHome3DView(walk: { openWalk() }, studio: { id in
                if let id, let plan = store.floorPlans.first(where: { $0.id == id }) { openStudio(plan) } else { openStudioOrDemo() }
            })
        }
        .modifier(MaketScanGate(blocked: $cameraBlocked, manual: { showManualRoom = true }, scan: { store.showRoomScan = true }))
        .modifier(FeatureLauncher(open: $launch, watch: $watch))
        .sheet(isPresented: $showStart) {
            ProjectStartSheet { id in startPath(id) }
        }
        .sheet(isPresented: $showPinesEstimate) {
            PinesEstimateSheet()
        }
        .fullScreenCover(item: $liveWalk) { walk in
            if let plan = walk.plan { WalkthroughView(plan: plan) } else { WalkHouseView.any(walk.apartment) }
        }
    }

    // MARK: Шапка: приветствие, «Добро пожаловать», баланс, профиль

    /// «Добрый вечер» и значок времени суток.
    private var greeting: (text: String, symbol: String) {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return ("Доброе утро", "sun.max")
        case 12..<17: return ("Добрый день", "sun.max")
        case 17..<23: return ("Добрый вечер", "moon")
        default: return ("Доброй ночи", "moon")
        }
    }

    private func header(first: Bool) -> some View {
        let hello = greeting
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: hello.symbol).font(.footnote.weight(.bold)).foregroundStyle(Theme.Glass.sandGlow)
                        MaketGreeting(text: hello.text)
                    }
                    // Вариант B: всегда «Добро пожаловать»; объект и переключатель объектов — во вкладке «Объекты».
                    Text("Добро пожаловать").font(.system(size: 28, weight: .heavy)).tracking(-0.7)
                        .foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 6)
                // Баланс кредитов и профиль (поиск — круглая кнопка у вкладок, тема — в профиле).
                if !first, let credits = billing.me?.enabled == true ? billing.me?.credits : nil {
                    NavigationLink { MaketCreditsView() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.accentDeep)
                            Text(String(format: "%lld кр.".tr, credits)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        }
                        .padding(.horizontal, 10).frame(height: 36)
                        .glassSurface(in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.95))
                }
                roundButton("person", label: "Профиль") { store.tab = 4 }
            }
            Text("Начните со своей квартиры или дома — или откройте готовый пример.")
                .font(.body).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: symbol)
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.ink)
                .frame(width: 42, height: 42)
                .glassSurface(in: Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text(label.tr))
    }

    // MARK: Квартира в 3D и ход ремонта

    private func hero(_ path: MaketPath) -> some View {
        let rooms = MaketRoomInfo.all(plans: store.floorPlans, tasks: store.projectTasks)
        let layout = MaketLayout(plans: store.floorPlans)
        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                LinearGradient(colors: [Theme.Glass.fillTop.opacity(0.45), Theme.accentTint.opacity(0.45)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if layout.isEmpty {
                    MaketEmptyPlot(size: 150).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    MaketModelView(layout: layout, rooms: rooms, threeD: true, selected: .constant(nil),
                                   compactChips: true, chipIDs: Set(rooms.filter { $0.status != .idle }.prefix(3).map(\.id)),
                                   interactive: false,
                                   insets: EdgeInsets(top: 44, leading: 12, bottom: 8, trailing: 12))
                }
                HStack(spacing: 8) {
                    statusChip(path)
                    Spacer(minLength: 6)
                    Button { Haptics.tap(); show3D = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.footnote.weight(.bold))
                            Text(verbatim: "3D").font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).frame(height: 34)
                        .glassSurface(in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.94))
                    .accessibilityLabel(Text("Квартира в 3D на весь экран"))
                }
                .padding(14)
            }
            .frame(height: 250)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { Haptics.tap(); showObject = true }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(verbatim: store.projectDisplayName))
            .accessibilityHint(Text("Открыть объект"))

            progressInfo(path)
        }
        .maketGlass(radius: 32)
    }

    /// «Идёт ремонт» (точка пульсирует) или название текущего этапа.
    private func statusChip(_ path: MaketPath) -> some View {
        let title: String
        switch path.current {
        case .remont?: title = "Идёт ремонт".tr
        case let stage?: title = stage.title.tr
        case nil: title = "Всё готово".tr
        }
        return HStack(spacing: 7) {
            Circle().fill(Theme.accent).frame(width: 8, height: 8)
                .overlay(Circle().stroke(Theme.accent.opacity(0.4), lineWidth: 3).scaleEffect(1.8))
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accentDeep).lineLimit(1)
        }
        .padding(.leading, 11).padding(.trailing, 13).frame(height: 34)
        .glassSurface(in: Capsule())
    }

    private func progressInfo(_ path: MaketPath) -> some View {
        let percent = Int((path.overall * 100).rounded())
        let due = store.projectTasks.filter { $0.status != .done }.compactMap(\.dueDate).max()
        let days = due.map { max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: $0).day ?? 0) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                HStack(alignment: .lastTextBaseline, spacing: 2) {
                    MaketCountUp(value: Double(percent)) { String(Int($0.rounded())) }
                        .font(.system(size: 44, weight: .heavy)).tracking(-1.6)
                        .foregroundStyle(Theme.accentGradient)
                    Text(verbatim: "%").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.accentDeep)
                    Text("готово").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).padding(.leading, 6)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(String(format: "Готово: %lld %%".tr, percent)))
                Spacer(minLength: 6)
                if let days {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("до сдачи").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                        HStack(spacing: 5) {
                            Image(systemName: "clock").font(.caption.weight(.bold))
                            Text(String(format: "%lld дн.".tr, days)).font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(Theme.warning)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Theme.Glass.sandGlow.opacity(0.14), in: Capsule())
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            MaketSegmentBar(done: path.doneCount, current: path.current.map { path.progress($0) } ?? 0)
                .padding(.top, 14)
            HStack {
                Text(path.current.map { String(format: "Этап %lld из %lld · %@".tr, $0.number, MaketStage.allCases.count, path.detail($0)) }
                     ?? "Все этапы пройдены".tr)
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if let due {
                    Text(due.formatted(.dateTime.day().month(.abbreviated))).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
            }
            .padding(.top, 9)
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
    }

    // MARK: «Дальше» — одно дело

    private func nextCard(blank: Bool) -> some View {
        let next = nowStep(blank: blank)
        let due = Self.nextTask(store.projectTasks)?.dueDate
        let kicker = due.map { String(format: "Дальше · %@".tr, $0.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) } ?? "Дальше".tr
        return Button { Haptics.tap(); run(next.action) } label: {
            HStack(spacing: 12) {
                Image(systemName: next.item.symbol)
                    .font(.system(size: 21, weight: .semibold)).foregroundStyle(Theme.warning)
                    .frame(width: 48, height: 48)
                    .background(Theme.Glass.sandGlow.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(kicker).font(.caption.weight(.semibold)).foregroundStyle(next.item.alert ? Theme.danger : Theme.warning).lineLimit(1).minimumScaleFactor(0.75)
                    Text(next.item.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 6)
                Text(next.item.button.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 16).frame(height: 40)
                    .background(Theme.accentGradient, in: Capsule())
                    .maketShine()
            }
            .padding(14)
            .maketGlass(radius: 24)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    // MARK: Пять полок

    private func shelves(_ path: MaketPath, blank: Bool) -> some View {
        let toBuy = max(0, path.itemsPlanned - path.itemsBought)
        let measured = path.rooms > 0 ? String(format: "%@ · комнат: %lld".tr, Units.area(path.area, digits: 0), path.rooms) : "не начат".tr
        let design = path.designs > 0 ? String(format: "комнат: %lld".tr, path.designs) : (path.isDone(.dizain) ? "готов".tr : "не начат".tr)
        let money = path.planned > 0 ? LiveHomeMoney.short(path.planned) : "не посчитана".tr
        let work = path.current.map { String(format: "этап %lld из %lld".tr, $0.number, MaketStage.allCases.count) } ?? "всё готово".tr
        return VStack(alignment: .leading, spacing: 12) {
            Text("Всё для объекта".tr.uppercased()).font(.system(size: 13, weight: .bold)).tracking(0.5)
                .foregroundStyle(Theme.faint).padding(.horizontal, 4).padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            MaketGlassShelf(title: "Обмер и 3D", status: measured, tone: .mint, items: [
                MaketGlassFunction(id: "scan", icon: "scan", title: "Скан", note: "камерой") { scan() },
                MaketGlassFunction(id: "ruler", icon: "ruler", title: "Рулетка", note: "AR‑камерой") { store.showAR = true },
                MaketGlassFunction(id: "planfoto", icon: "planfoto", title: "План", note: "по фото") { showPlanFromImage = true },
                MaketGlassFunction(id: "tour", icon: "tour", title: "3D‑тур", note: "прогулка") { openWalk() }
            ], startIndex: 0).maketAppear(3)
            MaketGlassShelf(title: "Дизайн", status: design, tone: .peach, items: [
                MaketGlassFunction(id: "dphoto", icon: "dphoto", title: "Дизайн", note: "по фото") { showPhotoDesign = true },
                MaketGlassFunction(id: "render", icon: "render", title: "Рендер", note: "как будет") { showRenders = true },
                MaketGlassFunction(id: "mats", icon: "mats", title: "Материалы", note: "каталог") { open("materials") },
                MaketGlassFunction(id: "variants", icon: "variants", title: "Варианты", note: path.designs > 0 ? String(format: "комнат: %lld".tr, path.designs) : "дизайна") { showVariants = true }
            ], startIndex: 4).maketAppear(4)
            MaketGlassShelf(title: "Смета и покупки", status: money, tone: .sky, items: [
                MaketGlassFunction(id: "smeta", icon: "smeta", title: "Смета", note: "по комнатам") {
                    if blank { showPinesEstimate = true } else { MoneyHubSection.estimate.open(in: store) }
                },
                MaketGlassFunction(id: "cart", icon: "cart", title: "Закупка", note: toBuy > 0 ? String(format: "позиций: %lld".tr, toBuy) : "список",
                                   badge: toBuy) { MoneyHubSection.shopping.open(in: store) },
                MaketGlassFunction(id: "pay", icon: "pay", title: "Оплаты", note: "платежи") { MoneyHubSection.payments.open(in: store) },
                MaketGlassFunction(id: "receipt", icon: "receipt", title: "Чеки", note: "в бюджет") { open("receipt") }
            ], startIndex: 8).maketAppear(5)
            MaketGlassShelf(title: "Ремонт", status: work, tone: .sand, items: [
                MaketGlassFunction(id: "cal", icon: "cal", title: "График", note: "задачи") { showTasks = true },
                MaketGlassFunction(id: "crew", icon: "crew", title: "Бригада", note: "команда") { showTeam = true },
                MaketGlassFunction(id: "shield", icon: "shield", title: "Приёмка", note: "по нормам") { open("acceptance") },
                MaketGlassFunction(id: "photo", icon: "photo", title: "Фото", note: "отчёты") { showMedia = true }
            ], startIndex: 12).maketAppear(6)
            MaketGlassShelf(title: "Помощники", status: "всегда под рукой".tr, tone: .violet, items: [
                MaketGlassFunction(id: "nika", icon: "nika", title: "Ника", note: aiOff ? "выключена" : "спросить") { VoiceOrbButton.openVoice() },
                MaketGlassFunction(id: "calc", icon: "calc", title: "Расчёты", note: "плитка, краска") { open("calculators") },
                MaketGlassFunction(id: "docs", icon: "docs", title: "Документы", note: "акты, смета") { showDocs = true },
                MaketGlassFunction(id: "send", icon: "send", title: "Отправить", note: "PDF, ссылка") { sending = true }
            ], startIndex: 16).maketAppear(7)
        }
    }

    /// «Все функции»: полный каталог (AR‑рулетка, участок по ЕГРН, фасад, ролики и остальное).
    private var allFunctionsLink: some View {
        Button { Haptics.tap(); showCatalog = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "square.grid.2x2").font(.headline).foregroundStyle(Theme.accentDeep)
                    .frame(width: 40, height: 40)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Все функции").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("AR‑рулетка, участок, фасад, ролики и другое").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .maketGlass(radius: 22)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func openStudioOrDemo() {
        if let plan = latestPlan { openStudio(plan) } else { AssistantBus.shared.openStudio(demo: true, mode: .inside) }
    }

    /// ИИ выключен (человек не дал согласия).
    private var aiOff: Bool { consent.record?.granted == false }

    /// «ИИ · по фото плана» — «ИИ» фиолетовым, как на макете.
    private func aiNote(_ note: String, ai: Bool) -> Text {
        if ai { return Text("ИИ").foregroundColor(Theme.assistant).bold() + Text(verbatim: " · ").foregroundColor(Theme.muted) + Text(note.tr).foregroundColor(Theme.muted) }
        return Text(note.tr).foregroundColor(Theme.muted)
    }

    // MARK: Первый запуск: «Добро пожаловать»

    private var welcomeGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
            welcomeCard("Скан комнаты", asset: "i3d_scan", symbol: "viewfinder", clip: "tile-scan", note: "LiDAR · 2 минуты", ai: false, badge: "Советуем") { scan() }
            welcomeCard("План по фото", asset: "i3d_plan_image", symbol: "doc.viewfinder", clip: "tile-plan", note: String(format: "читает план · %@".tr, MaketPrice.label(MaketPrice.credits(.planPhoto))), ai: true) { showPlanFromImage = true }
            welcomeCard("Нарисовать комнату", asset: "glass-draw", symbol: "pencil.and.ruler", clip: "tile-draw", note: "Пальцем на плане · бесплатно", ai: false) { showSketch = true }
            welcomeCard("Дизайн по фото", asset: "i3d_photo_design", symbol: "photo.artframe", clip: "tile-design", note: String(format: "подберёт стиль · %@".tr, MaketPrice.label(MaketPrice.credits(.photoDesign))), ai: true) { showPhotoDesign = true }
        }
    }

    /// Касание ролика «Как это работает»: открыть то, что сейчас показано.
    private func openHowTo(_ step: Int) {
        switch step {
        case 0: scan()
        case 1: showPlanFromImage = true
        case 2: showSketch = true
        case 3: showPhotoDesign = true
        case 4: openStudioOrDemo()
        case 5: openWalk()
        case 7: open("engineering")
        default: showDemo = true
        }
    }

    /// Плашка способа начать: сверху ролик о функции (`clip`, под ним значок — пока ролик не готов), ниже название
    /// и подпись. `badge` — «Советуем» поверх ролика.
    private func welcomeCard(_ title: String, asset: String, symbol: String, clip: String, note: String, ai: Bool,
                             badge: String? = nil, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 0) {
                TileClipView(clip) {
                    ZStack { Theme.gypsum; MaketIcon(asset: asset, symbol: symbol, size: 56) }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 80)
                .clipped()
                .overlay(alignment: .topLeading) {
                    if let badge {
                        Text(badge.tr).font(.caption2.weight(.bold)).foregroundStyle(Color.white)
                            .padding(.horizontal, 8).frame(minHeight: 22)
                            .background(Theme.accentDeep, in: Capsule())
                            .padding(8)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(title.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                    aiNote(note, ai: ai).font(.footnote).lineLimit(2)
                }
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 16)
            }
            // Тот же размер, что у прежних плашек: заголовок на том же месте, ролик — вместо значка.
            .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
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
            .glassPanel(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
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
        if let task = Self.nextTask(store.projectTasks), let due = task.dueDate {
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

    /// Ближайшее дело со сроком: сначала ещё не начатые (то, что уже идёт, — в строке «Сейчас на объекте»).
    static func nextTask(_ tasks: [ProjectTask]) -> ProjectTask? {
        let dated = tasks.filter { $0.status != .done && $0.dueDate != nil }
        let planned = dated.filter { $0.status != .inProgress }
        return (planned.isEmpty ? dated : planned).min { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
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
