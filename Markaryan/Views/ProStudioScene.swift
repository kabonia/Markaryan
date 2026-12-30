import SwiftUI
import SceneKit
import Combine

// MARK: - 3D‑студия на весь экран: квартира целиком, предметы, отделка, замер; снаружи — дом и участок

/// Комната в студии: сохранённый план (в своих координатах) и концепция, которую правим; как комната стоит в квартире.
struct StudioRoom: Identifiable {
    var plan: FloorPlan
    var proposalID: UUID?
    /// Поворот (рад, x к y) и сдвиг: координаты комнаты → координаты квартиры.
    let turn: Double
    let shift: PlanPoint
    /// +1 при каждой правке плана (2D, «Списком») — отмена по нему понимает, что комнату надо перестроить.
    var revision = 0
    var id: UUID { plan.id }

    var proposalIndex: Int? { proposalID.flatMap { id in plan.proposals.firstIndex { $0.id == id } } }
    var proposal: DesignProposal? { proposalIndex.map { plan.proposals[$0] } }
    var furniture: [DesignFurniture] { proposal?.furniture ?? [] }

    func toApartment(_ p: PlanPoint) -> PlanPoint {
        let c = cos(turn), s = sin(turn)
        return PlanPoint(x: p.x * c - p.y * s + shift.x, y: p.x * s + p.y * c + shift.y)
    }

    func toRoom(_ q: PlanPoint) -> PlanPoint {
        let c = cos(turn), s = sin(turn), x = q.x - shift.x, y = q.y - shift.y
        return PlanPoint(x: x * c + y * s, y: -x * s + y * c)
    }

    /// Комнаты квартиры (одного этажа) на своих местах; одна комната — как есть. `focus` — комната и концепция, с которой открыли.
    /// `level` — этаж (nil — этаж комнаты в фокусе). У дома в несколько этажей раскладка общая: этажи стоят друг над другом.
    static func rooms(_ plans: [FloorPlan], focus: (room: UUID, proposal: UUID?)?, level wanted: Int? = nil) -> [StudioRoom] {
        guard !plans.isEmpty else { return [] }
        let level = wanted ?? plans.first { $0.id == focus?.room }?.level ?? plans[0].level ?? 0
        let floorPlans = plans.count > 1 ? plans.filter { ($0.level ?? 0) == level } : plans
        let levels = Set(plans.map { $0.level ?? 0 })
        func chosen(_ plan: FloorPlan) -> UUID? {
            if plan.id == focus?.room, let id = focus?.proposal, plan.proposals.contains(where: { $0.id == id }) { return id }
            return plan.proposals.last?.id
        }
        guard floorPlans.count > 1 || (levels.count > 1 && !floorPlans.isEmpty) else {
            return floorPlans.map { StudioRoom(plan: $0, proposalID: chosen($0), turn: 0, shift: PlanPoint(x: 0, y: 0)) }
        }
        let laid: [ApartmentLayout.Room]
        if levels.count > 1 {
            let whole = Apartment(id: plans[0].apartmentID ?? plans[0].id, name: plans[0].apartmentName ?? "", rooms: plans)
            laid = ApartmentLayout(whole, level: level).rooms
        } else {
            let apartment = Apartment(id: floorPlans[0].apartmentID ?? floorPlans[0].id, name: floorPlans[0].apartmentName ?? "", rooms: floorPlans)
            laid = apartment.layout.rooms
        }
        return floorPlans.enumerated().map { index, plan in
            let target = laid.first { $0.id == plan.id }?.plan.floorPolygon ?? (laid.indices.contains(index) ? laid[index].plan.floorPolygon : plan.floorPolygon)
            let (turn, shift) = transform(from: plan.floorPolygon, to: target)
            return StudioRoom(plan: plan, proposalID: chosen(plan), turn: turn, shift: shift)
        }
    }

    /// Поворот и сдвиг, которые переводят контур комнаты в его место в квартире (по двум дальним точкам).
    static func transform(from a: [PlanPoint], to b: [PlanPoint]) -> (Double, PlanPoint) {
        guard a.count >= 2, b.count == a.count else { return (0, PlanPoint(x: 0, y: 0)) }
        let far = a.indices.max { a[$0].distance(to: a[0]) < a[$1].distance(to: a[0]) } ?? 1
        guard a[far].distance(to: a[0]) > 0.05 else { return (0, PlanPoint(x: b[0].x - a[0].x, y: b[0].y - a[0].y)) }
        let turn = atan2(b[far].y - b[0].y, b[far].x - b[0].x) - atan2(a[far].y - a[0].y, a[far].x - a[0].x)
        let c = cos(turn), s = sin(turn)
        return (turn, PlanPoint(x: b[0].x - (a[0].x * c - a[0].y * s), y: b[0].y - (a[0].x * s + a[0].y * c)))
    }
}

/// «Сюда встанет»: где встанет предмет каталога по касанию плитки — пунктир на плане (2D) и на полу (3D).
/// `center` и `rotation` — в координатах комнаты `room`, как у `DesignFurniture` (x, y; градусы по часовой).
struct StudioLanding: Equatable {
    var room: Int
    var center: PlanPoint
    var width: Double
    var depth: Double
    var rotation: Double
    /// Название предмета каталога (русский ключ); nil — место «вообще» (0,6 × 0,6 м).
    var title: String?

    /// Место прямоугольником в координатах комнаты.
    var footprint: PlanRect { PlanRect(center: center, width: width, depth: depth, rotation: rotation * .pi / 180) }

    /// Углы места в координатах квартиры (так рисует план); пусто — комнаты нет.
    func apartmentCorners(in rooms: [StudioRoom]) -> [PlanPoint] {
        guard rooms.indices.contains(room) else { return [] }
        return footprint.corners.map(rooms[room].toApartment)
    }
}

/// Где стоит камера студии и куда смотрит — для «360° здесь»: точка пола и направление взгляда в координатах комнаты
/// `room` (как у прогулки: `yaw` — радианы, взгляд — (cos yaw, sin yaw)).
struct StudioEyePosition: Equatable {
    var room: Int
    var point: PlanPoint
    var yaw: Double
}

/// Подписи в 3D отдельно от студии: они двигаются с камерой 30 раз в секунду — панели при этом не перерисовываются.
@MainActor
final class StudioLabels: ObservableObject {
    @Published var selection: ProStudioController.ScreenLabel?
    @Published var measure: ProStudioController.ScreenLabel?
}

@MainActor
final class ProStudioController: NSObject, ObservableObject {
    struct Selection: Equatable { var room: Int; var item: Int }
    struct ScreenLabel: Equatable {
        var text: String
        var point: CGPoint
        /// Подсказка о месте предмета: true — удобно, false — мешает; nil — просто размер.
        var good: Bool?
    }
    /// Коснулись пола, стены или потолка в 3D: внизу встают материалы именно этой поверхности (`StudioSurfaceStrip`).
    struct SurfacePick: Equatable { var room: Int; var surface: AssistantSurface }

    enum Mode: String, CaseIterable, Identifiable {
        case inside, outside, plan
        var id: String { rawValue }
        var title: String { switch self { case .inside: return "3D"; case .outside: return "Снаружи"; case .plan: return "2D" } }
    }

    enum Tool: String, CaseIterable, Identifiable {
        case select, library, walls, windows, finish, light, measure
        var id: String { rawValue }
        var title: String {
            switch self {
            case .select: return "Выбор"
            case .library: return "Мебель"
            case .walls: return "Стены"
            case .windows: return "Окна"
            case .finish: return "Отделка"
            case .light: return "Свет"
            case .measure: return "Замер"
            }
        }
        var icon: String {
            switch self {
            case .select: return "cursorarrow"
            case .library: return "sofa"
            case .walls: return "square.split.2x2"
            case .windows: return "window.vertical.closed"
            case .finish: return "paintbrush"
            case .light: return "lightbulb"
            case .measure: return "ruler"
            }
        }
    }

    enum OutTool: String, CaseIterable, Identifiable {
        case facade, roof, windows, fence, yard, sun
        var id: String { rawValue }
        var title: String {
            switch self {
            case .facade: return "Фасад"
            case .roof: return "Кровля"
            case .windows: return "Окна"
            case .fence: return "Забор"
            case .yard: return "Участок"
            case .sun: return "Солнце"
            }
        }
        var icon: String {
            switch self {
            case .facade: return "house"
            case .roof: return "triangle"
            case .windows: return "window.vertical.closed"
            case .fence: return "square.split.bottomrightquarter"
            case .yard: return "tree"
            case .sun: return "sun.max"
            }
        }
    }

    enum MeasureKind: String, CaseIterable, Identifiable {
        case length, area, height
        var id: String { rawValue }
        var title: String { switch self { case .length: return "Длина"; case .area: return "Площадь"; case .height: return "Высота" } }
    }

    @Published var rooms: [StudioRoom]
    @Published var mode: Mode = .inside { didSet { if mode != oldValue { modeChanged(from: oldValue) } } }
    /// Старые инструменты (снимки экрана, демо) переводятся в новые панели; в 3D остаются «Выбор» и «Рулетка».
    @Published var tool: Tool = .select {
        didSet {
            guard tool != oldValue else { return }
            if let mapped = toolChanged() { tool = mapped }
        }
    }
    @Published var outTool: OutTool = .facade { didSet { twin?.showNorth(outTool == .sun) } }
    @Published var selection: Selection? { didSet { selectionChanged(from: oldValue) } }
    @Published var surfacePick: SurfacePick? { didSet { if surfacePick != oldValue { refreshMarkers() } } }
    @Published var focus = 0 {
        didSet {
            if focus != oldValue {
                // Полоса материалов — у комнаты, которой коснулись: перешли в другую — её образцы легли бы сюда.
                if let pick = surfacePick, pick.room != focus { surfacePick = nil }
                refreshLanding()
            }
            refreshMarkers()
        }
    }
    @Published var measureKind: MeasureKind = .length { didSet { clearMeasure() } }
    @Published private(set) var measure: [SIMD3<Float>] = []
    @Published private(set) var measureText: String?
    @Published private(set) var areaRoom: Int?
    let labels = StudioLabels()
    private var dragText: String?
    /// Пока предмет ведут — что с ним не так на этом месте: «Дверца не откроется», «Проход 55 см — узко». nil — всё хорошо.
    @Published private(set) var dragHint: PlacementHint?
    /// Когда подсказку считали в последний раз: чаще восьми раз в секунду не нужно.
    private var dragHintAt = 0.0
    private var dragSpace: LayoutSpace?
    /// Предмет, каким он был, когда его взял палец: от него считаются привязки (отвели от стены — поворот прежний, как на плане).
    private var itemDragBase: DesignFurniture?
    /// Где палец взял предмет: высота точки касания и сдвиг от неё до середины предмета — предмет идёт за пальцем.
    private var itemDragGrab: (height: Float, offset: PlanPoint)?
    /// Точка, где палец лёг на выбранный предмет (до порога жеста «вести»).
    private var itemGrabPoint: CGPoint?
    /// Где был палец, когда начал вести предмет: пока он не отошёл на 4 точки (удержание), предмет стоит как стоял —
    /// сетка и привязки не сдвигают его без движения пальца.
    private var itemDragOrigin: CGPoint?
    /// Пока предмет ведут: линии выравнивания с соседями (координаты квартиры) — зелёный пунктир, как на плане.
    private var itemDragGuides: [(PlanPoint, PlanPoint)] = []
    /// Штрихи этого пунктира: толщина в точках экрана, как у рамки.
    private var guideDashes: [SCNNode] = []
    @Published var evening = false {
        didSet {
            guard evening != oldValue else { return }
            // Маршруты снимков ставят «вечер» напрямую — ползунок света едет следом.
            if evening, daylightHour < 19.5 { syncingDaylight = true; daylightHour = 20.5; syncingDaylight = false }
            if !evening, daylightHour >= 19.5 { syncingDaylight = true; daylightHour = 14; syncingDaylight = false }
            quality.rest()
            turnRooms()
            applyLight()
        }
    }
    /// Время суток в 3D (6…23): солнце, его цвет и сила; с 19:30 — вечер с тёплыми лампами.
    @Published var daylightHour = 14.0 { didSet { if daylightHour != oldValue, !syncingDaylight { applyDaylight() } } }
    private var syncingDaylight = false
    /// 3D → 2D: сцена ещё видна, пока камера поднимается «сверху» (холст плана проявляется поверх).
    @Published private(set) var morphHold = false
    private var morphToken = 0
    var morphHome: (position: SIMD3<Float>, orientation: simd_quatf, pivot: SCNVector3)?
    /// Стены уже «выросли» в этой студии (только при первом входе в 3D).
    private var wallsRisen = false
    /// Солнце снаружи: час дня 21 июня (6–21).
    @Published var sunHour = 13.0 { didSet { applySun() } }
    /// Размер холста — кадр под вертикальный экран телефона (или iPad).
    /// Первый размер от SwiftUI бывает промежуточным — кадр пересчитывается при каждом новом размере экрана, но ракурс,
    /// который выбрали сами, остаётся (iPad повернули, потянули границу окна).
    var canvasSize: CGSize = .zero {
        didSet {
            guard canvasSize != oldValue else { return }
            if mode == .inside, let index = framedRoomIndex() { frameRoom(index); return }
            guard mode == .outside || oldValue.width < 10 || cameraIsFramed() else { updateLens(); return }
            needsFraming = true
            frameIfNeeded()
        }
    }
    private var needsFraming = true
    /// Точка, вокруг которой крутится камера (середина кадра).
    var pivot = SCNVector3(0, 0, 0)
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    /// SceneKit нарисовал первый кадр 3D (один раз за жизнь студии). До него вид прозрачный: на первом открытии после
    /// установки шейдеры собираются несколько секунд — экран держит над 3D заставку «Строим 3D…».
    @Published private(set) var sceneDrawn = false
    /// В сцене уже стоит хоть одна комната. Ставится на главном потоке, читается потоком рендера.
    nonisolated(unsafe) private(set) var hasRoomNode = false

    // MARK: Студия как приложение: 2D, панели, слои, этажи, смета
    @Published var planTool: StudioPlanTool = .select { didSet { if planTool != .select, planTool != oldValue { selection = nil } } }
    @Published var openingTemplate = PlanEditor.OpeningSpec.window(wall: 0, from: 0)
    @Published var layers = StudioLayers() { didSet { if layers != oldValue { applyLayers() } } }
    /// «Скан как есть»: готовые узлы цветных моделей комнат (по папке модели) и те, что сейчас читаются с диска.
    private var scanNodes: [String: SCNNode] = [:]
    /// Предметы сканов (без сеток): по ним слой показывает то же, что выбрано в просмотре модели.
    private var scanItems: [String: [RoomModelItem]] = [:]
    /// Что показано в каждом скане: как выбрано в просмотре модели или здесь, в «Этажах».
    private var scanShown: [String: RoomScan3DStore.Shown] = [:]
    private var scanLoading: Set<String> = []
    /// Не прочиталась — второй раз не читаем, пока слой не включат заново.
    private var scanFailed: Set<String> = []
    /// «Этажи» → под «Скан как есть»: слои предметов, что есть в показанных сканах этажа, и включён ли каждый.
    @Published private(set) var scanLayers: [StudioScanLayer] = []
    @Published var panel: StudioPanel?
    @Published var finishSurface: AssistantSurface = .floor
    @Published var brush = false
    @Published var coachStep: Int?
    @Published var inspectorExpanded = false
    @Published var toast: String?
    /// Собираются все этажи дома: плашка с крутилкой, пока не готово.
    @Published var houseBuilding = false
    /// Какой вид дома показать, когда он соберётся.
    var housePending = StudioHousePreset.outside
    /// Показать дом живой сценой; false — её нет, дом рисует студия. Ставит экран студии.
    var liveHouse: (() -> Bool)?
    /// Ошибка: сама не исчезает — крестик и, где уместно, «Повторить».
    @Published var problem: StudioProblem?
    func fail(_ text: String, price: Int? = nil, other: StudioProblemWay? = nil, retry: (() -> Void)? = nil) {
        toast = nil
        problem = StudioProblem(text: text, price: price, retry: retry, other: other)
        Haptics.warning()
    }
    /// Снимки экрана и голос: открыть лист студии по имени — «render», «settings», «sheet-furniture», «sheet-full».
    @Published var openRequest: String?
    @Published var cameraPreset: CameraPreset? = .corner
    /// Стена, выбранная на 2D‑плане (карточка «Стены»), — для голоса: «убери эту стену», «сделай её 3 метра».
    var voiceWall: StudioWallPick?
    /// Итог последней голосовой команды (`ProStudioView.reply`) — экран помощника возвращает его голосу.
    var voiceOutcome: AssistantOutcome?
    /// +1 при каждой правке, отмене, возврате, смене этажа — ключ кэшей 2D‑холста.
    @Published var revision = 0 { didSet { if layers.networks { refreshNetworks() } } }
    @Published private(set) var level = 0
    @Published private(set) var estimate = StudioEstimate.empty
    @Published var issues: [Int: [LayoutIssue]] = [:]
    /// Все планы проекта (все этажи); пусто — только комнаты `rooms`.
    var plans: [FloorPlan] = []
    private(set) var levels: [Int] = []
    var flagged: [Int: Set<Int>] { issues.mapValues { Set($0.flatMap(\.items)) } }
    /// Слой «Сети»: схема из «Инженерных сетей» для 2D (координаты квартиры) и узел трасс в 3D.
    @Published private(set) var networkDrawing = StudioNetworkDrawing()
    /// Схема считается (у большого дома — секунду‑две).
    @Published private(set) var networksBusy = false
    /// Слои сетей, убранные касанием по легенде («Силовая», «ХВС»…).
    @Published var networksHidden: Set<EngLayer> = [] {
        didSet { if networksHidden != oldValue, layers.networks, let ready = networksPlan { showNetworks(ready.plan, key: ready.key) } }
    }
    /// Настройки и ручные правки схемы объекта — те же, что на экране «Инженерные сети» (`EngineeringSettings`).
    var networkSettings = EngineeringSettings.Saved()
    /// Нормы схемы: выбранные в настройках или по региону объекта (как на экране «Инженерные сети»).
    var networkStandard = EngStandard.ru
    let networksNode = SCNNode()
    private var networksPlan: (key: Int, plan: EngineeringPlan)?
    private var networksTask: Task<Void, Never>?
    /// Ключ схемы, которая считается сейчас, и той, что уже на экране.
    private var networksPending: Int?
    private var networksShown: Int?
    private var networksToken = 0

    // MARK: Весь дом (ProStudioHouse.swift)
    /// «Весь дом»: все этажи на своей высоте вокруг этажа `level` (он правится); остальные — коробками, фасады и участок.
    @Published var wholeHouse = false
    @Published var housePreset: StudioHousePreset = .outside
    let houseStage = StudioHouseStage()

    @Published var title: String
    let scene = SCNScene()
    let camera = SCNNode()
    /// Своё управление камерой: вращение, сдвиг, щипок к точке, инерция, упоры (StudioCameraRig.swift).
    let cameraRig = StudioCameraRig()
    /// Качество картинки: полное у всех, медленно рисуется — само ступенью ниже (`SceneQuality`).
    private(set) lazy var quality = SceneQualityWatch { [weak self] level in self?.showQuality(level) }
    /// Дом снаружи: свой обмер или пример.
    @Published private(set) var twin: TwinSceneController?
    @Published private(set) var twinIsSample: Bool
    /// Обмер своего дома ещё считается или его сейчас не достать — «Снаружи» говорит об этом, а не показывает чужой дом.
    @Published var houseChoice: StudioHouseChoice = .own
    /// Свой дом пришёл, когда студия уже открыта (обмер лежал на сервере).
    func attachHouse(_ house: TwinSceneController) {
        house.showNorth(outTool == .sun)
        twin = house
        twinIsSample = false
        houseChoice = .own
        applySun()
        if mode == .outside { needsFraming = true; frameIfNeeded() }
    }
    /// Тип объекта: у квартиры и помещения нет дома снаружи, «Вся квартира» без фасадов и кровли.
    let setting: ObjectSetting
    /// Из окон верхнего уровня видно дальше, чем с нижнего.
    private var street: WindowStreet {
        guard setting.kind.inBuilding else { return .garden }
        return WindowStreet(BackdropPlan.view(for: setting, floor: setting.floorNumber + (levels.firstIndex(of: level) ?? 0)))
    }
    var onSave: ((FloorPlan) -> Void)?
    /// +1 — комната сохранена: экран показывает галочку «Сохранено».
    @Published var savedTick = 0
    /// Экран студии закрыт (задачи, начатые в ней, ещё могут закончиться).
    var closed = false
    weak var view: SCNView?

    let roomsNode = SCNNode()
    /// Узлы комнат этажа «room-N» по id плана.
    private var roomNodes: [UUID: SCNNode] = [:]
    /// Комнаты, чьё 3D ещё не собрано или отстало от плана (id плана): их собирает `syncInterior`.
    private var staleRooms: Set<UUID> = []
    /// Поверх открыт живой дом: комнаты в 3D пока не собираются — две сцены сразу съели бы память.
    @Published var roomsHeld = false { didSet { if oldValue, !roomsHeld { syncInterior() } } }
    let marker = SCNNode()
    /// Мягкая тень под квартирой (`refreshGroundShadow`).
    let groundShadow = SCNNode()
    private var groundShadowKey = 0
    /// Вечерняя тема приложения: фон сцены — графит.
    var dark = false {
        didSet {
            guard dark != oldValue else { return }
            refreshBackdrop()
            refreshMarkers()
        }
    }
    /// «Рендер» открыт: где стояла камера до него и куда её поставила рамка кадра (`StudioRenderFraming.swift`).
    var renderHome: StudioRenderHome?
    let ambient = SCNNode()
    let sun = SCNNode()
    private let eveningLights = SCNNode()
    /// Свет комнаты, в которой стоит камера у глаз, — от её же окон (`StudioRealism`).
    let insideLight = StudioInsideLight()
    /// Комната, освещённая сейчас; nil — ровный свет макета.
    var litRoom: Int?
    /// Снимается эскиз для ИИ: ровный свет, без отражений и накладок.
    var sketching = false { didSet { if sketching != oldValue { relight(); applyLayers() } } }
    /// Ровный свет: эскиз для ИИ и самый слабый iPhone.
    private var flatLight: Bool { sketching || quality.level == .plain }
    private var flatShown = false
    private var followedAt: TimeInterval = 0
    private var history: [[StudioRoom]] = []
    private var redoStack: [[StudioRoom]] = []
    /// «Отменить» и «Вернуть» других этажей: смена этажа откладывает историю своего этажа сюда, а не стирает её.
    private var parkedHistory: [Int: (undo: [[StudioRoom]], redo: [[StudioRoom]])] = [:]
    /// Планы, какими их взяли из хранилища или записали в него последний раз: по ним видно, что дописал туда скан.
    private var taken: [UUID: FloorPlan] = [:]
    /// Концепция, выбранная у комнаты (id плана → id концепции), — для этажей, с которых ушли.
    private(set) var proposalChoices: [UUID: UUID] = [:]
    /// «Отменить» и «Вернуть» (и `editCount`), какими они были до жеста над предметом (вести, крутить, тянуть за угол) или
    /// выбора отделки: правки не вышло — всё снова как было (`dropGestureStep`). nil — такого шага нет (после него была
    /// другая правка, «Отменить», «Вернуть» или смена этажа).
    private var gestureStacks: (undo: [[StudioRoom]], redo: [[StudioRoom]], edits: Int)?
    /// Сколько шагов «Отменить» записано за жизнь студии (пустой шаг жеста или отделки не считается): голос сравнивает до
    /// и после команды — давать ли «Отменить» в ответе.
    private(set) var editCount = 0
    private var batching = false
    /// Правка внутри `batch` правда что‑то поменяла (`commit` вернул true).
    private var batchChanged = false
    /// Шаг «Отменить», который только что сделала `replacePlan` (первая сторона общей двери). Вторая сторона
    /// присоединяется к нему, только если он сделан этой же правкой; иначе у неё свой шаг (и «Вернуть» сбрасывается).
    private var replaceStep: Int?
    private var dragging = false
    private var rotationBase: Double?
    /// Угол пальцев (градусы), на котором поворот вышел из мёртвой зоны; nil — пальцы ещё в ней (щипок не крутит предмет).
    private var rotationArm: Double?
    /// Палец привязал предмет (к стене, к соседу) — щелчок один раз.
    var snapEngaged = false
    /// Правки из листа предмета: частые шаги одного поля подряд — один шаг «Отменить».
    private var editStreak: (key: String, selection: Selection, at: Date)?
    /// «Вид и привязки» (StudioPrefs): «Скрыть мебель» прячет предметы в 3D сразу.
    private var prefsWatch: Set<AnyCancellable> = []
    /// Студия на экране (её ставит ProStudioView), а не витрина на главной: только здесь действует «Скрыть мебель».
    var followsViewPrefs = false { didSet { if followsViewPrefs != oldValue { applyLayers(); refreshMarkers() } } }
    /// Рамку в `StudioAnchor` написала эта студия (другая, например витрина на главной, её не стирает).
    private var anchorOwned = false
    /// «От двери»: эта комната строится изнутри (стены целиком).
    var eyeRoom: Int?
    /// «Угол»: какой угол сейчас (0…3), повторное нажатие — следующий.
    var corner = 0
    /// Камера опустилась к глазам внутри квартиры: все комнаты этажа — изнутри (стены во всю высоту, потолок).
    private(set) var eyeLevelInside = false
    /// Комнаты, которые сейчас стоят изнутри (id плана) — что перестроить при смене «сверху» ↔ «у глаз».
    private var interiorBuilt: Set<UUID> = []
    /// Фоновая перестройка комнат (к глазам и обратно): новый заказ отменяет прежний.
    private var interiorToken = 0
    /// Поза камеры после «Вписать»: свободная область поменялась, а камеру не трогали — модель вписывается заново.
    var framedPose: (position: SIMD3<Float>, orientation: simd_quatf)?
    /// Комната, которую вписал `frameRoom` (id плана), и где встала камера: хром сдвинулся, а камеру не трогали — комната
    /// вписывается в новую свободную область (лист опустился уже после «Показать в 3D»).
    var framedRoom: (room: UUID, eye: SIMD3<Float>)?
    /// Касание угла рамки выбранного (номер угла) — палец тянет размер, а не двигает предмет.
    var pendingCorner: Int?
    /// Тянут угол рамки: какой угол, предмет и масштаб его узла до начала.
    var resizing: (corner: Int, room: Int, item: Int, start: DesignFurniture, scale: SCNVector3, changed: Bool)?
    /// Рамка выбранного в 3D: стороны (толщина в точках экрана) и ручки — масштаб под камеру 30 раз в секунду.
    private var selectionBars: [SCNNode] = []
    private var screenSized: [(node: SCNNode, points: CGFloat)] = []
    /// Ручки углов рамки выбранного: у мелкого на экране предмета они спрятаны — палец двигает его, а не тянет размер.
    private var selectionHandles: [SCNNode] = []
    /// Предмет каталога для «Сюда встанет» (nil — место вообще): место пересчитывается, когда камера встала или комната сменилась.
    var landingEntry: FurnitureCatalog.Entry?
    /// «Сюда встанет» (CATALOG ставит при открытой вкладке «Мебель»): пунктир на полу (3D) и на плане (2D).
    @Published var landing: StudioLanding? { didSet { if landing != oldValue { refreshMarkers() } } }
    /// Края экрана, занятые хромом (координаты экрана): 3D вписывает модель и держит выбранный предмет в остальной области.
    var stageInsets: UIEdgeInsets = .zero { didSet { if stageInsets != oldValue { stageInsetsChanged(from: oldValue) } } }
    // MARK: Каталог в 3D (ProStudioSceneCatalog.swift)
    /// Плитку каталога ведут над 3D: пока ведут (`dropHovering`), пунктир «сюда встанет» — под пальцем (`dropGhost`;
    /// nil — палец мимо комнат), а не место по касанию.
    var dropGhost: StudioLanding?
    var dropHovering = false
    /// Отложенная перепроверка «сюда встанет», когда камера долетит: новая отменяет прежнюю.
    var landingRecheck = 0
    /// Предмет меняется пальцем (размер за угол рамки в 3D): данные — сразу, модель перестроится по `commit`.
    func setFurnitureLive(_ value: DesignFurniture, room: Int, item: Int) {
        guard rooms.indices.contains(room), let index = rooms[room].proposalIndex, rooms[room].furniture.indices.contains(item) else { return }
        rooms[room].plan.proposals[index].furniture[item] = value
    }
    /// Второе касание пола комнаты в фокусе (3D) — меню комнаты: номер и точка касания в координатах экрана.
    var onRoomMenu: ((_ room: Int, _ point: CGPoint) -> Void)?
    /// Последнее касание пола (комната, время): меню — по второму касанию той же комнаты, а не по двойному (приближение).
    private var floorTap: (room: Int, time: CFTimeInterval)?
    /// Отложенное меню комнаты: любое новое касание его отменяет.
    private var roomMenuToken = 0
    /// Комнату убрали из проекта («Удалить комнату» или «Отменить» её добавления). «Отменить» удаления вернёт её
    /// через `onSave` — поэтому её файлы (скан, рендеры) пока не стираются: это `deletedRooms`, при закрытии студии.
    var onDelete: ((FloorPlan) -> Void)?
    /// «Отменить» вернула удалённую комнату: стирать её файлы больше не нужно.
    var onRestore: ((UUID) -> Void)?
    /// Удалённые в этой студии и не возвращённые комнаты — стереть насовсем (с файлами), когда студию закрывают.
    var deletedRooms: [FloorPlan] = []
    // MARK: Комнаты этажа (ProStudioSceneRooms.swift)
    /// +1 — 2D‑план приближает комнату в фокусе (`StudioPlanCanvas(roomFocusToken:)`); поднимает `frameRoom` на плане.
    @Published var roomFocusToken = 0
    // Последний выбранный материал каждой поверхности — для кисти.
    private(set) var lastFloor: FinishFloor?
    private(set) var lastWall: (paint: FinishSwatch?, pattern: WallFinish?) = (nil, nil)
    private(set) var lastCeiling: FinishSwatch?
    private(set) var lastSkirting: String?

