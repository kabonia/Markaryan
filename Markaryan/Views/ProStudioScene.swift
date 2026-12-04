import SwiftUI
import SceneKit

// MARK: - 3D‑студия на весь экран: квартира целиком, предметы, отделка, замер; снаружи — дом и участок

/// Комната в студии: сохранённый план (в своих координатах) и концепция, которую правим; как комната стоит в квартире.
struct StudioRoom: Identifiable {
    var plan: FloorPlan
    var proposalID: UUID?
    /// Поворот (рад, x к y) и сдвиг: координаты комнаты → координаты квартиры.
    let turn: Double
    let shift: PlanPoint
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
    static func rooms(_ plans: [FloorPlan], focus: (room: UUID, proposal: UUID?)?) -> [StudioRoom] {
        guard !plans.isEmpty else { return [] }
        let level = plans.first { $0.id == focus?.room }?.level ?? plans[0].level ?? 0
        let floorPlans = plans.count > 1 ? plans.filter { ($0.level ?? 0) == level } : plans
        func chosen(_ plan: FloorPlan) -> UUID? {
            if plan.id == focus?.room, let id = focus?.proposal, plan.proposals.contains(where: { $0.id == id }) { return id }
            return plan.proposals.last?.id
        }
        guard floorPlans.count > 1 else {
            return floorPlans.map { StudioRoom(plan: $0, proposalID: chosen($0), turn: 0, shift: PlanPoint(x: 0, y: 0)) }
        }
        let apartment = Apartment(id: floorPlans[0].apartmentID ?? floorPlans[0].id, name: floorPlans[0].apartmentName ?? "", rooms: floorPlans)
        let laid = apartment.layout.rooms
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
        var title: String { switch self { case .inside: return "Внутри"; case .outside: return "Снаружи"; case .plan: return "План" } }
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
    @Published var mode: Mode = .inside { didSet { if mode != oldValue { modeChanged() } } }
    @Published var tool: Tool = .select { didSet { if tool != oldValue { toolChanged() } } }
    @Published var outTool: OutTool = .facade
    @Published var selection: Selection? { didSet { refreshMarkers() } }
    @Published var focus = 0 { didSet { refreshMarkers() } }
    @Published var measureKind: MeasureKind = .length { didSet { clearMeasure() } }
    @Published private(set) var measure: [SIMD3<Float>] = []
    @Published private(set) var measureText: String?
    @Published private(set) var areaRoom: Int?
    let labels = StudioLabels()
    private var dragText: String?
    @Published var evening = false { didSet { if evening != oldValue { buildRooms() } } }
    /// Солнце снаружи: час дня 21 июня (6–21).
    @Published var sunHour = 13.0 { didSet { applySun() } }
    /// Размер холста — кадр под вертикальный экран телефона (или iPad).
    /// Первый размер от SwiftUI бывает промежуточным — кадр пересчитывается при каждом новом размере экрана.
    var canvasSize: CGSize = .zero { didSet { if canvasSize != oldValue { needsFraming = true; frameIfNeeded() } } }
    private var needsFraming = true
    /// Точка, вокруг которой крутится камера (середина кадра).
    private var pivot = SCNVector3(0, 0, 0)
    @Published private(set) var canUndo = false

    let title: String
    let scene = SCNScene()
    let camera = SCNNode()
    /// Дом снаружи: свой обмер или пример.
    let twin: TwinSceneController?
    let twinIsSample: Bool
    var onSave: ((FloorPlan) -> Void)?
    weak var view: SCNView?

    private let roomsNode = SCNNode()
    private let marker = SCNNode()
    private let ambient = SCNNode()
    private let sun = SCNNode()
    private let eveningLights = SCNNode()
    private var history: [[StudioRoom]] = []
    private var dragging = false
    private var rotationBase: Double?

    init(rooms: [StudioRoom], title: String, twin: TwinSceneController?, twinIsSample: Bool, startOutside: Bool = false) {
        self.rooms = rooms
        self.title = title
        self.twin = twin
        self.twinIsSample = twinIsSample
        super.init()
        setupScene()
        buildRooms()
        frameCamera(top: false)
        applySun()
        if startOutside || rooms.isEmpty { mode = .outside }
    }

    // MARK: Сцена

    private func setupScene() {
        scene.background.contents = UIColor(red: 0.115, green: 0.12, blue: 0.135, alpha: 1)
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
        refreshMarkers()
    }

    private func roomNode(_ index: Int) -> SCNNode {
        let room = rooms[index]
        let built = Room3DBuilder.scene(plan: room.plan, proposal: room.proposal, mode: mode == .plan ? .overhead : .top)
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
        group.eulerAngles.y = -Float(room.turn)
        group.position = SCNVector3(Float(room.shift.x), 0, Float(room.shift.y))
        return group
    }

    private func rebuildRoom(_ index: Int) {
        guard rooms.indices.contains(index) else { return }
        roomsNode.childNode(withName: "room-\(index)", recursively: false)?.removeFromParentNode()
        roomsNode.addChildNode(roomNode(index))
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
        let (azimuth, elevation): (Float, Float) = top ? (0, 1.5) : (0.42, 0.95)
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
        case .inside: frameCamera(top: false, aspect: aspect)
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
    private func lookBasis(from eye: SIMD3<Float>, to target: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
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
    }

    // MARK: Режимы и инструменты

    private func modeChanged() {
        selection = nil
        clearMeasure()
        if mode != .outside { buildRooms() }
        needsFraming = true
        frameIfNeeded()
    }

    private func toolChanged() {
        clearMeasure()
        if tool != .select { selection = nil }
    }

    // MARK: Свет

    private func applyLight() {
        eveningLights.childNodes.forEach { $0.removeFromParentNode() }
        sun.light?.intensity = evening ? 0 : 650
        ambient.light?.intensity = evening ? 170 : 300
        ambient.light?.color = evening ? UIColor(red: 1, green: 0.86, blue: 0.7, alpha: 1) : UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 1)
        scene.background.contents = evening ? UIColor(red: 0.16, green: 0.17, blue: 0.2, alpha: 1) : UIColor(red: 0.115, green: 0.12, blue: 0.135, alpha: 1)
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
        if tool == .measure { measureTap(point); return }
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
        if !dragging { pushHistory(); dragging = true }
        let room = rooms[s.room]
        let moved = FurnitureEditor.move(room.furniture[s.item], to: room.toRoom(floor), walls: PlanWalls.numbered(room.plan), snap: true)
        rooms[s.room].plan.proposals[index].furniture[s.item] = moved
        if let node = roomsNode.childNode(withName: "room-\(s.room)", recursively: false)?.childNode(withName: "furniture-\(s.item)", recursively: false) {
            node.position = SCNVector3(Float(moved.x), node.position.y, Float(moved.y))
            node.eulerAngles.y = -Float(moved.rotation * .pi / 180)
        }
        dragText = String(format: "%@ · до стены %@ м".tr, moved.name.tr, Self.metres(Self.wallGap(moved, plan: room.plan)))
        refreshMarkers()
        if ended { finishDrag() }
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
        editSelected { item, room in item = FurnitureEditor.rotated(item, by: 90, walls: PlanWalls.numbered(room.plan), snap: true) }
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
    func add(_ item: DesignFurniture) {
        guard rooms.indices.contains(focus) else { return }
        pushHistory()
        let index = ensureProposal(focus)
        let placed = FurnitureEditor.placeNew(item, plan: rooms[focus].plan, furniture: rooms[focus].furniture)
        rooms[focus].plan.proposals[index].furniture.append(placed)
        let added = rooms[focus].furniture.count - 1
        commit(focus)
        tool = .select
        selection = Selection(room: focus, item: added)
        if let node = roomsNode.childNode(withName: "room-\(focus)", recursively: false)?.childNode(withName: "furniture-\(added)", recursively: false) {
            let y = node.position.y
            node.position.y = y + 1.6
            let fall = SCNAction.moveBy(x: 0, y: -1.6, z: 0, duration: 0.45)
            fall.timingMode = .easeIn
            node.runAction(.sequence([fall, .moveBy(x: 0, y: 0.06, z: 0, duration: 0.08), .moveBy(x: 0, y: -0.06, z: 0, duration: 0.1)]))
        }
    }

    /// У комнаты без дизайна — свой: предметы скана (LiDAR) становятся мебелью, которую можно двигать.
    @discardableResult private func ensureProposal(_ room: Int) -> Int {
        if let index = rooms[room].proposalIndex { return index }
        let json = #"{"title":"Мой дизайн","style":"","summary":"","roomPurpose":""}"#
        guard var blank = try? JSONDecoder().decode(DesignProposal.self, from: Data(json.utf8)) else { return 0 }
        blank.title = "Мой дизайн".tr
        blank.furniture = rooms[room].plan.objects.map { object in
            DesignFurniture(name: object.name, kind: FixtureModel.scanned(object.name), x: object.center.x, y: object.center.y,
                            width: max(0.2, object.width), depth: max(0.2, object.depth), rotation: FurnitureEditor.normalized(object.rotation * 180 / .pi),
                            height: object.height)
        }
        blank.layoutVersion = 2
        rooms[room].plan.proposals.append(blank)
        rooms[room].proposalID = blank.id
        return rooms[room].plan.proposals.count - 1
    }

    // MARK: Отделка

    func setFloor(_ floor: FinishFloor) {
        guard rooms.indices.contains(focus) else { return }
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

    func setWallPaint(_ swatch: FinishSwatch) {
        guard rooms.indices.contains(focus) else { return }
        pushHistory()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].walls.pattern = ""
        rooms[focus].plan.proposals[index].walls.material = "Краска: \(swatch.name)"
        rooms[focus].plan.proposals[index].walls.color = swatch.hex
        rooms[focus].plan.proposals[index].walls.english = "smooth matte painted walls in \(swatch.hex) colour"
        commit(focus)
    }

    func setWallPattern(_ pattern: WallFinish) {
        guard rooms.indices.contains(focus) else { return }
        pushHistory()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].walls.pattern = pattern.id
        rooms[focus].plan.proposals[index].walls.material = pattern.name
        rooms[focus].plan.proposals[index].walls.color = pattern.hex
        rooms[focus].plan.proposals[index].walls.english = pattern.english
        commit(focus)
    }

    func setCeiling(_ swatch: FinishSwatch) {
        guard rooms.indices.contains(focus) else { return }
        pushHistory()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].ceiling.material = "Потолок: \(swatch.name)"
        rooms[focus].plan.proposals[index].ceiling.color = swatch.hex
        rooms[focus].plan.proposals[index].ceiling.english = "smooth matte ceiling in \(swatch.hex) colour"
        commit(focus)
    }

