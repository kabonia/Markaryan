import SwiftUI
import SceneKit
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Студия: 2D и 3D как полноценное приложение внутри приложения (STUDIO_PLAN.md)

/// Открыть студию из приложения: комната (с её квартирой), квартира целиком, дом снаружи или демо «Дом в соснах».
struct ProStudioScreen: View {
    @EnvironmentObject private var store: AppStore
    var planID: FloorPlan.ID? = nil
    var proposalID: UUID? = nil
    var apartmentID: UUID? = nil
    var house: HouseResult? = nil
    var startOutside = false
    /// Демо‑проект «Дом в соснах» (бесплатно, ничего не сохраняет).
    var demo = false
    var startMode: ProStudioController.Mode? = nil
    var startPanel: StudioPanel? = nil
    var startPlanTool: StudioPlanTool? = nil

    var body: some View {
        if showsDemo {
            let project = StudioDemo.project()
            ProStudioView(plans: project.plans, focus: project.plans.first.map { ($0.id, nil) }, title: project.title, house: project.house,
                          startOutside: startOutside, persist: false, startMode: startMode, startPanel: startPanel, startPlanTool: startPlanTool, isDemo: true)
        } else {
            let plans = rooms
            let focusID = planID ?? (house == nil && apartmentID == nil ? latest?.id : nil)
            let first = plans.first { $0.id == focusID } ?? plans.first
            let title = first?.apartmentName ?? first?.name ?? (house != nil ? "Мой дом".tr : "3D‑студия".tr)
            ProStudioView(plans: plans, focus: first.map { ($0.id, $0.id == planID ? proposalID : nil) }, title: title,
                          house: house, startOutside: startOutside || plans.isEmpty, persist: true,
                          startMode: startMode, startPanel: startPanel, startPlanTool: startPlanTool)
        }
    }

    /// Ни плана, ни квартиры, ни дома, а у человека ещё нет планов — показываем демо.
    private var showsDemo: Bool {
        demo || (planID == nil && apartmentID == nil && house == nil && store.floorPlans.isEmpty)
    }

    /// Последний изменённый план — когда студию открыли без проекта.
    private var latest: FloorPlan? {
        store.floorPlans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
    }

    private var rooms: [FloorPlan] {
        if let apartmentID { return store.floorPlans.filter { $0.apartmentID == apartmentID }.sorted { $0.createdAt < $1.createdAt } }
        let id = planID ?? (house == nil ? latest?.id : nil)
        guard let id, let plan = store.floorPlans.first(where: { $0.id == id }) else { return [] }
        if let apartment = plan.apartmentID { return store.floorPlans.filter { $0.apartmentID == apartment }.sorted { $0.createdAt < $1.createdAt } }
        return [plan]
    }
}

extension ProStudioScreen {
    /// Запрос из любого места (`AssistantBus.shared.openStudio`): план, квартира, демо, режим.
    init(request: StudioRequest) {
        self.init(planID: request.planID, apartmentID: request.apartmentID, demo: request.demo,
                  startMode: request.mode.map { ProStudioController.Mode($0) })
    }
}

struct ProStudioView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var studio: ProStudioController
    private let persist: Bool
    private let isDemo: Bool
    private let startPanel: StudioPanel?

    @State private var editOpenings: FloorPlan.ID?
    @State private var walk: StudioWalkTarget?
    @State private var render: UIImage?
    @State private var renderBusy = false
    @State private var library: [ImportedModels.Meta] = []
    // Мебель по фото и из файла
    @State private var photoMenu = false
    @State private var showCamera = false
    @State private var cameraImage: UIImage?
    @State private var showLibrary = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var showFiles = false
    @State private var importing: ModelImportDraft?
    @State private var recognizing = false
    @State private var showFileForYard = false
    // Подсказка первого входа, вопрос перед платным рендером, отметка «Сохранено»
    @ObservedObject private var billing = BillingCenter.shared
    @AppStorage("coach.proStudio") private var coachSeen = false
    @AppStorage("coach.studio2") private var coach2Seen = false
    @State private var renderAsk = false
    @State private var savedShown = false
    @State private var savedTick = 0
    // Студия как приложение: 2D, панели, экспорт, переименование
    @State private var planMounted = false
    @State private var fitToken = 0
    @State private var coachAnchor: CGPoint?
    @State private var share: StudioShareItem?
    @State private var renaming = false
    @State private var renameText = ""
    @State private var market: StudioMarketTarget?
    // Настоящая мебель: товар для выбранного предмета и «Мебель к покупке»
    @State private var shopTarget: StudioShopTarget?
    @State private var furnitureList = false
    @State private var wideLayout = false
    @State private var deltaChip: String?
    @State private var toastTick = 0
    // Хром: нижний лист вкладок, лист предмета, «Снимок этого вида», «Вид и привязки», «Свет и ракурс»
    @State private var sheetTab: StudioSheetTab?
    @State private var sheetDetent: StudioSheetDetent = .collapsed
    @State private var cardHeight: CGFloat = 73
    @State private var objectHeight: CGFloat = 0
    @State private var screenSize: CGSize = .zero
    @State private var safeInsets = EdgeInsets()
    @State private var renderSheet = false
    @State private var settingsOpen = false
    @State private var extrasOpen = false
    @State private var renderDraft = false
    @State private var renderCrop: StudioRenderAspect?
    // «ИИ‑дизайн»: ИИ‑дизайнер для комнаты в фокусе (как в карточке плана), концепция — сразу в студии
    @State private var designTarget: StudioDesignTarget?
    @State private var designBusy = false
    @AppStorage("studio.render.aspect") private var renderAspect: StudioRenderAspect = .standard
    /// Начальное состояние (снимки экрана, демо): вызывается, когда сцена уже на экране.
    private let configure: ((ProStudioController) -> Void)?

    @MainActor init(plans: [FloorPlan], focus: (FloorPlan.ID, UUID?)?, title: String, house: HouseResult?, startOutside: Bool, persist: Bool,
                    startMode: ProStudioController.Mode? = nil, startPanel: StudioPanel? = nil, startPlanTool: StudioPlanTool? = nil,
                    isDemo: Bool = false, setting: ObjectSetting? = nil, configure: ((ProStudioController) -> Void)? = nil) {
        self.persist = persist
        self.isDemo = isDemo
        self.startPanel = startPanel
        self.configure = configure
        // Внутри автозамыкания: студия и сцена дома строятся один раз, а не при каждой перерисовке родителя.
        // Тип объекта: пример «Дом в соснах» — дом; иначе — активный объект (квартира — без дома снаружи).
        let setting: ObjectSetting = setting ?? (isDemo ? .demoHouse : .forRooms(plans))
        _studio = StateObject(wrappedValue: Self.makeStudio(plans: plans, focus: focus, title: title, house: house, startOutside: startOutside,
                                                            startMode: startMode, startPlanTool: startPlanTool, setting: setting))
        _planMounted = State(initialValue: startMode == .plan || startPlanTool != nil)
    }

    @MainActor private static func makeStudio(plans: [FloorPlan], focus: (FloorPlan.ID, UUID?)?, title: String, house: HouseResult?,
                                               startOutside: Bool, startMode: ProStudioController.Mode?, startPlanTool: StudioPlanTool?,
                                               setting: ObjectSetting = .demoHouse) -> ProStudioController {
        let rooms = StudioRoom.rooms(plans, focus: focus.map { (room: $0.0, proposal: $0.1) })
        // Квартира и помещение: чужой образец дома снаружи не ставим (нет «Снаружи»); свой обмер дома — показываем.
        let sample = house == nil && setting.kind.inBuilding && !rooms.isEmpty ? nil : (house ?? DemoContent.house())
        let twin = sample.flatMap { result in
            HouseTwin.from(result).map(TwinEdits.applied).map { twin in
                TwinSceneController(twin: twin, look: HouseTwinEntry.look(result), stateKey: house == nil ? "studio-sample" : "")
            }
        }
        let controller = ProStudioController(rooms: rooms, title: title, twin: twin, twinIsSample: house == nil, startOutside: startOutside && twin != nil,
                                             plans: plans, setting: setting)
        // «Вид и привязки» (скрыть мебель) — у студии, не у витрины на главной.
        controller.followsViewPrefs = true
        if let focus, let index = rooms.firstIndex(where: { $0.id == focus.0 }) { controller.focus = index }
        // Режим запроса важнее «снаружи»; без комнат — только дом.
        if let startMode, (startMode == .outside && twin != nil) || (startMode != .outside && !rooms.isEmpty) { controller.mode = startMode }
        if let startPlanTool, !rooms.isEmpty {
            controller.mode = .plan
            controller.planTool = startPlanTool
        }
        return controller
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                stage
                chrome(geo)
                overlays
                // Миниатюра из каталога летит к месту предмета (касания проходят насквозь).
                WowFlyLayer()
            }
        }
        .background { layoutReader }
        .overlayPreferenceValue(StudioCoachTargets.self) { targets in
            ZStack {
                if studio.coachStep != nil {
                    StudioCoachOverlay(step: $studio.coachStep, targets: targets, anchor: coachAnchor) { finishCoach() }
                }
            }
        }
        .background(Self.stageColor.ignoresSafeArea())
        .background { sheetHost }
        .background { StudioAssistantHost(studio: studio) }
        .background { keyboardShortcuts }
        .background { chromeEvents }
        .statusBarHidden(false)
        .modifier(StudioIntroGate(active: configure == nil && !isDemo))
        .onAppear(perform: appear)
        .onDisappear(perform: disappear)
        .onReceive(AssistantBus.shared.studio) { handle($0) }
        // Голос внутри студии: что на экране (комнаты, предметы, стены, детали скана) и инструменты studio.*.
        .assistantScreen("studio", title: "3D‑студия".tr, tools: AssistantToolCatalog.studio,
                         details: { studio.voiceDetails() }, handle: { action in voicePerform(action) })
        .onChange(of: studio.mode) { _, mode in
            if mode == .plan { planMounted = true }
            publish()
        }
        .onChange(of: studio.focus) { _, _ in publish() }
        .onChange(of: studio.selection) { _, _ in publish() }
        .onChange(of: studio.revision) { _, _ in publish() }
        .onChange(of: studio.estimate.total) { old, new in showDelta(new - old) }
        .onChange(of: studio.toast) { _, text in scheduleToastHide(text) }
        .modifier(StudioPriceRefresh(studio: studio))
    }

    private static let stageColor = Color(red: 0.929, green: 0.937, blue: 0.953)

    private struct StudioWalkTarget: Identifiable {
        let id = UUID()
        var plan: FloorPlan?
        var apartment: Apartment?
        /// Дом в несколько этажей: прогулка по всему дому, начиная с этажа `level`.
        var house: WalkHouse? = nil
        var level: Int = 0
        /// Квартира: открыть сразу у окна («Вид из окна»).
        var atWindow = false
    }
    private struct OpeningsTarget: Identifiable { let id: FloorPlan.ID }
    private struct StudioShareItem: Identifiable { let id = UUID(); let items: [Any] }
    private struct StudioMarketTarget: Identifiable { let id = UUID(); let plan: FloorPlan; let proposal: DesignProposal }
    private struct StudioShopTarget: Identifiable { let id = UUID(); let room: Int; let item: Int }
    private struct StudioDesignTarget: Identifiable { let id = UUID(); let plan: FloorPlan }

    // MARK: Образцы отделки — один раз на запуск (рисуются и читаются с диска не на каждом кадре)

    private static var textures: [String: UIImage] = [:]

    static func wallTexture(_ finish: WallFinish) -> UIImage {
        if let cached = textures["wall-" + finish.id] { return cached }
        let image = WallFinishCatalog.texture(finish)
        textures["wall-" + finish.id] = image
        return image
    }

    static func floorImage(_ floor: FinishFloor) -> UIImage? {
        if let cached = textures["floor-" + floor.id] { return cached }
        let image = floor.image
        if let image { textures["floor-" + floor.id] = image }
        return image
    }
}

extension ProStudioView {
    // MARK: Жизненный цикл, публикация для голоса