    init(rooms: [StudioRoom], title: String, twin: TwinSceneController?, twinIsSample: Bool, startOutside: Bool = false,
         plans: [FloorPlan] = [], setting: ObjectSetting = .demoHouse) {
        self.rooms = rooms
        self.title = title
        self.twin = twin
        self.twinIsSample = twinIsSample
        self.setting = setting
        self.plans = plans.isEmpty ? rooms.map(\.plan) : plans
        super.init()
        taken = Dictionary(self.plans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        watchPrefs()
        watchEyeLevel()
        levels = Array(Set(self.plans.map { $0.level ?? 0 })).sorted()
        level = rooms.first?.plan.level ?? 0
        setupScene()
        buildRooms()
        frameCamera(top: false)
        // Вокруг дома — тот же бетон, что вокруг комнат; «Север» — только на вкладке «Солнце».
        twin?.showNorth(false)
        applySun()
        refreshDerived()
        // «Снаружи» — только если есть дом снаружи (у квартиры его нет).
        if (startOutside || rooms.isEmpty), twin != nil { mode = .outside }
    }

    // MARK: Сцена

    private func setupScene() {
        scene.background.contents = Self.stage(dark: false)
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        scene.rootNode.addChildNode(ambient)
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.castsShadow = true
        sun.light?.orthographicScale = 30
        scene.rootNode.addChildNode(sun)
        scene.rootNode.addChildNode(insideLight.root)
        scene.rootNode.addChildNode(roomsNode)
        networksNode.name = "networks"
        networksNode.isHidden = true
        roomsNode.addChildNode(networksNode)
        scene.rootNode.addChildNode(eveningLights)
        scene.rootNode.addChildNode(marker)
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = CGFloat(StudioLens.overview)
        camera.camera?.zNear = 0.05
        camera.camera?.zFar = 400
        camera.name = "studioCamera"
        if let lens = camera.camera { StudioLook.apply(quality.level, to: lens) }
        scene.rootNode.addChildNode(camera)
        groundShadow.name = "studioGroundShadow"
        scene.rootNode.addChildNode(groundShadow)
    }

    /// Квартира: каждая комната — своей сценой (как в 3D комнаты: стены по пояс, мебель, отделка), на своём месте.
    /// Собираются в фоне; пока идёт сборка, на экране прежние узлы тех комнат, что остались, а не пустое место.
    func buildRooms() {
        let ids = Set(rooms.map(\.id))
        for (id, node) in roomNodes where !ids.contains(id) {
            node.removeFromParentNode()
            roomNodes[id] = nil
        }
        for (index, room) in rooms.enumerated() { roomNodes[room.id].map { Self.place($0, room, index: index) } }
        interiorBuilt.formIntersection(ids)
        staleRooms = ids
        refreshGroundShadow()
        applyLight()
        applyLayers()
        refreshMarkers()
        syncInterior()
    }

    /// Комната изнутри (стены целиком, потолок): «От двери» — одна, камера у глаз внутри квартиры — все.
    /// В разрезе дома («В разрезе») — тоже: стены во всю высоту, потолки спрятаны (`applyLayers`).
    private func wantsInterior(_ index: Int) -> Bool { eyeRoom == index || eyeLevelInside || dollhouse }

    /// Собранный узел комнаты — вместо прежнего.
    private func show(_ node: SCNNode, room id: UUID, interior: Bool) {
        turn(node, interior: interior)
        roomNodes[id]?.removeFromParentNode()
        roomNodes[id] = node
        roomsNode.addChildNode(node)
        hasRoomNode = true
        staleRooms.remove(id)
        if interior { interiorBuilt.insert(id) } else { interiorBuilt.remove(id) }
        refreshGroundShadow()
        applyLayers()
        refreshMarkers()
        relight()
    }

    /// Лампы и вид за окном в готовых комнатах — под день, вечер и ровный свет.
    private func turnRooms() {
        for (id, node) in roomNodes { turn(node, interior: interiorBuilt.contains(id)) }
    }

    private func turn(_ node: SCNNode, interior: Bool) {
        dimLamps(node, interior: interior)
        StudioRealism.turn(node, evening: evening, flat: flatLight)
    }

    /// Светильники мебели (торшер, бра) рассчитаны на тёмную комнату: в обзоре днём — слабее, вечером — ярче. Изнутри днём
    /// лампа только обозначена: рядом с ней стоит камера, и вместе с солнцем потолок и пол уходили в белое. Полная сила
    /// лампы — в имени света: день и вечер меняют только её, комната не пересобирается.
    private func dimLamps(_ group: SCNNode, interior: Bool) {
        let caps: [CGFloat] = flatLight ? [260, 40, 85] : [StudioTune.lampEvening, StudioTune.lampRoom, StudioTune.lampDay]
        let cap = caps[evening ? 0 : interior ? 1 : 2]
        StudioRealism.dim(group, to: cap)
    }

    /// Узел комнаты: обзор — стены в разрезе; изнутри — стены целиком и потолок. Без камеры и света сцены комнаты —
    /// их даёт студия. Строится и не на главном потоке (к глазам — все комнаты этажа в фоне).
    /// Контуры остальных комнат этажа — в координатах комнаты `index`.
    private func around(_ index: Int) -> [[PlanPoint]] {
        let own = rooms[index]
        return rooms.indices.filter { $0 != index }.map { other in rooms[other].plan.outline.map { own.toRoom(rooms[other].toApartment($0)) } }
    }

    nonisolated private static func makeRoomNode(_ room: StudioRoom, index: Int, interior: Bool, street: WindowStreet, around: [[PlanPoint]]) -> SCNNode {
        let built = Room3DBuilder.scene(plan: room.plan, proposal: room.proposal, mode: interior ? .interior : .top, walls: WallBody(plan: room.plan, neighbours: around))
        let group = SCNNode()
        for child in built.rootNode.childNodes {
            if ["camera", "sun", "ambient", "roomLight"].contains(child.name ?? "") || child.camera != nil || child.light != nil { continue }
            child.removeFromParentNode()
            // Потолок и плафоны не дают тени: солнце студии светит в комнату сверху и у глаз (иначе в ней темно).
            if ["ceiling", "lamp", "wellLiner"].contains(child.name ?? "") { child.castsShadow = false }
            group.addChildNode(child)
        }
        StudioRealism.dress(group, room: room, interior: interior, street: street)
        place(group, room, index: index)
        return group
    }

    /// Номер комнаты и её место на этаже.
    nonisolated private static func place(_ group: SCNNode, _ room: StudioRoom, index: Int) {
        group.name = "room-\(index)"
        group.eulerAngles.y = -Float(room.turn)
        group.position = SCNVector3(Float(room.shift.x), 0, Float(room.shift.y))
    }

    func rebuildRoom(_ index: Int) {
        guard rooms.indices.contains(index) else { return }
        let id = rooms[index].id
        // Сразу — только комната, которую правят на глазах; остальные и всё, пока 3D не видно (план, дом снаружи), — в фоне.
        if mode == .inside || morphHold, index == focus || index == selection?.room {
            // Новый узел готов раньше, чем уходит старый: иначе на повороте камеры комната на полсекунды пропадала.
            let interior = wantsInterior(index)
            show(Self.makeRoomNode(rooms[index], index: index, interior: interior, street: street, around: around(index)), room: id, interior: interior)
        } else {
            staleRooms.insert(id)
        }
        // Фоновая перестройка остальных идёт заново (со свежими данными).
        syncInterior()
    }

    // MARK: К глазам: комнаты изнутри

    /// Высота камеры (риг, ~12 раз в секунду): ниже 1,9 м внутри квартиры — комнаты изнутри, выше 2,3 м — снова
    /// разрез сверху. Перестройка — раз на переход, в фоне; комната, где стоит камера, — первой.
    private func watchEyeLevel() {
        cameraRig.overviewDegrees = StudioLens.overview
        cameraRig.$eyeHeightMeters.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateLens()
                self?.updateEyeLevel()
            }
        }.store(in: &prefsWatch)
    }

    // MARK: Угол обзора: сверху — узкий и ровный, у глаз — широкий (видна комната, а не полоска стены)

    /// Угол по высоте камеры: опускается к глазам — обзор плавно расширяется, поднимается — снова обычный.
    func updateLens() {
        guard mode == .inside, renderHome == nil, cameraRig.hasPose else { return }
        let far = rooms.isEmpty || (wholeHouse && housePreset == .outside)
        setLens(far ? StudioLens.overview : StudioLens.angle(height: cameraRig.eyeHeightMeters, aspect: Double(viewAspect)), over: 0.12)
    }

    /// Поставить угол обзора (по высоте экрана); `over` — за сколько секунд, 0 — сразу.
    func setLens(_ degrees: Double, over duration: Double = 0) {
        guard let lens = camera.camera, abs(Double(lens.fieldOfView) - degrees) > 0.05 else { return }
        SCNTransaction.begin()
        if duration > 0, !reduceMotion { SCNTransaction.animationDuration = StudioReel.span(duration) } else { SCNTransaction.disableActions = true }
        lens.fieldOfView = CGFloat(degrees)
        SCNTransaction.commit()
    }

    /// Ступень качества — камере и сглаживанию.
    private func showQuality(_ level: SceneQuality) {
        if let lens = camera.camera { StudioLook.apply(level, to: lens, eye: eyeLevelInside) }
        let smoothing = StudioLook.smoothing(level)
        if let view, view.antialiasingMode != smoothing { view.antialiasingMode = smoothing }
        relight()
    }

    private func updateEyeLevel() {
        let wanted = eyeLevelWanted()
        guard wanted != eyeLevelInside else { return }
        eyeLevelInside = wanted
        // Новый свет — новые шейдеры: первые долгие кадры не в счёт.
        quality.rest()
        showQuality(quality.level)
        if !wanted {
            // Камеру подняли от двери сами (ползунок, щипок, вращение): комната двери — снова в разрезе, как все,
            // а не закрытая коробка со стенами и потолком; чип «От двери» гаснет.
            if eyeRoom != nil {
                eyeRoom = nil
                if cameraPreset == .door { cameraPreset = nil }
            }
            hideInteriorTops()
        }
        refreshMarkers()
        syncInterior()
    }

    /// Камера у глаз перешла в другую комнату — свет и отражения уже той комнаты (раз в четверть секунды).
    private func followEye() {
        let now = CACurrentMediaTime()
        guard eyeLevelInside, now - followedAt > 0.25 else { return }
        followedAt = now
        if roomToLight() != litRoom { relight() }
    }

    /// Внутри ли камера у глаз (с запасом: вход ниже 1,9 м, выход выше 2,3 м или в 40 см от всех комнат).
    private func eyeLevelWanted() -> Bool {
        guard mode == .inside, !rooms.isEmpty, !(wholeHouse && housePreset == .outside), cameraRig.hasPose else { return false }
        let height = cameraRig.eyeHeightMeters
        let eye = camera.presentation.simdWorldPosition
        let point = PlanPoint(x: Double(eye.x), y: Double(eye.z))
        if eyeLevelInside { return height <= 2.3 && nearRooms(point, margin: 0.4) }
        return height < 1.9 && room(at: point) != nil
    }

    /// Точка в комнате этажа или не дальше `margin` от её стены.
    private func nearRooms(_ point: PlanPoint, margin: Double) -> Bool {
        if room(at: point) != nil { return true }
        return rooms.contains { room in
            let outline = room.plan.outline.map(room.toApartment)
            return outline.indices.contains { PlanMath.distance(point, toSegment: outline[$0], outline[($0 + 1) % outline.count]) < margin }
        }
    }

    /// Камера поднялась: потолки, плафоны и короба за окнами прячутся сразу, комнаты в разрез перестраиваются в фоне.
    func hideInteriorTops() {
        for index in rooms.indices where interiorBuilt.contains(rooms[index].id) && !wantsInterior(index) {
            guard let group = roomsNode.childNode(withName: "room-\(index)", recursively: false) else { continue }
            for child in group.childNodes where ["ceiling", "lamp", "terrain", "wellLiner", StudioRealism.lid].contains(child.name ?? "") { child.isHidden = true }
        }
    }

    /// Комнаты, построенные не так, как нужно сейчас (изнутри или в разрезе) или отставшие от плана, перестраиваются
    /// в фоне по одной — экран не замирает.
    func syncInterior() {
        interiorToken += 1
        let token = interiorToken
        Task { @MainActor [weak self] in
            // На плане 3D не видно: правки подряд собираются один раз.
            if self?.mode == .plan { try? await Task.sleep(nanoseconds: StudioReel.nap(250_000_000)) }
            while let job = self?.nextRoom(token) {
                let input = HouseBuildBox(value: job), street = self?.street ?? .garden, around = self?.around(job.index) ?? []
                let made = await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<SCNNode> in
                    let node = ProStudioController.makeRoomNode(input.value.room, index: input.value.index, interior: input.value.interior, street: street, around: around)
                    // Изменения SceneKit — применить здесь, до показа: иначе он дописывает их в своём потоке, когда комната уже рисуется.
                    SCNTransaction.flush()
                    return HouseBuildBox(value: node)
                }.value
                // Предмет этой комнаты сейчас ведут пальцем — ждём: правка перестроит её сама.
                while self?.gesture(in: job.index) == true { try? await Task.sleep(nanoseconds: StudioReel.nap(100_000_000)) }
                guard let self, self.interiorToken == token else { return }
                self.show(made.value, room: job.room.id, interior: job.interior)
            }
        }
    }

    /// Комнаты, чей узел стоит не так, как нужно сейчас.
    private var waitingRooms: [Int] {
        roomsHeld ? [] : rooms.indices.filter { staleRooms.contains(rooms[$0].id) || wantsInterior($0) != interiorBuilt.contains(rooms[$0].id) }
    }

    /// Какую комнату собирать следующей: ту, где камера, или ту, что в фокусе, потом остальные. nil — все стоят как надо
    /// или пришёл новый заказ (`token`).
    private func nextRoom(_ token: Int) -> (index: Int, room: StudioRoom, interior: Bool)? {
        guard interiorToken == token else { return nil }
        let waiting = waitingRooms
        let eye = camera.presentation.simdWorldPosition
        let here = room(at: PlanPoint(x: Double(eye.x), y: Double(eye.z))) ?? focus
        guard let index = waiting.contains(here) ? here : waiting.first else { return nil }
        return (index, rooms[index], wantsInterior(index))
    }

    /// Предмет комнаты ведут, крутят или тянут за угол.
    private func gesture(in room: Int) -> Bool { (dragging || resizing != nil || rotationBase != nil) && selection?.room == room }

    /// Дождаться, пока соберутся все комнаты: снимку и файлу 3D нужны и те, что ещё в очереди.
    func roomsSettled() async {
        while !waitingRooms.isEmpty { try? await Task.sleep(nanoseconds: StudioReel.nap(50_000_000)) }
    }

    /// Рамка квартиры в координатах сцены.
    var bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        let points = rooms.flatMap { room in room.plan.outline.map(room.toApartment) }
        guard !points.isEmpty else { return (0, 0, 1, 1) }
        return (points.map(\.x).min()!, points.map(\.y).min()!, points.map(\.x).max()!, points.map(\.y).max()!)
    }

    /// Камера: изометрия на всю квартиру или сверху (план) — вся квартира в кадре по узкой стороне экрана и чуть выше
    /// середины (внизу — панель инструментов).
    func frameCamera(top: Bool, aspect: CGFloat = 0.5) {
        setLens(StudioLens.overview, over: 0.6)
        let b = bounds
        let center = SIMD3<Float>(Float(b.minX + b.maxX) / 2, 0, Float(b.minY + b.maxY) / 2)
        let w = Float(b.maxX - b.minX), d = Float(b.maxY - b.minY)
        let radius = max(1.5, (w * w + d * d).squareRoot() / 2)
        let vfov = Float(camera.camera?.fieldOfView ?? 38) * .pi / 180
        let half = min(vfov / 2, atan(tan(vfov / 2) * Float(aspect)))
        let distance = radius / sin(half) * (top ? 0.92 : 1.0)
        let (azimuth, elevation): (Float, Float) = top ? (0, 1.5) : (0.42 + Float(corner) * .pi / 2, 0.95)
        let direction = SIMD3<Float>(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))
        // Экран известен — вся модель точно в свободной области (без хрома: верх, рельс, лист снизу).
        if let fitted = fittedPose(modelPoints(Array(rooms.indices)), direction: direction) {
            camera.simdPosition = fitted.eye
            camera.simdOrientation = fitted.orientation
            pivot = SCNVector3(fitted.pivot.x, fitted.pivot.y, fitted.pivot.z)
            framedPose = (fitted.eye, fitted.orientation)
            if let view {
                view.defaultCameraController.target = pivot
                view.pointOfView = camera
            }
            return
        }
        let up = lookBasis(from: center + direction * distance, to: center).1
        var ground = SIMD3<Float>(up.x, 0, up.z)
        if simd_length(ground) > 1e-4 { ground = simd_normalize(ground) }
        let aim = center - ground * (radius * 0.28)
        let eye = aim + direction * distance
        camera.simdPosition = eye
        camera.simdOrientation = simd_quatf(simd_float3x3(columns: lookBasis(from: eye, to: aim)))
        pivot = SCNVector3(aim.x, aim.y, aim.z)
        framedPose = (eye, camera.simdOrientation)
        if let view {
            view.defaultCameraController.target = pivot
            view.pointOfView = camera
        }
    }

    // MARK: Свободная область экрана: вписать модель, показать выбранное

    /// Свободная от хрома область 3D (точки SCNView). nil — вида нет или она меньше 120 точек.
    func freeRect() -> CGRect? {
        guard let view, view.bounds.width > 10, view.bounds.height > 10 else { return nil }
        var free = view.bounds.inset(by: stageInsets)
        // Края заданы в координатах экрана: у вида не на весь экран — переводим.
        if let window = view.window {
            let global = window.bounds.inset(by: stageInsets)
            free = view.convert(global, from: nil).intersection(view.bounds)
        }
        guard !free.isNull, free.width >= 120, free.height >= 120 else { return nil }
        return free
    }

    /// Середина свободной области (точки SCNView): «что сейчас в кадре».
    func stageCenter() -> CGPoint? {
        if let free = freeRect() { return CGPoint(x: free.midX, y: free.midY) }
        guard let view, view.bounds.width > 10, view.bounds.height > 10 else { return nil }
        return CGPoint(x: view.bounds.midX, y: view.bounds.height * 0.42)
    }

    /// Точки модели для кадра: контуры комнат у пола и по верху стен (как они нарисованы), верх мебели.
    func modelPoints(_ indices: [Int]) -> [SIMD3<Double>] {
        var points: [SIMD3<Double>] = []
        let furniture = furnitureShown
        for index in indices where rooms.indices.contains(index) {
            let room = rooms[index]
            let ceiling = room.plan.ceilingHeight > 0.5 ? room.plan.ceilingHeight : 2.7
            let top = wantsInterior(index) ? ceiling : ceiling * 0.45
            for p in room.plan.outline.map(room.toApartment) {
                points.append(SIMD3(p.x, 0, p.y))
                points.append(SIMD3(p.x, top, p.y))
            }
            guard furniture else { continue }
            for item in room.furniture where !item.isCeiling {
                let height = item.bottom + item.estimatedHeight
                for c in item.footprint.corners.map(room.toApartment) { points.append(SIMD3(c.x, height, c.y)) }
            }
        }
        return points
    }

    /// Камера смотрит вдоль `-direction` и видит все точки точно внутри свободной области (с полем 14 точек):
    /// перспектива решается точно — по самой тесной стороне, по другой — посередине. nil — экран не известен.
    /// `area` — своя область вместо свободной (рамка кадра рендера).
    func fittedPose(_ points: [SIMD3<Double>], direction: SIMD3<Float>, margin: CGFloat = 14, in area: CGRect? = nil)
        -> (eye: SIMD3<Float>, orientation: simd_quatf, pivot: SIMD3<Float>)? {
        guard !points.isEmpty, let view, let rect = area ?? freeRect() else { return nil }
        let size = view.bounds.size
        let free = rect.insetBy(dx: min(margin, rect.width / 4), dy: min(margin, rect.height / 4))
        let basis = lookBasis(from: direction, to: .zero)
        func wide(_ v: SIMD3<Float>) -> SIMD3<Double> { SIMD3<Double>(Double(v.x), Double(v.y), Double(v.z)) }
        func narrow(_ v: SIMD3<Double>) -> SIMD3<Float> { SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)) }
        let r = wide(basis.0), u = wide(basis.1), f = -wide(basis.2)
        let (tanH, tanV) = tangents(aspect: Double(size.width / size.height))
        let lx = Double(2 * free.minX / size.width - 1), rx = Double(2 * free.maxX / size.width - 1)
        let ty = Double(1 - 2 * free.minY / size.height), by = Double(1 - 2 * free.maxY / size.height)
        let kL = lx * tanH, kR = rx * tanH, kT = ty * tanV, kB = by * tanV
        guard kR - kL > 1e-6, kT - kB > 1e-6 else { return nil }
        var a = -Double.infinity, b = Double.infinity, c = -Double.infinity, d = Double.infinity, nearest = Double.infinity
        var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
        for p in points {
            let x = simd_dot(r, p), y = simd_dot(u, p), z = simd_dot(f, p)
            a = max(a, x - kR * z); b = min(b, x - kL * z)
            c = max(c, y - kT * z); d = min(d, y - kB * z)
            nearest = min(nearest, z)
            lo = simd_min(lo, p); hi = simd_max(hi, p)
        }
        // Глубина камеры (вдоль взгляда назад): по горизонтали и по вертикали — бо́льшая; модель не ближе 0,3 м.
        var depth = max((a - b) / (kR - kL), (c - d) / (kT - kB))
        depth = max(depth, 0.3 - nearest)
        let ex = ((a - kR * depth) + (b - kL * depth)) / 2
        let ey = ((c - kT * depth) + (d - kB * depth)) / 2
        let eye = r * ex + u * ey - f * depth
        // Точка вращения — на оси взгляда, на глубине середины модели.
        let middle = (lo + hi) / 2
        let reach = max(1, simd_dot(f, middle - eye))
        let pivot = eye + f * reach
        let orientation = simd_quatf(simd_float3x3(columns: basis))
        return (narrow(eye), orientation, narrow(pivot))
    }

    /// Тангенсы половин углов обзора камеры студии (по ширине и высоте кадра).
    func tangents(aspect: Double) -> (h: Double, v: Double) {
        let fov = Double(camera.camera?.fieldOfView ?? 38) * .pi / 180
        if camera.camera?.projectionDirection == .horizontal {
            let h = tan(fov / 2)
            return (h, h / max(aspect, 0.05))
        }
        let v = tan(fov / 2)
        return (v * aspect, v)
    }

    /// Камера стоит там, где её поставило «Вписать» (её не крутили и не двигали).
    private func cameraIsFramed() -> Bool {
        guard let pose = framedPose else { return false }
        return simd_distance(camera.simdPosition, pose.position) < 1e-3
            && abs(simd_dot(camera.simdOrientation.vector, pose.orientation.vector)) > 0.99999
    }

    /// Хром занял другую часть экрана (лист поднялся или опустился): выбранный предмет остаётся виден, а нетронутый
    /// кадр всей модели вписывается в новую свободную область.
    private func stageInsetsChanged(from old: UIEdgeInsets) {
        guard !StudioReel.owns else { return }
        guard mode == .inside, view != nil else { return }
        let moved = abs(stageInsets.top - old.top) + abs(stageInsets.bottom - old.bottom)
            + abs(stageInsets.left - old.left) + abs(stageInsets.right - old.right)
        guard moved > 4 else { return }
        // Открыт «Рендер»: вид держит рамка кадра (`fitRender`), а не свободная область.
        guard renderHome == nil else { return }
        if selection != nil { revealSelection(); return }
        // Комнату только что вписали («Показать в 3D», фокус из листа), а лист после этого опустился или поднялся — она
        // вписывается заново.
        if !dragging, resizing == nil, let index = framedRoomIndex() { frameRoom(index); return }
        guard !dragging, resizing == nil, cameraPreset != .door, !(wholeHouse && housePreset == .outside), cameraIsFramed() else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = StudioReel.span(reduceMotion ? 0 : 0.35)
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
        frameModel(aspect: viewAspect)
        SCNTransaction.commit()
    }

    /// Комната, которую вписали в кадр: она всё ещё в фокусе, а камеру с тех пор не трогали (поза — та, куда камера летит).
    private func framedRoomIndex() -> Int? {
        guard let framed = framedRoom, simd_distance(camera.simdPosition, framed.eye) < 0.01 else { return nil }
        return rooms.firstIndex { $0.id == framed.room }.flatMap { $0 == focus ? $0 : nil }
    }

    /// Весь этаж (или весь дом) в кадре — с того ракурса, что выбран.
    private func frameModel(aspect: CGFloat) {
        if wholeHouse { frameHouse(aspect: aspect) } else { frameCamera(top: cameraPreset == .top, aspect: aspect) }
    }

    /// Пропорция 3D‑вида (до первого кадра — то, что сообщил SwiftUI).
    var viewAspect: CGFloat {
        let size = view.map(\.bounds.size).flatMap { $0.width > 10 && $0.height > 10 ? $0 : nil } ?? canvasSize
        return size.height > 10 ? size.width / size.height : 0.5
    }

    /// Точка мира на экране по той позе камеры, к которой она идёт (а не по кадру посреди полёта); nil — за камерой.
    func projectTarget(_ p: SIMD3<Float>) -> CGPoint? {
        guard let view, view.bounds.width > 10, view.bounds.height > 10 else { return nil }
        let size = view.bounds.size
        let m = camera.simdWorldTransform
        let r = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z), u = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let f = -SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let eye = SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let v = p - eye
        let z = Double(simd_dot(f, v))
        guard z > 0.05 else { return nil }
        let (tanH, tanV) = tangents(aspect: Double(size.width / size.height))
        let nx = Double(simd_dot(r, v)) / (z * tanH), ny = Double(simd_dot(u, v)) / (z * tanV)
        return CGPoint(x: CGFloat((nx + 1) / 2) * size.width, y: CGFloat((1 - ny) / 2) * size.height)
    }

    /// Углы предмета (низ и верх) в мире — по его размерам, а не по модели (рамка ровно по предмету).
    private func itemCorners(_ s: Selection) -> [SIMD3<Float>]? {
        guard rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) else { return nil }
        let room = rooms[s.room], item = room.furniture[s.item]
        let bottom = Float(item.bottom), top = bottom + Float(max(0.02, item.estimatedHeight))
        let feet = item.footprint.corners.map(room.toApartment)
        return feet.flatMap { c in [SIMD3<Float>(Float(c.x), bottom, Float(c.y)), SIMD3<Float>(Float(c.x), top, Float(c.y))] }
    }

    /// Выбранный предмет — в свободной области: над ним место для меню (54 точки), под ним — для подписи размера (36).
    /// Камера и точка вращения сдвигаются вбок за 0,35 с (как «В 3D»); риг подхватывает с новой позы.
    func revealSelection() {
        guard !StudioReel.owns else { return }
        guard mode == .inside, let view, let s = selection, !dragging, resizing == nil, rotationBase == nil,
              !(wholeHouse && housePreset == .outside), let free = freeRect(), let corners = itemCorners(s) else { return }
        let shown = corners.compactMap(projectTarget)
        guard shown.count == corners.count else { return }
        let xs = shown.map(\.x), ys = shown.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()! - 54, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()! + 54 + 36)
        let room = free.insetBy(dx: 10, dy: 6)
        func shift(_ lo: CGFloat, _ hi: CGFloat, into a: CGFloat, _ b: CGFloat) -> CGFloat {
            if hi - lo > b - a { return (a + b) / 2 - (lo + hi) / 2 }
            if lo < a { return a - lo }
            if hi > b { return b - hi }
            return 0
        }
        let dx = shift(box.minX, box.maxX, into: room.minX, room.maxX), dy = shift(box.minY, box.maxY, into: room.minY, room.maxY)
        guard abs(dx) > 1 || abs(dy) > 1 else { return }
        let m = camera.simdWorldTransform
        let r = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z), u = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let f = -SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let eye = SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let middle = corners.reduce(SIMD3<Float>(repeating: 0), +) / Float(corners.count)
        let depth = max(0.3, simd_dot(f, middle - eye))
        let perPoint = 2 * depth * Float(tangents(aspect: Double(view.bounds.width / view.bounds.height)).v) / Float(view.bounds.height)
        let delta = r * (-Float(dx) * perPoint) + u * (Float(dy) * perPoint)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = StudioReel.span(reduceMotion ? 0 : 0.35)
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
        camera.simdPosition += delta
        SCNTransaction.commit()
        pivot = SCNVector3(pivot.x + delta.x, pivot.y + delta.y, pivot.z + delta.z)
        view.defaultCameraController.target = pivot
    }

    /// Кадр по размеру экрана — один раз при открытии и при входе «Снаружи» и выходе. План рисует свой холст, а камера
    /// 3D тем временем ждёт в своём ракурсе.
    func frameIfNeeded() {
        // Размер холста: у самой 3D‑сцены (он точный), иначе — то, что сообщил SwiftUI.
        let size = view.map(\.bounds.size).flatMap { $0.width > 10 && $0.height > 10 ? $0 : nil } ?? canvasSize
        guard needsFraming, size.width > 10, size.height > 10 else { return }
        needsFraming = false
        let aspect = size.width / size.height
        switch mode {
        case .inside, .plan: frameModel(aspect: aspect)
        case .outside: if let twin { twin.frameHouse(twin.cameraNode, angle: 0.75, elevation: 0.34, fill: 0.62, aspect: Double(aspect)) }
        }
    }

    private func applySun() {
        guard let twin else { return }
        // Час на ползунке — по солнцу самого дома: в полдень светло, где бы дом ни стоял.
        twin.setSun(TwinSun.summer(hour: sunHour, longitude: twin.twin.longitude ?? 37.62))
    }

    /// Оси камеры «смотреть на точку, верх — вертикаль» (без вырождения look(at:)).
    func lookBasis(from eye: SIMD3<Float>, to target: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        let forward = simd_normalize(target - eye)
        var right = simd_cross(forward, SIMD3<Float>(0, 1, 0))
        if simd_length(right) < 1e-4 { right = SIMD3<Float>(1, 0, 0) }
        right = simd_normalize(right)
        let up = simd_cross(right, forward)
        return (right, up, -forward)
    }

    func attach(_ view: SCNView) {
        self.view = view
        view.scene = scene
        view.pointOfView = camera
        view.antialiasingMode = StudioLook.smoothing(quality.level)
        view.defaultCameraController.target = pivot
        frameIfNeeded()
    }

    // MARK: Режимы и инструменты

    private func modeChanged(from old: Mode) {
        // Рамку для меню над предметом в 3D пишет сцена (30 раз в секунду), в 2D — холст плана: старая не годится.
        StudioAnchor.shared.rect = nil
        anchorOwned = false
        // Выбор общий у 2D и 3D: «в 3D» показывает тот же предмет. Снаружи предметов квартиры нет.
        if mode == .outside || old == .outside { selection = nil }
        clearMeasure()
        brush = false
        surfacePick = nil
        // 3D не перестраивается ради 2D: план рисует свой холст. Правки, сделанные на плане, собираются без ожидания.
        if mode == .inside, !staleRooms.isEmpty { syncInterior() }
        // 2D ↔ 3D: камера перелетает «сверху» в перспективу и обратно, при первом входе стены поднимаются.
        if old == .plan, mode == .inside { morphIntoPerspective() }
        if old == .inside, mode == .plan { morphToTop() }
        if old == .outside, mode == .inside { riseWallsIfNeeded() }
        // Ракурс 3D переживает переход 2D ↔ 3D; кадр заново — только при входе и выходе «Снаружи».
        guard mode == .outside || old == .outside else { return }
        needsFraming = true
        frameIfNeeded()
    }

    // MARK: Вау: 2D ↔ 3D, подъём стен, падение предмета

    var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// Ракурс «план сверху» под текущий экран — без смены камеры (вычисляется и откатывается).
    private func topPose() -> (position: SIMD3<Float>, orientation: simd_quatf)? {
        guard let view, view.bounds.width > 10, view.bounds.height > 10 else { return nil }
        let position = camera.simdPosition, orientation = camera.simdOrientation, savedPivot = pivot, savedFrame = framedPose
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        frameCamera(top: true, aspect: view.bounds.width / view.bounds.height)
        let pose = (position: camera.simdPosition, orientation: camera.simdOrientation)
        camera.simdPosition = position
        camera.simdOrientation = orientation
        SCNTransaction.commit()
        framedPose = savedFrame
        pivot = savedPivot
        view.defaultCameraController.target = savedPivot
        return pose
    }

    private func placeCamera(_ position: SIMD3<Float>, _ orientation: simd_quatf, duration: Double) {
        SCNTransaction.begin()
        if duration > 0 {
            SCNTransaction.animationDuration = StudioReel.span(duration)
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
        } else {
            SCNTransaction.disableActions = true
        }
        camera.simdPosition = position
        camera.simdOrientation = orientation
        SCNTransaction.commit()
    }

    /// 2D → 3D: камера стартует «сверху» (как план) и за 0,7 с опускается в свой 3D‑ракурс.
    private func morphIntoPerspective() {
        morphToken += 1
        morphHold = false
        if let home = morphHome {
            placeCamera(home.position, home.orientation, duration: 0)
            pivot = home.pivot
            view?.defaultCameraController.target = home.pivot
            morphHome = nil
        }
        defer { riseWallsIfNeeded() }
        guard !reduceMotion, let top = topPose() else { return }
        let target = (camera.simdPosition, camera.simdOrientation)
        placeCamera(top.position, top.orientation, duration: 0)
        let token = morphToken
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: StudioReel.nap(30_000_000))
            // Камеру уже повёл кто‑то другой («В 3D» к предмету) — он и долетит от плана.
            guard let self, self.morphToken == token, self.mode == .inside,
                  simd_distance(self.camera.simdPosition, top.position) < 1e-3 else { return }
            self.placeCamera(target.0, target.1, duration: 0.7)
        }
    }

    /// 3D → 2D: камера за 0,45 с поднимается «сверху», сцена видна, пока проявляется холст плана;
    /// затем 3D‑ракурс тихо возвращается на место (2D ↔ 3D его сохраняет).
    private func morphToTop() {
        morphToken += 1
        guard !reduceMotion, let top = topPose() else { return }
        morphHome = (camera.simdPosition, camera.simdOrientation, pivot)
        morphHold = true
        placeCamera(top.position, top.orientation, duration: 0.45)
        let token = morphToken
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: StudioReel.nap(500_000_000))
            guard let self, self.morphToken == token else { return }
            self.morphHold = false
            if let home = self.morphHome {
                self.placeCamera(home.position, home.orientation, duration: 0)
                self.pivot = home.pivot
                self.view?.defaultCameraController.target = home.pivot
                self.morphHome = nil
            }
        }
    }

    func reelRise() { wallsRisen = false }

    /// Первый вход в 3D: стены (вся комната) поднимаются из плана за 0,7 с — когда их уже видно, а не под заставкой.
    private func riseWallsIfNeeded() {
        guard !wallsRisen, sceneDrawn else { return }
        wallsRisen = true
        guard !reduceMotion else { return }
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        roomsNode.scale = SCNVector3(1, 0.02, 1)
        SCNTransaction.commit()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: StudioReel.nap(30_000_000))
            guard let self else { return }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = StudioReel.span(0.7)
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            self.roomsNode.scale = SCNVector3(1, 1, 1)
            SCNTransaction.commit()
        }
    }

    /// Новый предмет «приземляется»: появляется уменьшенным выше пола, падает с ростом 0.6 → 1.05 и оседает в 1.
    private func wowDrop(_ node: SCNNode, delay: TimeInterval) {
        if reduceMotion {
            node.opacity = 0
            node.runAction(.sequence([.wait(duration: delay), .fadeIn(duration: StudioReel.span(0.25))]))
            return
        }
        let s = node.scale
        guard abs(s.x - 1) < 1e-3, abs(s.y - 1) < 1e-3, abs(s.z - 1) < 1e-3 else {
            // Предмет со своим масштабом — прежнее простое падение.
            node.position.y += 1.6
            let fall = SCNAction.moveBy(x: 0, y: -1.6, z: 0, duration: StudioReel.span(0.45))
            fall.timingMode = .easeIn
            node.runAction(.sequence([.wait(duration: delay), fall]))
            return
        }
        node.opacity = 0
        node.position.y += 0.7
        node.scale = SCNVector3(0.6, 0.6, 0.6)
        let move = SCNAction.moveBy(x: 0, y: -0.7, z: 0, duration: StudioReel.span(0.3))
        move.timingMode = .easeIn
        let grow = SCNAction.scale(to: 1.05, duration: StudioReel.span(0.3))
        grow.timingMode = .easeOut
        let fall = SCNAction.group([move, grow, .fadeIn(duration: StudioReel.span(0.12))])
        let up = SCNAction.moveBy(x: 0, y: 0.04, z: 0, duration: StudioReel.span(0.07))
        up.timingMode = .easeOut
        let down = SCNAction.moveBy(x: 0, y: -0.04, z: 0, duration: StudioReel.span(0.09))
        down.timingMode = .easeIn
        let settle = SCNAction.group([.scale(to: 1, duration: StudioReel.span(0.16)), .sequence([up, down])])
        node.runAction(.sequence([.wait(duration: delay), fall, settle]))
    }

    /// Точка предмета на экране (глобальные координаты окна) — куда прилетает миниатюра каталога. nil — не 3D.
    func screenPoint(room: Int, item: Int) -> CGPoint? {
        guard mode == .inside, let view,
              let node = roomsNode.childNode(withName: "room-\(room)", recursively: false)?.childNode(withName: "furniture-\(item)", recursively: false) else { return nil }
        let p = view.projectPoint(node.worldPosition)
        guard p.z > 0, p.z < 1, p.x.isFinite, p.y.isFinite else { return nil }
        return view.convert(CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)), to: nil)
    }

    /// Старые инструменты → новые панели (маршруты снимков экрана и демо). Возвращает инструмент, который оставить.
    private func toolChanged() -> Tool? {
        clearMeasure()
        if tool != .select { selection = nil }
        switch tool {
        case .select, .measure: return nil
        case .library: panel = .catalog
        case .walls: finishSurface = .walls; panel = .finish
        case .windows: mode = .plan; planTool = .openings
        case .finish: panel = .finish
        case .light: break
        }
        return .select
    }

    // MARK: Свет

    /// Фон сцены у комнаты и этажа: днём светлый, вечером графит (`dark` — вечерняя тема приложения).
    static func stage(dark: Bool) -> UIColor { UIColor(dark ? Theme.rgb(0x17181A) : Theme.rgb(0xEDEFF3)) }
    /// К закату по ползунку «Свет» дневной фон темнеет до графита.
    private static let dusk = UIColor(Theme.rgb(0x2B2D31))

    /// Комната и этаж стоят на ровном фоне, как макет на столе. «Весь дом» — на своём участке: небо до горизонта с дымкой,
    /// в неё уходит трава.
    func refreshBackdrop() {
        let late = evening ? 1.0 : max(0, min(1, (daylightHour - 17.5) / 2))
        if wholeHouse && houseStage.exterior {
            scene.background.contents = Self.sky(dusk: late)
            scene.background.intensity = 1
            scene.fogColor = Self.blend(TwinTextures.horizon, Self.nightSky, late)
            // Дымка — за домом: сам дом с мебелью остаётся в полном цвете, даже когда камера далеко.
            let b = houseStage.bounds
            let start = max(70, 4.8 * ((b.maxX - b.minX) * (b.maxX - b.minX) + (b.maxY - b.minY) * (b.maxY - b.minY)).squareRoot())
            scene.fogStartDistance = CGFloat(start)
            scene.fogEndDistance = CGFloat(start + 150)
            scene.fogDensityExponent = 1.3
        } else {
            let table = dark ? Self.stage(dark: true) : Self.blend(Self.stage(dark: false), Self.dusk, late)
            let gain = flatLight ? 1 : StudioLook.gain(table)
            // Ярче белого SceneKit рисует только картинку, а не цвет.
            scene.background.contents = gain > 1.01 ? Array(repeating: Self.plate(table), count: 6) : table
            scene.background.intensity = gain
            // 0 — без дымки.
            scene.fogEndDistance = 0
        }
        groundShadow.opacity = dark || late > 0.6 ? 0.9 : 0.55
    }

    private static let nightSky = UIColor(red: 0.169, green: 0.192, blue: 0.251, alpha: 1)

    /// Картинка одного цвета.
    private static func plate(_ color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    /// Небо по шагам сумерек: синее в зените, у горизонта — цвет дымки. Готовое хранится.
    static func sky(dusk: Double) -> [UIImage] {
        let step = Int((max(0, min(1, dusk)) * 10).rounded())
        if let cached = skyCache[step] { return cached }
        let k = CGFloat(step) / 10
        let day = UIColor(red: 0.36, green: 0.58, blue: 0.86, alpha: 1), night = UIColor(red: 0.08, green: 0.1, blue: 0.18, alpha: 1)
        let made = TwinTextures.sky(zenith: TwinTextures.mix(day, night, k), horizon: TwinTextures.mix(TwinTextures.horizon, nightSky, k))
        skyCache[step] = made
        return made
    }
    private static var skyCache: [Int: [UIImage]] = [:]

    /// Мягкая тень под полом: макет стоит на поверхности, а не висит в воздухе. Рисуется по контурам комнат этажа.
    func refreshGroundShadow() {
        let outlines = rooms.map { room in room.plan.outline.map(room.toApartment) }.filter { $0.count >= 3 }
        // «Весь дом» с участком стоит на газоне — своя тень от солнца.
        let hidden = outlines.isEmpty || wholeHouse
        groundShadow.isHidden = hidden
        guard !hidden else { return }
        let b = bounds, edge = 1.6
        let key = outlines.reduce(into: Hasher()) { hash, points in
            for p in points { hash.combine((p.x * 100).rounded()); hash.combine((p.y * 100).rounded()) }
        }.finalize()
        guard key != groundShadowKey else { return }
        groundShadowKey = key
        let width = b.maxX - b.minX + edge * 2, depth = b.maxY - b.minY + edge * 2
        let scale = min(24, 700 / max(width, depth))
        let size = CGSize(width: width * scale, height: depth * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            // Рисуем сам контур за краем картинки, а на картинку падает только его размытая тень.
            let away = size.width * 2
            for (blur, alpha) in [(0.95, 0.42), (0.28, 0.4)] {
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: away, height: 0), blur: CGFloat(blur * scale), color: UIColor.black.withAlphaComponent(alpha).cgColor)
                cg.setFillColor(UIColor.black.cgColor)
                for points in outlines {
                    let path = CGMutablePath()
                    path.addLines(between: points.map { CGPoint(x: ($0.x - b.minX + edge) * scale - away, y: ($0.y - b.minY + edge) * scale) })
                    path.closeSubpath()
                    cg.addPath(path)
                }
                cg.fillPath()
                cg.restoreGState()
            }
        }
        let plane = SCNPlane(width: CGFloat(width), height: CGFloat(depth))
        let paint = SCNMaterial()
        paint.lightingModel = .constant
        paint.diffuse.contents = image
        paint.isDoubleSided = true
        paint.writesToDepthBuffer = false
        plane.materials = [paint]
        groundShadow.geometry = plane
        groundShadow.eulerAngles.x = -.pi / 2
        groundShadow.position = SCNVector3(Float((b.minX + b.maxX) / 2), -0.14, Float((b.minY + b.maxY) / 2))
        groundShadow.renderingOrder = -20
        groundShadow.castsShadow = false
    }

    /// Ползунок «Свет»: с 19:30 до 6:30 — вечер (лампы), иначе солнце по часу.
    private func applyDaylight() {
        let night = daylightHour >= 19.5 || daylightHour < 6.5
        if night != evening { evening = night } else { applyLight() }
    }

    /// Свет сцены: ровный (эскиз для ИИ и самый слабый iPhone), макет сверху или комната у глаз — со светом своих окон.
    private func applyLight() {
        eveningLights.childNodes.forEach { $0.removeFromParentNode() }
        let h = min(19.5, max(6, daylightHour))
        let phase = Double.pi * (h - 6) / 14
        let elevation = max(0.12, sin(phase))
        let azimuth = phase - .pi / 2
        sun.eulerAngles = SCNVector3(-Float(asin(min(1, elevation))), Float(azimuth), 0)
        let warm = 1 - elevation
        sun.light?.color = UIColor(red: 1, green: CGFloat(0.98 - 0.16 * warm), blue: CGFloat(0.95 - 0.33 * warm), alpha: 1)
        ambient.light?.color = evening ? UIColor(red: 1, green: 0.86, blue: 0.7, alpha: 1) : UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 1)
        refreshBackdrop()
        let level = quality.level, lit = litRoom.flatMap { rooms.indices.contains($0) ? $0 : nil }
        if flatLight {
            scene.lightingEnvironment.contents = UIColor(white: 0.6, alpha: 1)
            scene.lightingEnvironment.intensity = evening ? 0.3 : 0.8
            sun.light?.intensity = evening ? 0 : CGFloat(650 * elevation.squareRoot())
            ambient.light?.intensity = evening ? 170 : CGFloat(220 + 80 * elevation)
            shadeSun(radius: 8, samples: 8, dark: 0.3)
        } else if lit == nil {
            scene.lightingEnvironment.contents = evening ? StudioAround.tableEvening : StudioAround.table
            scene.lightingEnvironment.intensity = StudioAround.tableGain * StudioTune.tableAround * (evening ? 0.55 : 1)
            sun.light?.intensity = evening ? 0 : CGFloat(StudioTune.tableSun * elevation.squareRoot())
            ambient.light?.intensity = StudioTune.tableAmbient * (evening ? 0.8 : 1)
            shadeSun(radius: 4, samples: 16, dark: 0.5)
        }
        if let index = lit {
            insideLight.show(index, in: rooms, evening: evening, level: level)
            if let around = insideLight.around {
                scene.lightingEnvironment.contents = around.image
                scene.lightingEnvironment.intensity = around.gain
            }
            camera.camera?.exposureOffset = StudioTune.exposure - insideLight.glare
            ambient.light?.intensity = CGFloat(StudioTune.ambient + insideLight.fill * 500)
            if evening { ambient.light?.color = UIColor(red: 1, green: 0.9, blue: 0.79, alpha: 1) }
            // Погашенное до нуля солнце SceneKit убирает, и первая комната без окон замирала бы на пересборке красок.
            sun.light?.intensity = evening ? 0 : 0.01
            if !evening, let way = insideLight.sun(hour: daylightHour) {
                sun.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 0, -1), to: way)
                sun.light?.intensity = StudioTune.sun
                sun.light?.color = UIColor(red: 1, green: CGFloat(0.965 - 0.12 * warm), blue: CGFloat(0.9 - 0.3 * warm), alpha: 1)
                shadeSun(radius: 2, samples: 16, dark: 1)
            }
        }
        guard evening else { return }
        for (index, room) in rooms.enumerated() where index != litRoom {
            let b = room.plan.bounds
            let middle = room.toApartment(PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2))
            let lamp = SCNNode()
            lamp.light = SCNLight()
            lamp.light?.type = .omni
            lamp.light?.color = UIColor(red: 1, green: 0.82, blue: 0.6, alpha: 1)
            // Свет своей комнаты: гаснет к стенам и не складывается с лампами соседних.
            lamp.light?.intensity = CGFloat(min(190, 70 + room.plan.area * 3.5) * (flatLight ? 1 : StudioTune.evening))
            lamp.light?.attenuationStartDistance = 0.3
            lamp.light?.attenuationEndDistance = Double(max(2.6, sqrt(room.plan.area) * 0.95))
            lamp.light?.attenuationFalloffExponent = 2
            lamp.position = SCNVector3(Float(middle.x), Float(min(2.4, room.plan.ceilingHeight * 0.85)), Float(middle.y))
            eveningLights.addChildNode(lamp)
        }
    }

    private func shadeSun(radius: CGFloat, samples: Int, dark: CGFloat) {
        // Ползунок часа зовёт это десятки раз в секунду: карта теней та же — не трогаем.
        guard let light = sun.light, light.shadowRadius != radius else { return }
        light.shadowRadius = radius
        light.shadowSampleCount = samples
        light.shadowMapSize = samples > 8 ? CGSize(width: 2048, height: 2048) : .zero
        light.shadowColor = UIColor.black.withAlphaComponent(dark)
    }

    /// Комната, где камера стоит у глаз, освещается своими окнами. Зовут при входе, переходе в другую комнату и после правки.
    func relight() {
        let here = roomToLight(), changed = here != litRoom
        litRoom = here
        if flatLight != flatShown { flatShown.toggle(); turnRooms() }
        if here == nil { insideLight.hide() }
        applyLight()
        guard changed else { return }
        quality.rest()
        applyLayers()
    }

    private func roomToLight() -> Int? {
        guard eyeLevelInside, !sketching, quality.level > .plain else { return nil }
        let eye = camera.presentation.simdWorldPosition
        return room(at: PlanPoint(x: Double(eye.x), y: Double(eye.z))) ?? litRoom.flatMap { rooms.indices.contains($0) ? $0 : nil }
    }

    private static func blend(_ a: UIColor, _ b: UIColor, _ t: Double) -> UIColor { TwinTextures.mix(a, b, CGFloat(t)) }

    /// Слой «Мебель» и «Скрыть мебель» («Вид и привязки») прячут предметы в 3D.
    func applyLayers() {
        let shown = furnitureShown
        // В разрезе вокруг дома настоящий участок: картинка «вида из окна» за окнами не нужна.
        let outdoors = dollhouse && houseStage.exterior
        for group in roomsNode.childNodes {
            // Потолок с плафонами — у комнат изнутри (у глаз), если слой «Потолок» не выключен. В разрезе дома сверху
            // открыто: потолок — только когда камера опустилась к глазам.
            let index = group.name.flatMap { Int($0.dropFirst(5)) }
            let interior = index.map { rooms.indices.contains($0) && wantsInterior($0) } == true
            let open = dollhouse && !eyeLevelInside && (index == nil || eyeRoom != index)
            let tops = layers.ceiling && interior && !open
            for child in group.childNodes {
                guard let name = child.name else { continue }
                if name.hasPrefix("furniture-") || name.hasPrefix("scan-") { child.isHidden = !shown }
                if ["ceiling", "lamp", "wellLiner"].contains(name) { child.isHidden = !tops }
                if name == "terrain" { child.isHidden = !interior || outdoors }
                if name == StudioRealism.lid { child.isHidden = !tops || litRoom == nil }
                if name == StudioRealism.overlay {
                    child.isHidden = sketching
                    for pool in child.childNodes where pool.name != nil { pool.isHidden = !shown }
                }
            }
        }
        // «Потолок и крыша» снаружи — крыша дома.
        if let twin, twin.roofHidden == layers.ceiling { twin.setRoofHidden(!layers.ceiling) }
        if wholeHouse { houseStage.setFurniture(shown) }
        applyScanLayer()
        refreshNetworks()
    }

    /// «Сети»: схема считается в фоне тем же расчётом, что экран «Инженерные сети»; правка или другой этаж — заново.
    /// Вызывается часто (`applyLayers`): готовая схема того же ключа не перестраивается, считающаяся — не перезапускается.
    func refreshNetworks() {
        guard layers.networks, !rooms.isEmpty else {
            networksTask?.cancel()
            networksTask = nil
            networksPending = nil
            networksShown = nil
            networksNode.isHidden = true
            if networksBusy { networksBusy = false }
            if !networkDrawing.isEmpty { networkDrawing = StudioNetworkDrawing() }
            return
        }
        networksNode.isHidden = false
        if networksNode.parent == nil { roomsNode.addChildNode(networksNode) }
        let key = revision &* 31 &+ level
        if let ready = networksPlan, ready.key == key {
            if networksShown != key { showNetworks(ready.plan, key: key) }
            return
        }
        guard networksPending != key else { return }
        networksTask?.cancel()
        networksPending = key
        networksBusy = true
        let input = StudioNetworks.input(plans: plans, rooms: rooms, kind: setting.kind, saved: networkSettings, standard: networkStandard)
        networksTask = Task { [weak self] in
            // Правки подряд (палец ведёт, «+» держат) — один расчёт: начатый уже не остановить.
            if self?.networksShown != nil { try? await Task.sleep(nanoseconds: StudioReel.nap(350_000_000)) }
            guard !Task.isCancelled else { return }
            let made = await Task.detached(priority: .userInitiated) { Engineering.plan(input) }.value
            guard !Task.isCancelled, let self, self.networksPending == key else { return }
            self.networksPending = nil
            self.networksBusy = false
            self.networksPlan = (key, made)
            self.showNetworks(made, key: key)
        }
    }

    /// Схему поменяли на экране «Инженерные сети» (правки, настройки, нормы) — пересчитать.
    func networksSettingsChanged(_ saved: EngineeringSettings.Saved, standard: EngStandard) {
        guard saved != networkSettings || standard != networkStandard else { return }
        networkSettings = saved
        networkStandard = standard
        networksPlan = nil
        networksPending = nil
        refreshNetworks()
    }

    private func showNetworks(_ plan: EngineeringPlan, key: Int) {
        networksShown = key
        networksToken += 1
        networksNode.childNodes.forEach { $0.removeFromParentNode() }
        networksNode.addChildNode(StudioNetworks.node(plan, rooms: rooms, level: level, hidden: networksHidden))
        networkDrawing = StudioNetworks.drawing(plan, rooms: rooms, level: level, hidden: networksHidden, token: networksToken)
    }

    /// Готовый узел скана комнаты между потоками (читается с диска не на главном).
    private struct ScanNodeBox: @unchecked Sendable {
        let node: SCNNode
        let items: [RoomModelItem]
    }

    /// «Скан как есть»: цветная 3D‑модель комнаты, как снята, — поверх макета, на месте комнаты. Стены скана видны
    /// только изнутри и стоят на сантиметр ближе к комнате, чем стены макета; слои и скрытые предметы — как выбраны
    /// в просмотре модели. Читаются с диска по одной, первой — комната в фокусе; слой выключили — память отпускается.
    private func applyScanLayer() {
        defer { refreshScanLayers() }
        guard layers.scan else {
            scanNodes.values.forEach { $0.removeFromParentNode() }
            scanNodes.removeAll()
            scanItems.removeAll()
            scanFailed.removeAll()
            return
        }
        for index in rooms.indices.sorted(by: { ($0 == focus ? 0 : 1, $0) < ($1 == focus ? 0 : 1, $1) }) {
            let room = rooms[index]
            guard let group = roomsNode.childNode(withName: "room-\(index)", recursively: false) else { continue }
            let existing = group.childNode(withName: "scan3d", recursively: false)
            guard let link = room.plan.scan3D, RoomScan3DStore.ready(link.folder) else {
                existing?.isHidden = true
                continue
            }
            let pose = link.matrix
            let transform = simd_float4x4(SIMD4(pose[0], pose[1], pose[2], pose[3]), SIMD4(pose[4], pose[5], pose[6], pose[7]),
                                          SIMD4(pose[8], pose[9], pose[10], pose[11]), SIMD4(pose[12], pose[13], pose[14], pose[15]))
            if let existing {
                existing.simdTransform = transform
                // Слой включили снова: слои и скрытые предметы могли поменять в просмотре модели.
                if existing.isHidden, let items = scanItems[link.folder] {
                    let shown = RoomScan3DStore.shown(link.folder)
                    scanShown[link.folder] = shown
                    RoomScan3DScene.apply(shown, to: existing, items: items)
                }
                existing.isHidden = false
                continue
            }
            if let cached = scanNodes[link.folder] {
                cached.removeFromParentNode()
                cached.simdTransform = transform
                if let items = scanItems[link.folder] {
                    let shown = RoomScan3DStore.shown(link.folder)
                    scanShown[link.folder] = shown
                    RoomScan3DScene.apply(shown, to: cached, items: items)
                }
                cached.isHidden = false
                group.addChildNode(cached)
                continue
            }
            guard scanLoading.isEmpty, !scanFailed.contains(link.folder) else { continue }
            scanLoading.insert(link.folder)
            let folder = link.folder
            Task { [weak self] in
                let loaded = await Task.detached(priority: .userInitiated) { () -> ScanNodeBox? in
                    guard let model = RoomScan3DStore.load(folder) else { return nil }
                    let node = RoomScan3DScene.node(model, folder: folder, lift: 0.012)
                    // Тени от скана не нужны: на его кадрах свет уже есть.
                    node.enumerateHierarchy { child, _ in child.castsShadow = false }
                    let items = model.items.map { item -> RoomModelItem in
                        var light = item
                        light.mesh = LidarMesh()
                        return light
                    }
                    return ScanNodeBox(node: node, items: items)
                }.value
                guard let self else { return }
                self.scanLoading.remove(folder)
                if let loaded, self.layers.scan {
                    self.scanNodes[folder] = loaded.node
                    self.scanItems[folder] = loaded.items
                } else if loaded == nil {
                    self.scanFailed.insert(folder)
                }
                self.applyScanLayer()
            }
        }
    }

    /// Показанные сканы этажа (уже прочитанные с диска) — по папке модели.
    private var scanFolders: [String] {
        rooms.compactMap { room in room.plan.scan3D?.folder }.filter { folder in scanItems[folder] != nil }
    }

    /// «Этажи»: какие слои предметов есть в показанных сканах этажа и включён ли каждый (хоть у одной комнаты).
    private func refreshScanLayers() {
        var states: [StudioScanLayer] = []
        if layers.scan {
            let folders = scanFolders
            for layer in RoomModelItem.Layer.switchable {
                let having = folders.filter { folder in scanItems[folder]?.contains { item in item.layer == layer } ?? false }
                guard !having.isEmpty else { continue }
                let on = having.contains { folder in (scanShown[folder] ?? RoomScan3DStore.Shown()).layerOn(layer) }
                states.append(StudioScanLayer(layer: layer, on: on))
            }
        }
        if states != scanLayers { scanLayers = states }
    }

    /// «Этажи»: убрать или вернуть мебель, технику и прочее со скана — у всех снятых комнат этажа сразу. Выбор хранится
    /// у модели, как переключатели в просмотре модели: там будет то же. Поштучные решения в этом слое сбрасываются.
    func setScanLayer(_ layer: RoomModelItem.Layer, on: Bool) {
        for folder in scanFolders {
            guard let items = scanItems[folder], items.contains(where: { item in item.layer == layer }) else { continue }
            var shown = scanShown[folder] ?? RoomScan3DStore.shown(folder)
            shown.set(layer, on: on, items: items)
            scanShown[folder] = shown
            RoomScan3DStore.save(shown, folder: folder)
            if let node = scanNodes[folder] { RoomScan3DScene.apply(shown, to: node, items: items) }
        }
        refreshScanLayers()
    }

    /// «Вид и привязки»: «Скрыть мебель» включили или выключили — предметы прячутся и появляются, скрытые не выбраны.
    private func watchPrefs() {
        StudioPrefs.shared.$hideFurniture.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] hidden in
            MainActor.assumeIsolated {
                guard let self, self.followsViewPrefs else { return }
                if hidden { self.selection = nil }
                self.applyLayers()
                self.refreshMarkers()
            }
        }.store(in: &prefsWatch)
    }

    /// Копия комнат этажа для экспорта (USDZ, GLB) — без меток, камеры и вида за окнами.
    func exportScene() -> SCNScene {
        let copy = SCNScene()
        let rooms = roomsNode.clone()
        for group in rooms.childNodes {
            for child in group.childNodes where [StudioRealism.overlay, StudioRealism.lid, "terrain"].contains(child.name ?? "") { child.removeFromParentNode() }
        }
        // В «Весь дом» снаружи комнаты спрятаны, а в файле нужны.
        rooms.isHidden = false
        rooms.childNode(withName: "networks", recursively: false)?.removeFromParentNode()
        copy.rootNode.addChildNode(rooms)
        return copy
    }

    // MARK: Касания

    /// Точка пола (y = 0) под пальцем — в координатах квартиры; `height` — плоскость выше пола (низ предмета на стене).
    func floorPoint(_ point: CGPoint, height: Float = 0) -> PlanPoint? {
        guard let view else { return nil }
        let near = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 0))
        let far = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 1))
        let dy = far.y - near.y
        guard abs(dy) > 1e-5 else { return nil }
        let t = (height - near.y) / dy
        guard t > 0 else { return nil }
        return PlanPoint(x: Double(near.x + (far.x - near.x) * t), y: Double(near.z + (far.z - near.z) * t))
    }

    func room(at point: PlanPoint) -> Int? {
        rooms.indices.first { rooms[$0].plan.contains(rooms[$0].toRoom(point)) }
    }

    /// Предмет под пальцем: (комната, номер).
    func furniture(at point: CGPoint) -> Selection? {
        guard let view else { return nil }
        for hit in view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true]) {
            var node: SCNNode? = hit.node
            var item: Int?
            while let current = node {
                if let name = current.name {
                    if item == nil, name.hasPrefix("furniture-"), let k = Int(name.dropFirst(10)) { item = k }
                    if name.hasPrefix("room-"), let r = Int(name.dropFirst(5)) {
                        // Комната ещё перестраивается: номера предметов в её прежнем узле — старые.
                        if let item, rooms.indices.contains(r), !staleRooms.contains(rooms[r].id) { return Selection(room: r, item: item) }
                        break
                    }
                }
                node = current.parent
            }
        }
        return nil
    }

    /// Предмет со скана под пальцем (у комнаты ещё нет своей расстановки): комната и точка на самом предмете — у полки и
    /// телевизора на стене пол под пальцем был бы уже за ними. nil — не он; в «Рендере» касания ничего не меняют.
    private func scannedHit(at point: CGPoint) -> (room: Int, point: PlanPoint)? {
        guard let view, furnitureShown, renderHome == nil,
              let hit = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: true]).first else { return nil }
        let at = PlanPoint(x: Double(hit.worldCoordinates.x), y: Double(hit.worldCoordinates.z))
        var node: SCNNode? = hit.node
        var scanned = false
        while let current = node {
            if current.name?.hasPrefix("scan-") == true { scanned = true }
            if scanned, let name = current.name, name.hasPrefix("room-"), let index = Int(name.dropFirst(5)), rooms.indices.contains(index) {
                return (index, rooms[index].toRoom(at))
            }
            node = current.parent
        }
        return nil
    }

    /// Первое касание снятого предмета: мебель комнаты со скана становится обычной, а этот предмет — выбран. Один шаг
    /// «Отменить» возвращает всё как было. `near` — точка касания в координатах комнаты.
    @discardableResult func adoptScanned(room: Int, near point: PlanPoint) -> Bool {
        guard rooms.indices.contains(room), rooms[room].proposalIndex == nil, !rooms[room].plan.objects.isEmpty else { return false }
        focus = room
        pushHistory()
        let index = ensureProposal(room)
        commit(room)
        guard rooms[room].plan.proposals.indices.contains(index) else { return false }
        let items = rooms[room].furniture
        let inside = items.indices.filter { items[$0].footprint.contains(point) }
        let nearest = (inside.isEmpty ? Array(items.indices) : inside).min { a, b in
            hypot(items[a].x - point.x, items[a].y - point.y) < hypot(items[b].x - point.x, items[b].y - point.y)
        }
        tool = .select
        guard let nearest else { return true }
        Haptics.tap()
        selection = Selection(room: room, item: nearest)
        toast = "Мебель со скана теперь можно двигать и менять".tr
        return true
    }

    /// Камеру взяли (жест, кнопки, ползунок высоты): отложенное меню комнаты уже не откроется.
    func cancelRoomMenu() { roomMenuToken += 1 }

    func tap(_ point: CGPoint) {
        // Любое касание отменяет отложенное меню комнаты; «второе касание пола» — только сразу за касанием пола.
        roomMenuToken += 1
        let previous = floorTap
        floorTap = nil
        guard mode != .outside else { return }
        if brush, paint(at: point) { return }
        if tool == .measure { measureTap(point); return }
        // «Весь дом»: касание другого этажа — разрез по нему (и предмет на нём выбран).
        if wholeHouse, houseTap(point) { return }
        if let hit = furniture(at: point), rooms.indices.contains(hit.room), rooms[hit.room].furniture.indices.contains(hit.item) {
            Haptics.tap()
            surfacePick = nil
            focus = hit.room
            selection = hit
            if tool != .select { tool = .select; selection = hit }
            return
        }
        let hadSelection = selection != nil
        selection = nil
        if let scanned = scannedHit(at: point), adoptScanned(room: scanned.room, near: scanned.point) { surfacePick = nil; return }
        // Пол, стена или потолок: материалы этой поверхности — сразу под рукой; по ней же ещё раз — убрать их. Был выбран
        // предмет — это касание только снимает выбор.
        if !hadSelection, onSurface, let hit = surfaceHit(at: point) {
            let pick = SurfacePick(room: hit.room, surface: hit.surface)
            Haptics.tap()
            focus = hit.room
            finishSurface = hit.surface
            surfacePick = surfacePick == pick ? nil : pick
            return
        }
        surfacePick = nil
        guard let p = floorPoint(point), let r = room(at: p) else { return }
        let now = CACurrentMediaTime()
        floorTap = (r, now)
        // Второе касание пола той же комнаты — меню комнаты (название, отделка, размеры, удалить); щелчок даёт хозяин меню.
        // Двойное касание (приближение камеры) меню не открывает: второе касание — не раньше 0,35 с после первого, и меню
        // ждёт 0,35 с — следующее касание (второе из двойного) его отменяет.
        if !hadSelection, focus == r, let previous, previous.room == r, now - previous.time > 0.35, onRoomMenu != nil, let view {
            let token = roomMenuToken, at = view.convert(point, to: nil)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: StudioReel.nap(350_000_000))
                guard let self, self.roomMenuToken == token, self.selection == nil, self.focus == r, self.mode == .inside,
                      self.tool != .measure, !self.brush else { return }
                self.floorTap = nil
                self.onRoomMenu?(r, at)
            }
        }
        focus = r
    }

    /// Палец лёг на выбранное (точка касания): угол рамки — тянуть размер, сам предмет — двигать. false — камера.
    func grabSelection(at point: CGPoint) -> Bool {
        pendingCorner = nil
        itemGrabPoint = nil
        guard mode == .inside, tool == .select, let s = selection else { return false }
        if let corner = handleCorner(at: point) { pendingCorner = corner; return true }
        guard furniture(at: point) == s else { return false }
        itemGrabPoint = point
        return true
    }

    /// Угол рамки выбранного под пальцем (ближайший, в радиусе касания угла) — номер угла как у `PlanRect.corners`.
    func handleCorner(at point: CGPoint) -> Int? {
        guard let grips = cornerGrips() else { return nil }
        var best: (corner: Int, distance: CGFloat)?
        for grip in grips.corners {
            let distance = hypot(grip.point.x - point.x, grip.point.y - point.y)
            if distance < grips.reach, distance < (best?.distance ?? .infinity) { best = (grip.corner, distance) }
        }
        return best?.corner
    }

    /// Углы рамки выбранного на экране (точки SCNView; номера как у `PlanRect.corners`, угол за камерой пропущен) и радиус
    /// касания угла. Как и на 2D‑плане, у мелкого на экране предмета углов нет — палец его двигает (здесь: короткая сторона
    /// рамки меньше 36 точек); иначе угол ловится в трети короткой стороны, от 10 до 24 точек. nil — углы не берутся.
    private func cornerGrips() -> (corners: [(corner: Int, point: CGPoint)], reach: CGFloat)? {
        guard let view, let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item),
              furnitureShown else { return nil }
        let room = rooms[s.room], item = room.furniture[s.item]
        let y = Float(item.elevation ?? 0) + 0.02
        var screen: [(corner: Int, point: CGPoint)] = []
        for (i, c) in item.footprint.corners.map(room.toApartment).enumerated() {
            let p = view.projectPoint(SCNVector3(Float(c.x), y, Float(c.y)))
            guard p.z > 0, p.z < 1, p.x.isFinite, p.y.isFinite else { continue }
            screen.append((corner: i, point: CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))))
        }
        guard !screen.isEmpty else { return nil }
        var reach: CGFloat = 24
        if screen.count == 4 {
            // Простыми шагами: одно выражение с hypot и индексами компилятор не успевал вывести (ошибка сборки).
            var short = CGFloat.greatestFiniteMagnitude
            for k in 0..<4 {
                let a: CGPoint = screen[k].point
                let b: CGPoint = screen[(k + 1) % 4].point
                let side: CGFloat = hypot(a.x - b.x, a.y - b.y)
                short = min(short, side)
            }
            guard short >= 36 else { return nil }
            reach = min(24, max(10, short * 0.35))
        }
        return (corners: screen, reach: reach)
    }

    /// Палец на выбранном предмете — двигаем его по полу; у стены встаёт вплотную и ровно.
    func drag(_ point: CGPoint, ended: Bool) {
        if !dragging, resizing == nil, let corner = pendingCorner {
            pendingCorner = nil
            startResize(corner)
        }
        if resizing != nil { resizeDrag(point, ended: ended); return }
        pendingCorner = nil
        // Где палец лёг на предмет — только для этого жеста (следующий начнёт с нового касания).
        let grabbed = itemGrabPoint
        itemGrabPoint = nil
        guard let s = selection, rooms.indices.contains(s.room), let index = rooms[s.room].proposalIndex,
              rooms[s.room].furniture.indices.contains(s.item) else {
            if ended { finishDrag() }
            return
        }
        // Предмет держат там, где его взял палец: точка касания остаётся под пальцем, середина к нему не прыгает.
        var start = point
        if let grabbed, hypot(grabbed.x - point.x, grabbed.y - point.y) < 60 { start = grabbed }
        let grab = dragging ? itemDragGrab : grabbing(s, at: start)
        let lift = grab?.height ?? 0
        guard let under = floorPoint(point, height: lift) else {
            if ended { finishDrag() }
            return
        }
        if !dragging {
            pushGestureStep(); dragging = true; snapEngaged = false
            itemDragBase = rooms[s.room].furniture[s.item]
            itemDragGrab = grab
            itemDragOrigin = start
        }
        let room = rooms[s.room]
        let floor = under + (grab?.offset ?? PlanPoint(x: 0, y: 0))
        // Удержание без движения пальца: предмет стоит как стоял — сетка и привязки сдвигают его, только когда палец пошёл.
        if let origin = itemDragOrigin, hypot(origin.x - point.x, origin.y - point.y) >= 4 { itemDragOrigin = nil }
        var moved = rooms[s.room].furniture[s.item]
        if itemDragOrigin == nil { moved = snappedMove(s, to: floor, tolerance: snapTolerance(at: point, height: lift, points: 6)) }
        rooms[s.room].plan.proposals[index].furniture[s.item] = moved
        if let node = roomsNode.childNode(withName: "room-\(s.room)", recursively: false)?.childNode(withName: "furniture-\(s.item)", recursively: false) {
            node.position = SCNVector3(Float(moved.x), node.position.y, Float(moved.y))
            node.eulerAngles.y = -Float(moved.rotation * .pi / 180)
            node.parent.map { StudioRealism.follow($0, item: s.item, like: node) }
        }
        if let host = hostRoom(of: moved, in: s.room), host != s.room {
            dragText = String(format: "в комнату «%@»".tr, rooms[host].plan.name.tr)
        } else {
            dragText = String(format: "до стены %@".tr, StudioPrefs.shared.units.length(Self.wallGap(moved, plan: room.plan)))
        }
        if itemDragOrigin == nil { notePlace(moved, in: s) }
        refreshMarkers()
        if ended { finishDrag() }
    }

    /// Удобно ли предмету на этом месте — пока его ведут, а не только когда отпустили.
    private func notePlace(_ item: DesignFurniture, in s: Selection) {
        let now = CACurrentMediaTime()
        guard now - dragHintAt > 0.12 else { return }
        dragHintAt = now
        guard let host = hostRoom(of: item, in: s.room), host == s.room, let proposal = rooms[host].proposal else { dragHint = nil; return }
        let plan = rooms[host].plan
        // Стены, пока ведут предмет, не меняются — считаем их один раз на жест.
        let space = dragSpace ?? LayoutSpace(plan: plan)
        dragSpace = space
        let hint = PlacementHint.of(s.item, space: space, furniture: proposal.placed(in: plan).furniture)
        guard hint != dragHint else { return }
        // Стало тесно — короткая дрожь: видно и рукой, а не только глазами.
        if let hint, !hint.good, dragHint?.good != false { Haptics.warning() }
        dragHint = hint
    }

    /// Подсказка о месте словами: «Проход 90 см — удобно».
    static func words(_ hint: PlacementHint) -> String {
        hint.centimetres.map { String(format: hint.key.tr, $0) } ?? hint.key.tr
    }

    /// Что сказать о месте, где предмет стоит сейчас.
    func placeHint(_ s: Selection) -> PlacementHint? {
        guard rooms.indices.contains(s.room), let proposal = rooms[s.room].proposal else { return nil }
        return PlacementHint.of(s.item, plan: rooms[s.room].plan, furniture: proposal.placed(in: rooms[s.room].plan).furniture)
    }

    /// Комната, где стоит середина предмета (координаты комнаты `room`): своя, другая этажа или nil — мимо комнат.
    private func hostRoom(of item: DesignFurniture, in room: Int) -> Int? {
        guard rooms.indices.contains(room) else { return nil }
        let local = PlanPoint(x: item.x, y: item.y)
        if rooms[room].plan.contains(local) { return room }
        return self.room(at: rooms[room].toApartment(local))
    }

    /// Где палец взял выбранный предмет: высота точки касания на нём и сдвиг от точки под пальцем на этой высоте до
    /// середины предмета. Плоскость — не ближе 35 см к глазам по высоте (почти вдоль взгляда предмет улетал бы).
    private func grabbing(_ s: Selection, at point: CGPoint) -> (height: Float, offset: PlanPoint)? {
        guard let view, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) else { return nil }
        let room = rooms[s.room], item = room.furniture[s.item]
        var height = Float(item.elevation ?? 0)
        hits: for hit in view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true]) {
            var node: SCNNode? = hit.node
            while let current = node {
                if current.name == "furniture-\(s.item)", current.parent?.name == "room-\(s.room)" {
                    height = hit.worldCoordinates.y
                    break hits
                }
                node = current.parent
            }
        }
        let eye = camera.presentation.worldPosition.y
        if abs(height - eye) < 0.35 { height = height > eye ? eye + 0.35 : eye - 0.35 }
        height = max(0, height)
        guard let at = floorPoint(point, height: height) else { return nil }
        return (height, room.toApartment(PlanPoint(x: item.x, y: item.y)) - at)
    }

    /// Предмет под пальцем с привязками «Вид и привязки»: сетка 10 см (вдоль осей — краями, как на плане), стены,
    /// соседние предметы (края и середины в линию — зелёный пунктир). `tolerance` — 6 точек экрана в метрах.
    private func snappedMove(_ s: Selection, to floor: PlanPoint, tolerance: Double) -> DesignFurniture {
        let prefs = StudioPrefs.shared
        let room = rooms[s.room]
        let base = itemDragBase ?? room.furniture[s.item]
        var target = floor
        itemDragGuides = []
        // Сетка — в координатах квартиры, как её рисует план.
        if prefs.snapGrid {
            target = FurnitureEditor.gridCenter(floor, width: base.width, depth: base.depth,
                                                turn: base.rotation + room.turn * 180 / .pi, step: StudioPrefs.gridStep)
        }
        // Палец над другой комнатой: предмет встаёт к её стенам (в её координатах), а пока ведут — числится в своей.
        if let host = self.room(at: floor), host != s.room {
            let other = rooms[host]
            let turn = (room.turn - other.turn) * 180 / .pi
            var probe = base
            probe.rotation = FurnitureEditor.normalized(probe.rotation + turn)
            let there = FurnitureEditor.move(probe, to: other.toRoom(target), walls: PlanWalls.numbered(other.plan), snap: snapsToWalls)
            if there.wall != nil && !snapEngaged { Haptics.tap() }
            snapEngaged = there.wall != nil
            var back = there
            let p = room.toRoom(other.toApartment(PlanPoint(x: there.x, y: there.y)))
            back.x = p.x; back.y = p.y
            back.rotation = FurnitureEditor.normalized(there.rotation - turn)
            back.wall = nil
            return back
        }
        let walls = PlanWalls.numbered(room.plan)
        var moved = FurnitureEditor.move(base, to: room.toRoom(target), walls: walls, snap: snapsToWalls)
        var aligned = false
        if snapsToObjects {
            let others = room.furniture.enumerated().filter { $0.offset != s.item }.map(\.element)
            let locked = moved.wall.flatMap { number in walls.first { $0.number == number }?.normal }
            let result = StudioPlanMath.align(moved, to: others, tolerance: tolerance, locked: locked)
            moved = result.item
            aligned = !result.guides.isEmpty
            itemDragGuides = result.guides.map { (room.toApartment($0.0), room.toApartment($0.1)) }
        }
        let engaged = moved.wall != nil || aligned
        if engaged && !snapEngaged { Haptics.tap() }
        snapEngaged = engaged
        return moved
    }

    private func finishDrag() {
        guard dragging else { return }
        dragging = false
        dragText = nil
        dragHint = nil
        dragSpace = nil
        let base = itemDragBase
        itemDragBase = nil
        itemDragGrab = nil
        itemGrabPoint = nil
        itemDragOrigin = nil
        if !itemDragGuides.isEmpty { itemDragGuides = []; refreshMarkers() }
        guard let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) else { return }
        // Подержали и отпустили или вернули на то же место: правки нет — ни шага «Отменить», ни сохранения (готовая
        // презентация не становится устаревшей).
        if let base, rooms[s.room].furniture[s.item] == base {
            dropGestureStep()
            refreshMarkers()
            return
        }
        // Предмет унесли в другую комнату — теперь он её (смета, «N предметов», проверка расстановки).
        if let host = hostRoom(of: rooms[s.room].furniture[s.item], in: s.room), host != s.room {
            moveFurniture(s, to: host, pushing: false)
        } else {
            commit(s.room)
        }
    }

    /// Предмет переходит в комнату `target`: то же место и тот же поворот в квартире, у стены — к её стене; выбран,
    /// обе комнаты сохраняются. `value` — новое положение (координаты своей комнаты), nil — как сейчас.
    private func moveFurniture(_ s: Selection, to target: Int, value: DesignFurniture? = nil, pushing: Bool) {
        guard rooms.indices.contains(s.room), rooms.indices.contains(target), target != s.room,
              let from = rooms[s.room].proposalIndex, rooms[s.room].furniture.indices.contains(s.item) else { return }
        if pushing { pushHistory() }
        let source = rooms[s.room]
        let item = value ?? source.furniture[s.item]
        let world = source.toApartment(PlanPoint(x: item.x, y: item.y))
        rooms[s.room].plan.proposals[from].furniture.remove(at: s.item)
        let into = ensureProposal(target)
        var moved = item
        moved.rotation = FurnitureEditor.normalized(item.rotation + (source.turn - rooms[target].turn) * 180 / .pi)
        moved.wall = nil
        moved.zone = nil
        moved = FurnitureEditor.move(moved, to: rooms[target].toRoom(world), walls: PlanWalls.numbered(rooms[target].plan), snap: snapsToWalls)
        rooms[target].plan.proposals[into].furniture.append(moved)
        let added = rooms[target].furniture.count - 1
        selection = Selection(room: target, item: added)
        focus = target
        commit(s.room)
        commit(target)
        toast = String(format: "%@ — в комнате «%@»".tr, moved.name.tr, rooms[target].plan.name.tr)
    }

    /// Поворот двумя пальцами включается, только когда пальцы повернулись больше чем на этот угол (градусы): щипок для
    /// приближения почти всегда чуть крутит пальцы — и раньше заодно поворачивал выбранный предмет.
    static let rotationDeadZone = 12.0

    /// Два пальца — поворот выбранного: шаг 5°, у прямых углов прилипает. Пока пальцы в мёртвой зоне (до 12°), предмет
    /// стоит и шаг «Отменить» не пишется; дальше он идёт за пальцами от этого места (без скачка на 12°).
    func rotate(by degrees: Double, ended: Bool) {
        guard let s = selection, rooms.indices.contains(s.room), let index = rooms[s.room].proposalIndex,
              rooms[s.room].furniture.indices.contains(s.item) else {
            if ended { rotationArm = nil; rotationBase = nil }
            return
        }
        if rotationArm == nil {
            // Пальцы ещё в мёртвой зоне: щипок приближает камеру, предмет стоит.
            guard !ended, abs(degrees) >= Self.rotationDeadZone else { return }
            rotationArm = degrees
            rotationBase = rooms[s.room].furniture[s.item].rotation
            pushGestureStep()
        }
        let base = rotationBase ?? rooms[s.room].furniture[s.item].rotation
        var angle = base + degrees - (rotationArm ?? degrees)
        let square = (angle / 90).rounded() * 90
        angle = abs(angle - square) < 6 ? square : (angle / 5).rounded() * 5
        rooms[s.room].plan.proposals[index].furniture[s.item].rotation = FurnitureEditor.normalized(angle)
        if let node = roomsNode.childNode(withName: "room-\(s.room)", recursively: false)?.childNode(withName: "furniture-\(s.item)", recursively: false) {
            node.eulerAngles.y = -Float(rooms[s.room].furniture[s.item].rotation * .pi / 180)
            node.parent.map { StudioRealism.follow($0, item: s.item, like: node) }
        }
        guard ended else { refreshMarkers(); return }
        rotationArm = nil
        rotationBase = nil
        // Вернули на прежний угол — правки нет: ни шага «Отменить», ни сохранения.
        if FurnitureEditor.normalized(rooms[s.room].furniture[s.item].rotation) == FurnitureEditor.normalized(base) {
            rooms[s.room].plan.proposals[index].furniture[s.item].rotation = base
            dropGestureStep()
            refreshMarkers()
        } else {
            // Повёрнутый предмет больше не «прижат к стене» — как при повороте на плане.
            rooms[s.room].plan.proposals[index].furniture[s.item].wall = nil
            commit(s.room)
        }
    }

    // MARK: Правки предметов

    var selectedItem: DesignFurniture? {
        guard let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) else { return nil }
        return rooms[s.room].furniture[s.item]
    }

    private func editSelected(_ body: (inout DesignFurniture, StudioRoom) -> Void) {
        guard let s = selection, rooms.indices.contains(s.room), let index = rooms[s.room].proposalIndex,
              rooms[s.room].furniture.indices.contains(s.item) else { return }
        let room = rooms[s.room]
        var item = room.furniture[s.item]
        body(&item, room)
        // Ничего не поменялось (тот же цвет или материал) — ни шага «Отменить», ни сохранения.
        guard item != room.furniture[s.item] else { return }
        pushHistory()
        rooms[s.room].plan.proposals[index].furniture[s.item] = item
        commit(s.room)
    }

    /// Зеркало, полотенцесушитель, бра на стене — всегда лицом в комнату: поворачивать нечего, говорим, что делать.
    func explainWallMounted() -> Bool {
        guard snapsToWalls, let item = selectedItem, item.isMounted, !item.isCeiling, item.wall != nil else { return false }
        toast = "Предмет висит на стене — перетащите его на другую стену".tr
        return true
    }

    func rotateSelected() {
        guard !explainWallMounted() else { return }
        let snap = snapsToWalls
        editSelected { item, room in item = FurnitureEditor.rotated(item, by: 90, walls: PlanWalls.numbered(room.plan), snap: snap) }
    }

    func colorSelected(_ hex: String?) { editSelected { item, _ in item.color = hex } }

    func materialSelected(_ id: String?) { editSelected { item, _ in item.material = id } }

    func resizeSelected(width: Double, depth: Double, height: Double) {
        editSelected { item, _ in item.width = width; item.depth = depth; item.height = height }
    }

    /// «Копия»: рядом с оригиналом (10 см вбок, у стены — вдоль неё), с тем же поворотом, цветом и материалом; выбрана.
    func duplicateSelected() {
        guard let s = selection, let index = rooms[s.room].proposalIndex, let item = selectedItem else { return }
        pushHistory()
        let placed = FurnitureEditor.placeBeside(item, plan: rooms[s.room].plan, furniture: rooms[s.room].furniture, snap: snapsToWalls)
        rooms[s.room].plan.proposals[index].furniture.append(placed)
        let added = rooms[s.room].furniture.count - 1
        commit(s.room)
        selection = Selection(room: s.room, item: added)
        dropAnimation(room: s.room, item: added)
    }

    func deleteSelected() {
        guard let s = selection, let index = rooms[s.room].proposalIndex, rooms[s.room].furniture.indices.contains(s.item) else { return }
        pushHistory()
        rooms[s.room].plan.proposals[index].furniture.remove(at: s.item)
        selection = nil
        commit(s.room)
    }

    /// Новый предмет — в комнату в фокусе, в свободное место; падает сверху и сразу выбран.
    func add(_ item: DesignFurniture, dropDelay: TimeInterval = 0) {
        guard rooms.indices.contains(focus) else { return }
        revealFurniture()
        pushHistory()
        let index = ensureProposal(focus)
        // Тот же расчёт, что у «сюда встанет» (`landingSpot`): предмет встаёт там, где обещал пунктир.
        let placed = centerPlacement(item, room: focus)
        rooms[focus].plan.proposals[index].furniture.append(placed)
        let added = rooms[focus].furniture.count - 1
        commit(focus)
        tool = .select
        selection = Selection(room: focus, item: added)
        // В 2D сцена не рисуется — там предмет просто стоит на месте (иначе застыл бы невидимым до входа в 3D).
        if mode == .inside, let node = roomsNode.childNode(withName: "room-\(focus)", recursively: false)?.childNode(withName: "furniture-\(added)", recursively: false) {
            wowDrop(node, delay: dropDelay)
        }
    }

    /// У комнаты без дизайна — свой: предметы скана (LiDAR) становятся мебелью, которую можно двигать.
    @discardableResult private func ensureProposal(_ room: Int) -> Int {
        if let index = rooms[room].proposalIndex { return index }
        let json = #"{"title":"Мой дизайн","style":"","summary":"","roomPurpose":""}"#
        guard var blank = try? JSONDecoder().decode(DesignProposal.self, from: Data(json.utf8)) else { return 0 }
        blank.title = "Мой дизайн".tr
        blank.furniture = Self.scannedFurniture(rooms[room].plan)
        blank.layoutVersion = 2
        rooms[room].plan.proposals.append(blank)
        rooms[room].proposalID = blank.id
        return rooms[room].plan.proposals.count - 1
    }

    /// Предметы скана (LiDAR) как мебель — в том же порядке, в каком их получит свой дизайн комнаты.
    /// Как в 3D (`Room3DBuilder`): один предмет, увиденный лидаром дважды, — один, «шкаф» без высоты — 0,9 м.
    /// `merged: false` — все предметы по порядку `plan.objects` (номер — номер предмета в плане).
    static func scannedFurniture(_ plan: FloorPlan, merged: Bool = true) -> [DesignFurniture] {
        var shown: [PlanObject] = []
        for object in plan.objects {
            let reach = max(0.25, min(object.width, object.depth) * 0.5)
            if merged, shown.contains(where: { $0.name == object.name && $0.center.distance(to: object.center) < reach }) { continue }
            shown.append(object)
        }
        return shown.map { object in
            let kind = FixtureModel.scanned(object.name)
            return DesignFurniture(name: object.name, kind: kind, x: object.center.x, y: object.center.y,
                                   width: max(0.2, object.width), depth: max(0.2, object.depth), rotation: FurnitureEditor.normalized(object.rotation * 180 / .pi),
                                   height: object.height ?? (kind == "storage" ? 0.9 : nil))
        }
    }

    // MARK: Студия: 2D‑холст, голос, этажи, ракурсы, кисть

    /// Касание на плане: предмет — выбрать; пол комнаты — фокус (с кистью — материал на комнату); пустое место — снять выбор.
    func select(room: Int?, item: Int?) {
        guard let room, rooms.indices.contains(room) else { selection = nil; return }
        focus = room
        if let item, rooms[room].furniture.indices.contains(item) {
            Haptics.tap()
            selection = Selection(room: room, item: item)
            return
        }
        selection = nil
        if brush { _ = applyLastFinish(finishSurface, room: room) }
    }

    /// Предмет после перетаскивания, поворота или смены размера на плане (один шаг «Отменить»).
    /// Середину унесли в другую комнату — предмет переходит в неё.
    func replaceFurniture(room: Int, item: Int, with value: DesignFurniture) {
        guard rooms.indices.contains(room), let index = rooms[room].proposalIndex, rooms[room].furniture.indices.contains(item) else { return }
        guard rooms[room].furniture[item] != value else { return }
        if let host = hostRoom(of: value, in: room), host != room {
            moveFurniture(Selection(room: room, item: item), to: host, value: value, pushing: true)
            return
        }
        pushHistory()
        rooms[room].plan.proposals[index].furniture[item] = value
        commit(room)
    }

    /// План комнаты после правки стен, проёмов или колонн на 2D‑холсте.
    func replacePlan(room: Int, with plan: FloorPlan) {
        // Номер комнаты мог устареть (сменили этаж или убрали комнату, пока шёл жест или был открыт лист): пишем
        // в комнату с этим планом, а не в чужую по старому номеру; её нет на этаже — не пишем ничего.
        var room = room
        if !(rooms.indices.contains(room) && rooms[room].id == plan.id) {
            guard let found = rooms.firstIndex(where: { $0.id == plan.id }) else { return }
            room = found
        }
        // Тот же план (стену вернули на место, форму закрыли без правок) — ни шага «Отменить», ни сохранения.
        guard !Self.sameContent(plan, rooms[room].plan) else { replaceStep = nil; return }
        pushHistory()
        replaceStep = editCount
        let chosen = rooms[room].proposalID
        var updated = plan
        updated.editedAt = Date()
        rooms[room].plan = updated
        rooms[room].proposalID = chosen.flatMap { id in updated.proposals.contains { $0.id == id } ? id : nil } ?? updated.proposals.last?.id
        rooms[room].revision += 1
        houseEdited(walls: true)
        commit(room)
    }

    /// Этаж дома: комнаты этого этажа, выбор — с чистого листа. «Отменить» и «Вернуть» у каждого этажа свои: история
    /// уходящего этажа откладывается, у нового — возвращается (снимок этажа отменяется только на нём самом).
    func setLevel(_ newLevel: Int) {
        guard levels.contains(newLevel), newLevel != level || rooms.isEmpty else { return }
        // Сначала снять выбор: начатая за угол правка размера сохраняется (и уходит в проект) до снимка планов этажа.
        selection = nil
        surfacePick = nil
        replaceStep = nil
        for index in rooms.indices { syncPlan(index) }
        // Концепция, выбранная у комнаты, переживает смену этажа: вернулись на этаж — та же, а не последняя.
        for room in rooms { if let id = room.proposalID { proposalChoices[room.id] = id } }
        var next = StudioRoom.rooms(plans, focus: nil, level: newLevel)
        for i in next.indices {
            if let id = proposalChoices[next[i].id], next[i].plan.proposals.contains(where: { $0.id == id }) { next[i].proposalID = id }
        }
        clearMeasure()
        eyeRoom = nil
        if eyeLevelInside {
            eyeLevelInside = false
            showQuality(quality.level)
        }
        floorTap = nil
        gestureStacks = nil
        parkedHistory[level] = (undo: history, redo: redoStack)
        rooms = next
        level = newLevel
        let main = RoomKind.leading(rooms.map(\.plan))
        focus = rooms.firstIndex { $0.id == main?.id } ?? 0
        let parked = parkedHistory.removeValue(forKey: newLevel)
        history = parked?.undo ?? []
        redoStack = parked?.redo ?? []
        canUndo = !history.isEmpty
        canRedo = !redoStack.isEmpty
        editStreak = nil
        buildRooms()
        revision += 1
        issues = [:]
        refreshDerived()
        if wholeHouse {
            houseLevelChanged()
        } else {
            needsFraming = true
            frameIfNeeded()
        }
        refreshLanding()
    }

    /// Ракурс 3D: сверху, из угла (повторно — следующий угол), от двери (глазами человека).
    /// `cycle: false` — «показать целиком» и возврат в 3D: угол остаётся прежним.
    func applyCamera(_ preset: CameraPreset, animated: Bool = true, cycle: Bool = true) {
        guard mode != .outside else { return }
        if cycle, preset == .corner, cameraPreset == .corner { corner = (corner + 1) % 4 }
        setEyeRoom(preset == .door && rooms.indices.contains(focus) ? focus : nil)
        cameraPreset = preset
        SCNTransaction.begin()
        SCNTransaction.animationDuration = StudioReel.span(animated ? 0.6 : 0)
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let size = view.map(\.bounds.size).flatMap { $0.width > 10 && $0.height > 10 ? $0 : nil } ?? canvasSize
        let aspect = size.height > 10 ? size.width / size.height : 0.5
        switch preset {
        case .top: frameCamera(top: true, aspect: aspect)
        case .corner: frameCamera(top: false, aspect: aspect)
        case .door: frameFromDoor()
        }
        SCNTransaction.commit()
    }

    /// Комната, в которую смотрят от двери (nil — ни в одну): её стены и потолок перестраиваются, пока летит камера.
    func setEyeRoom(_ index: Int?) {
        guard eyeRoom != index else { return }
        eyeRoom = index
        hideInteriorTops()
        syncInterior()
    }

    /// «Внутри»: встать в комнате в фокусе там, откуда её видно лучше всего. false — места не нашли (или видим весь дом целиком).
    func standInside() -> Bool {
        guard mode == .inside, rooms.indices.contains(focus) else { return false }
        let room = rooms[focus]
        func point(_ p: PlanPoint) -> SIMD2<Double> { let q = room.toApartment(p); return SIMD2(q.x, q.y) }
        let things: [StudioStand.Thing] = room.furniture.compactMap { item in
            // Ковёр не мешает стоять, люстра и полка — смотреть под ними.
            let low = item.elevation ?? 0, top = low + item.estimatedHeight
            guard top > 0.15, low < 1.2 else { return nil }
            let rect = PlanRect(center: PlanPoint(x: item.x, y: item.y), width: item.width, depth: item.depth, rotation: item.rotation * .pi / 180)
            return StudioStand.Thing(corners: rect.corners.map(point), tall: top > 1.45)
        }
        guard let spot = StudioStand.best(outline: room.plan.outline.map(point), things: things) else { return false }
        cameraRig.stop()
        setEyeRoom(nil)
        cameraPreset = nil
        let floor = Float(cameraRig.floorHeight)
        let eye = SIMD3<Float>(Float(spot.eye.x), floor + 1.6, Float(spot.eye.y))
        let target = SIMD3<Float>(Float(spot.target.x), floor + 1.15, Float(spot.target.y))
        setLens(StudioLens.eye(aspect: Double(viewAspect)), over: 0.6)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = StudioReel.span(reduceMotion ? 0 : 0.7)
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
        camera.simdPosition = eye
        camera.simdOrientation = simd_quatf(simd_float3x3(columns: lookBasis(from: eye, to: target)))
        SCNTransaction.commit()
        framedRoom = nil
        pivot = SCNVector3(target.x, target.y, target.z)
        view?.defaultCameraController.target = pivot
        return true
    }

    /// Камера на высоте глаз у входной двери комнаты в фокусе — смотрит в комнату.
    private func frameFromDoor() {
        guard rooms.indices.contains(focus) else { return }
        let room = rooms[focus]
        let walls = PlanWalls.numbered(room.plan)
        let b = room.plan.bounds
        let middle = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        var eye2 = middle
        if let side = walls.first(where: { !$0.doors.isEmpty }), let door = side.doors.first {
            eye2 = side.point(door.middle, offset: 0.45)
        } else if let side = walls.max(by: { $0.length < $1.length }) {
            eye2 = side.point(side.length / 2, offset: 0.45)
        }
        let a = room.toApartment(eye2), c = room.toApartment(middle)
        setLens(StudioLens.eye(aspect: Double(viewAspect)), over: 0.6)
        let eye = SIMD3<Float>(Float(a.x), 1.6, Float(a.y))
        var target = SIMD3<Float>(Float(c.x), 1.1, Float(c.y))
        if simd_distance(eye, target) < 0.5 { target += SIMD3<Float>(1, 0, 0) }
        camera.simdPosition = eye
        camera.simdOrientation = simd_quatf(simd_float3x3(columns: lookBasis(from: eye, to: target)))
        pivot = SCNVector3(target.x, target.y, target.z)
        if let view {
            view.defaultCameraController.target = pivot
            view.pointOfView = camera
        }
    }

    /// «В 3D»: камера наводится на выбранный предмет (или на комнату в фокусе).
    func lookAtSelection(animated: Bool = true) {
        guard mode != .outside else { return }
        var center: PlanPoint?
        var radius = 2.2
        // Предмет — вместе с тем, что вокруг: квадрат не меньше 2,4 м по полу и по высоте до верха предмета (не ниже 1 м)
        // вписывается в свободную от панелей часть экрана. По одному радиусу камера не учитывала узкий кадр телефона:
        // по ширине в кадр попадало втрое меньше, чем по высоте, и выбранное кресло заполняло весь экран.
        var context: [SIMD3<Double>] = []
        if let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) {
            let item = rooms[s.room].furniture[s.item]
            let middle = rooms[s.room].toApartment(PlanPoint(x: item.x, y: item.y))
            center = middle
            radius = max(1.6, max(item.width, item.depth) * 1.6)
            let half = max(1.2, max(item.width, item.depth) * 1.1)
            let top = max(1.0, (item.elevation ?? 0) + item.estimatedHeight)
            for dx in [-half, half] {
                for dz in [-half, half] {
                    context.append(SIMD3<Double>(middle.x + dx, 0, middle.y + dz))
                    context.append(SIMD3<Double>(middle.x + dx, top, middle.y + dz))
                }
            }
        } else if rooms.indices.contains(focus) {
            let b = rooms[focus].plan.bounds
            center = rooms[focus].toApartment(PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2))
            radius = max(2.5, max(b.maxX - b.minX, b.maxY - b.minY) * 0.9)
        }
        guard let center else { return }
        setLens(StudioLens.overview, over: 0.6)
        setEyeRoom(nil)
        cameraPreset = nil
        let aim = SIMD3<Float>(Float(center.x), 0.4, Float(center.y))
        let azimuth: Float = 0.42 + Float(corner) * .pi / 2, elevation: Float = 0.8
        let direction = SIMD3<Float>(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))
        var eye = aim + direction * Float(radius * 2.2)
        var orientation = simd_quatf(simd_float3x3(columns: lookBasis(from: eye, to: aim)))
        var target = aim
        if !context.isEmpty, let fitted = fittedPose(context, direction: direction) {
            eye = fitted.eye
            orientation = fitted.orientation
            target = fitted.pivot
        }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = StudioReel.span(animated ? 0.6 : 0)
        camera.simdPosition = eye
        camera.simdOrientation = orientation
        SCNTransaction.commit()
        pivot = SCNVector3(target.x, target.y, target.z)
        view?.defaultCameraController.target = pivot
    }

    /// Повернуть выбранный на угол (голос: «поверни на 45»); у стены — ровно к ней.
    func rotateSelected(by degrees: Double) {
        editSelected { item, room in item = FurnitureEditor.rotated(item, by: degrees, walls: PlanWalls.numbered(room.plan), snap: abs(degrees.truncatingRemainder(dividingBy: 90)) < 0.5) }
    }

    /// Голос: предмет в комнату `room` у окна, двери, стены или по центру. Возвращает поставленный.
    @discardableResult func add(_ item: DesignFurniture, room: Int, near: String?) -> DesignFurniture? {
        guard rooms.indices.contains(room) else { return nil }
        revealFurniture()
        pushHistory()
        let index = ensureProposal(room)
        let placed = StudioPlacement.place(item, near: near, plan: rooms[room].plan, furniture: rooms[room].furniture)
        rooms[room].plan.proposals[index].furniture.append(placed)
        let added = rooms[room].furniture.count - 1
        focus = room
        commit(room)
        tool = .select
        selection = Selection(room: room, item: added)
        dropAnimation(room: room, item: added)
        return placed
    }

    /// iPad: предмет каталога брошен на план — в эту точку (координаты комнаты).
    func add(_ item: DesignFurniture, room: Int, at point: PlanPoint) {
        guard rooms.indices.contains(room) else { return }
        revealFurniture()
        pushHistory()
        let index = ensureProposal(room)
        let placed = pointPlacement(item, room: room, at: point)
        rooms[room].plan.proposals[index].furniture.append(placed)
        focus = room
        commit(room)
        // Как у других способов добавить: новый предмет выбран в «Выборе», его сразу можно вести (с рулеткой — нельзя).
        tool = .select
        selection = Selection(room: room, item: rooms[room].furniture.count - 1)
        dropAnimation(room: room, item: rooms[room].furniture.count - 1)
    }

    /// Новый или выбранный голосом предмет должен быть виден и выбран: «Скрыть мебель» («Вид и привязки») и слой
    /// «Мебель» выключаются, на плане — снова «Выбор» (с инструментом «Стены» и т. п. выбор не виден).
    func revealFurniture() {
        if followsViewPrefs, StudioPrefs.shared.hideFurniture { StudioPrefs.shared.setHideFurniture(false, studio: self) }
        if !layers.furniture { layers.furniture = true }
        if planTool != .select { planTool = .select }
    }

    private func dropAnimation(room: Int, item: Int) {
        guard mode != .plan, let node = roomsNode.childNode(withName: "room-\(room)", recursively: false)?.childNode(withName: "furniture-\(item)", recursively: false) else { return }
        wowDrop(node, delay: 0)
    }

    /// «гостин» → номер комнаты этажа; nil — не названа или не нашлась.
    func roomIndex(named query: String?) -> Int? {
        guard let query = query?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else { return nil }
        let stem = query.count > 5 ? String(query.prefix(query.count - 2)) : query
        return rooms.indices.first { index in
            let name = rooms[index].plan.name.lowercased(), local = rooms[index].plan.name.tr.lowercased()
            return name.contains(stem) || local.contains(stem) || stem.contains(name)
        }
    }

    /// Переименовать проект (квартиру или комнату): все планы проекта, затем сохранить каждый.
    func renameProject(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        title = clean
        let apartment = rooms.count > 1 || plans.count > 1 || rooms.first?.plan.apartmentID != nil
        for index in rooms.indices {
            if apartment { rooms[index].plan.apartmentName = clean } else { rooms[index].plan.name = clean }
            syncPlan(index)
        }
        for i in plans.indices where apartment { plans[i].apartmentName = clean }
        for plan in plans { onSave?(plan) }
        // Название проекта — не шаг «Отменить»: снимки истории (и отложенной истории этажей) получают его тоже, иначе
        // «Отменить» правки, сделанной до переименования, вернуло бы и сохранило прежнее название.
        let single = rooms.first?.id
        func renamed(_ snapshot: [StudioRoom]) -> [StudioRoom] {
            snapshot.map { room -> StudioRoom in
                var copy = room
                if apartment {
                    // Одна комната без квартиры — снимок до «Добавить комнату»: она снова отдельная, название её.
                    if copy.plan.apartmentID != nil || copy.plan.apartmentName != nil || snapshot.count > 1 { copy.plan.apartmentName = clean }
                } else if copy.id == single {
                    copy.plan.name = clean
                }
                return copy
            }
        }
        mapSnapshots(renamed)
        revision += 1
    }

    /// Все снимки «Отменить» и «Вернуть»: этого этажа, начатого жеста и отложенные у других этажей.
    private func mapSnapshots(_ change: ([StudioRoom]) -> [StudioRoom]) {
        history = history.map(change)
        redoStack = redoStack.map(change)
        gestureStacks = gestureStacks.map { (undo: $0.undo.map(change), redo: $0.redo.map(change), edits: $0.edits) }
        parkedHistory = parkedHistory.mapValues { (undo: $0.undo.map(change), redo: $0.redo.map(change)) }
    }

    /// План перед сохранением. Детали, замеры и высоту потолка скан дописывает в комнату (`stored` — она в хранилище) уже после
    /// того, как её открыли здесь: они ложатся во все копии студии и в снимки «Отменить» — ни правка, ни отмена их не сотрёт.
    func withLateScan(_ plan: FloorPlan, stored: FloorPlan?) -> FloorPlan {
        guard let stored, let original = taken[plan.id] else { taken[plan.id] = plan; return plan }
        func late(_ copy: FloorPlan) -> FloorPlan {
            copy.id == plan.id ? PlanEditor.carryingLateScan(copy, original: original, stored: stored) : copy
        }
        func filled(_ snapshot: [StudioRoom]) -> [StudioRoom] {
            snapshot.map { room in var copy = room; copy.plan = late(room.plan); return copy }
        }
        let out = late(plan), higher = out.ceilingHeight != plan.ceilingHeight
        taken[plan.id] = out
        guard higher || out.features != plan.features || out.survey != plan.survey || out.scan3D != plan.scan3D else { return out }
        plans = plans.map(late)
        rooms = filled(rooms)
        mapSnapshots(filled)
        if higher || out.features != plan.features, let index = rooms.firstIndex(where: { $0.id == plan.id }) { rebuildRoom(index) }
        revision += 1
        return out
    }

    /// Кисть отделки в 3D: касание пола, стены или потолка — последний выбранный материал этой поверхности.
    func paint(at point: CGPoint) -> Bool {
        guard let hit = surfaceHit(at: point) else { return false }
        finishSurface = hit.surface
        guard applyLastFinish(hit.surface, room: hit.room) else { return false }
        Haptics.tap()
        return true
    }

    /// Касание поверхности открывает её материалы: в 3D комнат, а не у «Дома с улицы» и не в «Рендере».
    private var onSurface: Bool { followsViewPrefs && renderHome == nil && !(wholeHouse && housePreset == .outside) }

    /// Что под пальцем — пол, стена или потолок — и в какой комнате. Мебель и метки насквозь не считаются.
    func surfaceHit(at point: CGPoint) -> (room: Int, surface: AssistantSurface)? {
        guard let view else { return nil }
        for hit in view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true]) {
            var node: SCNNode? = hit.node
            var room: Int?
            var isFurniture = false
            while let current = node {
                if let name = current.name {
                    if name.hasPrefix("furniture-") { isFurniture = true }
                    if name == "studio-mark" { isFurniture = true }
                    if name.hasPrefix("room-"), let r = Int(name.dropFirst(5)) { room = r; break }
                }
                node = current.parent
            }
            guard !isFurniture, let room, rooms.indices.contains(room) else { continue }
            let n = hit.worldNormal, y = hit.worldCoordinates.y
            if abs(n.y) > 0.7, y < 0.2 { return (room, .floor) }
            if n.y < -0.7 { return (room, .ceiling) }
            if abs(n.y) < 0.35 { return (room, .walls) }
        }
        return nil
    }

    /// Последний выбранный материал поверхности — на комнату. false — материал ещё не выбран.
    @discardableResult func applyLastFinish(_ surface: AssistantSurface, room: Int) -> Bool {
        switch surface {
        case .floor: guard let floor = lastFloor else { return false }; setFloor(floor, room: room)
        case .walls:
            if let paint = lastWall.paint { setWallPaint(paint, room: room) } else if let pattern = lastWall.pattern { setWallPattern(pattern, room: room) } else { return false }
        case .ceiling: guard let ceiling = lastCeiling else { return false }; setCeiling(ceiling, room: room)
        case .skirting: guard let hex = lastSkirting else { return false }; setSkirting(hex, room: room)
        }
        focus = room
        toast = surfaceName(surface).tr + " — " + rooms[room].plan.name.tr
        return true
    }

    /// Название поверхности для тостов и панели.
    func surfaceName(_ surface: AssistantSurface) -> String {
        switch surface { case .floor: return "Пол"; case .walls: return "Стены"; case .ceiling: return "Потолок"; case .skirting: return "Плинтус" }
    }

    /// Название текущего материала поверхности для кисти: «Дуб натуральный».
    func lastFinishName(_ surface: AssistantSurface) -> String? {
        switch surface {
        case .floor: return lastFloor?.name
        case .walls: return lastWall.paint?.name ?? lastWall.pattern?.name
        case .ceiling: return lastCeiling?.name
        case .skirting: return lastSkirting.flatMap { hex in ProStudioView.skirtings.first { $0.0 == hex }?.1 }
        }
    }

    // MARK: Отделка

    // Тот же материал, что уже стоит (повторное касание образца, кисть по той же комнате), — правки нет: ни шага
    // «Отменить», ни сохранения.

    func setFloor(_ floor: FinishFloor, room: Int? = nil) {
        let focus = room ?? self.focus
        guard rooms.indices.contains(focus) else { return }
        lastFloor = floor
        pushGestureStep()
        let index = ensureProposal(focus)
        if let info = FinishNames.floors[floor.id] {
            rooms[focus].plan.proposals[index].floor.material = floor.name
            rooms[focus].plan.proposals[index].floor.color = info.hex
            rooms[focus].plan.proposals[index].floor.english = info.english
        } else if let user = UserMaterialFiles.material(floor.id) {
            rooms[focus].plan.proposals[index].floor.material = user.name
            rooms[focus].plan.proposals[index].floor.color = UserMaterialFiles.averageHex(floor.id)
            rooms[focus].plan.proposals[index].floor.english = "custom floor finish from a product photo (\(user.sizeText))"
        }
        rooms[focus].plan.proposals[index].floor.pattern = floor.id
        if !commit(focus) { dropGestureStep() }
    }

    func setWallPaint(_ swatch: FinishSwatch, room: Int? = nil) {
        let focus = room ?? self.focus
        guard rooms.indices.contains(focus) else { return }
        lastWall = (swatch, nil)
        pushGestureStep()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].walls.pattern = ""
        rooms[focus].plan.proposals[index].walls.material = "Краска: \(swatch.name)"
        rooms[focus].plan.proposals[index].walls.color = swatch.hex
        rooms[focus].plan.proposals[index].walls.english = "smooth matte painted walls in \(swatch.hex) colour"
        if !commit(focus) { dropGestureStep() }
    }

    func setWallPattern(_ pattern: WallFinish, room: Int? = nil) {
        let focus = room ?? self.focus
        guard rooms.indices.contains(focus) else { return }
        lastWall = (nil, pattern)
        pushGestureStep()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].walls.pattern = pattern.id
        rooms[focus].plan.proposals[index].walls.material = pattern.name
        rooms[focus].plan.proposals[index].walls.color = pattern.hex
        rooms[focus].plan.proposals[index].walls.english = pattern.english
        if !commit(focus) { dropGestureStep() }
    }

    func setCeiling(_ swatch: FinishSwatch, room: Int? = nil) {
        let focus = room ?? self.focus
        guard rooms.indices.contains(focus) else { return }
        lastCeiling = swatch
        pushGestureStep()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].ceiling.material = "Потолок: \(swatch.name)"
        rooms[focus].plan.proposals[index].ceiling.color = swatch.hex
        rooms[focus].plan.proposals[index].ceiling.english = "smooth matte ceiling in \(swatch.hex) colour"
        if !commit(focus) { dropGestureStep() }
    }

    func setSkirting(_ hex: String, room: Int? = nil) {
        let focus = room ?? self.focus
        guard rooms.indices.contains(focus) else { return }
        lastSkirting = hex
        pushGestureStep()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].skirting = hex
        if !commit(focus) { dropGestureStep() }
    }

    /// Та же отделка, что в другой комнате: «пол как в спальне». false — там она не выбрана или уже такая же.
    @discardableResult func copyFinish(_ surface: AssistantSurface, from source: Int, to room: Int) -> Bool {
        guard source != room, rooms.indices.contains(source), rooms.indices.contains(room), let given = rooms[source].proposal else { return false }
        pushGestureStep()
        let index = ensureProposal(room)
        switch surface {
        case .floor: rooms[room].plan.proposals[index].floor = given.floor
        case .walls: rooms[room].plan.proposals[index].walls = given.walls
        case .ceiling: rooms[room].plan.proposals[index].ceiling = given.ceiling
        case .skirting: rooms[room].plan.proposals[index].skirting = given.skirting
        }
        guard commit(room) else { dropGestureStep(); return false }
        return true
    }

    /// План комнаты поменяли в другом окне (окна и двери, «Списком») — берём свежий; это один шаг «Отменить».
    /// Не сохраняет: лист уже сохранил.
    func reload(_ plan: FloorPlan) {
        guard let index = rooms.firstIndex(where: { $0.id == plan.id }) else { return }
        if rooms[index].plan.editedAt != plan.editedAt { pushHistory() }
        rooms[index].plan = plan
        taken[plan.id] = plan
        rooms[index].revision += 1
        if rooms[index].proposalIndex == nil { rooms[index].proposalID = plan.proposals.last?.id }
        syncPlan(index)
        rebuildRoom(index)
        revision += 1
        refreshDerived(rooms: [index])
        houseEdited(walls: true)
    }

    /// Из прогулки вернулись с другими стенами или полом: комнаты студии — те же, всё одним шагом «Отменить».
    func adoptFinishes(_ fresh: [FloorPlan]) {
        var changed: [Int] = []
        for index in rooms.indices {
            guard let plan = fresh.first(where: { $0.id == rooms[index].id }) else { continue }
            if let mine = rooms[index].proposal {
                guard let given = plan.proposals.first(where: { $0.id == mine.id }), given.walls != mine.walls || given.floor != mine.floor else { continue }
            } else if plan.proposals.isEmpty { continue }
            changed.append(index)
        }
        guard !changed.isEmpty else { return }
        pushHistory()
        for index in changed {
            guard let plan = fresh.first(where: { $0.id == rooms[index].id }) else { continue }
            if let at = rooms[index].proposalIndex, let given = plan.proposals.first(where: { $0.id == rooms[index].plan.proposals[at].id }) {
                rooms[index].plan.proposals[at].walls = given.walls
                rooms[index].plan.proposals[at].floor = given.floor
                rooms[index].plan.proposals[at].editedAt = given.editedAt
            } else {
                rooms[index].plan.proposals = plan.proposals
                rooms[index].proposalID = plan.proposals.last?.id
            }
            syncPlan(index)
            rebuildRoom(index)
        }
        revision += 1
        refreshDerived(rooms: changed)
        houseEdited(walls: false)
    }

    /// Пол и стены, которые подбор положил (`laid`), — какими были до него (`was`); выбранное потом и остальные правки
    /// остаются. Один шаг «Отменить».
    func restoreFinishes(_ was: [StudioRoom], laid: [StudioRoom]) {
        batch {
            for room in was {
                guard let design = room.proposal, let put = laid.first(where: { $0.id == room.id })?.proposal,
                      let index = rooms.firstIndex(where: { $0.id == room.id }), let at = rooms[index].proposalIndex,
                      rooms[index].plan.proposals[at].id == design.id else { continue }
                if rooms[index].plan.proposals[at].floor == put.floor { rooms[index].plan.proposals[at].floor = design.floor }
                if rooms[index].plan.proposals[at].walls == put.walls { rooms[index].plan.proposals[at].walls = design.walls }
                commit(index)
            }
        }
    }

    /// После экрана «Окна и проёмы» (`PlanEditorView`): он сам сохраняет свою комнату и вторую сторону общей двери —
    /// соседнюю комнату. Своя комната берётся всегда (как `reload`), соседние — только если в хранилище план новее
    /// студийного: иначе следующая правка соседки записала бы старую дверь поверх. Всё — одним шагом «Отменить».
    func reloadEdited(_ fresh: [FloorPlan], target id: UUID) {
        let changed = fresh.filter { plan in
            guard let room = rooms.first(where: { $0.id == plan.id }) else { return false }
            if plan.id == id { return true }
            guard let newer = plan.editedAt else { return false }
            return newer > (room.plan.editedAt ?? .distantPast)
        }
        let outer = batching
        defer { batching = outer }
        // Первый изменившийся план — свой шаг «Отменить», остальные — в тот же шаг.
        for plan in changed.filter({ $0.id == id }) + changed.filter({ $0.id != id }) {
            let edits = editCount
            reload(plan)
            if editCount != edits { batching = true }
        }
    }

    /// Пока студию закрывал другой экран (прогулка, чертежи), сохранённые планы пополнились: пришёл дизайн от ИИ или предмет
    /// с фото. Берём их в студию одним шагом «Отменить» — иначе следующая правка записала бы поверх старую копию.
    /// true — среди нового есть дизайн.
    func pickUpSaved(_ fresh: [FloorPlan]) -> Bool {
        var designed = false
        let outer = batching
        defer { batching = outer }
        for plan in fresh {
            guard let at = plans.firstIndex(where: { $0.id == plan.id }) else { continue }
            _ = withLateScan(plans[at], stored: plan)
            guard !Self.sameContent(plans[at], plan) else { continue }
            taken[plan.id] = plan
            let added = plan.proposals.last { fresh in !plans[at].proposals.contains { $0.id == fresh.id } }
            if added?.designModel != nil { designed = true }
            if let index = rooms.firstIndex(where: { $0.id == plan.id }) {
                pushHistory()
                batching = true
                selection = nil
                rooms[index].plan = plan
                if let added { rooms[index].proposalID = added.id }
                rooms[index].revision += 1
                syncPlan(index)
                rebuildRoom(index)
                revision += 1
                refreshDerived(rooms: [index])
                houseEdited(walls: true)
            } else if let added {
                _ = storeDesign(added, room: plan.id)
            } else {
                plans[at] = plan
            }
        }
        return designed
    }

    /// Концепция ИИ‑дизайнера пришла, когда открыт другой этаж. Этаж сам не переключаем: под пальцем мог идти жест,
    /// мог быть открыт лист этого этажа. Концепция ложится в план комнаты и сразу сохраняется; на её этаже она будет
    /// выбрана, а «Отменить» там её не уберёт (она есть и в отложенных снимках того этажа).
    /// Возвращает номер этажа для подписи («Этаж 2»); nil — комнаты больше нет.
    func storeDesign(_ proposal: DesignProposal, room id: UUID) -> Int? {
        guard let index = plans.firstIndex(where: { $0.id == id }) else { return nil }
        if !plans[index].proposals.contains(where: { $0.id == proposal.id }) { plans[index].proposals.append(proposal) }
        plans[index].editedAt = Date()
        proposalChoices[id] = proposal.id
        let floor = plans[index].level ?? 0
        if var parked = parkedHistory[floor] {
            parked.undo = parked.undo.map { Self.adding(proposal, room: id, to: $0) }
            parked.redo = parked.redo.map { Self.adding(proposal, room: id, to: $0) }
            parkedHistory[floor] = parked
        }
        houseStage.edited([floor], walls: false)
        onSave?(plans[index])
        return (levels.firstIndex(of: floor) ?? 0) + 1
    }

    /// Снимок этажа, где у комнаты `id` есть концепция `proposal` (если её там ещё не было).
    private static func adding(_ proposal: DesignProposal, room id: UUID, to snapshot: [StudioRoom]) -> [StudioRoom] {
        snapshot.map { room in
            guard room.id == id, !room.plan.proposals.contains(where: { $0.id == proposal.id }) else { return room }
            var copy = room
            copy.plan.proposals.append(proposal)
            return copy
        }
    }

    /// Новая концепция ИИ‑дизайнера для комнаты: план с ней, концепция выбрана — один шаг «Отменить», сохранение.
    func applyDesign(room: Int, plan: FloorPlan, proposal: UUID) {
        guard rooms.indices.contains(room), rooms[room].id == plan.id, plan.proposals.contains(where: { $0.id == proposal }) else { return }
        pushHistory()
        selection = nil
        rooms[room].plan = plan
        rooms[room].proposalID = proposal
        rooms[room].revision += 1
        commit(room)
    }

    // MARK: Сохранение, «Отменить» и «Вернуть»

    func pushHistory() {
        guard !batching else { return }
        replaceStep = nil
        editStreak = nil
        gestureStacks = nil
        editCount += 1
        history.append(rooms)
        if history.count > 60 { history.removeFirst() }
        canUndo = true
        redoStack.removeAll()
        canRedo = false
    }

    /// Вторая сторона общей двери (лист «Тип и цена»): тот же шаг «Отменить», что и первая сторона — снимок до её
    /// правки уже в истории. Сохраняется, как любая правка.
    func replaceTwinPlan(room: Int, with plan: FloorPlan) {
        // Первая сторона не менялась (или её шаг уже не последний) — у второй свой шаг.
        guard replaceStep == editCount else { replacePlan(room: room, with: plan); replaceStep = nil; return }
        let outer = batching
        batching = true
        defer { batching = outer; replaceStep = nil }
        replacePlan(room: room, with: plan)
    }

    /// Несколько правок — один шаг «Отменить» («Все комнаты» в отделке). Ни одна комната не поменялась (тот же
    /// материал везде) — шага нет и «Вернуть» на месте, как у одной комнаты.
    func batch(_ body: () -> Void) {
        let before = (undo: history, redo: redoStack, edits: editCount)
        pushHistory()
        batching = true
        batchChanged = false
        body()
        batching = false
        guard !batchChanged else { return }
        history = before.undo
        redoStack = before.redo
        editCount = before.edits
        canUndo = !history.isEmpty
        canRedo = !redoStack.isEmpty
    }

    /// Шаг «Отменить», который может оказаться пустым: жест над предметом (вести, крутить, тянуть за угол) или выбор
    /// отделки. Обе истории запоминаются — правки не вышло, `dropGestureStep` вернёт их как было.
    func pushGestureStep() {
        guard !batching else { return }
        let stacks = (undo: history, redo: redoStack, edits: editCount)
        pushHistory()
        gestureStacks = stacks
    }

    /// Правки не вышло (подержали и отпустили, вернули на место, тот же материал): «Отменить» и «Вернуть» — как до
    /// шага (пустого шага нет, «Вернуть» не потерян).
    func dropGestureStep() {
        guard let stacks = gestureStacks else { return }
        gestureStacks = nil
        history = stacks.undo
        redoStack = stacks.redo
        editCount = stacks.edits
        canUndo = !history.isEmpty
        canRedo = !redoStack.isEmpty
    }

    /// Есть что отменить хоть на одном этаже (история других этажей отложена): пример без сохранения спрашивает перед выходом.
    var hasUndoableEdits: Bool { canUndo || parkedHistory.values.contains { !$0.undo.isEmpty } }

    /// Правка готова: комната перерисовывается и сохраняется (кнопки «Сохранить» нет — как в профессиональных студиях).
    /// Сохраняется и отмечается правкой (`editedAt` концепции) только то, что правда поменялось против сохранённой копии
    /// (`plans`): пустая правка не делает готовую презентацию устаревшей и не просит пересобрать её за кредиты.
    /// true — правка была (сохранена).
    @discardableResult func commit(_ room: Int) -> Bool {
        guard rooms.indices.contains(room) else { return false }
        let saved = plans.first { $0.id == rooms[room].id }
        let changed = saved.map { !Self.sameContent(rooms[room].plan, $0) } ?? true
        if changed {
            batchChanged = true
            if let index = rooms[room].proposalIndex { rooms[room].plan.proposals[index].editedAt = Date() }
        } else if let saved {
            // Те же данные — и отметки правки прежние (пустая правка стен ставит свою отметку плану).
            rooms[room].plan = saved
        }
        syncPlan(room)
        rebuildRoom(room)
        if changed { onSave?(rooms[room].plan) }
        revision += 1
        refreshDerived(rooms: [room])
        houseEdited(walls: false)
        refreshLanding()
        return changed
    }

    /// Копия плана комнаты — в общий список планов проекта (этажи, экспорт).
    func syncPlan(_ room: Int) {
        guard rooms.indices.contains(room) else { return }
        if let i = plans.firstIndex(where: { $0.id == rooms[room].id }) { plans[i] = rooms[room].plan } else { plans.append(rooms[room].plan) }
    }

    /// Цены объекта поменялись (уровень, свои цены, черновые, регион, рыночный прайс): смета пересчитывается сразу —
    /// итог на холсте и «Смета PDF» не ждут следующей правки комнаты.
    func refreshEstimate() {
        StudioOpeningPrice.reset()
        estimate = quoted(rooms.map { (plan: $0.plan, proposal: $0.proposal) }, floor: levels.count > 1).furnished
    }

    /// Та же смета, что на «Смете», а мебель дизайна — рядом.
    private func quoted(_ rooms: [(plan: FloorPlan, proposal: DesignProposal?)], floor: Bool = false) -> RepairQuote {
        RepairQuote.studio(rooms, options: StudioEstimate.defaultOptions ?? .init(), floor: floor)
    }

    /// Планы всех этажей; выбранный в студии вариант — у каждого последний.
    var chosenPlans: [FloorPlan] {
        let chosen = chosenProposals
        return plans.map { $0.choosing(chosen[$0.id]) }
    }

    /// Комнаты всего проекта с выбранными вариантами, этаж за этажом: документ — на весь дом, а не на открытый этаж.
    var wholeRooms: [(plan: FloorPlan, proposal: DesignProposal?)] {
        let all = chosenPlans
        return levels.flatMap { level in all.filter { ($0.level ?? 0) == level } }.map { (plan: $0, proposal: $0.chosenProposal?.placed(in: $0)) }
    }

    /// Смета всего проекта: щит, вывоз мусора и свои работы объекта — один раз на все этажи.
    var wholeQuote: RepairQuote { quoted(wholeRooms) }

    /// Смета и замечания по расстановке. `rooms: nil` — все комнаты.
    func refreshDerived(rooms changed: [Int]? = nil) {
        refreshEstimate()
        for index in changed ?? Array(rooms.indices) where rooms.indices.contains(index) {
            if let proposal = rooms[index].proposal {
                issues[index] = LayoutCheck.issues(plan: rooms[index].plan, furniture: proposal.placed(in: rooms[index].plan).furniture)
            } else {
                issues[index] = nil
            }
        }
        if changed == nil { issues = issues.filter { rooms.indices.contains($0.key) } }
    }

    func undo() {
        guard let previous = history.popLast() else { return }
        redoStack.append(rooms)
        restore(previous)
        canUndo = !history.isEmpty
        canRedo = true
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        history.append(rooms)
        restore(next)
        canUndo = true
        canRedo = !redoStack.isEmpty
    }

    private func restore(_ snapshot: [StudioRoom]) {
        replaceStep = nil
        editStreak = nil
        gestureStacks = nil
        resizing = nil
        pendingCorner = nil
        // Комнату добавили или удалили: этаж собирается заново, ушедшие — из проекта, вернувшиеся — сохраняются.
        if snapshot.map(\.id) != rooms.map(\.id) {
            let before = Set(rooms.map(\.id)), after = Set(snapshot.map(\.id))
            let gone = rooms.filter { !after.contains($0.id) }.map(\.plan)
            let shown = rooms
            rooms = snapshot
            selection = nil
            surfacePick = nil
            clearMeasure()
            eyeRoom = nil
            for plan in gone {
                plans.removeAll { $0.id == plan.id }
                if !deletedRooms.contains(where: { $0.id == plan.id }) { deletedRooms.append(plan) }
                onDelete?(plan)
            }
            for index in rooms.indices {
                syncPlan(index)
                if !before.contains(rooms[index].id) {
                    deletedRooms.removeAll { $0.id == rooms[index].id }
                    onRestore?(rooms[index].id)
                }
                onSave?(rooms[index].plan)
            }
            if !rooms.indices.contains(focus) { focus = max(0, rooms.count - 1) }
            roomsChanged(from: shown)
            buildRooms()
            houseEdited(walls: true)
            revision += 1
            issues = [:]
            refreshDerived()
            refreshLanding()
            Haptics.tap()
            return
        }
        let changed = rooms.indices.filter { snapshot.indices.contains($0) && Self.differs(snapshot[$0], rooms[$0]) }
        // Проект из одной комнаты называется по ней: «Отменить» переименования комнаты возвращает и заголовок.
        if rooms.count == 1, plans.count <= 1, rooms[0].plan.apartmentID == nil, snapshot[0].plan.name != rooms[0].plan.name {
            if title == rooms[0].plan.name { title = snapshot[0].plan.name } else if title == rooms[0].plan.name.tr { title = snapshot[0].plan.name.tr }
        }
        // Выбранный предмет держим за сам предмет, а не за номер: «Отменить» удаления сдвигает номера соседей.
        let chosen = selectedItem
        let before: (count: Int, concept: UUID?)? = selection.flatMap { s in rooms.indices.contains(s.room) ? (count: rooms[s.room].furniture.count, concept: rooms[s.room].proposalID) : nil }
        // Места комнат — нынешние: снимок отложенной истории этажа мог остаться от прежней раскладки дома
        // (на другом этаже добавили или убрали комнату — дом разложен заново).
        rooms = snapshot.indices.map { i in
            StudioRoom(plan: snapshot[i].plan, proposalID: snapshot[i].proposalID, turn: rooms[i].turn, shift: rooms[i].shift,
                       revision: snapshot[i].revision)
        }
        if let s = selection {
            if let chosen, let before, rooms.indices.contains(s.room), rooms[s.room].proposalID == before.concept {
                let list = rooms[s.room].furniture
                if list.count != before.count {
                    selection = list.firstIndex(of: chosen).map { Selection(room: s.room, item: $0) }
                } else if !list.indices.contains(s.item) { selection = nil }
            } else { selection = nil }
        }
        for index in changed { syncPlan(index); rebuildRoom(index); onSave?(rooms[index].plan) }
        if !changed.isEmpty { houseEdited(walls: true) }
        revision += 1
        refreshDerived()
        refreshLanding()
        Haptics.tap()
    }

    private static func differs(_ a: StudioRoom, _ b: StudioRoom) -> Bool {
        if a.revision != b.revision || a.plan.editedAt != b.plan.editedAt || a.plan.name != b.plan.name { return true }
        if a.proposalID != b.proposalID || a.plan.proposals.count != b.plan.proposals.count { return true }
        for (p, q) in zip(a.plan.proposals, b.plan.proposals) {
            if p.furniture != q.furniture { return true }
            if p.floor != q.floor || p.walls != q.walls || p.ceiling != q.ceiling { return true }
            if p.skirting != q.skirting { return true }
        }
        return false
    }

    /// Те же данные плана без отметок правки (`editedAt` плана и концепций): правка, после которой всё как было (стену
    /// вернули на место, выбрали тот же цвет), не сохраняется и не делает готовую презентацию устаревшей. Сначала дешёвые
    /// поля, затем план целиком (JSON с отсортированными ключами); сравнить не вышло — «разные» (сохраняем, как раньше).
    private static func sameContent(_ a: FloorPlan, _ b: FloorPlan) -> Bool {
        guard a.id == b.id, a.name == b.name, a.ceilingHeight == b.ceilingHeight, a.level == b.level,
              a.segments.count == b.segments.count, a.floorPolygon == b.floorPolygon, a.columns == b.columns,
              a.features == b.features, a.proposals.count == b.proposals.count else { return false }
        for (p, q) in zip(a.proposals, b.proposals) {
            if p.id != q.id || p.furniture != q.furniture || p.skirting != q.skirting { return false }
            if p.floor != q.floor || p.walls != q.walls || p.ceiling != q.ceiling { return false }
        }
        var x = a, y = b
        x.editedAt = nil
        y.editedAt = nil
        for i in x.proposals.indices { x.proposals[i].editedAt = nil }
        for i in y.proposals.indices { y.proposals[i].editedAt = nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let first = try? encoder.encode(x), let second = try? encoder.encode(y) else { return false }
        return first == second
    }

    // MARK: Замер: длина, площадь, высота

    func clearMeasure() {
        measure = []
        measureText = nil
        areaRoom = nil
        labels.measure = nil
        refreshMarkers()
    }

    private func measureTap(_ point: CGPoint) {
        guard let view else { return }
        switch measureKind {
        case .length:
            // Только комнаты этажа: верхние этажи «Весь дом» — прозрачные призраки, но луч они ловят первыми,
            // и точка повисла бы на них, а длина вышла бы короче.
            let hits = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true, .rootNode: roomsNode])
            guard let hit = hits.first(where: { !Self.isMark($0.node) }) else { return }
            let p = SIMD3<Float>(hit.worldCoordinates)
            measure = measure.count >= 2 ? [p] : measure + [p]
            measureText = measure.count == 2 ? StudioNumber.length(Double(simd_distance(measure[0], measure[1]))) : nil
        case .height:
            guard let floor = floorPoint(point), let r = room(at: floor) else { return }
            let ceiling = Float(rooms[r].plan.ceilingHeight)
            measure = [SIMD3<Float>(Float(floor.x), 0, Float(floor.y)), SIMD3<Float>(Float(floor.x), ceiling, Float(floor.y))]
            measureText = String(format: "Потолок %@".tr, StudioNumber.length(Double(ceiling)))
        case .area:
            guard let floor = floorPoint(point), let r = room(at: floor) else { return }
            areaRoom = r
            focus = r
            measure = []
            measureText = String(format: "%@ · %@ м²".tr, rooms[r].plan.name.tr, Self.metres(rooms[r].plan.netFloorArea, digits: 1))
        }
        Haptics.tap()
        refreshMarkers()
    }

    /// Самый крупный предмет квартиры — выбран (демо и снимки экрана).
    func selectLargest() {
        guard let r = rooms.indices.first(where: { !rooms[$0].furniture.isEmpty }) else { return }
        let items = rooms[r].furniture
        let i = items.indices.max { items[$0].width * items[$0].depth < items[$1].width * items[$1].depth } ?? 0
        focus = r
        tool = .select
        selection = Selection(room: r, item: i)
    }

    /// Линейка по самой длинной стене комнаты в фокусе.
    func measureLongestWall() {
        guard rooms.indices.contains(focus), let wall = rooms[focus].plan.walls.max(by: { $0.length < $1.length }) else { return }
        let room = rooms[focus]
        let a = room.toApartment(wall.start), b = room.toApartment(wall.end)
        tool = .measure
        measureKind = .length
        measure = [SIMD3<Float>(Float(a.x), 0.06, Float(a.y)), SIMD3<Float>(Float(b.x), 0.06, Float(b.y))]
        measureText = StudioNumber.length(wall.length)
        refreshMarkers()
    }

    // MARK: Метки в 3D: рамка выбранного, линейка, площадь

    func refreshMarkers() {
        marker.childNodes.forEach { $0.removeFromParentNode() }
        selectionBars = []
        screenSized = []
        selectionHandles = []
        guideDashes = []
        let accent = UIColor(Theme.Day.orange)
        // «Сюда встанет»: пунктир и заливка места на полу, подпись над ним (плитку ведут над 3D — место под пальцем).
        if mode != .outside, let landing = dropHovering ? dropGhost : landing, rooms.indices.contains(landing.room) {
            let corners = landing.apartmentCorners(in: rooms)
            let tint = UIColor(Theme.Day.accent)
            marker.addChildNode(fill(corners, color: tint.withAlphaComponent(0.16)))
            marker.addChildNode(dashed(corners + [corners[0]], color: tint, y: 0.045))
            let centre = rooms[landing.room].toApartment(landing.center)
            let tag = sprite(Self.landingLabel(landing.title), points: 28, at: SIMD3<Float>(Float(centre.x), Self.landingLift(landing), Float(centre.y)))
            // Низ подписи — над местом, а не поверх него.
            tag.pivot = SCNMatrix4MakeTranslation(0, -0.62, 0)
            marker.addChildNode(tag)
        }
        // Выбранный предмет — как на плане: синяя рамка по низу и белые ручки по углам (за угол тянут размер).
        if mode != .outside, let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) {
            let room = rooms[s.room], item = room.furniture[s.item]
            let corners = item.footprint.corners.map(room.toApartment)
            let y = Float(item.elevation ?? 0) + 0.02
            marker.addChildNode(selectionFrame(corners, y: y, handles: furnitureShown && tool == .select))
            showHandles()
            // Пока предмет ведут: край или середина встали в линию с соседом — зелёный пунктир, как на плане.
            if dragging {
                for guide in itemDragGuides { marker.addChildNode(guideLine(guide.0, guide.1, y: y)) }
            }
        }
        // Внутри комнаты её контур не нужен: видно и так, где стоишь.
        if mode != .outside, !eyeLevelInside, tool == .select || tool == .library, rooms.indices.contains(focus), selection == nil, rooms.count > 1 {
            let room = rooms[focus]
            let points = room.plan.outline.map(room.toApartment)
            if !points.isEmpty { marker.addChildNode(outline(points + [points[0]], color: UIColor(Lux.goldMid).withAlphaComponent(0.9), y: 0.03)) }
        }
        // Пол, стена или потолок, для которых сейчас выбирают материал.
        if mode == .inside, let pick = surfacePick, rooms.indices.contains(pick.room) {
            let room = rooms[pick.room], points = room.plan.outline.map(room.toApartment)
            let y = pick.surface == .ceiling ? Float(room.plan.ceilingHeight) - 0.04 : 0.035
            if points.count >= 3 { marker.addChildNode(dashed(points + [points[0]], color: accent, y: y)) }
        }
        if let r = areaRoom, rooms.indices.contains(r) {
            let room = rooms[r]
            let points = room.plan.outline.map(room.toApartment)
            if points.count >= 3 { marker.addChildNode(fill(points, color: accent.withAlphaComponent(0.28))) }
        }
        if !measure.isEmpty {
            let paint = Self.flat(accent)
            for p in measure {
                let dot = SCNNode(geometry: SCNSphere(radius: 0.05))
                dot.geometry?.materials = [paint]
                dot.simdPosition = p
                dot.renderingOrder = 20
                dot.name = "studio-mark"
                marker.addChildNode(dot)
            }
            if measure.count == 2, simd_distance(measure[0], measure[1]) > 0.001 {
                let a = measure[0], b = measure[1]
                let line = SCNNode(geometry: SCNCylinder(radius: 0.014, height: CGFloat(simd_distance(a, b))))
                line.geometry?.materials = [paint]
                line.simdPosition = (a + b) / 2
                line.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(b - a))
                line.renderingOrder = 20
                line.name = "studio-mark"
                marker.addChildNode(line)
            }
        }
        updateLabels()
    }

    /// Узел — наша метка (рамка, линейка): линейка ставит точки только на стены, пол и мебель.
    static func isMark(_ node: SCNNode) -> Bool {
        var current: SCNNode? = node
        while let n = current {
            if n.name == "studio-mark" { return true }
            current = n.parent
        }
        return false
    }

    private static func flat(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = .constant
        m.readsFromDepthBuffer = false
        m.isDoubleSided = true
        return m
    }

    private func outline(_ points: [PlanPoint], color: UIColor, y: Float) -> SCNNode {
        let group = SCNNode()
        group.name = "studio-mark"
        let paint = Self.flat(color)
        for i in 0..<(points.count - 1) {
            let a = SIMD3<Float>(Float(points[i].x), y, Float(points[i].y)), b = SIMD3<Float>(Float(points[i + 1].x), y, Float(points[i + 1].y))
            let length = simd_distance(a, b)
            guard length > 0.001 else { continue }
            let bar = SCNNode(geometry: SCNBox(width: CGFloat(length), height: 0.012, length: 0.045, chamferRadius: 0))
            bar.geometry?.materials = [paint]
            bar.simdPosition = (a + b) / 2
            bar.simdOrientation = simd_quatf(angle: -atan2(b.z - a.z, b.x - a.x), axis: SIMD3<Float>(0, 1, 0))
            bar.renderingOrder = 15
            group.addChildNode(bar)
        }
        return group
    }

    /// Рамка выбранного: стороны — цилиндры (толщина в точках экрана задаётся каждый кадр), ручки — белые кружки.
    private func selectionFrame(_ corners: [PlanPoint], y: Float, handles: Bool) -> SCNNode {
        let group = SCNNode()
        group.name = "studio-mark"
        // Синий выбора — тот же, что у рамки на плане.
        let paint = Self.flat(UIColor(Theme.Day.sky))
        for i in corners.indices {
            let a = SIMD3<Float>(Float(corners[i].x), y, Float(corners[i].y))
            let b = SIMD3<Float>(Float(corners[(i + 1) % corners.count].x), y, Float(corners[(i + 1) % corners.count].y))
            let length = simd_distance(a, b)
            guard length > 0.001 else { continue }
            let bar = SCNNode(geometry: SCNCylinder(radius: 0.5, height: CGFloat(length)))
            bar.geometry?.materials = [paint]
            bar.simdPosition = (a + b) / 2
            bar.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(b - a))
            bar.scale = SCNVector3(0.03, 1, 0.03)
            bar.renderingOrder = 25
            group.addChildNode(bar)
            selectionBars.append(bar)
        }
        guard handles else { return group }
        for c in corners {
            let handle = sprite(Self.handleImage, points: 18, at: SIMD3<Float>(Float(c.x), y, Float(c.y)))
            selectionHandles.append(handle)
            group.addChildNode(handle)
        }
        return group
    }

    /// Ручки по углам — только когда угол можно взять пальцем (`cornerGrips`): мелкий на экране предмет палец двигает,
    /// и ручек на нём нет, как на плане.
    private func showHandles() {
        guard !selectionHandles.isEmpty else { return }
        let hidden = cornerGrips() == nil
        for handle in selectionHandles where handle.isHidden != hidden { handle.isHidden = hidden }
    }

    /// Картинка, всегда повёрнутая к камере, поверх всего; размер в точках экрана держит `updateLabels`.
    private func sprite(_ image: UIImage, points: CGFloat, at position: SIMD3<Float>) -> SCNNode {
        let aspect = image.size.height > 0 ? image.size.width / image.size.height : 1
        let plane = SCNPlane(width: aspect, height: 1)
        let m = SCNMaterial()
        m.diffuse.contents = image
        m.lightingModel = .constant
        m.readsFromDepthBuffer = false
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        plane.materials = [m]
        let node = SCNNode(geometry: plane)
        node.name = "studio-mark"
        node.simdPosition = position
        node.constraints = [SCNBillboardConstraint()]
        node.renderingOrder = 30
        node.scale = SCNVector3(0.2, 0.2, 0.2)
        screenSized.append((node, points))
        return node
    }

    /// Пунктир по полу (место «Сюда встанет»): штрих 14 см, пробел 9 см.
    private func dashed(_ points: [PlanPoint], color: UIColor, y: Float) -> SCNNode {
        let group = SCNNode()
        group.name = "studio-mark"
        let paint = Self.flat(color)
        for i in 0..<(points.count - 1) {
            let a = SIMD3<Float>(Float(points[i].x), y, Float(points[i].y)), b = SIMD3<Float>(Float(points[i + 1].x), y, Float(points[i + 1].y))
            let length = simd_distance(a, b)
            guard length > 0.001 else { continue }
            let along = (b - a) / length
            let turn = simd_quatf(angle: -atan2(b.z - a.z, b.x - a.x), axis: SIMD3<Float>(0, 1, 0))
            let count = max(1, Int((length + 0.09) / 0.23))
            let step = length / Float(count)
            for k in 0..<count {
                let dash = SCNNode(geometry: SCNBox(width: CGFloat(step * 0.6), height: 0.008, length: 0.035, chamferRadius: 0))
                dash.geometry?.materials = [paint]
                dash.simdPosition = a + along * (step * (Float(k) + 0.5))
                dash.simdOrientation = turn
                dash.renderingOrder = 16
                group.addChildNode(dash)
            }
        }
        return group
    }

    /// Линия выравнивания, пока предмет ведут: зелёный пунктир (штрих 10 см, пробел 6 см) поверх всего, толщиной
    /// 1,5 точки экрана при любом приближении (её держит `scaleScreenMarks`).
    private func guideLine(_ from: PlanPoint, _ to: PlanPoint, y: Float) -> SCNNode {
        let group = SCNNode()
        group.name = "studio-mark"
        let a = SIMD3<Float>(Float(from.x), y, Float(from.y)), b = SIMD3<Float>(Float(to.x), y, Float(to.y))
        let length = simd_distance(a, b)
        guard length > 0.001 else { return group }
        let paint = Self.flat(UIColor(Theme.Day.accent))
        let along = (b - a) / length
        let turn = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: along)
        let count = max(1, Int((length + 0.06) / 0.16))
        let step = length / Float(count)
        for k in 0..<count {
            let dash = SCNNode(geometry: SCNCylinder(radius: 0.5, height: CGFloat(step * 0.62)))
            dash.geometry?.materials = [paint]
            dash.simdPosition = a + along * (step * (Float(k) + 0.5))
            dash.simdOrientation = turn
            dash.scale = SCNVector3(0.015, 1, 0.015)
            dash.renderingOrder = 24
            group.addChildNode(dash)
            guideDashes.append(dash)
        }
        return group
    }

    /// Ручка угла рамки: белый кружок с синим ободком и мягкой тенью (как на плане).
    private static let handleImage: UIImage = {
        let size = CGSize(width: 72, height: 72)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let disc = CGRect(x: 10, y: 8, width: 52, height: 52)
            UIColor(Theme.Day.ink).withAlphaComponent(0.22).setFill()
            UIBezierPath(ovalIn: disc.offsetBy(dx: 0, dy: 3)).fill()
            UIColor(Theme.Day.panel).setFill()
            UIBezierPath(ovalIn: disc).fill()
            let ring = UIBezierPath(ovalIn: disc.insetBy(dx: 4, dy: 4))
            ring.lineWidth = 8
            UIColor(Theme.Day.sky).setStroke()
            ring.stroke()
        }
    }()

    private func fill(_ points: [PlanPoint], color: UIColor) -> SCNNode {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: points[0].x, y: points[0].y))
        for p in points.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
        path.close()
        let shape = SCNShape(path: path, extrusionDepth: 0.001)
        shape.materials = [Self.flat(color)]
        let node = SCNNode(geometry: shape)
        node.eulerAngles.x = .pi / 2
        node.position.y = 0.035
        node.renderingOrder = 14
        node.name = "studio-mark"
        return node
    }

    /// Подписи «220 × 95 см» и «6,50 м» — под выбранным предметом (над ним — тёмное меню) и над серединой линейки,
    /// в точках экрана. Заодно — рамка предмета для меню (`StudioAnchor`).
    func updateLabels() {
        guard let view, view.bounds.width > 0 else { labels.selection = nil; labels.measure = nil; publishAnchor(nil); return }
        scaleScreenMarks(in: view)
        showHandles()
        followEye()
        // Разрез дома: дерево между камерой и домом тает.
        if dollhouse { houseStage.clearTrees(in: view) }
        var box: CGRect?
        if mode != .outside, let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) {
            let room = rooms[s.room], item = room.furniture[s.item]
            box = screenBox(s, in: view)
            let hint = dragging ? dragHint : nil
            let text = hint.map(Self.words) ?? dragText ?? StudioSizeText.pair(item.width, item.depth)
            let point: CGPoint
            if let box {
                point = CGPoint(x: box.midX, y: min(box.maxY + 18, view.bounds.height - 24))
            } else {
                let c = room.toApartment(PlanPoint(x: item.x, y: item.y))
                let top = view.projectPoint(SCNVector3(Float(c.x), Float(item.estimatedHeight + 0.35), Float(c.y)))
                point = CGPoint(x: CGFloat(top.x), y: CGFloat(top.y))
            }
            let label = ScreenLabel(text: text, point: point, good: hint?.good)
            if labels.selection != label { labels.selection = label }
        } else if labels.selection != nil {
            labels.selection = nil
        }
        // Пока предмет ведут пальцем, крутят или тянут за угол — меню над ним прячется.
        publishAnchor(dragging || rotationBase != nil || resizing != nil ? nil : box.map { view.convert($0, to: nil) })
        var anchor: SIMD3<Float>?
        if measure.count == 2 { anchor = (measure[0] + measure[1]) / 2 + SIMD3<Float>(0, 0.3, 0) }
        if let r = areaRoom, rooms.indices.contains(r) {
            let b = rooms[r].plan.bounds
            let c = rooms[r].toApartment(PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2))
            anchor = SIMD3<Float>(Float(c.x), 0.3, Float(c.y))
        }
        if let anchor, let text = measureText {
            let p = view.projectPoint(SCNVector3(anchor.x, anchor.y, anchor.z))
            let label = ScreenLabel(text: text, point: CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)))
            if labels.measure != label { labels.measure = label }
        } else if labels.measure != nil {
            labels.measure = nil
        }
    }

    /// Стороны рамки и ручки — одной толщины и размера на экране при любом приближении (по позе камеры в кадре).
    private func scaleScreenMarks(in view: SCNView) {
        guard !selectionBars.isEmpty || !screenSized.isEmpty || !guideDashes.isEmpty, view.bounds.height > 10 else { return }
        let pov = camera.presentation
        let eye = pov.simdWorldPosition, front = pov.simdWorldFront
        let perPoint = 2 * Float(tangents(aspect: Double(view.bounds.width / view.bounds.height)).v) / Float(view.bounds.height)
        for bar in selectionBars {
            let depth = max(0.05, simd_dot(front, bar.simdWorldPosition - eye))
            let t = 2.5 * depth * perPoint
            if abs(bar.scale.x - t) > t * 0.02 { bar.scale = SCNVector3(t, 1, t) }
        }
        for dash in guideDashes {
            let depth = max(0.05, simd_dot(front, dash.simdWorldPosition - eye))
            let t = 1.5 * depth * perPoint
            if abs(dash.scale.x - t) > t * 0.02 { dash.scale = SCNVector3(t, 1, t) }
        }
        for entry in screenSized {
            let depth = max(0.05, simd_dot(front, entry.node.simdWorldPosition - eye))
            let k = Float(entry.points) * depth * perPoint
            if abs(entry.node.scale.x - k) > k * 0.02 { entry.node.scale = SCNVector3(k, k, k) }
        }
    }

    /// Рамка выбранного предмета на экране (точки SCNView): по его размерам (меню встаёт прямо над ним), иначе по
    /// модели; nil — предмета не видно.
    private func screenBox(_ s: Selection, in view: SCNView) -> CGRect? {
        guard !roomsNode.isHidden,
              let node = roomsNode.childNode(withName: "room-\(s.room)", recursively: false)?.childNode(withName: "furniture-\(s.item)", recursively: false),
              !node.isHidden else { return nil }
        let (lo, hi) = node.boundingBox
        guard lo.x <= hi.x, lo.y <= hi.y, lo.z <= hi.z else { return nil }
        let m = node.simdWorldTransform
        var corners: [SIMD3<Float>] = (0..<8).map { i in
            let w = m * SIMD4<Float>(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z, 1)
            return SIMD3<Float>(w.x, w.y, w.z)
        }
        // Пока предмет ведут, крутят или тянут за угол — его данные уже новые, а узел тот же: рамка по данным.
        if let own = itemCorners(s) { corners = own }
        var minX = CGFloat.greatestFiniteMagnitude, minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for w in corners {
            let p = view.projectPoint(SCNVector3(w.x, w.y, w.z))
            // Угол за камерой не годится: рамка — по видимым углам.
            guard p.z > 0, p.z < 1, p.x.isFinite, p.y.isFinite else { continue }
            minX = min(minX, CGFloat(p.x)); maxX = max(maxX, CGFloat(p.x))
            minY = min(minY, CGFloat(p.y)); maxY = max(maxY, CGFloat(p.y))
        }
        guard minX <= maxX, minY <= maxY else { return nil }
        let visible = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(view.bounds)
        guard !visible.isNull, visible.width > 1, visible.height > 1 else { return nil }
        return CGRect(x: visible.minX.rounded(), y: visible.minY.rounded(), width: visible.width.rounded(), height: visible.height.rounded())
    }

    /// Рамка для меню над предметом — в глобальных координатах; в 2D её пишет холст плана, здесь не трогаем.
    private func publishAnchor(_ rect: CGRect?) {
        guard mode != .plan else { return }
        let anchor = StudioAnchor.shared
        guard let rect else {
            if anchorOwned, anchor.rect != nil { anchor.rect = nil }
            anchorOwned = false
            return
        }
        anchorOwned = true
        if let old = anchor.rect, abs(old.minX - rect.minX) < 0.5, abs(old.minY - rect.minY) < 0.5,
           abs(old.width - rect.width) < 0.5, abs(old.height - rect.height) < 0.5 { return }
        anchor.rect = rect
    }

    // MARK: Числа

    nonisolated static func metres(_ value: Double, digits: Int = 2) -> String {
        // Десятичный знак — как у чисел приложения: «4,08» по‑русски, «4.08» по‑английски.
        StudioNumber.decimal(value, digits: digits)
    }

    /// От предмета до ближайшей стены, м.
    static func wallGap(_ item: DesignFurniture, plan: FloorPlan) -> Double {
        let corners = item.footprint.corners
        var best = Double.greatestFiniteMagnitude
        for wall in plan.walls {
            for corner in corners { best = min(best, PlanMath.distance(corner, toSegment: wall.start, wall.end)) }
        }
        return best == .greatestFiniteMagnitude ? 0 : best
    }

    /// SceneKit нарисовал первый кадр 3D с комнатой (`ProStudioSceneView`): заставка «Строим 3D…» уходит.
    func noteSceneDrawn() {
        guard !sceneDrawn else { return }
        sceneDrawn = true
        if mode == .inside { riseWallsIfNeeded() }
    }

    /// Кадр текущего вида без меток — основа для фотореализма.
    func snapshot() -> UIImage? {
        guard let view else { return nil }
        // «Весь дом» снаружи метки спрятаны и после снимка.
        let hidden = marker.isHidden
        marker.isHidden = true
        defer { marker.isHidden = hidden }
        return view.snapshot()
    }
}

