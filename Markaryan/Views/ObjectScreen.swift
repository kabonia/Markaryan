import SwiftUI
import UIKit

// MARK: - Экран объекта в стиле «Макет»
// Как в студии и Planner 5D: квартира на весь экран, переключатель 2D / 3D, столбик стеклянных кнопок справа,
// снизу шторка с разделами «Этапы» и «Комнаты» (и «Деньги», «Команда», «Файлы»). Касание комнаты выделяет её —
// шторка показывает комнату и «Открыть комнату». Ника — капсула «Спросить Нику» внизу справа.

/// Куда ведут экраны «Макет» (объект, этапы, комната).
enum MaketRoute: Hashable, Identifiable {
    case tasks, shopping, team, project, media, export, manualRoom, planFromImage, camera, measure, plans
    case stage(MaketStage)
    case room(UUID)
    case roomDetail(UUID)

    var id: String {
        switch self {
        case .stage(let stage): return "stage-\(stage.rawValue)"
        case .room(let id): return "room-\(id.uuidString)"
        case .roomDetail(let id): return "detail-\(id.uuidString)"
        default: return String(describing: self)
        }
    }
}

/// Экран по маршруту «Макет».
struct MaketRouteScreen: View {
    let route: MaketRoute
    @EnvironmentObject private var store: AppStore

    var body: some View {
        switch route {
        case .tasks: ProjectTasksView()
        case .shopping: ShoppingListView()
        case .team: ScrollView { VStack(spacing: 12) { ObjectTeamCard(); ObjectShareCard() }.padding(20) }.background { MeshBackground() }
        case .project: ProjectsTabView()
        case .media: ObjectMediaView()
        case .export: ExportSendSheet(planID: nil)
        case .manualRoom: MaketManualRoomView()
        case .planFromImage: PlanFromImageView()
        case .measure: MeasureHubView()
        case .camera: MaketCameraScreen()
        case .plans: MaketPlanLibraryView(workspaceID: store.activeProjectID ?? AppStore.looseWorkID)
        case .stage(let stage): StageScreenView(stage: stage)
        case .room(let id): RoomScreenView(planID: id)
        case .roomDetail(let id): FloorPlanDetailView(planID: id)
        }
    }
}

/// Действия этапа: одна главная кнопка и одна запасная — общие для «Сейчас», экранов этапов и шторки.
struct MaketStageAction {
    /// Русский ключ.
    let title: String
    let icon: String
    let run: () -> Void
}

@MainActor enum MaketStageActions {
    /// Главная и запасная кнопки этапа. `open` — функция витрины по id, `push` — экран «Макет», `studio` — 3D‑студия.
    static func pair(_ stage: MaketStage, store: AppStore, open: @escaping (String) -> Void,
                     push: @escaping (MaketRoute) -> Void, studio: @escaping () -> Void) -> (MaketStageAction, MaketStageAction) {
        switch stage {
        case .obmer:
            return (MaketStageAction(title: "Снять комнату", icon: "viewfinder") {
                        if MaketCamera.gate { push(.camera) } else { store.showRoomScan = true }
                    },
                    MaketStageAction(title: "Ввести размеры", icon: "ruler") { push(.manualRoom) })
        case .dizain:
            return (MaketStageAction(title: "Примерить стиль", icon: "sparkles") { open("roomDesign") },
                    MaketStageAction(title: "3D‑студия", icon: "cube") { studio() })
        case .smeta:
            return (MaketStageAction(title: "Экспорт и отправка", icon: "square.and.arrow.up") { push(.export) },
                    MaketStageAction(title: "Все позиции", icon: "list.bullet.rectangle") { MoneyHubSection.estimate.open(in: store) })
        case .zakupka:
            return (MaketStageAction(title: "Список покупок", icon: "cart") { push(.shopping) },
                    MaketStageAction(title: "Чек в траты", icon: "receipt") { open("receipt") })
        case .remont:
            return (MaketStageAction(title: "Задачи", icon: "checklist") { push(.tasks) },
                    MaketStageAction(title: "Фото работ", icon: "camera") { push(.media) })
        case .priemka:
            return (MaketStageAction(title: "Чек‑лист", icon: "checkmark.shield") { open("acceptance") },
                    MaketStageAction(title: "Сверка по LiDAR", icon: "viewfinder") { open("lidarAcceptance") })
        }
    }
}