    private func appear() {
        if persist {
            studio.onSave = { plan in
                store.savePlan(plan)
                flashSaved()
            }
        }
        StudioPriceBook.userFloorPrice = { key in UserMaterialFiles.material(key)?.pricePerM2 }
        library = ImportedModels.all()
        // Голос ждёт режим студии — публикуем сразу, до `configure`.
        publish()
        // Сохранённое «Скрыть мебель» («Вид и привязки») действует и в 3D.
        StudioPrefs.shared.apply(to: studio)
        if firstVisit {
            coach2Seen = true
            coachSeen = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                withAnimation(.easeInOut(duration: 0.25)) { studio.coachStep = 0 }
            }
        }
        if let startPanel {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                studio.panel = startPanel
            }
        }
        if let configure {
            let controller = studio
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 800_000_000)
                configure(controller)
            }
        }
    }

    private func disappear() {
        let bus = AssistantBus.shared
        bus.studioMode = nil
        bus.studioRooms = []
        bus.studioRoom = nil
        bus.studioIsDemo = false
        // Меню над предметом и лист товара — только пока студия на экране.
        StudioAnchor.shared.rect = nil
        StudioObjectBus.shared.shopOpen = false
    }

    private func publish() {
        let bus = AssistantBus.shared
        if bus.studioMode != studio.mode.assistant { bus.studioMode = studio.mode.assistant }
        let names = studio.rooms.map(\.plan.name)
        if bus.studioRooms != names { bus.studioRooms = names }
        let index = studio.selection?.room ?? studio.focus
        let room = studio.rooms.indices.contains(index) ? studio.rooms[index].plan.name : nil
        if bus.studioRoom != room { bus.studioRoom = room }
        let demo = isDemo || !persist
        if bus.studioIsDemo != demo { bus.studioIsDemo = demo }
    }

    /// Размер холста и края экрана — без клавиатуры: поле поиска в листе не двигает план и камеру.
    private var layoutReader: some View {
        GeometryReader { full in
            Color.clear
                .onAppear { updateLayout(full.size, insets: full.safeAreaInsets) }
                .onChange(of: full.size) { _, size in updateLayout(size, insets: full.safeAreaInsets) }
                .onChange(of: full.safeAreaInsets) { _, insets in updateLayout(full.size, insets: insets) }
        }
        .ignoresSafeArea(.keyboard)
    }

    private func updateLayout(_ size: CGSize, insets: EdgeInsets) {
        studio.canvasSize = size
        if screenSize != size { screenSize = size }
        if safeInsets != insets { safeInsets = insets }
        let wide = size.width >= 700
        if wide != wideLayout { wideLayout = wide }
    }

    /// «×»: сначала подсказка и панель слева (iPad); потом — выход из студии (поднятый лист не мешает).
    private func close() {
        if studio.coachStep != nil { finishCoach(); return }
        if studio.panel != nil, wideLayout { withAnimation(.snappy) { studio.panel = nil }; return }
        dismiss()
    }

    private func finishCoach() {
        withAnimation(.easeOut(duration: 0.2)) { studio.coachStep = nil }
    }

    /// Первый вход человека (не демо и не снимок экрана).
    private var firstVisit: Bool {
        #if DEBUG
        if ScreenshotRoute.current != nil { return false }
        #endif
        return !coach2Seen && configure == nil && !studio.rooms.isEmpty
    }

    private var focusRoom: StudioRoom? { studio.rooms.indices.contains(studio.focus) ? studio.rooms[studio.focus] : nil }

    private func flashSaved() {
        let tick = savedTick + 1
        savedTick = tick
        withAnimation(.easeOut(duration: 0.2)) { savedShown = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if savedTick == tick { withAnimation(.easeIn(duration: 0.3)) { savedShown = false } }
        }
    }

    private func scheduleToastHide(_ text: String?) {
        guard text != nil else { return }
        let tick = toastTick + 1
        toastTick = tick
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if toastTick == tick { withAnimation(.easeOut(duration: 0.25)) { studio.toast = nil } }
        }
    }

    /// «+54 900 ₽» над «Сметой» на 1,6 с.
    private func showDelta(_ delta: Double) {
        guard abs(delta) >= 1, studio.mode != .outside else { return }
        let text = StudioMoney.delta(delta)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { deltaChip = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if deltaChip == text { withAnimation(.easeOut(duration: 0.3)) { deltaChip = nil } }
        }
    }

    /// Показать лист после того, как уйдёт панель (два листа сразу iOS не показывает).
    private func afterPanel(_ action: @escaping () -> Void) {
        if studio.panel != nil, !wideLayout {
            studio.panel = nil
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                action()
            }
        } else {
            action()
        }
    }

    // MARK: Сцена: 3D комнат, дом снаружи, 2D‑план

    private var stage: some View {
        ZStack {
            if !studio.rooms.isEmpty { ProStudioSceneView(studio: studio) }
            if studio.mode == .outside {
                if let twin = studio.twin { TwinSceneView(controller: twin) } else { Self.stageColor }
            }
            if planMounted, !studio.rooms.isEmpty { planCanvas }
            if studio.mode == .inside { StudioLabelsOverlay(labels: studio.labels) }
        }
        .ignoresSafeArea()
        .studioCoachTarget(0)
    }

    private var planCanvas: some View {
        let on = studio.mode == .plan
        return StudioPlanCanvas(rooms: studio.rooms, revision: studio.revision, focus: studio.focus, selection: studio.selection,
                                tool: $studio.planTool, openingTemplate: studio.openingTemplate, layers: studio.layers,
                                flagged: studio.flagged, insets: planInsets, cardBottom: planCardBottom, selectionBottom: planSelectionBottom,
                                fitToken: fitToken, actions: planActions, isActive: on)
            .opacity(on ? 1 : 0)
            .allowsHitTesting(on)
            .accessibilityHidden(!on)
    }

    private var planActions: StudioPlanActions {
        let studio = studio
        return StudioPlanActions(
            select: { room, item in studio.select(room: room, item: item) },
            replaceFurniture: { room, item, value in studio.replaceFurniture(room: room, item: item, with: value) },
            replacePlan: { room, plan in studio.replacePlan(room: room, with: plan) },
            itemAction: { action in itemAction(action) },
            notify: { text in studio.toast = text },
            openListEditor: { room in if studio.rooms.indices.contains(room) { editOpenings = studio.rooms[room].id } },
            selectionAnchor: { point in coachAnchor = point },
            drop: { name, room, point in dropEntry(name, room: room, at: point) },
            wallPicked: { pick in studio.voiceWall = pick })
    }

    /// Холст во весь экран; занятые хромом края — в координатах всего экрана: сверху «×» и помощник, справа рельс,
    /// снизу свёрнутая карточка. Низ не зависит от выбора и листа — план не прыгает, когда они открываются.
    private var planInsets: EdgeInsets {
        let safe = safeInsets
        let left: CGFloat = leftPanelOpen ? leftPanelWidth + 16 : 8
        return EdgeInsets(top: safe.top + StudioChromeMetrics.topReserve + 4, leading: safe.leading + left,
                          bottom: cardTop + 8, trailing: safe.trailing + StudioChromeMetrics.railReserve)
    }

    /// Низ карточки инструмента плана от нижнего края экрана: на телефоне — над «Отменить / Вернуть» (капсула справа
    /// иначе закрыла бы кнопки карточки).
    private var planCardBottom: CGFloat {
        guard showsUndo, !wideLayout, studio.planTool != .select else { return cardTop + 8 }
        return cardTop + 10 + StudioChromeMetrics.button
    }

    /// Сколько снизу закрывает лист предмета (на телефоне): выбранный под ним — план сдвигается вверх.
    private var planSelectionBottom: CGFloat {
        guard showsObjectSheet, !wideLayout, objectHeight > 0 else { return 0 }
        return objectHeight + safeInsets.bottom
    }

    private func itemAction(_ action: StudioItemAction) {
        switch action {
        case .rotate: studio.rotateSelected()
        case .duplicate: studio.duplicateSelected()
        case .recolor:
            // Лист предмета: вкладка «Вид и материал».
            withAnimation(.snappy) {
                StudioObjectBus.shared.tab = .look
                StudioObjectBus.shared.collapsed = false
            }
        case .show3D: showIn3D()
        case .delete: studio.deleteSelected()
        }
    }

    private func showIn3D() {
        withAnimation(modeAnimation) { studio.mode = .inside }
        studio.lookAtSelection()
    }

    private var modeAnimation: Animation? { reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86) }

    /// iPad: предмет каталога брошен на план.
    private func dropEntry(_ name: String, room: Int, at point: PlanPoint) {
        guard let entry = FurnitureCatalog.all.first(where: { $0.name == name }) else { return }
        studio.add(entry.item, room: room, at: point)
        StudioCatalogMemory.shared.noteUsed(entry.name)
        store.track("studio_add")
        Haptics.success()
    }

    // MARK: Хром: плавающие кнопки поверх сцены (верх слева, рельс справа, «Отменить», нижняя карточка)

    private func chrome(_ geo: GeometryProxy) -> some View {
        ZStack {
            rightColumn(geo)
            extrasPanel
            bottomControls(geo)
            if showsObjectMenu {
                StudioObjectMenuLayer(studio: studio, limits: objectMenuLimits, more: {})
            }
            leftPanel
            bottomArea
            // Последним: тост («Диван — в комнате …», «В избранном») виден и над поднятым листом.
            topLeft
            if toastAtBottom { bottomToast }
        }
        .animation(.snappy, value: studio.panel)
        .animation(.snappy, value: studio.selection)
        .animation(sheetAnimation, value: sheetDetent)
        .animation(.snappy, value: extrasOpen)
    }

    /// Лист вкладок и лист предмета: плавно, без пружины.
    private var sheetAnimation: Animation? { reduceMotion ? nil : .snappy(duration: 0.32) }

    /// Высота экрана целиком (с полосками сверху и снизу).
    private var screenHeight: CGFloat { screenSize.height + safeInsets.top + safeInsets.bottom }

    /// Лист «на половину»: верх на 36 % экрана (и у комнат, и снаружи). Рельс справа, если не помещается над листом,
    /// прячется (`railShown`), а не опускает лист.
    private var halfHeight: CGFloat { screenHeight * 0.64 }

    /// Лист «на весь экран»: под кнопками «×» и «Скажите, что сделать».
    private var fullHeight: CGFloat { max(halfHeight, screenHeight - safeInsets.top - StudioChromeMetrics.topReserve) }

    /// Телефон: лист вкладок поднят (половина или весь экран).
    private var sheetExpanded: Bool { !wideLayout && sheetDetent != .collapsed }

    /// iPad: панель слева открыта — смета, «О проекте» или вкладка.
    private var leftPanelOpen: Bool {
        wideLayout && (studio.panel == .estimate || studio.panel == .info || sheetDetent != .collapsed)
    }

    private var leftPanelWidth: CGFloat { screenSize.width >= 1000 ? 400 : 360 }

    /// Выбран предмет: вместо нижней карточки — лист предмета (на плане — только с «Выбором»: у инструмента своя карточка).
    private var showsObjectSheet: Bool {
        studio.selectedItem != nil && studio.mode != .outside && (studio.mode != .plan || studio.planTool == .select)
    }

    /// Лист предмета не выше рельса справа: что не влезает, прокручивается.
    private var objectSheetMaxHeight: CGFloat {
        let railBottom = 4 + StudioChromeMetrics.railHeight(6) + 8
        return max(240, screenHeight - safeInsets.top - safeInsets.bottom - railBottom)
    }

    /// Нижняя карточка вкладок: у комнат — всегда, у дома — снаружи; на iPad её место занимает открытая панель слева.
    private var showsTabCard: Bool {
        let hasTabs = studio.mode == .outside ? studio.twin != nil : !studio.rooms.isEmpty
        return hasTabs && !showsObjectSheet && !leftPanelOpen
    }

    /// Верх свёрнутой карточки от нижнего края экрана.
    private var cardTop: CGFloat { StudioChromeMetrics.cardBottom(safeBottom: safeInsets.bottom) + cardHeight }

    /// Сколько занято снизу (от нижней границы безопасной зоны): карточка, лист вкладок или лист предмета.
    private var bottomBlock: CGFloat {
        if showsObjectSheet { return objectHeight }
        guard showsTabCard else { return 0 }
        if sheetExpanded { return max(0, (sheetDetent == .full ? fullHeight : halfHeight) - safeInsets.bottom) }
        return max(0, cardTop - safeInsets.bottom)
    }

    /// Снизу слева: на iPad лист предмета стоит справа, слева ничего не мешает.
    private var leftBottomBlock: CGFloat { wideLayout && showsObjectSheet ? 0 : bottomBlock }

    /// «Отменить / Вернуть»: и над листом на половину (сразу после «добавить» или отделки); прячется только на весь экран.
    private var showsUndo: Bool { studio.mode != .outside && !studio.rooms.isEmpty && !(sheetExpanded && sheetDetent == .full) }

    /// Тост — снизу, когда лист поднят на весь экран: сверху он закрыл бы ручку и вкладки листа.
    private var toastAtBottom: Bool { sheetExpanded && sheetDetent == .full }

    private var showsObjectMenu: Bool {
        studio.selection != nil && studio.mode != .outside && render == nil && !sheetExpanded
    }

    /// Где может стоять меню предмета: не под верхними кнопками, рельсом, панелью слева и листом.
    private var objectMenuLimits: EdgeInsets {
        EdgeInsets(top: StudioChromeMetrics.topReserve, leading: leftPanelOpen ? leftPanelWidth + 16 : 8,
                   bottom: bottomBlock + 8, trailing: StudioChromeMetrics.railReserve)
    }

    // MARK: Слева сверху: «×», «Скажите, что сделать», подсказки

    private var topLeft: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                CircleGlassButton("xmark", label: "Закрыть") { close() }
                StudioVoiceCapsule(saved: savedShown)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                if showsCameraHint { StudioCameraHint() }
                if let toast = studio.toast, !toastAtBottom {
                    StudioToastView(text: toast) { withAnimation { studio.toast = nil } }
                        .frame(maxWidth: .infinity)
                }
                if studio.rooms.isEmpty, !studio.twinIsSample || isDemo { houseOnlyBanner }
                if studio.mode == .outside, studio.twinIsSample, !isDemo { sampleBanner }
                if studio.brush { brushCapsule }
            }
            .padding(.leading, leftPanelOpen ? leftPanelWidth + 4 : 0)
        }
        .padding(.leading, 12)
        .padding(.trailing, StudioChromeMetrics.railReserve)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Тост над полоской «домой», поверх листа на весь экран.
    @ViewBuilder private var bottomToast: some View {
        if let toast = studio.toast {
            StudioToastView(text: toast) { withAnimation { studio.toast = nil } }
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .transition(.opacity)
        }
    }

    /// Подсказка про щипок — в 3D комнат; снимкам экрана и маршрутам демо не мешает (и не тратит два показа).
    private var showsCameraHint: Bool {
        #if DEBUG
        if ScreenshotRoute.current != nil { return false }
        #endif
        return configure == nil && studio.mode == .inside && !studio.rooms.isEmpty
    }

    private var brushCapsule: some View {
        HStack(spacing: 8) {
            Image(systemName: "paintbrush.pointed.fill").foregroundStyle(Theme.accent)
            Text(brushText).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
            Button { Haptics.tap(); studio.brush = false } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                    .frame(width: 26, height: 26).background(Theme.panelRaised, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
        .glassSurface(in: Capsule())
    }

    private var brushText: String {
        let surface = studio.surfaceName(studio.finishSurface).tr
        let where_ = (studio.mode == .plan ? "коснитесь комнаты" : "коснитесь пола или стены").tr
        if let name = studio.lastFinishName(studio.finishSurface) { return "Кисть".tr + ": " + name.tr + " — " + where_ }
        return "Кисть".tr + ": " + surface + " — " + "сначала выберите материал в «Отделке»".tr
    }

    // MARK: Справа: рельс, «ИИ‑дизайн», высота камеры («Свет и ракурс» — в «Ещё»)

    /// Рельс виден: лист вкладок не поднят или над ним хватает места.
    private func railShown(_ geo: GeometryProxy) -> Bool {
        !sheetExpanded || geo.size.height - 4 - bottomBlock - 10 >= StudioChromeMetrics.railHeight(6)
    }

    /// Колонка справа: рельс, «ИИ‑дизайн», высота камеры. Что не помещается над нижней карточкой и «Отменить»,
    /// прячется снизу вверх. Рельс виден всегда, кроме поднятого листа, если места над ним нет.
    private func rightColumn(_ geo: GeometryProxy) -> some View {
        let railHeight = StudioChromeMetrics.railHeight(6)
        let above = geo.size.height - 4 - bottomBlock - 10
        let showsRail = railShown(geo)
        let button = StudioChromeMetrics.button
        var free = above - (showsUndo ? button + 10 : 0) - railHeight - 8
        let showsAI = showsRail && !sheetExpanded && free >= button
        if showsAI { free -= button + 8 }
        // Высота камеры — где камера может опуститься к глазам («Весь дом» снаружи — нет).
        let wantsSlider = showsAI && studio.mode == .inside && !studio.rooms.isEmpty
            && !(studio.wholeHouse && studio.housePreset == .outside)
        let sliderLength = min(220, free)
        let showsSlider = wantsSlider && sliderLength >= 120
        return VStack(spacing: 8) {
            if showsRail {
                rail
                    .overlay(alignment: .topTrailing) { deltaBadge }
                    .transition(.opacity)
            }
            if showsAI { aiButton.transition(.opacity) }
            if showsSlider {
                StudioHeightSlider(rig: studio.cameraRig, length: sliderLength)
                    .transition(.opacity)
            }
        }
        .padding(.top, 4)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    /// Рельс: 2D/3D, рендер, этажи, смета, поделиться, ещё.
    private var rail: some View {
        StudioRail {
            StudioModeToggle(target: studio.mode == .plan ? "3D" : "2D", enabled: !studio.rooms.isEmpty) { toggleMode() }
                .studioCoachTarget(2)
            StudioRailButton(symbol: "camera", label: "Рендер", enabled: !studio.rooms.isEmpty || studio.twin != nil) { openRenderSheet() }
            Menu { floorsMenuItems } label: { floorsIcon }
                .accessibilityLabel(Text("Этажи"))
            StudioRailEstimate(total: studio.estimate.total, enabled: !studio.rooms.isEmpty) { togglePanel(.estimate) }
            Menu { shareMenuItems } label: { StudioRailIcon(symbol: "square.and.arrow.up") }
                .accessibilityLabel(Text("Поделиться"))
            Menu { moreMenuItems } label: { StudioRailIcon(symbol: "ellipsis") }
                .accessibilityLabel(Text("Ещё"))
        }
    }

    /// «+54 900 ₽» слева от «₽» на рельсе на 1,6 с.
    @ViewBuilder private var deltaBadge: some View {
        if let deltaChip {
            Text(deltaChip).font(.system(size: 12.5, weight: .heavy)).monospacedDigit().foregroundStyle(Color.white)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.accentGradient, in: Capsule())
                .shadow(color: Theme.accent.opacity(0.35), radius: 8, y: 4)
                .fixedSize()
                // Четвёртая кнопка рельса («₽»): 4 + 3 × 46 сверху, левее рельса.
                .padding(.top, 150)
                .padding(.trailing, StudioChromeMetrics.railWidth + 6)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                .allowsHitTesting(false)
        }
    }

    /// Значок «Этажи»: слои; весь дом — значок объекта; снаружи — дом. Номер открытого этажа — в кружке.
    private var floorsIcon: some View {
        StudioRailIcon(symbol: studio.mode == .outside ? "house" : (studio.wholeHouse ? studio.setting.kind.symbolFill : "square.3.layers.3d"))
            .overlay(alignment: .topTrailing) {
                if let badge = floorBadge {
                    Text(verbatim: badge).font(.system(size: 9.5, weight: .heavy)).monospacedDigit()
                        .foregroundStyle(Theme.onAccent)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(Theme.accent, in: Circle())
                        .offset(x: -4, y: 5)
                }
            }
    }

    /// Номер открытого этажа (дом в несколько этажей).
    private var floorBadge: String? {
        guard studio.levels.count > 1, studio.mode != .outside, !(studio.wholeHouse && studio.mode == .inside),
              let index = studio.levels.firstIndex(of: studio.level) else { return nil }
        return String(index + 1)
    }

    /// «ИИ‑дизайн»: круглая стеклянная кнопка 44 pt — ИИ‑дизайнер комнаты в фокусе; пока он работает — крутилка.
    @ViewBuilder private var aiButton: some View {
        if designBusy {
            ProgressView()
                .tint(Theme.accent)
                .frame(width: StudioChromeMetrics.button, height: StudioChromeMetrics.button)
                .glassSurface(in: Circle())
                .accessibilityElement()
                .accessibilityLabel(Text("ИИ‑дизайнер работает…"))
        } else {
            CircleGlassButton("sparkles", label: "ИИ‑дизайн") { openDesign() }
                .disabled(studio.rooms.isEmpty && studio.twin == nil)
        }
    }

    /// Есть что показать в «Свет и ракурс»: 3D комнат или дом снаружи.
    private var hasExtras: Bool {
        studio.mode == .outside ? studio.twin != nil : (studio.mode == .inside && !studio.rooms.isEmpty)
    }

    /// «Ещё» → «Свет и ракурс»: лист вкладок уходит вниз, иначе панель не видна и всплыла бы позже сама.
    private func openExtras() {
        if sheetDetent != .collapsed { collapseSheet() }
        withAnimation(.snappy) { extrasOpen = true }
    }

    /// Панель «Свет и ракурс» слева от рельса: в 3D — ракурсы (или «Весь дом»), свет, мини‑план, кнопки камеры;
    /// снаружи — солнце и кнопки камеры.
    @ViewBuilder private var extrasPanel: some View {
        if extrasOpen, !sheetExpanded, studio.mode != .plan {
            VStack(alignment: .trailing, spacing: 8) {
                Button { Haptics.tap(); withAnimation(.snappy) { extrasOpen = false } } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 32, height: 32)
                        .glassSurface(in: Circle(), interactive: true)
                        .tapArea(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Закрыть"))
                if studio.mode == .inside, !studio.rooms.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        if studio.wholeHouse { StudioHouseColumn(studio: studio) } else { StudioPresetColumn(studio: studio) }
                        VStack(alignment: .trailing, spacing: 8) {
                            StudioLightCard(hour: $studio.daylightHour, range: 6...23)
                            StudioMiniPlan(studio: studio) { withAnimation(modeAnimation) { studio.mode = .plan } }
                        }
                    }
                    StudioNavControls(rig: studio.cameraRig, showsTop: false)   // «Сверху» — в колонке ракурсов
                } else if studio.mode == .outside, let twin = studio.twin {
                    StudioLightCard(hour: $studio.sunHour, range: 6...21, title: "Солнце")
                    StudioNavControls(rig: twin.cameraRig)
                }
            }
            .padding(.top, StudioChromeMetrics.topReserve)
            .padding(.trailing, StudioChromeMetrics.railReserve)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
        }
    }

    // MARK: Снизу: подпись камеры, «Отменить / Вернуть», лист предмета, карточка вкладок

    /// Над карточкой: «Камера 1,6 м · Гостиная» слева (3D), «Отменить / Вернуть» справа (не влезает под рельс —
    /// левее рельса).
    private func bottomControls(_ geo: GeometryProxy) -> some View {
        let undoTop = geo.size.height - bottomBlock - 10 - StudioChromeMetrics.button
        let railBottom = 4 + StudioChromeMetrics.railHeight(6) + 8
        let undoTrailing: CGFloat = railShown(geo) && undoTop < railBottom ? StudioChromeMetrics.railReserve : 10
        return ZStack {
            if studio.mode == .inside, !studio.rooms.isEmpty, !sheetExpanded {
                StudioCameraChip(studio: studio)
                    .padding(.leading, leftPanelOpen ? leftPanelWidth + 16 : 12)
                    .padding(.bottom, leftBottomBlock + 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .transition(.opacity)
            }
            if showsUndo {
                StudioUndoPill(canUndo: studio.canUndo, canRedo: studio.canRedo, undo: { studio.undo() }, redo: { studio.redo() })
                    .padding(.trailing, undoTrailing)
                    .padding(.bottom, bottomBlock + 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.opacity)
            }
        }
    }

    /// Низ: лист выбранного предмета или карточка вкладок (на телефоне поднимается листом на половину и весь экран).
    @ViewBuilder private var bottomArea: some View {
        if showsObjectSheet {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                StudioObjectSheet(studio: studio, maxHeight: objectSheetMaxHeight) { closeSelection() }
                    .background {
                        GeometryReader { box in
                            Color.clear
                                .onAppear { objectHeight = box.size.height }
                                .onChange(of: box.size.height) { _, height in objectHeight = height }
                        }
                    }
                    .frame(width: wideLayout ? 420 : nil)
                    .padding(.trailing, wideLayout ? 8 : 0)
            }
            .frame(maxWidth: .infinity, alignment: wideLayout ? .trailing : .center)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if showsTabCard {
            VStack(spacing: 0) {
                Spacer(minLength: StudioChromeMetrics.topReserve)
                StudioBottomSheet(tabs: tabItems, selected: selectedTabID, detent: wideLayout ? .collapsed : sheetDetent,
                                  halfHeight: halfHeight, fullHeight: fullHeight, safeBottom: safeInsets.bottom,
                                  select: { selectTab($0) }, setDetent: { setDetent($0) }, onCardHeight: { cardHeight = $0 }) {
                    sheetContent
                }
                .frame(maxWidth: wideLayout ? 560 : .infinity)
                .layoutPriority(1)
                .studioCoachTarget(1)
            }
            .frame(maxWidth: .infinity)
            .ignoresSafeArea(.container, edges: .bottom)
        }
    }

    /// iPad: панель слева — смета и «О проекте» или вкладка нижней карточки (строка вкладок — сверху панели).
    @ViewBuilder private var leftPanel: some View {
        if wideLayout, let panel = studio.panel, panel == .estimate || panel == .info {
            panelContent(panel, closable: true)
                .padding(16)
                .frame(width: leftPanelWidth)
                .frame(maxHeight: .infinity, alignment: .top)
                .glassCard(radius: StudioChromeMetrics.cardRadius)
                .padding(.leading, 8).padding(.top, StudioChromeMetrics.topReserve).padding(.bottom, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transition(.move(edge: .leading).combined(with: .opacity))
        } else if leftPanelOpen {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    StudioTabRow(items: tabItems, selected: selectedTabID) { selectTab($0) }
                    Button { Haptics.tap(); collapseSheet() } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                            .frame(width: 32, height: 32).background(Theme.panelRaised, in: Circle())
                            .tapArea(6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Закрыть"))
                }
                .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 6)
                sheetContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(width: leftPanelWidth)
            .frame(maxHeight: .infinity)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: StudioChromeMetrics.cardRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: StudioChromeMetrics.cardRadius, style: .continuous))
            .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 8)
            .padding(.leading, 8).padding(.top, StudioChromeMetrics.topReserve).padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    // MARK: Вкладки: «Комнаты · Стены, проёмы · Мебель · Отделка · Поиск»; снаружи — «Фасад · Кровля · Окна · Забор · Участок»

    private static let outsideTabs: [ProStudioController.OutTool] = [.facade, .roof, .windows, .fence, .yard]

    private var tabItems: [StudioTabItem] {
        if studio.mode == .outside {
            return Self.outsideTabs.map { StudioTabItem(id: $0.rawValue, title: $0.title, icon: $0.icon) }
        }
        return StudioSheetTab.allCases.map { StudioTabItem(id: $0.rawValue, title: $0.title, icon: $0.icon) }
    }

    /// Выбранная вкладка — только у поднятого листа (свёрнутая карточка без выбора).
    private var selectedTabID: String? {
        guard sheetDetent != .collapsed else { return nil }
        return studio.mode == .outside ? studio.outTool.rawValue : sheetTab?.rawValue
    }

    /// Содержимое листа: вкладка студии или варианты дома снаружи.
    @ViewBuilder private var sheetContent: some View {
        if studio.mode == .outside {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { outsideDock }
                    .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        } else if let tab = sheetTab {
            StudioSheetTabContent(studio: studio, tab: tab, collapse: { collapseSheet() })
        }
    }

    /// Касание вкладки: открыть её (лист на половину); ещё раз по открытой — свернуть.
    private func selectTab(_ id: String) {
        if studio.mode == .outside {
            guard let tool = ProStudioController.OutTool(rawValue: id) else { return }
            if sheetDetent != .collapsed, studio.outTool == tool { collapseSheet(); return }
            setOutTool(tool)
            return
        }
        guard let tab = StudioSheetTab(rawValue: id) else { return }
        if sheetDetent != .collapsed, sheetTab == tab { collapseSheet(); return }
        openTab(tab, detent: sheetDetent == .full ? .full : .half)
    }

    /// Открыть вкладку. «Комнаты» и «Стены, проёмы» сами переводят 3D в 2D (это делает содержимое вкладки).
    private func openTab(_ tab: StudioSheetTab, detent: StudioSheetDetent = .half) {
        guard !studio.rooms.isEmpty else { return }
        withAnimation(sheetAnimation) {
            if studio.mode == .outside { studio.mode = .inside }
            if !wideLayout, studio.selection != nil { studio.selection = nil }
            sheetTab = tab
            sheetDetent = detent
            extrasOpen = false
        }
    }

    private func collapseSheet() {
        withAnimation(sheetAnimation) {
            sheetDetent = .collapsed
            sheetTab = nil
        }
    }

    /// Лист потянули или коснулись ручки.
    private func setDetent(_ detent: StudioSheetDetent) {
        if detent == .collapsed { collapseSheet(); return }
        if studio.mode == .outside {
            withAnimation(sheetAnimation) {
                sheetDetent = detent
                extrasOpen = false
            }
            return
        }
        openTab(sheetTab ?? .furniture, detent: detent)
    }

    private func setOutTool(_ tool: ProStudioController.OutTool) {
        withAnimation(sheetAnimation) {
            studio.outTool = tool
            if tool != .yard { studio.twin?.movingObject = nil }
            if sheetDetent == .collapsed { sheetDetent = .half }
            extrasOpen = false
        }
    }

    private func closeSelection() {
        withAnimation(sheetAnimation) { studio.selection = nil }
    }

    // MARK: Хром следит за студией: голос и снимки экрана открывают вкладки, выбор — лист предмета

    private var chromeEvents: some View {
        Color.clear
            .onChange(of: studio.panel) { _, panel in panelChanged(panel) }
            .onChange(of: studio.openRequest) { _, request in
                guard let request else { return }
                studio.openRequest = nil
                switch request {
                case "render": renderSheet = true
                case "settings": settingsOpen = true
                case "sheet-full": openTab(.furniture, detent: .full)
                default:
                    if request.hasPrefix("sheet-"), let tab = StudioSheetTab(rawValue: String(request.dropFirst(6))) { openTab(tab) }
                }
            }
            .onChange(of: studio.selection) { old, new in selectionChanged(from: old, to: new) }
            .onChange(of: studio.mode) { old, mode in chromeModeChanged(from: old, to: mode) }
            .onChange(of: studio.outTool) { _, _ in
                // Снимки экрана и голос выбирают вариант дома — лист с ним поднимается.
                if studio.mode == .outside, sheetDetent == .collapsed { withAnimation(sheetAnimation) { sheetDetent = .half } }
            }
    }

    /// Каталог и отделка теперь вкладки нижнего листа; смета и «О проекте» — листы (на iPad — панель слева).
    private func panelChanged(_ panel: StudioPanel?) {
        switch panel {
        case .catalog:
            studio.panel = nil
            openTab(.furniture)
        case .finish:
            studio.panel = nil
            openTab(.finish)
        case .estimate, .info:
            if sheetDetent != .collapsed { collapseSheet() }
            extrasOpen = false
        case nil:
            break
        }
    }

    private func selectionChanged(from old: ProStudioController.Selection?, to new: ProStudioController.Selection?) {
        guard new != nil else { return }
        // Новый выбор — лист предмета развёрнут; на телефоне лист вкладок уступает место листу предмета.
        if old == nil { StudioObjectBus.shared.collapsed = false }
        if !wideLayout, sheetDetent != .collapsed { collapseSheet() }
    }

    private func chromeModeChanged(from old: ProStudioController.Mode, to mode: ProStudioController.Mode) {
        // Снаружи свои вкладки: лист сворачивается; вкладка студии (её открыли из дома) остаётся.
        if mode == .outside {
            if sheetDetent != .collapsed || sheetTab != nil { collapseSheet() }
        } else if old == .outside, sheetTab == nil, sheetDetent != .collapsed {
            collapseSheet()
        }
        if mode == .plan { extrasOpen = false }
    }

    // MARK: Режимы и меню рельса

    /// 2D/3D на рельсе: из 2D — в 3D, из 3D и снаружи — на план.
    private func toggleMode() {
        setMode(studio.mode == .plan ? .inside : .plan)
    }

    /// Режим студии. «Весь дом» — в 3D; план правится по этажам: подсказываем, какой этаж открыт.
    private func setMode(_ mode: ProStudioController.Mode) {
        guard mode != studio.mode else { return }
        if mode == .outside, studio.twin == nil { return }
        if mode != .outside, studio.rooms.isEmpty { return }
        if mode == .plan, studio.wholeHouse, let index = studio.levels.firstIndex(of: studio.level) {
            studio.toast = studio.setting.kind.hasExterior ? String(format: "План этажа %lld — правка по этажам. Весь дом — в 3D".tr, index + 1)
                : String(format: "План уровня %lld — правка по уровням. %@ — в 3D".tr, index + 1, wholeTitle)
        }
        withAnimation(modeAnimation) { studio.mode = mode }
    }

    /// «Этажи»: этаж или весь дом, дом снаружи, слои и «Вписать план».
    @ViewBuilder private var floorsMenuItems: some View {
        if studio.levels.count > 1 {
            Picker(selection: Binding(get: { studio.wholeHouse ? Self.wholeHouseTag : studio.level }, set: { pickLevel($0) })) {
                Label(wholeTitle, systemImage: studio.setting.kind.symbolFill).tag(Self.wholeHouseTag)
                ForEach(Array(studio.levels.enumerated()), id: \.element) { index, level in
                    Text(String(format: "Этаж %lld".tr, index + 1)).tag(level)
                }
            } label: {
                Label("Этаж", systemImage: "building.2")
            }
            .pickerStyle(.inline)
        }
        if studio.twin != nil {
            Section {
                if studio.mode == .outside {
                    if !studio.rooms.isEmpty {
                        Button { setMode(.inside) } label: { Label("Комнаты в 3D", systemImage: "cube") }
                    }
                } else if !studio.twinIsSample {
                    Button { setMode(.outside) } label: { Label("Дом снаружи", systemImage: "house") }
                } else if !isDemo {
                    Button { setMode(.outside) } label: { Label("Дом снаружи (пример)", systemImage: "house") }
                }
            }
        }
        if !studio.rooms.isEmpty {
            Section {
                Toggle(isOn: $studio.layers.dimensions) { Label("Размеры", systemImage: "ruler") }
                Toggle(isOn: $studio.layers.labels) { Label("Подписи", systemImage: "textformat") }
                // «Мебель» — то же, что «Скрыть мебель» в «Вид и привязки» (2D, 3D и лист заодно).
                Toggle(isOn: furnitureLayer) { Label("Мебель", systemImage: "sofa") }
                Toggle(isOn: $studio.layers.ceiling) { Label(LocalizedStringKey(studio.setting.kind.hasExterior ? "Потолок и крыша" : "Потолок"), systemImage: "light.panel") }
                Toggle(isOn: $studio.layers.grid) { Label("Сетка", systemImage: "grid") }
                // Привязки — в «Ещё» → «Вид и привязки».
            }
        }
        Button { fitView() } label: { Label("Вписать план", systemImage: "scope") }
    }

    /// Слой «Мебель» через «Скрыть мебель» («Вид и привязки»): план, 3D и лист настроек показывают одно и то же.
    private var furnitureLayer: Binding<Bool> {
        let studio = studio
        return Binding(get: { studio.layers.furniture && !StudioPrefs.shared.hideFurniture },
                       set: { StudioPrefs.shared.setHideFurniture(!$0, studio: studio) })
    }

    /// «Поделиться»: чертежи, DXF, 3D, картинка, смета, видео‑прогулка — всё на устройстве.
    @ViewBuilder private var shareMenuItems: some View {
        Button { exportDrawings() } label: { Label("Чертежи PDF", systemImage: "doc.richtext") }.disabled(studio.rooms.isEmpty)
        Button { exportDXF() } label: { Label("DXF для AutoCAD", systemImage: "square.and.pencil") }.disabled(studio.rooms.isEmpty)
        Button { exportUSDZ() } label: { Label("3D‑модель USDZ", systemImage: "arkit") }
        Button { exportGLB() } label: { Label("3D‑модель GLB", systemImage: "cube.transparent") }
        Button { exportImage() } label: { Label("Картинка 3D", systemImage: "photo") }
        Button { exportEstimate() } label: { Label("Смета PDF", systemImage: "rublesign.circle") }.disabled(studio.estimate.lines.isEmpty)
        Button { openWalk() } label: { Label("Видео‑прогулка", systemImage: "video") }.disabled(studio.rooms.isEmpty)
    }

    /// «Ещё»: проект (название · помещения · площадь), прогулка, вид и привязки, мебель по фото и из файла, помощь.
    @ViewBuilder private var moreMenuItems: some View {
        Section(headerTitle.tr + " · " + headerSubtitle) {
            if persist, !studio.rooms.isEmpty {
                Button { renameText = studio.title; renaming = true } label: { Label("Переименовать…", systemImage: "pencil") }
            }
            Button { studio.panel = .info } label: { Label("О проекте", systemImage: "info.circle") }
            if studio.rooms.count > 1 {
                Picker(selection: Binding(get: { studio.focus }, set: { focusOn($0) })) {
                    ForEach(Array(studio.rooms.enumerated()), id: \.element.id) { index, room in
                        Text(room.plan.name.tr).tag(index)
                    }
                } label: {
                    Label("Все комнаты", systemImage: "square.grid.2x2")
                }
                .pickerStyle(.menu)
            }
        }
        Section {
            if !studio.rooms.isEmpty {
                Button { openWalk() } label: { Label("Прогулка", systemImage: "figure.walk") }
            }
            // Квартира: вместо дома снаружи — прогулка сразу у окна (балкона), вид с этажа.
            if studio.setting.kind.inBuilding, !studio.rooms.isEmpty {
                Button { openWindowView() } label: { Label("Вид из окна", systemImage: "window.casement") }
            }
            if hasExtras {
                Button { openExtras() } label: { Label("Свет и ракурс", systemImage: "sun.max") }
            }
            Button { afterPanel { settingsOpen = true } } label: { Label("Вид и привязки", systemImage: "slider.horizontal.3") }
        }
        if !studio.rooms.isEmpty {
            Section {
                Button { photoMenu = true } label: { Label("Мебель по фото", systemImage: "camera.viewfinder") }
                Button { showFileForYard = false; showFiles = true } label: { Label("3D‑модель из файла", systemImage: "doc.badge.plus") }
                if studio.selectedItem != nil {
                    Button { openShop() } label: { Label("Подобрать товар", systemImage: "cart.badge.plus") }
                }
                Button { furnitureList = true } label: { Label("Мебель к покупке", systemImage: "cart") }
            }
        }
        Section {
            Button { fitView() } label: { Label("Вписать план", systemImage: "scope") }
            Button { collapseSheet(); studio.panel = nil; studio.coachStep = 0 } label: { Label("Как пользоваться", systemImage: "questionmark.circle") }
        }
    }

    private func focusOn(_ index: Int) {
        studio.focus = index
        studio.selection = nil
        if studio.mode == .plan { fitToken += 1 } else { studio.lookAtSelection() }
    }

    private func fitView() {
        if studio.mode == .plan {
            fitToken += 1
        } else if studio.mode == .inside, studio.wholeHouse {
            studio.enterHouse(studio.housePreset)
        } else if studio.mode == .inside {
            studio.applyCamera(studio.cameraPreset ?? .corner)
        } else if let twin = studio.twin {
            let size = studio.canvasSize
            twin.frameHouse(twin.cameraNode, angle: 0.75, elevation: 0.34, fill: 0.62, aspect: Double(size.height > 0 ? size.width / size.height : 0.5))
        }
    }

    private var headerTitle: String {
        if studio.mode == .outside, let twin = studio.twin {
            return String(format: "Дом · %@ × %@ м".tr, ProStudioController.metres(houseSize(twin).0, digits: 0), ProStudioController.metres(houseSize(twin).1, digits: 0))
        }
        return studio.title
    }

    private var headerSubtitle: String {
        if studio.mode == .outside, let twin = studio.twin {
            let floors = max(1, twin.twin.floors)
            return String(format: "%lld эт. · кровля %@ м²".tr, floors, ProStudioController.metres(twin.twin.roofArea, digits: 0))
        }
        let area = studio.rooms.reduce(0) { $0 + $1.plan.area }
        let rooms = Self.rooms(studio.rooms.count) + " · " + String(format: "%@ м²", ProStudioController.metres(area, digits: 0))
        guard studio.levels.count > 1, let index = studio.levels.firstIndex(of: studio.level) else { return rooms }
        let floor = String(format: "Этаж %lld".tr, index + 1)
        if studio.wholeHouse, studio.mode == .inside { return wholeTitle + " · " + floor + " · " + rooms }
        return floor + " · " + rooms
    }

    /// «Весь дом» / «Вся квартира» / «Всё помещение».
    private var wholeTitle: String { studio.setting.kind.wholeTitle.tr }

    /// Метка «Весь дом» в выборе этажа (этажи — 0, 1, 2…; подвал — −1).
    private static let wholeHouseTag = Int.min

    /// Выбор в «Этаж»: весь дом — в 3D со всеми этажами; этаж — правка этажа (и выход из «Весь дом»).
    private func pickLevel(_ value: Int) {
        if value == Self.wholeHouseTag {
            Haptics.selection()
            if studio.mode == .plan {
                studio.toast = studio.setting.kind.hasExterior ? "Весь дом — в 3D. План правится по этажам".tr
                    : String(format: "%@ — в 3D. План правится по уровням".tr, wholeTitle)
            }
            withAnimation(modeAnimation) { studio.enterHouse(.outside) }
            return
        }
        if studio.wholeHouse {
            studio.exitHouse()
            if value == studio.level { Haptics.selection(); return }
        }
        setLevel(value)
    }

    private func setLevel(_ level: Int) {
        Haptics.selection()
        studio.setLevel(level)
        fitToken += 1
    }

    private func togglePanel(_ panel: StudioPanel) {
        withAnimation(.snappy) { studio.panel = studio.panel == panel ? nil : panel }
    }

    // MARK: Рендер: лист «Снимок этого вида»

    /// Рельс «Рендер» и «ИИ‑дизайн»: из 2D — в 3D (снимается 3D), лист с пропорцией, черновиком и рендером HD.
    private func openRenderSheet() {
        guard !studio.rooms.isEmpty || studio.twin != nil else { studio.toast = "Нечего рендерить".tr; return }
        extrasOpen = false
        if studio.mode == .plan { withAnimation(modeAnimation) { studio.mode = .inside } }
        if sheetDetent != .collapsed { collapseSheet() }
        afterPanel { renderSheet = true }
    }

    // MARK: «ИИ‑дизайн»: ИИ‑дизайнер для комнаты в фокусе

    /// Лист ИИ‑дизайнера (назначение, стиль, пожелания) для комнаты в фокусе; без комнат — лист «Снимок этого вида».
    private func openDesign() {
        guard !designBusy else { return }
        guard let room = focusRoom else { openRenderSheet(); return }
        extrasOpen = false
        if sheetDetent != .collapsed { collapseSheet() }
        let plan = room.plan
        afterPanel { designTarget = StudioDesignTarget(plan: plan) }
    }

    private func designSheet(_ target: StudioDesignTarget) -> some View {
        let plan = target.plan
        let suggested = RoomKind.fromScan(plan) ?? plan.proposals.last.flatMap { RoomKind.keyword($0.roomPurpose) }
        return NavigationStack {
            DesignRequestSheet(suggested: suggested, reason: RoomKind.scanReason(plan), plan: plan) { style, purpose, wishes in
                generateDesign(plan, style: style, purpose: purpose, wishes: wishes)
            }
        }
        .presentationDetents([.large])
    }

    /// Новая концепция ИИ‑дизайнера (как в карточке плана) — сразу в студии: один шаг «Отменить», сохраняется с планом.
    private func generateDesign(_ plan: FloorPlan, style: String, purpose: String, wishes: String) {
        guard !designBusy else { return }
        designBusy = true
        studio.toast = "ИИ‑дизайнер работает — около минуты".tr
        let image = Self.designPlanImage(plan)
        // Экран не гаснет, пока ИИ работает.
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer {
                designBusy = false
                UIApplication.shared.isIdleTimerDisabled = false
            }
            do {
                let result = try await store.generateDesign(for: plan, planImage: image, style: style, purpose: purpose, wishes: wishes)
                // За минуту комнату могли править — концепция ложится на её текущий план.
                guard let index = studio.rooms.firstIndex(where: { $0.id == plan.id }) else { return }
                var updated = studio.rooms[index].plan
                updated.proposals.append(result)
                withAnimation(modeAnimation) {
                    if studio.mode == .outside { studio.mode = .inside }
                    studio.applyDesign(room: index, plan: updated, proposal: result.id)
                }
                Haptics.success()
                studio.toast = String(format: "Новый дизайн: %@".tr, style.tr)
            } catch {
                studio.toast = error.localizedDescription
                HelperCenter.shared.failed(error)
                Haptics.warning()
            }
        }
    }

    /// План комнаты с номерами стен — картинка для ИИ‑дизайнера (как в карточке плана).
    @MainActor private static func designPlanImage(_ plan: FloorPlan) -> UIImage? {
        let ratio = max(0.7, min(1.6, plan.width / max(0.5, plan.depth)))
        let width: CGFloat = 1200
        let renderer = ImageRenderer(content: FloorPlanCanvas(plan: plan, proposal: nil, wallNumbers: true).frame(width: width, height: width / ratio))
        renderer.scale = 1
        return renderer.uiImage
    }

    private var renderSheetView: some View {
        StudioRenderSheet(aspect: $renderAspect, hdPrice: renderCostLine, busy: renderBusy,
                          showsWalks: !studio.rooms.isEmpty && studio.mode != .outside,
                          draft: { afterRenderSheet { makeDraft() } },
                          hd: { afterRenderSheet { startHD() } },
                          live360: { afterRenderSheet { openWalk() } },
                          cine: { afterRenderSheet { WalkthroughView.startCine = true; openWalk() } })
    }

    /// Действие из листа: сначала лист уходит (два листа сразу iOS не показывает), потом — действие.
    private func afterRenderSheet(_ action: @escaping () -> Void) {
        renderSheet = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            action()
        }
    }

    /// «Черновик»: кадр этого вида без ИИ сразу в выбранной пропорции (весь вид экрана в кадре, без обрезки) —
    /// бесплатно, сразу; сохраняется в «Мои файлы» тем же кадром, что на экране.
    private func makeDraft() {
        let shot: UIImage?
        if studio.mode == .outside, let twin = studio.twin { shot = exteriorShot(twin, aspect: renderAspect) } else { shot = interiorShot(renderAspect) }
        guard let image = shot else { studio.toast = "Не удалось снять 3D для рендера.".tr; return }
        let title = "Черновик".tr + " · " + studio.title
        Task.detached(priority: .utility) { _ = MyFiles.add(image, to: .renders, title: title) }
        store.track("studio_draft")
        Haptics.success()
        renderDraft = true
        withAnimation(.easeInOut(duration: 0.3)) { render = image }
    }

    /// «Рендер HD»: бесплатно — сразу; платно — сначала вопрос с ценой. Эскиз снимается сразу в выбранной пропорции.
    private func startHD() {
        renderCrop = renderAspect
        if renderCostLine == nil { makeRender() } else { renderAsk = true }
    }

    // MARK: Панели: листы на телефоне, боковые панели на iPad

    @ViewBuilder private func panelContent(_ panel: StudioPanel, closable: Bool) -> some View {
        let close: () -> Void = { withAnimation(.snappy) { studio.panel = nil } }
        switch panel {
        case .catalog:
            StudioCatalogPanel(studio: studio, library: library, add: { entry in addEntry(entry) }, addModel: { meta in addModel(meta) },
                               fromPhoto: { afterPanel { photoMenu = true } }, fromFile: { afterPanel { showFileForYard = false; showFiles = true } },
                               close: closable ? close : nil)
        case .finish:
            StudioFinishPanel(studio: studio, close: closable ? close : nil)
        case .estimate:
            StudioEstimatePanel(studio: studio, sendPDF: { exportEstimate() }, market: marketAction, close: closable ? close : nil)
        case .info:
            StudioInfoPanel(studio: studio, canRename: persist, rename: { afterPanel { renameText = studio.title; renaming = true } }, close: closable ? close : nil)
        }
    }

    private func addEntry(_ entry: FurnitureCatalog.Entry) {
        if studio.mode == .outside { studio.mode = .inside }
        let flies = WowFly.shared.canFly(entry.name)
        studio.add(entry.item, dropDelay: flies && studio.mode == .inside ? WowFly.dropDelay : 0)
        if flies, let placed = studio.selection {
            WowFly.shared.launch(symbol: Self.icon(entry.kind, name: entry.name), from: entry.name,
                                 to: studio.screenPoint(room: placed.room, item: placed.item))
        }
        store.track("studio_add")
        studio.toast = String(format: "%@ — в комнате «%@»".tr, entry.name.tr, studio.rooms.indices.contains(studio.focus) ? studio.rooms[studio.focus].plan.name.tr : "")
    }

    private var marketAction: (() -> Void)? {
        guard studio.rooms.indices.contains(studio.focus), let proposal = studio.rooms[studio.focus].proposal else { return nil }
        let plan = studio.rooms[studio.focus].plan
        return { afterPanel { market = StudioMarketTarget(plan: plan, proposal: proposal) } }
    }

    /// Телефон: смета и «О проекте» — листом (каталог и отделка — вкладки нижнего листа, `panelChanged`).
    private var panelSheet: Binding<StudioPanel?> {
        Binding(get: {
            guard !wideLayout, let panel = studio.panel, panel == .estimate || panel == .info else { return nil }
            return panel
        }, set: { value in
            guard !wideLayout else { return }
            // Лист закрыли — снимаем только свою панель (не каталог и не отделку, их разбирает `panelChanged`).
            if value == nil, studio.panel != .estimate, studio.panel != .info { return }
            studio.panel = value
        })
    }

    /// Все листы, вопросы и выбор файлов — на прозрачной подложке, чтобы тело студии оставалось простым.
    private var sheetHost: some View {
        Color.clear
            .sheet(item: panelSheet) { panel in
                panelContent(panel, closable: true)
                    .padding(.horizontal, 18).padding(.top, 20)
                    .presentationDetents([.fraction(0.62), .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.62)))
                    .presentationCornerRadius(28)
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Color.white.opacity(0.94))
            }
            .background(Color.clear.sheet(isPresented: $renderSheet) { renderSheetView })
            .background(Color.clear.sheet(item: $designTarget) { target in designSheet(target) })
            .background(Color.clear.sheet(isPresented: $settingsOpen) { StudioSettingsSheet(studio: studio) })
            .background(Color.clear.sheet(item: Binding(get: { editOpenings.map { OpeningsTarget(id: $0) } }, set: { editOpenings = $0?.id })) { target in
                NavigationStack { PlanEditorView(planID: target.id) }
                    .onDisappear { if let plan = store.floorPlans.first(where: { $0.id == target.id }) { studio.reload(plan) } }
            })
            .background(Color.clear.fullScreenCover(item: $walk) { target in walkView(target) })
            .background(Color.clear.sheet(item: $share) { item in ActivityShareSheet(items: item.items).presentationDetents([.medium, .large]) })
            .background(Color.clear.sheet(item: $market) { target in NavigationStack { MarketEstimateView(plan: target.plan, proposal: target.proposal) } })
            .background(Color.clear.alert("Переименовать", isPresented: $renaming) {
                TextField("Название", text: $renameText)
                Button("Готово") { studio.renameProject(renameText) }
                Button("Отмена", role: .cancel) {}
            })
            .background(Color.clear.confirmationDialog("Фотореалистичный рендер этого вида", isPresented: $renderAsk, titleVisibility: .visible) {
                Button("Сделать рендер") { makeRender() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text(renderAskMessage)
            })
            .background(photoHost)
            .background(furnitureShopHost)
    }

    /// По фото и из файла.
    private var photoHost: some View {
        Color.clear
            .confirmationDialog("Добавить по фото", isPresented: $photoMenu, titleVisibility: .visible) {
                Button("Снять фото") { showCamera = true }.disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                Button("Выбрать из галереи") { showLibrary = true }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Стул, раковина, светильник — ИИ поймёт, что это, размер и цвет, и поставит в комнату; рендер нарисует именно этот товар.")
            }
            .photosPicker(isPresented: $showLibrary, selection: $libraryItem, matching: .images)
            .onChange(of: libraryItem) { _, item in
                guard let item else { return }
                libraryItem = nil
                Task { if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { recognize(image) } }
            }
            .background(Color.clear.sheet(isPresented: $showCamera) { CameraCaptureView(image: $cameraImage).ignoresSafeArea() })
            .onChange(of: cameraImage) { _, image in
                guard let image else { return }
                cameraImage = nil
                recognize(image)
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                do {
                    switch try ImportedModels.read(urls) {
                    case .model(let url): importing = ModelImportDraft(url: url)
                    case .image(let image):
                        if showFileForYard { studio.toast = "Для участка нужна 3D‑модель: USDZ, GLB, glTF, OBJ, STL или PLY.".tr } else { recognize(image) }
                    }
                } catch {
                    studio.toast = error.localizedDescription
                }
            }
            .background(Color.clear.sheet(item: $importing) { draft in
                NavigationStack {
                    ModelImportSheet(url: draft.url) { meta in
                        importing = nil
                        library = ImportedModels.all()
                        if showFileForYard { studio.twin?.addUserModel(meta) } else { addModel(meta) }
                    }
                }
            })
    }

    /// ⌘Z и ⇧⌘Z с клавиатуры iPad (⌫ не берём: он нужен полю поиска).
    private var keyboardShortcuts: some View {
        ZStack {
            Button("Отменить") { studio.undo() }.keyboardShortcut("z", modifiers: .command)
            Button("Вернуть") { studio.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Поверх всего: рендер и ожидание

    @ViewBuilder private var overlays: some View {
        if let render { renderView(render) }
        if renderBusy || recognizing { busy(recognizing ? "ИИ смотрит на фото…" : "Рисуем фотореалистичный рендер этого вида…") }
    }

    // MARK: Настоящая мебель: «Подобрать товар» и «Мебель к покупке»

    private func openShop() {
        guard let s = studio.selection, studio.selectedItem != nil else { studio.toast = "Сначала выберите предмет".tr; return }
        shopTarget = StudioShopTarget(room: s.room, item: s.item)
    }

    private var furnitureShopHost: some View {
        Color.clear
            .sheet(item: $shopTarget) { target in shopSheet(target) }
            .background(Color.clear.sheet(isPresented: $furnitureList) {
                NavigationStack {
                    FurnitureShoppingListView(rooms: shopRooms, persist: persist && !isDemo) { roomID, index, value in
                        if let room = studio.rooms.firstIndex(where: { $0.id == roomID }) { studio.replaceFurniture(room: room, item: index, with: value) }
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { furnitureList = false } } }
                }
            })
    }

    @ViewBuilder private func shopSheet(_ target: StudioShopTarget) -> some View {
        if studio.rooms.indices.contains(target.room), studio.rooms[target.room].furniture.indices.contains(target.item) {
            let room = studio.rooms[target.room]
            let before = room.furniture[target.item]
            FurnitureShopSheet(item: shopBinding(target), roomName: room.plan.name, roomKind: room.proposal?.roomKind,
                               context: FurnitureFitContext(plan: room.plan, furniture: room.furniture, index: target.item)) { item in
                studio.toast = shopToast(before: before, after: item)
            }
        }
    }

    /// Что сделал лист: выбрал товар, убрал выбор или только подставил размеры / фото.
    private func shopToast(before: DesignFurniture, after: DesignFurniture) -> String {
        if let product = after.product, product != before.product { return String(format: "Товар выбран: %@".tr, product.title) }
        if after.product == nil, before.product != nil { return "Выбор товара убран".tr }
        return "Сохранено".tr
    }

    /// Правка из листа — как правка на плане: один шаг «Отменить», сохранение, 3D и смета.
    private func shopBinding(_ target: StudioShopTarget) -> Binding<DesignFurniture> {
        let studio = studio
        let fallback = studio.rooms[target.room].furniture[target.item]
        return Binding(get: {
            guard studio.rooms.indices.contains(target.room), studio.rooms[target.room].furniture.indices.contains(target.item) else { return fallback }
            return studio.rooms[target.room].furniture[target.item]
        }, set: { value in
            studio.replaceFurniture(room: target.room, item: target.item, with: value)
        })
    }

    private var shopRooms: [FurnitureShopRoom] {
        studio.rooms.map { room in
            FurnitureShopRoom(id: room.id, name: room.plan.name, kind: room.proposal?.roomKind, plan: room.plan, furniture: room.furniture)
        }
    }

    // MARK: Прогулка

    private func openWalk() {
        guard !studio.rooms.isEmpty else { return }
        let plans: [FloorPlan] = studio.rooms.map { room in
            var plan = room.plan
            if let proposal = room.proposal { plan.proposals = [proposal] }
            return plan
        }
        // Дом в несколько этажей: прогулка по всему дому — с этажа, который открыт; между этажами — по лестнице.
        if studio.levels.count > 1, let first = studio.plans.first {
            var all = studio.plans
            for plan in plans { if let i = all.firstIndex(where: { $0.id == plan.id }) { all[i] = plan } }
            let apartment = Apartment(id: first.apartmentID ?? first.id, name: studio.title, rooms: all)
            if let house = WalkHouse(apartment: apartment) {
                walk = StudioWalkTarget(plan: nil, apartment: apartment, house: house, level: studio.level)
                return
            }
        }
        if plans.count > 1 {
            let id = plans[0].apartmentID ?? plans[0].id
            walk = StudioWalkTarget(plan: nil, apartment: Apartment(id: id, name: studio.title, rooms: plans))
        } else {
            let index = studio.rooms.indices.contains(studio.focus) ? studio.focus : 0
            walk = StudioWalkTarget(plan: plans[index], apartment: nil)
        }
    }

    @ViewBuilder private func walkView(_ target: StudioWalkTarget) -> some View {
        if let house = target.house {
            WalkHouseView(house: house, title: target.apartment?.name ?? studio.title, level: target.level, setting: studio.setting)
        } else if let apartment = target.apartment {
            WalkthroughView(apartment: apartment, setting: studio.setting, startAtWindow: target.atWindow)
        } else if let plan = target.plan {
            WalkthroughView(plan: plan, setting: studio.setting, startAtWindow: target.atWindow)
        }
    }

    /// «Вид из окна»: прогулка по открытому этажу квартиры сразу у окна (балкона), если окна есть.
    private func openWindowView() {
        guard !studio.rooms.isEmpty else { return }
        let plans: [FloorPlan] = studio.rooms.map { room in
            var plan = room.plan
            if let proposal = room.proposal { plan.proposals = [proposal] }
            return plan
        }
        guard plans.contains(where: { !$0.windows.isEmpty }) else { studio.toast = "В комнатах нет окон — отметьте их на плане".tr; return }
        Haptics.tap()
        let id = plans[0].apartmentID ?? plans[0].id
        walk = StudioWalkTarget(plan: nil, apartment: Apartment(id: id, name: studio.title, rooms: plans), atWindow: true)
    }

    // MARK: Поделиться: чертежи, DXF, 3D, картинка, смета — всё на устройстве

    private func exportPlans() -> [FloorPlan] {
        studio.rooms.map { room in
            var plan = room.plan
            if let proposal = room.proposal { plan.proposals = [proposal] }
            return plan
        }
    }

    private var exportApartment: ApartmentLayout? {
        let plans = exportPlans()
        guard plans.count > 1 else { return nil }
        return Apartment(id: plans[0].apartmentID ?? plans[0].id, name: studio.title, rooms: plans).layout
    }

    private var fileName: String {
        let clean = studio.title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        return clean.isEmpty ? "Studio" : clean
    }

    private func shareFiles(_ build: () throws -> [Any]) {
        do {
            let items = try build()
            guard !items.isEmpty else { studio.toast = "Не получилось подготовить файл".tr; return }
            afterPanel { share = StudioShareItem(items: items) }
        } catch {
            studio.toast = error.localizedDescription
        }
    }

    private func exportDrawings() {
        shareFiles {
            if let layout = exportApartment { return [try DrawingsPDF.render(apartment: layout, name: studio.title, projectName: studio.title)] }
            guard let plan = exportPlans().first else { return [] }
            return [try DrawingsPDF.render(plan: plan, proposal: plan.proposals.first, projectName: studio.title)]
        }
    }

    private func exportDXF() {
        shareFiles {
            if let layout = exportApartment { return [try PlanDXF.file(apartment: layout, name: studio.title)] }
            guard let plan = exportPlans().first else { return [] }
            return [try PlanDXF.file(plan: plan, proposal: plan.proposals.first, room: RoomKind.detect(plan: plan, proposal: plan.proposals.first))]
        }
    }

    private func exportUSDZ() {
        shareFiles {
            if studio.mode == .outside || studio.rooms.isEmpty, let twin = studio.twin { return twin.usdz(scale: 1).map { [$0] } ?? [] }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName + ".usdz")
            try? FileManager.default.removeItem(at: url)
            guard studio.exportScene().write(to: url, options: nil, delegate: nil, progressHandler: nil) else { return [] }
            return [url]
        }
    }

    private func exportGLB() {
        shareFiles {
            if studio.mode == .outside || studio.rooms.isEmpty, let twin = studio.twin { return twin.glb().map { [$0] } ?? [] }
            return [try GLBExport.export(scene: studio.exportScene(), name: fileName)]
        }
    }

    private func exportImage() {
        if studio.mode == .plan {
            // Картинка снимается с 3D: переключаем, человек жмёт ещё раз, когда вид устроит.
            withAnimation(modeAnimation) { studio.mode = .inside }
            studio.toast = "Выберите вид в 3D и нажмите «Картинка 3D» ещё раз".tr
            return
        }
        shareFiles {
            if studio.mode == .outside, let twin = studio.twin { return exteriorShot(twin, aspect: nil).map { [$0] } ?? [] }
            return studio.snapshot().map { [$0] } ?? []
        }
    }

    private func exportEstimate() {
        let e = studio.estimate
        shareFiles {
            let lines = e.lines.map { line in
                PrintableEstimateLine(section: line.room.tr + " · " + line.group.tr, title: line.title.tr, quantity: line.quantity, unit: line.unit.tr,
                                      material: line.material + line.furniture, labor: line.labor, total: line.total)
            }
            let area = studio.rooms.reduce(0) { $0 + $1.plan.area }
            let estimate = PrintableEstimate(title: "Смета дизайна".tr, objectName: studio.title,
                                             inputs: [Self.rooms(studio.rooms.count) + " · " + ProStudioController.metres(area, digits: 1) + " м²"],
                                             lines: lines, materialTotal: e.materials + e.furniture, laborTotal: e.works, total: e.total,
                                             note: "Ориентир по средним ценам, без доставки".tr)
            return [try EstimatePDFRenderer.render(estimate)]
        }
    }

    // MARK: Голос: команды помощника в открытой студии

    private func reply(_ title: String, detail: String? = nil, ok: Bool = true, undoable: Bool = false) {
        let outcome = AssistantOutcome(title: title, detail: detail, ok: ok, undoable: undoable)
        studio.voiceOutcome = outcome
        AssistantBus.shared.studioDone.send(outcome)
        withAnimation(.snappy) { studio.toast = title }
        if !ok { Haptics.warning() }
    }

    private func handle(_ command: StudioCommand) {
        switch command {
        case .mode(let mode):
            voiceMode(mode)
        case .add(let kind, let room, let near):
            voiceAdd(kind: kind, room: room, near: near)
        case .deleteSelected:
            guard let item = studio.selectedItem else { reply("Сначала выберите предмет".tr, ok: false); return }
            studio.deleteSelected()
            reply(String(format: "Удалил: %@".tr, item.name.tr), undoable: true)
        case .duplicateSelected:
            guard let item = studio.selectedItem else { reply("Сначала выберите предмет".tr, ok: false); return }
            studio.duplicateSelected()
            reply(String(format: "Копия: %@".tr, item.name.tr), undoable: true)
        case .rotateSelected(let degrees):
            guard studio.selectedItem != nil else { reply("Сначала выберите предмет".tr, ok: false); return }
            studio.rotateSelected(by: degrees)
            reply(String(format: "Повернул на %lld°".tr, Int(degrees.rounded())), undoable: true)
        case .finish(let surface, let query, let room):
            voiceFinish(surface: surface, query: query, room: room)
        case .daylight(let hour):
            if studio.mode == .outside {
                studio.sunHour = min(21, max(6, hour))
                reply(String(format: "Свет: %@".tr, StudioLightCard.clock(studio.sunHour)))
            } else {
                if studio.mode == .plan { withAnimation(modeAnimation) { studio.mode = .inside } }
                studio.daylightHour = min(23, max(6, hour))
                reply(String(format: "Свет: %@".tr, StudioLightCard.clock(studio.daylightHour)))
            }
        case .camera(let camera):
            guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
            withAnimation(modeAnimation) { studio.mode = .inside }
            let preset = ProStudioController.CameraPreset(camera)
            studio.applyCamera(preset)
            switch preset {
            case .top: reply("Вид сверху".tr)
            case .corner: reply("Вид из угла".tr)
            case .door: reply("Вид от двери".tr)
            }
        case .level(let number):
            guard number >= 1, studio.levels.indices.contains(number - 1) else { reply("Такого этажа нет".tr, ok: false); return }
            setLevel(studio.levels[number - 1])
            reply(String(format: "Этаж %lld".tr, number))
        case .undo:
            guard studio.canUndo else { reply("Нечего отменять".tr, ok: false); return }
            studio.undo()
            reply("Отменено".tr)
        case .redo:
            guard studio.canRedo else { reply("Нечего возвращать".tr, ok: false); return }
            studio.redo()
            reply("Вернул".tr)
        case .measure:
            voiceMeasure()
        case .render:
            guard !studio.rooms.isEmpty || studio.twin != nil else { reply("Нечего рендерить".tr, ok: false); return }
            if studio.mode == .plan { withAnimation(modeAnimation) { studio.mode = .inside } }
            renderCrop = nil
            if renderCostLine == nil {
                makeRender()
                reply("Рисую фотореализм…".tr)
            } else {
                renderAsk = true
                reply("Подтвердите рендер на экране".tr)
            }
        case .walk:
            guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
            openWalk()
            reply("Открываю прогулку".tr)
        case .cineTour:
            guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
            WalkthroughView.startCine = true
            openWalk()
            reply("Открываю кино‑прогулку".tr)
        case .removeItem(let name, let room):
            voiceRemove(name: name, room: room)
        case .selectItem(let name, let room):
            voiceSelect(name: name, room: room)
        case .moveItem(let name, let direction, let meters, let toward):
            voiceMove(name: name, direction: direction, meters: meters, toward: toward)
        case .rotateItem(let name, let degrees):
            voiceRotate(name: name, degrees: degrees)
        case .resizeItem(let name, let width, let depth, let height):
            voiceResize(name: name, width: width, depth: depth, height: height)
        case .recolorItem(let name, let color):
            voiceRecolor(name: name, color: color)
        case .replaceItem(let name, let kind):
            voiceReplace(name: name, kind: kind)
        case .addWall(let room, let axis, let at):
            voiceAddWall(room: room, axis: axis, at: at)
        case .removeWall(let room, let number):
            voiceRemoveWall(room: room, number: number)
        case .setWallLength(let room, let number, let meters):
            voiceWallLength(room: room, number: number, meters: meters)
        case .setCeilingHeight(let room, let meters):
            voiceCeiling(room: room, meters: meters)
        case .addOpening(let kind, let room, let wall, let width):
            voiceAddOpening(kind: kind, room: room, wall: wall, width: width)
        case .removeOpening(let kind, let room, let wall):
            voiceRemoveOpening(kind: kind, room: room, wall: wall)
        case .listItems(let room):
            voiceListItems(room: room)
        case .listDetails(let room):
            voiceListDetails(room: room)
        default:
            reply("Эта команда пока недоступна в студии".tr, ok: false)
        }
    }

    private func voiceMode(_ mode: AssistantStudioMode) {
        if mode == .outside, studio.twin == nil { reply("Снаружи есть только у дома".tr, ok: false); return }
        if mode != .outside, studio.rooms.isEmpty { reply("В этом проекте нет комнат".tr, ok: false); return }
        withAnimation(modeAnimation) { studio.mode = ProStudioController.Mode(mode) }
        switch mode {
        case .plan: reply("2D‑план".tr)
        case .inside: reply("3D".tr)
        case .outside: reply("Дом снаружи".tr)
        }
    }

    /// Комната по названию из фразы; nil в ответе — не нашлась (ответ уже отправлен).
    private func voiceRoom(_ name: String?) -> Int? {
        guard let name, !name.isEmpty else { return studio.rooms.indices.contains(studio.focus) ? studio.focus : nil }
        if let index = studio.roomIndex(named: name) { return index }
        reply(String(format: "Не нашёл комнату «%@»".tr, name), ok: false)
        return nil
    }

    private func voiceAdd(kind: String, room: String?, near: String?) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = voiceRoom(room) else { return }
        let roomKind = RoomKind.detect(plan: studio.rooms[index].plan, proposal: studio.rooms[index].proposal)
        guard let entry = StudioVoice.entry(kind: kind, roomKind: roomKind) else { reply(String(format: "В каталоге нет: %@".tr, kind), ok: false); return }
        if studio.mode == .outside { withAnimation(modeAnimation) { studio.mode = .inside } }
        let before = studio.estimate.total
        guard let placed = studio.add(entry.item, room: index, near: near) else { reply(String(format: "В каталоге нет: %@".tr, kind), ok: false); return }
        StudioCatalogMemory.shared.noteUsed(entry.name)
        store.track("studio_add")
        let delta = studio.estimate.total - before
        let issue = studio.selection.flatMap { s in studio.issues[s.room]?.first { $0.items.contains(s.item) }?.message.tr }
        let title = String(format: "Готово: %@ — %@".tr, placed.name.tr, studio.rooms[index].plan.name.tr.lowercased())
        reply(title, detail: issue ?? (StudioMoney.delta(delta) + " " + "в смете".tr), undoable: true)
    }

    private func voiceFinish(surface: AssistantSurface, query: String, room: String?) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = voiceRoom(room) else { return }
        studio.focus = index
        let before = studio.estimate.total
        var applied: String?
        func names<T>(_ list: [T], id: (T) -> String, name: (T) -> String) -> [(id: String, name: String)] {
            list.flatMap { [(id: id($0), name: name($0)), (id: id($0), name: name($0).tr)] }
        }
        switch surface {
        case .floor:
            if let id = StudioMatch.best(query, in: names(FinishCatalog.floors, id: \.id, name: \.name)),
               let item = FinishCatalog.floors.first(where: { $0.id == id }) {
                studio.setFloor(item, room: index); applied = item.name
            }
        case .walls:
            let paints = names(FinishCatalog.walls, id: { "paint:" + $0.id }, name: \.name)
            let patterns = names(WallFinishCatalog.all, id: { "pattern:" + $0.id }, name: \.name)
            if let id = StudioMatch.best(query, in: patterns + paints) {
                if id.hasPrefix("paint:"), let item = FinishCatalog.walls.first(where: { "paint:" + $0.id == id }) {
                    studio.setWallPaint(item, room: index); applied = item.name
                } else if let item = WallFinishCatalog.all.first(where: { "pattern:" + $0.id == id }) {
                    studio.setWallPattern(item, room: index); applied = item.name
                }
            }
        case .ceiling:
            if let id = StudioMatch.best(query, in: names(FinishCatalog.ceilings, id: \.id, name: \.name)),
               let item = FinishCatalog.ceilings.first(where: { $0.id == id }) {
                studio.setCeiling(item, room: index); applied = item.name
            }
        case .skirting:
            if let hex = StudioMatch.best(query, in: names(Self.skirtings, id: { $0.0 }, name: { $0.1 })) {
                studio.setSkirting(hex, room: index); applied = Self.skirtings.first { $0.0 == hex }?.1
            }
        }
        guard let applied else { reply(String(format: "Не нашёл материал «%@»".tr, query), ok: false); return }
        let delta = studio.estimate.total - before
        let title = studio.surfaceName(surface).tr + ": " + applied.tr.lowercased() + " — " + studio.rooms[index].plan.name.tr.lowercased()
        reply(title, detail: "≈ " + StudioMoney.delta(delta) + " " + "в смете".tr, undoable: true)
    }

    private func voiceMeasure() {
        guard studio.rooms.indices.contains(studio.focus) else { reply("В этом проекте нет комнат".tr, ok: false); return }
        let room = studio.rooms[studio.focus]
        let longest = room.plan.walls.map(\.length).max() ?? 0
        if studio.mode == .plan {
            studio.planTool = .measure
        } else {
            if studio.mode == .outside { withAnimation(modeAnimation) { studio.mode = .inside } }
            studio.measureLongestWall()
        }
        reply(String(format: "Самая длинная стена — %@ м".tr, ProStudioController.metres(longest)), detail: room.plan.name.tr)
    }


    // MARK: Голос: предметы по названию, стены, проёмы, списки (экран помощника «studio»)

    /// Действие помощника (инструменты studio.*) → команда студии; итог — то, что студия ответила (`reply`).
    @MainActor private func voicePerform(_ action: AssistantAction) -> AssistantOutcome? {
        let room = focusRoom?.plan.name
        let context = AssistantContext(screen: "studio", studioOpen: true, studioMode: studio.mode.assistant, currentRoom: room,
                                       roomNames: studio.rooms.map(\.plan.name), english: !AppLanguage.isRussian)
        guard case .studio(let command)? = AssistantActionMapper.command(action, context: context) else { return nil }
        studio.voiceOutcome = nil
        handle(command)
        return studio.voiceOutcome ?? AssistantOutcome(title: "Готово".tr, detail: nil, ok: true, undoable: false)
    }

    /// Название комнаты в ответе: «гостиная».
    private func roomLabel(_ index: Int) -> String {
        studio.rooms.indices.contains(index) ? studio.rooms[index].plan.name.tr.lowercased() : ""
    }

    /// Предмет из фразы (или выбранный); nil — не нашёлся (ответ уже отправлен со списком того, что есть).
    private func voiceItem(_ name: String?, room: String?) -> ProStudioController.Selection? {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return nil }
        var roomIndex: Int?
        if let room, !room.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let index = studio.roomIndex(named: room) else { reply(String(format: "Не нашёл комнату «%@»".tr, room), ok: false); return nil }
            roomIndex = index
        }
        if let found = studio.voiceFind(name, room: roomIndex) {
            if studio.mode == .outside { withAnimation(modeAnimation) { studio.mode = .inside } }
            return found
        }
        let clean = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { reply("Сначала выберите предмет".tr, ok: false); return nil }
        let index = roomIndex ?? studio.focus
        let names = studio.voiceFurniture(index).map { $0.name.tr.lowercased() }
        reply(String(format: "Не вижу здесь: %@".tr, clean),
              detail: names.isEmpty ? "В комнате нет предметов".tr : String(format: "Есть: %@".tr, names.joined(separator: ", ")), ok: false)
        return nil
    }

    private func estimateDetail(since before: Double) -> String? {
        let delta = studio.estimate.total - before
        return abs(delta) < 1 ? nil : StudioMoney.delta(delta) + " " + "в смете".tr
    }

    private func voiceRemove(name: String, room: String?) {
        guard let s = voiceItem(name, room: room) else { return }
        let before = studio.estimate.total
        guard let removed = studio.voiceRemove(s) else { reply("Не получилось убрать предмет".tr, ok: false); return }
        reply(String(format: "Убрано: %@ — %@".tr, removed.name.tr.lowercased(), roomLabel(s.room)), detail: estimateDetail(since: before), undoable: true)
    }

    private func voiceSelect(name: String, room: String?) {
        guard let s = voiceItem(name, room: room) else { return }
        guard let item = studio.voiceSelect(s) else { reply("Не получилось выбрать предмет".tr, ok: false); return }
        reply(String(format: "Выбрано: %@".tr, item.name.tr),
              detail: PlanEditor.meters(item.width) + " × " + PlanEditor.meters(item.depth) + " " + "м".tr + " — " + roomLabel(s.room))
    }

    private func voiceMove(name: String?, direction: String?, meters: Double?, toward: String?) {
        guard let s = voiceItem(name, room: nil) else { return }
        guard let target = studio.voiceMoveTarget(s, direction: direction, meters: meters, toward: toward) else {
            if let toward, !toward.isEmpty {
                reply(String(format: "Не нашёл, к чему подвинуть: %@".tr, toward), ok: false)
            } else {
                reply("Куда подвинуть?".tr, detail: "Скажите: влево, вправо, вперёд, назад, к окну, к стене или в угол".tr, ok: false)
            }
            return
        }
        guard let moved = studio.voiceMoved(s, to: target) else { reply("Дальше стена — двигать некуда".tr, ok: false); return }
        guard let placed = studio.voiceEdit(s, { item, _ in item = moved }) else { reply("Не получилось подвинуть предмет".tr, ok: false); return }
        let gap = ProStudioController.wallGap(placed, plan: studio.rooms[s.room].plan)
        reply(String(format: "Сдвинуто: %@".tr, placed.name.tr), detail: String(format: "до стены %@ м".tr, PlanEditor.meters(gap)), undoable: true)
    }

    private func voiceRotate(name: String?, degrees: Double) {
        guard let s = voiceItem(name, room: nil) else { return }
        guard degrees.isFinite, abs(degrees) >= 0.5 else { reply("На сколько повернуть?".tr, ok: false); return }
        let quarter = abs(degrees.truncatingRemainder(dividingBy: 90)) < 0.5
        guard let turned = studio.voiceEdit(s, { item, room in
            item = FurnitureEditor.rotated(item, by: degrees, walls: PlanWalls.numbered(room.plan), snap: quarter)
        }) else { reply("Не получилось повернуть предмет".tr, ok: false); return }
        reply(String(format: "Повёрнуто: %@ на %lld°".tr, turned.name.tr, Int(degrees.rounded())), undoable: true)
    }

    private func voiceResize(name: String?, width: Double?, depth: Double?, height: Double?) {
        guard let s = voiceItem(name, room: nil) else { return }
        // Метры; больше 12 — значит, сказали в сантиметрах.
        func size(_ value: Double?) -> Double? {
            guard let value, value.isFinite, value > 0 else { return nil }
            return min(12, max(0.05, value > 12 ? value / 100 : value))
        }
        let w = size(width), d = size(depth), h = size(height)
        guard w != nil || d != nil || h != nil else {
            reply("Какой размер?".tr, detail: "Скажите, например: ширина 1,8 метра".tr, ok: false)
            return
        }
        guard let resized = studio.voiceEdit(s, { item, _ in
            if let w { item.width = w }
            if let d { item.depth = d }
            if let h { item.height = h }
        }) else { reply("Не получилось поменять размер".tr, ok: false); return }
        var text = PlanEditor.meters(resized.width) + " × " + PlanEditor.meters(resized.depth)
        if let height = resized.height { text += " × " + PlanEditor.meters(height) }
        reply(String(format: "Новый размер: %@".tr, resized.name.tr), detail: text + " " + "м".tr, undoable: true)
    }

    /// «#A1B2C3» как есть; иначе nil.
    private static func hexColor(_ text: String) -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let digits = clean.hasPrefix("#") ? String(clean.dropFirst()) : clean
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return "#" + digits
    }

    private func voiceRecolor(name: String?, color: String) {
        guard let s = voiceItem(name, room: nil) else { return }
        guard let hex = Self.hexColor(color) ?? AssistantColors.hex(for: color) else {
            reply(String(format: "Не знаю такой цвет: %@".tr, color), ok: false)
            return
        }
        guard let painted = studio.voiceEdit(s, { item, _ in item.color = hex }) else { reply("Не получилось поменять цвет".tr, ok: false); return }
        reply(String(format: "Новый цвет: %@".tr, painted.name.tr), detail: Self.hexColor(color) == nil ? color : nil, undoable: true)
    }

    private func voiceReplace(name: String, kind: String) {
        guard let s = voiceItem(name, room: nil) else { return }
        let room = studio.rooms[s.room]
        let roomKind = RoomKind.detect(plan: room.plan, proposal: room.proposal)
        guard let entry = StudioVoice.entry(kind: kind, roomKind: roomKind) else { reply(String(format: "В каталоге нет: %@".tr, kind), ok: false); return }
        let old = studio.voiceFurniture(s.room)[s.item]
        let before = studio.estimate.total
        let snap = studio.snapsToWalls
        guard let placed = studio.voiceEdit(s, { item, room in
            var fresh = entry.item
            fresh.x = item.x
            fresh.y = item.y
            fresh.rotation = item.rotation
            item = FurnitureEditor.move(fresh, to: PlanPoint(x: item.x, y: item.y), walls: PlanWalls.numbered(room.plan), snap: snap)
        }) else { reply("Не получилось заменить предмет".tr, ok: false); return }
        store.track("studio_add")
        reply(String(format: "Заменено: %@ → %@".tr, old.name.tr.lowercased(), placed.name.tr.lowercased()),
              detail: estimateDetail(since: before), undoable: true)
    }

    /// Правка плана комнаты голосом: одна правка — один шаг «Отменить»; ошибка PlanEditor — понятным текстом.
    @discardableResult
    private func voicePlanEdit(_ index: Int, title: String, detail: String? = nil, _ change: (FloorPlan) throws -> FloorPlan) -> Bool {
        do {
            let edited = try change(studio.rooms[index].plan)
            if studio.mode == .outside { withAnimation(modeAnimation) { studio.mode = .inside } }
            studio.replacePlan(room: index, with: edited)
            studio.focus = index
            reply(title, detail: detail, undoable: true)
            return true
        } catch {
            reply(error.localizedDescription.tr, ok: false)
            return false
        }
    }

    private func voiceAddWall(room: String?, axis: String?, at: Double?) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = voiceRoom(room) else { return }
        let plan = studio.rooms[index].plan
        // 0…1 вдоль комнаты; больше 1 — метры от начала длинной стороны.
        var share = at ?? 0.5
        if share > 1 { share /= max(0.5, max(plan.width, plan.depth)) }
        share = min(0.9, max(0.1, share))
        let cleanAxis = axis.flatMap { ["x", "y", "along", "across"].contains($0.lowercased()) ? $0.lowercased() : nil }
        voicePlanEdit(index, title: String(format: "Стена добавлена — %@".tr, roomLabel(index))) {
            try PlanEditor.partition($0, axis: cleanAxis, at: share).plan
        }
    }

    /// Номер стены: названный, иначе выбранный на 2D‑плане (в той же комнате); nil — не понятно какая.
    private func voiceWallNumber(_ number: Int?, room index: Int) -> Int? {
        if let number, number > 0 { return number }
        if let pick = studio.voiceWall, pick.room == index { return pick.number }
        return nil
    }

    /// Комната для правки стены: названная; без названия — комната стены, выбранной на 2D‑плане, иначе текущая.
    private func voiceWallRoom(_ room: String?, number: Int?) -> Int? {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return nil }
        if (room ?? "").trimmingCharacters(in: .whitespaces).isEmpty, number == nil || number == 0,
           let pick = studio.voiceWall, studio.rooms.indices.contains(pick.room) { return pick.room }
        return voiceRoom(room)
    }

    private func askWall(_ index: Int, question: String) {
        let count = PlanWalls.numbered(studio.rooms[index].plan).count
        reply(question, detail: String(format: "Скажите номер стены от 1 до %lld или выберите её на 2D‑плане".tr, count), ok: false)
        if studio.mode != .plan { withAnimation(modeAnimation) { studio.mode = .plan } }
        studio.planTool = .walls
    }

    private func voiceRemoveWall(room: String?, number: Int?) {
        guard let index = voiceWallRoom(room, number: number) else { return }
        guard let wall = voiceWallNumber(number, room: index) else { askWall(index, question: "Какую стену убрать?".tr); return }
        let removed = voicePlanEdit(index, title: String(format: "Стена %lld убрана.".tr, wall), detail: "Двери и окна этой стены ушли вместе с ней".tr) {
            try PlanEditor.removeWall($0, number: wall)
        }
        if removed, studio.voiceWall?.room == index { studio.voiceWall = nil }
    }

    private func voiceWallLength(room: String?, number: Int, meters: Double) {
        guard let index = voiceWallRoom(room, number: number) else { return }
        guard let wall = voiceWallNumber(number, room: index) else { askWall(index, question: "Какую стену поменять?".tr); return }
        let length = meters > 50 ? meters / 100 : meters
        voicePlanEdit(index, title: String(format: "Стена %lld — %@ м".tr, wall, PlanEditor.meters(length)),
                      detail: "Мебель и проёмы сдвинулись вместе со стеной".tr) { try PlanEditor.setWallLength($0, wall: wall, to: length) }
    }

    private func voiceCeiling(room: String?, meters: Double) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = voiceRoom(room) else { return }
        let height = meters > 10 ? meters / 100 : meters
        voicePlanEdit(index, title: String(format: "Потолок: %@ м.".tr, PlanEditor.meters(height)), detail: roomLabel(index)) {
            try PlanEditor.setCeilingHeight($0, to: height)
        }
    }

    private func voiceAddOpening(kind: String, room: String?, wall: Int?, width: Double?) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = wall == nil ? voiceWallRoom(room, number: nil) : voiceRoom(room) else { return }
        let number = voiceWallNumber(wall, room: index)
        switch AssistantPlanVoice.newOpening(kind: kind, in: studio.rooms[index].plan, wall: number, width: width) {
        case .failure(let problem):
            reply(problem.localizedDescription, ok: false)
        case .success(let opening):
            voicePlanEdit(index, title: String(format: "%@ — на стене %lld.".tr, opening.name.tr, opening.side.number),
                          detail: String(format: "Ширина %@ · высота %@ м".tr, PlanEditor.meters(opening.spec.width), PlanEditor.meters(opening.spec.height))) {
                try AssistantPlanVoice.adding(opening, to: $0)
            }
        }
    }

    private func voiceRemoveOpening(kind: String?, room: String?, wall: Int?) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = wall == nil ? voiceWallRoom(room, number: nil) : voiceRoom(room) else { return }
        var candidates = AssistantPlanVoice.openings(kind: kind, in: studio.rooms[index].plan, wall: wall)
        // Несколько — берём те, что на стене, выбранной на 2D‑плане.
        if wall == nil, candidates.count > 1, let pick = studio.voiceWall, pick.room == index {
            let onPicked = candidates.filter { $0.side.number == pick.number }
            if !onPicked.isEmpty { candidates = onPicked }
        }
        guard !candidates.isEmpty else { reply("Такого проёма здесь нет".tr, detail: roomLabel(index), ok: false); return }
        guard candidates.count == 1 else {
            let numbers = Array(Set(candidates.map { $0.side.number })).sorted().map { String($0) }.joined(separator: ", ")
            reply("Какой именно?".tr, detail: String(format: "Есть на стенах %@ — скажите номер стены".tr, numbers), ok: false)
            return
        }
        let target = candidates[0]
        voicePlanEdit(index, title: AssistantPlanVoice.removedTitle(target.opening.segment.kind).tr,
                      detail: String(format: "Стена %lld".tr, target.side.number)) { AssistantPlanVoice.removing(target, from: $0) }
    }

    private func voiceListItems(room: String?) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = voiceRoom(room) else { return }
        let items = studio.voiceFurniture(index)
        let name = studio.rooms[index].plan.name.tr
        guard !items.isEmpty else { reply(String(format: "%@: предметов нет".tr, name)); return }
        let list = items.map { $0.name.tr + " " + PlanEditor.meters($0.width) + " × " + PlanEditor.meters($0.depth) + " " + "м".tr }
        reply(name + ": " + StudioItemsText.count(items.count), detail: list.joined(separator: "; "))
    }

    private func voiceListDetails(room: String?) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = voiceRoom(room) else { return }
        let plan = studio.rooms[index].plan
        let walls = PlanWalls.numbered(plan)
        var parts: [String] = []
        for feature in plan.features {
            var text = feature.displayTitle
            if feature.count > 1 { text += " ×\(feature.count)" }
            if let wall = feature.wall { text += " — " + String(format: "стена %lld".tr, wall) }
            parts.append(text)
        }
        if !plan.columns.isEmpty { parts.append(String(format: "Колонн: %lld".tr, plan.columns.count)) }
        let doors = plan.segments.filter { $0.kind == .door }.count
        let windows = plan.segments.filter { $0.kind == .window }.count
        let openings = plan.segments.filter { $0.kind == .opening }.count
        var shape = [String(format: "Стен: %lld".tr, walls.count), String(format: "Потолок %@ м".tr, PlanEditor.meters(plan.ceilingHeight))]
        if doors > 0 { shape.append(String(format: "Дверей: %lld".tr, doors)) }
        if windows > 0 { shape.append(String(format: "Окон: %lld".tr, windows)) }
        if openings > 0 { shape.append(String(format: "Проёмов без двери: %lld".tr, openings)) }
        let name = plan.name.tr
        if parts.isEmpty {
            reply(String(format: "%@: деталей скана нет".tr, name), detail: shape.joined(separator: " · "))
        } else {
            reply(name + ": " + parts.prefix(6).joined(separator: ", "), detail: (parts.dropFirst(6) + shape).joined(separator: " · "))
        }
    }

    // MARK: Рендер: цена

    /// Цена кадра в кредитах (nil — оплата выключена или рендер бесплатный): наибольшее, что спишет рендер, —
    /// кадр и запас проверочных перерисовок конвейера (`GeometryLockedRender.credits`).
    private var renderCredits: Int? {
        guard billing.me?.enabled == true else { return nil }
        return GeometryLockedRender.credits(frames: 1) ?? billing.credits(for: "imageEdit")
    }

    /// В купленном пакете есть рендеры — кредиты не тратятся.
    private var renderFromPack: Bool {
        guard let me = billing.me, me.enabled else { return false }
        let left = me.packs?[BillingView.packKey("imageEdit")] ?? 0
        return left > 0
    }

    /// Цена на кнопке «Рендер HD»: «120 кредитов», «Из пакета»; nil — бесплатно.
    private var renderCostLine: String? {
        if renderFromPack { return "Из пакета".tr }
        guard let credits = renderCredits else { return nil }
        return CreditsText.count(credits)
    }

    private var renderAskMessage: String {
        let about = "ИИ нарисует этот вид как фотографию — около минуты. 3D останется как есть.".tr
        if renderFromPack { return "Рендер спишется из пакета.".tr + " " + about }
        guard let credits = renderCredits else { return about }
        return String(format: "Не больше %lld кр.".tr, credits) + " " + about
    }

    /// «1 комната», «3 комнаты», «5 комнат».
    static func rooms(_ n: Int) -> String {
        let a = n % 10, b = n % 100
        let key = a == 1 && b != 11 ? "%lld комната" : ((2...4).contains(a) && !(12...14).contains(b) ? "%lld комнаты" : "%lld комнат")
        return String(format: key.tr, n)
    }

    private func houseSize(_ twin: TwinSceneController) -> (Double, Double) {
        let xs = twin.twin.polygon.map(\.x), zs = twin.twin.polygon.map(\.z)
        guard let minX = xs.min(), let maxX = xs.max(), let minZ = zs.min(), let maxZ = zs.max() else { return (0, 0) }
        return (max(maxX - minX, maxZ - minZ), min(maxX - minX, maxZ - minZ))
    }

    private var houseOnlyBanner: some View {
        HStack(spacing: 7) {
            Image(systemName: "house").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
            Text("Дом снаружи. Комнаты и квартира — на вкладке «Дизайн»").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(2).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassSurface(in: Capsule())
        .padding(.horizontal, 12)
    }

    private var sampleBanner: some View {
        HStack(spacing: 8) {
            Text("Пример дома — снимите свой, и здесь будет он").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
            Button("3D‑обмер") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { store.showHouseScan = true } }
                .font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassSurface(in: Capsule())
    }

    // MARK: Мелкие элементы карточки «Снаружи»

    private func header(_ title: String, _ detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 6)
            if let detail { Text(detail).font(.caption).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1) }
        }
    }

    private func sub(_ text: String) -> some View {
        Text(text.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func chip(_ title: String, icon: String? = nil, on: Bool = false, danger: Bool = false, fill: Bool = true, _ action: @escaping () -> Void) -> some View {
        let ink: Color = on ? Theme.onAccent : (danger ? Theme.danger : Theme.ink)
        let back: AnyShapeStyle = on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.panelRaised)
        return Button { Haptics.tap(); action() } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.caption2.weight(.bold)) }
                Text(title.tr).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, fill ? 8 : 12).padding(.vertical, 8)
            .frame(maxWidth: fill ? .infinity : nil)
            .background(back, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func swatch(_ color: Color, image: UIImage? = nil, on: Bool, square: Bool = false, label: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            ZStack {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { color }
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: square ? 9 : 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: square ? 9 : 17, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: square ? 12 : 20, style: .continuous).strokeBorder(on ? Theme.accent : .clear, lineWidth: 2.5).padding(-4))
            .padding(4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.tr)
    }

    private func tile(_ title: String, icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(title.tr).font(.system(size: 10, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.ink)
            .frame(width: 70, height: 66)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    static func icon(_ kind: String, name: String) -> String {
        let n = name.lowercased()
        switch kind {
        case "sofa": return "sofa"
        case "chair": return n.contains("кресло") ? "chair.lounge" : "chair"
        case "table", "desk": return "table.furniture"
        case "storage": return n.contains("камин") ? "fireplace" : "cabinet"
        case "bed": return "bed.double"
        case "tv": return "tv"
        case "kitchen": return "stove"
        case "appliance": return n.contains("посудом") ? "dishwasher" : (n.contains("плит") || n.contains("духов") ? "oven" : "refrigerator")
        case "toilet": return "toilet"
        case "sink": return "sink"
        case "shower": return "shower"
        case "bathtub": return "bathtub"
        case "washer": return "washer"
        case "mirror": return "rectangle.portrait"
        case "towel": return "heater.vertical"
        case "boiler": return "drop"
        case "light": return n.contains("подвес") ? "lamp.ceiling" : "lamp.floor"
        case "plant": return "leaf"
        case "stairs": return "stairs"
        default: return "square.on.square.dashed"
        }
    }

    static let skirtings: [(String, String)] = [("#F4F4F2", "Белый"), ("#D9CBB4", "Бежевый"), ("#B89C7D", "Дуб"), ("#7A5A3E", "Орех"), ("#3D3F42", "Графит"), ("#1F1F1F", "Чёрный")]

    // MARK: Снаружи

    @ViewBuilder private var outsideDock: some View {
        if let twin = studio.twin {
            switch studio.outTool {
            case .facade:
                header("Фасад".tr, String(format: "площадь %@ м²".tr, ProStudioController.metres(twin.twin.wallGross, digits: 0)))
                sub("Отделка фасада и кровли — сразу на доме и в смете")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(Array(TwinLook.wallColors.enumerated()), id: \.offset) { index, item in
                            swatch(Color(uiColor: item.1), on: twin.look.wallColor == index, label: item.0) { twin.look.wallColor = index }
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(TwinFacade.allCases) { facade in
                            chip(Self.short(facade), on: twin.look.facade == facade, fill: false) { twin.look.facade = facade }
                        }
                    }
                }
                Text("Кровля".tr).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                roofColors(twin)
            case .roof:
                header("Кровля".tr, String(format: "%@ м²", ProStudioController.metres(twin.twin.roofArea, digits: 0)))
                sub("Покрытие и цвет — сразу на доме и в ведомости материалов")
                roofColors(twin)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(TwinCovering.allCases) { covering in
                            chip(Self.short(covering), on: twin.look.covering == covering, fill: false) { twin.look.covering = covering }
                        }
                    }
                }
            case .windows:
                header("Окна".tr, String(format: "%lld шт.".tr, twin.twin.openings.filter { !$0.isDoor }.count))
                sub("Цвет рам — на всех окнах дома")
                HStack(spacing: 2) {
                    ForEach(Array(TwinLook.frameColors.enumerated()), id: \.offset) { index, item in
                        swatch(Color(uiColor: item.1), on: twin.look.frameColor == index, label: item.0) { twin.look.frameColor = index }
                    }
                }
            case .fence:
                let fences = twin.twin.surroundingObjects.filter { $0.kind == "fence" }
                header("Забор".tr, fences.isEmpty ? nil : String(format: "%lld секц. со съёмки".tr, fences.count))
                sub("Секция 3 м — ставится у дома, ведите пальцем, чтобы поставить на место")
                HStack(spacing: 6) {
                    chip("Добавить секцию", on: true) { twin.addUserObject("fence") }
                    if !fences.isEmpty {
                        let hidden = fences.allSatisfy { twin.state(of: $0.id).hidden }
                        chip(hidden ? "Показать забор" : "Скрыть забор") { for f in fences { twin.setHidden(f.id, !hidden) } }
                    }
                }
                movingHint(twin)
            case .yard:
                header("Участок".tr, twin.userObjects.isEmpty ? nil : String(format: "добавлено %lld".tr, twin.userObjects.count))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(TwinSceneController.plotKinds, id: \.kind) { item in
                            tile(item.title, icon: item.icon) { twin.addUserObject(item.kind) }
                        }
                        tile("Из файла", icon: "doc.badge.plus") { showFileForYard = true; showFiles = true }
                    }
                }
                movingHint(twin)
            case .sun:
                header("Солнце и время".tr, "21 июня".tr)
                sub("Как падает свет на участок утром, днём и вечером")
                HStack(spacing: 8) {
                    Text("06:00").font(.caption2).foregroundStyle(Theme.muted)
                    Slider(value: $studio.sunHour, in: 6...21, step: 0.25).tint(Theme.accent)
                    Text("21:00").font(.caption2).foregroundStyle(Theme.muted)
                }
                Text(String(format: "%02lld:%02lld", Int(studio.sunHour), Int(((studio.sunHour - studio.sunHour.rounded(.down)) * 60).rounded()))).font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
        } else {
            header("Снаружи".tr)
            sub("Для дома: сделайте 3D‑обмер — здесь появятся фасад, кровля, окна, забор, участок и солнце.")
        }
    }

    private func roofColors(_ twin: TwinSceneController) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(Array(TwinLook.roofColors.enumerated()), id: \.offset) { index, item in
                    swatch(Color(uiColor: item.1), on: twin.look.roofColor == index, label: item.0) { twin.look.roofColor = index }
                }
            }
        }
    }

    @ViewBuilder private func movingHint(_ twin: TwinSceneController) -> some View {
        if twin.movingObject != nil {
            HStack(spacing: 6) {
                Text("Ведите пальцем по земле — предмет едет следом").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                Button("Готово") { twin.movingObject = nil }.font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
            }
        }
    }

    private static func short(_ facade: TwinFacade) -> String {
        switch facade { case .siding: return "Сайдинг"; case .plaster: return "Штукатурка"; case .brick: return "Кирпич"; case .blockhouse: return "Блок‑хаус" }
    }

    private static func short(_ covering: TwinCovering) -> String {
        switch covering { case .metaltile: return "Металлочерепица"; case .profroof: return "Профнастил"; case .seam: return "Фальц"; case .softroof: return "Гибкая" }
    }


    // MARK: По фото и из файла

    private func recognize(_ image: UIImage) {
        guard let room = focusRoom else { return }
        recognizing = true
        Task {
            defer { recognizing = false }
            do {
                let item = try await MaterialRecognizer.identifyItem(image, room: room.plan.name)
                if item.isFinish {
                    studio.toast = String(format: "Это отделка «%@» — примерить её на стены или пол можно в «Студии комнаты».".tr, item.title)
                    return
                }
                var piece = DesignFurniture(name: item.title, kind: item.kind, x: 0, y: 0, width: item.width, depth: item.depth, rotation: 0, height: item.height)
                piece.color = item.color
                piece.material = item.furnitureMaterial
                piece.photo = FurniturePhotos.save(item.image, title: item.title, english: item.english)
                studio.add(piece)
                store.track("furniture_from_photo")
            } catch {
                studio.toast = error.localizedDescription
            }
        }
    }

    private func addModel(_ meta: ImportedModels.Meta) {
        var piece = DesignFurniture(name: meta.name, kind: meta.mount.kind, x: 0, y: 0, width: meta.width, depth: meta.depth, rotation: 0, height: meta.height)
        piece.asset = meta.key
        let ceiling = focusRoom.map { $0.plan.ceilingHeight > 1.5 ? $0.plan.ceilingHeight : 2.7 } ?? 2.7
        switch meta.mount {
        case .wall: piece.elevation = max(0.05, min(ceiling - meta.height - 0.05, 1.5 - meta.height / 2))
        case .ceiling: piece.elevation = max(0.05, ceiling - meta.height - 0.01)
        case .floor, .flat: break
        }
        studio.add(piece)
        store.track("furniture_from_file")
    }

    // MARK: Рендер

    static let cutawayPrompt = "The first image is an exact 3D render of this apartment from the 3D model: a cutaway \"dollhouse\" view from above at an angle, with the walls cut at waist height. Turn it into a photorealistic high-end architectural visualization of exactly this cutaway: real materials and textures in exactly the colours of the 3D render (floors, walls, every piece of furniture), soft natural daylight, soft shadows and global illumination, the same plain light grey background around the apartment. Keep exactly the same camera, perspective and framing; every wall, opening, room and piece of furniture must stay at exactly the same pixel position with the same outline and size; the walls stay cut at the same height; do not add, remove, move, resize or reshape anything; no people, no text, no watermark."

    /// Цена — с запасом на проверочный повтор (кадр, искажённый ИИ, перерисовывается).
    private var renderPrice: String {
        guard BillingCenter.shared.me?.enabled == true, let credits = GeometryLockedRender.credits(frames: 1) ?? BillingCenter.shared.credits(for: "imageEdit") else { return "" }
        return String(format: " · %lld кр.".tr, credits)
    }

    /// Фотореализм вида студии через общий геометрически точный конвейер: точные проходы 3D (кадр, линии, глубина, классы)
    /// → рецепт на сервере → проверка линий на iPhone → повтор с поправкой; не вышло — точный 3D‑кадр с пометкой.
    private func makeRender() {
        guard !renderBusy else { return }
        renderBusy = true
        // Пропорция из листа «Снимок этого вида» — эскиз сразу в ней (голосом — кадр как есть).
        let aspect = renderCrop
        renderCrop = nil
        Task {
            defer { renderBusy = false }
            // Кадры SceneKit снимаются сразу (до первого ожидания — ровно тот вид, что на экране), разбор 2K‑эскиза
            // идёт вне главного потока: студия не замирает.
            let sketch: SketchPasses?
            var facts = Self.cutawayPrompt
            var references: [MaterialReference] = []
            var recipe: RenderRecipe
            let look: String
            if studio.mode == .outside, let twin = studio.twin {
                sketch = await exteriorSketch(twin, aspect: aspect)
                facts = twin.houseFacts
                recipe = RenderRecipe(feature: .studio, view: .exterior, fov: sketch?.fov ?? 60,
                                      aspect: sketch.map { LockedShots.aspect(of: $0.beauty) } ?? "3:4")
                recipe.light = .golden
                recipe.outside = .sketch
                look = "studio-outside"
            } else {
                sketch = await cutawaySketch(aspect: aspect)
                references = FurniturePhotos.references(for: studio.rooms.flatMap(\.furniture))
                // Тип объекта: у дома — этаж частного дома, у квартиры — квартира в многоэтажке (без сада за окнами).
                // Разрез стоит на сером фоне — вида из окна в нём нет: только тип объекта и запрет дорисовывать сад вокруг.
                if studio.setting.kind.hasExterior {
                    let what = studio.wholeHouse ? "this private house" : "this floor of a private house"
                    facts = facts.replacingOccurrences(of: "this apartment", with: what)
                        .replacingOccurrences(of: "around the apartment", with: "around the house")
                } else {
                    if studio.setting.kind == .premises {
                        facts = facts.replacingOccurrences(of: "this apartment", with: "these commercial premises")
                            .replacingOccurrences(of: "around the apartment", with: "around the premises")
                    }
                    facts += " " + studio.setting.promptContextEnglish + " Never add a garden, lawn, plot, terrace or street around it."
                }
                if studio.evening { facts += " Evening: warm interior lamps are on, dark blue dusk outside." }
                recipe = RenderRecipe(feature: .studio, view: .interior, fov: sketch?.fov ?? 60, aspect: sketch.map { LockedShots.aspect(of: $0.beauty) } ?? "4:3")
                recipe.light = studio.evening ? .evening : .day
                recipe.outside = .none
                look = "studio-cutaway"
            }
            guard let sketch else { studio.toast = "Не удалось снять 3D для рендера.".tr; return }
            // Ключ задачи на каждое нажатие: связь оборвалась или приложение свернули — повтор отдаёт готовый кадр с сервера.
            let key = "render:studio-\(UUID().uuidString.prefix(8)):0"
            // Задача — своя у каждого проекта (зерно проекта, а не общее на все квартиры и дома за запуск).
            // Отделку и мебель в студии меняют между рендерами, поэтому опорный кадр прошлого рендера не передаётся
            // (он тянул бы ИИ к старым материалам), а движок и запас перерисовок сбрасываются на каждое нажатие.
            let project = studio.rooms.first.map { ($0.plan.apartmentID ?? $0.plan.id).uuidString } ?? studio.title
            let job = RenderJobState.shared(look + "-" + project)
            job.reset()
            job.begin(frames: 1)
            do {
                let result = try await LockedShots.render(sketch, recipe: recipe, facts: facts, products: references, requestKey: key,
                                                          library: .renders, useAnchor: false, job: job, store: store)
                // Кадр уже в пропорции эскиза: на экране то же, что сохранено в «Мои файлы».
                let image = result.image
                renderDraft = false
                withAnimation(.easeInOut(duration: 0.35)) { render = image }
                if result.fallback {
                    studio.toast = GeometryLockedRender.fallbackNote.tr
                    Haptics.warning()
                } else {
                    Haptics.success()
                }
            } catch {
                studio.toast = error.localizedDescription
            }
        }
    }

    /// Разрез «кукольный домик» — точные проходы с камеры вида, 2048 px по длинной стороне (метка выбора спрятана).
    /// `aspect` — пропорция из листа: эскиз сразу в ней, весь вид экрана в кадре; nil — как на экране.
    /// Ортогональная камера («Сверху») или нет Metal — эскиз только по картинке (тогда — середина кадра в пропорции).
    private func cutawaySketch(aspect: StudioRenderAspect?) async -> SketchPasses? {
        guard let view = studio.view, let camera = view.pointOfView else {
            return studio.snapshot().map { shot in SketchPasses(image: aspect.map { $0.cropped(shot) } ?? shot) }
        }
        let bounds = view.bounds.size
        guard bounds.width > 0, bounds.height > 0 else {
            return studio.snapshot().map { shot in SketchPasses(image: aspect.map { $0.cropped(shot) } ?? shot) }
        }
        let ratio = aspect?.ratio ?? bounds.width / bounds.height
        let size = Self.frameSize(ratio: ratio, long: 2048)
        if camera.camera?.usesOrthographicProjection != true, let device = view.device ?? MTLCreateSystemDefaultDevice(),
           let passes = await LockedShots.captureAsync(rig: SketchRig(scene: studio.scene, device: device), scene: studio.scene,
                                                       from: Self.framingCamera(camera, screen: bounds, ratio: ratio),
                                                       size: size, interior: false, hidden: [studio.marker]) {
            return passes
        }
        let hidden = studio.marker.isHidden
        studio.marker.isHidden = true
        defer { studio.marker.isHidden = hidden }
        return LockedShots.snapshot(view).map { shot in SketchPasses(image: aspect.map { $0.cropped(shot) } ?? shot) }
    }

    /// Дом снаружи — точные проходы с камеры вида, 2048 px по длинной стороне (компас спрятан: ИИ превращает его в
    /// предмет). `aspect` — пропорция из листа (весь вид экрана в кадре); nil — 3:4, как раньше.
    private func exteriorSketch(_ twin: TwinSceneController, aspect: StudioRenderAspect?) async -> SketchPasses? {
        let ratio = aspect?.ratio ?? 0.75
        let screen = aspect == nil ? CGSize(width: 3, height: 4) : stageSize
        if let device = MTLCreateSystemDefaultDevice(),
           let passes = await LockedShots.captureAsync(rig: SketchRig(scene: twin.scene, device: device), scene: twin.scene,
                                                       from: Self.framingCamera(twin.cameraNode, screen: screen, ratio: ratio),
                                                       size: Self.frameSize(ratio: ratio, long: 2048), interior: false, hidden: [twin.compass]) {
            return passes
        }
        return exteriorShot(twin, aspect: aspect).map { SketchPasses(image: $0) }
    }

    /// Дом снаружи — кадр того, что сейчас на экране (компас спрятан: ИИ превращает его в предмет): в пропорции `aspect`
    /// (весь вид экрана в кадре), без неё — 3:4.
    private func exteriorShot(_ twin: TwinSceneController, aspect: StudioRenderAspect?) -> UIImage? {
        let screen = aspect == nil ? CGSize(width: 3, height: 4) : stageSize
        return Self.framedShot(scene: twin.scene, camera: twin.cameraNode, screen: screen, ratio: aspect?.ratio ?? 0.75,
                               long: 1536, hidden: [twin.compass])
    }

    /// Черновик комнат: кадр этого вида сразу в пропорции `aspect` (метка выбора спрятана); без 3D‑вида — снимок экрана,
    /// середина в пропорции.
    private func interiorShot(_ aspect: StudioRenderAspect) -> UIImage? {
        if let view = studio.view, let camera = view.pointOfView, view.bounds.width > 0, view.bounds.height > 0,
           let image = Self.framedShot(scene: view.scene ?? studio.scene, camera: camera, screen: view.bounds.size, ratio: aspect.ratio,
                                       long: 2048, hidden: [studio.marker], defaultLighting: view.autoenablesDefaultLighting) {
            return image
        }
        return studio.snapshot().map { aspect.cropped($0) }
    }

    /// Сцена на экране — во весь экран, под полосками сверху и снизу.
    private var stageSize: CGSize {
        CGSize(width: screenSize.width + safeInsets.leading + safeInsets.trailing, height: screenHeight)
    }

    /// Размер кадра с пропорцией `ratio` (ширина к высоте) и длинной стороной `long`.
    private static func frameSize(ratio: CGFloat, long: CGFloat) -> CGSize {
        ratio >= 1 ? CGSize(width: long, height: (long / ratio).rounded()) : CGSize(width: (long * ratio).rounded(), height: long)
    }

    /// Камера кадра в пропорции `ratio` с той же точки: весь вид экрана (`screen` — его размер) попадает в кадр —
    /// кадр шире экрана держит угол по вертикали, уже — по горизонтали; ничего не срезается. Узел не в сцене
    /// (снимки берут у него камеру и положение).
    static func framingCamera(_ camera: SCNNode, screen: CGSize, ratio: CGFloat) -> SCNNode {
        let node = SCNNode()
        let lens = (camera.camera?.copy() as? SCNCamera) ?? SCNCamera()
        let screenRatio = Double(screen.width / max(1, screen.height))
        if !lens.usesOrthographicProjection, screenRatio > 0, ratio > 0 {
            let across = RenderSketch.horizontalFOV(lens, aspect: screenRatio) * Double.pi / 180
            let up = 2 * atan(tan(across / 2) / screenRatio)
            let target = Double(ratio) >= screenRatio ? 2 * atan(tan(up / 2) * Double(ratio)) : across
            lens.projectionDirection = .horizontal
            lens.fieldOfView = CGFloat(min(170, target * 180 / Double.pi))
        }
        node.camera = lens
        node.simdTransform = camera.simdWorldTransform
        return node
    }

    /// Кадр сцены сразу в пропорции `ratio` (длинная сторона — `long` px) с камеры `camera`: весь вид экрана в кадре.
    /// `hidden` на время снимка спрятаны.
    private static func framedShot(scene: SCNScene, camera: SCNNode, screen: CGSize, ratio: CGFloat, long: CGFloat,
                                   hidden: [SCNNode], defaultLighting: Bool = false) -> UIImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let shooter = framingCamera(camera, screen: screen, ratio: ratio)
        scene.rootNode.addChildNode(shooter)
        defer { shooter.removeFromParentNode() }
        let was = hidden.map(\.isHidden)
        hidden.forEach { $0.isHidden = true }
        defer { for (node, state) in zip(hidden, was) { node.isHidden = state } }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = shooter
        renderer.autoenablesDefaultLighting = defaultLighting
        return renderer.snapshot(atTime: 0, with: frameSize(ratio: ratio, long: long), antialiasingMode: .multisampling4X)
    }

    private func renderView(_ image: UIImage) -> some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            // Кадр целиком — в той пропорции, что выбрана в «Снимок этого вида».
            Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 10) {
                Text(renderDraft ? "Черновик этого вида · сохранён в «Мои файлы»".tr : ("Фотореалистичный рендер этого вида".tr + renderPrice))
                    .font(.caption.weight(.bold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 12).padding(.vertical, 7).glassSurface(in: Capsule())
                HStack(spacing: 10) {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview("Рендер".tr, image: Image(uiImage: image))) {
                        Label("Поделиться", systemImage: "square.and.arrow.up").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paperInk)
                            .padding(.horizontal, 16).padding(.vertical, 11).background(.white, in: Capsule())
                    }
                    Button { withAnimation { render = nil } } label: {
                        Label("К 3D", systemImage: "cube").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 16).padding(.vertical, 11).background(Theme.accentGradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 30)
        }
        .transition(.opacity)
    }

    private func busy(_ text: String) -> some View {
        VStack(spacing: 12) {
            ProgressView().tint(Theme.accent).controlSize(.large)
            Text(text.tr).font(.headline).foregroundStyle(Theme.ink).multilineTextAlignment(.center).padding(.horizontal, 30)
        }
        .padding(.vertical, 28).padding(.horizontal, 12)
        .glassCard(radius: 28)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white.opacity(0.35)).ignoresSafeArea()
    }
}