/// Лист или боковая панель студии.
enum StudioPanel: String, Identifiable {
    case catalog, finish, estimate, info
    var id: String { rawValue }
}

extension ProStudioController {
    enum CameraPreset: String, CaseIterable, Identifiable {
        case top, corner, door
        var id: String { rawValue }
        var title: String { switch self { case .top: return "Сверху"; case .corner: return "Угол"; case .door: return "От двери" } }
        var icon: String { switch self { case .top: return "square.dashed"; case .corner: return "cube"; case .door: return "door.left.hand.open" } }
        init(_ camera: AssistantCamera) { switch camera { case .top: self = .top; case .corner: self = .corner; case .door: self = .door } }
    }
}

extension ProStudioController.Mode {
    init(_ mode: AssistantStudioMode) { switch mode { case .plan: self = .plan; case .inside: self = .inside; case .outside: self = .outside } }
    var assistant: AssistantStudioMode { switch self { case .plan: return .plan; case .inside: return .inside; case .outside: return .outside } }
}

// MARK: - SceneKit на экране: касание — выбрать или замерить, палец на выбранном — двигать, два пальца — повернуть

struct ProStudioSceneView: UIViewRepresentable {
    @ObservedObject var studio: ProStudioController

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
        let studio: ProStudioController
        let quality: SceneQualityWatch
        var lastUpdate: TimeInterval = 0
        @MainActor init(_ studio: ProStudioController) { self.studio = studio; quality = studio.quality }

