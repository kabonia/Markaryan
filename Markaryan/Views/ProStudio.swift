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
    /// Сразу дом на участке и что с ним сделать (`StudioRequest.live`).
    var live: String? = nil

    var body: some View {
        if showsDemo {
            let project = StudioDemo.project()
            ProStudioView(plans: project.plans, focus: RoomKind.leading(project.plans).map { ($0.id, nil) }, title: project.title, house: project.house,
                          startOutside: startOutside, persist: false, startMode: startMode, startPanel: startPanel, startPlanTool: startPlanTool, isDemo: true,
                          startLive: startsLive, liveCommand: live)
        } else {
            let plans = rooms
            // «Дом из комнат»: у дома свой фасад — открываем с ним откуда угодно, а не с чужим образцом.
            let house = house ?? (apartmentID ?? plans.first?.apartmentID).flatMap { HouseFromRoomsStore.house(for: $0) }
            let focusID = planID ?? (self.house == nil && apartmentID == nil ? latest?.id : nil)
            let first = plans.first { $0.id == focusID } ?? RoomKind.leading(plans)
            let title = first?.apartmentName ?? first?.name ?? (house != nil ? "Мой дом".tr : "3D‑студия".tr)
            ProStudioView(plans: plans, focus: first.map { ($0.id, $0.id == planID ? proposalID : nil) }, title: title,
                          house: house, startOutside: startOutside || plans.isEmpty, persist: true,
                          startMode: startMode, startPanel: startPanel, startPlanTool: startPlanTool, startLive: startsLive, liveCommand: live)
        }
    }

    /// Студию открыли без комнаты и без дела — первым человек видит свой дом целиком, на участке.
    private var startsLive: Bool { live != nil || planID == nil && startMode == nil && startPanel == nil && startPlanTool == nil }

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
                  startMode: request.mode.map { ProStudioController.Mode($0) }, startPanel: request.panel, live: request.live)
    }
}

struct ProStudioView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var studio: ProStudioController
    private let persist: Bool
    private let isDemo: Bool
    private let startPanel: StudioPanel?

    @State private var editOpenings: FloorPlan.ID?
    @State private var walk: StudioWalkTarget?
    /// «Щиток и проверка» из слоя «Сети»: экран «Инженерные сети» поверх студии.
    @State private var engineeringOpen = false
    /// На какой вкладке открыть «Инженерные сети»: «Проверка» или «Щиток».
    @State private var engineeringTab: EngineeringTab = .panel
    /// «Ещё»: лист с тем, чего нет в столбике справа.
    @State private var moreOpen = false
    /// «Отправить» своего проекта: смета, чертежи, 3D — кому и чем.
    @State private var sendOpen = false
    /// Материал с фото: карточка «куда положить» — на стены, на пол, на предмет.
    @State private var found: PhotoItem?
    /// ИИ не ответил, дизайн собран на iPhone: карточка с повтором (сама не уходит).
    @State private var plainDesign: StudioDesignRetry?
    /// В каких пустых комнатах карточку «С чего начать?» уже закрыли.
    @State private var emptyClosed: Set<UUID> = []
    /// «Отделку» открыли с плана: она показывается в 3D, а «Готово» возвращает на план.
    @State private var finishFromPlan = false
    /// Подсказка первого входа — одна; «Как пользоваться» — все четыре.
    @State private var coachSingle = false
    /// Номер обмера своего дома на сервере (страница «Дом снаружи»).
    @State private var houseScan: String?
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
    /// Панель выбранного предмета на телефоне.
    @State private var objectPanelHeight: CGFloat = 190
    /// Полоса материалов у выбранного пола, стены или потолка.
    @State private var stripHeight: CGFloat = 232
    @State private var deltaChip: Double?
    @State private var toastTick = 0
    @State private var deltaTick = 0
    // Хром: нижний лист вкладок, лист предмета, «Снимок этого вида», «Вид и привязки», «Свет и ракурс»
    @State private var sheetTab: StudioSheetTab?
    @State private var sheetDetent: StudioSheetDetent = .collapsed
    @State private var cardHeight: CGFloat = 73
    @State private var objectHeight: CGFloat = 0
    /// Плашки под «×» — «Пример · Этаж 1 · Холл», «Начать свой» и состояния: меню предмета встаёт ниже них, а не под ними.
    @State private var placeHeight: CGFloat = 0
    @State private var statusHeight: CGFloat = 0
    /// Карточка «Электрика и трубы»: план и модель встают под неё.
    @State private var networksHeight: CGFloat = 0
    @State private var screenSize: CGSize = .zero
    @State private var safeInsets = EdgeInsets()
    @State private var settingsOpen = false
    /// Лист «Вид» открыт кнопкой «Свет»: в нём только время суток.
    @State private var lightOnly = false
    private var settingsHeight: CGFloat { screenHeight * (lightOnly ? StudioLightSheet.fraction : StudioSettingsSheet.fraction) }
    // «Снимок этого вида»: карточка под живым 3D (не системный лист), ход HD на плашке, готовый кадр
    @State private var renderCardOpen = false
    @State private var renderCardHeight: CGFloat = 330
    /// Маленький снимок этого вида — образец у «Картинки 3D».
    @State private var renderSample: UIImage?
    /// Что за кадр на экране результата: картинка 3D, рендер или точный 3D вместо искажённого.
    @State private var renderKind: StudioRenderResult.Kind = .draft
    /// Кредиты, возвращённые за показанный точный 3D‑кадр (строка под ним); у картинки 3D и обычного рендера — 0.
    @State private var renderRefunded = 0
    /// Списано за показанный кадр по чеку сервера (`LockedRenderResult.chargedCredits`); nil — не сообщал.
    @State private var renderCharged: Int?
    /// Сколько шёл показанный кадр (`LockedRenderResult.seconds`): «Готово за 58 с»; у картинки 3D — nil.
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
    /// «Со всех сторон»: комната, виды которой рисуют отсюда, и готовый набор во весь экран.
    @ObservedObject private var roomRenders = RoomRenderJobs.shared
    @State private var cornersOf: StudioCorners?
    @State private var cornersDone: StudioCorners?
    @State private var cornersShown: RoomRender?
    /// «Пополнить»: экран кредитов.
    @State private var billingOpen = false
    /// «Фото и файлы» — там лежит готовый кадр.
    @State private var filesOpen = false
    // «ИИ‑дизайн»: ИИ‑дизайнер для комнаты в фокусе (как в карточке плана), концепция — сразу в студии
    @State private var designTarget: StudioDesignTarget?
    @State private var designBusy = false
    /// Комнаты этого проекта, дизайн которых сейчас делают (со страницы комнаты или отсюда).
    @State private var roomJobs: Set<UUID> = []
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
    /// Живая студия поверх: дом на участке («Снаружи», «Дом с улицы»).
    @State private var live: LiveHouseRequest?
    /// Живая сцена на этом iPhone не запустилась — «Снаружи» показывает обычный 3D‑дом.
    @State private var liveOff = false
    /// Открыли сразу домом: «‹» закрывает студию, а не показывает план под ней.
    @State private var liveFirst = false
    /// Студию открыли без комнаты: первым — дом.
    private let startLive: Bool
    private let liveCommand: String?
    /// Начальное состояние (снимки экрана, демо): вызывается, когда сцена уже на экране.
    private let configure: ((ProStudioController) -> Void)?

    @MainActor init(plans: [FloorPlan], focus: (FloorPlan.ID, UUID?)?, title: String, house: HouseResult?, startOutside: Bool, persist: Bool,
                    startMode: ProStudioController.Mode? = nil, startPanel: StudioPanel? = nil, startPlanTool: StudioPlanTool? = nil,
                    isDemo: Bool = false, startLive: Bool = false, liveCommand: String? = nil, setting: ObjectSetting? = nil, configure: ((ProStudioController) -> Void)? = nil) {
        self.persist = persist
        self.isDemo = isDemo
        self.startPanel = startPanel
        // «Снаружи» у своего проекта — тоже живой дом.
        let live = startLive || startMode == .outside && !isDemo
        self.startLive = live
        self.liveCommand = liveCommand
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
                                                            startMode: mode, startPlanTool: startPlanTool, setting: setting,
                                                            demoNow: isDemo && setting.kind.hasExterior && (configure != nil || startOutside || mode == .outside),
                                                            held: live && configure == nil && (setting.kind.hasExterior || liveCommand == "xray") && !plans.isEmpty))
        _planMounted = State(initialValue: mode == .plan || startPlanTool != nil)
    }

    /// Ключ последнего режима проекта (квартира или комната).
    private static func modeKey(_ plans: [FloorPlan]) -> String? {
        plans.first.map { "studio.mode." + ($0.apartmentID ?? $0.id).uuidString }
    }

    @MainActor private static func makeStudio(plans: [FloorPlan], focus: (FloorPlan.ID, UUID?)?, title: String, house: HouseResult?,
                                               startOutside: Bool, startMode: ProStudioController.Mode?, startPlanTool: StudioPlanTool?,
                                               setting: ObjectSetting = .demoHouse, demoNow: Bool = false, held: Bool = false) -> ProStudioController {
        let rooms = StudioRoom.rooms(plans, focus: focus.map { (room: $0.0, proposal: $0.1) })
        // Квартира и помещение: чужой образец дома снаружи не ставим (нет «Снаружи»); свой обмер дома — показываем.
        // Пример сразу «Снаружи» и снимки экрана: дом примера нужен готовым, без подмены на глазах.
        let house = house ?? (demoNow ? StudioHouseSource.demoHouseNow() : nil)
        let example = demoNow
        let twin: TwinSceneController? = house.flatMap { StudioHouseSource.twin($0, example: example) } ?? {
            // Есть свои комнаты — «Снаружи» показывает дом из них.
            guard rooms.isEmpty || startOutside && setting.kind.hasExterior else { return nil }
            let sample = DemoContent.house()
            return HouseTwin.from(sample).map(TwinEdits.applied).map { TwinSceneController(twin: $0, look: HouseTwinEntry.look(sample), stateKey: "studio-sample") }
        }()
        let controller = ProStudioController(rooms: rooms, title: title, twin: twin, twinIsSample: house == nil, startOutside: startOutside && twin != nil,
                                             plans: plans, setting: setting)
        // «Вид и привязки» (скрыть мебель) — у студии, не у витрины на главной.
        controller.followsViewPrefs = true
        controller.roomsHeld = held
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
                if studio.mode != .plan { StudioStatusShade() }
                // «Снимок этого вида»: рамка выбранной пропорции над живым 3D — что в ней, то и в кадре.
                if renderCardOpen, render == nil, studio.mode != .plan {
                    StudioAspectFrame(aspect: renderAspect, insets: stageInsetsNow)
                        .transition(.opacity)
                }
                chrome(geo)
                // Миниатюра из каталога летит к месту предмета (касания проходят насквозь).
                WowFlyLayer()
            }
            .onChange(of: geo.size.height, initial: true) { _, height in bodyHeight = height }
        }
        .background { layoutReader }
        .overlayPreferenceValue(StudioCoachTargets.self) { targets in
            ZStack {
                if studio.coachStep != nil {
                    StudioCoachOverlay(step: $studio.coachStep, single: coachSingle, wide: wideLayout, targets: targets, anchor: coachAnchor) { finishCoach() }
                }
            }
        }
        .background(stageColor.ignoresSafeArea())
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
        .onChange(of: StudioPriceMark(level: studio.level, total: studio.estimate.total)) { old, new in
            // У другого этажа сумма другая сама по себе — это не правка.
            if old.level == new.level { showDelta(new.total - old.total) } else { deltaChip = nil }
        }
        .onChange(of: studio.toast) { _, text in
            scheduleToastHide(text)
            // Новое сообщение важнее старой плашки «Удалено · Отменить»: она стоит над тостом и прятала ответы
            // («Гостиная: 8 предметов») до 4 с. Отменить по-прежнему можно кнопкой ↶ внизу.
            if text != nil, undoNote != nil, Date().timeIntervalSince(undoShownAt) > 0.6 { hideUndoNote() }
        }
        .modifier(StudioPriceRefresh(studio: studio))
        // Фон — чёрный или светлый: свой у студии («Вид» → «Фон студии»), а не выбирали — как во всём приложении.
        .onChange(of: colorScheme, initial: true) { _, scheme in
            // Готовый кадр показан на тёмном экране — сцену под ним не перекрашиваем.
            if render == nil { studio.dark = scheme == .dark }
        }
    }

    private var stageColor: Color { Theme.background }

    private struct StudioDesignRetry { let run: () -> Void }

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

    static func floorImage(_ floor: FinishFloor) -> UIImage? {
        if let own = UserMaterialFiles.image(floor.id) { return own }
        if let cached = textures["floor-" + floor.id] { return cached }
        let image = floor.image
        if let image { textures["floor-" + floor.id] = image }
        return image
    }
}

extension ProStudioView {
    // MARK: Жизненный цикл, публикация для голоса