    func setSkirting(_ hex: String) {
        guard rooms.indices.contains(focus) else { return }
        pushHistory()
        let index = ensureProposal(focus)
        rooms[focus].plan.proposals[index].skirting = hex
        commit(focus)
    }

    /// План комнаты поменяли в другом окне (окна и двери) — берём свежий.
    func reload(_ plan: FloorPlan) {
        guard let index = rooms.firstIndex(where: { $0.id == plan.id }) else { return }
        rooms[index].plan = plan
        if rooms[index].proposalIndex == nil { rooms[index].proposalID = plan.proposals.last?.id }
        rebuildRoom(index)
    }

    // MARK: Сохранение и «Отменить»

    private func pushHistory() {
        history.append(rooms)
        if history.count > 60 { history.removeFirst() }
        canUndo = true
    }

    /// Правка готова: комната перерисовывается и сохраняется (кнопки «Сохранить» нет — как в профессиональных студиях).
    private func commit(_ room: Int) {
        guard rooms.indices.contains(room) else { return }
        if let index = rooms[room].proposalIndex { rooms[room].plan.proposals[index].editedAt = Date() }
        rebuildRoom(room)
        onSave?(rooms[room].plan)
    }

    func undo() {
        guard let previous = history.popLast() else { return }
        let changed = rooms.indices.filter { previous.indices.contains($0) && Self.differs(previous[$0], rooms[$0]) }
        rooms = previous
        canUndo = !history.isEmpty
        if let s = selection, !(rooms.indices.contains(s.room) && rooms[s.room].furniture.indices.contains(s.item)) { selection = nil }
        for index in changed { rebuildRoom(index); onSave?(rooms[index].plan) }
        Haptics.tap()
    }