        @MainActor @objc func tap(_ g: UITapGestureRecognizer) { studio.tap(g.location(in: g.view)) }

        @MainActor @objc func pan(_ g: UIPanGestureRecognizer) {
            let ended = g.state == .ended || g.state == .cancelled || g.state == .failed
            studio.drag(g.location(in: g.view), ended: ended)
        }

        /// Удержание 0,35 с на любом предмете — выбрать и сразу вести по полу.
        @MainActor @objc func hold(_ g: UILongPressGestureRecognizer) {
            let point = g.location(in: g.view)
            switch g.state {
            case .began:
                guard studio.tool == .select, let hit = studio.furniture(at: point) else { return }
                studio.focus = hit.room
                studio.selection = hit
                Haptics.tap()
                studio.drag(point, ended: false)
            case .changed: studio.drag(point, ended: false)
            case .ended, .cancelled, .failed: studio.drag(point, ended: true)
            default: break
            }
        }

        @MainActor @objc func rotate(_ g: UIRotationGestureRecognizer) {
            let ended = g.state == .ended || g.state == .cancelled || g.state == .failed
            studio.rotate(by: Double(g.rotation) * 180 / .pi, ended: ended)
        }

        /// Палец на выбранном предмете — двигаем, на угле его рамки — тянем размер; иначе крутим камеру. Два пальца
        /// поворачивают выбранный.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            MainActor.assumeIsolated { () -> Bool in
                if g is UIRotationGestureRecognizer { return studio.selection != nil && studio.tool == .select }
                if g is UILongPressGestureRecognizer { return studio.tool == .select && !studio.brush && studio.furniture(at: g.location(in: g.view)) != nil }
                guard let pan = g as? UIPanGestureRecognizer, studio.tool == .select, studio.selection != nil else { return false }
                // Где палец лёг, а не куда успел сдвинуться: угол рамки ловится точно.
                let at = pan.location(in: pan.view), moved = pan.translation(in: pan.view)
                return studio.grabSelection(at: CGPoint(x: at.x - moved.x, y: at.y - moved.y))
            }
        }

        /// Поворот выбранного двумя пальцами идёт вместе со щипком и сдвигом камеры двумя пальцами: щипок приближает,
        /// а предмет поворачивается, только когда пальцы повернулись на 12° (`rotationDeadZone`), — как в «Дуэте».
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            MainActor.assumeIsolated { () -> Bool in
                guard g is UIRotationGestureRecognizer else { return false }
                if other is UIPinchGestureRecognizer { return true }
                if let pan = other as? UIPanGestureRecognizer, pan.minimumNumberOfTouches >= 2 { return true }
                return false
            }
        }

        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            guard time - lastUpdate > 1.0 / 30 else { return }
            lastUpdate = time
            guard !StudioReel.labelling else { return }
            StudioReel.labelling = true
            Task { @MainActor [studio] in studio.updateLabels(); StudioReel.labelling = false }
        }

        /// Нарисован кадр с первой комнатой (поток рендера, один раз) — студия убирает заставку «Строим 3D…». Считается
        /// второй: первый мог начаться до того, как комната встала в сцену.
        private var framesSeen = 0
        func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
            quality.frame(at: time)
            StudioReel.drawn += 1
            guard framesSeen < 2, studio.hasRoomNode else { return }
            framesSeen += 1
            if framesSeen == 2 { Task { @MainActor [studio] in studio.noteSceneDrawn() } }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(studio) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        view.allowsCameraControl = false   // камерой управляет studio.cameraRig (ставится в конце makeUIView)
        view.delegate = context.coordinator
        view.rendersContinuously = true
        studio.attach(view)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        view.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        let rotation = UIRotationGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.rotate(_:)))
        rotation.delegate = context.coordinator
        view.addGestureRecognizer(rotation)
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.35
        hold.delegate = context.coordinator
        view.addGestureRecognizer(hold)
        // Камера — свой риг: палец на выбранном предмете и удержание на предмете остаются предмету,
        // остальное — вращение, сдвиг, щипок к точке, двойной тап, инерция.
        let controller = studio
        let rig = controller.cameraRig
        rig.pitchRange = 8...89
        rig.pivotHint = { [weak controller] in controller?.pivot }
        rig.onPivotChange = { [weak controller] pivot in
            controller?.pivot = pivot
            // Камера встала: «сюда встанет» — в комнате, которая теперь в кадре.
            controller?.cameraSettled()
        }
        rig.modelBox = { [weak controller] in controller?.cameraBox() }
        rig.topAction = { [weak controller] in controller?.applyCamera(.top) }
        rig.canTwist = { [weak controller] in controller.map { $0.selection == nil || $0.tool != .select } ?? true }
        rig.canDoubleTap = { [weak controller] in controller.map { $0.tool != .measure && !$0.brush } ?? false }
        // «Весь дом» снаружи — облёт: щипок к глазам не опускает камеру.
        rig.canEyeLevel = { [weak controller] in controller.map { !($0.wholeHouse && $0.housePreset == .outside) } ?? true }
        rig.onInteract = { [weak controller] in controller?.cancelRoomMenu() }
        rig.install(on: view, camera: controller.camera, yieldTo: [pan, hold])
        // Плитку каталога тянут над 3D: пунктир под пальцем, отпустили — предмет там (ProStudioSceneCatalog.swift).
        view.addInteraction(UIDropInteraction(delegate: context.coordinator))
        return view
    }

    /// В 2D сцена не рисуется (план рисует свой холст) — батарея и кадры не тратятся.
    func updateUIView(_ view: SCNView, context: Context) {
        // Снаружи — сцена дома, в 2D — холст плана: 3D комнат прячется и не рисует кадры.
        let hidden = studio.mode != .inside && !studio.morphHold
        if view.isHidden != hidden { view.isHidden = hidden }
        if view.rendersContinuously == hidden { view.rendersContinuously = !hidden }
    }
}