struct ObjectScreenView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var smeta = DocEstimateCenter.shared
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var network = MaketNetwork.shared

    enum SheetTab: Hashable { case stages, rooms, money, team, files }

    @State private var threeD = true
    @State private var selected: UUID?
    @State private var tab: SheetTab? = nil
    @State private var route: MaketRoute?
    @State private var launch: ShowcaseItem?
    @State private var watch: ShowcaseStart?
    @State private var liveWalk: HomeLiveWalk?
    @State private var after: FloorPlan?
    @State private var switching = false
    @State private var newObject = false
    @State private var newName = ""
    @State private var export = false
    @State private var joining = false
    @State private var engineering = false

    private var path: MaketPath { MaketPath.active(store) }
    private var rooms: [MaketRoomInfo] { MaketRoomInfo.all(plans: store.floorPlans, tasks: store.projectTasks) }
    private var selectedPlan: FloorPlan? { selected.flatMap { id in store.floorPlans.first { $0.id == id } } }
    private var expanded: Bool { tab != nil }

    var body: some View {
        let path = self.path
        let rooms = self.rooms
        let layout = MaketLayout(plans: store.floorPlans)
        GeometryReader { geo in
            // Пустой объект: в шторке три способа начать — она встаёт по их высоте (в 200 pt второй и третий уходили за край).
            let natural = !expanded && layoutEmpty
            let sheetHeight: CGFloat = expanded ? geo.size.height * 0.62 : (selectedPlan != nil ? 290 : 200)
            ZStack(alignment: .top) {
                MeshBackground()
                if layout.isEmpty {
                    emptyModel(compact: natural)
                        .frame(maxWidth: .infinity)
                        .padding(.top, natural ? 84 : 150)
                } else {
                    MaketModelView(layout: layout, rooms: rooms, threeD: threeD, selected: $selected,
                                   compactChips: expanded,
                                   insets: EdgeInsets(top: expanded ? 120 : 150, leading: 16,
                                                      bottom: sheetHeight + (expanded ? 0 : 70), trailing: expanded ? 16 : 96))
                        .ignoresSafeArea(edges: .bottom)
                }
                VStack(spacing: 12) {
                    topBar(path)
                    if !layout.isEmpty {
                        HStack(spacing: 8) {
                            MaketSegments(selection: $threeD, items: [(false, "2D", nil), (true, "3D", "cube")])
                            Button { engineering = true } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "bolt.horizontal").font(.subheadline.weight(.bold))
                                    Text("Сети").font(.headline.weight(.bold)).lineLimit(1)
                                }
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 48)
                                .glassPanel(in: MaketPlate(), chip: true)
                                .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
                                .contentShape(MaketPlate())
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.96))
                            .accessibilityLabel(Text("Инженерные сети"))
                            .accessibilityHint(Text("Проводка, трубы, щиток — по нормам"))
                        }
                    }
                    if !network.online && !expanded { MaketOfflineBanner() }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }
            .overlay(alignment: .trailing) {
                if !expanded && !layout.isEmpty {
                    tools.padding(.trailing, 12).padding(.bottom, sheetHeight * 0.4)
                }
            }
            .overlay(alignment: .bottom) {
                VStack(alignment: .trailing, spacing: 12) {
                    if !expanded { NikaCapsule().padding(.trailing, 16) }
                    sheet(path, rooms: rooms)
                        .frame(height: natural ? nil : sheetHeight, alignment: .top)
                        .fixedSize(horizontal: false, vertical: natural)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: expanded)
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: selected)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Объект")
        .navigationDestination(item: $route) { MaketRouteScreen(route: $0) }
        .navigationDestination(isPresented: $engineering) { EngineeringScreen() }
        // «Экспорт и отправка» — листом поверх экрана, а не переходом.
        .onChange(of: route) { _, next in if next == .export { route = nil; export = true } }
        .sheet(isPresented: $export) { ExportSendSheet(planID: selected) }
        .sheet(isPresented: $joining) { MaketJoinByCodeSheet() }
        .modifier(FeatureLauncher(open: $launch, watch: $watch))
        .fullScreenCover(item: $liveWalk) { walk in
            if let plan = walk.plan { WalkthroughView(plan: plan) } else { WalkHouseView.any(walk.apartment) }
        }
        .sheet(item: $after) { plan in
            MaketAfterSheet(plan: plan) { route = .roomDetail(plan.id) }
                .presentationDetents([.large])
        }
        .confirmationDialog("Объекты", isPresented: $switching) {
            ForEach(store.objects) { object in
                Button(object.displayName) { store.selectProject(object.id); selected = nil }
            }
            Button("Новый объект") { newObject = true }
        }
        .alert("Новый объект", isPresented: $newObject) {
            TextField("Например, дача", text: $newName)
            Button("Создать") { store.createProject(name: newName, address: ""); newName = "" }
            Button("Отмена", role: .cancel) { newName = "" }
        }
    }

    // MARK: Шапка

    private func topBar(_ path: MaketPath) -> some View {
        let area = path.area >= 0.5 ? " · " + Units.area(path.area, digits: 0) : ""
        // «Фото и файлы» и «Команда» — вкладки шторки внизу, в меню «Ещё» их не дублируем.
        return MaketTopBar(title: store.projectDisplayName, subtitle: path.stepLine + area, trailingCaption: "Ещё",
                           back: { dismiss() }, titleAction: { switching = true }) {
            Button { route = .project } label: { Label("Все разделы объекта", systemImage: "square.grid.2x2") }
            Button { route = .export } label: { Label("Экспорт и отправка", systemImage: "square.and.arrow.up") }
            Button { engineering = true } label: { Label("Инженерные сети", systemImage: "bolt.horizontal") }
            Divider()
            Button { newObject = true } label: { Label("Новый объект", systemImage: "plus") }
            Button { joining = true } label: { Label("Открыть по коду", systemImage: "key") }
        }
    }

    // MARK: Пустой объект

    private func emptyModel(compact: Bool) -> some View {
        VStack(spacing: compact ? 10 : 14) {
            MaketEmptyPlot(size: compact ? 110 : 190)
            Text("Здесь будет ваша квартира").font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Text("Снимите комнаты камерой — макет и план соберутся сами")
                .font(.body).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .padding(.horizontal, 30)
        }
    }

    // MARK: Столбик кнопок

    private var tools: some View {
        MaketToolColumn(items: [
            MaketToolItem(id: "walk", title: "Прогулка", symbol: "figure.walk") { openWalk() },
            MaketToolItem(id: "photo", title: "Фото", symbol: "camera") { route = .media },
            MaketToolItem(id: "layers", title: "План", symbol: "square.3.layers.3d") { openStudio(.plan) },
            MaketToolItem(id: "edit", title: "Студия", symbol: "cube") { openStudio(.inside) }
        ])
    }

    // MARK: Шторка

    @ViewBuilder private func sheet(_ path: MaketPath, rooms: [MaketRoomInfo]) -> some View {
        VStack(spacing: 0) {
            Button { withAnimation { tab = expanded ? nil : .stages } } label: { Color.clear.frame(height: 14) }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(expanded ? "Свернуть" : "Развернуть"))
            if let plan = selectedPlan, !expanded {
                roomCard(plan, info: rooms.first { $0.id == plan.id })
            } else if layoutEmpty {
                startList
            } else {
                nowRow(path)
            }
            Divider().overlay(Theme.hairline)
            tabs
            if expanded {
                ScrollView {
                    switch tab {
                    case .stages: stagesList(path)
                    case .rooms: roomsGrid(rooms)
                    case .money: moneyPane
                    case .team: teamPane
                    case .files: filesPane
                    case nil: EmptyView()
                    }
                }
                .scrollIndicators(.hidden)
            }
            Spacer(minLength: 0)
        }
        .maketSheet()
    }

    private var layoutEmpty: Bool { store.floorPlans.isEmpty }

    /// «Сейчас»: ближайшая задача со сроком или текущий этап, и одна кнопка.
    private func nowRow(_ path: MaketPath) -> some View {
        let stage = path.current ?? .priemka
        let dated = store.projectTasks.filter { $0.status != .done && $0.dueDate != nil }
            .min { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
        let action = MaketStageActions.pair(stage, store: store, open: open, push: { route = $0 }, studio: { openStudio(.inside) }).0
        return HStack(spacing: 12) {
            MaketIcon(asset: stage.asset, symbol: stage.symbol, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "clock").font(.caption.weight(.bold))
                    if let due = dated?.dueDate {
                        Text(String(format: "Сейчас · %@".tr, due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))))
                    } else {
                        Text(String(format: "Что дальше · этап %lld из %lld".tr, stage.number, MaketStage.allCases.count))
                    }
                }
                .font(.footnote.weight(.bold)).foregroundStyle(Theme.warning)
                Text(dated?.title ?? stage.title.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
            }
            Spacer(minLength: 6)
            if dated != nil {
                MaketButton(title: "Задачи", icon: "checklist") { route = .tasks }
            } else {
                MaketButton(title: action.title, icon: action.icon, action: action.run).maketShine()
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    /// Пустой объект: «С чего начать» — шаг 1 из 6 и три способа списком (как на макете).
    private var startList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("С чего начать").font(.title2.weight(.bold)).foregroundStyle(Theme.ink)
                Spacer()
                Text("шаг 1 · Обмер").font(.subheadline).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 4) {
                ForEach(0..<6, id: \.self) { index in
                    MaketPlate().fill(index == 0 ? Theme.fill : Theme.track).frame(height: 6)
                }
            }
            VStack(spacing: 0) {
                startRow("i3d_scan", "viewfinder", "Скан камерой", "2 минуты на комнату · ±1 см · бесплатно", badge: "Советуем") { scan() }
                Divider().overlay(Theme.hairline)
                startRow("i3d_dims", "ruler", "Ввести размеры", "рулеткой и вручную · бесплатно") { route = .manualRoom }
                Divider().overlay(Theme.hairline)
                startRow("i3d_plan_image", "doc.viewfinder", "План по фото", "фото плана из БТИ",
                         price: "ИИ · " + MaketPrice.label(MaketPrice.credits(.planPhoto))) { route = .planFromImage }
            }
            .padding(.horizontal, 12)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    private func startRow(_ asset: String, _ symbol: String, _ title: String, _ detail: String, badge: String? = nil, price: String? = nil,
                          action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                MaketIcon(asset: asset, symbol: symbol, size: 50)
                VStack(alignment: .leading, spacing: 2) {
                    MaketTitleBadge(title: title, badge: badge, font: .body.weight(.semibold))
                    Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 4)
                if let price {
                    Text(price).font(.footnote.weight(.bold)).foregroundStyle(Theme.assistant)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Theme.assistantTint, in: MaketPlate())
                } else {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                }
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            MaketSheetTab(title: "Этапы", symbol: "point.topleft.down.to.point.bottomright.curvepath", on: tab == .stages) { toggle(.stages) }
            MaketSheetTab(title: "Комнаты", symbol: "square.split.2x2", on: tab == .rooms) { toggle(.rooms) }
            MaketSheetTab(title: "Деньги", symbol: "banknote", on: tab == .money) { toggle(.money) }
            MaketSheetTab(title: "Команда", symbol: "person.2", on: tab == .team) { toggle(.team) }
            MaketSheetTab(title: "Файлы", symbol: "folder", on: tab == .files) { toggle(.files) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func toggle(_ next: SheetTab) {
        withAnimation { tab = tab == next ? nil : next }
        if next == .rooms || next == .stages { selected = nil }
    }

    // MARK: Этапы

    private func stagesList(_ path: MaketPath) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Путь объекта").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                Spacer()
                Text(path.current.map { String(format: "шаг %lld из %lld".tr, $0.number, MaketStage.allCases.count) } ?? "Все этапы пройдены".tr)
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            VStack(spacing: 0) {
                ForEach(MaketStage.allCases) { stage in
                    Button { route = .stage(stage) } label: { stageRow(stage, path: path) }
                        .buttonStyle(PremiumPressStyle())
                    if stage != .priemka { Divider().padding(.leading, 78) }
                }
            }
            .padding(.horizontal, 12)
            .softCard(radius: 26)
        }
        .padding(16)
    }

    private func stageRow(_ stage: MaketStage, path: MaketPath) -> some View {
        let now = path.current == stage
        return HStack(spacing: 12) {
            MaketIcon(asset: stage.asset, symbol: stage.symbol, size: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "\(stage.number) · " + stage.title.tr).font(.headline).foregroundStyle(Theme.ink)
                Text(path.detail(stage)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                if now && path.progress(stage) > 0 {
                    ProgressView(value: path.progress(stage))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if path.isDone(stage) {
                Image(systemName: "checkmark").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.accent)
                    .frame(width: 34, height: 34).background(Theme.accentTint, in: MaketPlate())
                    .accessibilityLabel(Text("Готово"))
            } else if now {
                Text("сейчас").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Theme.fill, in: MaketPlate())
            } else {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, now ? 8 : 0)
        .background {
            if now {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accentTint)
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1.5))
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: Комнаты

    private func roomsGrid(_ rooms: [MaketRoomInfo]) -> some View {
        let done = rooms.filter { $0.status == .done }.count
        let working = rooms.filter { $0.status == .progress }.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Комнаты").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                Spacer()
                Text(String(format: "готово: %lld · в работе: %lld".tr, done, working)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            // Все сканы и планы объекта списком: объединить, перенести, разделить, удалить.
            Button { route = .plans } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up").font(.subheadline.weight(.bold))
                    Text("Сканы и планы").font(.subheadline.weight(.semibold))
                    Spacer(minLength: 4)
                    Text("объединить, перенести, удалить").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                }
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).frame(minHeight: 46)
                .glassPanel(in: MaketPlate(), chip: true)
                .contentShape(MaketPlate())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(rooms) { room in
                    Button { route = .room(room.id) } label: { MaketRoomCard(room: room) }
                        .buttonStyle(PremiumCardPressStyle())
                }
                Button { scan() } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(Theme.accent)
                        Text("Добавить комнату").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    }
                    .frame(maxWidth: .infinity, minHeight: 170)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1.5, dash: [6, 6])))
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
            }
        }
        .padding(16)
    }

    // MARK: Деньги, команда, файлы — в шторке

    private func paneHeader(_ title: String, note: String? = nil, link: String? = nil, action: (() -> Void)? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.tr).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
            Spacer()
            if let link, let action {
                Button(link.tr, action: action).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
            } else if let note {
                Text(note).font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
    }

    /// Деньги: потрачено из плана, ближайший платёж и что купить (как на макете); «Подробно» — вкладка «Деньги».
    private var moneyPane: some View {
        let planned = store.budgetPlanned
        let spent = store.budgetActual
        let over = planned > 0 && spent > planned
        let stages = store.paymentStages
        let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        let next = stages.enumerated().filter { store.paymentPaid($0.element) == nil }
            .min { ($0.element.due ?? .distantFuture) < ($1.element.due ?? .distantFuture) }
        let projectKey = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        let toBuy = (ShoppingListStore().load(projectKey)?.items ?? []).filter { !$0.isBought }
        var payCaption = "Платежи".tr
        var payValue = "—"
        var payDetail = "этапов оплаты нет".tr
        if let next {
            let stage = next.element
            if let due = stage.due {
                payCaption = String(format: "Платёж · %@".tr, due.formatted(.dateTime.weekday(.abbreviated).day()))
            } else {
                payCaption = "Платёж".tr
            }
            let amount = next.offset < amounts.count ? amounts[next.offset] : 0
            payValue = amount > 0 ? CalculationEngine.money(amount) : stage.title.tr
            payDetail = (stage.payee.isEmpty ? "" : stage.payee + " · ") + stage.title.tr
        }
        let buyDetail = toBuy.first?.name ?? "закупка".tr
        return VStack(alignment: .leading, spacing: 12) {
            paneHeader("Деньги", link: "Подробно") { MoneyHubSection.spending.open(in: store) }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Потрачено").font(.subheadline).foregroundStyle(Theme.muted)
                    Spacer()
                    if planned > 0 {
                        Label(over ? String(format: "перерасход · %@".tr, LiveHomeMoney.short(spent - planned))
                                   : String(format: "укладываемся · запас %@".tr, LiveHomeMoney.short(planned - spent)),
                              systemImage: over ? "exclamationmark.triangle" : "checkmark")
                            .font(.footnote.weight(.bold)).foregroundStyle(over ? Theme.danger : Theme.accentDeep)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(spent > 0 ? LiveHomeMoney.short(spent) : "—").font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if planned > 0 { Text(String(format: "из %@".tr, LiveHomeMoney.short(planned))).font(.title3).foregroundStyle(Theme.muted) }
                }
                if planned > 0 {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            MaketPlate().fill(Theme.track)
                            MaketPlate().fill(over ? Theme.danger : Theme.fill).frame(width: proxy.size.width * CGFloat(min(spent / planned, 1)))
                        }
                    }
                    .frame(height: 8)
                }
                HStack(spacing: 10) {
                    Button { MoneyHubSection.payments.open(in: store) } label: {
                        miniCard(payCaption, payValue, payDetail)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                    Button { route = .shopping } label: {
                        miniCard("Купить".tr, String(format: "%lld поз.".tr, toBuy.count), buyDetail)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                }
            }
            .padding(14)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
        }
        .padding(16)
    }

    private func miniCard(_ caption: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            Text(value).font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Команда: кто на объекте — имя, роль, заметка; «Работы» — вкладка работ.
    private var teamPane: some View {
        let team = store.projectTeam
        let tints: [(Color, Color)] = [(Theme.accentTint, Theme.accentDeep), (Theme.panelRaised, Theme.warning), (Theme.assistantTint, Theme.assistant)]
        return VStack(alignment: .leading, spacing: 12) {
            paneHeader("Команда", link: "Работы") { store.tab = 3 }
            VStack(spacing: 0) {
                ForEach(Array(team.enumerated()), id: \.element.id) { index, member in
                    Button { route = .team } label: {
                        HStack(spacing: 12) {
                            let tint = tints[index % tints.count]
                            let roleText: String = Self.roleLine(member)
                            Text(Self.initials(member.name)).font(.subheadline.weight(.bold)).foregroundStyle(tint.1)
                                .frame(width: 44, height: 44).background(tint.0, in: MaketPlate())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(member.name + roleText)
                                    .font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                Text(member.note ?? member.phone ?? "").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if member.id != team.last?.id { Divider().overlay(Theme.hairline) }
                }
                Button { route = .team } label: {
                    Label(team.isEmpty ? "Позвать мастера или семью" : "Добавить в команду", systemImage: "person.badge.plus")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
        }
        .padding(16)
    }

    /// « · плиточник» — роль участника строчными (своя подпись — как есть).
    static func roleLine(_ member: ObjectTeamMember) -> String {
        if let role = ContactRole(rawValue: member.role) { return " · " + role.title.tr.lowercased() }
        return member.role.isEmpty ? "" : " · " + member.role
    }

    static func initials(_ name: String) -> String {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
        return letters.isEmpty ? "?" : letters
    }

    /// Файлы: экспорт и отправка, фото и документы объекта.
    private var filesPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            paneHeader("Файлы", note: String(format: "%lld фото".tr, store.projectPhotos.count))
            VStack(spacing: 0) {
                fileRow("square.and.arrow.up", "Экспорт и отправка", "PDF, Excel, план, IFC и STEP") { export = true }
                Divider().overlay(Theme.hairline)
                fileRow("photo.on.rectangle", "Фото и файлы", "фото работ, скрытые работы, чеки") { route = .media }
                Divider().overlay(Theme.hairline)
                fileRow("doc.text", "Договоры и акты", "акты приёмки, договоры, КП") { route = .project }
            }
            .padding(.horizontal, 14)
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
        }
        .padding(16)
    }

    private func fileRow(_ symbol: String, _ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.body).foregroundStyle(Theme.ink)
                    .frame(width: 40, height: 40).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Выбранная комната

    private func roomCard(_ plan: FloorPlan, info: MaketRoomInfo?) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                MaketRoomThumb(planID: plan.id, size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: plan.name.tr + " · " + Units.area(plan.area, digits: 1))
                        .font(.title3.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                    if let info {
                        HStack(spacing: 6) {
                            MaketStatusDot(status: info.status, size: 20)
                            Text(info.statusTitle.tr).font(.subheadline.weight(.semibold)).foregroundStyle(info.status.ink)
                        }
                    }
                }
                Spacer(minLength: 4)
                Button { withAnimation(.snappy) { selected = nil } } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        .frame(width: 40, height: 40).background(Theme.panelRaised, in: MaketPlate())
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .accessibilityLabel(Text("Закрыть"))
            }
            HStack(spacing: 10) {
                MaketButton(title: "Открыть комнату", fill: true) { route = .room(plan.id) }
                MaketButton(title: "Как станет", icon: "sparkles", primary: false) { after = plan }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    // MARK: Пульт

    private func open(_ id: String) { launch = ShowcaseItem.all.first { $0.id == id } }

    /// Скан комнаты; камера запрещена — экран «Нет доступа к камере».
    private func scan() {
        if MaketCamera.gate { route = .camera } else { store.showRoomScan = true }
    }

    private var latestPlan: FloorPlan? {
        store.floorPlans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
    }

    private func openStudio(_ mode: AssistantStudioMode) {
        guard let plan = selectedPlan ?? latestPlan else { AssistantBus.shared.openStudio(demo: true, mode: mode); return }
        if let apartmentID = plan.apartmentID, store.apartments.contains(where: { $0.id == apartmentID }) {
            AssistantBus.shared.openStudio(apartmentID: apartmentID, mode: mode)
        } else {
            AssistantBus.shared.openStudio(planID: plan.id, mode: mode)
        }
    }

    private func openWalk() {
        guard let plan = selectedPlan ?? latestPlan else { open("walk"); return }
        if let id = plan.apartmentID, let apartment = store.apartments.first(where: { $0.id == id }) {
            liveWalk = HomeLiveWalk(apartment: apartment, plan: nil)
        } else {
            liveWalk = HomeLiveWalk(apartment: DemoContent.apartment(), plan: plan)
        }
    }
}

// MARK: - Карточка комнаты и миниатюра

/// Миниатюра комнаты: «как станет» (рендер), иначе 3D‑снимок модели, иначе иконка на гипсе.
struct MaketRoomThumb: View {
    let planID: UUID
    var size: CGFloat = 72
    var height: CGFloat? = nil
    @EnvironmentObject private var store: AppStore
    @State private var image: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(size, height ?? size) * 0.24, style: .continuous)
        ZStack {
            Theme.gypsum
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "square.split.bottomrightquarter")
                    .font(.system(size: min(size, height ?? size) * 0.42, weight: .medium)).foregroundStyle(Theme.muted)
            }
        }
        .frame(width: size, height: height ?? size)
        .clipShape(shape)
        .accessibilityHidden(true)
        .task(id: planID) {
            if let look = RoomLookStore.load(planID) { image = look; return }
            if let plan = store.floorPlans.first(where: { $0.id == planID }) {
                if let cached = ObjectModelSnapshot.cached(plan) { image = cached; return }
                let made = await Task.detached(priority: .utility) { ObjectModelSnapshot.make(plan) }.value
                if let made { image = made }
            }
        }
    }
}

