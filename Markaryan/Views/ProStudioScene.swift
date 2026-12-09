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

/// Подписи в 3D отдельно от студии: они двигаются с камерой 30 раз в секунду — панели при этом не перерисовываются.
@MainActor
final class StudioLabels: ObservableObject {
    @Published var selection: ProStudioController.ScreenLabel?
    @Published var measure: ProStudioController.ScreenLabel?
}

@MainActor
final class ProStudioController: NSObject, ObservableObject {
    struct Selection: Equatable { var room: Int; var item: Int }
    struct ScreenLabel: Equatable { var text: String; var point: CGPoint }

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

    @Published private(set) var rooms: [StudioRoom]
    @Published var mode: Mode = .inside { didSet { if mode != oldValue { modeChanged(from: oldValue) } } }
    /// Старые инструменты (снимки экрана, демо) переводятся в новые панели; в 3D остаются «Выбор» и «Рулетка».
    @Published var tool: Tool = .select {
        didSet {
            guard tool != oldValue else { return }
            if let mapped = toolChanged() { tool = mapped }
        }
    }
    @Published var outTool: OutTool = .facade
    @Published var selection: Selection? { didSet { refreshMarkers() } }
    @Published var focus = 0 { didSet { refreshMarkers() } }
    @Published var measureKind: MeasureKind = .length { didSet { clearMeasure() } }
    @Published private(set) var measure: [SIMD3<Float>] = []
    @Published private(set) var measureText: String?
    @Published private(set) var areaRoom: Int?
    let labels = StudioLabels()
    private var dragText: String?
    @Published var evening = false {
        didSet {
            guard evening != oldValue else { return }
            // Маршруты снимков ставят «вечер» напрямую — ползунок света едет следом.
            if evening, daylightHour < 19.5 { syncingDaylight = true; daylightHour = 20.5; syncingDaylight = false }
            if !evening, daylightHour >= 19.5 { syncingDaylight = true; daylightHour = 14; syncingDaylight = false }
            buildRooms()
        }
    }
    /// Время суток в 3D (6…23): солнце, его цвет и сила; с 19:30 — вечер с тёплыми лампами.
    @Published var daylightHour = 14.0 { didSet { if daylightHour != oldValue, !syncingDaylight { applyDaylight() } } }
    private var syncingDaylight = false
    /// 3D → 2D: сцена ещё видна, пока камера поднимается «сверху» (холст плана проявляется поверх).
    @Published private(set) var morphHold = false
    private var morphToken = 0
    private var morphHome: (position: SIMD3<Float>, orientation: simd_quatf, pivot: SCNVector3)?
    /// Стены уже «выросли» в этой студии (только при первом входе в 3D).
    private var wallsRisen = false
    /// Солнце снаружи: час дня 21 июня (6–21).
    @Published var sunHour = 13.0 { didSet { applySun() } }
    /// Размер холста — кадр под вертикальный экран телефона (или iPad).
    /// Первый размер от SwiftUI бывает промежуточным — кадр пересчитывается при каждом новом размере экрана.
    var canvasSize: CGSize = .zero { didSet { if canvasSize != oldValue { needsFraming = true; frameIfNeeded() } } }
    private var needsFraming = true
    /// Точка, вокруг которой крутится камера (середина кадра).
    var pivot = SCNVector3(0, 0, 0)
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    // MARK: Студия как приложение: 2D, панели, слои, этажи, смета
    @Published var planTool: StudioPlanTool = .select { didSet { if planTool != .select, planTool != oldValue { selection = nil } } }
    @Published var openingTemplate = PlanEditor.OpeningSpec.window(wall: 0, from: 0)
    @Published var layers = StudioLayers() { didSet { if layers != oldValue { applyLayers() } } }
    @Published var panel: StudioPanel?
    @Published var finishSurface: AssistantSurface = .floor
    @Published var brush = false
    @Published var coachStep: Int?
    @Published var inspectorExpanded = false
    @Published var toast: String?
    /// Снимки экрана и голос: открыть лист студии по имени — «render», «settings», «sheet-furniture», «sheet-full».
    @Published var openRequest: String?
    @Published private(set) var cameraPreset: CameraPreset? = .corner
    /// Стена, выбранная на 2D‑плане (карточка «Стены»), — для голоса: «убери эту стену», «сделай её 3 метра».
    var voiceWall: StudioWallPick?
    /// Итог последней голосовой команды (`ProStudioView.reply`) — экран помощника возвращает его голосу.
    var voiceOutcome: AssistantOutcome?
    /// +1 при каждой правке, отмене, возврате, смене этажа — ключ кэшей 2D‑холста.
    @Published private(set) var revision = 0
    @Published private(set) var level = 0
    @Published private(set) var estimate = StudioEstimate.empty
    @Published private(set) var issues: [Int: [LayoutIssue]] = [:]
    /// Все планы проекта (все этажи); пусто — только комнаты `rooms`.
    private(set) var plans: [FloorPlan] = []
    private(set) var levels: [Int] = []
    var flagged: [Int: Set<Int>] { issues.mapValues { Set($0.flatMap(\.items)) } }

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
    /// Дом снаружи: свой обмер или пример.
    let twin: TwinSceneController?
    let twinIsSample: Bool
    /// Тип объекта: у квартиры и помещения нет дома снаружи, «Вся квартира» без фасадов и кровли.
    let setting: ObjectSetting
    var onSave: ((FloorPlan) -> Void)?
    weak var view: SCNView?