/// «Строим 3D…» над 3D студии, пока SceneKit не нарисовал первый кадр (`sceneDrawn`): на первом открытии после установки
/// шейдеры собираются несколько секунд — вместо пустого экрана заставка, как у 3D в «Дуэте». Только в 3D комнат (снаружи —
/// свой вид дома, в 2D — план); касания проходят к 3D. Ставится `.overlay` на `ProStudioSceneView`.
struct StudioSceneLoadingCover: View {
    @ObservedObject var studio: ProStudioController

    var body: some View {
        ZStack {
            if !studio.sceneDrawn && studio.mode == .inside {
                StudioBuildingCard().transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.25), value: studio.sceneDrawn)
    }
}

/// Карточка «Строим 3D: стены, свет, мебель…» на весь вид (как `SceneFirstFrameGate` в «Дуэте»).
struct StudioBuildingCard: View {
    var body: some View {
        ZStack {
            Theme.background
            VStack(spacing: 10) {
                ProgressView().tint(Theme.accent)
                Text("Строим 3D: стены, свет, мебель…")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
        }
        .accessibilityElement(children: .combine)
    }
}

/// «Дом снаружи» в студии: его вид SceneKit создаётся заново при каждом переходе. Пока он не нарисовал первый кадр
/// (первый раз — сборка дома и шейдеров), над ним «Строим 3D…»; кадр быстрее 0,2 с — заставки нет совсем (не мигает).
struct StudioTwinStage: View {
    let twin: TwinSceneController
    /// Коснулись предмета, который человек сам поставил на участок (его номер).
    var onObject: (Int) -> Void = { _ in }
    @State private var drawn = false
    @State private var slow = false