    private static func differs(_ a: StudioRoom, _ b: StudioRoom) -> Bool {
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

    /// Подписи «Диван · 2,20 × 0,95 м» и «6,50 м» — над предметом и серединой линейки, в точках экрана.
    func updateLabels() {
        guard let view, view.bounds.width > 0 else { labels.selection = nil; labels.measure = nil; return }
        if mode != .outside, let s = selection, rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) {
            let room = rooms[s.room], item = room.furniture[s.item]
            let c = room.toApartment(PlanPoint(x: item.x, y: item.y))
            let top = view.projectPoint(SCNVector3(Float(c.x), Float(item.estimatedHeight + 0.35), Float(c.y)))
            let text = dragText ?? String(format: "%@ · %@ × %@ м".tr, item.name.tr, Self.metres(item.width), Self.metres(item.depth))
            let label = ScreenLabel(text: text, point: CGPoint(x: CGFloat(top.x), y: CGFloat(top.y)))
            if labels.selection != label { labels.selection = label }
        } else if labels.selection != nil {
            labels.selection = nil
        }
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

    // MARK: Числа

    static func metres(_ value: Double, digits: Int = 2) -> String {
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
        marker.isHidden = true
        defer { marker.isHidden = false }
        return view.snapshot()
    }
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

        @MainActor @objc func rotate(_ g: UIRotationGestureRecognizer) {
            let ended = g.state == .ended || g.state == .cancelled
            studio.rotate(by: Double(g.rotation) * 180 / .pi, ended: ended)
        }

        /// Палец на выбранном предмете — двигаем; иначе крутим камеру. Два пальца поворачивают выбранный.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            MainActor.assumeIsolated { () -> Bool in
                if g is UIRotationGestureRecognizer { return studio.selection != nil && studio.tool == .select }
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
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.maximumVerticalAngle = 89
        view.defaultCameraController.minimumVerticalAngle = 8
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
        for recognizer in view.gestureRecognizers ?? [] where recognizer !== pan && recognizer is UIPanGestureRecognizer {
            recognizer.require(toFail: pan)
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}
}