    let roomsNode = SCNNode()
    let marker = SCNNode()
    private let ambient = SCNNode()
    private let sun = SCNNode()
    private let eveningLights = SCNNode()
    private var history: [[StudioRoom]] = []
    private var redoStack: [[StudioRoom]] = []
    private var batching = false
    private var dragging = false
    private var rotationBase: Double?
    /// Палец привязал предмет (к стене, к соседу) — щелчок один раз.
    private var snapEngaged = false
    /// Правки из листа предмета: частые шаги одного поля подряд — один шаг «Отменить».
    private var editStreak: (key: String, selection: Selection, at: Date)?
    /// «Вид и привязки» (StudioPrefs): «Скрыть мебель» прячет предметы в 3D сразу.
    private var prefsWatch: Set<AnyCancellable> = []
    /// Студия на экране (её ставит ProStudioView), а не витрина на главной: только здесь действует «Скрыть мебель».
    var followsViewPrefs = false
    /// Рамку в `StudioAnchor` написала эта студия (другая, например витрина на главной, её не стирает).
    private var anchorOwned = false
    /// «От двери»: эта комната строится изнутри (стены целиком).
    private var eyeRoom: Int?
    /// «Угол»: какой угол сейчас (0…3), повторное нажатие — следующий.
    private var corner = 0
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
        watchPrefs()
        levels = Array(Set(self.plans.map { $0.level ?? 0 })).sorted()
        level = rooms.first?.plan.level ?? 0
        setupScene()
        buildRooms()
        frameCamera(top: false)
        applySun()
        refreshDerived()
        // «Снаружи» — только если есть дом снаружи (у квартиры его нет).
        if (startOutside || rooms.isEmpty), twin != nil { mode = .outside }
    }

    // MARK: Сцена

    private func setupScene() {
        scene.background.contents = Self.dayBackground
        scene.lightingEnvironment.contents = UIColor(white: 0.6, alpha: 1)
        scene.lightingEnvironment.intensity = 0.8
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 300
        ambient.light?.color = UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 1)
        scene.rootNode.addChildNode(ambient)
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 650
        sun.light?.castsShadow = true
        sun.light?.shadowRadius = 8
        sun.light?.shadowSampleCount = 8
        sun.light?.shadowColor = UIColor.black.withAlphaComponent(0.3)
        sun.light?.orthographicScale = 30
        sun.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 5, 0)
        scene.rootNode.addChildNode(sun)
        scene.rootNode.addChildNode(roomsNode)
        scene.rootNode.addChildNode(eveningLights)
        scene.rootNode.addChildNode(marker)
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 38
        camera.camera?.zNear = 0.05
        camera.camera?.zFar = 400
        camera.name = "studioCamera"
        scene.rootNode.addChildNode(camera)
    }

    /// Квартира: каждая комната — своей сценой (как в 3D комнаты: стены по пояс, мебель, отделка), на своём месте.
    private func buildRooms() {
        roomsNode.childNodes.forEach { $0.removeFromParentNode() }
        for index in rooms.indices { roomsNode.addChildNode(roomNode(index)) }
        applyLight()
        applyLayers()
        refreshMarkers()
    }

    private func roomNode(_ index: Int) -> SCNNode {
        let room = rooms[index]
        // Обзор — стены в разрезе; «От двери» — комната изнутри, стены целиком.
        let built = Room3DBuilder.scene(plan: room.plan, proposal: room.proposal, mode: eyeRoom == index ? .interior : .top)
        let group = SCNNode()
        group.name = "room-\(index)"
        for child in built.rootNode.childNodes {
            if ["camera", "sun", "ambient", "roomLight"].contains(child.name ?? "") || child.camera != nil || child.light != nil { continue }
            child.removeFromParentNode()
            group.addChildNode(child)
        }
        // Светильники мебели (торшер, бра) рассчитаны на тёмную комнату: в обзоре днём — слабее, вечером — ярче.
        let cap: CGFloat = evening ? 260 : 160
        group.enumerateHierarchy { node, _ in
            if let light = node.light, light.type != .ambient { light.intensity = min(light.intensity, cap) }
        }
        // «Над полом» у моделей по виду: Room3DBuilder поднимает только свои модели из файла.
        for (i, item) in room.furniture.enumerated() where item.asset == nil {
            guard let lift = item.elevation, lift > 0.001,
                  let node = group.childNode(withName: "furniture-\(i)", recursively: false) else { continue }
            node.position.y += Float(lift)
        }
        group.eulerAngles.y = -Float(room.turn)
        group.position = SCNVector3(Float(room.shift.x), 0, Float(room.shift.y))
        return group
    }

    private func rebuildRoom(_ index: Int) {
        guard rooms.indices.contains(index) else { return }
        roomsNode.childNode(withName: "room-\(index)", recursively: false)?.removeFromParentNode()
        roomsNode.addChildNode(roomNode(index))
        applyLayers()
        refreshMarkers()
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
        let b = bounds
        let center = SIMD3<Float>(Float(b.minX + b.maxX) / 2, 0, Float(b.minY + b.maxY) / 2)
        let w = Float(b.maxX - b.minX), d = Float(b.maxY - b.minY)
        let radius = max(1.5, (w * w + d * d).squareRoot() / 2)
        let vfov = Float(camera.camera?.fieldOfView ?? 38) * .pi / 180
        let half = min(vfov / 2, atan(tan(vfov / 2) * Float(aspect)))
        let distance = radius / sin(half) * (top ? 0.92 : 1.0)
        let (azimuth, elevation): (Float, Float) = top ? (0, 1.5) : (0.42 + Float(corner) * .pi / 2, 0.95)
        let direction = SIMD3<Float>(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))
        let up = lookBasis(from: center + direction * distance, to: center).1
        var ground = SIMD3<Float>(up.x, 0, up.z)
        if simd_length(ground) > 1e-4 { ground = simd_normalize(ground) }
        let aim = center - ground * (radius * 0.28)
        let eye = aim + direction * distance
        camera.simdPosition = eye
        camera.simdOrientation = simd_quatf(simd_float3x3(columns: lookBasis(from: eye, to: aim)))
        pivot = SCNVector3(aim.x, aim.y, aim.z)
        if let view {
            view.defaultCameraController.target = pivot
            view.pointOfView = camera
        }
    }

    /// Кадр по размеру экрана — один раз при открытии и при смене «Внутри / Снаружи / План».
    func frameIfNeeded() {
        // Размер холста: у самой 3D‑сцены (он точный), иначе — то, что сообщил SwiftUI.
        let size = view.map(\.bounds.size).flatMap { $0.width > 10 && $0.height > 10 ? $0 : nil } ?? canvasSize
        guard needsFraming, size.width > 10, size.height > 10 else { return }
        needsFraming = false
        let aspect = size.width / size.height
        switch mode {
        case .inside: if wholeHouse { frameHouse(aspect: aspect) } else { frameCamera(top: false, aspect: aspect) }
        case .plan: frameCamera(top: true, aspect: aspect)
        case .outside: if let twin { twin.frameHouse(twin.cameraNode, angle: 0.75, elevation: 0.34, fill: 0.62, aspect: Double(aspect)) }
        }
    }

    private func applySun() {
        guard let twin else { return }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Moscow") ?? .current
        let minutes = Int(((sunHour - sunHour.rounded(.down)) * 60).rounded())
        let date = c.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: Int(sunHour), minute: minutes)) ?? Date()
        twin.setSun(date)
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
        view.defaultCameraController.target = pivot
        frameIfNeeded()
        if mode == .inside { riseWallsIfNeeded() }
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
        // 3D не перестраивается ради 2D: план рисует свой холст. Перестройка — только при входе/выходе «Снаружи».
        if old == .outside, mode != .outside { buildRooms() }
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

    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// Ракурс «план сверху» под текущий экран — без смены камеры (вычисляется и откатывается).
    private func topPose() -> (position: SIMD3<Float>, orientation: simd_quatf)? {
        guard let view, view.bounds.width > 10, view.bounds.height > 10 else { return nil }
        let position = camera.simdPosition, orientation = camera.simdOrientation, savedPivot = pivot
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        frameCamera(top: true, aspect: view.bounds.width / view.bounds.height)
        let pose = (position: camera.simdPosition, orientation: camera.simdOrientation)
        camera.simdPosition = position
        camera.simdOrientation = orientation
        SCNTransaction.commit()
        pivot = savedPivot
        view.defaultCameraController.target = savedPivot
        return pose
    }

    private func placeCamera(_ position: SIMD3<Float>, _ orientation: simd_quatf, duration: Double) {
        SCNTransaction.begin()
        if duration > 0 {
            SCNTransaction.animationDuration = duration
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
            try? await Task.sleep(nanoseconds: 30_000_000)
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
            try? await Task.sleep(nanoseconds: 500_000_000)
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

    /// Первый вход в 3D: стены (вся комната) поднимаются из плана за 0,7 с.
    private func riseWallsIfNeeded() {
        guard !wallsRisen else { return }
        wallsRisen = true
        guard !reduceMotion else { return }
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        roomsNode.scale = SCNVector3(1, 0.02, 1)
        SCNTransaction.commit()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000)
            guard let self else { return }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.7
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            self.roomsNode.scale = SCNVector3(1, 1, 1)
            SCNTransaction.commit()
        }
    }

    /// Новый предмет «приземляется»: появляется уменьшенным выше пола, падает с ростом 0.6 → 1.05 и оседает в 1.
    private func wowDrop(_ node: SCNNode, delay: TimeInterval) {
        if reduceMotion {
            node.opacity = 0
            node.runAction(.sequence([.wait(duration: delay), .fadeIn(duration: 0.25)]))
            return
        }
        let s = node.scale
        guard abs(s.x - 1) < 1e-3, abs(s.y - 1) < 1e-3, abs(s.z - 1) < 1e-3 else {
            // Предмет со своим масштабом — прежнее простое падение.
            node.position.y += 1.6
            let fall = SCNAction.moveBy(x: 0, y: -1.6, z: 0, duration: 0.45)
            fall.timingMode = .easeIn
            node.runAction(.sequence([.wait(duration: delay), fall]))
            return
        }
        node.opacity = 0
        node.position.y += 0.7
        node.scale = SCNVector3(0.6, 0.6, 0.6)
        let move = SCNAction.moveBy(x: 0, y: -0.7, z: 0, duration: 0.3)
        move.timingMode = .easeIn
        let grow = SCNAction.scale(to: 1.05, duration: 0.3)
        grow.timingMode = .easeOut
        let fall = SCNAction.group([move, grow, .fadeIn(duration: 0.12)])
        let up = SCNAction.moveBy(x: 0, y: 0.04, z: 0, duration: 0.07)
        up.timingMode = .easeOut
        let down = SCNAction.moveBy(x: 0, y: -0.04, z: 0, duration: 0.09)
        down.timingMode = .easeIn
        let settle = SCNAction.group([.scale(to: 1, duration: 0.16), .sequence([up, down])])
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

    /// Светлая сцена днём (#EDEFF3), сумерки — #2B3140.
    static let dayBackground = UIColor(red: 0.929, green: 0.937, blue: 0.953, alpha: 1)
    static let duskBackground = UIColor(red: 0.169, green: 0.192, blue: 0.251, alpha: 1)

    /// Ползунок «Свет»: с 19:30 до 6:30 — вечер (лампы), иначе солнце по часу.
    private func applyDaylight() {
        let night = daylightHour >= 19.5 || daylightHour < 6.5
        if night != evening { evening = night } else { applyLight() }
    }

    private func applyLight() {
        eveningLights.childNodes.forEach { $0.removeFromParentNode() }
        let h = min(19.5, max(6, daylightHour))
        let phase = Double.pi * (h - 6) / 14
        let elevation = max(0.12, sin(phase))
        let azimuth = phase - .pi / 2
        sun.eulerAngles = SCNVector3(-Float(asin(min(1, elevation))), Float(azimuth), 0)
        let warm = 1 - elevation
        sun.light?.color = UIColor(red: 1, green: CGFloat(0.98 - 0.16 * warm), blue: CGFloat(0.95 - 0.33 * warm), alpha: 1)
        sun.light?.intensity = evening ? 0 : CGFloat(650 * elevation.squareRoot())
        ambient.light?.intensity = evening ? 170 : CGFloat(220 + 80 * elevation)
        ambient.light?.color = evening ? UIColor(red: 1, green: 0.86, blue: 0.7, alpha: 1) : UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 1)
        // Фон светлый; к закату — смешение с сумерками.
        let dusk = evening ? 1.0 : max(0, min(1, (daylightHour - 17.5) / 2))
        scene.background.contents = Self.blend(Self.dayBackground, Self.duskBackground, dusk)
        scene.lightingEnvironment.intensity = evening ? 0.3 : 0.8
        guard evening else { return }
        for room in rooms {
            let b = room.plan.bounds
            let middle = room.toApartment(PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2))
            let lamp = SCNNode()
            lamp.light = SCNLight()
            lamp.light?.type = .omni
            lamp.light?.color = UIColor(red: 1, green: 0.82, blue: 0.6, alpha: 1)
            // Свет своей комнаты: гаснет к стенам и не складывается с лампами соседних.
            lamp.light?.intensity = CGFloat(min(190, 70 + room.plan.area * 3.5))
            lamp.light?.attenuationStartDistance = 0.3
            lamp.light?.attenuationEndDistance = Double(max(2.6, sqrt(room.plan.area) * 0.95))
            lamp.light?.attenuationFalloffExponent = 2
            lamp.position = SCNVector3(Float(middle.x), Float(min(2.4, room.plan.ceilingHeight * 0.85)), Float(middle.y))
            eveningLights.addChildNode(lamp)
        }
    }

    private static func blend(_ a: UIColor, _ b: UIColor, _ t: Double) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0, r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let k = CGFloat(t)
        return UIColor(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k, alpha: 1)
    }

    /// Слой «Мебель» и «Скрыть мебель» («Вид и привязки») прячут предметы в 3D.
    private func applyLayers() {
        let shown = furnitureShown
        for group in roomsNode.childNodes {
            for child in group.childNodes where child.name?.hasPrefix("furniture-") == true { child.isHidden = !shown }
        }
        // «Потолок и крыша» снаружи — крыша дома.
        if let twin, twin.roofHidden == layers.ceiling { twin.setRoofHidden(!layers.ceiling) }
        if wholeHouse { houseStage.setFurniture(shown) }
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

    /// Копия комнат этажа для экспорта (USDZ, GLB) — без меток и камеры.
    func exportScene() -> SCNScene {
        let copy = SCNScene()
        copy.rootNode.addChildNode(roomsNode.clone())
        return copy
    }

    // MARK: Касания

    /// Точка пола (y = 0) под пальцем — в координатах квартиры.
    func floorPoint(_ point: CGPoint) -> PlanPoint? {
        guard let view else { return nil }
        let near = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 0))
        let far = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 1))
        let dy = far.y - near.y
        guard abs(dy) > 1e-5 else { return nil }
        let t = -near.y / dy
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
                        if let item { return Selection(room: r, item: item) }
                        break
                    }
                }
                node = current.parent
            }
        }
        return nil
    }

    func tap(_ point: CGPoint) {
        guard mode != .outside else { return }
        if brush, paint(at: point) { return }
        if tool == .measure { measureTap(point); return }
        // «Весь дом»: касание другого этажа — разрез по нему (и предмет на нём выбран).
        if wholeHouse, houseTap(point) { return }
        if let hit = furniture(at: point), rooms.indices.contains(hit.room), rooms[hit.room].furniture.indices.contains(hit.item) {
            Haptics.tap()
            focus = hit.room
            selection = hit
            if tool != .select { tool = .select; selection = hit }
            return
        }
        selection = nil
        if let p = floorPoint(point), let r = room(at: p) { focus = r }
    }

    /// Палец на выбранном предмете — двигаем его по полу; у стены встаёт вплотную и ровно.
    func drag(_ point: CGPoint, ended: Bool) {
        guard let s = selection, rooms.indices.contains(s.room), let index = rooms[s.room].proposalIndex,
              rooms[s.room].furniture.indices.contains(s.item), let floor = floorPoint(point) else {
            if ended { finishDrag() }
            return
        }
        if !dragging { pushHistory(); dragging = true; snapEngaged = false }
        let room = rooms[s.room]
        let moved = snappedMove(s, to: floor)
        rooms[s.room].plan.proposals[index].furniture[s.item] = moved
        if let node = roomsNode.childNode(withName: "room-\(s.room)", recursively: false)?.childNode(withName: "furniture-\(s.item)", recursively: false) {
            node.position = SCNVector3(Float(moved.x), node.position.y, Float(moved.y))
            node.eulerAngles.y = -Float(moved.rotation * .pi / 180)
        }
        dragText = String(format: "до стены %@".tr, StudioPrefs.shared.units.length(Self.wallGap(moved, plan: room.plan)))
        refreshMarkers()
        if ended { finishDrag() }
    }

    /// Предмет под пальцем с привязками «Вид и привязки»: сетка 10 см, стены, соседние предметы (края и середины в линию).
    private func snappedMove(_ s: Selection, to floor: PlanPoint) -> DesignFurniture {
        let prefs = StudioPrefs.shared
        let room = rooms[s.room]
        var target = floor
        // Сетка — в координатах квартиры, как её рисует план.
        if prefs.snapGrid { target = PlanPoint(x: (floor.x / 0.1).rounded() * 0.1, y: (floor.y / 0.1).rounded() * 0.1) }
        let walls = PlanWalls.numbered(room.plan)
        var moved = FurnitureEditor.move(room.furniture[s.item], to: room.toRoom(target), walls: walls, snap: snapsToWalls)
        var aligned = false
        if snapsToObjects {
            let others = room.furniture.enumerated().filter { $0.offset != s.item }.map(\.element)
            let locked = moved.wall.flatMap { number in walls.first { $0.number == number }?.normal }
            let result = StudioPlanMath.align(moved, to: others, tolerance: 0.06, locked: locked)
            moved = result.item
            aligned = !result.guides.isEmpty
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
        if let s = selection { commit(s.room) }
    }

    /// Два пальца — поворот выбранного: шаг 5°, у прямых углов прилипает.
    func rotate(by degrees: Double, ended: Bool) {
        guard let s = selection, let index = rooms[s.room].proposalIndex, rooms[s.room].furniture.indices.contains(s.item) else { return }
        if rotationBase == nil { rotationBase = rooms[s.room].furniture[s.item].rotation; pushHistory() }
        var angle = (rotationBase ?? 0) + degrees
        let square = (angle / 90).rounded() * 90
        angle = abs(angle - square) < 6 ? square : (angle / 5).rounded() * 5
        rooms[s.room].plan.proposals[index].furniture[s.item].rotation = FurnitureEditor.normalized(angle)
        if let node = roomsNode.childNode(withName: "room-\(s.room)", recursively: false)?.childNode(withName: "furniture-\(s.item)", recursively: false) {
            node.eulerAngles.y = -Float(rooms[s.room].furniture[s.item].rotation * .pi / 180)
        }
        refreshMarkers()
        if ended { rotationBase = nil; commit(s.room) }
    }

    // MARK: Правки предметов

    var selectedItem: DesignFurniture? {
        guard let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) else { return nil }
        return rooms[s.room].furniture[s.item]
    }

    private func editSelected(_ body: (inout DesignFurniture, StudioRoom) -> Void) {
        guard let s = selection, let index = rooms[s.room].proposalIndex, rooms[s.room].furniture.indices.contains(s.item) else { return }
        pushHistory()
        let room = rooms[s.room]
        var item = room.furniture[s.item]
        body(&item, room)
        rooms[s.room].plan.proposals[index].furniture[s.item] = item
        commit(s.room)
    }

    func rotateSelected() {
        let snap = snapsToWalls
        editSelected { item, room in item = FurnitureEditor.rotated(item, by: 90, walls: PlanWalls.numbered(room.plan), snap: snap) }
    }

    func colorSelected(_ hex: String?) { editSelected { item, _ in item.color = hex } }

    func materialSelected(_ id: String?) { editSelected { item, _ in item.material = id } }

    func resizeSelected(width: Double, depth: Double, height: Double) {
        editSelected { item, _ in item.width = width; item.depth = depth; item.height = height }
    }

    func duplicateSelected() {
        guard let s = selection, let index = rooms[s.room].proposalIndex, let item = selectedItem else { return }
        pushHistory()
        var copy = item
        copy.wall = nil
        let placed = FurnitureEditor.placeNew(copy, plan: rooms[s.room].plan, furniture: rooms[s.room].furniture)
        rooms[s.room].plan.proposals[index].furniture.append(placed)
        selection = Selection(room: s.room, item: rooms[s.room].furniture.count - 1)
        commit(s.room)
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
        let placed = FurnitureEditor.placeNew(item, plan: rooms[focus].plan, furniture: rooms[focus].furniture)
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
    static func scannedFurniture(_ plan: FloorPlan) -> [DesignFurniture] {
        plan.objects.map { object in
            DesignFurniture(name: object.name, kind: FixtureModel.scanned(object.name), x: object.center.x, y: object.center.y,
                            width: max(0.2, object.width), depth: max(0.2, object.depth), rotation: FurnitureEditor.normalized(object.rotation * 180 / .pi),
                            height: object.height)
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
    func replaceFurniture(room: Int, item: Int, with value: DesignFurniture) {
        guard rooms.indices.contains(room), let index = rooms[room].proposalIndex, rooms[room].furniture.indices.contains(item) else { return }
        guard rooms[room].furniture[item] != value else { return }
        pushHistory()
        rooms[room].plan.proposals[index].furniture[item] = value
        commit(room)
    }

    /// План комнаты после правки стен, проёмов или колонн на 2D‑холсте.
    func replacePlan(room: Int, with plan: FloorPlan) {
        guard rooms.indices.contains(room) else { return }
        pushHistory()
        let chosen = rooms[room].proposalID
        var updated = plan
        updated.editedAt = Date()
        rooms[room].plan = updated
        rooms[room].proposalID = chosen.flatMap { id in updated.proposals.contains { $0.id == id } ? id : nil } ?? updated.proposals.last?.id
        rooms[room].revision += 1
        houseEdited(walls: true)
        commit(room)
    }

    /// Этаж дома: комнаты этого этажа, выбор и история — с чистого листа.
    func setLevel(_ newLevel: Int) {
        guard levels.contains(newLevel), newLevel != level || rooms.isEmpty else { return }
        for index in rooms.indices { syncPlan(index) }
        let chosen = rooms.reduce(into: [UUID: UUID]()) { result, room in if let id = room.proposalID { result[room.id] = id } }
        var next = StudioRoom.rooms(plans, focus: nil, level: newLevel)
        for i in next.indices { if let id = chosen[next[i].id] { next[i].proposalID = id } }
        selection = nil
        clearMeasure()
        eyeRoom = nil
        rooms = next
        level = newLevel
        focus = 0
        history.removeAll()
        redoStack.removeAll()
        canUndo = false
        canRedo = false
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
    }

    /// Ракурс 3D: сверху, из угла (повторно — следующий угол), от двери (глазами человека).
    func applyCamera(_ preset: CameraPreset, animated: Bool = true) {
        guard mode != .outside else { return }
        if preset == .corner, cameraPreset == .corner { corner = (corner + 1) % 4 }
        let previousEye = eyeRoom
        eyeRoom = preset == .door ? (rooms.indices.contains(focus) ? focus : nil) : nil
        if previousEye != eyeRoom {
            if let previousEye { rebuildRoom(previousEye) }
            if let eyeRoom { rebuildRoom(eyeRoom) }
        }
        cameraPreset = preset
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.6 : 0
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
        if let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) {
            let item = rooms[s.room].furniture[s.item]
            center = rooms[s.room].toApartment(PlanPoint(x: item.x, y: item.y))
            radius = max(1.6, max(item.width, item.depth) * 1.6)
        } else if rooms.indices.contains(focus) {
            let b = rooms[focus].plan.bounds
            center = rooms[focus].toApartment(PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2))
            radius = max(2.5, max(b.maxX - b.minX, b.maxY - b.minY) * 0.9)
        }
        guard let center else { return }
        if eyeRoom != nil { let old = eyeRoom; eyeRoom = nil; if let old { rebuildRoom(old) } }
        cameraPreset = nil
        let aim = SIMD3<Float>(Float(center.x), 0.4, Float(center.y))
        let azimuth: Float = 0.42 + Float(corner) * .pi / 2, elevation: Float = 0.8
        let direction = SIMD3<Float>(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))
        let eye = aim + direction * Float(radius * 2.2)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.6 : 0
        camera.simdPosition = eye
        camera.simdOrientation = simd_quatf(simd_float3x3(columns: lookBasis(from: eye, to: aim)))
        SCNTransaction.commit()
        pivot = SCNVector3(aim.x, aim.y, aim.z)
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
        var copy = item
        copy.x = point.x
        copy.y = point.y
        let placed = FurnitureEditor.move(copy, to: point, walls: PlanWalls.numbered(rooms[room].plan), snap: snapsToWalls)
        rooms[room].plan.proposals[index].furniture.append(placed)
        focus = room
        commit(room)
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
        revision += 1
    }

    /// Кисть отделки в 3D: касание пола, стены или потолка — последний выбранный материал этой поверхности.
    func paint(at point: CGPoint) -> Bool {
        guard let view else { return false }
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
            guard !isFurniture, let room else { continue }
            let n = hit.worldNormal, y = hit.worldCoordinates.y
            let surface: AssistantSurface
            if abs(n.y) > 0.7, y < 0.2 { surface = .floor } else if n.y < -0.7 { surface = .ceiling } else if abs(n.y) < 0.35 { surface = .walls } else { continue }
            finishSurface = surface
            if applyLastFinish(surface, room: room) {
                Haptics.tap()
                return true
            }
            return false
        }
        return false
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

    func setFloor(_ floor: FinishFloor, room: Int? = nil) {
        let focus = room ?? self.focus
        guard rooms.indices.contains(focus) else { return }
        lastFloor = floor
        pushHistory()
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
        commit(focus)
    }

    func setWallPaint(_ swatch: FinishSwatch, room: Int? = nil) {
        let focus = room ?? self.focus
        guard rooms.indices.contains(focus) else { return }
        lastWall = (swatch, nil)
        pushHistory()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].walls.pattern = ""
        rooms[focus].plan.proposals[index].walls.material = "Краска: \(swatch.name)"
        rooms[focus].plan.proposals[index].walls.color = swatch.hex
        rooms[focus].plan.proposals[index].walls.english = "smooth matte painted walls in \(swatch.hex) colour"
        commit(focus)
    }

    func setWallPattern(_ pattern: WallFinish, room: Int? = nil) {
        let focus = room ?? self.focus
        guard rooms.indices.contains(focus) else { return }
        lastWall = (nil, pattern)
        pushHistory()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].walls.pattern = pattern.id
        rooms[focus].plan.proposals[index].walls.material = pattern.name
        rooms[focus].plan.proposals[index].walls.color = pattern.hex
        rooms[focus].plan.proposals[index].walls.english = pattern.english
        commit(focus)
    }

    func setCeiling(_ swatch: FinishSwatch, room: Int? = nil) {
        let focus = room ?? self.focus
        guard rooms.indices.contains(focus) else { return }
        lastCeiling = swatch
        pushHistory()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].ceiling.material = "Потолок: \(swatch.name)"
        rooms[focus].plan.proposals[index].ceiling.color = swatch.hex
        rooms[focus].plan.proposals[index].ceiling.english = "smooth matte ceiling in \(swatch.hex) colour"
        commit(focus)
    }

    func setSkirting(_ hex: String, room: Int? = nil) {
        let focus = room ?? self.focus
        guard rooms.indices.contains(focus) else { return }
        lastSkirting = hex
        pushHistory()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].skirting = hex
        commit(focus)
    }

    /// План комнаты поменяли в другом окне (окна и двери, «Списком») — берём свежий; это один шаг «Отменить».
    /// Не сохраняет: лист уже сохранил.
    func reload(_ plan: FloorPlan) {
        guard let index = rooms.firstIndex(where: { $0.id == plan.id }) else { return }
        if rooms[index].plan.editedAt != plan.editedAt { pushHistory() }
        rooms[index].plan = plan
        rooms[index].revision += 1
        if rooms[index].proposalIndex == nil { rooms[index].proposalID = plan.proposals.last?.id }
        syncPlan(index)
        rebuildRoom(index)
        revision += 1
        refreshDerived(rooms: [index])
        houseEdited(walls: true)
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

    private func pushHistory() {
        guard !batching else { return }
        editStreak = nil
        history.append(rooms)
        if history.count > 60 { history.removeFirst() }
        canUndo = true
        redoStack.removeAll()
        canRedo = false
    }

    /// Несколько правок — один шаг «Отменить» («Все комнаты» в отделке).
    func batch(_ body: () -> Void) {
        pushHistory()
        batching = true
        body()
        batching = false
    }

    /// Правка готова: комната перерисовывается и сохраняется (кнопки «Сохранить» нет — как в профессиональных студиях).
    private func commit(_ room: Int) {
        guard rooms.indices.contains(room) else { return }
        if let index = rooms[room].proposalIndex { rooms[room].plan.proposals[index].editedAt = Date() }
        syncPlan(room)
        rebuildRoom(room)
        onSave?(rooms[room].plan)
        revision += 1
        refreshDerived(rooms: [room])
        houseEdited(walls: false)
    }

    /// Копия плана комнаты — в общий список планов проекта (этажи, экспорт).
    private func syncPlan(_ room: Int) {
        guard rooms.indices.contains(room) else { return }
        if let i = plans.firstIndex(where: { $0.id == rooms[room].id }) { plans[i] = rooms[room].plan } else { plans.append(rooms[room].plan) }
    }

    /// Цены объекта поменялись (уровень, свои цены, черновые, регион, рыночный прайс): смета пересчитывается сразу —
    /// итог на холсте и «Смета PDF» не ждут следующей правки комнаты.
    func refreshEstimate() {
        estimate = StudioEstimate.make(rooms.map { (plan: $0.plan, proposal: $0.proposal?.placed(in: $0.plan)) })
    }

    /// Смета и замечания по расстановке. `rooms: nil` — все комнаты.
    private func refreshDerived(rooms changed: [Int]? = nil) {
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
        editStreak = nil
        let changed = rooms.indices.filter { snapshot.indices.contains($0) && Self.differs(snapshot[$0], rooms[$0]) }
        rooms = snapshot
        if let s = selection, !(rooms.indices.contains(s.room) && rooms[s.room].furniture.indices.contains(s.item)) { selection = nil }
        for index in changed { syncPlan(index); rebuildRoom(index); onSave?(rooms[index].plan) }
        if !changed.isEmpty { houseEdited(walls: true) }
        revision += 1
        refreshDerived()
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
            let hits = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true])
            guard let hit = hits.first(where: { !Self.isMark($0.node) }) else { return }
            let p = SIMD3<Float>(hit.worldCoordinates)
            measure = measure.count >= 2 ? [p] : measure + [p]
            measureText = measure.count == 2 ? Self.metres(Double(simd_distance(measure[0], measure[1]))) + " м" : nil
        case .height:
            guard let floor = floorPoint(point), let r = room(at: floor) else { return }
            let ceiling = Float(rooms[r].plan.ceilingHeight)
            measure = [SIMD3<Float>(Float(floor.x), 0, Float(floor.y)), SIMD3<Float>(Float(floor.x), ceiling, Float(floor.y))]
            measureText = String(format: "Потолок %@ м".tr, Self.metres(Double(ceiling)))
        case .area:
            guard let floor = floorPoint(point), let r = room(at: floor) else { return }
            areaRoom = r
            focus = r
            measure = []
            measureText = String(format: "%@ · %@ м²".tr, rooms[r].plan.name.tr, Self.metres(rooms[r].plan.area, digits: 1))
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
        measureText = Self.metres(wall.length) + " м"
        refreshMarkers()
    }

    // MARK: Метки в 3D: рамка выбранного, линейка, площадь

    private func refreshMarkers() {
        marker.childNodes.forEach { $0.removeFromParentNode() }
        let accent = UIColor(Theme.orange)
        if mode != .outside, let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) {
            let room = rooms[s.room], item = room.furniture[s.item]
            let corners = item.footprint.corners.map(room.toApartment)
            marker.addChildNode(outline(corners + [corners[0]], color: accent, y: 0.04))
        }
        if mode != .outside, tool == .select || tool == .library, rooms.indices.contains(focus), selection == nil, rooms.count > 1 {
            let room = rooms[focus]
            let points = room.plan.outline.map(room.toApartment)
            if !points.isEmpty { marker.addChildNode(outline(points + [points[0]], color: UIColor(Lux.goldMid).withAlphaComponent(0.9), y: 0.03)) }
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
    private static func isMark(_ node: SCNNode) -> Bool {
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
        var box: CGRect?
        if mode != .outside, let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) {
            let room = rooms[s.room], item = room.furniture[s.item]
            box = screenBox(s, in: view)
            let text = dragText ?? StudioSizeText.pair(item.width, item.depth)
            let point: CGPoint
            if let box {
                point = CGPoint(x: box.midX, y: min(box.maxY + 18, view.bounds.height - 24))
            } else {
                let c = room.toApartment(PlanPoint(x: item.x, y: item.y))
                let top = view.projectPoint(SCNVector3(Float(c.x), Float(item.estimatedHeight + 0.35), Float(c.y)))
                point = CGPoint(x: CGFloat(top.x), y: CGFloat(top.y))
            }
            let label = ScreenLabel(text: text, point: point)
            if labels.selection != label { labels.selection = label }
        } else if labels.selection != nil {
            labels.selection = nil
        }
        // Пока предмет ведут пальцем или крутят — меню над ним прячется.
        publishAnchor(dragging || rotationBase != nil ? nil : box.map { view.convert($0, to: nil) })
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

    /// Рамка выбранного предмета на экране (точки SCNView) по его настоящей модели; nil — предмета не видно.
    private func screenBox(_ s: Selection, in view: SCNView) -> CGRect? {
        guard !roomsNode.isHidden,
              let node = roomsNode.childNode(withName: "room-\(s.room)", recursively: false)?.childNode(withName: "furniture-\(s.item)", recursively: false),
              !node.isHidden else { return nil }
        let (lo, hi) = node.boundingBox
        guard lo.x <= hi.x, lo.y <= hi.y, lo.z <= hi.z else { return nil }
        let m = node.simdWorldTransform
        var minX = CGFloat.greatestFiniteMagnitude, minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for i in 0..<8 {
            let w = m * SIMD4<Float>(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z, 1)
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
        String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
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
        var lastUpdate: TimeInterval = 0
        init(_ studio: ProStudioController) { self.studio = studio }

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
            let ended = g.state == .ended || g.state == .cancelled
            studio.rotate(by: Double(g.rotation) * 180 / .pi, ended: ended)
        }

        /// Палец на выбранном предмете — двигаем; иначе крутим камеру. Два пальца поворачивают выбранный.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            MainActor.assumeIsolated { () -> Bool in
                if g is UIRotationGestureRecognizer { return studio.selection != nil && studio.tool == .select }
                if g is UILongPressGestureRecognizer { return studio.tool == .select && !studio.brush && studio.furniture(at: g.location(in: g.view)) != nil }
                guard g is UIPanGestureRecognizer, studio.tool == .select, let selected = studio.selection else { return false }
                return studio.furniture(at: g.location(in: g.view)) == selected
            }
        }

        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            guard time - lastUpdate > 1.0 / 30 else { return }
            lastUpdate = time
            Task { @MainActor [studio] in studio.updateLabels() }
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
        rig.onPivotChange = { [weak controller] pivot in controller?.pivot = pivot }
        rig.modelBox = { [weak controller] in controller?.cameraBox() }
        rig.topAction = { [weak controller] in controller?.applyCamera(.top) }
        rig.canTwist = { [weak controller] in controller.map { $0.selection == nil || $0.tool != .select } ?? true }
        rig.canDoubleTap = { [weak controller] in controller.map { $0.tool != .measure && !$0.brush } ?? false }
        // «Весь дом» снаружи — облёт: щипок к глазам не опускает камеру.
        rig.canEyeLevel = { [weak controller] in controller.map { !($0.wholeHouse && $0.housePreset == .outside) } ?? true }
        rig.install(on: view, camera: controller.camera, yieldTo: [pan, hold])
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
        pushHistory()
        let index = ensureProposal(s.room)
        guard rooms[s.room].plan.proposals.indices.contains(index), rooms[s.room].plan.proposals[index].furniture.indices.contains(s.item) else { return nil }
        var item = rooms[s.room].plan.proposals[index].furniture[s.item]
        body(&item, rooms[s.room])
        rooms[s.room].plan.proposals[index].furniture[s.item] = item
        focus = s.room
        commit(s.room)
        selection = s
        return item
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
            return plan.name.tr + " \(m(plan.area)) м²" + (index == current ? " (текущая)" : "")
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
        if let pick = voiceWall, pick.room == current { lines.append("На 2D‑плане выбрана стена \(pick.number).") }
        lines += AssistantPlanVoice.columnsAndFeatures(plan)
        if let proposal = room.proposal {
            var finishes: [String] = []
            if !proposal.floor.material.isEmpty { finishes.append("пол — " + proposal.floor.material.tr) }
            if !proposal.walls.material.isEmpty { finishes.append("стены — " + proposal.walls.material.tr) }
            if !proposal.ceiling.material.isEmpty { finishes.append("потолок — " + proposal.ceiling.material.tr) }
            if let skirting = proposal.skirting, !skirting.isEmpty { finishes.append("плинтус \(skirting)") }
            if !finishes.isEmpty { lines.append("Отделка: " + finishes.joined(separator: ", ") + ".") }
        }
        if mode == .outside {
            lines.append("Солнце: \(StudioLightCard.clock(sunHour)).")
        } else {
            lines.append("Свет в 3D: \(StudioLightCard.clock(daylightHour)).")
        }
        if estimate.total > 0 { lines.append("Смета студии: ≈ \(CalculationEngine.money(estimate.total)) (ориентир 2026).") }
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

    /// Выбранный предмет для листа: название (переведено), размеры и высота над полом в метрах, поворот в градусах,
    /// цена в смете (товар или ориентир; nil — цены нет).
    var selectionInfo: (name: String, width: Double, depth: Double, height: Double, elevation: Double, rotationDegrees: Double, price: Double?)? {
        guard let item = selectedItem else { return nil }
        let price = StudioPriceBook.furniture(item)
        return (item.name.tr, item.width, item.depth, item.estimatedHeight, item.elevation ?? 0,
                FurnitureEditor.normalized(item.rotation), price > 0 ? price : nil)
    }

    /// Повернуть выбранный (меню: «на 90°»); на четверть оборота у стены — снова вплотную к ней.
    func rotateSelection(degrees: Double) {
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
            let top = max(0, ceiling - min(item.estimatedHeight, ceiling))
            let value = min(max(0, meters), top)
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
        let room = visibleRoom()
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
            if let view, view.bounds.width > 10, view.bounds.height > 10,
               let p = floorPoint(CGPoint(x: view.bounds.midX, y: view.bounds.height * 0.42)), let r = room(at: p) { return r }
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
