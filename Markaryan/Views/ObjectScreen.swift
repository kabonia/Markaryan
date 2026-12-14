import SwiftUI
import UIKit

// MARK: - Экран объекта в стиле «Макет»
// Как в студии и Planner 5D: квартира на весь экран, переключатель 2D / 3D, столбик стеклянных кнопок справа,
// снизу шторка с разделами «Этапы» и «Комнаты» (и «Деньги», «Команда», «Файлы»). Касание комнаты выделяет её —
// шторка показывает комнату и «Открыть комнату». Ника — капсула «Спросить Нику» внизу справа.

/// Куда ведут экраны «Макет» (объект, этапы, комната).
enum MaketRoute: Hashable, Identifiable {
    case tasks, shopping, team, project, media, export, manualRoom, planFromImage, camera, measure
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

    var body: some View {
        switch route {
        case .tasks: ProjectTasksView()
        case .shopping: ShoppingListView()
        case .team: ScrollView { ObjectTeamCard().padding(20) }.background { Theme.background.ignoresSafeArea() }
        case .project: ProjectsTabView()
        case .media: ObjectMediaView()
        case .export: ExportSendSheet(planID: nil)
        case .manualRoom: MaketManualRoomView()
        case .planFromImage: PlanFromImageView()
        case .measure: MeasureHubView()
        case .camera: MaketCameraScreen()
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
                        if MaketCamera.blocked { push(.camera) } else { store.showRoomScan = true }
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

    enum SheetTab: Hashable { case stages, rooms, team }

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

    private var path: MaketPath { MaketPath.active(store) }
    private var rooms: [MaketRoomInfo] { MaketRoomInfo.all(plans: store.floorPlans, tasks: store.projectTasks) }
    private var selectedPlan: FloorPlan? { selected.flatMap { id in store.floorPlans.first { $0.id == id } } }
    private var expanded: Bool { tab != nil }

    var body: some View {
        let path = self.path
        let rooms = self.rooms
        let layout = MaketLayout(plans: store.floorPlans)
        GeometryReader { geo in
            let sheetHeight: CGFloat = expanded ? geo.size.height * 0.62 : (selectedPlan != nil ? 290 : 200)
            ZStack(alignment: .top) {
                Theme.background.ignoresSafeArea()
                if layout.isEmpty {
                    emptyModel
                        .frame(maxWidth: .infinity)
                        .padding(.top, 150)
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
                        MaketSegments(selection: $threeD, items: [(false, "2D", nil), (true, "3D", "cube")])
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
                        .frame(height: sheetHeight, alignment: .top)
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
        // «Экспорт и отправка» — листом поверх экрана, а не переходом.
        .onChange(of: route) { _, next in if next == .export { route = nil; export = true } }
        .sheet(isPresented: $export) { ExportSendSheet(planID: selected) }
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
        return MaketTopBar(title: store.projectDisplayName, subtitle: path.stepLine + area,
                           back: { dismiss() }, titleAction: { switching = true }) {
            Button { route = .project } label: { Label("Все разделы объекта", systemImage: "square.grid.2x2") }
            Button { route = .media } label: { Label("Фото и файлы", systemImage: "photo.on.rectangle") }
            Button { route = .export } label: { Label("Экспорт и отправка", systemImage: "square.and.arrow.up") }
            Button { route = .team } label: { Label("Команда", systemImage: "person.2") }
            Divider()
            Button { newObject = true } label: { Label("Новый объект", systemImage: "plus") }
        }
    }

    // MARK: Пустой объект

    private var emptyModel: some View {
        VStack(spacing: 14) {
            MaketEmptyPlot(size: 190)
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
            MaketToolItem(id: "layers", title: "Слои", symbol: "square.3.layers.3d") { openStudio(.plan) },
            MaketToolItem(id: "edit", title: "Править", symbol: "pencil") { openStudio(.inside) }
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
                    case .team: ObjectTeamCard().padding(16)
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
                        Text(String(format: "Сейчас · этап %lld из %lld".tr, stage.number, MaketStage.allCases.count))
                    }
                }
                .font(.footnote.weight(.bold)).foregroundStyle(Theme.warning)
                Text(dated?.title ?? stage.title.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
            }
            Spacer(minLength: 6)
            if dated != nil {
                MaketButton(title: "Задачи") { route = .tasks }
            } else {
                MaketButton(title: action.title, action: action.run)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    /// Пустой объект: «С чего начать» — три способа.
    private var startList: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("С чего начать").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                Spacer()
                Text("шаг 1 · Обмер").font(.subheadline).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 12) {
                Button { scan() } label: { startChip("Скан камерой", asset: "i3d_scan") }
                Button { route = .manualRoom } label: { startChip("Ввести размеры", asset: "i3d_dims") }
                Button { route = .planFromImage } label: { startChip("План по фото", asset: "i3d_plan_image") }
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    private func startChip(_ title: String, asset: String) -> some View {
        VStack(spacing: 6) {
            MaketIcon(asset: asset, size: 50)
            Text(title.tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            MaketSheetTab(title: "Этапы", symbol: "point.topleft.down.to.point.bottomright.curvepath", on: tab == .stages) { toggle(.stages) }
            MaketSheetTab(title: "Комнаты", symbol: "square.split.2x2", on: tab == .rooms) { toggle(.rooms) }
            MaketSheetTab(title: "Деньги", symbol: "banknote", on: false) { MoneyHubSection.spending.open(in: store) }
            MaketSheetTab(title: "Команда", symbol: "person.2", on: tab == .team) { toggle(.team) }
            MaketSheetTab(title: "Файлы", symbol: "folder", on: false) { route = .media }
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
                    ProgressView(value: path.progress(stage)).tint(Theme.accent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if path.isDone(stage) {
                Image(systemName: "checkmark").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.accent)
                    .frame(width: 34, height: 34).background(Theme.accentTint, in: Circle())
                    .accessibilityLabel(Text("Готово"))
            } else if now {
                Text("сейчас").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Theme.accent, in: Capsule())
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
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1.5, dash: [6, 6])))
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
            }
        }
        .padding(16)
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
                        .frame(width: 40, height: 40).background(Theme.panelRaised, in: Circle())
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
        if MaketCamera.blocked { route = .camera } else { store.showRoomScan = true }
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
                Image("i3d_apartment").resizable().scaledToFit().padding(min(size, height ?? size) * 0.14)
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
                    Text(room.statusTitle.tr).font(.caption.weight(.bold)).foregroundStyle(room.status.ink).lineLimit(1)
                }
                .padding(.leading, 4).padding(.trailing, 10).padding(.vertical, 4)
                .background(Theme.panel, in: Capsule())
                .padding(8)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(room.name).font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                Text(Units.area(room.area, digits: 1)).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .padding(12)
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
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
                        .frame(width: 40, height: 40).background(Theme.panelRaised, in: Circle())
                }
                .accessibilityLabel(Text("Закрыть"))
            }
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        Text("Сделано ИИ").font(.caption.weight(.bold)).foregroundStyle(Theme.assistant)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.assistantTint, in: Capsule()).padding(12)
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
        .background { Theme.background.ignoresSafeArea() }
        .task {
            if let look = RoomLookStore.load(plan.id) { image = look }
            else { image = await ObjectVisuals.latestRender(object: nil, plans: [plan]) }
            loaded = true
        }
    }
}
