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
            // «Дом из комнат»: у дома свой фасад — открываем с ним откуда угодно, а не с чужим образцом.
            let house = house ?? (apartmentID ?? plans.first?.apartmentID).flatMap { HouseFromRoomsStore.house(for: $0) }
            let focusID = planID ?? (self.house == nil && apartmentID == nil ? latest?.id : nil)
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
    /// «Щиток и проверка» из слоя «Сети»: экран «Инженерные сети» поверх студии.
    @State private var engineeringOpen = false
    /// Сколько места под верхней строкой занимает плашка Ники; 0 — она шар.
    @State private var nikaRoom: CGFloat = 0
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
    /// Запрос «По фото»: «Отмена» на карточке ожидания обрывает его (сеть может висеть до 4 минут).
    @State private var recognizeTask: Task<Void, Never>?
    @State private var showFileForYard = false
    // Подсказка первого входа, вопрос перед платным рендером, отметка «Сохранено»
    @ObservedObject private var billing = BillingCenter.shared
    @AppStorage("coach.proStudio") private var coachSeen = false
    @AppStorage("coach.studio2") private var coach2Seen = false
    /// Подсказка первого входа вот‑вот появится — подсказка о щипке ждёт её конца (иначе обе разом и показ сгорает).
    @State private var coachPending = false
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
    @State private var settingsOpen = false
    @State private var extrasOpen = false
    // «Снимок этого вида»: карточка под живым 3D (не системный лист), ход HD на плашке, готовый кадр
    @State private var renderCardOpen = false
    @State private var renderCardHeight: CGFloat = 250
    /// Что за кадр на экране результата: черновик, HD или точный 3D вместо искажённого.
    @State private var renderKind: StudioRenderResult.Kind = .draft
    /// Кредиты, возвращённые за показанный точный 3D‑кадр (строка под ним); у черновика и обычного HD — 0.
    @State private var renderRefunded = 0
    /// Списано за показанный кадр по чеку сервера (`LockedRenderResult.chargedCredits`); nil — не сообщал.
    @State private var renderCharged: Int?
    /// Сколько шёл показанный кадр (`LockedRenderResult.seconds`): «Готово за 58 с»; у черновика — nil.
    @State private var renderSeconds: Double?
    /// Последний запрос HD — для бесплатной перерисовки того же кадра.
    @State private var renderRun: StudioRenderRun?
    /// Точный 3D‑кадр того же вида — сравнение «3D / рендер».
    @State private var renderBefore: UIImage?
    /// Рисуется HD: задача (её останавливают), ход на плашке.
    @State private var renderTask: Task<Void, Never>?
    @State private var renderJobShown: RenderJobState?
    @State private var renderRunning: StudioRenderRun?
    /// HD готов, пока человек правил план: плашка «Рендер готов · Смотреть».
    @State private var renderPending: UIImage?
    /// «Пополнить»: экран кредитов.
    @State private var billingOpen = false
    // «ИИ‑дизайн»: ИИ‑дизайнер для комнаты в фокусе (как в карточке плана), концепция — сразу в студии
    @State private var designTarget: StudioDesignTarget?
    @State private var designBusy = false
    /// Дизайн только что применён: плашка «Дизайн готов · Сделать рендер» (уходит сама через 8 с или по касанию сцены).
    @State private var designDone = false
    /// Файл выгрузки собирается: плашка «Готовим чертежи…» (русский ключ); пока она есть, второй файл не начинается.
    @State private var exporting: String?
    /// «Открыть чертежи»: экран листов (разделы, оформление, печать).
    @State private var drawingRequest: DrawingRequest?
    /// Фото из «Файлов» для комнаты: сначала вопрос с ценой, потом распознавание.
    @State private var filePhoto: UIImage?
    @State private var filePhotoAsk = false
    /// Первое сохранение за это открытие студии уже объяснено тостом.
    @State private var savedOnce = false
    @AppStorage("studio.render.aspect") private var renderAspect: StudioRenderAspect = .standard
    // Лист предмета открывают «Размер» и «Вид и материал»; без них у предмета — только меню над ним.
    @ObservedObject private var objectBus = StudioObjectBus.shared
    @ObservedObject private var prefs = StudioPrefs.shared
    /// Предмет, для которого студия открыла лист предмета (выбор сменился на него же — лист остаётся).
    @State private var objectSheetFor: ProStudioController.Selection?
    /// Последняя открытая вкладка: лист, потянутый пальцем, открывается на ней.
    @State private var lastTab: StudioSheetTab?
    /// Меню комнаты на плане («Переименовать», «Отделка», «Размеры», «Удалить комнату») — у точки касания.
    @State private var roomMenu: StudioRoomMenuTarget?
    /// «×» в примере с правками: выйти без сохранения?
    @State private var leaveAsk = false
    /// Эта студия в списке «стереть после сбоя» (`StudioPendingPurge`): её удаления ещё можно отменить, пока она открыта.
    @State private var session = UUID()
    /// Объект, в котором открыли студию: дизайн ИИ, пришедший после закрытия, ложится в него.
    @State private var openedProject: UUID?
    /// «Выгрузка» из «Поиска» и голосом: выбор, что выгрузить (тот же набор, что в меню рельса).
    @State private var shareAsk = false
    /// «Удалено: диван · Отменить» — после удаления и замены предмета.
    @State private var undoNote: String?
    @State private var undoTick = 0
    /// Чья плашка: номер правки и этаж, на которых она появилась. Другая правка, «Отменить»/«Вернуть» или другой этаж —
    /// плашка уходит, и её «Отменить» не отменяет чужой шаг.
    @State private var noteEdits = 0
    @State private var noteLevel = 0
    /// Когда показана плашка «Удалено · Отменить»: ответ, пришедший позже (не вместе с ней), её сменяет.
    @State private var undoShownAt = Date.distantPast
    /// Что было в комнатах до правки — понять, что предмет удалили или заменили.
    @State private var itemsSeen = StudioItemsSeen()
    /// Высота тела без клавиатуры (для расчёта, сколько закрывает клавиатура).
    @State private var bodyHeight: CGFloat = 0
    /// «Мебель скрыта · Показать» нажали — тост «Мебель снова видна» не нужен.
    @State private var unhideByChip = false
    /// Ключ сохранённого режима (2D или 3D) проекта; nil — пример и снимки экрана: не сохраняем.
    private let modeKey: String?
    /// Начальное состояние (снимки экрана, демо): вызывается, когда сцена уже на экране.
    private let configure: ((ProStudioController) -> Void)?

    @MainActor init(plans: [FloorPlan], focus: (FloorPlan.ID, UUID?)?, title: String, house: HouseResult?, startOutside: Bool, persist: Bool,
                    startMode: ProStudioController.Mode? = nil, startPanel: StudioPanel? = nil, startPlanTool: StudioPlanTool? = nil,
                    isDemo: Bool = false, setting: ObjectSetting? = nil, configure: ((ProStudioController) -> Void)? = nil) {
        self.persist = persist
        self.isDemo = isDemo
        self.startPanel = startPanel
        self.configure = configure
        let key = persist && !isDemo ? Self.modeKey(plans) : nil
        self.modeKey = key
        // Без явного режима студия открывается на плане (план — главный экран); у своего проекта — в том режиме,
        // в котором его оставили (2D или 3D). Снимки экрана, «снаружи» и инструмент плана — как просили.
        var mode = startMode
        if mode == nil, startPlanTool == nil, configure == nil, !startOutside, !plans.isEmpty {
            let saved = key.flatMap { UserDefaults.standard.string(forKey: $0) }.flatMap(ProStudioController.Mode.init(rawValue:))
            mode = saved == .inside ? .inside : .plan
        }
        // Внутри автозамыкания: студия и сцена дома строятся один раз, а не при каждой перерисовке родителя.
        // Тип объекта: пример «Дом в соснах» — дом; иначе — активный объект (квартира — без дома снаружи).
        let setting: ObjectSetting = setting ?? (isDemo ? .demoHouse : .forRooms(plans))
        _studio = StateObject(wrappedValue: Self.makeStudio(plans: plans, focus: focus, title: title, house: house, startOutside: startOutside,
                                                            startMode: mode, startPlanTool: startPlanTool, setting: setting))
        _planMounted = State(initialValue: mode == .plan || startPlanTool != nil)
    }

    /// Ключ последнего режима проекта (квартира или комната).
    private static func modeKey(_ plans: [FloorPlan]) -> String? {
        plans.first.map { "studio.mode." + ($0.apartmentID ?? $0.id).uuidString }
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
                // «Снимок этого вида»: рамка выбранной пропорции над живым 3D — что в ней, то и в кадре.
                if renderCardOpen, render == nil, studio.mode != .plan {
                    StudioAspectFrame(aspect: renderAspect, insets: stageInsetsNow)
                        .transition(.opacity)
                }
                chrome(geo)
                overlays
                // Миниатюра из каталога летит к месту предмета (касания проходят насквозь).
                WowFlyLayer()
            }
            .onChange(of: geo.size.height, initial: true) { _, height in bodyHeight = height }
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
        .onAppear(perform: appear)
        .onDisappear(perform: disappear)
        .onReceive(AssistantBus.shared.studio) { handle($0) }
        // Голос внутри студии: что на экране (комнаты, предметы, стены, детали скана) и инструменты studio.*.
        .assistantScreen("studio", title: "3D‑студия".tr, tools: AssistantToolCatalog.studio,
                         details: { studio.voiceDetails() }, handle: { action in voicePerform(action) })
        .onChange(of: studio.mode) { _, mode in
            if mode == .plan { planMounted = true }
            // Свой проект откроется в том же режиме (снаружи — нет: дом открывают отдельно).
            if let modeKey, mode != .outside { UserDefaults.standard.set(mode.rawValue, forKey: modeKey) }
            publish()
        }
        .onChange(of: studio.focus) { _, _ in publish() }
        .onChange(of: studio.selection) { _, _ in publish() }
        .onChange(of: studio.revision) { _, _ in publish() }
        .onChange(of: studio.estimate.total) { old, new in showDelta(new - old) }
        .onChange(of: studio.toast) { _, text in
            scheduleToastHide(text)
            // Новое сообщение важнее старой плашки «Удалено · Отменить»: она стоит над тостом и прятала ответы
            // («Гостиная: 8 предметов») до 4 с. Отменить по-прежнему можно кнопкой ↶ внизу.
            if text != nil, undoNote != nil, Date().timeIntervalSince(undoShownAt) > 0.6 { hideUndoNote() }
        }
        .modifier(StudioPriceRefresh(studio: studio))
        // Студия всегда в «Дне», как в 162: 3D‑сцена, холсты и панели рассчитаны на светлую тему.
        .environment(\.colorScheme, .light)
        .preferredColorScheme(.light)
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
    /// Меню комнаты: комната и точка касания (координаты экрана; nil — середина свободной области).
    private struct StudioRoomMenuTarget: Equatable { let room: Int; let point: CGPoint? }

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
        studio.closed = false
        if openedProject == nil { openedProject = store.activeProjectID }
        if persist {
            studio.onSave = { plan in
                store.savePlan(plan)
                flashSaved()
            }
            // Удалённая комната сразу уходит из проекта; её файлы стираются при закрытии студии (до этого «Отменить» её вернёт).
            // Снимок комнаты — ещё и в список «стереть после сбоя»: закроет студию система или помощник — файлы не
            // останутся ничьими, а оплаченные рендеры попадут в «Оплаченные» при следующем открытии студии.
            let session = session
            studio.onDelete = { plan in
                store.floorPlans.removeAll { $0.id == plan.id }
                StudioPendingPurge.add(plan, project: store.activeProjectID, session: session)
            }
            if !isDemo {
                StudioPendingPurge.sweep(store: store)
                StudioPendingPurge.open(session)
            }
        }
        StudioPriceBook.userFloorPrice = { key in UserMaterialFiles.material(key)?.pricePerM2 }
        loadNetworkSettings()
        library = ImportedModels.all()
        // Что стоит в комнатах сейчас — чтобы после удаления предложить «Отменить».
        itemsSeen = StudioItemsSeen(studio.rooms)
        // Голос ждёт режим студии — публикуем сразу, до `configure`.
        publish()
        // Сохранённое «Скрыть мебель» («Вид и привязки») действует и в 3D.
        StudioPrefs.shared.apply(to: studio)
        // Второе касание пола той же комнаты в 3D — то же меню комнаты у пальца, что на плане.
        studio.onRoomMenu = { room, point in openRoomMenu(room, at: point) }
        // Открыли сразу на панели (голосом, из другого экрана) — подсказку первого входа не прячем под лист: она будет в следующий раз.
        if firstVisit && startPanel == nil {
            coach2Seen = true
            coachSeen = true
            coachPending = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                // Подсказки — когда 3D уже нарисовано, а не поверх заставки «Строим 3D…» (не дольше 15 с ожидания).
                var waited = 0
                while studio.mode == .inside, !studio.sceneDrawn, waited < 150 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    waited += 1
                }
                withAnimation(.easeInOut(duration: 0.25)) { studio.coachStep = 0 }
                coachPending = false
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
        studio.closed = true
        // Поверх — её же прогулка, чертёж или «Электрика и трубы»: студия открыта, просто не видна.
        guard !covered else { return }
        AssistantBus.shared.studioClosed()
        // Меню над предметом и лист товара — только пока студия на экране.
        StudioAnchor.shared.rect = nil
        StudioObjectBus.shared.shopOpen = false
    }

    /// Поверх студии её же экран во весь рост.
    private var covered: Bool { walk != nil || drawingRequest != nil || engineeringOpen }

    private func uncover() {
        walk = nil
        drawingRequest = nil
        engineeringOpen = false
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
        // Место плашки Ники; в примере что‑то меняли — просьба открыть другое его не закроет.
        .modifier(NikaInStudio(room: $nikaRoom, edited: (!persist || isDemo) && studio.hasUndoableEdits))
    }

    private func updateLayout(_ size: CGSize, insets: EdgeInsets) {
        studio.canvasSize = size
        if screenSize != size { screenSize = size }
        if safeInsets != insets { safeInsets = insets }
        let wide = size.width >= 700
        if wide != wideLayout { wideLayout = wide }
    }

    /// «×»: сначала подсказка, меню комнаты, панель слева (iPad) и лист на весь экран (его верх — сразу под «×»);
    /// потом — выход. Пример не сохраняется: если в нём что‑то меняли, сначала спрашиваем.
    private func close() {
        if studio.coachStep != nil { finishCoach(); return }
        if roomMenu != nil { closeRoomMenu(); return }
        if render != nil { closeResult(); return }
        if renderCardOpen { closeRenderCard(); return }
        if studio.panel != nil, wideLayout { withAnimation(.snappy) { studio.panel = nil }; return }
        if !wideLayout, sheetDetent == .full { collapseSheet(); return }
        // Правки на других этажах тоже считаются: у каждого этажа своя история «Отменить».
        if !persist || isDemo, studio.hasUndoableEdits { leaveAsk = true; return }
        leave()
    }

    /// Выход из студии — любым путём (крестик, «Выйти» у примера, «Свой проект», «Обойти дом», «Снять комнату»): удалённые комнаты —
    /// насовсем, замыкания контроллера отпущены (иначе закрытая студия вместе со сценой держится в памяти через
    /// `onRoomMenu` и `onDelete`, захватившие этот экран), потом `next` — когда студия уже ушла с экрана.
    private func leave(then next: (() -> Void)? = nil) {
        purgeDeletedRooms()
        studio.onRoomMenu = nil
        studio.onDelete = nil
        dismiss()
        if let next { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: next) }
    }

    /// Комнаты, удалённые в студии и не возвращённые «Отменить», — насовсем, с файлами (скан, рендеры). Только при
    /// выходе: `onDisappear` срабатывает и под полноэкранными окнами (прогулка), пока студия ещё открыта и «Отменить»
    /// должна вернуть комнату целиком.
    private func purgeDeletedRooms() {
        guard persist, !isDemo else { return }
        for plan in studio.deletedRooms where !store.floorPlans.contains(where: { $0.id == plan.id }) { store.deletePlan(plan) }
        studio.deletedRooms.removeAll()
        // Удаления этой студии разобраны (стёрты или отменены) — снимки «после сбоя» больше не нужны.
        StudioPendingPurge.forget(session: session)
        StudioPendingPurge.close(session)
    }

    /// «Свой проект» из примера: студия закрывается, открывается обмер комнаты.
    private func startOwnProject() {
        leave { store.showRoomScan = true }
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
        // Кнопки «Сохранить» нет — первое сохранение за открытие студии объясняем словами (не поверх другого ответа).
        if !savedOnce, studio.toast == nil {
            savedOnce = true
            studio.toast = "Сохранено. Дальше всё сохраняется само".tr
        }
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
            // Пока SceneKit не нарисовал первый кадр (первое открытие после установки — сборка шейдеров), над 3D —
            // «Строим 3D: стены, свет, мебель…», а не пустое место.
            if !studio.rooms.isEmpty { ProStudioSceneView(studio: studio).overlay { StudioSceneLoadingCover(studio: studio) } }
            if studio.mode == .outside {
                if let twin = studio.twin { StudioTwinStage(twin: twin) } else { Self.stageColor }
            }
            if planMounted, !studio.rooms.isEmpty { planCanvas }
            if studio.mode == .inside { StudioLabelsOverlay(labels: studio.labels) }
        }
        .ignoresSafeArea()
        .studioCoachTarget(0)
    }

    private var planCanvas: some View {
        let on = studio.mode == .plan
        // Низ рельса из стольких ячеек, сколько их сейчас: широкий план под ним не встаёт.
        let railTop: CGFloat = safeInsets.top + 4
        let railBottom: CGFloat = railTop + StudioChromeMetrics.railHeight(railCount) + 8
        return StudioPlanCanvas(rooms: studio.rooms, revision: studio.revision, focus: studio.focus, selection: studio.selection,
                                tool: $studio.planTool, openingTemplate: $studio.openingTemplate, layers: studio.layers,
                                flagged: studio.flagged, insets: planInsets, cardBottom: planCardBottom, selectionBottom: planSelectionBottom,
                                fitToken: fitToken, actions: planActions, isActive: on, landing: studio.landing,
                                railBottom: railBottom, sheetBottom: planSheetBottom, roomFocusToken: studio.roomFocusToken,
                                networks: studio.networkDrawing)
            .opacity(on ? 1 : 0)
            .allowsHitTesting(on)
            .accessibilityHidden(!on)
    }

    private var planActions: StudioPlanActions {
        let studio = studio
        var actions = StudioPlanActions(
            select: { room, item in
                studio.select(room: room, item: item)
                // Касание плана мимо предметов над поднятым листом — лист уходит вниз.
                if item == nil { stageTapped() }
            },
            replaceFurniture: { room, item, value in studio.replaceFurniture(room: room, item: item, with: value) },
            replacePlan: { room, plan in studio.replacePlan(room: room, with: plan) },
            itemAction: { action in itemAction(action) },
            notify: { text in studio.toast = text },
            openListEditor: { room in
                guard studio.rooms.indices.contains(room) else { return }
                // «Списком» правит сохранённый план; у примера его нет — вместо вечной загрузки объясняем.
                guard store.floorPlans.contains(where: { $0.id == studio.rooms[room].id }) else {
                    studio.toast = "Это пример — правки в нём не сохраняются. В своём проекте всё сохраняется само.".tr
                    return
                }
                editOpenings = studio.rooms[room].id
            },
            selectionAnchor: { point in coachAnchor = point },
            drop: { name, room, point in dropEntry(name, room: room, at: point) },
            wallPicked: { pick in studio.voiceWall = pick })
        // Подпись «220 × 95 см» у выбранного — лист «Размер».
        actions.openSize = { openObjectSheet(.size) }
        // Второе касание подписи комнаты или удержание на комнате — меню комнаты у пальца.
        actions.roomMenu = { room, point in openRoomMenu(room, at: point) }
        // Вторая сторона общей двери из листа «Тип и цена» — тем же шагом «Отменить», что и первая.
        actions.replaceTwin = { room, plan in studio.replaceTwinPlan(room: room, with: plan) }
        return actions
    }

    /// Лист предмета на вкладке: «Размер» или «Вид и материал». Без выбранного предмета — подсказка.
    private func openObjectSheet(_ tab: StudioObjectBus.Tab) {
        guard studio.selectedItem != nil else { studio.toast = "Сначала выберите предмет".tr; return }
        if !wideLayout, sheetDetent != .collapsed { collapseSheet() }
        objectSheetFor = studio.selection
        withAnimation(sheetAnimation) {
            objectBus.tab = tab
            objectBus.collapsed = false
            objectBus.sheetOpen = true
        }
    }

    /// Касание сцены мимо предметов (план или 3D): поднятый лист сворачивается. Остаётся открытым для «Отделки»
    /// (там касанием выбирают комнату и красят кистью) и пока работают кисть или рулетка.
    private func stageTapped() {
        if roomMenu != nil { closeRoomMenu() }
        if designDone { withAnimation(.snappy) { designDone = false } }
        guard sheetExpanded, sheetTab != .finish, !studio.brush, studio.tool != .measure,
              studio.mode != .plan || studio.planTool == .select else { return }
        collapseSheet()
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

    /// Сколько снизу закрывает лист предмета (на телефоне), с клавиатурой, пока вводят размер: выбранный под ним —
    /// план сдвигается вверх.
    private var planSelectionBottom: CGFloat {
        guard showsObjectSheet, !wideLayout, objectHeight > 0 else { return 0 }
        return objectHeight + max(safeInsets.bottom, keyboardHeight)
    }

    /// Поднятый лист вкладок от нижнего края экрана (0 — свёрнут): «сюда встанет» и комната на плане не прячутся под ним.
    private var planSheetBottom: CGFloat {
        guard sheetExpanded else { return 0 }
        return sheetDetent == .full ? fullHeight : halfHeight
    }

    /// Клавиатура от нижнего края экрана (0 — спрятана).
    private var keyboardHeight: CGFloat {
        guard bodyHeight > 0, screenSize.height - bodyHeight > 40 else { return 0 }
        return screenSize.height - bodyHeight + safeInsets.bottom
    }

    private func itemAction(_ action: StudioItemAction) {
        switch action {
        case .rotate: studio.rotateSelected()
        case .duplicate: studio.duplicateSelected()
        case .recolor:
            // Лист предмета: вкладка «Вид и материал».
            openObjectSheet(.look)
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
                // «Размер» и «Вид и материал» из «ещё» меню открывают лист предмета.
                StudioObjectMenuLayer(studio: studio, limits: objectMenuLimits, more: { objectBus.sheetOpen = true })
            }
            leftPanel
            bottomArea
            // Готовый кадр — под строкой «×» и помощника: голос работает и над рендером.
            if let render {
                renderResult(render)
                    .transition(.opacity)
            }
            // Последним: тост («Диван — в комнате …», «В избранном») виден и над поднятым листом.
            topLeft
            if toastAtBottom { bottomToast }
            roomMenuLayer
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

    /// Верхняя строка и под ней — плашка Ники, когда она есть: столбик, листы и меню начинаются ниже. План и камера не прыгают.
    private var topReserve: CGFloat { StudioChromeMetrics.topReserve + nikaRoom }

    /// Лист «на весь экран»: под верхней строкой и плашкой Ники.
    private var fullHeight: CGFloat { max(halfHeight, screenHeight - safeInsets.top - topReserve) }

    /// Телефон: лист вкладок поднят (половина или весь экран).
    private var sheetExpanded: Bool { !wideLayout && sheetDetent != .collapsed }

    /// iPad: панель слева открыта — смета, «О проекте» или вкладка.
    private var leftPanelOpen: Bool {
        wideLayout && (studio.panel == .estimate || studio.panel == .info || sheetDetent != .collapsed)
    }

    private var leftPanelWidth: CGFloat { screenSize.width >= 1000 ? 400 : 360 }

    /// Лист предмета вместо нижней карточки — только когда его открыли («Размер», «Вид и материал», подпись размеров);
    /// просто выбранному предмету хватает меню над ним (на плане — только с «Выбором»: у инструмента своя карточка).
    private var showsObjectSheet: Bool {
        !renderCardOpen && objectBus.sheetOpen && studio.selectedItem != nil && studio.mode != .outside && (studio.mode != .plan || studio.planTool == .select)
    }

    /// Лист предмета не выше рельса справа: что не влезает, прокручивается.
    private var objectSheetMaxHeight: CGFloat {
        let railBottom = 4 + StudioChromeMetrics.railHeight(railCount) + 8
        return max(240, screenHeight - safeInsets.top - safeInsets.bottom - railBottom)
    }

    /// Телефон: смета или «О проекте» подняты системным листом (до 62 % экрана) — ползунок под рельсом он закрыл бы
    /// наполовину, поэтому тот прячется; рельс остаётся («Смета» снова закрывает смету).
    private var estimateSheetUp: Bool { !wideLayout && (studio.panel == .estimate || studio.panel == .info) }

    /// Края экрана, занятые хромом (координаты всего экрана): сверху «×» и помощник, справа рельс с ползунком,
    /// снизу карточка вкладок, поднятый лист или лист предмета (с клавиатурой), слева панель iPad.
    /// 3D вписывает модель в оставшуюся область.
    private var stageInsetsNow: EdgeInsets {
        let safe = safeInsets
        if renderCardOpen {
            // Рендер: рамка кадра и 3D — между верхней строкой, ползунком (рельсом на iPad) и карточкой.
            let right: CGFloat = wideLayout ? StudioChromeMetrics.railReserve : (renderSliderLength != nil ? Self.renderSliderReserve : 8)
            return EdgeInsets(top: safe.top + StudioChromeMetrics.topReserve + 4, leading: safe.leading + 8,
                              bottom: bottomBlock + safe.bottom + 8, trailing: safe.trailing + right)
        }
        let rail = !sheetExpanded || railRoom(screenSize.height) >= StudioChromeMetrics.railHeight(3)
        var bottom = bottomBlock + safe.bottom
        if showsObjectSheet, !wideLayout { bottom = objectHeight + max(safe.bottom, keyboardHeight) }
        return EdgeInsets(top: safe.top + StudioChromeMetrics.topReserve + 4,
                          leading: safe.leading + (leftPanelOpen ? leftPanelWidth + 16 : 8),
                          bottom: bottom + 8,
                          trailing: safe.trailing + (rail ? StudioChromeMetrics.railReserve : 8))
    }

    /// Нижняя карточка вкладок: у комнат — всегда, у дома — снаружи; на iPad её место занимает открытая панель слева.
    private var showsTabCard: Bool {
        let hasTabs = studio.mode == .outside ? studio.twin != nil : !studio.rooms.isEmpty
        return hasTabs && !showsObjectSheet && !leftPanelOpen && !renderCardOpen
    }

    /// Верх свёрнутой карточки от нижнего края экрана.
    private var cardTop: CGFloat { StudioChromeMetrics.cardBottom(safeBottom: safeInsets.bottom) + cardHeight }

    /// Сколько занято снизу (от нижней границы безопасной зоны): карточка, лист вкладок или лист предмета.
    private var bottomBlock: CGFloat {
        if renderCardOpen { return renderCardHeight + (wideLayout ? 8 : 0) }
        if showsObjectSheet { return objectHeight }
        guard showsTabCard else { return 0 }
        if sheetExpanded { return max(0, (sheetDetent == .full ? fullHeight : halfHeight) - safeInsets.bottom) }
        return max(0, cardTop - safeInsets.bottom)
    }

    /// Снизу слева: на iPad лист предмета стоит справа, слева ничего не мешает.
    private var leftBottomBlock: CGFloat { wideLayout && (showsObjectSheet || renderCardOpen) ? 0 : bottomBlock }

    /// «Отменить / Вернуть»: и над листом на половину (сразу после «добавить» или отделки); прячется только на весь экран.
    private var showsUndo: Bool {
        studio.mode != .outside && !studio.rooms.isEmpty && !(sheetExpanded && sheetDetent == .full) && !renderCardOpen
    }

    /// Тост — снизу, когда лист поднят на весь экран: сверху он закрыл бы ручку и вкладки листа.
    private var toastAtBottom: Bool { sheetExpanded && sheetDetent == .full }

    private var showsObjectMenu: Bool {
        studio.selection != nil && studio.mode != .outside && render == nil && !sheetExpanded && !renderCardOpen
    }

    // MARK: Рендер: раскладка карточки «Снимок этого вида»

    /// Телефон в рендере: рельса нет (на iPad рельс остаётся); сверху, как всегда, «×», «2D | 3D | Снаружи» и помощник.
    private var renderModeTopRow: Bool { renderCardOpen && !wideLayout && render == nil }

    /// Полоса справа под ползунок высоты камеры в рендере: 44 pt и поля.
    private static let renderSliderReserve: CGFloat = StudioChromeMetrics.button + 10 + 8

    /// Ползунок «Сверху … Глаза» в рендере на телефоне: под верхней строкой, до карточки (не длиннее 380 pt);
    /// nil — не нужен (план, «Весь дом» снаружи) или не помещается.
    private var renderSliderLength: CGFloat? {
        guard renderModeTopRow, studio.mode == .inside, !studio.rooms.isEmpty,
              !(studio.wholeHouse && studio.housePreset == .outside) else { return nil }
        let free = screenSize.height - topReserve - 8 - renderCardHeight - 16
        return free >= 120 ? min(380, free) : nil
    }

    /// «2D | 3D | Снаружи» в верхней строке: «Снаружи» — у дома (как в «Этажах»).
    private var modeSegmentItems: [StudioModeSegment.Item] {
        var items = [StudioModeSegment.Item(id: "2d", title: "2D", label: "2D‑план"),
                     StudioModeSegment.Item(id: "3d", title: "3D", label: "Показать в 3D")]
        if studio.twin != nil, !studio.twinIsSample || isDemo {
            items.append(StudioModeSegment.Item(id: "outside", title: "Снаружи", label: "Дом снаружи"))
        }
        return items
    }

    /// Режимы видны всегда, когда их больше одного (у дома без комнат режим один — «Снаружи»); над готовым кадром — нет.
    private var showsModeSegment: Bool { !studio.rooms.isEmpty && render == nil }

    private var modeSegmentSelected: String {
        switch studio.mode {
        case .plan: return "2d"
        case .inside: return "3d"
        case .outside: return "outside"
        }
    }

    /// 2D — к плану (карточка закрывается); 3D и «Снаружи» — что снимать, карточка остаётся.
    private func pickModeSegment(_ id: String) {
        switch id {
        case "2d":
            closeRenderCard()
            setMode(.plan)
        case "outside": setMode(.outside)
        default: setMode(.inside)
        }
    }

    /// Где может стоять меню предмета: не под верхними кнопками, рельсом, панелью слева и листом.
    private var objectMenuLimits: EdgeInsets {
        EdgeInsets(top: topReserve, leading: leftPanelOpen ? leftPanelWidth + 16 : 8,
                   bottom: bottomBlock + 8, trailing: StudioChromeMetrics.railReserve)
    }

    // MARK: Слева сверху: «×», «Скажите, что сделать», подсказки

    private var topLeft: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    CircleGlassButton("xmark", label: "Закрыть студию") { close() }
                        .overlay(alignment: .bottomTrailing) { if savedShown { savedMark } }
                        .accessibilityValue(savedShown ? Text("Сохранено") : Text(verbatim: ""))
                    if showsModeSegment {
                        // «2D | 3D | Снаружи» — на виду всегда, и в рендере: выбранный режим залит, строка не перестраивается.
                        StudioModeSegment(items: modeSegmentItems, selected: modeSegmentSelected) { pickModeSegment($0) }
                            .frame(maxWidth: segmentMaxWidth)
                    }
                    // Место шара Ники: сам он — в своём окне, один на всё приложение.
                    NikaOrbSlot(size: StudioChromeMetrics.button)
                    if !showsModeSegment || wideLayout { Spacer(minLength: 0) }
                }
                // Ника стала плашкой — встаёт сюда, остальное опускается под неё.
                NikaRoom()
            }
            VStack(alignment: .leading, spacing: 8) {
                if let job = renderJobShown, render == nil {
                    StudioRenderProgress(job: job) { stopRender() }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if render == nil { statusChips }
                if showsCameraHint, !renderCardOpen, render == nil { StudioCameraHint() }
                if let undoNote, !toastAtBottom {
                    StudioUndoToast(text: undoNote, undo: { undoFromNote() }, hide: { hideUndoNote() })
                        .frame(maxWidth: .infinity)
                } else if let toast = studio.toast, !toastAtBottom {
                    StudioToastView(text: toast) { withAnimation { studio.toast = nil } }
                        .frame(maxWidth: .infinity)
                }
                if render == nil, !renderCardOpen {
                    if studio.rooms.isEmpty, !studio.twinIsSample || isDemo { houseOnlyBanner }
                    if studio.mode == .outside, studio.twinIsSample, !isDemo { sampleBanner }
                    if studio.brush { brushCapsule }
                    if studio.mode == .inside, studio.tool == .measure, !studio.rooms.isEmpty { measureCapsule }
                    if studio.layers.networks, studio.mode != .outside, !studio.rooms.isEmpty {
                        StudioNetworksCard(studio: studio, open: { afterPanel { engineeringOpen = true } })
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
            .padding(.leading, leftPanelOpen ? leftPanelWidth + 4 : 0)
            // Рендер на телефоне: справа под верхней строкой — ползунок высоты камеры.
            .padding(.trailing, renderModeTopRow ? Self.renderSliderReserve - 12 : 0)
        }
        .padding(.leading, 12)
        .padding(.trailing, renderModeTopRow ? 12 : StudioChromeMetrics.railReserve)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// «Сохранено» — галочкой на «×»: пару секунд после правки.
    private var savedMark: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Theme.success)
            .background(Circle().fill(Theme.panel).padding(1))
            .offset(x: 3, y: 3)
            .transition(.scale.combined(with: .opacity))
            .accessibilityHidden(true)
    }

    /// Ширина «2D | 3D | Снаружи»: на телефоне — всё место в строке, на iPad — не шире 280 pt.
    private var segmentMaxWidth: CGFloat { wideLayout ? 280 : .infinity }

    /// Тост над полоской «домой», поверх листа на весь экран.
    @ViewBuilder private var bottomToast: some View {
        if let undoNote {
            StudioUndoToast(text: undoNote, undo: { undoFromNote() }, hide: { hideUndoNote() })
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .transition(.opacity)
        } else if let toast = studio.toast {
            StudioToastView(text: toast) { withAnimation { studio.toast = nil } }
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .transition(.opacity)
        }
    }

    /// Состояние под верхними кнопками: идёт работа («ИИ‑дизайнер работает», «Готовим чертежи…»), готово («Рендер готов
    /// · Смотреть», «Дизайн готов · Сделать рендер»), «Стены закреплены · Открепить» (на плане), «Мебель скрыта · Показать»,
    /// пример без сохранения. Касание снимает состояние или делает следующий шаг.
    @ViewBuilder private var statusChips: some View {
        let lock = prefs.lockWalls && studio.mode == .plan && !studio.rooms.isEmpty
        let hidden = studio.furnitureHiddenByPrefs && studio.mode != .outside && !studio.rooms.isEmpty
        let ready = renderPending != nil
        let designed = designDone && !designBusy
        // Готовых плашек и плашки примера вместе — не больше двух.
        let demo = isDemo && studio.hasUndoableEdits && studio.mode != .outside && !renderCardOpen && !(ready && designed)
        let working = designBusy || exporting != nil
        // Лист на весь экран встаёт сразу под «×» — плашки его не закрывают.
        if lock || hidden || demo || ready || designed || working, !toastAtBottom {
            VStack(alignment: .leading, spacing: 6) {
                if designBusy {
                    StudioStatusChip(icon: "wand.and.stars", text: "ИИ‑дизайнер работает · около минуты", busy: true) {}
                }
                if let exporting {
                    StudioStatusChip(icon: "arrow.down.doc", text: exporting, busy: true) {}
                }
                if ready {
                    StudioStatusChip(icon: "sparkles", text: "Рендер готов", action: "Смотреть") { showPendingRender() }
                }
                if designed {
                    StudioStatusChip(icon: "wand.and.stars", text: "Дизайн готов", action: "Сделать рендер") {
                        designDone = false
                        openRenderCard()
                    }
                }
                if lock {
                    StudioStatusChip(icon: "lock.fill", text: "Стены закреплены", action: "Открепить") {
                        prefs.lockWalls = false
                        studio.toast = "Стены можно двигать".tr
                    }
                }
                if hidden {
                    StudioStatusChip(icon: "eye.slash", text: "Мебель скрыта", action: "Показать") {
                        unhideByChip = true
                        StudioPrefs.shared.setHideFurniture(false, studio: studio)
                    }
                }
                if demo {
                    StudioStatusChip(icon: "info.circle", text: "Пример не сохраняется", action: "Свой проект") { startOwnProject() }
                }
            }
            .transition(.opacity)
        }
    }

    /// Подсказка про щипок — в 3D комнат; снимкам экрана и маршрутам демо не мешает (и не тратит два показа).
    private var showsCameraHint: Bool {
        #if DEBUG
        if ScreenshotRoute.current != nil { return false }
        #endif
        return configure == nil && studio.mode == .inside && !studio.rooms.isEmpty
            && !firstVisit && !coachPending && studio.coachStep == nil
    }

    /// Настройки и правки схемы объекта (экран «Инженерные сети») и нормы — слой «Сети» строится по ним же.
    /// Пример — без сохранённых правок.
    private func loadNetworkSettings() {
        let saved = isDemo ? EngineeringSettings.Saved() : EngineeringSettings.load(store.activeProjectID)
        studio.networksSettingsChanged(saved, standard: StudioNetworks.automaticStandard(region: store.userRegion))
    }

    /// «Инженерные сети» объекта целиком: щиток, проверка по нормам, материалы, правка трасс. У примера — его комнаты.
    private var engineeringScreen: some View {
        NavigationStack {
            EngineeringScreen(demo: isDemo ? StudioNetworks.objectPlans(plans: studio.plans, rooms: studio.rooms) : nil,
                              demoKind: studio.setting.kind, startTab: .panel, startExpanded: true,
                              onClose: { engineeringOpen = false })
        }
        .environmentObject(store)
    }

    private var brushCapsule: some View {
        HStack(spacing: 8) {
            Image(systemName: "paintbrush.pointed.fill").foregroundStyle(Theme.accent)
            Text(brushText).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink).lineLimit(2)
            Button { Haptics.tap(); studio.brush = false } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                    .frame(width: 26, height: 26).quietPlate(in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
        .glassSurface(in: MaketPlate())
    }

    /// Рулетка в 3D: что меряем, итог или подсказка; «×» — снова «Выбор». Видна при любом входе («Ещё», голос, чип в
    /// «Свет и ракурс»): пока рулетка включена, касания уходят ей, и без плашки выйти было нечем.
    private var measureCapsule: some View {
        HStack(spacing: 8) {
            Image(systemName: "ruler").foregroundStyle(Theme.accent)
            Text(measureCapsuleText).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.ink).lineLimit(2)
            Button { Haptics.tap(); studio.tool = .select } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                    .frame(width: 26, height: 26).quietPlate(in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
        .glassSurface(in: MaketPlate())
    }

    private var measureCapsuleText: String {
        if let value = studio.measureText { return "Рулетка".tr + ": " + value }
        switch studio.measureKind {
        case .length: return (studio.measure.isEmpty ? "Рулетка: коснитесь первой точки" : "Коснитесь второй точки").tr
        case .area: return "Коснитесь пола комнаты — покажем её площадь".tr
        case .height: return "Коснитесь пола — покажем высоту потолка в этом месте".tr
        }
    }

    private var brushText: String {
        let surface = studio.surfaceName(studio.finishSurface).tr
        let where_ = (studio.mode == .plan ? "коснитесь комнаты" : "коснитесь пола или стены").tr
        if let name = studio.lastFinishName(studio.finishSurface) { return "Кисть".tr + ": " + name.tr + " — " + where_ }
        return "Кисть".tr + ": " + surface + " — " + "сначала выберите материал в «Отделке»".tr
    }

    // MARK: Справа: рельс и высота камеры («Свет и ракурс» — капсулой слева внизу и в «Ещё»)

    /// Место справа под рельс: от верха до карточки или листа с отступом.
    private func railRoom(_ height: CGFloat) -> CGFloat { height - 4 - bottomBlock - 10 }

    /// Рельс виден: лист вкладок не поднят или над ним помещаются хотя бы три ячейки (весь рельс не помещается —
    /// прокручивается).
    private func railShown(_ geo: GeometryProxy) -> Bool {
        if renderCardOpen { return wideLayout }
        return !sheetExpanded || railRoom(geo.size.height) >= StudioChromeMetrics.railHeight(3)
    }

    /// Колонка справа: рельс и под ним высота камеры. Рельс виден всегда, кроме поднятого листа, если над ним нет места
    /// и на три ячейки. Под поднятым листом и сметой (системный лист) ползунок прячется: лист закрыл бы его наполовину.
    private func rightColumn(_ geo: GeometryProxy) -> some View {
        let room = railRoom(geo.size.height)
        let full = StudioChromeMetrics.railHeight(railCount)
        let railHeight = min(full, room)
        let showsRail = railShown(geo)
        let button = StudioChromeMetrics.button
        let free = room - (showsUndo ? button + 10 : 0) - railHeight - 8
        let underRail = showsRail && !sheetExpanded && !estimateSheetUp && !renderCardOpen
        // Высота камеры — где камера может опуститься к глазам («Весь дом» снаружи — нет). В рендере на iPad — под рельсом.
        let wantsSlider = (underRail || (renderCardOpen && showsRail)) && studio.mode == .inside && !studio.rooms.isEmpty
            && !(studio.wholeHouse && studio.housePreset == .outside)
        let sliderLength = min(380, free)
        let showsSlider = wantsSlider && sliderLength >= 120
        let scroll: CGFloat? = room < full ? max(room, StudioChromeMetrics.railHeight(3)) : nil
        return VStack(spacing: 0) {
            // Рендер на телефоне: рельса нет — ползунок высоты сразу под верхней строкой, до карточки.
            if let length = renderSliderLength {
                StudioHeightSlider(rig: studio.cameraRig, length: length)
                    .padding(.top, topReserve + 4)
                    .transition(.opacity)
            }
            if showsRail {
                rail(scrollHeight: scroll)
                    .transition(.opacity)
            }
            if showsSlider {
                StudioHeightSlider(rig: studio.cameraRig, length: sliderLength)
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .padding(.top, 4)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    /// Ячеек на рельсе: у комнат — семь, у дома без комнат — четыре («Рендер», «Целиком», «Выгрузка», «Ещё»).
    private var railCount: Int { studio.rooms.isEmpty ? 4 : 7 }

    /// Рельс сверху вниз: «Дизайн», «Рендер», «Прогулка», «Этаж N» / «Вид», «Смета», «Выгрузка», «Ещё» — у каждой
    /// ячейки подпись. Режимы «2D | 3D | Снаружи» — в верхней строке. Без комнат ячеек, которым нужны комнаты, нет.
    private func rail(scrollHeight: CGFloat?) -> some View {
        StudioRail(scrollHeight: scrollHeight) {
            if !studio.rooms.isEmpty { designCell }
            StudioRailButton(symbol: "camera", caption: "Рендер", enabled: !studio.rooms.isEmpty || studio.twin != nil) { openRenderCard() }
            if !studio.rooms.isEmpty {
                Menu { walkMenuItems } label: { StudioRailIcon(symbol: "figure.walk", caption: "Прогулка") }
                    .accessibilityLabel(Text("Прогулка"))
            }
            if studio.rooms.isEmpty {
                // У дома без комнат в «Виде» был бы один пункт — он сам и стоит кнопкой.
                StudioRailButton(symbol: "arrow.up.left.and.arrow.down.right", caption: "Целиком", label: "Показать целиком") { fitView() }
            } else {
                Menu { floorsMenuItems } label: { StudioRailIcon(symbol: "building.2", caption: floorsCaption) }
                    .accessibilityLabel(Text(floorsCaption))
            }
            if !studio.rooms.isEmpty {
                // «+54 900 ₽» — в самой ячейке «Смета»: плашка не отстаёт при прокрутке рельса.
                StudioRailEstimate(total: studio.estimate.total, delta: deltaChip) { togglePanel(.estimate) }
            }
            Menu { shareMenuItems } label: { StudioRailIcon(symbol: "arrow.down.doc", caption: "Выгрузка") }
                .accessibilityLabel(Text("Выгрузка"))
            Menu { moreMenuItems } label: { StudioRailIcon(symbol: "ellipsis", caption: "Ещё") }
                .accessibilityLabel(Text("Ещё"))
        }
        .studioCoachTarget(2)
    }

    /// Подпись ячейки «Этажи»: «Этаж 2» (открытый этаж), «Весь дом» / «Вся квартира», снаружи — «Этажи»; один уровень —
    /// «Вид» (в меню — что показывать на плане и в 3D).
    private var floorsCaption: String {
        if studio.mode == .inside, studio.wholeHouse { return wholeTitle }
        if studio.levels.count > 1 {
            if studio.mode == .outside { return "Этажи".tr }
            let index = studio.levels.firstIndex(of: studio.level) ?? 0
            return String(format: "Этаж %lld".tr, index + 1)
        }
        return "Вид".tr
    }

    /// «Дизайн»: ИИ‑дизайнер комнаты в фокусе; пока он работает — крутилка и «Готовит…».
    private var designCell: some View {
        StudioRailButton(symbol: "wand.and.stars", caption: designBusy ? "Готовит…" : "Дизайн",
                         label: designBusy ? "ИИ‑дизайнер работает…" : "ИИ‑дизайн комнаты",
                         tint: Theme.accent, enabled: !designBusy, busy: designBusy) { openDesign() }
    }

    /// Есть что показать в «Свет и ракурс»: 3D комнат или дом снаружи.
    private var hasExtras: Bool {
        studio.mode == .outside ? studio.twin != nil : (studio.mode == .inside && !studio.rooms.isEmpty)
    }

    /// Капсула «Свет и ракурс» слева внизу: в 3D и снаружи, пока не подняты лист, рендер и лист предмета.
    private var showsExtrasCapsule: Bool {
        hasExtras && !sheetExpanded && !renderCardOpen && render == nil && !showsObjectSheet
    }

    /// «Свет и ракурс»: время суток, готовые виды, «Весь дом», кнопки камеры. Открыта панель — капсула залита,
    /// повторное касание закрывает.
    private var extrasCapsule: some View {
        Button {
            Haptics.tap()
            if extrasOpen { withAnimation(.snappy) { extrasOpen = false } } else { openExtras() }
        } label: {
            Label("Свет и ракурс", systemImage: "sun.max")
                .maketFont(13.5, .bold, relativeTo: .footnote)
                .foregroundStyle(extrasOpen ? Theme.onAccent : Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background { if extrasOpen { MaketPlate().fill(Theme.fill) } }
                .glassSurface(in: MaketPlate())
                .contentShape(MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .tapArea(4)
        .accessibilityAddTraits(extrasOpen ? .isSelected : [])
    }

    /// «Свет и ракурс» (капсула или «Ещё»): лист вкладок уходит вниз, иначе панель не видна и всплыла бы позже сама.
    private func openExtras() {
        if sheetDetent != .collapsed { collapseSheet() }
        withAnimation(.snappy) { extrasOpen = true }
    }

    /// Панель «Свет и ракурс» слева от рельса: в 3D — ракурсы (или «Весь дом»), свет, мини‑план, кнопки камеры;
    /// снаружи — солнце и кнопки камеры.
    @ViewBuilder private var extrasPanel: some View {
        if extrasOpen, !sheetExpanded, studio.mode != .plan, !renderCardOpen {
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 8) {
                    // Заголовок панели — то же название, что у капсулы и пункта в «Ещё».
                    Text("Свет и ракурс").maketFont(13, .bold, relativeTo: .footnote).foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 12).frame(height: 32)
                        .glassSurface(in: MaketPlate())
                        .accessibilityAddTraits(.isHeader)
                    Button { Haptics.tap(); withAnimation(.snappy) { extrasOpen = false } } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                            .frame(width: 32, height: 32)
                            .glassSurface(in: MaketPlate(), interactive: true)
                            .tapArea(6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Закрыть"))
                }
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
            .padding(.top, topReserve)
            .padding(.trailing, StudioChromeMetrics.railReserve)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
        }
    }

    // MARK: Снизу: подпись камеры, «Отменить / Вернуть», лист предмета, карточка вкладок

    /// Над карточкой: «Свет и ракурс» и «Камера 1,6 м · Гостиная» слева (3D), «Отменить / Вернуть» справа (не влезает
    /// под рельс — левее рельса).
    private func bottomControls(_ geo: GeometryProxy) -> some View {
        let undoTop = geo.size.height - bottomBlock - 10 - StudioChromeMetrics.button
        let railBottom = 4 + StudioChromeMetrics.railHeight(railCount) + 8
        let railHidden = !railShown(geo)
        let undoTrailing: CGFloat = !railHidden && undoTop < railBottom ? StudioChromeMetrics.railReserve : 10
        // «Камера … · комната» не заходит под «Отменить / Вернуть»: название комнаты обрезается.
        let chipLeading: CGFloat = leftPanelOpen ? leftPanelWidth + 16 : 12
        var chipRight: CGFloat = 12
        if showsUndo { chipRight = undoTrailing + Self.undoPillWidth + 12 }
        let chipMax = max(120, geo.size.width - chipLeading - chipRight)
        // «Свет и ракурс» — над подписью камеры (3D), снаружи — на её месте.
        let extrasBottom: CGFloat = leftBottomBlock + 16 + (studio.mode == .inside ? 32 + 8 : 0)
        return ZStack {
            if showsExtrasCapsule {
                extrasCapsule
                    .padding(.leading, chipLeading)
                    .padding(.bottom, extrasBottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .transition(.opacity)
            }
            if studio.mode == .inside, !studio.rooms.isEmpty, !sheetExpanded {
                StudioCameraChip(studio: studio, maxWidth: chipMax)
                    .padding(.leading, chipLeading)
                    .padding(.bottom, leftBottomBlock + 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .transition(.opacity)
            }
            // Место шара Ники — внизу справа, над «Отменить / Вернуть», пока лист не поднят и нет кадра рендера.
            if !sheetExpanded, render == nil, !renderCardOpen, !renderModeTopRow {
                NikaCapsule()
                    .padding(.trailing, 12)
                    .padding(.bottom, bottomBlock + 10 + (showsUndo ? StudioChromeMetrics.button + 12 : 0))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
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

    /// Ширина «Отменить / Вернуть»: две кнопки, черта и поля.
    private static let undoPillWidth = StudioChromeMetrics.button * 2 + 1 + 4

    /// Низ: лист выбранного предмета или карточка вкладок (на телефоне поднимается листом на половину и весь экран).
    @ViewBuilder private var bottomArea: some View {
        if renderCardOpen {
            // «Снимок этого вида»: на телефоне — карточка внизу под живым 3D, на iPad — плавает справа внизу.
            VStack(spacing: 0) {
                Spacer(minLength: topReserve)
                renderCard
                    .frame(width: wideLayout ? 420 : nil)
                    .padding(.trailing, wideLayout ? 8 : 0)
                    .padding(.bottom, wideLayout ? 8 : 0)
            }
            .frame(maxWidth: .infinity, alignment: wideLayout ? .trailing : .center)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if showsObjectSheet {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                // «×» листа закрывает только лист: предмет остаётся выбранным, меню над ним — на месте.
                StudioObjectSheet(studio: studio, maxHeight: objectSheetMaxHeight)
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
                Spacer(minLength: topReserve)
                StudioBottomSheet(tabs: tabItems, selected: selectedTabID, detent: wideLayout ? .collapsed : sheetDetent,
                                  halfHeight: halfHeight, fullHeight: fullHeight, safeBottom: safeInsets.bottom, canPull: !wideLayout,
                                  select: { selectTab($0) }, setDetent: { setDetent($0) }, onCardHeight: { cardHeight = $0 },
                                  prepare: { prepareSheet() }, cancel: { cancelPreparedSheet() }) {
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
                .padding(.leading, 8).padding(.top, topReserve).padding(.bottom, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transition(.move(edge: .leading).combined(with: .opacity))
        } else if leftPanelOpen {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    StudioTabRow(items: tabItems, selected: selectedTabID) { selectTab($0) }
                    Button { Haptics.tap(); collapseSheet() } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                            .frame(width: 32, height: 32).quietPlate(in: Circle())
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
            .padding(.leading, 8).padding(.top, topReserve).padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    // MARK: Вкладки: «Комнаты · Стены, проёмы · Мебель · Отделка · Поиск»; снаружи — «Фасад · Кровля · Окна · Забор · Участок · Солнце»

    private static let outsideTabs: [ProStudioController.OutTool] = [.facade, .roof, .windows, .fence, .yard, .sun]

    private var tabItems: [StudioTabItem] {
        if studio.mode == .outside {
            return Self.outsideTabs.map { StudioTabItem(id: $0.rawValue, title: $0.title, icon: $0.icon) }
        }
        return StudioSheetTab.allCases.map { StudioTabItem(id: $0.rawValue, title: $0.title, icon: $0.icon) }
    }

    /// Выбранная вкладка листа (свёрнутая карточка выбора не показывает; лист под пальцем — подготовленную вкладку).
    private var selectedTabID: String? {
        studio.mode == .outside ? studio.outTool.rawValue : sheetTab?.rawValue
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
            if sheetDetent == .collapsed, tab.needsPlan, studio.mode != .plan {
                // Лист ещё тянут: «Комнаты» и «Стены» перевели бы 3D в 2D, даже если палец отпустят — ждём отпускания.
                Color.clear
            } else {
                StudioSheetTabContent(studio: studio, tab: tab, collapse: { collapseSheet() },
                                      fromPhoto: { photoMenu = true },
                                      fromFile: { showFileForYard = false; showFiles = true })
            }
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
    /// «Отделка» в 3D: комната в фокусе встаёт над листом — отделку видно сразу (у глаз камера не трогается).
    private func openTab(_ tab: StudioSheetTab, detent: StudioSheetDetent = .half) {
        guard !studio.rooms.isEmpty else { return }
        closeRenderCard()
        let framesRoom = tab == .finish && !wideLayout && studio.mode == .inside && !studio.wholeHouse
            && (sheetDetent == .collapsed || sheetTab != .finish) && studio.cameraRig.heightFraction > 0.2
        withAnimation(sheetAnimation) {
            if studio.mode == .outside { studio.mode = .inside }
            if !wideLayout, studio.selection != nil { studio.selection = nil }
            sheetTab = tab
            sheetDetent = detent
            extrasOpen = false
        }
        lastTab = tab
        if roomMenu != nil { closeRoomMenu() }
        if framesRoom {
            // Сначала студия узнаёт новую высоту листа (stageInsets), потом камера летит к комнате.
            let studio = studio
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 60_000_000)
                studio.frameRoom(studio.focus)
            }
        }
    }

    private func collapseSheet() {
        withAnimation(sheetAnimation) {
            sheetDetent = .collapsed
            sheetTab = nil
        }
    }

    /// Свёрнутую карточку тянут пальцем: под пальцем — последняя вкладка (или «Мебель»), высота ещё не выбрана.
    private func prepareSheet() {
        guard studio.mode != .outside, !studio.rooms.isEmpty, sheetTab == nil else { return }
        sheetTab = lastTab ?? .furniture
    }

    /// Потянули и отпустили, не дотянув: вкладку убираем, лист остаётся свёрнутым.
    private func cancelPreparedSheet() {
        guard sheetDetent == .collapsed else { return }
        sheetTab = nil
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
        openTab(sheetTab ?? lastTab ?? .furniture, detent: detent)
    }

    private func setOutTool(_ tool: ProStudioController.OutTool) {
        withAnimation(sheetAnimation) {
            studio.outTool = tool
            if tool != .yard { studio.twin?.movingObject = nil }
            if sheetDetent == .collapsed { sheetDetent = .half }
            extrasOpen = false
        }
    }


    // MARK: Хром следит за студией: голос и снимки экрана открывают вкладки, выбор — лист предмета

    private var chromeEvents: some View {
        Color.clear
            .onChange(of: studio.panel) { _, panel in panelChanged(panel) }
            .onChange(of: studio.openRequest) { _, request in
                guard let request else { return }
                studio.openRequest = nil
                performOpen(request)
            }
            .onChange(of: studio.selection) { old, new in selectionChanged(from: old, to: new) }
            .onChange(of: studio.mode) { old, mode in chromeModeChanged(from: old, to: mode) }
            .onChange(of: studio.outTool) { _, _ in
                // Снимки экрана и голос выбирают вариант дома — лист с ним поднимается.
                if studio.mode == .outside, sheetDetent == .collapsed { withAnimation(sheetAnimation) { sheetDetent = .half } }
            }
            // Края, занятые хромом, — студии: 3D вписывает модель в свободную область.
            .onChange(of: stageInsetsNow, initial: true) { _, insets in
                studio.stageInsets = UIEdgeInsets(top: insets.top, left: insets.leading, bottom: insets.bottom, right: insets.trailing)
            }
            // Касание 3D мимо предметов снимает выбор (и когда выбора не было): над поднятым листом — лист вниз.
            .onReceive(studio.$selection.dropFirst()) { value in
                guard value == nil, studio.mode == .inside else { return }
                stageTapped()
            }
            // Удалили или заменили предмет — «Удалено: … · Отменить».
            .onChange(of: studio.revision) { _, _ in noteItemsChange() }
            .onChange(of: prefs.hideFurniture) { old, hidden in
                // Мебель показали не плашкой (добавили предмет, «Этажи» → «Мебель») — скажем, куда она делась и вернулась.
                if old, !hidden, !unhideByChip, !settingsOpen { studio.toast = "Мебель снова видна".tr }
                unhideByChip = false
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
            closeRenderCard()
        case nil:
            break
        }
    }

    private func selectionChanged(from old: ProStudioController.Selection?, to new: ProStudioController.Selection?) {
        // Лист предмета — у того предмета, для которого его открыли: выбор снят или другой предмет — лист закрыт.
        if new == nil || (new != old && new != objectSheetFor) {
            if objectBus.sheetOpen { objectBus.sheetOpen = false }
            objectSheetFor = nil
        }
        if roomMenu != nil { closeRoomMenu() }
        guard new != nil else { return }
        // Карточка «Снимок этого вида»: касание предмета ничего не открывает (метка выбора в кадр не идёт).
        if renderCardOpen {
            studio.selection = nil
            return
        }
        // Новый выбор — лист предмета развёрнут, когда его откроют; лист вкладок уходит вниз: предмет и меню над ним видны.
        if old == nil { objectBus.collapsed = false }
        if !wideLayout, sheetDetent != .collapsed { collapseSheet() }
    }

    private func chromeModeChanged(from old: ProStudioController.Mode, to mode: ProStudioController.Mode) {
        // Снаружи свои вкладки: лист сворачивается; вкладка студии (её открыли из дома) остаётся.
        if mode == .outside {
            if sheetDetent != .collapsed || sheetTab != nil { collapseSheet() }
        } else if old == .outside, sheetTab == nil, sheetDetent != .collapsed {
            collapseSheet()
        }
        if mode == .plan {
            extrasOpen = false
            // Снимают 3D: в план карточка «Снимок этого вида» не нужна.
            closeRenderCard()
        }
    }

    // MARK: Режимы и меню рельса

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

    /// «Этаж N» / «Вид»: где вы (этаж N из M), дом снаружи, какой этаж открыть (у дома — и «Весь дом»), что показывать,
    /// «Вид и привязки…» и «Показать целиком».
    @ViewBuilder private var floorsMenuItems: some View {
        Section(floorsHeader) {
            if studio.twin != nil {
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
        if studio.levels.count > 1 {
            Picker(selection: levelBinding) {
                Label(wholeTitle, systemImage: studio.setting.kind.symbolFill).tag(Self.wholeHouseTag)
                ForEach(Array(studio.levels.enumerated()), id: \.element) { index, level in
                    Text(String(format: "Этаж %lld".tr, index + 1)).tag(level)
                }
            } label: {
                Text("Какой этаж открыть")
            }
            .pickerStyle(.inline)
        } else if studio.hasHouse, !studio.rooms.isEmpty, studio.mode != .outside {
            // Дом в один этаж: «Весь дом» (фасады, кровля, разрез) или обычный 3D комнат с видами «Сверху / Угол / От двери».
            Picker(selection: levelBinding) {
                Label(wholeTitle, systemImage: studio.setting.kind.symbolFill).tag(Self.wholeHouseTag)
                Label("Только комнаты", systemImage: "cube").tag(studio.level)
            } label: {
                Text("Что открыть")
            }
            .pickerStyle(.inline)
        }
        if !studio.rooms.isEmpty {
            Section("Что показывать") {
                Toggle(isOn: dimensionsLayer) { Label("Размеры", systemImage: "ruler") }
                Toggle(isOn: $studio.layers.labels) { Label("Подписи", systemImage: "textformat") }
                // «Мебель» — то же, что «Скрыть мебель» в «Вид и привязки» (2D, 3D и лист заодно).
                Toggle(isOn: furnitureLayer) { Label("Мебель", systemImage: "sofa") }
                Toggle(isOn: $studio.layers.ceiling) { Label(LocalizedStringKey(studio.setting.kind.hasExterior ? "Потолок и крыша" : "Потолок"), systemImage: "light.panel") }
                Toggle(isOn: $studio.layers.grid) { Label("Сетка", systemImage: "grid") }
                // Проводка и трубы из «Инженерных сетей» — прямо на плане и в 3D.
                Toggle(isOn: $studio.layers.networks) { Label("Сети", systemImage: "bolt.horizontal") }
                // Комнаты, снятые с 3D‑моделью: поверх макета — цветной скан, как комната выглядела при съёмке.
                if studio.rooms.contains(where: { room in room.plan.scan3D.map { RoomScan3DStore.ready($0.folder) } ?? false }) {
                    Toggle(isOn: $studio.layers.scan) { Label("Скан комнаты поверх макета", systemImage: "cube.transparent") }
                    // Мебель, техника и прочее со скана — убрать или вернуть здесь же, у всех снятых комнат этажа.
                    if studio.layers.scan {
                        ForEach(studio.scanLayers, id: \.layer) { state in
                            Toggle(isOn: scanLayer(state.layer)) {
                                Label(LocalizedStringKey(state.layer.studioTitle), systemImage: state.layer.icon)
                            }
                        }
                    }
                }
            }
            Section {
                // Привязки, замок стен, единицы — в одном листе.
                Button { afterPanel { settingsOpen = true } } label: { Label("Вид и привязки…", systemImage: "slider.horizontal.3") }
                Button { fitView() } label: { Label("Показать целиком", systemImage: "arrow.up.left.and.arrow.down.right") }
            }
        } else {
            Button { fitView() } label: { Label("Показать целиком", systemImage: "arrow.up.left.and.arrow.down.right") }
        }
    }

    /// Выбор этажа: «Весь дом» — метка `wholeHouseTag`, этаж — его номер.
    private var levelBinding: Binding<Int> {
        Binding(get: { studio.wholeHouse ? Self.wholeHouseTag : studio.level }, set: { pickLevel($0) })
    }

    /// Где вы: «Этаж 1 из 2» у дома, «Уровень 1» у квартиры и помещения, «Весь дом» в 3D всего дома.
    private var floorsHeader: String {
        if studio.mode == .outside { return headerTitle }
        if studio.wholeHouse, studio.mode == .inside { return wholeTitle }
        let index = (studio.levels.firstIndex(of: studio.level) ?? 0) + 1
        if studio.setting.kind.hasExterior { return String(format: "Этаж %lld из %lld".tr, index, max(1, studio.levels.count)) }
        return String(format: "Уровень %lld".tr, index)
    }

    /// Слой предметов «Скана как есть» в «Этажах» — то же, что переключатель в просмотре модели комнаты.
    private func scanLayer(_ layer: RoomModelItem.Layer) -> Binding<Bool> {
        let studio = studio
        return Binding(get: { studio.scanLayers.first { $0.layer == layer }?.on ?? false },
                       set: { on in studio.setScanLayer(layer, on: on) })
    }

    /// «Размеры» в «Этажах» — те же подписи, что «Размеры внутри / снаружи» в «Вид и привязки»: выключить — убрать обе,
    /// включить — вернуть размеры внутри комнат.
    private var dimensionsLayer: Binding<Bool> {
        let studio = studio
        return Binding(get: { studio.layers.dimensions && (StudioPrefs.shared.dimsInside || StudioPrefs.shared.dimsOutside) },
                       set: { on in
                           let prefs = StudioPrefs.shared
                           if on {
                               if !studio.layers.dimensions { studio.layers.dimensions = true }
                               if !prefs.dimsInside, !prefs.dimsOutside { prefs.dimsInside = true }
                           } else {
                               prefs.dimsInside = false
                               prefs.dimsOutside = false
                           }
                       })
    }

    /// Слой «Мебель» через «Скрыть мебель» («Вид и привязки»): план, 3D и лист настроек показывают одно и то же.
    private var furnitureLayer: Binding<Bool> {
        let studio = studio
        return Binding(get: { studio.layers.furniture && !StudioPrefs.shared.hideFurniture },
                       set: { StudioPrefs.shared.setHideFurniture(!$0, studio: studio) })
    }

    // MARK: Меню рельса: пункты с пояснением

    /// Пункт меню рельса: название, под ним строка «что даёт / когда выбирать» и значок. Строки — русские ключи
    /// (или уже готовые строки с номером этажа).
    private func railItem(_ title: String, _ detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.tr)
            Text(detail.tr)
            Image(systemName: icon)
        }
    }

    /// «этаж 2 · » перед пояснением чертежей и картинки плана у дома в несколько этажей: файл — только открытого этажа.
    private var floorNote: String {
        guard studio.levels.count > 1, let index = studio.levels.firstIndex(of: studio.level) else { return "" }
        return String(format: "этаж %lld".tr, index + 1) + " · "
    }

    /// «Открыть чертежи»: только у своего проекта с комнатами (у примера сети объекта к нему не относятся).
    private var canOpenDrawings: Bool { persist && !isDemo && !studio.rooms.isEmpty }

    /// «Прогулка»: три вида — пройтись самому (бесплатно), у квартиры — вид из окна, видеоролик от ИИ (цена до запуска).
    @ViewBuilder private var walkMenuItems: some View {
        railItem("Прогулка в 3D", "Бесплатно · идёте сами по комнатам, как в игре", icon: "figure.walk") { openWalk() }
        if studio.setting.kind.inBuilding {
            railItem("Вид из окна", "Бесплатно · встать у окна и посмотреть наружу", icon: "window.casement") { openWindowView() }
        }
        railItem("Видеоролик прогулки", "ИИ снимет видео по комнатам · 2–5 мин · цена до запуска", icon: "film") { openCine() }
    }

    /// «Выгрузка»: чертежи первыми, потом 3D‑модель, картинка, смета и видео — у каждого пункта пояснение. Всё
    /// собирается на устройстве; пока файл готовится, второй не начинается.
    @ViewBuilder private var shareMenuItems: some View {
        let busy = exporting != nil
        if !studio.rooms.isEmpty {
            Section("Чертежи") {
                railItem("Чертежи PDF", floorNote + "листы с размерами — распечатать или отдать мастеру".tr, icon: "doc.text") { exportDrawings() }
                    .disabled(busy)
                if canOpenDrawings {
                    railItem("Открыть чертежи", "разделы, оформление листов, печать, все этажи", icon: "doc.on.doc") { openDrawingSet() }
                }
                railItem("Чертёж для AutoCAD (DXF)", floorNote + "файл для проектировщика; не просили — берите PDF".tr, icon: "pencil.and.ruler") { exportDXF() }
                    .disabled(busy)
            }
        }
        Section("3D‑модель") {
            railItem("3D‑модель для iPhone (USDZ)", "откроется на iPhone, iPad и Mac", icon: "cube") { exportUSDZ() }
                .disabled(busy)
            railItem("3D‑модель для программ (GLB)", "Blender, сайты, Android", icon: "cube.transparent") { exportGLB() }
                .disabled(busy)
        }
        Section("Картинка") {
            if !studio.rooms.isEmpty {
                railItem("Картинка плана", floorNote + "план сверху с размерами".tr, icon: "photo") { exportPlanImage() }
            }
            railItem("Картинка 3D", "то, что сейчас на экране, без ИИ", icon: "photo") { exportImage() }
        }
        if !studio.rooms.isEmpty {
            Section("Смета и видео") {
                railItem("Смета PDF", estimateNote, icon: "rublesign.circle") { exportEstimate() }
                    .disabled(busy || studio.estimate.lines.isEmpty)
                railItem("Видеоролик прогулки", "ИИ снимет видео по комнатам · цена до запуска", icon: "film") { openCine() }
            }
        }
    }

    /// Пояснение «Сметы PDF»; пустая смета — причина, почему пункт выключен.
    private var estimateNote: String {
        studio.estimate.lines.isEmpty ? "сначала добавьте мебель или отделку" : "работы, материалы, мебель по комнатам"
    }

    /// «Ещё»: проект (название · помещения · площадь) с «Вид и привязки…» первым; посмотреть и измерить; своя мебель
    /// и покупки; помощь. Прогулка — своя ячейка рельса, «Показать целиком» — в «Этаж N» / «Вид».
    @ViewBuilder private var moreMenuItems: some View {
        Section(headerTitle.tr + " · " + headerSubtitle) {
            Button { afterPanel { settingsOpen = true } } label: { Label("Вид и привязки…", systemImage: "slider.horizontal.3") }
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
        if hasExtras || (!studio.rooms.isEmpty && studio.mode != .outside) {
            Section("Посмотреть и измерить") {
                if hasExtras {
                    railItem("Свет и ракурс", "время суток, готовые виды и кнопки камеры", icon: "sun.max") { openExtras() }
                }
                if !studio.rooms.isEmpty, studio.mode != .outside {
                    railItem("Рулетка", "расстояние, площадь или высота", icon: "ruler") { startMeasure() }
                }
            }
        }
        if !studio.rooms.isEmpty {
            Section("Своя мебель и покупки") {
                railItem("Мебель по фото", photoMenuNote, icon: "camera.viewfinder") { photoMenu = true }
                railItem("3D‑модель из файла", "USDZ, GLB, OBJ, STL из «Файлов» · бесплатно", icon: "doc.badge.plus") {
                    showFileForYard = false
                    showFiles = true
                }
                if studio.selectedItem != nil {
                    railItem("Подобрать товар", "настоящий товар вместо выбранного предмета", icon: "cart.badge.plus") { openShop() }
                }
                railItem("Мебель к покупке", "вся мебель проекта с товарами", icon: "cart") { furnitureList = true }
            }
        }
        Section("Помощь") {
            Button { collapseSheet(); studio.panel = nil; studio.coachStep = 0 } label: { Label("Как пользоваться", systemImage: "questionmark.circle") }
        }
    }

    /// Пояснение «Мебели по фото» с ценой одного фото (оплата выключена — без цены).
    private var photoMenuNote: String {
        let about = "ИИ узнает предмет и поставит в комнату".tr
        guard let credits = MaketPrice.credits(.ownMaterial) else { return about }
        return about + " · " + CreditsText.count(credits)
    }

    /// «Рулетка»: на плане — инструмент плана, в 3D — рулетка по 3D (касания по полу и стенам).
    private func startMeasure() {
        guard !studio.rooms.isEmpty else { return }
        if sheetDetent != .collapsed { collapseSheet() }
        extrasOpen = false
        if studio.mode == .plan {
            studio.planTool = .measure
        } else {
            if studio.mode == .outside { withAnimation(modeAnimation) { studio.mode = .inside } }
            // Дом снаружи: касание этажа открывает разрез, рулетке там нечего мерить — сначала внутрь.
            if studio.wholeHouse, studio.housePreset == .outside { studio.setHousePreset(.inside) }
            studio.tool = .measure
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
            studio.applyCamera(studio.cameraPreset ?? .corner, cycle: false)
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
        // Площадь пола — та же, что в подписях комнат на плане (за вычетом колонн и выступов).
        let area = studio.rooms.reduce(0) { $0 + $1.plan.netFloorArea }
        let rooms = Self.rooms(studio.rooms.count) + " · " + String(format: "%@ м²".tr, ProStudioController.metres(area, digits: 0))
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

    // MARK: Рендер: карточка «Снимок этого вида»

    /// Рельс «Рендер»: из 2D — в 3D (снимается 3D); внизу карточка с пропорцией, черновиком, HD, 360° и кино, над 3D —
    /// рамка кадра. Рельс, «Отменить», вкладки и меню предмета на это время уходят: видно ровно то, что попадёт в кадр.
    private func openRenderCard() {
        guard !studio.rooms.isEmpty || studio.twin != nil else { studio.toast = "Нечего рендерить".tr; return }
        extrasOpen = false
        if roomMenu != nil { closeRoomMenu() }
        if studio.brush { studio.brush = false }
        if studio.mode == .plan { withAnimation(modeAnimation) { studio.mode = .inside } }
        if sheetDetent != .collapsed { collapseSheet() }
        if studio.panel != nil { studio.panel = nil }
        if objectBus.sheetOpen { objectBus.sheetOpen = false }
        if studio.selection != nil { studio.selection = nil }
        withAnimation(sheetAnimation) { renderCardOpen = true }
    }

    private func closeRenderCard() {
        guard renderCardOpen else { return }
        withAnimation(sheetAnimation) { renderCardOpen = false }
    }

    /// Карточка «Снимок этого вида»: цены на кнопках — из `StudioRenderPricing` (пока баланс не пришёл — «…», не «бесплатно»).
    private var renderCard: some View {
        StudioRenderCard(aspect: $renderAspect, hd: StudioRenderPricing.hd(), live360: StudioRenderPricing.live360(), cine: nil,
                         balance: StudioRenderPricing.balance, busy: renderBusy,
                         showsWalks: !studio.rooms.isEmpty && studio.mode != .outside,
                         draft: { makeDraft() },
                         makeHD: { startHD() },
                         live360Here: { openWalk() },
                         cineWalk: { openCine() },
                         topUp: { billingOpen = true },
                         close: { closeRenderCard() },
                         studio: studio, floating: wideLayout,
                         onHeight: { height in if abs(renderCardHeight - height) > 0.5 { renderCardHeight = height } })
    }

    /// Готовый кадр: черновик → «Рендер HD · цена» того же вида; HD → «Поделиться», бесплатная перерисовка (пока есть);
    /// точный 3D вместо искажённого — перерисовка. Сверху остаются «×» и помощник.
    private func renderResult(_ image: UIImage) -> some View {
        var redraw: (() -> Void)?
        if renderKind != .draft, StudioRedraw.available(renderRun) { redraw = { redrawRender() } }
        var diary: (() -> Bool)?
        if persist, !isDemo { diary = { saveToDiary(image) } }
        return StudioRenderResult(image: image, kind: renderKind, hdPrice: StudioRenderPricing.hd(), busy: renderBusy,
                                  makeHD: { startHD() },
                                  redraw: redraw,
                                  share: { share = StudioShareItem(items: [image]) },
                                  close: { closeResult() },
                                  before: renderKind == .draft ? nil : renderBefore,
                                  diary: diary,
                                  refunded: renderKind == .fallback ? renderRefunded : 0,
                                  charged: renderKind == .draft ? nil : renderCharged,
                                  seconds: renderKind == .draft ? nil : renderSeconds)
    }

    private func closeResult() {
        withAnimation(.easeInOut(duration: 0.25)) { render = nil }
    }

    /// «В фото‑дневник проекта»: кадр с подписью «Рендер HD · проект».
    private func saveToDiary(_ image: UIImage) -> Bool {
        let caption = (renderKind == .draft ? "Черновик".tr : "Рендер HD".tr) + " · " + studio.title
        do {
            try store.addProjectPhoto(image, caption: caption)
            return true
        } catch {
            studio.toast = error.localizedDescription
            return false
        }
    }

    /// Показать готовый кадр: человек ждёт его в рендере (карточка или кадр на экране) — сразу; ушёл править — плашка
    /// «Рендер готов · Смотреть», экран не закрывается.
    private func presentRender(_ image: UIImage) {
        if render != nil || renderCardOpen {
            renderPending = nil
            withAnimation(.easeInOut(duration: 0.3)) { render = image }
        } else {
            withAnimation(.snappy) { renderPending = image }
        }
    }

    private func showPendingRender() {
        guard let image = renderPending else { return }
        renderPending = nil
        withAnimation(.easeInOut(duration: 0.3)) { render = image }
    }

    // MARK: «ИИ‑дизайн»: ИИ‑дизайнер для комнаты в фокусе

    /// Лист ИИ‑дизайнера (назначение, стиль, пожелания) для комнаты в фокусе; без комнат — лист «Снимок этого вида».
    private func openDesign() {
        guard !designBusy else { return }
        guard let room = focusRoom else { openRenderCard(); return }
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
        // Пока ИИ работает — плашка «ИИ‑дизайнер работает · около минуты» и «Готовит…» на рельсе.
        designBusy = true
        designDone = false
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
                // Студию закрыли, пока ИИ работал: дизайн — к нынешнему плану комнаты, а не к копии закрытой студии
                // (она затёрла бы более новые правки или попала в другой открытый объект).
                if studio.closed, persist {
                    store.addDesign(result, planID: plan.id, project: openedProject)
                    return
                }
                // За минуту могли уйти на другой этаж. Этаж сам не переключаем (под пальцем мог идти жест или быть
                // открыт лист): дизайн оплачен — он сохраняется в комнате и будет выбран на её этаже.
                // Комнату удалили — сказать, а не молчать.
                guard let index = studio.rooms.firstIndex(where: { $0.id == plan.id }) else {
                    let name = studio.plans.first(where: { $0.id == plan.id })?.name ?? plan.name
                    if let floor = studio.storeDesign(result, room: plan.id) {
                        Haptics.success()
                        studio.toast = String(format: "Дизайн для «%@» готов — откройте этаж %lld".tr, name.tr, floor)
                    } else {
                        Haptics.warning()
                        studio.toast = "Комнату удалили — дизайн не применён".tr
                    }
                    return
                }
                // За минуту комнату могли править — концепция ложится на её текущий план.
                var updated = studio.rooms[index].plan
                updated.proposals.append(result)
                withAnimation(modeAnimation) {
                    if studio.mode == .outside { studio.mode = .inside }
                    studio.applyDesign(room: index, plan: updated, proposal: result.id)
                }
                Haptics.success()
                // Что изменилось и как вернуть; следующий шаг — плашка «Дизайн готов · Сделать рендер».
                studio.toast = (result.designModel == nil ? "ИИ не ответил — дизайн собран на iPhone, бесплатно"
                    : "Мебель и отделка обновлены. Не понравилось — «Отменить»").tr
                showDesignDone()
            } catch {
                studio.toast = error.localizedDescription
                HelperCenter.shared.failed(error)
                Haptics.warning()
            }
        }
    }

    /// «Дизайн готов · Сделать рендер» на 8 с.
    private func showDesignDone() {
        withAnimation(.snappy) { designDone = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if designDone { withAnimation(.easeOut(duration: 0.3)) { designDone = false } }
        }
    }

    /// План комнаты с номерами стен — картинка для ИИ‑дизайнера (как в карточке плана).
    @MainActor private static func designPlanImage(_ plan: FloorPlan) -> UIImage? {
        let ratio = max(0.7, min(1.6, plan.width / max(0.5, plan.depth)))
        let width: CGFloat = 1200
        let renderer = ImageRenderer(content: FloorPlanCanvas(plan: plan, proposal: nil, wallNumbers: true).frame(width: width, height: width / ratio)
            .environment(\.colorScheme, .light))
        renderer.scale = 1
        return renderer.uiImage
    }

    /// «Черновик»: кадр этого вида без ИИ ровно в рамке пропорции — бесплатно, сразу; в «Мои файлы» тем же кадром.
    private func makeDraft() {
        guard let image = StudioRenderRun.draft(studio: studio, aspect: renderAspect) else {
            studio.toast = "Не удалось снять 3D для рендера.".tr
            return
        }
        let title = "Черновик".tr + " · " + studio.title
        Task.detached(priority: .utility) { _ = MyFiles.add(image, to: .renders, title: title) }
        store.track("studio_draft")
        Haptics.success()
        renderKind = .draft
        renderRefunded = 0
        renderCharged = nil
        renderSeconds = nil
        renderBefore = nil
        renderPending = nil
        withAnimation(.easeInOut(duration: 0.3)) { render = image }
    }

    /// «Рендер HD · цена»: цена уже на кнопке — нажатие и есть согласие, второго вопроса нет. Не хватает кредитов —
    /// «Пополнить». Кадр снимается сразу (ровно рамка над 3D), дальше студию можно править: ход — на плашке с «Остановить».
    private func startHD() {
        guard !renderBusy else { return }
        // Цена ещё не пришла (голосом «сделай рендер» — вопрос с «цена…»): платный кадр не запускаем, как кнопки карточки.
        if StudioRenderPricing.hd().isLoading {
            Task { await BillingCenter.shared.refresh() }
            studio.toast = "Баланс загружается…".tr
            return
        }
        if StudioRenderPricing.shortfall(StudioRenderPricing.hd(), balance: StudioRenderPricing.balance) != nil {
            billingOpen = true
            return
        }
        renderBusy = true
        let aspect = renderAspect
        renderTask = Task { @MainActor in
            defer { finishRenderTask() }
            guard let run = await StudioRenderRun.capture(studio: studio, aspect: aspect) else {
                studio.toast = "Не удалось снять 3D для рендера.".tr
                return
            }
            renderRunning = run
            renderJobShown = run.job
            do {
                let result = try await StudioRenderRun.render(run, store: store)
                renderRun = run
                renderBefore = run.exact
                renderKind = result.fallback ? .fallback : .hd
                renderRefunded = result.refundedCredits
                renderCharged = result.chargedCredits
                renderSeconds = result.seconds
                presentRender(result.image)
            } catch {
                StudioRenderRun.failed(error)
            }
        }
    }

    /// «Перерисовать бесплатно»: тот же кадр и рецепт, новое зерно (сервер даёт один раз на оплаченный кадр).
    private func redrawRender() {
        guard !renderBusy, let run = renderRun, StudioRedraw.available(run) else { return }
        renderBusy = true
        renderTask = Task { @MainActor in
            defer { finishRenderTask() }
            renderRunning = run
            renderJobShown = run.job
            do {
                let result = try await StudioRedraw.run(run, job: run.job, store: store)
                renderKind = result.fallback ? .fallback : .hd
                renderRefunded = result.refundedCredits
                renderCharged = result.chargedCredits
                renderSeconds = result.seconds
                presentRender(result.image)
            } catch {
                StudioRenderRun.failed(error)
            }
        }
    }

    /// «Остановить» на плашке хода: задача на сервере и ожидание здесь.
    private func stopRender() {
        renderRunning?.stop()
        renderTask?.cancel()
    }

    private func finishRenderTask() {
        renderBusy = false
        renderTask = nil
        renderRunning = nil
        withAnimation(.snappy) { renderJobShown = nil }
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
            StudioEstimatePanel(studio: studio, sendPDF: { exportEstimate() }, market: marketAction, close: closable ? close : nil,
                                furniture: studio.rooms.isEmpty ? nil : { afterPanel { furnitureList = true } })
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
    /// Разбито на короткие цепочки: одна длинная цепочка модификаторов не успевает проверяться компилятором.
    private var sheetHost: some View {
        Color.clear
            .background(panelSheetHost)
            .background(screenSheetHost)
            .background(questionHost)
            .background(photoHost)
            .background(furnitureShopHost)
    }

    /// Лист панели (смета, «О проекте»), оплата, дизайн, настройки вида.
    private var panelSheetHost: some View {
        Color.clear
            .sheet(item: panelSheet) { panel in
                panelContent(panel, closable: true)
                    .padding(.horizontal, 18).padding(.top, 20)
                    .presentationDetents([.fraction(0.62), .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.62)))
                    .presentationCornerRadius(28)
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Theme.panel)
                    .environment(\.colorScheme, .light)
                    .preferredColorScheme(.light)
            }
            .background(Color.clear.sheet(isPresented: $billingOpen) {
                NavigationStack {
                    BillingView()
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { billingOpen = false } } }
                }
            })
            .background(Color.clear.sheet(item: $designTarget) { target in designSheet(target) })
            .background(Color.clear.sheet(isPresented: $settingsOpen) { StudioSettingsSheet(studio: studio) })
    }

    /// Окна и проёмы плана — отдельным экраном.
    private var openingsSheet: Binding<OpeningsTarget?> {
        Binding(get: { editOpenings.map { OpeningsTarget(id: $0) } }, set: { editOpenings = $0?.id })
    }

    /// Экраны поверх студии: окна и проёмы, прогулка, чертежи, «Поделиться», цены рынка.
    private var screenSheetHost: some View {
        Color.clear
            .sheet(item: openingsSheet) { target in
                NavigationStack { PlanEditorView(planID: target.id) }
                    .onDisappear { studio.reloadEdited(store.floorPlans, target: target.id) }
            }
            .background(Color.clear.fullScreenCover(item: $walk) { target in walkView(target) })
            .background(Color.clear.fullScreenCover(item: $drawingRequest) { request in
                DrawingSetView(source: request.source, objectName: request.name, address: request.address, engineering: request.engineering)
            })
            .background(Color.clear.fullScreenCover(isPresented: $engineeringOpen, onDismiss: loadNetworkSettings) { engineeringScreen })
            .background(Color.clear.sheet(item: $share) { item in ActivityShareSheet(items: item.items).presentationDetents([.medium, .large]) })
            .background(Color.clear.sheet(item: $market) { target in NavigationStack { MarketEstimateView(plan: target.plan, proposal: target.proposal) } })
    }

    /// Вопросы: переименовать, выйти из примера, что выгрузить, рендер голосом.
    private var questionHost: some View {
        Color.clear
            .alert("Переименовать", isPresented: $renaming) {
                TextField("Название", text: $renameText)
                Button("Готово") { studio.renameProject(renameText) }
                Button("Отмена", role: .cancel) {}
            }
            .background(Color.clear.confirmationDialog("Выйти без сохранения?", isPresented: $leaveAsk, titleVisibility: .visible) {
                Button("Выйти", role: .destructive) { leave() }
                Button("Остаться", role: .cancel) {}
            } message: {
                Text("Это пример — правки в нём не сохраняются. В своём проекте всё сохраняется само.")
            })
            .background(Color.clear.confirmationDialog("Что выгрузить", isPresented: $shareAsk, titleVisibility: .visible) {
                if !studio.rooms.isEmpty {
                    Button("Чертежи PDF") { exportDrawings() }
                    if canOpenDrawings { Button("Открыть чертежи") { openDrawingSet() } }
                    Button("Чертёж для AutoCAD (DXF)") { exportDXF() }
                }
                Button("3D‑модель для iPhone (USDZ)") { exportUSDZ() }
                Button("3D‑модель для программ (GLB)") { exportGLB() }
                if !studio.rooms.isEmpty { Button("Картинка плана") { exportPlanImage() } }
                Button("Картинка 3D") { exportImage() }
                if !studio.estimate.lines.isEmpty { Button("Смета PDF") { exportEstimate() } }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Файл соберётся на телефоне бесплатно — потом выберите, куда сохранить или кому отправить.")
            })
            // Только голосом («сделай рендер»): цену человек на кнопке не видел — спрашиваем с ценой.
            .background(Color.clear.confirmationDialog("Фотореалистичный рендер этого вида", isPresented: $renderAsk, titleVisibility: .visible) {
                Button("Сделать рендер") { startHD() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text(renderAskMessage)
            })
    }

    /// По фото и из файла.
    private var photoHost: some View {
        Color.clear
            .confirmationDialog("Мебель по фото", isPresented: $photoMenu, titleVisibility: .visible) {
                Button("Снять") { showCamera = true }.disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                Button("Из галереи") { showLibrary = true }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text(photoAskMessage)
            }
            // Фото из «Файлов» в комнату — тоже платное распознавание: сначала тот же вопрос с ценой.
            .background(Color.clear.confirmationDialog("Поставить предмет по этому фото?", isPresented: $filePhotoAsk, titleVisibility: .visible) {
                Button(filePhotoButton) {
                    if let image = filePhoto { recognize(image) }
                    filePhoto = nil
                }
                Button("Отмена", role: .cancel) { filePhoto = nil }
            } message: {
                Text(photoAskMessage)
            })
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
                        if showFileForYard { studio.toast = "Для участка нужна 3D‑модель: USDZ, GLB, glTF, OBJ, STL или PLY.".tr } else { askFilePhoto(image) }
                    }
                } catch {
                    // Какие файлы подходят — сразу в ответе, если ошибка сама этого не говорит.
                    let text = error.localizedDescription
                    studio.toast = text.contains("USDZ") ? text : text + " " + "Подходят 3D‑модели USDZ, GLB, glTF, OBJ, STL или PLY.".tr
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

    /// Вопрос «Мебель по фото»: что сделает ИИ и сколько стоит одно фото (оплата выключена — без цены).
    private var photoAskMessage: String {
        let about = "Стул, раковина, светильник — ИИ поймёт, что это, размер и цвет, и поставит в комнату; рендер нарисует именно этот товар.".tr
        guard let credits = MaketPrice.credits(.ownMaterial) else { return about }
        return about + " " + String(format: "Стоит %@ за одно фото.".tr, CreditsText.count(credits))
    }

    /// Кнопка вопроса про фото из «Файлов»: «Поставить по фото · 1 кредит».
    private var filePhotoButton: String {
        guard let credits = MaketPrice.credits(.ownMaterial) else { return "Поставить по фото".tr }
        return String(format: "Поставить по фото · %@".tr, CreditsText.count(credits))
    }

    /// Фото выбрали в «Файлах»: вопрос с ценой — когда окно выбора файла уже закрылось.
    private func askFilePhoto(_ image: UIImage) {
        filePhoto = image
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            filePhotoAsk = true
        }
    }

    /// Снаружи правки двора в историю не попадают, а кнопки отмены там нет. ⌘Z и «отмени» снаружи молча откатили бы
    /// правку в комнатах, которых сейчас не видно, — поэтому снаружи отмена не работает и об этом говорится прямо.
    private var undoIsOutside: Bool { studio.mode == .outside }
    static let noUndoOutside = "Отмена и возврат работают в комнатах, а не снаружи"

    private func keyboardUndo(redo: Bool) {
        if undoIsOutside { studio.toast = Self.noUndoOutside.tr; return }
        if redo { studio.redo() } else { studio.undo() }
    }

    /// ⌘Z и ⇧⌘Z с клавиатуры iPad (⌫ не берём: он нужен полю поиска).
    private var keyboardShortcuts: some View {
        ZStack {
            Button("Отменить") { keyboardUndo(redo: false) }.keyboardShortcut("z", modifiers: .command)
            Button("Вернуть") { keyboardUndo(redo: true) }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Поверх всего: рендер и ожидание

    @ViewBuilder private var overlays: some View {
        // Рендер HD идёт плашкой с «Остановить» (студия не замирает); ожидание во весь экран — только для фото.
        if recognizing { busy("ИИ смотрит на фото…") { cancelRecognize() } }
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
        guard !studio.rooms.isEmpty, walk == nil else { return }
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

    // MARK: Выгрузка: чертежи, DXF, 3D, картинка, смета — всё на устройстве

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

    /// Файл на главном потоке. `busy` — плашка «Готовим …» (русский ключ): она успевает показаться до сборки, пока файл
    /// собирается — второй не начинается; nil — быстрая картинка, без плашки.
    private func shareFiles(_ busy: String? = nil, _ build: @escaping () throws -> [Any]) {
        guard let busy else { finishShare(build); return }
        guard exporting == nil else { return }
        withAnimation(.snappy) { exporting = busy }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            finishShare(build)
            withAnimation(.snappy) { exporting = nil }
        }
    }

    private func finishShare(_ build: () throws -> [Any]) {
        do {
            let items = try build()
            guard !items.isEmpty else { studio.toast = "Не получилось подготовить файл".tr; return }
            afterPanel { share = StudioShareItem(items: items) }
        } catch {
            studio.toast = error.localizedDescription
        }
    }

    /// Чертежи и DXF собираются вне главного потока: студия не замирает, плашка «Готовим …» видна до конца сборки.
    private func shareFilesAsync(_ busy: String, _ build: @escaping () async throws -> [Any]) {
        guard exporting == nil else { return }
        withAnimation(.snappy) { exporting = busy }
        Task { @MainActor in
            defer { withAnimation(.snappy) { exporting = nil } }
            do {
                let items = try await build()
                guard !items.isEmpty else { studio.toast = "Не получилось подготовить файл".tr; return }
                afterPanel { share = StudioShareItem(items: items) }
            } catch {
                studio.toast = error.localizedDescription
            }
        }
    }

    /// «Открыть чертежи»: экран листов — разделы, оформление, печать; у дома в несколько этажей — все этажи,
    /// у квартиры — все комнаты этажа, у одной комнаты — она.
    private func openDrawingSet() {
        guard canOpenDrawings else { return }
        let title = studio.title
        let plans = exportPlans()
        var picked: DrawingSource?
        if studio.levels.count > 1, let first = studio.plans.first {
            // Как в прогулке: комнаты открытого этажа — с выбранными в студии дизайнами.
            var all = studio.plans
            for plan in plans { if let i = all.firstIndex(where: { $0.id == plan.id }) { all[i] = plan } }
            let apartment = Apartment(id: first.apartmentID ?? first.id, name: title, rooms: all)
            picked = .apartment(apartment, house: studio.setting.kind.hasExterior)
        } else if let layout = exportApartment {
            picked = .layout(layout, title)
        } else if let plan = plans.first {
            picked = .room(plan, plan.proposals.first)
        }
        guard let source = picked else { return }
        store.track("drawings_open")
        let request = DrawingRequest(source: source, name: title, address: store.passport.address, engineering: DrawingExport.engineering(store))
        afterPanel { drawingRequest = request }
    }

    private func exportDrawings() {
        let layout = exportApartment, plan = exportPlans().first, title = studio.title
        // Перенесённые точки и щит — как на экране «Инженерные сети» и в «Открыть чертежи».
        let engineering = DrawingExport.engineering(store)
        shareFilesAsync("Готовим чертежи…") {
            if let layout { return [try await DrawingsPDF.renderAsync(apartment: layout, name: title, projectName: title, engineering: engineering)] }
            guard let plan else { return [] }
            return [try await DrawingsPDF.renderAsync(plan: plan, proposal: plan.proposals.first, projectName: title, engineering: engineering)]
        }
    }

    private func exportDXF() {
        let layout = exportApartment, plan = exportPlans().first, title = studio.title
        shareFilesAsync("Готовим файл для AutoCAD…") {
            if let layout { return [try await PlanDXF.fileAsync(apartment: layout, name: title)] }
            guard let plan else { return [] }
            return [try await PlanDXF.fileAsync(plan: plan, proposal: plan.proposals.first, room: RoomKind.detect(plan: plan, proposal: plan.proposals.first))]
        }
    }

    private func exportUSDZ() {
        shareFiles("Готовим 3D‑модель…") {
            if studio.mode == .outside || studio.rooms.isEmpty, let twin = studio.twin { return twin.usdz(scale: 1).map { [$0] } ?? [] }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName + ".usdz")
            try? FileManager.default.removeItem(at: url)
            guard studio.exportScene().write(to: url, options: nil, delegate: nil, progressHandler: nil) else { return [] }
            return [url]
        }
    }

    private func exportGLB() {
        shareFiles("Готовим 3D‑модель…") {
            if studio.mode == .outside || studio.rooms.isEmpty, let twin = studio.twin { return twin.glb().map { [$0] } ?? [] }
            return [try GLBExport.export(scene: studio.exportScene(), name: fileName)]
        }
    }

    private func exportImage() {
        if studio.mode == .plan {
            // Картинка снимается с 3D: переключаем и снимаем, когда камера встанет (второго касания не нужно).
            guard !studio.rooms.isEmpty else { return }
            withAnimation(modeAnimation) { studio.mode = .inside }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard studio.mode == .inside else { return }
                if let shot = studio.snapshot() {
                    afterPanel { share = StudioShareItem(items: [shot]) }
                } else {
                    studio.toast = "Выберите вид в 3D и нажмите «Картинка 3D» ещё раз".tr
                }
            }
            return
        }
        shareFiles {
            if studio.mode == .outside, let twin = studio.twin { return exteriorShot(twin, aspect: nil).map { [$0] } ?? [] }
            return studio.snapshot().map { [$0] } ?? []
        }
    }

    private func exportEstimate() {
        let e = studio.estimate
        shareFiles("Готовим смету…") {
            let lines = e.lines.map { line in
                PrintableEstimateLine(section: line.room.tr + " · " + line.group.tr, title: line.title.tr, quantity: line.quantity, unit: line.unit.tr,
                                      material: line.material + line.furniture, labor: line.labor, total: line.total)
            }
            let area = studio.rooms.reduce(0) { $0 + $1.plan.area }
            let estimate = PrintableEstimate(title: "Смета дизайна".tr, objectName: studio.title,
                                             inputs: [Self.rooms(studio.rooms.count) + " · " + String(format: "%@ м²".tr, ProStudioController.metres(area, digits: 1))],
                                             lines: lines, materialTotal: e.materials + e.furniture, laborTotal: e.works, total: e.total,
                                             note: "Ориентир по средним ценам, без доставки".tr)
            return [try EstimatePDFRenderer.render(estimate)]
        }
    }

    // MARK: Голос: команды помощника в открытой студии

    private func reply(_ title: String, detail: String? = nil, ok: Bool = true, undoable: Bool = false) {
        // «Отменить» у ответа — только если команда записала шаг: правка, которая ничего не поменяла (тот же цвет, тот же
        // угол), шага не пишет, и кнопка отменила бы прошлую, чужую правку.
        var undoable = undoable
        if undoable, let mark = StudioVoice.editsAtCommand, studio.editCount == mark { undoable = false }
        let outcome = AssistantOutcome(title: title, detail: detail, ok: ok, undoable: undoable)
        studio.voiceOutcome = outcome
        AssistantBus.shared.studioDone.send(outcome)
        withAnimation(.snappy) { studio.toast = title }
        if !ok { Haptics.warning() }
    }

    private func handle(_ command: StudioCommand) {
        guard covered, Self.showsRoom(command) else { obey(command); return }
        // Просят о комнате, а поверх неё прогулка или чертёж: сначала комната на виду, потом дело.
        uncover()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            obey(command)
        }
    }

    /// Списки и «назад» экрана не меняют; прогулка уже открыта — вторую не открываем.
    private static func showsRoom(_ command: StudioCommand) -> Bool {
        switch command {
        case .listItems, .listDetails, .walk: return false
        case .open(let request): return request != "back" && request != "leave"
        default: return true
        }
    }

    /// Как «×»: сначала своё поверх студии, потом она сама — со всеми её вопросами.
    private func goBack() {
        if covered { uncover() } else { close() }
    }

    /// «Выйди из студии»: пример с правками сначала спрашивает.
    private func askLeave() {
        guard !persist || isDemo, studio.hasUndoableEdits else { leave(); return }
        let wait = covered
        uncover()
        Task { @MainActor in
            if wait { try? await Task.sleep(for: .milliseconds(600)) }
            leaveAsk = true
        }
    }

    private func obey(_ command: StudioCommand) {
        StudioVoice.editsAtCommand = studio.editCount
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
        case .rotateSelected(let asked):
            let degrees = asked.isFinite ? asked.truncatingRemainder(dividingBy: 360) : 0
            guard studio.selectedItem != nil else { reply("Сначала выберите предмет".tr, ok: false); return }
            if studio.explainWallMounted() { reply("Предмет висит на стене — перетащите его на другую стену".tr, ok: false); return }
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
            guard !undoIsOutside else { reply(Self.noUndoOutside.tr, ok: false); return }
            guard studio.canUndo else { reply("Нечего отменять".tr, ok: false); return }
            studio.undo()
            reply("Отменено".tr)
        case .redo:
            guard !undoIsOutside else { reply(Self.noUndoOutside.tr, ok: false); return }
            guard studio.canRedo else { reply("Нечего возвращать".tr, ok: false); return }
            studio.redo()
            reply("Вернул".tr)
        case .measure:
            voiceMeasure()
        case .render:
            guard !studio.rooms.isEmpty || studio.twin != nil else { reply("Нечего рендерить".tr, ok: false); return }
            if renderBusy { reply("Рисуем фотореалистичный рендер этого вида…".tr); return }
            // Голосом цену на кнопке не видели: бесплатно — сразу, иначе вопрос с ценой (кадр — в выбранной пропорции).
            // Цена ещё грузится — не спрашиваем «цена…», а просим повторить, когда баланс придёт.
            let hdPrice = StudioRenderPricing.hd()
            if hdPrice.isLoading {
                Task { await BillingCenter.shared.refresh() }
                reply("Баланс загружается…".tr, ok: false)
                return
            }
            // «Да» с этой же ценой уже сказали в панели помощника (не раньше 10 с) — без второго вопроса на экране.
            let agreedCredits: Int? = {
                switch hdPrice {
                case .pack: return 0
                case .credits(let n): return n
                default: return nil
                }
            }()
            if hdPrice == .free || AssistantBus.shared.takeConfirmed(.render, credits: agreedCredits) {
                inThreeD { startHD() }
                reply("Рисую фотореализм…".tr)
            } else {
                inThreeD { renderAsk = true }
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
            reply("Открываю видеоролик прогулки".tr)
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
        case .open(let request):
            voiceOpen(request)
        case .viewPref(let key, let on):
            voiceViewPref(key, on: on)
        case .units(let value):
            voiceUnits(value)
        case .mirrorItem(let name):
            voiceMirror(name: name)
        case .elevateItem(let name, let meters):
            voiceElevate(name: name, meters: meters)
        case .renameRoom(let room, let name):
            voiceRenameRoom(room: room, name: name)
        case .addRoom(let name, let width, let depth):
            voiceAddRoom(name: name, width: width, depth: depth)
        case .deleteRoom(let room):
            voiceDeleteRoom(room: room)
        case .searchCatalog(let query):
            guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
            searchCatalog(query)
            reply(String(format: "Ищу в каталоге: %@".tr, query))
        case .aspect(let value):
            voiceAspect(value)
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
            if studio.wholeHouse, studio.housePreset == .outside { studio.setHousePreset(.inside) }
            studio.measureLongestWall()
        }
        reply(String(format: "Самая длинная стена — %@ м".tr, ProStudioController.metres(longest)), detail: room.plan.name.tr)
    }


    // MARK: Голос: предметы по названию, стены, проёмы, списки (экран помощника «studio»)

    /// Действие помощника (инструменты studio.*) → команда студии; итог — то, что студия ответила (`reply`).
    @MainActor private func voicePerform(_ action: AssistantAction) -> AssistantOutcome? {
        let room = focusRoom?.plan.name
        let context = AssistantContext(screen: "studio", studioOpen: true, studioMode: studio.mode.assistant, currentRoom: room,
                                       roomNames: studio.rooms.map(\.plan.name), english: !AppLanguage.isRussian,
                                       furnitureHidden: studio.furnitureHiddenByPrefs)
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
        // Место не названо — стена встаёт у середины, где не мешают дверь и окно; названо — сдвигается не дальше 50 см.
        let reach = at == nil ? 1.5 : 0.5
        let shift = (try? PlanEditor.partitionClear(plan, axis: cleanAxis, at: share, reach: reach))?.shift ?? 0
        let detail = abs(shift) > 0.001 ? String(format: "Мешала дверь или окно — стена сдвинута на %@".tr, prefs.units.length(abs(shift))) : nil
        voicePlanEdit(index, title: String(format: "Стена добавлена — %@".tr, roomLabel(index)), detail: detail) {
            try PlanEditor.partitionClear($0, axis: cleanAxis, at: share, reach: reach).plan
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

    // MARK: Запросы `studio.openRequest`: голос, снимки экрана, другие панели

    /// Одно слово — одно действие студии: render, settings, sheet-…, estimate, share, share-plan, fit, mode-…, ai-design,
    /// draft, hd, 360, cine, walk, window, drawings, drawing-set, dxf, usdz, glb, estimate-pdf, camera-eye, camera-top,
    /// object-size, object-look, catalog-search:<запрос>, undo, redo.
    private func performOpen(_ request: String) {
        #if DEBUG
        if request == "render-demo" { showDemoRender(); return }
        #endif
        if request.hasPrefix(Self.catalogSearchPrefix) {
            searchCatalog(String(request.dropFirst(Self.catalogSearchPrefix.count)))
            return
        }
        switch request {
        case "render": openRenderCard()
        case "settings": afterPanel { settingsOpen = true }
        case "sheet-full": openTab(sheetTab ?? lastTab ?? .furniture, detent: .full)
        case "sheet-close":
            if studio.panel != nil { withAnimation(.snappy) { studio.panel = nil } }
            if sheetDetent != .collapsed { collapseSheet() }
        case "estimate": if !studio.rooms.isEmpty { withAnimation(.snappy) { studio.panel = .estimate } }
        case "share": afterPanel { shareAsk = true }
        case "share-plan": exportPlanImage()
        case "fit": fitView()
        case "mode-2d": setMode(.plan)
        case "mode-3d": setMode(.inside)
        case "mode-outside": setMode(.outside)
        case "ai-design": openDesign()
        case "draft": inThreeD { makeDraft() }
        // HD бесплатно — сразу; платно — карточка с ценой на кнопке (без согласия кредиты не тратятся).
        case "hd": inThreeD { if StudioRenderPricing.hd() == .free { startHD() } else { openRenderCard() } }
        case "360": openWalk()
        case "cine": openCine()
        // Строки «Выгрузки» и «Прогулки» из «Поиска» и голоса: то же, что пункты меню рельса.
        case "walk": openWalk()
        case "window": openWindowView()
        case "drawings": if !studio.rooms.isEmpty { exportDrawings() }
        case "drawing-set": openDrawingSet()
        case "dxf": if !studio.rooms.isEmpty { exportDXF() }
        case "usdz": exportUSDZ()
        case "glb": exportGLB()
        case "estimate-pdf": if !studio.estimate.lines.isEmpty { exportEstimate() }
        case "camera-eye": cameraToEyes()
        case "camera-top": cameraToTop()
        case "object-size": openObjectSheet(.size)
        case "object-look": openObjectSheet(.look)
        case "room-menu": openRoomMenu(studio.focus, at: nil)
        case "undo": if studio.canUndo, !undoIsOutside { studio.undo() }
        case "redo": if studio.canRedo, !undoIsOutside { studio.redo() }
        default:
            if request.hasPrefix("sheet-"), let tab = StudioSheetTab(rawValue: String(request.dropFirst(6))) { openTab(tab) }
        }
    }

    private static let catalogSearchPrefix = "catalog-search:"

    /// Кадр снимается с 3D: из плана — сначала в 3D, действие — когда камера встанет.
    private func inThreeD(_ action: @escaping () -> Void) {
        guard studio.mode == .plan else { action(); return }
        guard !studio.rooms.isEmpty else { return }
        withAnimation(modeAnimation) { studio.mode = .inside }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            action()
        }
    }

    /// «Найди …»: вкладка «Мебель» с этим запросом в поиске (вкладка сама забирает запрос).
    private func searchCatalog(_ query: String) {
        guard !studio.rooms.isEmpty else { return }
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        StudioCatalogMemory.shared.pendingQuery = clean.isEmpty ? nil : clean
        openTab(.furniture)
    }

    /// «Видеоролик прогулки»: прогулка сразу запускает кино по комнатам.
    private func openCine() {
        guard !studio.rooms.isEmpty else { return }
        WalkthroughView.startCine = true
        openWalk()
    }

    /// Камера плавно опускается к глазам (как ползунок «Глаза»); из плана — сначала в 3D.
    private func cameraToEyes() {
        guard !studio.rooms.isEmpty else { return }
        if studio.wholeHouse, studio.housePreset == .outside { withAnimation(modeAnimation) { studio.enterHouse(.inside) } }
        let rig = studio.cameraRig
        inThreeD {
            rig.finishHeightChange()
            rig.setHeightFraction(0, animated: true)
            rig.finishHeightChange()
        }
    }

    /// Вид сверху на этаж.
    private func cameraToTop() {
        guard !studio.rooms.isEmpty else { return }
        if studio.mode != .inside { withAnimation(modeAnimation) { studio.mode = .inside } }
        studio.applyCamera(.top)
    }

    #if DEBUG
    /// Снимок экрана «studio-render-result»: готовый кадр примера (из приложения, без сети).
    private func showDemoRender() {
        guard let image = DemoRenders.image("demo-apt-0") ?? studio.snapshot() else { return }
        renderKind = .hd
        renderRefunded = 0
        renderCharged = nil
        renderSeconds = nil
        renderRun = nil
        renderBefore = studio.snapshot()
        withAnimation(.easeInOut(duration: 0.3)) { render = image }
    }
    #endif

    // MARK: Меню комнаты на плане

    /// Меню комнаты у пальца (на плане: второе касание подписи комнаты или удержание); без точки — посередине.
    private func openRoomMenu(_ room: Int, at point: CGPoint?) {
        guard studio.rooms.indices.contains(room) else { return }
        if !wideLayout, sheetDetent != .collapsed { collapseSheet() }
        if studio.focus != room { studio.focus = room }
        Haptics.tap()
        withAnimation(.easeOut(duration: 0.15)) { roomMenu = StudioRoomMenuTarget(room: room, point: point) }
    }

    private func closeRoomMenu() {
        withAnimation(.easeOut(duration: 0.15)) { roomMenu = nil }
    }

    /// Слой меню комнаты: касание мимо закрывает меню.
    @ViewBuilder private var roomMenuLayer: some View {
        if let target = roomMenu, studio.rooms.indices.contains(target.room) {
            GeometryReader { geo in
                let origin = geo.frame(in: .global).origin
                ZStack(alignment: .topLeading) {
                    Theme.ink.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { closeRoomMenu() }
                        .accessibilityHidden(true)
                    StudioRoomMenu(studio: studio, room: target.room) { closeRoomMenu() }
                        .fixedSize()
                        .position(roomMenuPoint(target, size: geo.size, origin: origin))
                }
            }
            .transition(.opacity)
        }
    }

    /// Середина меню комнаты: над точкой касания (план рисуется во весь экран — точка в координатах экрана),
    /// не под верхними кнопками, рельсом и нижней карточкой.
    private func roomMenuPoint(_ target: StudioRoomMenuTarget, size: CGSize, origin: CGPoint) -> CGPoint {
        let halfWidth: CGFloat = 150, halfHeight: CGFloat = 30
        let top = topReserve + halfHeight
        let bottom = max(top, size.height - bottomBlock - 10 - halfHeight)
        let left = 8 + halfWidth
        let right = max(left, size.width - StudioChromeMetrics.railReserve - halfWidth)
        guard let point = target.point else {
            return CGPoint(x: min(max(size.width / 2, left), right), y: min(max((top + bottom) / 2, top), bottom))
        }
        let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        var y = local.y - 16 - halfHeight
        if y < top { y = local.y + 24 + halfHeight }
        return CGPoint(x: min(max(local.x, left), right), y: min(max(y, top), bottom))
    }

    // MARK: «Удалено: … · Отменить»

    /// После правки: в одной комнате не стало одного предмета — «Удалено»; один предмет сменился другим — «Заменено».
    /// Отмена, повтор и смена этажа — не новая правка.
    private func noteItemsChange() {
        if undoNote != nil, studio.editCount != noteEdits || studio.canRedo || studio.level != noteLevel { hideUndoNote() }
        let now = StudioItemsSeen(studio.rooms)
        let before = itemsSeen
        itemsSeen = now
        guard !before.names.isEmpty, studio.canUndo, !studio.canRedo, Set(before.names.keys) == Set(now.names.keys) else { return }
        let changed = now.names.filter { before.names[$0.key] != $0.value }
        guard changed.count == 1, let room = changed.first, let old = before.names[room.key] else { return }
        let items = room.value
        if items.count == old.count - 1 {
            var index = items.count
            for i in items.indices where items[i] != old[i] { index = i; break }
            showUndoNote(String(format: "Удалено: %@".tr, old[index].tr))
            Haptics.warning()
        } else if items.count == old.count {
            let differs = items.indices.filter { items[$0] != old[$0] }
            guard differs.count == 1, let i = differs.first else { return }
            showUndoNote(String(format: "Заменено: %@ → %@".tr, old[i].tr.lowercased(), items[i].tr.lowercased()))
        }
    }

    private func showUndoNote(_ text: String) {
        noteEdits = studio.editCount
        noteLevel = studio.level
        let tick = undoTick + 1
        undoTick = tick
        undoShownAt = Date()
        withAnimation(reduceMotion ? nil : .snappy) { undoNote = text }
        // VoiceOver читает дольше — тост держится дольше.
        let seconds: UInt64 = UIAccessibility.isVoiceOverRunning ? 8 : 4
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            if undoTick == tick { withAnimation(.easeOut(duration: 0.25)) { undoNote = nil } }
        }
    }

    private func hideUndoNote() {
        undoTick += 1
        withAnimation(.easeOut(duration: 0.2)) { undoNote = nil }
    }

    private func undoFromNote() {
        // Только своя правка: после неё не было других правок, отмен и смены этажа.
        let own = studio.editCount == noteEdits && !studio.canRedo && studio.level == noteLevel
        hideUndoNote()
        guard own, studio.canUndo else { return }
        studio.undo()
        Haptics.success()
    }

    // MARK: Голос: настройки, комнаты, отражение и высота предмета, поиск, пропорция кадра

    /// «Открой …» голосом: то же, что `openRequest`, и короткий ответ.
    private func voiceOpen(_ request: String) {
        // Просьбы двери Ники: ответа на них не ждут.
        if request == "back" { goBack(); return }
        if request == "leave" { askLeave(); return }
        let needsRooms: Set<String> = ["sheet-rooms", "sheet-walls", "sheet-furniture", "sheet-finish", "sheet-search", "sheet-full",
                                       "estimate", "share-plan", "mode-2d", "mode-3d", "360", "cine", "camera-eye", "camera-top",
                                       "walk", "window", "drawings", "drawing-set", "dxf", "estimate-pdf"]
        if needsRooms.contains(request) || request.hasPrefix(Self.catalogSearchPrefix), studio.rooms.isEmpty {
            reply("В этом проекте нет комнат".tr, ok: false); return
        }
        if request == "mode-outside", studio.twin == nil { reply("Снаружи есть только у дома".tr, ok: false); return }
        // Без этих проверок ответ назвал бы файл, а ничего бы не открылось.
        if request == "estimate-pdf", studio.estimate.lines.isEmpty { reply("Смета пустая — сначала добавьте мебель или отделку".tr, ok: false); return }
        if request == "drawing-set", !canOpenDrawings { reply("Чертежи открываются в своём проекте".tr, ok: false); return }
        if request == "object-size" || request == "object-look", studio.selectedItem == nil { reply("Сначала выберите предмет".tr, ok: false); return }
        if request == "undo" || request == "redo", undoIsOutside { reply(Self.noUndoOutside.tr, ok: false); return }
        if request == "undo", !studio.canUndo { reply("Нечего отменять".tr, ok: false); return }
        if request == "redo", !studio.canRedo { reply("Нечего возвращать".tr, ok: false); return }
        guard let title = Self.openTitle(request, plan: studio.mode == .plan) else {
            reply("Эта команда пока недоступна в студии".tr, ok: false); return
        }
        performOpen(request)
        reply(title)
    }

    /// Ответ на «открой …» (переведённый); nil — такого запроса нет.
    private static func openTitle(_ request: String, plan: Bool) -> String? {
        if request.hasPrefix(catalogSearchPrefix) {
            return String(format: "Ищу в каталоге: %@".tr, String(request.dropFirst(catalogSearchPrefix.count)))
        }
        if request.hasPrefix("sheet-"), let tab = StudioSheetTab(rawValue: String(request.dropFirst(6))) { return tab.title.tr }
        let key: String
        switch request {
        case "render": key = "Снимок этого вида"
        case "settings": key = "Вид и привязки"
        case "sheet-full": key = "Развернуть"
        case "sheet-close": key = "Свернуть"
        case "estimate": key = "Смета"
        case "share": key = "Выгрузка"
        case "share-plan": key = "Картинка плана"
        case "fit": key = "Показать целиком"
        case "mode-2d": key = "2D‑план"
        case "mode-3d": key = "3D"
        case "mode-outside": key = "Дом снаружи"
        case "ai-design": key = "ИИ‑дизайн комнаты"
        case "draft": key = "Черновик"
        case "hd": key = "Рендер HD"
        case "360": key = "Открываю прогулку"
        case "cine": key = "Видеоролик прогулки"
        case "walk": key = "Открываю прогулку"
        case "window": key = "Вид из окна"
        case "drawings": key = "Чертежи PDF"
        case "drawing-set": key = "Открыть чертежи"
        case "dxf": key = "Чертёж для AutoCAD (DXF)"
        case "usdz": key = "3D‑модель для iPhone (USDZ)"
        case "glb": key = "3D‑модель для программ (GLB)"
        case "estimate-pdf": key = "Смета PDF"
        case "camera-eye": key = "Камера на уровне глаз"
        case "camera-top": key = "Вид сверху"
        case "object-size": key = "Точные размеры"
        case "object-look": key = "Вид и материал"
        case "undo": key = "Отменено"
        case "redo": key = "Вернул"
        default: return nil
        }
        return key.tr
    }

    /// «Вид и привязки» голосом: привязки, замок стен, скрыть мебель, размеры.
    private func voiceViewPref(_ key: String, on: Bool) {
        let p = prefs
        let title: String
        switch key {
        case "snapWalls": p.snapWalls = on; title = "К стенам"
        case "snapObjects": p.snapObjects = on; title = "К предметам"
        case "snapGrid": p.snapGrid = on; title = "К сетке 10 см"
        case "lockWalls": p.lockWalls = on; title = "Закрепить стены"
        case "hideFurniture":
            // Мебель вернули голосом — ответ уже скажет, тост «Мебель снова видна» не нужен.
            if !on, p.hideFurniture { unhideByChip = true }
            p.setHideFurniture(on, studio: studio)
            title = "Скрыть мебель"
        case "dimsInside": p.dimsInside = on; title = "Размеры внутри комнат"
        case "dimsOutside": p.dimsOutside = on; title = "Размеры снаружи"
        default:
            reply("Такой настройки нет".tr, ok: false)
            return
        }
        reply(String(format: (on ? "%@: включено" : "%@: выключено").tr, title.tr))
    }

    private func voiceUnits(_ value: String) {
        let clean = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let units = StudioUnits(rawValue: clean) ?? StudioUnits.allCases.first { $0.title == clean || $0.title.tr.lowercased() == clean }
        guard let units else { reply("Единицы: см, м или мм".tr, ok: false); return }
        prefs.units = units
        reply(String(format: "Размеры — в %@".tr, units.title.tr))
    }

    private func voiceMirror(name: String?) {
        guard let s = voiceItem(name, room: nil) else { return }
        guard let item = studio.voiceEdit(s, { item, _ in item.mirrored = item.mirrored == true ? nil : true }) else {
            reply("Не получилось отразить предмет".tr, ok: false); return
        }
        reply(String(format: "Отражено: %@".tr, item.name.tr), undoable: true)
    }

    /// Высота низа предмета над полом (полка, телевизор на стене): метры; больше 5 — сказали в сантиметрах.
    private func voiceElevate(name: String?, meters: Double) {
        guard let s = voiceItem(name, room: nil) else { return }
        guard meters.isFinite, meters >= 0 else { reply("На какую высоту?".tr, ok: false); return }
        let value = meters > 5 ? meters / 100 : meters
        guard let item = studio.voiceEdit(s, { item, room in
            let ceiling = room.plan.ceilingHeight > 0.5 ? room.plan.ceilingHeight : 3
            let top = max(0, ceiling - min(item.mountBase + item.estimatedHeight, ceiling))
            let height = min(max(0, value - item.mountBase), top)
            item.elevation = height > 0.001 ? height : nil
        }) else { reply("Не получилось поднять предмет".tr, ok: false); return }
        reply(String(format: "Над полом: %@".tr, item.name.tr), detail: prefs.units.length(item.bottom), undoable: true)
    }

    private func voiceRenameRoom(room: String?, name: String) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = voiceRoom(room) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { reply("Как назвать комнату?".tr, ok: false); return }
        let old = studio.rooms[index].plan.name.tr
        studio.renameRoom(at: index, to: clean)
        reply(String(format: "Комната «%@» теперь «%@»".tr, old, clean), undoable: true)
    }

    /// Новая прямоугольная комната рядом с остальными: размеры в метрах (больше 30 — сантиметры), без размеров — 3 × 3 м.
    private func voiceAddRoom(name: String?, width: Double?, depth: Double?) {
        func size(_ value: Double?) -> Double {
            guard let value, value.isFinite, value > 0 else { return 3 }
            return min(30, max(1, value > 30 ? value / 100 : value))
        }
        let w = size(width), d = size(depth ?? width)
        let clean = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = clean.isEmpty ? "Комната".tr : clean
        guard let index = studio.addRoom(name: title, width: w, depth: d) else { reply("Не получилось добавить комнату".tr, ok: false); return }
        // `addRoom` уже вписал новую комнату (план — приближает, 3D — подлетает). Снаружи кадра комнат нет — сначала план.
        // Вписывать весь план поверх (`fitToken`) не нужно: две анимации спорили, и новая комната оказывалась мелкой.
        if studio.mode == .outside {
            withAnimation(modeAnimation) { studio.mode = .plan }
            studio.frameRoom(index)
        }
        reply(String(format: "Добавлена комната «%@»".tr, title), detail: prefs.units.pair(w, d), undoable: true)
    }

    private func voiceDeleteRoom(room: String?) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = voiceRoom(room) else { return }
        guard studio.rooms.count > 1 else { reply("Это единственная комната — её не убрать".tr, ok: false); return }
        let name = studio.rooms[index].plan.name.tr
        studio.deleteRoom(at: index)
        reply(String(format: "Комната «%@» удалена".tr, name), undoable: true)
    }

    /// Пропорция кадра для «Снимок этого вида»: 4:3, 16:9, 9:16.
    private func voiceAspect(_ value: String) {
        let clean = value.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "x", with: ":")
            .replacingOccurrences(of: "×", with: ":").replacingOccurrences(of: "/", with: ":")
        guard let aspect = StudioRenderAspect.allCases.first(where: { $0.title == clean }) else {
            reply("Пропорции кадра: 4:3, 16:9 или 9:16".tr, ok: false); return
        }
        renderAspect = aspect
        reply(String(format: "Кадр %@".tr, aspect.title))
    }

    // MARK: «Картинка плана»

    /// План этажа картинкой: одна комната — с мебелью и размерами, квартира и этаж дома — все комнаты с номерами.
    private func exportPlanImage() {
        guard !studio.rooms.isEmpty else { return }
        shareFiles { planPicture().map { [$0] } ?? [] }
    }

    private func planPicture() -> UIImage? {
        if let layout = exportApartment {
            let b = layout.bounds
            let ratio = max(0.5, min(2.2, (b.maxX - b.minX) / max(0.5, b.maxY - b.minY)))
            let width: CGFloat = 1400
            let renderer = ImageRenderer(content: ApartmentCanvas(layout: layout).frame(width: width, height: (width / CGFloat(ratio)).rounded())
                .environment(\.colorScheme, .light))
            renderer.scale = 2
            return renderer.uiImage
        }
        guard let plan = exportPlans().first else { return nil }
        return DrawingsPDF.planPicture(plan: plan, proposal: plan.proposals.last, furniture: true, size: CGSize(width: 720, height: 560))
    }

    // MARK: Рендер: цена (вопрос голосом)

    /// Вопрос перед HD голосом: та же цена, что на кнопке («4 кредита», «Из пакета»).
    private var renderAskMessage: String {
        let about = "ИИ нарисует этот вид как фотографию — около минуты. 3D останется как есть.".tr
        switch StudioRenderPricing.hd() {
        case .pack: return "Рендер спишется из пакета.".tr + " " + about
        case .credits(let n): return "Рендер HD".tr + " · " + CreditsText.count(n) + ". " + about
        case .loading: return "Рендер HD".tr + " · " + "цена…".tr + ". " + about
        case .free: return about
        }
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

    /// Дом без комнат: что здесь есть и откуда взять комнаты (студия закрывается, открывается скан комнаты).
    private var houseOnlyBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "house").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("Это дом снаружи: фасад, кровля, участок. Комнаты снимаются отдельно")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { Haptics.tap(); leave { store.showRoomScan = true } } label: {
                Label("Снять комнату", systemImage: "camera.viewfinder")
                    .font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .lineLimit(1)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Theme.fill, in: MaketPlate())
                    .contentShape(MaketPlate())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .tapArea(6)
        }
        .padding(12)
        .glassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 12)
    }

    private var sampleBanner: some View {
        HStack(spacing: 8) {
            Text("Пример дома — обойдите свой дом с улицы, и здесь будет он").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
            Button("Обойти дом") { leave { store.showHouseScan = true } }
                .font(.footnote.weight(.bold)).buttonStyle(.quiet)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassSurface(in: MaketPlate())
    }

    // MARK: Мелкие элементы карточки «Снаружи»

    private func header(_ title: String, _ detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 6)
            if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8) }
        }
    }

    /// «площадь 180 м² · Бежевый»: к цифре в заголовке — название выбранного цвета (у кружков цвета подписи нет).
    private static func withColor(_ detail: String, _ colors: [(String, UIColor)], _ index: Int) -> String {
        guard colors.indices.contains(index) else { return detail }
        return detail + " · " + colors[index].0.tr
    }

    private func sub(_ text: String) -> some View {
        Text(text.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func chip(_ title: String, icon: String? = nil, on: Bool = false, danger: Bool = false, fill: Bool = true, _ action: @escaping () -> Void) -> some View {
        let ink: Color = on ? Theme.onAccent : (danger ? Theme.danger : Theme.ink)
        return Button { Haptics.tap(); action() } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.caption2.weight(.bold)) }
                Text(title.tr).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, fill ? 8 : 12).padding(.vertical, 8)
            .frame(maxWidth: fill ? .infinity : nil)
            .background { MaketChoicePlate(selected: on) }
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
                Text(title.tr).maketFont(13, .semibold, relativeTo: .footnote).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.ink)
            .frame(width: 70, height: 66)
            .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                header("Фасад".tr, Self.withColor(String(format: "площадь %@ м²".tr, ProStudioController.metres(twin.twin.wallGross, digits: 0)),
                                                  TwinLook.wallColors, twin.look.wallColor))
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
                Text("Кровля".tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                roofColors(twin)
            case .roof:
                header("Кровля".tr, Self.withColor(String(format: "%@ м²".tr, ProStudioController.metres(twin.twin.roofArea, digits: 0)),
                                                   TwinLook.roofColors, twin.look.roofColor))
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
                header("Окна".tr, Self.withColor(String(format: "%lld шт.".tr, twin.twin.openings.filter { !$0.isDoor }.count),
                                                 TwinLook.frameColors, twin.look.frameColor))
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
                    Text("06:00").font(.footnote).foregroundStyle(Theme.muted)
                    Slider(value: $studio.sunHour, in: 6...21, step: 0.25).tint(Theme.fill)
                    Text("21:00").font(.footnote).foregroundStyle(Theme.muted)
                }
                Text(String(format: "%02lld:%02lld", Int(studio.sunHour), Int(((studio.sunHour - studio.sunHour.rounded(.down)) * 60).rounded()))).font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
        } else {
            header("Снаружи".tr)
            sub("Для дома: снимите макет дома снаружи — здесь появятся фасад, кровля, окна, забор, участок и солнце.")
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
                Text("Ведите пальцем по земле — предмет едет следом").font(.footnote).foregroundStyle(Theme.muted)
                Spacer()
                Button("Готово") { twin.movingObject = nil }.font(.footnote.weight(.bold)).buttonStyle(.quiet)
            }
        }
    }

    private static func short(_ facade: TwinFacade) -> String {
        switch facade { case .siding: return "Сайдинг"; case .plaster: return "Штукатурка"; case .brick: return "Кирпич"; case .blockhouse: return "Блок‑хаус" }
    }

    private static func short(_ covering: TwinCovering) -> String {
        switch covering { case .metaltile: return "Металлочерепица"; case .profroof: return "Профнастил"; case .seam: return "Фальцевая"; case .softroof: return "Мягкая черепица" }
    }


    // MARK: По фото и из файла

    private func recognize(_ image: UIImage) {
        guard let room = focusRoom else { return }
        recognizeTask?.cancel()
        recognizing = true
        recognizeTask = Task {
            // Отменённый запрос карточку не трогает: её уже убрала «Отмена», а новый запрос мог начаться.
            defer { if !Task.isCancelled { recognizing = false; recognizeTask = nil } }
            do {
                let item = try await MaterialRecognizer.identifyItem(image, room: room.plan.name)
                // Нажали «Отмена» — поздний ответ в комнату не ставим.
                guard !Task.isCancelled else { return }
                if item.isFinish {
                    studio.toast = String(format: "Это отделка «%@», а не предмет. Отделку выбирайте во вкладке «Отделка» внизу".tr, item.title)
                    return
                }
                var piece = DesignFurniture(name: item.title, kind: item.kind, x: 0, y: 0, width: item.width, depth: item.depth, rotation: 0, height: item.height)
                piece.color = item.color
                piece.material = item.furnitureMaterial
                piece.photo = FurniturePhotos.save(item.image, title: item.title, english: item.english)
                studio.add(piece)
                store.track("furniture_from_photo")
            } catch {
                // «Отмена» обрывает запрос (URLError.cancelled) — это не ошибка для человека.
                guard !Task.isCancelled else { return }
                studio.toast = error.localizedDescription
            }
        }
    }

    /// «Отмена» на карточке «ИИ смотрит на фото…»: запрос обрывается, студия снова доступна.
    private func cancelRecognize() {
        recognizeTask?.cancel()
        recognizeTask = nil
        recognizing = false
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

    // MARK: Кадр «Картинка 3D» дома снаружи

    /// Дом снаружи — кадр того, что сейчас на экране (компас спрятан: ИИ превращает его в предмет): в пропорции `aspect`
    /// (весь вид экрана в кадре), без неё — 3:4.
    private func exteriorShot(_ twin: TwinSceneController, aspect: StudioRenderAspect?) -> UIImage? {
        let screen = aspect == nil ? CGSize(width: 3, height: 4) : stageSize
        return Self.framedShot(scene: twin.scene, camera: twin.cameraNode, screen: screen, ratio: aspect?.ratio ?? 0.75,
                               long: 1536, hidden: [twin.compass])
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

    private func busy(_ text: String, cancel: (() -> Void)? = nil) -> some View {
        VStack(spacing: 12) {
            ProgressView().tint(Theme.accent).controlSize(.large)
            Text(text.tr).font(.headline).foregroundStyle(Theme.ink).multilineTextAlignment(.center).padding(.horizontal, 30)
            if let cancel {
                Button { Haptics.tap(); cancel() } label: {
                    Text("Отмена").font(.headline).maketWordLink()
                        .padding(.horizontal, 20)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 28).padding(.horizontal, 12)
        .glassCard(radius: 28)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.paper.opacity(0.35)).ignoresSafeArea()
    }
}

/// Названия предметов по комнатам (id плана комнаты) — до и после правки: что удалили или заменили.
private struct StudioItemsSeen: Equatable {
    var names: [UUID: [String]] = [:]

    init() {}

    init(_ rooms: [StudioRoom]) {
        for room in rooms { names[room.id] = room.furniture.map(\.name) }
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
                    Text(label.text).font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        // Жёлтая, как всё выбранное в приложении.
                        .background(Theme.fill, in: MaketPlate())
                        .shadow(color: Theme.raisedShadowTight, radius: 4, y: 2)
                        .fixedSize()
                        .position(label.point)
                }
                if let label = labels.measure {
                    Text(label.text).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.panel, in: MaketPlate())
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
                Text(title.tr).maketFont(17, .bold).foregroundStyle(Theme.ink)
                Text(subtitle.tr).maketFont(13, .regular, relativeTo: .footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Text("Открыть").maketFont(14, .bold, relativeTo: .subheadline).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 14).frame(height: 36)
                .background(Theme.accentGradient, in: MaketPlate())
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(22)
    }
}

/// Голос: вид мебели → запись каталога, сначала из подходящих комнате.
enum StudioVoice {
    /// Сколько шагов «Отменить» было записано, когда пришла последняя команда (`handle`): ответ с «Отменить» — только
    /// если с тех пор шаг добавился.
    @MainActor static var editsAtCommand: Int?
    static func entry(kind: String, roomKind: RoomKind) -> FurnitureCatalog.Entry? {
        let k = kind.lowercased()
        func matches(_ entry: FurnitureCatalog.Entry) -> Bool {
            entry.kind == k || entry.item.model == k || (k == "light" && StudioPriceBook.priceKind(entry.item) == "light")
        }
        return FurnitureCatalog.entries(for: roomKind).first(where: matches) ?? FurnitureCatalog.all.first(where: matches)
    }
}

// MARK: - Удалённые в студии комнаты: стереть и после сбоя

/// Комната, удалённая в студии, сразу уходит из проекта, а её файлы (скан, рендеры, презентации) стираются при выходе
/// из студии — до этого «Отменить» возвращает комнату целиком. Если студию закрыли не сами (приложение выгрузила
/// система, студию закрыл помощник), снимок такой комнаты ждёт здесь и стирается при следующем открытии студии:
/// оплаченные рендеры уходят в «Оплаченные», а не остаются ничьими на диске.
@MainActor enum StudioPendingPurge {
    private struct Entry: Codable {
        var plan: FloorPlan
        /// Объект, в котором была комната (его работы и название для «Оплаченных»).
        var project: UUID?
        /// Студия, в которой её удалили: пока та открыта, удаление ещё можно отменить.
        var session: UUID
    }

    /// Студии, открытые сейчас в этом процессе (на iPad — в разных окнах).
    private static var live: Set<UUID> = []

    private static var file: URL? {
        guard let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("MarkaryanStudioPendingPurge.json")
    }

    private static func load() -> [Entry] {
        guard let file, let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    private static func save(_ entries: [Entry]) {
        guard let file else { return }
        if entries.isEmpty {
            try? FileManager.default.removeItem(at: file)
        } else if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: file, options: .atomic)
        }
    }

    static func open(_ session: UUID) { live.insert(session) }
    static func close(_ session: UUID) { live.remove(session) }

    static func add(_ plan: FloorPlan, project: UUID?, session: UUID) {
        var entries = load().filter { $0.plan.id != plan.id }
        entries.append(Entry(plan: plan, project: project, session: session))
        save(entries)
    }

    /// Студия закрыта как положено: её удаления стёрты или отменены — снимки больше не нужны.
    static func forget(session: UUID) {
        let entries = load()
        let kept = entries.filter { $0.session != session }
        if kept.count != entries.count { save(kept) }
    }

    /// Снимки студий, которые уже не открыты: комната так и не вернулась в проект — стереть её насовсем.
    static func sweep(store: AppStore) {
        let entries = load()
        guard !entries.isEmpty else { return }
        let kept = entries.filter { live.contains($0.session) }
        for entry in entries where !live.contains(entry.session) && !store.floorPlans.contains(where: { $0.id == entry.plan.id }) {
            if entry.project == store.activeProjectID {
                store.deletePlan(entry.plan)
            } else {
                // Другой объект сейчас открыт: работы той комнаты остаются в её объекте, файлы — стираются.
                DataDeletionCenter.purge(plan: entry.plan, projectName: store.objectName(entry.project))
            }
        }
        save(kept)
    }
}