    var body: some View {
        TwinSceneView(controller: twin, onFirstFrame: { if !drawn { drawn = true } })
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in if let id = object(at: tap.location) { onObject(id) } })
            .overlay {
                ZStack {
                    if slow && !drawn { StudioBuildingCard().transition(.opacity) }
                }
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.25), value: drawn)
            }
            .task {
                try? await Task.sleep(nanoseconds: StudioReel.nap(200_000_000))
                if !drawn { slow = true }
            }
    }

    private func object(at point: CGPoint) -> Int? {
        guard let view = twin.cameraRig.view else { return nil }
        var node = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: true, .categoryBitMask: ~TwinYard.bit]).first?.node
        while let current = node {
            if let name = current.name, name.hasPrefix("obj-"), let id = Int(name.dropFirst(4)) {
                return twin.userObjects.contains { $0.id == id } ? id : nil
            }
            node = current.parent
        }
        return nil
    }
}

// MARK: - Голос: предметы по названию, стены и проёмы. Одна команда — одна правка — один шаг «Отменить»

extension ProStudioController {
    /// Предметы комнаты для голоса: мебель дизайна, а у комнаты без дизайна — предметы скана (как их получит свой дизайн).
    func voiceFurniture(_ room: Int) -> [DesignFurniture] {
        guard rooms.indices.contains(room) else { return [] }
        return rooms[room].proposalIndex != nil ? rooms[room].furniture : Self.scannedFurniture(rooms[room].plan)
    }