    private func appear() {
        // Вернулись из прогулки или чертежей: дизайн и предмет с фото, пришедшие за это время, уже сохранены в комнатах.
        let returned = studio.closed
        studio.closed = false
        AppearanceCenter.shared.studio(ObjectIdentifier(studio), open: true)
        if openedProject == nil { openedProject = store.activeProjectID }
        if persist {
            // Экран в этих замыканиях не участвует: студия хранит их и держала бы через него саму себя.
            let store = store, session = session
            studio.onSave = { [weak studio] plan in
                store.savePlan(studio?.withLateScan(plan, stored: store.planInAnyObject(plan.id)) ?? plan)
                studio?.savedTick += 1
            }
            // Удалённая комната сразу уходит из проекта; её файлы стираются при закрытии студии (до этого «Отменить» её вернёт).
            // Снимок комнаты — ещё и в список «стереть после сбоя»: закроет студию система или помощник — файлы не
            // останутся ничьими, а оплаченные рендеры попадут в «Оплаченные» при следующем открытии студии.
            studio.onDelete = { plan in
                store.floorPlans.removeAll { $0.id == plan.id }
                StudioPendingPurge.add(plan, project: store.activeProjectID, session: session)
            }
            studio.onRestore = { StudioPendingPurge.drop($0) }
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
        if returned, persist, !isDemo, studio.pickUpSaved(store.floorPlans) { showDesignDone() }
        // Второе касание пола той же комнаты в 3D — то же меню комнаты у пальца, что на плане.
        studio.onRoomMenu = { room, point in openRoomMenu(room, at: point) }
        // Из «Фото и файлов» с моделью в руках: она встаёт в комнату сама.
        if let model = StudioStart.model {
            StudioStart.model = nil
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: StudioReel.nap(600_000_000))
                StudioCatalogActions.addModel(model, studio: studio)
            }
        }
        findHouse()
        // Открыли сразу на панели (голосом, из другого экрана) — подсказку первого входа не прячем под лист: она будет в следующий раз.
        // В пустой комнате трогать нечего — там вместо подсказки карточка «С чего начать?».
        if firstVisit, startPanel == nil, focusRoom?.furniture.isEmpty == false {
            coach2Seen = true
            coachSeen = true
            coachPending = true
            coachSingle = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: StudioReel.nap(700_000_000))
                // Подсказки — когда 3D уже нарисовано, а не поверх заставки «Строим 3D…» (не дольше 15 с ожидания).
                var waited = 0
                while studio.mode == .inside, !studio.sceneDrawn, waited < 150 {
                    try? await Task.sleep(nanoseconds: StudioReel.nap(100_000_000))
                    waited += 1
                }
                withAnimation(.easeInOut(duration: 0.25)) { studio.coachStep = 0 }
                coachPending = false
            }
        }
        studio.liveHouse = configure == nil ? { openLive() } : nil
        if !returned, startLive || studio.mode == .outside && studio.twinIsSample, openLive(liveCommand.flatMap { $0.isEmpty ? nil : $0 }) { liveFirst = true } else { studio.roomsHeld = false }
        if let startPanel {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: StudioReel.nap(450_000_000))
                studio.panel = startPanel
            }
        }
        if let configure {
            let controller = studio
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: StudioReel.nap(800_000_000))
                configure(controller)
            }
        }
    }

    /// «Снаружи»: у примера — тот же дом, что внутри; у своего проекта — снятый дом объекта, если он есть.
    private func findHouse() {
        guard configure == nil, studio.twinIsSample || studio.twin == nil else { return }
        let studio = studio, object = store.activeProjectID, inBuilding = studio.setting.kind.inBuilding
        Task { @MainActor in
            if isDemo {
                if let house = await StudioHouseSource.demoHouse(), let twin = StudioHouseSource.twin(house, example: true) {
                    studio.attachHouse(twin)
                } else {
                    studio.houseChoice = .sample
                }
                return
            }
            guard persist else { return }
            // Пока спрашиваем сервер, чужой образец вместо своего дома не показываем.
            if StudioHouseSource.link(object) != nil { studio.houseChoice = .asking }
            let answer = await StudioHouseSource.find(object: object, inBuilding: inBuilding && !studio.rooms.isEmpty)
            houseScan = answer.scanID
            if let house = answer.house, let twin = StudioHouseSource.twin(house) {
                studio.attachHouse(twin)
            } else {
                studio.houseChoice = answer.choice
            }
        }
    }

    /// Свой дом ещё считается или сейчас недоступен: чужой образец вместо него не показываем.
    private var houseWaiting: Bool { studio.twinIsSample && !isDemo && [.asking, .preparing, .unreachable].contains(studio.houseChoice) }

    /// Дом примера ещё собирается (доли секунды): другой домик на это время не мелькает.
    private var demoHouseBuilding: Bool { isDemo && studio.twinIsSample && studio.houseChoice == .own && configure == nil }

    private func disappear() {
        studio.closed = true
        // Эти два держат экран, а с ним и студию со всей сценой; вернётся на экран — `appear` поставит их снова.
        studio.onRoomMenu = nil
        studio.liveHouse = nil
        // Поверх — её же прогулка, чертёж или «Электрика и трубы»: студия открыта, просто не видна.
        guard !covered else { return }
        // «Повторить» на карточке ошибки тоже держит экран.
        studio.problem = nil
        AppearanceCenter.shared.studio(ObjectIdentifier(studio), open: false)
        AssistantBus.shared.studioClosed()
        ImportedModels.trim()
        // Меню над предметом и лист товара — только пока студия на экране.
        StudioAnchor.shared.rect = nil
        StudioObjectBus.shared.shopOpen = false
    }

    /// Поверх студии её же экран во весь рост.
    private var covered: Bool { walk != nil || drawingRequest != nil || engineeringOpen || live != nil || cornersShown != nil }

    private func uncover() {
        walk = nil
        drawingRequest = nil
        engineeringOpen = false
        cornersShown = nil
        live = nil
        studio.roomsHeld = false
    }

    // MARK: Живая студия: дом на участке

    /// У дома есть комнаты — сцена соберётся. Снимки экрана и упавшая сцена — без неё.
    private var liveReady: Bool { liveWorks && studio.setting.kind.hasExterior }
    private var liveWorks: Bool { !liveOff && configure == nil && !studio.rooms.isEmpty }

    /// false — показывать нечего или нечем: студия рисует дом сама. Без движения окна: это тот же режим «Снаружи».
    @discardableResult private func openLive(_ command: String? = nil) -> Bool {
        // У квартиры участка нет, а «Рентген» есть.
        let only = command == "xray" && !studio.setting.kind.hasExterior
        guard liveReady || only && liveWorks, live == nil else { return live != nil }
        if sheetDetent != .collapsed { collapseSheet() }
        studio.selection = nil
        let request = LiveHouseRequest(plans: StudioNetworks.objectPlans(plans: studio.plans, rooms: studio.rooms), chosen: studio.chosenProposals,
                                       kind: studio.setting.kind, demo: isDemo || !persist, open: command, only: only)
        withTransaction(Transaction.still) { live = request }
        return true
    }

    private func liveDone(_ exit: LiveHouseExit) {
        let first = liveFirst
        liveFirst = false
        if exit != .back || !first { studio.roomsHeld = false }
        withTransaction(Transaction.still) { live = nil }
        // Полы, поменянные в живой сцене, уже в комнатах.
        if persist, !isDemo { _ = studio.pickUpSaved(store.floorPlans) }
        switch exit {
        case .back:
            if first { close() }
        case .plan:
            setMode(.plan)
        case .room(let id):
            if studio.wholeHouse { studio.exitHouse() }
            if studio.mode != .inside { studio.mode = .inside }
            if let plan = studio.plans.first(where: { $0.id == id }), let level = plan.level, level != studio.level { studio.setLevel(level) }
            if let index = studio.rooms.firstIndex(where: { $0.id == id }) { studio.frameRoom(index) }
        case .engineering:
            Task { @MainActor in
                // Два окна во весь экран разом iOS не показывает.
                try? await Task.sleep(nanoseconds: StudioReel.nap(450_000_000))
                openEngineering(.panel)
            }
        case .failed:
            liveOff = true
            if studio.twin == nil || studio.twinIsSample && !isDemo { studio.enterHouse(.outside) } else { setMode(.outside) }
        }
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

    /// «×»: сначала то, что открыто поверх студии (подсказка, меню комнаты, кадр, «Рендер», поднятый лист), потом — выход.
    /// Пример не сохраняется: если в нём что‑то меняли, сначала спрашиваем.
    private func close() {
        if studio.coachStep != nil { finishCoach(); return }
        if roomMenu != nil { closeRoomMenu(); return }
        if render != nil { closeResult(); return }
        if renderCardOpen { closeRenderCard(); return }
        if studio.panel != nil, wideLayout { withAnimation(.snappy) { studio.panel = nil }; return }
        if sheetDetent != .collapsed { collapseSheet(); return }
        // Правки на других этажах тоже считаются: у каждого этажа своя история «Отменить».
        if !persist || isDemo, studio.hasUndoableEdits { leaveAsk = true; return }
        leave()
    }

    /// Выход из студии — любым путём (крестик, «Выйти» у примера, «Свой проект», «Обойти дом», «Снять комнату»): удалённые комнаты —
    /// насовсем, потом `next` — когда студия уже ушла с экрана.
    private func leave(then next: (() -> Void)? = nil) {
        // Материал с фото уже оплачен: не выбрали, куда положить, — он остаётся в «Отделке».
        if let found {
            self.found = nil
            keepAway(found)
        }
        purgeDeletedRooms()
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
        leave { AppNavigator.shared.go(.scanRoom) }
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
        let tick = studio.savedTick
        withAnimation(.easeOut(duration: 0.2)) { savedShown = true }
        // Кнопки «Сохранить» нет — первое сохранение за открытие студии объясняем словами (не поверх другого ответа).
        if !savedOnce, studio.toast == nil {
            savedOnce = true
            studio.toast = "Сохранено. Дальше всё сохраняется само".tr
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: StudioReel.nap(1_800_000_000))
            if studio.savedTick == tick { withAnimation(.easeIn(duration: 0.3)) { savedShown = false } }
        }
    }

    private func scheduleToastHide(_ text: String?) {
        guard text != nil else { return }
        let tick = toastTick + 1
        toastTick = tick
        Task { @MainActor in
            let seconds = StudioMessageTime.seconds(text ?? "", voiceOver: UIAccessibility.isVoiceOverRunning)
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if toastTick == tick { withAnimation(.easeOut(duration: 0.25)) { studio.toast = nil } }
        }
    }

    /// «+54 900 ₽» рядом с ценой комнаты — на 6 с: успеть прочесть и сравнить со следующим материалом.
    private func showDelta(_ delta: Double) {
        guard abs(delta) >= 1, studio.mode != .outside else { return }
        let tick = deltaTick + 1
        deltaTick = tick
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { deltaChip = delta }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: StudioReel.nap(6_000_000_000))
            if deltaTick == tick { withAnimation(.easeOut(duration: 0.3)) { deltaChip = nil } }
        }
    }

    /// Показать лист после того, как уйдёт панель (два листа сразу iOS не показывает).
    private func afterPanel(_ action: @escaping () -> Void) {
        if studio.panel != nil, !wideLayout {
            studio.panel = nil
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: StudioReel.nap(450_000_000))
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
            if !studio.rooms.isEmpty, !studio.roomsHeld { ProStudioSceneView(studio: studio).overlay { StudioSceneLoadingCover(studio: studio) } }
            if studio.mode == .outside {
                if demoHouseBuilding {
                    StudioBuildingCard()
                } else if let twin = studio.twin, !houseWaiting {
                    StudioTwinStage(twin: twin) { id in
                        guard !renderCardOpen, render == nil else { return }
                        // Свой предмет на участке: снова двигается, список с «Убрать» — рядом.
                        Haptics.selection()
                        setOutTool(.yard)
                        twin.movingObject = id
                    }
                    .id(ObjectIdentifier(twin))
                } else { stageColor }
                // Время и связь белые: на светлом небе без тени их не видно.
                LinearGradient(colors: [Color.black.opacity(0.42), Color.black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 120)
                    .frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false)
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
        let railTop: CGFloat = safeInsets.top + topReserve
        let railBottom: CGFloat = wideLayout ? railTop + StudioChromeMetrics.railHeight(railCount) + 8 : railTop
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
            openListEditor: { room in openListEditor(room) },
            selectionAnchor: { point in coachAnchor = point },
            drop: { key, room, point in StudioCatalogActions.dropOnPlan(key, room: room, at: point, studio: studio) },
            wallPicked: { pick in studio.voiceWall = pick })
        // Подпись «220 × 95 см» у выбранного — лист «Размер».
        actions.openSize = { openObjectSheet(.size) }
        // Второе касание подписи комнаты или удержание на комнате — меню комнаты у пальца.
        actions.roomMenu = { room, point in openRoomMenu(room, at: point) }
        // Вторая сторона общей двери из листа «Тип и цена» — тем же шагом «Отменить», что и первая.
        actions.replaceTwin = { room, plan in studio.replaceTwinPlan(room: room, with: plan) }
        actions.fail = { text in studio.fail(text) }
        // Снятый камерой предмет трогают первый раз — он становится обычной мебелью.
        actions.adopt = { room, point in studio.adoptScanned(room: room, near: point) }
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
        // Вертикальный iPad: над планом пусто — при открытом листе предмета план встаёт выше листа.
        let sheet = wideLayout && showsObjectSheet && screenSize.height > screenSize.width ? objectHeight + safe.bottom + 8 : 0
        return EdgeInsets(top: safe.top + topRows + networksCover + 4, leading: safe.leading + left,
                          bottom: max(sheet, cardTop + (wideLayout ? 8 : 64)), trailing: safe.trailing + (wideLayout ? StudioChromeMetrics.railReserve : 8))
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
        if settingsOpen, !wideLayout { return settingsHeight }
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

    // MARK: Хром: плавающие кнопки поверх сцены (верх слева, рельс справа, «Отменить», нижняя карточка)

    private func chrome(_ geo: GeometryProxy) -> some View {
        ZStack {
            rightColumn(geo)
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
        .animation(.snappy, value: studio.surfacePick)
        .animation(sheetAnimation, value: sheetDetent)
    }

    /// Лист вкладок и лист предмета: плавно, без пружины.
    private var sheetAnimation: Animation? { reduceMotion ? nil : .snappy(duration: 0.32) }

    /// Высота экрана целиком (с полосками сверху и снизу).
    private var screenHeight: CGFloat { screenSize.height + safeInsets.top + safeInsets.bottom }

    /// Лист «на половину»: сверху остаётся почти половина экрана на комнату (рельс на это время уходит).
    private var halfHeight: CGFloat { screenHeight * 0.56 }

    /// Верхняя строка и под ней — плашка Ники, когда она есть: столбик, листы и меню начинаются ниже. План и камера не прыгают.
    private var topReserve: CGFloat { topRows + nikaRoom }

    /// Телефон: сколько сверху занимает карточка «Электрика и трубы» вместе с кнопками над ней.
    private var networksCover: CGFloat {
        guard studio.layers.networks, !wideLayout, studio.mode != .outside, !studio.rooms.isEmpty, networksHeight > 0 else { return 0 }
        return networksHeight + 8 + (placeHeight > 0 ? placeHeight + 8 : 0)
    }

    /// Верхние кнопки: на телефоне две строки — комната и режимы, на iPad одна.
    private var topRows: CGFloat { StudioChromeMetrics.topReserve + (!wideLayout && showsModeSegment ? StudioChromeMetrics.button + 6 : 0) }

    /// Лист «на весь экран»: под верхней строкой и плашкой Ники.
    private var fullHeight: CGFloat { max(halfHeight, screenHeight - safeInsets.top - topReserve) }

    /// Телефон: лист вкладок поднят (половина или весь экран).
    private var sheetExpanded: Bool { !wideLayout && sheetDetent != .collapsed }

    /// iPad: панель слева открыта — вкладка или «Площади и проверка».
    private var leftPanelOpen: Bool { wideLayout && (studio.panel == .info || sheetDetent != .collapsed) }

    private var leftPanelWidth: CGFloat { screenSize.width >= 1000 ? 400 : 360 }

    /// Лист предмета вместо нижней карточки — только когда его открыли («Размер», «Вид и материал», подпись размеров);
    /// просто выбранному предмету хватает меню над ним (на плане — только с «Выбором»: у инструмента своя карточка).
    private var showsObjectSheet: Bool {
        !renderCardOpen && objectBus.sheetOpen && studio.selectedItem != nil && studio.mode != .outside && (studio.mode != .plan || studio.planTool == .select)
    }

    /// iPad: «Свет» — своей карточкой внизу справа: дом, ради которого меняют время суток, остаётся виден.
    private var showsLightCard: Bool { wideLayout && settingsOpen && lightOnly && studio.mode != .plan }

    /// Лист предмета: на телефоне — до половины экрана (столбик справа на это время уходит), на iPad — под столбиком. Что не
    /// влезает, прокручивается.
    private var objectSheetMaxHeight: CGFloat {
        guard wideLayout else { return max(240, halfHeight - safeInsets.bottom) }
        let railBottom = topReserve + StudioChromeMetrics.railHeight(railCount) + 8
        return max(240, screenHeight - safeInsets.top - safeInsets.bottom - railBottom)
    }

    /// Телефон: поверх студии системный лист («Вид», «Площади и проверка») — ползунок под рельсом он закрыл бы наполовину.
    private var systemSheetUp: Bool { !wideLayout && (settingsOpen || studio.panel == .info) }

    /// Края экрана, занятые хромом (координаты всего экрана): сверху «×» и помощник, справа рельс с ползунком,
    /// снизу карточка вкладок, поднятый лист или лист предмета (с клавиатурой), слева панель iPad.
    /// 3D вписывает модель в оставшуюся область.
    private var stageInsetsNow: EdgeInsets {
        let safe = safeInsets
        if renderCardOpen {
            // Рендер: рамка кадра и 3D — между верхней строкой, ползунком (рельсом на iPad) и карточкой.
            let right: CGFloat = wideLayout ? StudioChromeMetrics.railReserve : (renderSliderLength != nil ? Self.renderSliderReserve : 8)
            return EdgeInsets(top: safe.top + topRows + 4, leading: safe.leading + 8,
                              bottom: bottomBlock + safe.bottom + 8, trailing: safe.trailing + right)
        }
        let rail = railVisible && !settingsOpen
        // Панель предмета комнату не двигает: он выбран и, может быть, уже едет под пальцем.
        var bottom = (showsObjectPanel || showsStrip ? max(0, cardTop - safe.bottom) : bottomBlock) + safe.bottom
        // «Вид» — лист снизу: комната встаёт над ним, и время суток видно сразу.
        if settingsOpen, !wideLayout { bottom = max(bottom, settingsHeight) }
        if showsObjectSheet, !wideLayout { bottom = objectHeight + max(safe.bottom, keyboardHeight) }
        return EdgeInsets(top: safe.top + topRows + (sheetExpanded || showsObjectSheet ? 0 : networksCover) + 4,
                          leading: safe.leading + (leftPanelOpen ? leftPanelWidth + 16 : 8),
                          bottom: bottom + 8,
                          trailing: safe.trailing + (rail ? StudioChromeMetrics.railReserve : 8))
    }

    /// Нижняя карточка вкладок: у комнат — всегда, у дома — снаружи; на iPad её место занимает открытая панель слева.
    private var showsTabCard: Bool {
        let hasTabs = studio.mode == .outside ? studio.twin != nil && !houseWaiting : !studio.rooms.isEmpty
        return hasTabs && !showsObjectSheet && !showsObjectPanel && !showsStrip && !leftPanelOpen && !renderCardOpen
    }

    /// Коснулись пола, стены или потолка в 3D: вместо разделов внизу — его материалы.
    private var showsStrip: Bool {
        studio.surfacePick != nil && studio.mode == .inside && studio.selection == nil && render == nil && !sheetExpanded && !leftPanelOpen
            && !renderCardOpen && !settingsOpen && !studio.brush && studio.tool != .measure
    }

    /// Телефон: предмет выбран — внизу его панель вместо разделов (на плане — только с «Выбором»: у инструмента своя карточка).
    private var showsObjectPanel: Bool {
        !wideLayout && studio.selectedItem != nil && studio.mode != .outside && (studio.mode != .plan || studio.planTool == .select)
            && render == nil && !sheetExpanded && !renderCardOpen && !showsObjectSheet
    }

    /// Верх свёрнутой карточки от нижнего края экрана.
    private var cardTop: CGFloat { StudioChromeMetrics.cardBottom(safeBottom: safeInsets.bottom) + cardHeight }

    /// Сколько занято снизу (от нижней границы безопасной зоны): карточка, лист вкладок или лист предмета.
    private var bottomBlock: CGFloat {
        if renderCardOpen { return renderCardHeight + (wideLayout ? 8 : 0) }
        if showsObjectSheet { return objectHeight }
        if showsObjectPanel { return objectPanelHeight }
        if showsStrip { return stripHeight }
        guard showsTabCard else { return 0 }
        if sheetExpanded { return max(0, (sheetDetent == .full ? fullHeight : halfHeight) - safeInsets.bottom) }
        return max(0, cardTop - safeInsets.bottom)
    }

    /// Снизу слева: на iPad лист предмета стоит справа, слева ничего не мешает.
    private var leftBottomBlock: CGFloat { wideLayout && (showsObjectSheet || renderCardOpen) ? 0 : bottomBlock }

    /// «Отменить / Вернуть»: появляется после первой правки, стоит и над листом на половину; прячется только на весь экран.
    private var showsUndo: Bool {
        wideLayout && (studio.canUndo || studio.canRedo) && studio.mode != .outside && !studio.rooms.isEmpty && !(sheetExpanded && sheetDetent == .full) && !renderCardOpen
    }

    /// Тост — снизу, когда лист поднят на весь экран: сверху он закрыл бы ручку и вкладки листа.
    private var toastAtBottom: Bool { sheetExpanded && sheetDetent == .full }

    private var showsObjectMenu: Bool {
        wideLayout && studio.selection != nil && studio.mode != .outside && render == nil && !sheetExpanded && !renderCardOpen
    }

    // MARK: Рендер: раскладка карточки «Снимок этого вида»

    /// Телефон в рендере: рельса нет (на iPad рельс остаётся); сверху, как всегда, «×», «2D | 3D | Снаружи» и помощник.
    private var renderModeTopRow: Bool { renderCardOpen && !wideLayout && render == nil }

    /// Полоса справа под ползунок высоты камеры в рендере: 44 pt и поля.
    private static let renderSliderReserve: CGFloat = StudioHeightSlider.width + 10 + 8

    /// Ползунок «Сверху … Глаза» в рендере на телефоне: под верхней строкой, до карточки (не длиннее 380 pt);
    /// nil — не нужен (план, «Весь дом» снаружи) или не помещается.
    private var renderSliderLength: CGFloat? {
        guard renderModeTopRow, studio.mode == .inside, !studio.rooms.isEmpty,
              !(studio.wholeHouse && studio.housePreset == .outside) else { return nil }
        let free = screenSize.height - topReserve - 8 - renderCardHeight - 16
        return free >= 150 ? min(380, free) : nil
    }

    /// «План | 3D | Внутри | Снаружи»: «Внутри» — глазами человека (на iPad для этого ползунок высоты), «Снаружи» — у дома.
    private var modeSegmentItems: [StudioModeSegment.Item] {
        // «План» в каталоге строк — ещё и план денег: по‑испански и по‑китайски это другое слово, там берём «Чертёж».
        let plan = ["ru", "en"].contains { AppLanguage.code.hasPrefix($0) } ? "План" : "Чертёж"
        var items = [StudioModeSegment.Item(id: "2d", title: plan, label: "2D‑план"),
                     StudioModeSegment.Item(id: "3d", title: "3D", label: "Показать в 3D")]
        if !wideLayout { items.append(StudioModeSegment.Item(id: "eyes", title: "Внутри", label: "Как будто вы в комнате")) }
        if studio.hasOutside {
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
        finishFromPlan = false
        switch id {
        case "2d":
            closeRenderCard()
            setMode(.plan)
        case "outside": setMode(.outside)
        case "eyes": lookInside()
        default:
            // Из «Внутри» — снова макет сверху.
            if studio.mode == .inside, studio.cameraRig.heightFraction < 0.12 { studio.frameRoom(studio.focus) }
            setMode(.inside)
        }
    }

    /// «Внутри»: камера опускается к глазам в комнате, которая сейчас открыта.
    private func lookInside() {
        if studio.wholeHouse, studio.housePreset == .outside || studio.housePreset == .cutaway { studio.setHousePreset(.inside) }
        let wait: UInt64 = studio.mode == .inside ? 0 : 450_000_000
        setMode(.inside)
        let rig = studio.cameraRig
        Task { @MainActor in
            if wait > 0 { try? await Task.sleep(nanoseconds: StudioReel.nap(wait)) }
            guard studio.mode == .inside else { return }
            rig.finishHeightChange()
            // Встаём, откуда видно комнату; места нет — просто опускаемся там, где камера.
            if !studio.standInside() { rig.setHeightFraction(0, animated: true) }
            rig.finishHeightChange()
        }
    }

    /// Где может стоять меню предмета: не под верхними кнопками, рельсом, панелью слева и листом.
    private var objectMenuLimits: EdgeInsets {
        var top: CGFloat = topReserve
        if placeHeight > 0 { top += placeHeight + 8 }
        if statusHeight > 0 { top += statusHeight + 8 }
        return EdgeInsets(top: top, leading: leftPanelOpen ? leftPanelWidth + 16 : 8,
                          bottom: bottomBlock + 8, trailing: railVisible ? StudioChromeMetrics.railReserve : 8)
    }

    // MARK: Слева сверху: «×», «Скажите, что сделать», подсказки

    private var topLeft: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                if wideLayout { wideTop } else { slimTop }
                // Ника стала плашкой — встаёт сюда, остальное опускается под неё.
                NikaRoom()
            }
            VStack(alignment: .leading, spacing: 8) {
                if showsPlaceChip {
                    placeChip.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { placeHeight = $0 }
                        .onDisappear { placeHeight = 0 }
                }
                if let problem = studio.problem, !toastAtBottom { problemCard(problem) }
                if let job = renderJobShown, render == nil {
                    StudioRenderProgress(job: job) { stopRender() }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if render == nil {
                    statusChips.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { statusHeight = $0 }
                        .onDisappear { statusHeight = 0 }
                }
                if showsCameraHint, !renderCardOpen, render == nil { StudioCameraHint() }
                if let undoNote, !toastAtBottom {
                    StudioUndoToast(text: undoNote, undo: { undoFromNote() }, hide: { hideUndoNote() })
                        .frame(maxWidth: .infinity)
                } else if let toast = studio.toast, !toastAtBottom {
                    StudioToastView(text: toast) { withAnimation { studio.toast = nil } }
                        .frame(maxWidth: .infinity)
                }
                if render == nil, !renderCardOpen {
                    if studio.mode == .outside, houseWaiting { houseWaitingCard }
                    else if studio.rooms.isEmpty, !studio.twinIsSample || isDemo { houseOnlyBanner }
                    else if studio.mode == .outside, studio.twinIsSample, !isDemo { sampleBanner }
                    if studio.brush { brushCapsule }
                    if studio.mode == .inside, studio.tool == .measure, !studio.rooms.isEmpty { StudioMeasureBar(studio: studio) }
                    if studio.layers.networks, studio.mode != .outside, !studio.rooms.isEmpty, !sheetExpanded {
                        StudioNetworksCard(studio: studio, open: { checks in openEngineering(checks ? .lint : .panel) })
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { networksHeight = $0 }
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if !toastAtBottom {
                        if let plainDesign { plainDesignCard(plainDesign) }
                        if let found { foundCard(found) }
                    }
                }
            }
            .padding(.leading, leftPanelOpen ? leftPanelWidth + 4 : 0)
            // Справа под верхней строкой — столбик, а в рендере на телефоне — ползунок высоты камеры.
            .padding(.trailing, underTopTrailing)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var closeButton: some View {
        CircleGlassButton("xmark", label: "Закрыть студию") { close() }
            .overlay(alignment: .bottomTrailing) { if savedShown { savedMark } }
            .accessibilityValue(savedShown ? Text("Сохранено") : Text(verbatim: ""))
    }

    /// iPad: «×», режимы и место шара Ники одной строкой.
    private var wideTop: some View {
        HStack(spacing: 8) {
            closeButton
            if showsModeSegment {
                StudioModeSegment(items: modeSegmentItems, selected: modeSegmentSelected) { pickModeSegment($0) }
                    .frame(maxWidth: segmentMaxWidth)
            }
            NikaOrbSlot(size: StudioChromeMetrics.button).studioCoachTarget(3)
            Spacer(minLength: 0)
        }
    }

    /// Телефон: комната и «Ещё», под ними режимы между «Отменить» и «Вернуть».
    private var slimTop: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                closeButton.frame(width: StudioChromeMetrics.button)
                Spacer(minLength: 0)
                if render == nil, !studio.rooms.isEmpty { placeMenu }
                Spacer(minLength: 0)
                CircleGlassButton("ellipsis", label: "Ещё") { openMore() }.frame(width: StudioChromeMetrics.button).opacity(render == nil ? 1 : 0).disabled(render != nil)
            }
            .frame(minHeight: StudioChromeMetrics.button)
            if showsModeSegment {
                HStack(spacing: 8) {
                    step("arrow.uturn.backward", "Отменить", on: studio.canUndo) { studio.undo() }
                    Spacer(minLength: 0)
                    StudioLiveModes(rig: studio.cameraRig, items: modeSegmentItems, selected: modeSegmentSelected) { pickModeSegment($0) }.studioCoachTarget(2)
                    Spacer(minLength: 0)
                    step("arrow.uturn.forward", "Вернуть", on: studio.canRedo) { studio.redo() }
                }
            }
        }
    }

    @ViewBuilder private func step(_ symbol: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        CircleGlassButton(symbol, label: label, action: action)
            .frame(width: StudioChromeMetrics.button)
            .disabled(!on).opacity(studio.mode == .outside || renderCardOpen ? 0 : on ? 1 : 0.38)
    }

    private var underTopTrailing: CGFloat {
        if renderModeTopRow { return Self.renderSliderReserve - 12 }
        return railVisible ? StudioChromeMetrics.railReserve - 12 : 0
    }

    /// «Сохранено» — галочкой на «×»: пару секунд после правки.
    private var savedMark: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 15, weight: .semibold))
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
        if let problem = studio.problem {
            problemCard(problem)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        } else if let undoNote {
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
    /// · Смотреть», «Дизайн готов · Сделать рендер»), «Стены закреплены · Открепить» (на плане), «Мебель скрыта · Показать».
    /// Касание снимает состояние или делает следующий шаг.
    @ViewBuilder private var statusChips: some View {
        let lock = prefs.lockWalls && studio.mode == .plan && !studio.rooms.isEmpty
        let hidden = studio.furnitureHiddenByPrefs && studio.mode != .outside && !studio.rooms.isEmpty
        let ready = renderPending != nil
        let designed = designDone && !designing
        let working = designing || exporting != nil || recognizing || studio.houseBuilding || cornersText != nil
        // Лист на весь экран встаёт сразу под «×» — плашки его не закрывают.
        if lock || hidden || ready || designed || working, !toastAtBottom {
            VStack(alignment: .leading, spacing: 6) {
                if designing {
                    StudioStatusChip(icon: "wand.and.stars", text: "ИИ‑дизайнер работает · около минуты", busy: true) {}
                }
                if recognizing {
                    StudioStatusChip(icon: "camera.viewfinder", text: "ИИ смотрит на фото…", action: "Отмена", busy: true) { cancelRecognize() }
                }
                if studio.houseBuilding { StudioStatusChip(icon: "house", text: "Собираем весь дом…", busy: true) {} }
                if let exporting {
                    StudioStatusChip(icon: "arrow.down.doc", text: exporting, busy: true) {}
                }
                if let cornersText, let mine = cornersOf {
                    StudioStatusChip(icon: "camera", text: cornersText, action: "Остановить", busy: true) { RoomRenderJobs.shared.stop(mine.proposal); cornersOf = nil }
                }
                if ready {
                    StudioStatusChip(icon: "photo", text: "Рендер готов", action: "Смотреть") { showPendingRender() }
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
                              demoKind: studio.setting.kind, startTab: engineeringTab, startExpanded: true,
                              onClose: { engineeringOpen = false })
        }
        .environmentObject(store)
    }

    private func openEngineering(_ tab: EngineeringTab) {
        afterPanel {
            engineeringTab = tab
            engineeringOpen = true
        }
    }

    // MARK: Где вы: проект, этаж и комната — касание открывает выбор

    private var showsPlaceChip: Bool { render == nil && !renderCardOpen && !sheetExpanded && (wideLayout || !settingsOpen && !showsObjectSheet) && !studio.rooms.isEmpty }

    /// «Этаж 2 · Гостиная ⌄». У примера рядом — «Начать свой»: видно, что это пример и как выйти из него в свой проект.
    @ViewBuilder private var placeChip: some View {
        if wideLayout { widePlace } else { HStack(spacing: 8) { cutButton; ownProjectButton }.frame(maxWidth: .infinity) }
    }

    private var widePlace: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { placeMenu; cutButton; ownProjectButton }
            VStack(alignment: .leading, spacing: 8) {
                placeMenu
                HStack(spacing: 8) { cutButton; ownProjectButton }
            }
        }
    }

    /// «В разрезе» — отдельной кнопкой у «Дома с улицы»: сам дом не раскрывается; ещё раз — снова с улицы.
    @ViewBuilder private var cutButton: some View {
        if studio.mode == .inside, studio.wholeHouse, studio.setting.kind.hasExterior {
            let on = studio.housePreset == .cutaway
            Button {
                Haptics.selection()
                withAnimation(modeAnimation) { studio.setHousePreset(on ? .outside : .cutaway) }
            } label: {
                Text("В разрезе").maketFont(15, .semibold, relativeTo: .subheadline)
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .maketChoice(on)
                    .fixedSize()
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    @ViewBuilder private var ownProjectButton: some View {
        if isDemo {
            // Рядом открыта смета со своей жёлтой кнопкой.
            let quiet = leftPanelOpen && sheetTab == .estimate
            Button { Haptics.tap(); startOwnProject() } label: {
                Text("Начать свой").maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(quiet ? Theme.ink : Theme.onAccent)
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(quiet ? Theme.bar : Theme.fill, in: MaketPlate())
                    .fixedSize()
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
        }
    }

    private var placeMenu: some View {
        Menu { placeItems } label: {
            HStack(spacing: 6) {
                // Не влезло — сначала без «Пример», потом без этажа: комната видна всегда целиком.
                ViewThatFits(in: .horizontal) {
                    placeName(placeParts.joined(separator: " · "))
                    if placeParts.count > 2 { placeName(placeParts.dropFirst().joined(separator: " · ")) }
                    placeName(placeParts.last ?? "").truncationMode(.middle)
                }
                if !wideLayout, studio.mode != .outside, !studio.wholeHouse || studio.mode == .plan, let area = focusRoom?.plan.netFloorArea {
                    Text(verbatim: Units.area(area, digits: 1)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                }
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, wideLayout ? 14 : 18).frame(minHeight: wideLayout ? 44 : StudioChromeMetrics.button)
            .glassSurface(in: MaketPlate())
            .contentShape(MaketPlate())
        }
        .accessibilityLabel(Text(placeTitle))
        .accessibilityHint(Text("Этаж, комната или весь дом"))
    }

    private func placeName(_ text: String) -> some View {
        Text(verbatim: text).maketFont(wideLayout ? 15 : 16, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).lineLimit(1)
    }

    private var placeTitle: String { placeParts.joined(separator: " · ") }

    private var placeParts: [String] {
        var parts: [String] = isDemo ? ["Пример".tr] : []
        if studio.mode == .outside {
            parts.append(isDemo ? "Дом в соснах".tr : headerTitle.tr)
            return parts
        }
        if studio.mode == .inside, studio.wholeHouse, studio.housePreset == .outside || studio.housePreset == .cutaway {
            parts.append(studio.housePreset.title(exterior: studio.setting.kind.hasExterior).tr)
            return parts
        }
        if studio.levels.count > 1 {
            parts.append(String(format: "Этаж %lld".tr, (studio.levels.firstIndex(of: studio.level) ?? 0) + 1))
        }
        if studio.rooms.count > 1, let room = focusRoom { parts.append(room.plan.name.tr) }
        if parts.isEmpty || (!isDemo && studio.levels.count < 2 && studio.rooms.count < 2) { parts = [studio.title.tr] }
        return parts
    }

    @ViewBuilder private var placeItems: some View {
        Section(isDemo ? "Дом в соснах".tr : headerTitle.tr) {
            if studio.levels.count > 1 {
                Picker(selection: levelBinding) {
                    ForEach(Array(studio.levels.enumerated()), id: \.element) { index, level in
                        Text(String(format: "Этаж %lld".tr, index + 1)).tag(level)
                    }
                } label: {
                    Text("Какой этаж открыть")
                }
                .pickerStyle(.inline)
            }
        }
        if studio.hasHouse {
            let exterior = studio.setting.kind.hasExterior
            Section {
                ForEach(StudioHousePreset.whole(exterior: exterior)) { preset in
                    Button {
                        finishFromPlan = false
                        withAnimation(modeAnimation) { studio.setHousePreset(preset) }
                    } label: { Label(LocalizedStringKey(preset.title(exterior: exterior)), systemImage: preset.icon(exterior: exterior)) }
                }
                if studio.wholeHouse, studio.levels.count < 2 {
                    Button { withAnimation(modeAnimation) { studio.exitHouse() } } label: { Label("Только комнаты", systemImage: "cube") }
                }
            }
        }
        if studio.rooms.count > 1 {
            Picker(selection: Binding(get: { studio.focus }, set: { focusOn($0) })) {
                ForEach(Array(studio.rooms.enumerated()), id: \.element.id) { index, room in
                    Text(room.plan.name.tr).tag(index)
                }
            } label: {
                Text("Комнаты")
            }
            .pickerStyle(.inline)
        }
    }

    // MARK: Карточки, которые сами не уходят

    private func problemCard(_ problem: StudioProblem) -> some View {
        StudioCard(icon: "exclamationmark.triangle.fill", title: "Не получилось", text: problem.text, danger: true,
                   close: { withAnimation(.snappy) { studio.problem = nil } }) {
            if let retry = problem.retry {
                VStack(spacing: 8) {
                    StudioCardButton(title: problem.retryTitle, icon: "arrow.clockwise", primary: true) {
                        studio.problem = nil
                        retry()
                    }
                    if let other = problem.other {
                        StudioCardButton(title: other.title) {
                            studio.problem = nil
                            other.run()
                        }
                    }
                }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Дизайн без ИИ: честно говорим и предлагаем повторить.
    private func plainDesignCard(_ retry: StudioDesignRetry) -> some View {
        StudioCard(icon: "wand.and.stars", title: "Простой вариант готов", text: "Его собрал сам iPhone, без ИИ. Кредиты не списаны.",
                   close: { withAnimation(.snappy) { plainDesign = nil } }) {
            VStack(spacing: 8) {
                StudioCardButton(title: designPriceTitle, icon: "wand.and.stars", primary: true) {
                    plainDesign = nil
                    retry.run()
                }
                StudioCardButton(title: "Оставить этот") { withAnimation(.snappy) { plainDesign = nil } }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Пустая комната: два понятных начала вместо голого пола.
    private var showsEmptyCard: Bool {
        guard studio.mode != .outside, !sheetExpanded, !renderCardOpen, render == nil, !designing, !recognizing, studio.coachStep == nil,
              studio.problem == nil, plainDesign == nil, found == nil, !studio.furnitureHiddenByPrefs, studio.selection == nil,
              !(studio.wholeHouse && studio.mode == .inside), studio.mode != .plan || studio.planTool == .select, studio.tool == .select,
              let room = focusRoom, !emptyClosed.contains(room.id) else { return false }
        return studio.rooms.allSatisfy { $0.furniture.isEmpty && $0.plan.objects.isEmpty }
    }

    private var emptyCard: some View {
        StudioCard(icon: "sofa", title: "Комната пустая. С чего начать?", close: { closeEmptyCard() }) {
            VStack(spacing: 8) {
                StudioCardButton(title: designPriceTitle, icon: "wand.and.stars", primary: true) { openDesign() }
                StudioCardButton(title: "Поставить мебель самому", icon: "sofa") { openTab(.furniture) }
            }
        }
    }

    /// «Дизайн от ИИ · 1 кредит»: цена — до запуска; оплата выключена — без цены.
    private var designPriceTitle: String { priced("Дизайн от ИИ") }

    /// Сколько стоит дизайн комнаты; nil — оплата выключена или цена ещё не пришла.
    private var designCredits: Int? {
        billing.price(.roomDesign).credits
    }

    private func priced(_ title: String) -> String {
        designCredits.map { title.tr + " · " + CreditsText.count($0) } ?? title.tr
    }

    /// Запуск платной работы: цена с кнопки — потолок, комната — в «На что ушли кредиты».
    private func paidLaunch(_ work: AIWork, price: AIPrice, room: FloorPlan?, key: String? = nil) -> AILaunch {
        let place = AIPlace(title: room?.name ?? studio.title, planID: room?.id, objectID: openedProject)
        return AILaunch(work, price: price, place: place, key: key ?? UUID().uuidString)
    }

    private func closeEmptyCard() {
        withAnimation(.snappy) { emptyClosed.formUnion(studio.rooms.map(\.id)) }
    }

    /// Свой дом ещё не показать: считаем обмер или нет связи.
    @ViewBuilder private var houseWaitingCard: some View {
        if studio.houseChoice == .asking {
            StudioStatusChip(icon: "house", text: "Открываем ваш дом…", busy: true) {}
        } else {
            houseStateCard(preparing: studio.houseChoice == .preparing)
        }
    }

    private func houseStateCard(preparing: Bool) -> some View {
        StudioCard(icon: preparing ? "clock" : "wifi.slash", title: preparing ? "Ваш дом ещё считается" : "Не получилось открыть ваш дом",
                          text: preparing ? "Размеры по видео готовятся. Пришлём уведомление — и дом появится здесь." : "Проверьте интернет: размеры дома хранятся на сервере.", close: nil) {
            VStack(spacing: 8) {
                if !preparing { StudioCardButton(title: "Повторить", icon: "arrow.clockwise", primary: true) { findHouse() } }
                if let houseScan {
                    StudioCardButton(title: "Страница дома", icon: "house", primary: preparing) { leave { AppNavigator.shared.go(.house(houseScan)) } }
                }
            }
        }
    }

    /// Кисть отделки: чем красим и куда касаться.
    private var brushCapsule: some View {
        HStack(spacing: 10) {
            Image(systemName: "paintbrush.pointed.fill").foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text(brushText).maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Button("Готово") { Haptics.tap(); studio.brush = false }
                .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassSurface(in: MaketPlate())
    }

    private var brushText: String {
        let surface = studio.surfaceName(studio.finishSurface).tr
        let where_ = (studio.mode == .plan ? "коснитесь комнаты" : "коснитесь пола или стены").tr
        if let name = studio.lastFinishName(studio.finishSurface) { return "Кисть".tr + ": " + name.tr + " — " + where_ }
        return "Кисть".tr + ": " + surface + " — " + "сначала выберите материал в «Отделке»".tr
    }

    // MARK: Справа: рельс и высота камеры («Свет и ракурс» — капсулой слева внизу и в «Ещё»)

    /// Место справа под рельс: от верха до карточки или листа с отступом.
    private func railRoom(_ height: CGFloat) -> CGFloat { height - topReserve - bottomBlock - 10 }

    /// Рельс виден, пока лист (вкладок или предмета) не поднят: над листом — только комната.
    private var railVisible: Bool {
        // На телефоне действия — внизу и у правого края (`floats`).
        wideLayout && (renderCardOpen || render == nil)
    }

    /// Колонка справа: рельс и под ним высота камеры (под системным листом ползунок прячется: лист закрыл бы его наполовину).
    private func rightColumn(_ geo: GeometryProxy) -> some View {
        let room = railRoom(geo.size.height)
        let full = StudioChromeMetrics.railHeight(railCount)
        let railHeight = min(full, room)
        let showsRail = railVisible
        let button = StudioChromeMetrics.button
        let free = room - (showsUndo ? button + 10 : 0) - railHeight - 8
        let underRail = showsRail && !sheetExpanded && !systemSheetUp && !renderCardOpen && !showsEmptyCard
        // Высота камеры — где камера может опуститься к глазам («Весь дом» снаружи — нет). В рендере на iPad — под рельсом.
        let wantsSlider = (underRail || (renderCardOpen && showsRail)) && studio.mode == .inside && !studio.rooms.isEmpty
            && !(studio.wholeHouse && studio.housePreset == .outside)
        let sliderLength = min(380, free)
        let showsSlider = wantsSlider && sliderLength >= 150
        let scroll: CGFloat? = room < full ? max(room, StudioChromeMetrics.railHeight(3)) : nil
        return VStack(spacing: 0) {
            // Рендер на телефоне: рельса нет — ползунок высоты сразу под верхней строкой, до карточки.
            if let length = renderSliderLength {
                StudioHeightSlider(rig: studio.cameraRig, length: length)
                    .padding(.top, 4)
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
        // Под верхней строкой: «×», режимы и шар занимают всю ширину.
        .padding(.top, topReserve)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    /// Ячеек на рельсе: у комнат — четыре, у дома без комнат — две («Рендер» и «Ещё»).
    private var railCount: Int { studio.rooms.isEmpty ? 2 : 4 }

    /// Рельс сверху вниз: «Дизайн», «Рендер», «Прогулка», «Ещё». Этаж и комната — под верхней строкой, смета — внизу,
    /// режимы «2D | 3D | Снаружи» — в верхней строке.
    private func rail(scrollHeight: CGFloat?) -> some View {
        StudioRail(scrollHeight: scrollHeight) {
            if !studio.rooms.isEmpty { designCell }
            StudioRailButton(symbol: "camera", caption: "Рендер", enabled: !studio.rooms.isEmpty || (studio.twin != nil && !houseWaiting)) { openRenderCard() }
            if !studio.rooms.isEmpty {
                Menu { walkMenuItems } label: { StudioRailIcon(symbol: "figure.walk", caption: "Прогулка") }
                    .accessibilityLabel(Text("Прогулка"))
            }
            StudioRailButton(symbol: "ellipsis", caption: "Ещё") { openMore() }
        }
        .studioCoachTarget(2)
    }

    private func openMore() {
        if sheetDetent != .collapsed { collapseSheet() }
        afterPanel { moreOpen = true }
    }

    /// ИИ делает дизайн: отсюда — любой комнаты, со страницы комнаты — той, что сейчас открыта.
    private var designing: Bool { designBusy || focusRoom.map { roomJobs.contains($0.id) } == true }

    /// «Дизайн»: ИИ‑дизайнер комнаты в фокусе; пока он работает — крутилка и «Готовит…».
    private var designCell: some View {
        StudioRailButton(symbol: "wand.and.stars", caption: designing ? "Готовит…" : "Дизайн",
                         label: designing ? "ИИ‑дизайнер работает…" : "ИИ‑дизайн комнаты",
                         tint: Theme.accent, enabled: !designing, busy: designing) { openDesign() }
    }

    // MARK: Снизу: пустая комната, «Отменить / Вернуть», лист предмета, карточка вкладок

    /// Над карточкой: «Отменить / Вернуть» справа (не влезает под рельс — левее рельса), в пустой комнате — «С чего начать?».
    private func bottomControls(_ geo: GeometryProxy) -> some View {
        let undoTop = geo.size.height - bottomBlock - 10 - StudioChromeMetrics.button
        let railBottom = topReserve + StudioChromeMetrics.railHeight(railCount) + 8
        let undoTrailing: CGFloat = railVisible && undoTop < railBottom ? StudioChromeMetrics.railReserve : 10
        let undoRow: CGFloat = showsUndo ? StudioChromeMetrics.button + 10 : 0
        return ZStack {
            if showsFloats { floats.padding(.bottom, bottomBlock + 12).transition(.opacity) }
            if showsLivePrice {
                priceChip.padding(.leading, 12).padding(.bottom, bottomBlock + 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .transition(.opacity)
            }
            if showsEmptyCard {
                emptyCard
                    .padding(.leading, leftPanelOpen ? leftPanelWidth + 16 : 12)
                    .padding(.trailing, 12)
                    .padding(.bottom, bottomBlock + 10 + undoRow)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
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

    // MARK: Телефон: «Рентген», «Прогулка», цена и шар над нижней карточкой

    private var showsFloats: Bool {
        !(StudioReel.on && studio.mode == .plan && studio.planTool != .select) && !wideLayout && !studio.rooms.isEmpty && !sheetExpanded && !renderCardOpen && render == nil && !showsObjectSheet && !showsEmptyCard && !settingsOpen
    }

    /// Над поднятым листом «Мебель» и «Отделка» цена тоже на виду: поменяли — сразу видно, на сколько дороже.
    private var showsLivePrice: Bool {
        !wideLayout && studio.mode == .inside && sheetExpanded && sheetDetent == .half && sheetTab != .estimate && render == nil && !settingsOpen
            && studio.estimate.total >= 1
    }

    private var floats: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if !showsObjectPanel {
                if studio.mode == .plan { planChips } else if studio.mode == .inside, studio.estimate.total >= 1 { priceChip }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                if !showsObjectPanel, !showsStrip, studio.mode != .plan {
                    if studio.mode == .inside {
                        Button { Haptics.tap(); if studio.layers.networks { studio.layers.networks = false } else { showNetworks() } } label: {
                            StudioFloatFace(symbol: "bolt.fill", title: "Рентген", on: studio.layers.networks)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.94))
                        .accessibilityLabel(Text("Электрика и трубы"))
                    } else {
                        Button { Haptics.tap(); openRenderCard() } label: { StudioFloatFace(symbol: "camera", title: "Фото") }.buttonStyle(PressScaleStyle(scale: 0.94))
                    }
                    Menu { walkMenuItems } label: { StudioFloatFace(symbol: "figure.walk", title: "Прогулка") }
                        .accessibilityLabel(Text("Прогулка"))
                }
                NikaOrbSlot(size: 62).studioCoachTarget(3)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// «517 тыс. ₽ · +45 400 ₽ ›»: сколько выйдет и на сколько изменила последняя правка.
    private var priceChip: some View {
        Button { Haptics.tap(); openTab(.estimate) } label: {
            HStack(spacing: 6) {
                // Крупный шрифт: «+ мебель» — второй строкой, рядом они рвали и цену, и слова.
                let lines = typeSize.isBig ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 6))
                lines {
                    Text(verbatim: StudioRailMoney.compact(studio.estimate.repair) + " ₽").maketFont(17, .semibold, relativeTo: .headline).monospacedDigit().foregroundStyle(Theme.ink)
                    if let deltaChip {
                        Text(verbatim: StudioMoney.delta(deltaChip)).maketFont(15, .semibold, relativeTo: .subheadline).monospacedDigit()
                            .foregroundStyle(deltaChip > 0 ? Theme.danger : Theme.success)
                            .transition(.opacity.combined(with: .move(edge: .leading)))
                    } else if let furniturePrice {
                        Text(verbatim: furniturePrice).maketFont(15, .regular, relativeTo: .subheadline).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 18).padding(.vertical, typeSize.isBig ? 6 : 0).frame(minHeight: 48)
            .onDarkBar()
            .background(Theme.bar, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .contentTransition(.numericText())
        .accessibilityLabel(Text("Смета"))
        .accessibilityValue(Text(verbatim: [StudioMoney.full(studio.estimate.repair), furniturePrice, deltaChip.map(StudioMoney.delta)].compactMap { $0 }.joined(separator: ", ")))
    }

    /// «+ мебель 201 тыс»: ремонт и мебель — разные суммы; nil — мебели нет.
    private var furniturePrice: String? {
        let sum = studio.estimate.furniture
        return sum >= 1 ? String(format: "+ мебель %@".tr, StudioRailMoney.compact(sum)) : nil
    }

    /// План: комнаты, стены и проёмы — над нижней карточкой.
    private var planChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if studio.estimate.total >= 1 { priceChip }
                planChip("Комнаты", "square.split.bottomrightquarter") { openTab(.rooms) }
                planChip("Стены, окна и двери", "door.left.hand.open") { openTab(.walls) }
                planChip("Электрика и трубы", "bolt", on: studio.layers.networks) { if studio.layers.networks { studio.layers.networks = false } else { showNetworks() } }
                planChip("Рулетка", "ruler") { startMeasure() }
            }
        }
        .scrollClipDisabled()
    }

    private func planChip(_ title: String, _ symbol: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.subheadline.weight(.medium)).foregroundStyle(on ? Theme.onChosen : Theme.accent)
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(on ? Theme.onChosen : Theme.ink).lineLimit(1)
            }
            .padding(.horizontal, 15).frame(minHeight: 46)
            .background(on ? Theme.chosen : Theme.bar, in: Capsule())
            .onDarkBar()
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }

    /// Низ: лист выбранного предмета или карточка вкладок (на телефоне поднимается листом на половину и весь экран).
    @ViewBuilder private var bottomArea: some View {
        if renderCardOpen {
            // «Рендер этого вида»: на телефоне — карточка внизу под живым 3D, на iPad — плавает справа внизу.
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
        } else if showsLightCard {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                StudioLightSheet(studio: studio) { withAnimation(.snappy) { settingsOpen = false } }
                    .frame(width: 420)
                    .padding(.trailing, 8).padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if showsObjectPanel {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                StudioObjectPanel(studio: studio) { withAnimation(.snappy) { studio.selection = nil } }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { objectPanelHeight = $0 }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if showsStrip, let pick = studio.surfacePick {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                StudioSurfaceStrip(studio: studio, pick: pick, all: { openTab(.finish) }, room: { openRoomMenu(pick.room, at: nil) }) {
                    withAnimation(.snappy) { studio.surfacePick = nil }
                }
                .frame(maxWidth: wideLayout ? 620 : .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stripHeight = $0 }
            }
            .frame(maxWidth: .infinity)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if showsTabCard {
            VStack(spacing: 0) {
                Spacer(minLength: topReserve)
                StudioBottomSheet(tabs: tabItems, selected: selectedTabID, title: slimTitle, detent: wideLayout ? .collapsed : sheetDetent,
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

    /// iPad: панель слева — «Площади и проверка» или вкладка нижней карточки (строка вкладок — сверху панели).
    @ViewBuilder private var leftPanel: some View {
        if wideLayout, let panel = studio.panel, panel == .info {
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
                        Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.inkSecondary)
                            .frame(width: 44, height: 44).quietPlate(in: Circle())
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

    // MARK: Вкладки: «Комнаты · Стены · Мебель · Отделка · Смета»; снаружи — «Фасад · Кровля · Окна · Участок · Солнце»

    /// Забор — на «Участке»: рядом с деревьями, дорожками и беседкой.
    private static let outsideTabs: [ProStudioController.OutTool] = [.facade, .roof, .windows, .yard, .sun]

    private var tabItems: [StudioTabItem] {
        if studio.mode == .outside {
            return Self.outsideTabs.map { StudioTabItem(id: $0.rawValue, title: $0.title, icon: $0.icon) }
        }
        if !wideLayout {
            // Телефон: пять дел, которые делают с комнатой; комнаты — в названии сверху, стены — на «Плане», смета — ценой слева.
            return [StudioTabItem(id: StudioSheetTab.furniture.rawValue, title: "Мебель", icon: "sofa"),
                    StudioTabItem(id: StudioSheetTab.finish.rawValue, title: "Отделка", icon: "drop"),
                    StudioTabItem(id: Self.lightTab, title: "Свет", icon: "sun.max"),
                    StudioTabItem(id: Self.designTab, title: designing ? "Готовит…" : "Дизайн", icon: "wand.and.stars", label: "ИИ‑дизайн комнаты"),
                    StudioTabItem(id: Self.photoTab, title: "Фото", icon: "camera", label: "Рендер")]
        }
        return StudioSheetTab.allCases.map { tab in
            // «Смета» показывает сумму, после правки — на сколько она изменилась.
            let total = studio.estimate.repair
            let value = tab == .estimate && total >= 1 ? deltaChip.map(StudioMoney.delta) ?? StudioRailMoney.compact(total) : nil
            return StudioTabItem(id: tab.rawValue, title: tab.title, icon: tab.icon, value: value)
        }
    }

    private static let lightTab = "light", designTab = "design", photoTab = "photo"

    /// Название раздела на поднятом листе телефона; снаружи дома остаются вкладки.
    private var slimTitle: String? { wideLayout || studio.mode == .outside ? nil : (sheetTab ?? lastTab ?? .furniture).title.tr }

    /// Выбранная вкладка листа (свёрнутая карточка выбора не показывает; лист под пальцем — подготовленную вкладку).
    private var selectedTabID: String? {
        studio.mode == .outside ? (studio.outTool == .fence ? .yard : studio.outTool).rawValue : sheetTab?.rawValue
    }

    /// Содержимое листа: вкладка студии или варианты дома снаружи.
    @ViewBuilder private var sheetContent: some View {
        if studio.mode == .outside {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let twin = studio.twin {
                        StudioOutsideDock(studio: studio, twin: twin) { showFileForYard = true; showFiles = true }
                    }
                }
                    .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        } else if let tab = sheetTab {
            if sheetDetent == .collapsed, tab.needsPlan, studio.mode != .plan {
                // Лист ещё тянут: «Комнаты» и «Стены» перевели бы 3D в 2D, даже если палец отпустят — ждём отпускания.
                Color.clear
            } else if tab == .estimate {
                estimateTab
            } else {
                StudioSheetTabContent(studio: studio, tab: tab, collapse: { collapseSheet() },
                                      fromPhoto: { askPhoto() },
                                      fromFile: { showFileForYard = false; showFiles = true },
                                      openList: { openListEditor($0) })
            }
        }
    }

    /// «Смета» — такой же раздел, как «Мебель»: лист снизу, комната остаётся видна.
    private var estimateTab: some View {
        StudioEstimatePanel(studio: studio, sendPDF: { exportEstimate() }, market: marketAction, close: nil,
                            furniture: { afterPanel { furnitureList = true } }, housePrices: housePrices)
            .padding(.horizontal, 16)
    }

    /// Цены фасада и кровли своего снятого дома — на его странице.
    private var housePrices: (() -> Void)? {
        guard persist, !isDemo, let houseScan else { return nil }
        return { leave { AppNavigator.shared.go(.house(houseScan)) } }
    }

    /// Касание вкладки: открыть её (лист на половину); ещё раз по открытой — свернуть.
    private func selectTab(_ id: String) {
        if studio.mode == .outside {
            guard let tool = ProStudioController.OutTool(rawValue: id) else { return }
            if sheetDetent != .collapsed, studio.outTool == tool { collapseSheet(); return }
            setOutTool(tool)
            return
        }
        switch id {
        case Self.lightTab: openLight(); return
        case Self.designTab: if !designing { openDesign() }; return
        case Self.photoTab: openRenderCard(); return
        default: break
        }
        guard let tab = StudioSheetTab(rawValue: id) else { return }
        if sheetDetent != .collapsed, sheetTab == tab { collapseSheet(); return }
        openTab(tab, detent: sheetDetent == .full ? .full : .half)
    }

    /// Открыть вкладку. «Стены» сами переводят 3D в 2D (это делает содержимое вкладки). «Отделка» видна в 3D: с плана студия
    /// показывает комнату над листом, а «Готово» возвращает на план.
    private func openTab(_ tab: StudioSheetTab, detent: StudioSheetDetent = .half) {
        guard !studio.rooms.isEmpty else { return }
        closeRenderCard()
        if studio.panel != nil { studio.panel = nil }
        let fromPlan = tab == .finish && studio.mode == .plan && !studio.brush
        if tab != .finish { backToPlan() }
        let framesRoom = tab == .finish && !wideLayout && studio.mode != .outside && !studio.wholeHouse
            && (sheetDetent == .collapsed || sheetTab != .finish) && (fromPlan || studio.cameraRig.heightFraction > 0.2)
        withAnimation(sheetAnimation) {
            if studio.mode == .outside || fromPlan { studio.mode = .inside }
            if !wideLayout, studio.selection != nil { studio.selection = nil }
            sheetTab = tab
            sheetDetent = detent
        }
        if fromPlan { finishFromPlan = true }
        // Дом с улицы: мебель и отделка — внутри, показываем этаж.
        if tab == .finish || tab == .furniture, studio.mode == .inside, studio.wholeHouse, studio.housePreset == .outside {
            studio.setHousePreset(.inside)
        }
        lastTab = tab
        if roomMenu != nil { closeRoomMenu() }
        if framesRoom {
            // Сначала студия узнаёт новую высоту листа (stageInsets), потом камера летит к комнате.
            let studio = studio
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: StudioReel.nap(60_000_000))
                studio.frameRoom(studio.focus)
            }
        }
    }

    /// Отделку выбирали с плана — вернуться на него.
    private func backToPlan() {
        guard finishFromPlan else { return }
        finishFromPlan = false
        if studio.mode == .inside, !studio.brush { withAnimation(modeAnimation) { studio.mode = .plan } }
    }

    private func collapseSheet() {
        withAnimation(sheetAnimation) {
            sheetDetent = .collapsed
            sheetTab = nil
        }
        backToPlan()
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
            withAnimation(sheetAnimation) { sheetDetent = detent }
            return
        }
        openTab(sheetTab ?? lastTab ?? .furniture, detent: detent)
    }

    private func setOutTool(_ tool: ProStudioController.OutTool) {
        withAnimation(sheetAnimation) {
            studio.outTool = tool
            if tool != .yard, tool != .fence { studio.twin?.movingObject = nil }
            if sheetDetent == .collapsed { sheetDetent = .half }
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
            .onChange(of: studio.surfacePick) { _, pick in
                // Открыта «Отделка» — касание пола или стены уже выбрало поверхность в ней, вторая полоса не нужна.
                if pick != nil, sheetTab == .finish, sheetDetent != .collapsed || leftPanelOpen { studio.surfacePick = nil }
            }
            .onChange(of: studio.mode) { old, mode in chromeModeChanged(from: old, to: mode) }
            .onChange(of: studio.savedTick) { _, _ in flashSaved() }
            .onChange(of: studio.outTool) { _, _ in
                // Снимки экрана и голос выбирают вариант дома — лист с ним поднимается.
                if studio.mode == .outside, sheetDetent == .collapsed { withAnimation(sheetAnimation) { sheetDetent = .half } }
            }
            // Края, занятые хромом, — студии: 3D вписывает модель в свободную область.
            .onChange(of: stageInsetsNow, initial: true) { _, insets in
                studio.stageInsets = UIEdgeInsets(top: insets.top, left: insets.leading, bottom: insets.bottom, right: insets.trailing)
            }
            // «Рендер»: вид остаётся тем же, но целиком ложится в рамку — и когда меняют форму кадра.
            .onChange(of: stageInsetsNow) { _, _ in fitRender() }
            .onChange(of: renderAspect) { _, _ in fitRender() }
            // Касание 3D мимо предметов снимает выбор (и когда выбора не было): над поднятым листом — лист вниз.
            .onReceive(studio.$selection.dropFirst()) { value in
                guard value == nil, studio.mode == .inside else { return }
                stageTapped()
            }
            // Дизайн этой комнаты запустили на её странице, а ждать пришли сюда: готовый сразу встаёт в 3D.
            .onReceive(RoomDesignJobs.shared.$jobs) { jobs in roomJobsChanged(jobs) }
            .onReceive(RoomRenderJobs.shared.$jobs) { jobs in cornersChanged(jobs) }
            // Удалили или заменили предмет — «Удалено: … · Отменить».
            .onChange(of: studio.revision) { _, _ in noteItemsChange() }
            .onChange(of: prefs.hideFurniture) { old, hidden in
                // Мебель показали не плашкой (добавили предмет, «Этажи» → «Мебель») — скажем, куда она делась и вернулась.
                if old, !hidden, !unhideByChip, !settingsOpen { studio.toast = "Мебель снова видна".tr }
                unhideByChip = false
            }
    }

    /// Мебель, отделка и смета — разделы нижнего листа; «Площади и проверка» — свой лист (на iPad — панель слева).
    private func panelChanged(_ panel: StudioPanel?) {
        switch panel {
        case .catalog:
            studio.panel = nil
            openTab(.furniture)
        case .finish:
            studio.panel = nil
            openTab(.finish)
        case .estimate:
            studio.panel = nil
            openTab(.estimate)
        case .info:
            if sheetDetent != .collapsed { collapseSheet() }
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
        // Коснулись предмета в 3D, открытом из «Отделки», — остаёмся у предмета, а не уходим на план.
        finishFromPlan = false
        if !wideLayout, sheetDetent != .collapsed { collapseSheet() }
    }

    private func chromeModeChanged(from old: ProStudioController.Mode, to mode: ProStudioController.Mode) {
        if renderCardOpen, mode != .plan { rememberForRender(after: 450_000_000) }
        // Снаружи свои вкладки: лист сворачивается; вкладка студии (её открыли из дома) остаётся.
        if mode == .outside {
            if sheetDetent != .collapsed || sheetTab != nil { collapseSheet() }
        } else if old == .outside, sheetTab == nil, sheetDetent != .collapsed {
            collapseSheet()
        }
        if mode == .plan {
            // Снимают 3D: в план карточка «Снимок этого вида» не нужна.
            closeRenderCard()
        }
    }

    // MARK: Режимы и меню рельса

    /// Режим студии. «Весь дом» — в 3D; план правится по этажам: подсказываем, какой этаж открыт.
    private func setMode(_ mode: ProStudioController.Mode) {
        guard mode != studio.mode else { return }
        // Свой снятый дом показываем как снят; иначе «Снаружи» — живая сцена.
        if mode == .outside, studio.twin == nil || studio.twinIsSample || isDemo, openLive() { return }
        // Живая сцена на этом iPhone не запустилась — дом из комнат показывает сама студия.
        if mode == .outside, studio.twin == nil { studio.enterHouse(.outside); return }
        if mode != .outside, studio.rooms.isEmpty { return }
        if mode == .plan, studio.wholeHouse, let index = studio.levels.firstIndex(of: studio.level) {
            studio.toast = studio.setting.kind.hasExterior ? String(format: "План этажа %lld — правка по этажам. Весь дом — в 3D".tr, index + 1)
                : String(format: "План уровня %lld — правка по уровням. %@ — в 3D".tr, index + 1, wholeTitle)
        }
        withAnimation(modeAnimation) { studio.mode = mode }
    }

    /// Выбор этажа: «Весь дом» — метка `wholeHouseTag`, этаж — его номер.
    private var levelBinding: Binding<Int> {
        Binding(get: { studio.wholeHouse ? Self.wholeHouseTag : studio.level }, set: { pickLevel($0) })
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

    /// «Открыть чертежи»: только у своего проекта с комнатами (у примера сети объекта к нему не относятся).
    private var canOpenDrawings: Bool { persist && !isDemo && !studio.rooms.isEmpty }

    /// «Прогулка»: пройтись самому (бесплатно), у квартиры — вид из окна, фото 360° и видео от ИИ (цена до запуска).
    @ViewBuilder private var walkMenuItems: some View {
        railItem("Прогулка в 3D", "Бесплатно · идёте сами по комнатам", icon: "figure.walk") { openWalk() }
        if studio.setting.kind.inBuilding {
            railItem("Вид из окна", "Бесплатно · встать у окна и посмотреть наружу", icon: "window.casement") { openWindowView() }
        }
        railItem("Фото 360°", "Осмотреться вокруг · цена до запуска", icon: "rotate.3d") { openPhoto360() }
        railItem("Видеоролик прогулки", "ИИ снимет видео по комнатам · 2–5 мин · цена до запуска", icon: "film") { openCine() }
    }

    /// Строка или плитка «Ещё» (лист к этому времени закрыт).
    private func runMore(_ request: StudioMoreSheet.Request) {
        switch request {
        case .send: openSend()
        case .networks: showNetworks()
        case .ruler: startMeasure()
        case .view: openView()
        case .drawings: if canOpenDrawings { openDrawingSet() } else { exportDrawings() }
        case .planPicture: exportPlanImage()
        case .modelApple: export3D(.model)
        case .modelOther: export3D(.glb)
        case .estimatePDF: if !studio.estimate.lines.isEmpty { exportEstimate() }
        case .photo: askPhoto()
        case .file: showFileForYard = false; showFiles = true
        case .shop: openShop()
        case .shopping: furnitureList = true
        case .checks: studio.panel = .info
        case .rename: renameText = studio.title; renaming = true
        case .fit: fitView()
        case .help:
            coachSingle = false
            studio.coachStep = 0
        }
    }

    /// «Отправить»: свой проект — кому и чем (смета, чертежи, 3D); пример и дом без комнат — выбор файла.
    private func openSend() {
        afterPanel { if canOpenDrawings { sendOpen = true } else { shareAsk = true } }
    }

    /// «Вид»: откуда смотрим, время суток, что показывать. Лист до половины — комната над ним видна.
    private func openView() {
        if sheetDetent != .collapsed { collapseSheet() }
        lightOnly = false
        afterPanel { settingsOpen = true }
    }

    /// «Свет»: на плане света не видно — сначала 3D.
    private func openLight() {
        if sheetDetent != .collapsed { collapseSheet() }
        if studio.mode == .plan { withAnimation(modeAnimation) { studio.mode = .inside } }
        lightOnly = true
        if wideLayout, showsObjectSheet { withAnimation(.snappy) { objectBus.sheetOpen = false } }
        afterPanel { if wideLayout { withAnimation(.snappy) { settingsOpen = true } } else { settingsOpen = true } }
    }

    /// «Электрика и трубы» прямо на плане и в 3D; снаружи их не видно — сначала внутрь.
    private func showNetworks() {
        guard !studio.rooms.isEmpty else { return }
        if sheetDetent != .collapsed { collapseSheet() }
        if studio.mode == .outside { withAnimation(modeAnimation) { studio.mode = .inside } }
        if studio.wholeHouse, studio.housePreset == .outside { studio.setHousePreset(.inside) }
        studio.layers.networks = true
    }

    /// «Списком» правит сохранённый план; у примера его нет — вместо вечной загрузки объясняем.
    private func openListEditor(_ room: Int) {
        guard studio.rooms.indices.contains(room) else { return }
        guard let stored = store.floorPlans.first(where: { $0.id == studio.rooms[room].id }) else {
            studio.toast = "Это пример — правки в нём не сохраняются. В своём проекте всё сохраняется само.".tr
            return
        }
        // Окно откроет план из хранилища: что дописал туда скан, должно остаться и после «Отменить» его правок.
        if persist { _ = studio.withLateScan(studio.rooms[room].plan, stored: stored) }
        editOpenings = stored.id
    }

    /// «Рулетка»: на плане — инструмент плана, в 3D — рулетка по 3D (касания по полу и стенам).
    private func startMeasure() {
        guard !studio.rooms.isEmpty else { return }
        if sheetDetent != .collapsed { collapseSheet() }
        if studio.mode == .plan {
            studio.planTool = .measure
        } else {
            if studio.mode == .outside { withAnimation(modeAnimation) { studio.mode = .inside } }
            // Дом снаружи: касание этажа открывает разрез, рулетке там нечего мерить — сначала внутрь.
            if studio.wholeHouse, studio.housePreset == .outside { studio.setHousePreset(.inside) }
            studio.tool = .measure
        }
    }

    /// Комната из выбора под верхней строкой: на плане — ближе к ней, в 3D камера подводится; с улицы — сначала внутрь.
    private func focusOn(_ index: Int) {
        guard studio.rooms.indices.contains(index) else { return }
        showInside()
        studio.selection = nil
        studio.frameRoom(index)
    }

    /// Снаружи и у «Дома с улицы» комнат не видно — показываем этаж изнутри.
    private func showInside() {
        if studio.mode == .outside { withAnimation(modeAnimation) { studio.mode = .inside } }
        if studio.mode == .inside, studio.wholeHouse, studio.housePreset == .outside { studio.setHousePreset(.inside) }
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
        if studio.mode == .outside, !houseWaiting, let twin = studio.twin {
            return String(format: "Дом · %@ × %@ м".tr, ProStudioController.metres(houseSize(twin).0, digits: 0), ProStudioController.metres(houseSize(twin).1, digits: 0))
        }
        return studio.title
    }

    private var headerSubtitle: String {
        if studio.mode == .outside, !houseWaiting, let twin = studio.twin {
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
        // Этаж выбрали у дома снаружи — сразу внутрь, иначе на экране ничего бы не изменилось.
        if studio.mode == .outside { withAnimation(modeAnimation) { studio.mode = .inside } }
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

    // MARK: Рендер: карточка «Рендер этого вида»

    /// Рельс «Рендер»: из 2D — в 3D (снимается 3D); внизу карточка, над 3D — рамка кадра, и всё, что было на экране, целиком
    /// ложится в неё. Рельс, «Отменить», вкладки и меню предмета на это время уходят: видно ровно то, что попадёт в кадр.
    private func openRenderCard() {
        guard !studio.rooms.isEmpty || (studio.twin != nil && !houseWaiting) else { studio.toast = "Нечего рендерить".tr; return }
        guard !renderCardOpen else { return }
        if roomMenu != nil { closeRoomMenu() }
        if studio.brush { studio.brush = false }
        settingsOpen = false
        finishFromPlan = false
        let fromPlan = studio.mode == .plan
        if fromPlan {
            withAnimation(modeAnimation) { studio.mode = .inside }
        } else {
            // Запоминаем вид до карточки: она закроет низ экрана.
            studio.rememberView(screen: stageSize, insets: stageInsetsNow)
        }
        if sheetDetent != .collapsed { collapseSheet() }
        if studio.panel != nil { studio.panel = nil }
        if objectBus.sheetOpen { objectBus.sheetOpen = false }
        if studio.selection != nil { studio.selection = nil }
        withAnimation(sheetAnimation) { renderCardOpen = true }
        // С плана камера ещё встаёт на место — запоминаем, когда встала.
        if fromPlan { rememberForRender(after: 600_000_000) }
    }

    /// Вид сменился при открытой карточке («3D» ↔ «Снаружи», пришли с плана): запомнить новый и вписать его в рамку.
    private func rememberForRender(after nanoseconds: UInt64) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: StudioReel.nap(nanoseconds))
            guard renderCardOpen, studio.mode != .plan else { return }
            studio.restoreView()
            studio.rememberView(screen: stageSize, insets: stageInsetsNow)
            fitRender()
        }
    }

    private func fitRender() {
        guard renderCardOpen, render == nil else { return }
        studio.fitRender(frame: StudioAspectFrame.rect(aspect: renderAspect, in: stageSize, insets: stageInsetsNow), screen: stageSize)
    }

    private func closeRenderCard() {
        guard renderCardOpen else { return }
        withAnimation(sheetAnimation) { renderCardOpen = false }
        studio.restoreView()
    }

    /// Карточка «Рендер этого вида»: цена на кнопке — из `StudioRenderPricing` (пока баланс не пришёл — «…», не «бесплатно»).
    private var renderCard: some View {
        StudioRenderCard(aspect: $renderAspect, hd: StudioRenderPricing.hd(),
                         balance: StudioRenderPricing.balance, busy: renderBusy,
                         draft: { makeDraft() },
                         makeHD: { startHD() },
                         topUp: { billingOpen = true },
                         close: { closeRenderCard() },
                         sample: renderSample,
                         corners: cornersOffer,
                         floating: wideLayout,
                         onHeight: { height in if abs(renderCardHeight - height) > 0.5 { renderCardHeight = height } })
            .task {
                // Образец «Картинки 3D» — этот самый вид; снимаем, когда камера встала в рамку.
                try? await Task.sleep(nanoseconds: StudioReel.nap(700_000_000))
                await studio.roomsSettled()
                guard renderSample == nil else { return }
                renderSample = studio.mode == .outside ? studio.twin.flatMap { exteriorShot($0, aspect: .standard, long: 240) } : studio.snapshot()
            }
            .onDisappear { renderSample = nil }
    }

    /// Все лучшие виды этой комнаты одним нажатием: те же, что на её странице, — и ложатся они туда же.
    private var cornersOffer: (count: Int, price: StudioPrice, make: () -> Void)? {
        guard persist, !isDemo, studio.mode != .outside, let room = focusRoom, let proposal = room.proposal, !roomRenders.isRunning(proposal.id) else { return nil }
        let count = RoomRenderJobs.shots(room.plan, proposal: proposal)
        guard count > 1 else { return nil }
        let price = StudioRenderPricing.price(frames: count, credits: GeometryLockedRender.credits(frames: count) ?? BillingCenter.shared.credits(for: "imageEdit").map { $0 * count })
        return (count, price, { startCorners(room.plan, proposal.id, count: count) })
    }

    private func startCorners(_ plan: FloorPlan, _ proposal: UUID, count: Int) {
        // Комната — такая, какая сейчас в студии: правки уже сохранены.
        let corners = StudioCorners(plan: plan.id, proposal: proposal, count: count, before: rendersDate(plan.id, proposal))
        guard RoomRenderJobs.shared.start(planID: plan.id, proposalID: proposal, store: store, open: { AppNavigator.shared.go(.room(plan.id, .design)) }) else {
            studio.toast = "Эти виды уже рисуются".tr
            return
        }
        cornersOf = corners
        store.track("studio_corners")
        closeRenderCard()
    }

    /// Виды дорисовались (или нет): готовые — во весь экран, причина — карточкой под ними. Отказались от согласия или
    /// остановили — новых картинок нет, а прежние за новые не выдаём.
    private func cornersChanged(_ jobs: [UUID: RoomRenderJobs.Job]) {
        guard let mine = cornersOf else { return }
        let failure = jobs[mine.proposal]?.failure
        guard jobs[mine.proposal] == nil || failure != nil else { return }
        cornersOf = nil
        if let failure { studio.fail(failure) }
        guard rendersDate(mine.plan, mine.proposal) != mine.before else { return }
        cornersDone = mine
        cornersShown = cornerRenders(mine).first
        if cornersShown != nil { Haptics.success() }
    }

    /// Когда у варианта последний раз сохранились картинки.
    private func rendersDate(_ plan: UUID, _ proposal: UUID) -> Date? {
        store.planInAnyObject(plan)?.proposals.first { $0.id == proposal }?.presentation?.createdAt
    }

    private func cornerRenders(_ mine: StudioCorners) -> [RoomRender] {
        guard let plan = store.planInAnyObject(mine.plan), let variant = plan.designVariants.first(where: { $0.id == mine.proposal }) else { return [] }
        return RoomRender.list(variant, store)
    }

    private var cornersText: String? {
        guard let mine = cornersOf, let job = roomRenders.job(mine.proposal), job.isRunning else { return nil }
        return String(format: "Готово %lld фото из %lld".tr, job.done, max(1, min(job.total, mine.count)))
    }

    /// Готовый кадр: картинка 3D → «Рендер · цена» того же вида; рендер → «Отправить», бесплатная перерисовка (пока есть);
    /// точный 3D вместо искажённого — перерисовка. Сверху остаются «×» и помощник.
    private func renderResult(_ image: UIImage) -> some View {
        var redraw: (() -> Void)?
        if renderKind != .draft, StudioRedraw.available(renderRun) { redraw = { redrawRender() } }
        var diary: (() -> Bool)?
        if persist, !isDemo { diary = { saveToDiary(image) } }
        // «Ещё вариант» — того кадра, что на экране, а не того, куда с тех пор повернули 3D.
        let shown = renderKind == .draft ? nil : renderRun
        return StudioRenderResult(image: image, kind: renderKind, hdPrice: StudioRenderPricing.hd(), busy: renderBusy,
                                  makeHD: { startHD(again: shown) },
                                  redraw: redraw,
                                  share: { share = StudioShareItem(items: [image]) },
                                  close: { closeResult() },
                                  before: renderKind == .draft ? nil : renderBefore,
                                  diary: diary,
                                  refunded: renderKind == .fallback ? renderRefunded : 0,
                                  charged: renderKind == .draft ? nil : renderCharged,
                                  seconds: renderKind == .draft ? nil : renderSeconds,
                                  openFiles: { filesOpen = true })
            // Тёмный экран кадра — белые часы и заряд.
            .preferredColorScheme(.dark)
    }

    private func closeResult() {
        withAnimation(.easeInOut(duration: 0.25)) { render = nil }
    }

    /// «В фото‑дневник проекта»: кадр с подписью «Рендер · проект».
    private func saveToDiary(_ image: UIImage) -> Bool {
        let caption = (renderKind == .draft ? "Картинка 3D".tr : "Рендер".tr) + " · " + studio.title
        do {
            try store.addProjectPhoto(image, caption: caption)
            return true
        } catch {
            studio.fail(error.localizedDescription)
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
        guard !designing else { return }
        guard let room = focusRoom else { openRenderCard(); return }
        if sheetDetent != .collapsed { collapseSheet() }
        let plan = room.plan
        afterPanel { designTarget = StudioDesignTarget(plan: plan) }
    }

    private func designSheet(_ target: StudioDesignTarget) -> some View {
        let plan = target.plan
        let suggested = RoomKind.fromScan(plan) ?? plan.proposals.last.flatMap { RoomKind.keyword($0.roomPurpose) }
        return NavigationStack {
            DesignRequestSheet(suggested: suggested, reason: RoomKind.scanReason(plan), plan: plan,
                               onSimple: { generateDesign(plan, style: $0, purpose: $1, wishes: $2, simple: true) },
                               onSubmit: { generateDesign(plan, style: $0, purpose: $1, wishes: $2) })
        }
        .presentationDetents([.large])
    }

    /// Новая концепция ИИ‑дизайнера (как в карточке плана) — сразу в студии: один шаг «Отменить», сохраняется с планом.
    /// `launch` — прошлый запуск: повтор после обрыва связи тем же ключом второй раз не оплачивается. `simple` — простой вариант
    /// собирает сам iPhone, бесплатно: его выбирают на карточке ошибки, вместо дизайна ИИ сам он не встаёт.
    private func generateDesign(_ plan: FloorPlan, style: String, purpose: String, wishes: String, launch again: AILaunch? = nil, simple: Bool = false) {
        guard !designBusy else { return }
        // ИИ не подключён или нет связи: платить не за что — iPhone собирает простой вариант и говорит об этом.
        let simple = simple || RoomDesignJobs.onlySimple(store)
        // Эту комнату уже делают с её страницы: второго запроса и второй оплаты нет.
        guard RoomDesignJobs.shared.claim(.init(style: style, purpose: purpose, wishes: wishes), planID: plan.id) else {
            studio.toast = "Дизайн этой комнаты уже делается".tr
            return
        }
        // Пока ИИ работает — плашка «ИИ‑дизайнер работает · около минуты» и «Готовит…» на рельсе.
        designBusy = true
        designDone = false
        plainDesign = nil
        studio.problem = nil
        let launch = again ?? paidLaunch(.roomDesign, price: billing.price(.roomDesign), room: plan)
        let repeated: (AILaunch?, Bool) -> Void = { launch, simple in
            guard let now = studio.rooms.first(where: { $0.id == plan.id })?.plan else {
                studio.toast = "Комнаты на этом этаже нет — откройте её этаж и повторите".tr
                return
            }
            generateDesign(now, style: style, purpose: purpose, wishes: wishes, launch: launch, simple: simple)
        }
        let image = simple ? nil : Self.designPlanImage(plan)
        // Экран не гаснет, пока ИИ работает.
        ScreenAwake.hold("studio-design")
        Task {
            var failure: Error?
            defer {
                designBusy = false
                ScreenAwake.release("studio-design")
                RoomDesignJobs.shared.release(plan.id, failure: studio.closed && persist ? failure : nil)
            }
            do {
                let result: DesignProposal
                if simple {
                    result = try simpleDesign(plan, style: style, purpose: purpose, wishes: wishes)
                } else {
                    result = try await launch.run {
                        try await store.generateDesign(for: plan, planImage: image, style: style, purpose: purpose, wishes: wishes, allowOffline: false)
                    }
                }
                placeDesign(result, in: plan) { repeated(nil, false) }
            } catch {
                if !(error is CancellationError || error is AIConsentDeclined) { failure = error }
                designFailed(error, launch: launch, again: repeated)
            }
        }
    }

    private func simpleDesign(_ plan: FloorPlan, style: String, purpose: String, wishes: String) throws -> DesignProposal {
        guard let result = OfflineDesigner.propose(plan: plan, style: style, purpose: purpose, wishes: wishes) else {
            throw ClaudeError.api("Не удалось расставить предметы в этом помещении. Проверьте скан.")
        }
        store.track("design_offline")
        store.registerMeaningfulAction()
        return result
    }

    /// Готовый дизайн — в комнату: на экран, на другой этаж или, если студию закрыли, в сохранённый план.
    private func placeDesign(_ result: DesignProposal, in plan: FloorPlan, askAI: @escaping () -> Void) {
        // Студию закрыли, пока ИИ работал: дизайн — к нынешнему плану комнаты, а не к копии закрытой студии
        // (она затёрла бы более новые правки или попала в другой открытый объект).
        if studio.closed, persist {
            let kept = store.addDesign(result, planID: plan.id, project: openedProject)
            if kept { UndoCenter.shared.saved(String(format: "Дизайн для «%@» готов".tr, plan.name.tr)) }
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
        if StudioReel.on {
        } else if result.designModel == nil {
            withAnimation(.snappy) { plainDesign = StudioDesignRetry(run: askAI) }
        } else {
            studio.toast = "Мебель и отделка обновлены. Не понравилось — «Отменить»".tr
            showDesignDone()
        }
    }

    /// Дизайн не получился: причина и возврат кредитов — на карточке; рядом «Повторить» и «Простой вариант · бесплатно».
    private func designFailed(_ error: Error, launch: AILaunch, again: @escaping (AILaunch?, Bool) -> Void) {
        guard !(error is CancellationError) else { return }
        let next = launch.next(after: error)
        explain(error, action: "Дизайн от ИИ", price: designCredits,
                other: StudioProblemWay(title: "Простой вариант · бесплатно") { again(nil, true) }) { again(next, false) }
    }

    /// Работы со страниц комнат: какая закончилась без ошибки — её вариант уже сохранён в комнате, берём его в студию.
    private func roomJobsChanged(_ jobs: [UUID: RoomDesignJobs.Job]) {
        guard persist, !isDemo else { return }
        let running = Set(jobs.filter { $0.value.isRunning }.keys).intersection(studio.plans.map(\.id))
        let done = roomJobs.subtracting(jobs.keys)
        if roomJobs != running { roomJobs = running }
        guard !done.isEmpty, !designBusy, !studio.closed else { return }
        Task { @MainActor in
            // Вариант кладут в комнату сразу после того, как работа ушла из списка.
            try? await Task.sleep(nanoseconds: StudioReel.nap(200_000_000))
            for id in done {
                guard let saved = store.floorPlans.first(where: { $0.id == id }), let added = saved.proposals.last,
                      let known = studio.plans.first(where: { $0.id == id }),
                      !known.proposals.contains(where: { $0.id == added.id }) else { continue }
                placeDesign(added, in: saved) { openDesign() }
            }
        }
    }

    /// «Дизайн готов · Сделать рендер» на 8 с.
    private func showDesignDone() {
        withAnimation(.snappy) { designDone = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: StudioReel.nap(8_000_000_000))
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

    /// «Картинка 3D»: кадр этого вида без ИИ ровно в рамке — бесплатно, сразу; в «Фото и файлы» тем же кадром.
    private func makeDraft() {
        Task { @MainActor in
            await studio.roomsSettled()
            guard let image = StudioRenderRun.draft(studio: studio, aspect: renderAspect) else {
                studio.fail("Не удалось снять 3D для рендера.".tr) { makeDraft() }
                return
            }
            let title = "Картинка 3D".tr + " · " + studio.title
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
    }

    /// «Рендер · цена»: цена уже на кнопке — нажатие и есть согласие, второго вопроса нет. Не хватает кредитов —
    /// «Пополнить». Кадр снимается сразу (ровно рамка над 3D), дальше студию можно править: ход — на плашке с «Остановить».
    private func startHD(again shown: StudioRenderRun? = nil) {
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
        studio.problem = nil
        let aspect = renderAspect
        let launch = paidLaunch(.render, price: StudioRenderPricing.hd().launch, room: focusRoom?.plan)
        renderTask = Task { @MainActor in
            defer { finishRenderTask() }
            if let shown {
                await draw(shown.another(), launch: launch)
                return
            }
            guard let run = await StudioRenderRun.capture(studio: studio, aspect: aspect) else {
                studio.fail("Не удалось снять 3D для рендера.".tr) { startHD() }
                return
            }
            await draw(run, launch: launch)
        }
    }

    /// «Повторить» после ошибки: тот же снятый кадр и тот же ключ — дорисованный за время обрыва сервер отдаёт без второй оплаты.
    private func drawAgain(_ run: StudioRenderRun, launch: AILaunch) {
        guard !renderBusy else { return }
        renderBusy = true
        studio.problem = nil
        renderTask = Task { @MainActor in
            defer { finishRenderTask() }
            await draw(run, launch: launch)
        }
    }

    private func draw(_ run: StudioRenderRun, launch: AILaunch) async {
        renderRunning = run
        renderJobShown = run.job
        do {
            let result = try await launch.run { try await StudioRenderRun.render(run, store: store) }
            renderRun = run
            renderBefore = run.exact
            renderKind = result.fallback ? .fallback : .hd
            renderRefunded = result.refundedCredits
            renderCharged = result.chargedCredits
            renderSeconds = result.seconds
            HelperCenter.shared.worked("Рендер")
            presentRender(result.image)
        } catch {
            // Кадр тот же и ключ его же: дорисованный за время обрыва сервер отдаёт без второй оплаты.
            let next = launch.next(after: error)
            renderFailed(error, price: renderCredits) { drawAgain(run, launch: next) }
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
                let result = try await paidLaunch(.render, price: .free, room: focusRoom?.plan).run { try await StudioRedraw.run(run, job: run.job, store: store) }
                renderKind = result.fallback ? .fallback : .hd
                renderRefunded = result.refundedCredits
                renderCharged = result.chargedCredits
                renderSeconds = result.seconds
                HelperCenter.shared.worked("Рендер")
                presentRender(result.image)
            } catch {
                // Сервер отказал (уже перерисовали, дневной предел) — бесплатной больше нет, повторять нечего.
                renderFailed(error, retry: StudioRedraw.available(run) ? { redrawRender() } : nil)
            }
        }
    }

    /// «Остановить» на плашке хода: задача на сервере и ожидание здесь.
    private func stopRender() {
        renderRunning?.stop()
        renderTask?.cancel()
    }

    /// Кадр не получился: остановили сами — молчим; не хватило кредитов или согласия — объяснит помощник; иначе карточка с
    /// «Повторить» (не исчезает сама).
    private func renderFailed(_ error: Error, price: Int? = nil, retry: (() -> Void)?) {
        guard !StudioRenderRun.isStop(error) else { return }
        explain(error, action: "Рендер", price: price, retry: retry)
    }

    private var renderCredits: Int? {
        if case .credits(let n) = StudioRenderPricing.hd() { return n }
        return nil
    }

    /// Ошибка ИИ: карточка с «Повторить» в самой студии, а помощник о ней знает (отчёт уходит). Согласие и пополнение
    /// объясняет он — со своей кнопкой, без второй карточки.
    private func explain(_ error: Error, action: String, price: Int? = nil, other: StudioProblemWay? = nil, retry: (() -> Void)?) {
        if error is AIConsentDeclined || (error as? ClaudeError)?.needsTopUp == true {
            HelperCenter.shared.failed(error, action: action)
            return
        }
        // Студия закрыта другим экраном или её уже нет — карточку никто не увидит: говорит помощник.
        if studio.closed {
            HelperCenter.shared.failed(error, action: action)
            return
        }
        HelperCenter.shared.noted(error, action: action)
        studio.fail(error.localizedDescription, price: (error as? AIPayNeeded)?.price ?? price, other: other, retry: retry)
    }

    private func finishRenderTask() {
        renderBusy = false
        renderTask = nil
        renderRunning = nil
        withAnimation(.snappy) { renderJobShown = nil }
    }

    // MARK: Панели: листы на телефоне, боковые панели на iPad

    @ViewBuilder private func panelContent(_ panel: StudioPanel, closable: Bool) -> some View {
        if panel == .info {
            StudioInfoPanel(studio: studio, canRename: persist && !isDemo, rename: { afterPanel { renameText = studio.title; renaming = true } },
                            close: closable ? { withAnimation(.snappy) { studio.panel = nil } } : nil)
        }
    }

    private var marketAction: (() -> Void)? {
        guard studio.rooms.indices.contains(studio.focus), let proposal = studio.rooms[studio.focus].proposal else { return nil }
        let plan = studio.rooms[studio.focus].plan
        return { afterPanel { market = StudioMarketTarget(plan: plan, proposal: proposal) } }
    }

    /// Телефон: «Площади и проверка» — листом (мебель, отделка и смета — разделы нижнего листа, `panelChanged`).
    private var panelSheet: Binding<StudioPanel?> {
        Binding(get: { !wideLayout && studio.panel == .info ? .info : nil },
                set: { value in if !wideLayout, value == nil, studio.panel == .info { studio.panel = nil } })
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

    /// «Площади и проверка», кредиты, дизайн, «Вид», «Ещё», «Отправить», «Фото и файлы».
    private var panelSheetHost: some View {
        Color.clear
            .sheet(item: panelSheet) { panel in
                panelContent(panel, closable: true)
                    .padding(.horizontal, 18).padding(.top, 20)
                    .presentationDetents([.fraction(0.62), .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.62)))
                    .presentationCornerRadius(Theme.Radius.sheet)
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Theme.sheet)
            }
            .background(Color.clear.sheet(isPresented: $billingOpen) { PlaceWindow(.credits) })
            .background(Color.clear.sheet(isPresented: $filesOpen) { PlaceWindow(.myFiles) })
            .background(Color.clear.sheet(isPresented: $sendOpen) { ExportSendSheet(planID: focusRoom?.id) })
            .background(Color.clear.sheet(isPresented: $moreOpen) {
                StudioMoreSheet(studio: studio, own: canOpenDrawings, subtitle: headerTitle.tr + " · " + headerSubtitle) { runMore($0) }
            })
            .background(Color.clear.sheet(item: $designTarget) { target in designSheet(target) })
            .background(Color.clear.sheet(isPresented: Binding(get: { settingsOpen && !(wideLayout && lightOnly) }, set: { settingsOpen = $0 })) {
                if lightOnly { StudioLightSheet(studio: studio) } else { StudioSettingsSheet(studio: studio) }
            })
    }

    /// Окна и проёмы плана — отдельным экраном.
    private var openingsSheet: Binding<OpeningsTarget?> {
        Binding(get: { editOpenings.map { OpeningsTarget(id: $0) } }, set: { editOpenings = $0?.id })
    }

    /// Экраны поверх студии: окна и проёмы, прогулка, чертежи, «Поделиться», цены рынка.
    private var screenSheetHost: some View {
        Color.clear
            .sheet(item: openingsSheet) { target in
                NavigationStack {
                    // «Закрыть» — своя: с несохранёнными правками она сначала спросит.
                    PlanEditorView(planID: target.id)
                }
                    .onDisappear { studio.reloadEdited(store.floorPlans, target: target.id) }
            }
            .background(Color.clear.fullScreenCover(item: $walk, onDismiss: { studio.adoptFinishes(store.floorPlans) }) { target in walkView(target) })
            .background(Color.clear.fullScreenCover(item: $cornersShown) { render in
                if let mine = cornersDone, let plan = store.planInAnyObject(mine.plan) {
                    RoomRenderViewer(plan: plan, render: render) { cornerRenders(mine) }
                }
            })
            .background(Color.clear.fullScreenCover(item: $drawingRequest) { request in
                DrawingSetView(source: request.source, objectName: request.name, address: request.address, engineering: request.engineering)
            })
            .background(Color.clear.fullScreenCover(isPresented: $engineeringOpen, onDismiss: loadNetworkSettings) { engineeringScreen })
            .background(Color.clear.fullScreenCover(item: $live) { request in LiveHouseScreen(request) { exit in liveDone(exit) } })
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
            .background(Color.clear.confirmationDialog("Что отправить", isPresented: $shareAsk, titleVisibility: .visible) {
                if !studio.rooms.isEmpty {
                    Button("Чертежи PDF") { exportDrawings() }
                    if canOpenDrawings { Button("Открыть чертежи") { openDrawingSet() } }
                    Button("Чертёж для AutoCAD (DXF)") { exportDXF() }
                }
                Button("3D‑модель для iPhone (USDZ)") { export3D(.model) }
                Button("3D‑модель для программ (GLB)") { export3D(.glb) }
                if !studio.rooms.isEmpty { Button("Картинка плана") { exportPlanImage() } }
                Button("Картинка 3D") { exportImage() }
                if !studio.estimate.lines.isEmpty { Button("Смета PDF") { exportEstimate() } }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Файл соберётся на телефоне бесплатно — потом выберите, куда сохранить или кому отправить.")
            })
            // Только голосом («сделай рендер»): цену человек на кнопке не видел — спрашиваем с ценой.
            .background(Color.clear.confirmationDialog("Рендер этого вида", isPresented: $renderAsk, titleVisibility: .visible) {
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
                Task {
                    if let data = await item.seenByNika(), let image = UIImage(data: data) {
                        recognize(image)
                    } else {
                        studio.fail("Это фото не открылось. Выберите другое.".tr) { showLibrary = true }
                    }
                }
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
                    studio.fail(text.contains("USDZ") ? text : text + " " + "Подходят 3D‑модели USDZ, GLB, glTF, OBJ, STL или PLY.".tr) { showFiles = true }
                }
            }
            .background(Color.clear.sheet(item: $importing) { draft in
                NavigationStack {
                    ModelImportSheet(url: draft.url) { meta in
                        importing = nil
                        library = ImportedModels.all()
                        if showFileForYard { studio.twin?.addUserModel(meta) } else { StudioCatalogActions.addModel(meta, studio: studio) }
                    }
                }
            })
    }

    /// «Мебель по фото» (`use` — nil) или «Свой материал» для стен и пола: снять или выбрать фото.
    private func askPhoto() { afterPanel { photoMenu = true } }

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
            try? await Task.sleep(nanoseconds: StudioReel.nap(500_000_000))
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
                    FurnitureShoppingListView(rooms: shopRooms, persist: persist && !isDemo) { roomID, old, value in
                        guard let room = studio.rooms.firstIndex(where: { $0.id == roomID }), let index = studio.rooms[room].furniture.firstIndex(of: old) else { return }
                        studio.replaceFurniture(room: room, item: index, with: value)
                    }
                    .windowBar { furnitureList = false }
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
        if let home = exportHome, let house = WalkHouse(apartment: home) {
            walk = StudioWalkTarget(plan: nil, apartment: home, house: house, level: studio.level)
            return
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

    /// Дом в несколько этажей — целиком, с выбранными в студии дизайнами; nil — этаж один.
    private var exportHome: Apartment? {
        guard studio.levels.count > 1, let first = studio.plans.first else { return nil }
        return Apartment(id: first.apartmentID ?? first.id, name: studio.title, rooms: studio.chosenPlans)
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
            try? await Task.sleep(nanoseconds: StudioReel.nap(120_000_000))
            finishShare(build)
            withAnimation(.snappy) { exporting = nil }
        }
    }

    private func finishShare(_ build: () throws -> [Any]) {
        do {
            let items = try build()
            guard !items.isEmpty else { studio.fail("Не получилось подготовить файл".tr); return }
            afterPanel { share = StudioShareItem(items: items) }
        } catch {
            studio.fail(error.localizedDescription)
        }
    }

    /// Чертежи и DXF собираются вне главного потока: студия не замирает, плашка «Готовим …» видна до конца сборки.
    private func shareFilesAsync(_ busy: String, _ build: @escaping () async throws -> [Any]) {
        guard exporting == nil else { return }
        let again: () -> Void = { shareFilesAsync(busy, build) }
        withAnimation(.snappy) { exporting = busy }
        Task { @MainActor in
            defer { withAnimation(.snappy) { exporting = nil } }
            do {
                let items = try await build()
                guard !items.isEmpty else { studio.fail("Не получилось подготовить файл".tr, retry: again); return }
                afterPanel { share = StudioShareItem(items: items) }
            } catch {
                studio.fail(error.localizedDescription, retry: again)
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
        if let home = exportHome {
            picked = .apartment(home, house: studio.setting.kind.hasExterior)
        } else if let layout = exportApartment {
            picked = .layout(layout, title)
        } else if let plan = plans.first {
            picked = .room(plan, plan.chosenProposal)
        }
        guard let source = picked else { return }
        store.track("drawings_open")
        let request = DrawingRequest(source: source, name: title, address: store.passport.address, engineering: DrawingExport.engineering(store))
        afterPanel { drawingRequest = request }
    }

    private func exportDrawings() {
        let home = exportHome, layout = exportApartment, plan = exportPlans().first, title = studio.title
        let house = studio.setting.kind.hasExterior
        // Перенесённые точки и щит — как на экране «Инженерные сети» и в «Открыть чертежи».
        let engineering = DrawingExport.engineering(store)
        shareFilesAsync("Готовим чертежи…") {
            if let home { return [try await DrawingsPDF.renderAsync(levels: home, house: house, projectName: "", engineering: engineering)] }
            if let layout { return [try await DrawingsPDF.renderAsync(apartment: layout, name: title, projectName: "", engineering: engineering)] }
            guard let plan else { return [] }
            return [try await DrawingsPDF.renderAsync(plan: plan, proposal: plan.chosenProposal, projectName: title, engineering: engineering)]
        }
    }

    private func exportDXF() {
        let home = exportHome, layout = exportApartment, plan = exportPlans().first, title = studio.title
        shareFilesAsync("Готовим файл для AutoCAD…") {
            if let home { return try await SendMaker.dxf(home) }
            if let layout { return [try await PlanDXF.fileAsync(apartment: layout, name: title)] }
            guard let plan else { return [] }
            return [try await PlanDXF.fileAsync(plan: plan, proposal: plan.chosenProposal, room: RoomKind.detect(plan: plan, proposal: plan.chosenProposal))]
        }
    }

    /// Файл 3D: дом снаружи, комнаты, а у дома в несколько этажей — все этажи, как в «Отправить». На главном потоке —
    /// только копия сцены, сам файл пишется в фоне.
    private func export3D(_ format: SendFormat) {
        let name = fileName
        shareFilesAsync("Готовим 3D‑модель…") {
            let copy: SCNScene
            if studio.mode == .outside || studio.rooms.isEmpty, let twin = studio.twin {
                copy = twin.exportScene()
            } else if studio.levels.count > 1 {
                return [try await ObjectModelFile.write(studio.chosenPlans, name: name, format: format)]
            } else {
                await studio.roomsSettled()
                copy = studio.exportScene()
            }
            SCNTransaction.flush()
            let scene = HouseBuildBox(value: copy)
            return [try await SendRunner.background { try ObjectModelFile.file(scene.value, name: name, format: format) }]
        }
    }

    private func exportImage() {
        if studio.mode == .plan {
            // Картинка снимается с 3D: переключаем и снимаем, когда камера встанет (второго касания не нужно).
            guard !studio.rooms.isEmpty else { return }
            withAnimation(modeAnimation) { studio.mode = .inside }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: StudioReel.nap(1_100_000_000))
                await studio.roomsSettled()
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

    /// Название файла — всего проекта, поэтому и в нём все этажи, а не только открытый.
    private func exportEstimate() {
        let quote = studio.wholeQuote, e = quote.furnished, plans = studio.wholeRooms.map(\.plan), levels = studio.levels
        shareFiles("Готовим смету…") {
            func floor(_ room: UUID) -> String {
                guard levels.count > 1, let plan = plans.first(where: { $0.id == room }), let at = levels.firstIndex(of: plan.level ?? 0) else { return "" }
                return String(format: "Этаж %lld".tr, at + 1) + " · "
            }
            let lines = e.lines.map { line in
                PrintableEstimateLine(section: floor(line.roomID) + line.room.tr + " · " + line.group.tr, title: line.title.trFinish, quantity: line.quantity, unit: line.unit.tr,
                                      material: line.material + line.furniture, labor: line.labor, total: line.total)
            }
            let area = plans.reduce(0) { $0 + $1.netFloorArea }
            let estimate = PrintableEstimate(title: "Смета дизайна".tr, objectName: studio.title,
                                             inputs: [Self.rooms(plans.count) + " · " + String(format: "%@ м²".tr, ProStudioController.metres(area, digits: 1))],
                                             lines: lines, materialTotal: e.materials, laborTotal: e.works, total: e.repair, furniture: e.furniture,
                                             note: ["Ориентир по средним ценам, без доставки".tr, RepairQuote.missingText(quote.missingBesideGoods)].compactMap { $0 }.joined(separator: ". "))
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
            guard !studio.rooms.isEmpty || (studio.twin != nil && !houseWaiting) else { reply("Нечего рендерить".tr, ok: false); return }
            if renderBusy { reply("Рисуем рендер этого вида…".tr); return }
            // Голосом цену на кнопке не видели: бесплатно — сразу, иначе вопрос с ценой (кадр — в выбранной пропорции).
            // Цена ещё грузится — не спрашиваем «цена…», а просим повторить, когда баланс придёт.
            let hdPrice = StudioRenderPricing.hd()
            if hdPrice.isLoading {
                Task { await BillingCenter.shared.refresh() }
                reply("Баланс загружается…".tr, ok: false)
                return
            }
            if StudioRenderPricing.shortfall(hdPrice, balance: StudioRenderPricing.balance) != nil {
                billingOpen = true
                reply("Не хватает кредитов".tr, ok: false)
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
                reply("Рисую рендер…".tr)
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
        if mode == .outside, !studio.hasOutside { reply("Снаружи есть только у дома".tr, ok: false); return }
        if mode != .outside, studio.rooms.isEmpty { reply("В этом проекте нет комнат".tr, ok: false); return }
        setMode(ProStudioController.Mode(mode))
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
        let issue = studio.selection.flatMap { s in studio.issues[s.room]?.first { $0.items.contains(s.item) }?.text }
        let title = String(format: "Готово: %@ — %@".tr, placed.name.tr, studio.rooms[index].plan.name.tr.lowercased())
        reply(title, detail: issue ?? (StudioMoney.delta(delta) + " " + "в смете".tr), undoable: true)
    }

    private func voiceFinish(surface: AssistantSurface, query: String, room: String?) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = voiceRoom(room) else { return }
        studio.focus = index
        let before = studio.estimate.total
        if let source = StudioVoice.sameAs(query).flatMap({ studio.roomIndex(named: $0) }), source != index {
            guard studio.copyFinish(surface, from: source, to: index) else {
                reply(String(format: "Отделка уже как в комнате «%@»".tr, studio.rooms[source].plan.name.tr), ok: false)
                return
            }
            reply(studio.surfaceName(surface).tr + " — " + String(format: "как в комнате «%@»".tr, studio.rooms[source].plan.name.tr),
                  detail: "≈ " + StudioMoney.delta(studio.estimate.total - before) + " " + "в смете".tr, undoable: true)
            return
        }
        var applied: String?
        /// Цвета нет в каталоге, но он понятен («зелёный как мох», «#5D7F6D») — красим своим.
        var own: FinishSwatch? {
            guard let hex = Self.hexColor(query) ?? AssistantColors.hex(for: query) else { return nil }
            return FinishSwatch(id: "own-" + hex, name: query, hex: hex)
        }
        func names<T>(_ list: [T], id: (T) -> String, name: (T) -> String) -> [(id: String, name: String)] {
            list.flatMap { [(id: id($0), name: name($0)), (id: id($0), name: name($0).tr)] }
        }
        switch surface {
        case .floor:
            // Свои полы — тоже по названию, и первыми.
            let floors = UserMaterialStore.shared.items(for: .floor).map { FinishFloor(id: $0.key, name: $0.name) } + FinishCatalog.floors
            if let id = StudioMatch.best(query, in: names(floors, id: \.id, name: \.name)),
               let item = floors.first(where: { $0.id == id }) {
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
        if applied == nil, let own {
            switch surface {
            case .walls: studio.setWallPaint(own, room: index); applied = own.name
            case .ceiling: studio.setCeiling(own, room: index); applied = own.name
            case .skirting: studio.setSkirting(own.hex, room: index); applied = own.name
            case .floor: break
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
        // «Поставила, проход 1,1 м»: удобно ли вышло — важнее, чем сколько до стены.
        reply(String(format: "Сдвинуто: %@".tr, placed.name.tr),
              detail: studio.placeHint(s).map(ProStudioController.words) ?? String(format: "до стены %@ м".tr, PlanEditor.meters(gap)), undoable: true)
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
        if let number, number >= WallLetters.base {
            // «Стена Б»: сторона контура; из нескольких кусков — пусть покажут на плане.
            let found = WallNames.numbers(ofSide: number - WallLetters.base, in: studio.rooms[index].plan)
            return found.count == 1 ? found[0] : nil
        }
        if let number, number > 0 { return number }
        if let pick = studio.voiceWall, pick.room == index { return pick.number }
        return nil
    }

    /// «Стена Б» — как на плане, на странице комнаты и в чертежах.
    private func wallName(_ number: Int, room index: Int) -> String {
        WallNames(studio.rooms[index].plan).name(number)
    }

    /// Комната для правки стены: названная; без названия — комната стены, выбранной на 2D‑плане, иначе текущая.
    private func voiceWallRoom(_ room: String?, number: Int?) -> Int? {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return nil }
        if (room ?? "").trimmingCharacters(in: .whitespaces).isEmpty, number == nil || number == 0,
           let pick = studio.voiceWall, studio.rooms.indices.contains(pick.room) { return pick.room }
        return voiceRoom(room)
    }

    private func askWall(_ index: Int, question: String) {
        reply(question, detail: String(format: "Скажите её букву, например «%@», или коснитесь её на 2D‑плане".tr, MaketWalls.title(1)), ok: false)
        if studio.mode != .plan { withAnimation(modeAnimation) { studio.mode = .plan } }
        studio.planTool = .walls
    }

    private func voiceRemoveWall(room: String?, number: Int?) {
        guard let index = voiceWallRoom(room, number: number) else { return }
        guard let wall = voiceWallNumber(number, room: index) else { askWall(index, question: "Какую стену убрать?".tr); return }
        let removed = voicePlanEdit(index, title: String(format: "%@ убрана".tr, wallName(wall, room: index)), detail: "Двери и окна этой стены ушли вместе с ней".tr) {
            try PlanEditor.removeWall($0, number: wall)
        }
        if removed, studio.voiceWall?.room == index { studio.voiceWall = nil }
    }

    private func voiceWallLength(room: String?, number: Int, meters: Double) {
        guard let index = voiceWallRoom(room, number: number) else { return }
        guard let wall = voiceWallNumber(number, room: index) else { askWall(index, question: "Какую стену поменять?".tr); return }
        let length = meters > 50 ? meters / 100 : meters
        voicePlanEdit(index, title: wallName(wall, room: index) + " — " + PlanEditor.meters(length) + " " + "м".tr,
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
        if wall != nil, number == nil { askWall(index, question: "На какой стене?".tr); return }
        switch AssistantPlanVoice.newOpening(kind: kind, in: studio.rooms[index].plan, wall: number, width: width) {
        case .failure(let problem):
            reply(problem.localizedDescription, ok: false)
        case .success(let opening):
            voicePlanEdit(index, title: opening.name.tr + " · " + wallName(opening.side.number, room: index),
                          detail: String(format: "Ширина %@ · высота %@ м".tr, PlanEditor.meters(opening.spec.width), PlanEditor.meters(opening.spec.height))) {
                try AssistantPlanVoice.adding(opening, to: $0)
            }
        }
    }

    private func voiceRemoveOpening(kind: String?, room: String?, wall: Int?) {
        guard !studio.rooms.isEmpty else { reply("В этом проекте нет комнат".tr, ok: false); return }
        guard let index = wall == nil ? voiceWallRoom(room, number: nil) : voiceRoom(room) else { return }
        let named = wall == nil ? nil : voiceWallNumber(wall, room: index)
        if wall != nil, named == nil { askWall(index, question: "На какой стене?".tr); return }
        var candidates = AssistantPlanVoice.openings(kind: kind, in: studio.rooms[index].plan, wall: named)
        // Несколько — берём те, что на стене, выбранной на 2D‑плане.
        if wall == nil, candidates.count > 1, let pick = studio.voiceWall, pick.room == index {
            let onPicked = candidates.filter { $0.side.number == pick.number }
            if !onPicked.isEmpty { candidates = onPicked }
        }
        guard !candidates.isEmpty else { reply("Такого проёма здесь нет".tr, detail: roomLabel(index), ok: false); return }
        guard candidates.count == 1 else {
            let numbers = Array(Set(candidates.map { $0.side.number })).sorted()
            let places = numbers.map { wallName($0, room: index) }.joined(separator: ", ")
            reply("Какой именно?".tr, detail: String(format: "Есть в нескольких местах: %@. Скажите, на какой стене".tr, places), ok: false)
            return
        }
        let target = candidates[0]
        voicePlanEdit(index, title: AssistantPlanVoice.removedTitle(target.opening.segment.kind).tr,
                      detail: wallName(target.side.number, room: index)) { AssistantPlanVoice.removing(target, from: $0) }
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
            if let wall = feature.wall { text += " — " + wallName(wall, room: index) }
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
    /// draft, hd, 360, cine, walk, window, networks, measure, drawings, drawing-set, dxf, usdz, glb, estimate-pdf, camera-eye, camera-top,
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
        case "reel-clear":
            settingsOpen = false; shareAsk = false; sendOpen = false; plainDesign = nil; render = nil; designTarget = nil
            closeRenderCard()
            objectBus.sheetOpen = false
            if sheetDetent != .collapsed { collapseSheet() }
        case "settings": openView()
        case "light": openLight()
        case "sheet-full": openTab(sheetTab ?? lastTab ?? .furniture, detent: .full)
        case "sheet-close":
            if studio.panel != nil { withAnimation(.snappy) { studio.panel = nil } }
            if sheetDetent != .collapsed { collapseSheet() }
        case "estimate": openTab(.estimate)
        case "share": openSend()
        case "networks": showNetworks()
        case "measure": startMeasure()
        // «Поиск» живёт в «Мебели»: там же ищутся команды, комнаты и отделка.
        case "sheet-search": openTab(.furniture)
        case "share-plan": exportPlanImage()
        case "fit": fitView()
        case "mode-2d": setMode(.plan)
        case "mode-3d": setMode(.inside)
        case "mode-outside": setMode(.outside)
        case "ai-design": openDesign()
        case "draft": inThreeD { makeDraft() }
        // HD бесплатно — сразу; платно — карточка с ценой на кнопке (без согласия кредиты не тратятся).
        case "hd": inThreeD { if StudioRenderPricing.hd() == .free { startHD() } else { openRenderCard() } }
        case "360": openPhoto360()
        case "cine": openCine()
        // Строки «Выгрузки» и «Прогулки» из «Поиска» и голоса: то же, что пункты меню рельса.
        case "walk": openWalk()
        case "window": openWindowView()
        case "drawings": if canOpenDrawings { openDrawingSet() } else if !studio.rooms.isEmpty { exportDrawings() }
        case "drawing-set": openDrawingSet()
        case "dxf": if !studio.rooms.isEmpty { exportDXF() }
        case "usdz": export3D(.model)
        case "glb": export3D(.glb)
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
            try? await Task.sleep(nanoseconds: StudioReel.nap(1_000_000_000))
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

    /// «Фото 360°»: прогулка сразу показывает «Виды прогулки» — что даёт каждый, сколько стоит и сколько ждать.
    private func openPhoto360() {
        guard !studio.rooms.isEmpty else { return }
        StudioWalkWish.ways = true
        openWalk()
    }

    /// Камера плавно опускается к глазам (как ползунок «Глаза»); из плана — сначала в 3D.
    private func cameraToEyes() {
        guard !studio.rooms.isEmpty else { return }
        if studio.wholeHouse, studio.housePreset == .outside { withAnimation(modeAnimation) { studio.enterHouse(.inside) } }
        let rig = studio.cameraRig
        inThreeD {
            rig.finishHeightChange()
            // Встаём, откуда видно комнату; места нет — просто опускаемся там, где камера.
            if !studio.standInside() { rig.setHeightFraction(0, animated: true) }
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
        let halfWidth: CGFloat = 168, halfHeight: CGFloat = 33
        let top = topReserve + halfHeight
        let bottom = max(top, size.height - bottomBlock - 10 - halfHeight)
        let left = 8 + halfWidth
        let right = max(left, size.width - (wideLayout ? StudioChromeMetrics.railReserve : 8) - halfWidth)
        guard let point = target.point else {
            // Меню позвали не касанием: встаёт под верхними кнопками, комната под ним видна.
            return CGPoint(x: min(max(size.width / 2, left), right), y: min(top + (placeHeight > 0 ? placeHeight + 8 : 0), bottom))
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
        // «Отменить» успеть нажать: 10 секунд, как у общей плашки, с VoiceOver — вдвое.
        let seconds = max(UIAccessibility.isVoiceOverRunning ? 20 : 10, StudioMessageTime.seconds(text, voiceOver: UIAccessibility.isVoiceOverRunning))
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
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
                                       "walk", "window", "networks", "measure", "drawings", "drawing-set", "dxf", "estimate-pdf"]
        if needsRooms.contains(request) || request.hasPrefix(Self.catalogSearchPrefix), studio.rooms.isEmpty {
            reply("В этом проекте нет комнат".tr, ok: false); return
        }
        if request == "mode-outside", !studio.hasOutside { reply("Снаружи есть только у дома".tr, ok: false); return }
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
        case "render": key = "Рендер этого вида"
        case "settings": key = "Вид"
        case "networks": key = "Электрика и трубы"
        case "measure": key = "Рулетка"
        case "sheet-search": key = "Мебель"
        case "sheet-full": key = "Развернуть"
        case "sheet-close": key = "Свернуть"
        case "estimate": key = "Смета"
        case "share": key = "Отправить"
        case "share-plan": key = "Картинка плана"
        case "fit": key = "Показать целиком"
        case "mode-2d": key = "2D‑план"
        case "mode-3d": key = "3D"
        case "mode-outside": key = "Дом снаружи"
        case "ai-design": key = "ИИ‑дизайн комнаты"
        case "draft": key = "Картинка 3D"
        case "hd": key = "Рендер"
        case "360": key = "Открываю прогулку"
        case "cine": key = "Видеоролик прогулки"
        case "walk": key = "Открываю прогулку"
        case "window": key = "Вид из окна"
        case "drawings", "drawing-set": key = "Чертежи"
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
        case "lightBackground":
            AppearanceCenter.shared.setStudio(light: on)
            reply("Фон студии".tr + ": " + (on ? "Светлый" : "Чёрный").tr.lowercased())
            return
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
        case .credits(let n): return "Рендер".tr + " · " + CreditsText.count(n) + ". " + about
        case .loading: return "Рендер".tr + " · " + "цена…".tr + ". " + about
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
        StudioCard(icon: "house", title: "Здесь дом снаружи", text: "Фасад, кровля и участок. Комнаты снимаются отдельно.", close: nil) {
            StudioCardButton(title: "Снять комнату", icon: "camera.viewfinder", primary: true) { leave { AppNavigator.shared.go(.scanRoom) } }
        }
    }

    private var sampleBanner: some View {
        StudioCard(icon: "house", title: "Это пример дома", text: "Обойдите свой дом с улицы — и здесь будет он.", close: nil) {
            StudioCardButton(title: "Обойти дом", icon: "video", primary: true) { leave { AppNavigator.shared.go(.houseOutside) } }
        }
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

    // MARK: По фото и из файла

    /// «Мебель по фото»: предмет встаёт в комнату, а если на фото отделка — спрашиваем, куда её положить.
    private func recognize(_ image: UIImage, again: AILaunch? = nil) {
        guard let room = focusRoom else { return }
        let shown: AIPrice = MaketPrice.credits(.ownMaterial).map { .credits($0) } ?? .free
        let launch = again ?? paidLaunch(.ownMaterial, price: shown, room: room.plan)
        if sheetDetent == .full { collapseSheet() }
        studio.problem = nil
        recognizeTask?.cancel()
        recognizing = true
        recognizeTask = Task {
            // Отменённый запрос карточку не трогает: её уже убрала «Отмена», а новый запрос мог начаться.
            defer { if !Task.isCancelled { recognizing = false; recognizeTask = nil } }
            do {
                let item = try await launch.run { try await MaterialRecognizer.identifyItem(image, room: room.plan.name) }
                // Нажали «Отмена» — поздний ответ в комнату не ставим.
                guard !Task.isCancelled else { return }
                if item.isFinish {
                    // Он уже оплачен и сохраняется в «Моих».
                    if studio.closed { keepAway(item) } else { withAnimation(.snappy) { found = item } }
                    return
                }
                // Узнанный предмет остаётся в «Своих»: в другую комнату его поставят без второй оплаты.
                let piece = UserFurnitureStore.shared.add(item, source: UUID().uuidString).piece
                if studio.closed { placeAway(piece, in: room.id) } else { studio.addItemAtCenter(piece) }
                store.track("furniture_from_photo")
            } catch {
                // «Отмена» обрывает запрос (URLError.cancelled) — это не ошибка для человека.
                guard !Task.isCancelled else { return }
                let next = launch.next(after: error)
                explain(error, action: "Мебель по фото", price: MaketPrice.credits(.ownMaterial)) {
                    recognize(image, again: next)
                }
            }
        }
    }

    /// На фото оказалась отделка: куда её положить. Закрыли — материал остаётся в «Моих материалах».
    private func foundCard(_ item: PhotoItem) -> some View {
        let size = StudioNumber.length(item.tileWidthCM / 100) + " × " + StudioNumber.length(item.tileHeightCM / 100)
        return StudioCard(icon: "square.grid.2x2", title: item.title, text: String(format: "Это отделка. Один кусок — %@.".tr, size),
                          close: { closeFound(item) }) {
            VStack(spacing: 8) {
                if item.use != "floor" { StudioCardButton(title: "На стены", primary: true) { found = nil; lay(item, on: .wall) } }
                if item.use != "wall" { StudioCardButton(title: "На пол", primary: item.use == "floor") { found = nil; lay(item, on: .floor) } }
                if studio.selectedItem != nil { StudioCardButton(title: "На выбранный предмет") { found = nil; lay(item, on: .furniture) } }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func closeFound(_ item: PhotoItem) {
        withAnimation(.snappy) { found = nil }
        if keep(item, uses: Self.uses(item)) != nil { studio.toast = "Материал сохранён в «Отделке»".tr }
    }

    private static func uses(_ item: PhotoItem) -> [UserMaterial.Use] {
        switch item.use {
        case "floor": return [.floor]
        case "wall": return [.wall]
        default: return [.wall, .floor]
        }
    }

    /// Ответ пришёл, когда студия закрыта (или поверх неё прогулка): материал уже оплачен — он ждёт в «Отделке».
    private func keepAway(_ item: PhotoItem) {
        if keep(item, uses: Self.uses(item)) != nil { UndoCenter.shared.saved("Материал сохранён в «Отделке»") }
    }

    /// То же для предмета: он встаёт в сохранённый план своей комнаты, а не в копию закрытой студии.
    private func placeAway(_ piece: DesignFurniture, in room: UUID) {
        guard persist, !isDemo, let plan = store.planInAnyObject(room) else { return }
        let store = store
        let chosen = studio.rooms.first { $0.id == room }?.proposalID
        let away = ProStudioController(rooms: StudioRoom.rooms([plan], focus: (room: room, proposal: chosen)), title: plan.name, twin: nil,
                                       twinIsSample: true, plans: [plan], setting: studio.setting)
        away.mode = .plan
        away.onSave = { store.updatePlanInAnyObject($0) }
        away.add(piece)
        UndoCenter.shared.saved(String(format: "«%@» — в комнате".tr, piece.name.tr))
    }

    private func keep(_ item: PhotoItem, uses: [UserMaterial.Use]) -> UserMaterial? {
        UserMaterialStore.shared.add(image: item.image, name: item.title, uses: uses, width: item.tileWidthCM, height: item.tileHeightCM, price: nil)
    }

    /// Материал с фото — на стены или пол комнаты в фокусе, на выбранный предмет: один шаг «Отменить», смета считает и его.
    private func lay(_ item: PhotoItem, on use: UserMaterial.Use) {
        let both: [UserMaterial.Use] = use == .furniture ? [.furniture] : (item.use == "both" ? [.wall, .floor] : [use])
        guard let material = keep(item, uses: both) else {
            // Материал оплачен: карточка остаётся, можно попробовать ещё раз.
            withAnimation(.snappy) { found = item }
            studio.toast = "Не удалось сохранить фото материала".tr
            return
        }
        switch use {
        case .floor: studio.setFloor(FinishFloor(id: material.key, name: material.name), room: studio.focus)
        case .wall: if let finish = WallFinishCatalog.finish(material.key) { studio.setWallPattern(finish, room: studio.focus) }
        case .furniture: studio.materialSelected(material.key)
        }
        if use != .furniture, studio.mode == .outside { withAnimation(modeAnimation) { studio.mode = .inside } }
        Haptics.success()
        studio.toast = String(format: "«%@» — в комнате".tr, material.name)
        store.track("material_from_photo")
    }

    /// «Отмена» на карточке «ИИ смотрит на фото…»: запрос обрывается, студия снова доступна.
    private func cancelRecognize() {
        recognizeTask?.cancel()
        recognizeTask = nil
        recognizing = false
    }

    // MARK: Кадр «Картинка 3D» дома снаружи

    /// Дом снаружи — кадр того, что сейчас на экране (компас спрятан: ИИ превращает его в предмет): в пропорции `aspect`
    /// (весь вид экрана в кадре), без неё — 3:4.
    private func exteriorShot(_ twin: TwinSceneController, aspect: StudioRenderAspect?, long: CGFloat = 1536) -> UIImage? {
        let screen = aspect == nil ? CGSize(width: 3, height: 4) : stageSize
        return Self.framedShot(scene: twin.scene, camera: twin.cameraNode, screen: screen, ratio: aspect?.ratio ?? 0.75,
                               long: long, hidden: [twin.compass])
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
}

/// Чего ждут от прогулки, открытой из студии: одноразовая просьба, прогулка забирает её сама.
@MainActor enum StudioWalkWish {
    /// Сразу показать «Виды прогулки»: 3D, фото 360°, ролик — с ценой и временем.
    static var ways = false

    static func takeWays() -> Bool {
        defer { ways = false }
        return ways
    }
}

/// Комната, лучшие виды которой рисуют из студии.
private struct StudioCorners: Equatable {
    let plan: UUID
    let proposal: UUID
    let count: Int
    /// Когда сохранились прежние картинки: по этому видно, что появились новые.
    let before: Date?
}

/// Сумма сметы и чей это этаж: «+54 900 ₽» показывают только у своего.
private struct StudioPriceMark: Equatable {
    let level: Int
    let total: Double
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
                    Text(label.text).font(label.good == nil ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                        .foregroundStyle(label.good == nil ? Theme.onAccent : Theme.onScene).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        // Жёлтая, как всё выбранное в приложении; пока предмет ведут — красная или зелёная: мешает или удобно.
                        .background(label.good.map { $0 ? Theme.Day.success : Theme.Day.danger } ?? Theme.fill, in: MaketPlate())
                        .shadow(color: Theme.raisedShadowTight, radius: 4, y: 2)
                        .fixedSize()
                        .position(label.point)
                }
                if let label = labels.measure {
                    Text(label.text).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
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
/// Голос: вид мебели → запись каталога, сначала из подходящих комнате.
enum StudioVoice {
    /// «как в спальне», «такой же, как в кухне», «same as in the kitchen» → «спальне»; nil — просят не это.
    static func sameAs(_ query: String) -> String? {
        let text = query.lowercased().replacingOccurrences(of: "ё", with: "е")
        for mark in ["как в ", "как у ", "как на ", "same as in ", "like in ", "same as ", "como en ", "igual que en ", "和"] {
            guard let range = text.range(of: mark) else { continue }
            var name = String(text[range.upperBound...])
            for article in ["the ", "la ", "el "] where name.hasPrefix(article) { name.removeFirst(article.count) }
            name = name.replacingOccurrences(of: "一样", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " .,!?«»\"'"))
            if !name.isEmpty { return name }
        }
        return nil
    }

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
    static func forget(session: UUID) { keep { $0.session != session } }

    /// Комнату вернули.
    static func drop(_ room: UUID) { keep { $0.plan.id != room } }

    private static func keep(_ wanted: (Entry) -> Bool) {
        let entries = load(), kept = entries.filter(wanted)
        if kept.count != entries.count { save(kept) }
    }

    /// Снимки студий, которые уже не открыты: комната так и не вернулась в проект — стереть её насовсем.
    static func sweep(store: AppStore) {
        let entries = load()
        guard !entries.isEmpty else { return }
        let kept = entries.filter { live.contains($0.session) }
        // Комнату могли вернуть «Отменить», а открыт теперь другой объект: ищем её во всех.
        for entry in entries where !live.contains(entry.session) && store.planInAnyObject(entry.plan.id) == nil {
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