/// Первое знакомство со студией («что это и как устроено»). В демо и на снимках экрана не показывается.
private struct StudioIntroGate: ViewModifier {
    let active: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if active {
            content.featureIntro(.proStudio)
        } else {
            content
        }
    }
}

/// Цены объекта поменялись — уровень, свои цены и черновые («Как считаем»), коэффициент региона, рыночный прайс:
/// смета студии пересчитывается сразу, чтобы итог на холсте и «Смета PDF» не отставали от панели сметы.
private struct StudioPriceRefresh: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let studio: ProStudioController

    func body(content: Content) -> some View {
        content
            .onChange(of: store.objectPriceSettings) { _, _ in studio.refreshEstimate() }
            .onChange(of: store.objectLaborFactor) { _, _ in studio.refreshEstimate() }
            .onChange(of: store.workPriceOverrides) { _, _ in studio.refreshEstimate() }
            .onChange(of: store.priceBook.updatedAt) { _, _ in studio.refreshEstimate() }
    }
}

/// Подписи в 3D: выбранный предмет («Диван · 2,20 × 0,95 м», при перетаскивании — до стены) и линейка.
struct StudioLabelsOverlay: View {
    @ObservedObject var labels: StudioLabels

    var body: some View {
        GeometryReader { _ in
            ZStack(alignment: .topLeading) {
                if let label = labels.selection {
                    Text(label.text).font(.caption.weight(.bold)).foregroundStyle(Theme.onAccent).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.accent, in: Capsule())
                        .shadow(color: Theme.accent.opacity(0.3), radius: 6, y: 2)
                        .fixedSize()
                        .position(label.point)
                }
                if let label = labels.measure {
                    Text(label.text).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color.white.opacity(0.92), in: Capsule())
                        .shadow(color: Theme.raisedShadow, radius: 8, y: 4)
                        .fixedSize()
                        .position(label.point)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
/// Карточка «Открыть студию» — вход из комнаты, квартиры, дома и главной.
struct ProStudioCard: View {
    var subtitle = "Мебель, стены, отделка и замеры — внутри и снаружи. Как отдельное профессиональное приложение."
    var title = "Открыть студию"

    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile("cube.transparent", palette: .green, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.ink)
                Text(subtitle.tr).font(.system(size: 13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Text("Открыть").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 14).frame(height: 36)
                .background(Theme.accentGradient, in: Capsule())
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(22)
    }
}

/// Голос: вид мебели → запись каталога, сначала из подходящих комнате.
enum StudioVoice {
    static func entry(kind: String, roomKind: RoomKind) -> FurnitureCatalog.Entry? {
        let k = kind.lowercased()
        func matches(_ entry: FurnitureCatalog.Entry) -> Bool {
            entry.kind == k || entry.item.model == k || (k == "light" && StudioPriceBook.priceKind(entry.item) == "light")
        }
        return FurnitureCatalog.entries(for: roomKind).first(where: matches) ?? FurnitureCatalog.all.first(where: matches)
    }
}