    /// «Этот», «его», «it» — о выбранном предмете.
    private static let pronouns: Set<String> = ["этот", "эту", "это", "эта", "его", "ее", "её", "него", "нее", "неё", "выбранный", "выбранное",
                                                "выбранную", "it", "this", "that", "selected"]

    /// Предмет по названию: в названной комнате, иначе сначала в текущей, потом в остальных; без названия — выбранный.
    func voiceFind(_ name: String?, room: Int?) -> Selection? {
        let query = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var current: Selection?
        if let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item), room == nil || room == s.room { current = s }
        if query.isEmpty || Self.pronouns.contains(query.lowercased()) { return current }
        // Выбранный подходит под название — он (два стула: «поверни стул» — выбранный).
        if let s = current, FurnitureEditor.match(query, in: [rooms[s.room].furniture[s.item]]) != nil { return s }
        let order: [Int] = room.map { [$0] } ?? ([focus] + rooms.indices.filter { $0 != focus })
        for index in order where rooms.indices.contains(index) {
            if let item = FurnitureEditor.match(query, in: voiceFurniture(index)) { return Selection(room: index, item: item) }
        }
        return nil
    }

    /// Выбрать предмет голосом и навести на него камеру (у комнаты без дизайна сначала появляется свой из предметов скана).
    @discardableResult func voiceSelect(_ s: Selection) -> DesignFurniture? {
        guard voiceFurniture(s.room).indices.contains(s.item) else { return nil }
        revealFurniture()
        if rooms[s.room].proposalIndex == nil {
            pushHistory()
            ensureProposal(s.room)
            commit(s.room)
        }
        focus = s.room
        tool = .select
        selection = s
        lookAtSelection()
        return rooms[s.room].furniture.indices.contains(s.item) ? rooms[s.room].furniture[s.item] : nil
    }

    /// Убрать предмет: один шаг «Отменить».
    @discardableResult func voiceRemove(_ s: Selection) -> DesignFurniture? {
        guard voiceFurniture(s.room).indices.contains(s.item) else { return nil }
        pushHistory()
        let index = ensureProposal(s.room)
        guard rooms[s.room].plan.proposals.indices.contains(index), rooms[s.room].plan.proposals[index].furniture.indices.contains(s.item) else { return nil }
        let removed = rooms[s.room].plan.proposals[index].furniture.remove(at: s.item)
        selection = nil
        focus = s.room
        commit(s.room)
        return removed
    }

    /// Правка предмета голосом (сдвиг, поворот, размер, цвет, замена): один шаг «Отменить», предмет остаётся выбранным.
    @discardableResult func voiceEdit(_ s: Selection, _ body: (inout DesignFurniture, StudioRoom) -> Void) -> DesignFurniture? {
        guard voiceFurniture(s.room).indices.contains(s.item) else { return nil }
        revealFurniture()
        pushGestureStep()
        let index = ensureProposal(s.room)
        guard rooms[s.room].plan.proposals.indices.contains(index), rooms[s.room].plan.proposals[index].furniture.indices.contains(s.item) else { return nil }
        var item = rooms[s.room].plan.proposals[index].furniture[s.item]
        body(&item, rooms[s.room])
        rooms[s.room].plan.proposals[index].furniture[s.item] = item
        focus = s.room
        // Уже так и было («сделай белым» белый) — пустого шага «Отменить» нет (`editCount` не растёт).
        if !commit(s.room) { dropGestureStep() }
        selection = s
        // Предмет ушёл из кадра («подвинь в центр», «сделай шире») — камера наводится на него: результат правки виден.
        if mode == .inside, !onScreen(s) { lookAtSelection() }
        return item
    }

    /// Середина предмета в 3D видна в свободной от панелей части кадра (и перед камерой).
    private func onScreen(_ s: Selection) -> Bool {
        guard let view, let rect = freeRect(), rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) else { return true }
        let item = rooms[s.room].furniture[s.item]
        let c = rooms[s.room].toApartment(PlanPoint(x: item.x, y: item.y))
        let p = view.projectPoint(SCNVector3(Float(c.x), Float(item.bottom + item.estimatedHeight / 2), Float(c.y)))
        return p.z > 0 && p.z < 1 && rect.insetBy(dx: 24, dy: 24).contains(CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)))
    }

    // MARK: Куда сдвинуть

    /// Новое место предмета (координаты комнаты) по направлению или ориентиру; nil — не понятно куда.
    /// direction: left/right/forward/back/center/wall (и по‑русски) — в 2D как на экране, в 3D как смотрит камера;
    /// toward: окно, дверь, стена, угол, центр или название предмета; meters — на сколько.
    func voiceMoveTarget(_ s: Selection, direction: String?, meters: Double?, toward: String?) -> PlanPoint? {
        guard rooms.indices.contains(s.room) else { return nil }
        return AssistantPlanVoice.target(s.item, items: voiceFurniture(s.room), plan: rooms[s.room].plan, direction: direction,
                                         meters: meters, toward: toward) { word in voiceDirection(word, room: s.room) }
    }

    /// Единичный вектор направления в координатах комнаты: в 2D — как на экране, в 3D — как смотрит камера.
    private func voiceDirection(_ word: String, room: Int) -> PlanPoint? {
        // «Вперёд» на полу квартиры.
        var forward = PlanPoint(x: 0, y: -1)
        if mode != .plan {
            let front = camera.simdWorldFront
            var f = PlanPoint(x: Double(front.x), y: Double(front.z))
            if f.length < 0.15 {
                // Камера смотрит сверху: «вперёд» — куда смотрит верх кадра.
                let up = camera.simdWorldUp
                f = PlanPoint(x: Double(up.x), y: Double(up.z))
            }
            if f.length > 0.01 { forward = f * (1 / f.length) }
        }
        guard let apartment = AssistantPlanVoice.direction(word, forward: forward) else { return nil }
        guard rooms.indices.contains(room) else { return apartment }
        let turn = rooms[room].turn, c = cos(turn), s = sin(turn)
        return PlanPoint(x: apartment.x * c + apartment.y * s, y: -apartment.x * s + apartment.y * c)
    }

    /// Предмет на новом месте: прилипает к стене, если рядом (как пальцем); за стену не уходит — шаг укорачивается.
    func voiceMoved(_ s: Selection, to target: PlanPoint) -> DesignFurniture? {
        let items = voiceFurniture(s.room)
        guard items.indices.contains(s.item), rooms.indices.contains(s.room) else { return nil }
        return AssistantPlanVoice.moved(items[s.item], to: target, plan: rooms[s.room].plan, snap: snapsToWalls)
    }

    /// Текст «Что сейчас в студии» для голосового помощника: режим, этаж, комнаты, выбранное, предметы, стены, проёмы,
    /// колонны и детали скана текущей комнаты, отделка, свет и смета. Не длиннее 3500 знаков.
    func voiceDetails() -> String {
        func m(_ value: Double) -> String { PlanEditor.meters(value) }
        func size(_ item: DesignFurniture) -> String { "\(m(item.width))×\(m(item.depth))" + (item.height.map { "×\(m($0))" } ?? "") + " м" }
        var lines: [String] = []
        let modeName: String = mode == .plan ? "2D‑план" : (mode == .inside ? "3D" : "дом снаружи")
        var head = "Студия «\(title)», режим: \(modeName)"
        if levels.count > 1, let number = levels.firstIndex(of: level) { head += ", этаж \(number + 1) из \(levels.count)" }
        lines.append(head + ".")
        guard !rooms.isEmpty else {
            lines.append("Комнат нет, только дом снаружи.")
            return AssistantScreenText.clip(lines.joined(separator: "\n"))
        }
        let current = rooms.indices.contains(focus) ? focus : 0
        lines.append("Комнаты: " + rooms.indices.map { index in
            let plan = rooms[index].plan
            return plan.name.tr + " \(m(plan.netFloorArea)) м²" + (index == current ? " (текущая)" : "")
        }.joined(separator: "; ") + ".")
        if let s = selection, let item = selectedItem, rooms.indices.contains(s.room) {
            lines.append("Выбран предмет: \(item.name.tr) \(size(item)) — \(rooms[s.room].plan.name.tr).")
        }
        let room = rooms[current], plan = room.plan
        let furniture = voiceFurniture(current)
        if furniture.isEmpty {
            lines.append("В комнате «\(plan.name.tr)» нет предметов.")
        } else {
            let list = furniture.enumerated().map { index, item in
                "\(index + 1)) \(item.name.tr) \(size(item))" + (item.wall.map { " у стены \($0)" } ?? "") + (item.color.map { " цвет \($0)" } ?? "")
            }
            lines.append("Предметы в «\(plan.name.tr)»: " + list.joined(separator: "; ") + ".")
        }
        lines.append("Стены «\(plan.name.tr)» по часовой от входа: " + AssistantPlanVoice.wallLines(plan).joined(separator: "; ")
                     + ". Потолок \(m(plan.ceilingHeight)) м.")
        if let pick = voiceWall, pick.room == current { lines.append("На 2D‑плане выбрана стена \(pick.number) («\(WallNames(plan).name(pick.number))»).") }
        lines += AssistantPlanVoice.columnsAndFeatures(plan)
        if let proposal = room.proposal {
            var finishes: [String] = []
            if !proposal.floor.material.isEmpty { finishes.append("пол — " + proposal.floor.material.tr) }
            if !proposal.walls.material.isEmpty { finishes.append("стены — " + proposal.walls.material.trFinish) }
            if !proposal.ceiling.material.isEmpty { finishes.append("потолок — " + proposal.ceiling.material.trFinish) }
            if let skirting = proposal.skirting, !skirting.isEmpty { finishes.append("плинтус \(skirting)") }
            if !finishes.isEmpty { lines.append("Отделка: " + finishes.joined(separator: ", ") + ".") }
        }
        if mode == .outside {
            lines.append("Солнце: \(StudioLightCard.clock(sunHour)).")
        } else {
            lines.append("Свет в 3D: \(StudioLightCard.clock(daylightHour)).")
        }
        // «Что видит»: смету выключили — сумма не уходит и отсюда.
        if estimate.total > 0, AssistantMemory.shared.access.money { 
            lines.append("Смета ремонта в студии: ≈ \(CalculationEngine.money(estimate.repair)), мебель отдельно: \(CalculationEngine.money(estimate.furniture)) (ориентир 2026).")
        }
        lines.append("Отменить можно: \(canUndo ? "да" : "нет").")
        // Другие комнаты — в конце: при длинном списке обрезается сначала это.
        for index in rooms.indices where index != current {
            let names = voiceFurniture(index).map { $0.name.tr.lowercased() }
            lines.append("\(rooms[index].plan.name.tr): " + (names.isEmpty ? "без предметов" : names.prefix(14).joined(separator: ", ")) + ".")
        }
        return AssistantScreenText.clip(lines.joined(separator: "\n"))
    }
}