/// Карточка комнаты в шторке: картинка со статусом, название и площадь.
struct MaketRoomCard: View {
    let room: MaketRoomInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { proxy in
                MaketRoomThumb(planID: room.id, size: proxy.size.width, height: 110)
            }
            .frame(height: 110)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 5) {
                    MaketStatusDot(status: room.status, size: 18)
                    Text(room.statusTitle.tr).font(.footnote.weight(.bold)).foregroundStyle(room.status.ink).lineLimit(1)
                }
                .padding(.leading, 4).padding(.trailing, 10).padding(.vertical, 4)
                .glassPanel(in: MaketPlate(), chip: true)
                .padding(8)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(room.name).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                Text(Units.area(room.area, digits: 1)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .padding(12)
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
        .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 5)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - «Как станет»

/// «Как станет»: последний рендер или примерка отделки комнаты; нет — предложение подобрать стиль.
struct MaketAfterSheet: View {
    let plan: FloorPlan
    var openDesign: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Как станет").font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                    Text(plan.name.tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        .frame(width: 40, height: 40).background(Theme.panelRaised, in: MaketPlate())
                }
                .accessibilityLabel(Text("Закрыть"))
            }
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        Text("Сделано ИИ").font(.footnote.weight(.bold)).foregroundStyle(Theme.assistant)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.assistantTint, in: MaketPlate()).padding(12)
                    }
            } else if loaded {
                VStack(spacing: 12) {
                    MaketIcon(asset: "i3d_photo_design", symbol: "sparkles", size: 90)
                    Text("Пока нет картинки «как станет»").font(.headline).foregroundStyle(Theme.ink)
                    Text("Подберите стиль — ИИ нарисует комнату по вашему плану").font(.subheadline)
                        .foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 30)
            } else {
                MaketStateView(kind: .loading) { dismiss() }
            }
            Spacer(minLength: 0)
            MaketButton(title: image == nil ? "Подобрать стиль" : "Дизайн комнаты", icon: "sparkles", fill: true) {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { openDesign() }
            }
        }
        .padding(20)
        .background { MeshBackground() }
        .task {
            if let look = RoomLookStore.load(plan.id) { image = look }
            else { image = await ObjectVisuals.latestRender(object: nil, plans: [plan]) }
            loaded = true
        }
    }
}