// MARK: - Выбранный предмет: тёмное меню и лист «Размер | Вид и материал» (StudioSelectionUI.swift).
// Каждая правка — один шаг «Отменить»; частые шаги одного поля листа подряд — тоже один.

extension ProStudioController {
    /// Привязка к стенам: слой «Привязка» и «К стенам» в «Вид и привязки».
    var snapsToWalls: Bool { layers.snap && StudioPrefs.shared.snapWalls }
    /// Привязка к предметам (края и середины в линию): слой «Привязка» и «К предметам».
    var snapsToObjects: Bool { layers.snap && StudioPrefs.shared.snapObjects }
    /// Мебель видна: слой «Мебель» включён, «Скрыть мебель» выключено.
    var furnitureShown: Bool { layers.furniture && !(followsViewPrefs && StudioPrefs.shared.hideFurniture) }

    /// Выбранный предмет для листа: название (товар, если выбран, иначе предмет), размеры и высота над полом в метрах,
    /// поворот в градусах, цена в смете (товар или ориентир; nil — цены нет).
    var selectionInfo: (name: String, width: Double, depth: Double, height: Double, elevation: Double, rotationDegrees: Double, price: Double?)? {
        guard let s = selection, let item = selectedItem, let name = selectionTitle else { return nil }
        let line = "\(rooms[s.room].id)-f\(s.item)"
        let price = estimate.lines.first { $0.id == line }?.furniture ?? 0
        return (name, item.width, item.depth, item.estimatedHeight, item.elevation ?? 0,
                FurnitureEditor.normalized(item.rotation), price > 0 ? price : nil)
    }

    /// Заголовок листа выбранного: название выбранного товара — как его ввели, без перевода («Диван «Норд», 3 места»),
    /// иначе название предмета на языке приложения.
    var selectionTitle: String? {
        guard let item = selectedItem else { return nil }
        return item.productTitle ?? item.name.tr
    }

    /// Повернуть выбранный (меню: «на 90°»); на четверть оборота у стены — снова вплотную к ней.
    func rotateSelection(degrees: Double) {
        guard !explainWallMounted() else { return }
        let snap = snapsToWalls
        editSelected { item, room in item = FurnitureEditor.rotated(item, by: degrees, walls: PlanWalls.numbered(room.plan), snap: snap) }
    }

    func duplicateSelection() { duplicateSelected() }

    func deleteSelection() { deleteSelected() }

    /// «Отразить»: предмет зеркалится на месте, другой рукой (угловой диван, Г‑кухня, дверь). Повтор — обратно.
    func flipSelection() {
        guard selectedItem != nil else { return }
        editSelected { value, _ in value.mirrored = value.mirrored == true ? nil : true }
    }

    /// Новые размеры выбранного, метры (nil — этот размер как был). «Держать пропорции» — по первому заданному размеру.
    /// У стены предмет остаётся вплотную к ней.
    func setSelectionSize(width: Double?, depth: Double?, height: Double?, keepProportions: Bool) {
        guard let item = selectedItem else { return }
        let tall = item.estimatedHeight
        var w = width ?? item.width, d = depth ?? item.depth, h = height ?? tall
        if keepProportions {
            var k = 1.0
            if let width, item.width > 0.001 { k = width / item.width }
            else if let depth, item.depth > 0.001 { k = depth / item.depth }
            else if let height, tall > 0.001 { k = height / tall }
            w = item.width * k; d = item.depth * k; h = tall * k
        }
        let touchesHeight = height != nil || keepProportions
        let snap = snapsToWalls
        editSelection(streak: keepProportions ? "size" : (width != nil ? "width" : (depth != nil ? "depth" : "height"))) { value, room in
            value.width = min(12, max(0.03, w))
            value.depth = min(12, max(0.03, d))
            if touchesHeight { value.height = min(8, max(0.02, h)) }
            if value.wall != nil, snap {
                value = FurnitureEditor.move(value, to: PlanPoint(x: value.x, y: value.y), walls: PlanWalls.numbered(room.plan), snap: true)
            }
        }
    }

    /// Высота низа предмета над полом, метры (не выше потолка).
    func setSelectionElevation(_ meters: Double) {
        guard meters.isFinite else { return }
        editSelection(streak: "elevation") { item, room in
            let ceiling = room.plan.ceilingHeight > 0.5 ? room.plan.ceilingHeight : 3
            let top = max(0, ceiling - min(item.mountBase + item.estimatedHeight, ceiling))
            let value = min(max(0, meters - item.mountBase), top)
            item.elevation = value > 0.001 ? value : nil
        }
    }

    /// Поворот выбранного, градусы по часовой (как есть, не «на сколько»).
    func setSelectionRotation(degrees: Double) {
        guard degrees.isFinite else { return }
        let snap = snapsToWalls
        editSelection(streak: "rotation") { item, room in
            let delta = FurnitureEditor.normalized(degrees) - FurnitureEditor.normalized(item.rotation)
            guard abs(delta) > 0.01 else { return }
            item = FurnitureEditor.rotated(item, by: delta, walls: PlanWalls.numbered(room.plan), snap: snap)
        }
    }

    /// «Заменить»: другой предмет каталога на том же месте (спиной к той же стене); выбран.
    func replaceSelection(with entry: FurnitureCatalog.Entry) {
        let snap = snapsToWalls
        editSelected { item, room in
            var fresh = entry.item
            fresh.x = item.x
            fresh.y = item.y
            fresh.rotation = item.rotation
            item = FurnitureEditor.move(fresh, to: PlanPoint(x: item.x, y: item.y), walls: PlanWalls.numbered(room.plan), snap: snap)
        }
    }

    /// Предмет каталога — в середину комнаты, которую сейчас видно (свободное место ближе к середине; настенное — к стене),
    /// выбран, один шаг «Отменить». Работает в 2D и 3D; снаружи — переходит в 3D. Возвращает поставленный.
    @discardableResult func addCatalogItemAtCenter(_ entry: FurnitureCatalog.Entry, dropDelay: TimeInterval = 0) -> DesignFurniture? {
        addItemAtCenter(entry.item, dropDelay: dropDelay)
    }

    /// То же для любого предмета (своя 3D‑модель, по фото).
    @discardableResult func addItemAtCenter(_ item: DesignFurniture, dropDelay: TimeInterval = 0) -> DesignFurniture? {
        guard !rooms.isEmpty else { toast = "Сначала нужна комната".tr; return nil }
        if mode == .outside { mode = .inside }
        // Новый предмет должен быть виден и выбран (и на плане с инструментом «Стены» и т. п.).
        revealFurniture()
        // Та комната, что обведена «сюда встанет» (без пунктира — видная сейчас).
        let room = catalogTargetRoom ?? visibleRoom()
        if focus != room { focus = room }
        add(item, dropDelay: dropDelay)
        guard let s = selection, s.room == room, rooms[room].furniture.indices.contains(s.item) else { return nil }
        let placed = rooms[room].furniture[s.item]
        toast = String(format: "%@ — в комнате «%@»".tr, placed.name.tr, rooms[room].plan.name.tr)
        return placed
    }

    /// Комната, которую сейчас видно: в 3D — где стоит камера (на высоте глаз) или что под серединой кадра; иначе — в фокусе.
    func visibleRoom() -> Int {
        if mode == .inside, !wholeHouse || housePreset != .outside {
            let eye = camera.simdWorldPosition
            if eye.y < 2.4, let r = room(at: PlanPoint(x: Double(eye.x), y: Double(eye.z))) { return r }
            // Середина свободной области (над листом и под верхними кнопками) — что сейчас в кадре.
            if let centre = stageCenter(), let p = floorPoint(centre), let r = room(at: p) { return r }
        }
        return rooms.indices.contains(focus) ? focus : 0
    }

    /// Правка выбранного из листа: повторы одного поля подряд (до 1,5 с) — один шаг «Отменить»; без изменений — ничего.
    private func editSelection(streak key: String, _ body: (inout DesignFurniture, StudioRoom) -> Void) {
        guard let s = selection, rooms.indices.contains(s.room), let index = rooms[s.room].proposalIndex,
              rooms[s.room].furniture.indices.contains(s.item) else { return }
        var item = rooms[s.room].furniture[s.item]
        body(&item, rooms[s.room])
        guard item != rooms[s.room].furniture[s.item] else { return }
        let now = Date()
        let continues = editStreak.map { $0.key == key && $0.selection == s && now.timeIntervalSince($0.at) < 1.5 } ?? false
        if !continues || history.isEmpty { pushHistory() }
        editStreak = (key, s, now)
        rooms[s.room].plan.proposals[index].furniture[s.item] = item
        commit(s.room)
    }
}
