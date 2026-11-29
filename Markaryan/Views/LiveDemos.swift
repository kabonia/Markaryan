import SwiftUI
import SceneKit

// MARK: - Живые демо: квартира с дизайном (камера сама идёт по комнатам) и дом с отделкой (облёт, солнце движется).
// Онбординг, видеоинструкции и главная показывают не схему, а настоящий 3D‑рендер — как будет у человека.

/// Демо‑содержимое: та же квартира и тот же дом, что в снимках экрана CI.
enum DemoContent {
    /// Демо‑дом (онбординг, инструкции, главная, снимки): 10 × 8 м (или Г‑образный), карниз 3 м, конёк 6 м, окна на своих местах.
    static func house(lShape: Bool = false) -> HouseResult {
        var r = HouseResult()
        let t = 20.0 * Double.pi / 180
        func world(_ a: Double, _ b: Double) -> [Double] { [a * cos(t) - b * sin(t), a * sin(t) + b * cos(t)] }
        let corners = lShape ? [world(-5, -4), world(5, -4), world(5, 0), world(1, 0), world(1, 4), world(-5, 4)]
                             : [world(-5, -4), world(5, -4), world(5, 4), world(-5, 4)]
        r.footprint = HouseResult.Footprint(gableWidth: HouseMeasure(value: 8, source: "measured"), length: HouseMeasure(value: 10, source: "measured"),
                                            polygon: HouseResult.Polygon(corners: corners, shape: lShape ? "L" : "rectangle"), corners: corners, axisDeg: 20)
        r.eaveHeight = HouseMeasure(value: 3.0, source: "measured")
        var roof = HouseResult.Roof()
        roof.type = "gable"
        roof.ridgeHeight = HouseMeasure(value: 6.0, source: "measured")
        roof.pitchDeg = HouseMeasure(value: 36.9, source: "measured")
        roof.overhangEave = HouseMeasure(value: 0.5, source: "measured")
        roof.overhangGable = HouseMeasure(value: 0.4, source: "measured")
        roof.byPhoto = HouseResult.ByPhoto(facade: "штукатурка", roofTypeRu: "двускатная", covering: "металлочерепица", color: "графит")
        r.roof = roof
        r.groundY = 0
        func opening(_ kind: String, _ a: Double, _ b: Double, _ y: Double, _ w: Double, _ h: Double) -> HouseResult.Opening {
            let p = world(a, b)
            return HouseResult.Opening(kind: kind, width: w, height: h, sill: kind == "door" ? 0 : y - h / 2, area: w * h, frames: 3, source: "photo", center: [p[0], y, p[1]])
        }
        r.openings = [opening("window", -2.5, 4, 1.6, 1.4, 1.4), opening("window", 2.5, 4, 1.6, 1.4, 1.4), opening("door", 0, 4, 1.05, 1.0, 2.1),
                      opening("window", 5, 0, 1.6, 1.2, 1.4), opening("window", -2.5, -4, 1.6, 1.4, 1.4), opening("window", -5, 0, 1.6, 1.2, 1.4)]
        r.openingsSummary = HouseResult.OpeningsSummary(windows: 5, doors: 1, area: 11.3)
        r.geo = HouseResult.Geo(footprintLatLon: [[55.75, 37.62], [55.75, 37.6202], [55.7501, 37.6202], [55.7501, 37.62]])
        return r
    }

    /// Демо‑квартира с дизайном (онбординг, инструкции, снимки): гостиная, кухня и спальня с мебелью и окнами в пол.
    static func apartment() -> Apartment {
        let id = UUID(uuidString: "00000000-0000-0000-0000-0000000A9A47")!
        func seg(_ kind: PlanSegment.Kind, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> PlanSegment {
            var s = PlanSegment(kind: kind, start: PlanPoint(x: x1, y: y1), end: PlanPoint(x: x2, y: y2), height: kind == .window ? 2.3 : 2.1)
            if kind == .window { s.elevation = 0.25 }
            return s
        }
        func room(_ name: String, _ pts: [(Double, Double)], _ extra: [PlanSegment], _ json: String) -> FloorPlan {
            let points = pts.map { PlanPoint(x: $0.0, y: $0.1) }
            let walls = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % points.count], height: 2.9) }
            var plan = FloorPlan(name: name, source: .lidar, segments: walls + extra, objects: [], floorPolygon: points, ceilingHeight: 2.9, modelFilename: nil)
            if let proposal = try? JSONDecoder().decode(DesignProposal.self, from: Data(json.utf8)) { plan.proposals = [proposal] }
            plan.apartmentID = id
            plan.apartmentName = "Квартира у моря"
            return plan
        }
        let living = room("Гостиная", [(0, 0), (6.5, 0), (6.5, 5), (0, 5)],
                          [seg(.window, 0.8, 0, 5.6, 0), seg(.door, 6.5, 1.5, 6.5, 2.5), seg(.door, 1.2, 5, 2.1, 5), seg(.door, 0, 3.6, 0, 4.5)],
                          ##"{"title":"Тёплый минимализм","style":"Минимализм","roomPurpose":"Гостиная","palette":["#EDE8E0","#B89A7A","#C8644E","#2F6F6A"],"walls":{"color":"#EFEAE3"},"floor":{"color":"#B89A7A"},"ceiling":{"color":"#F7F5F2"},"furniture":[{"name":"Диван","kind":"sofa","x":3.2,"y":3.3,"width":2.6,"depth":1.0,"rotation":180},{"name":"Журнальный стол","kind":"table","x":3.2,"y":2.2,"width":1.1,"depth":0.6,"rotation":0},{"name":"Кресло","kind":"chair","x":1.2,"y":2.0,"width":0.8,"depth":0.8,"rotation":90},{"name":"ТВ","kind":"tv","x":3.2,"y":0.35,"width":1.6,"depth":0.4,"rotation":0},{"name":"Растение","kind":"plant","x":5.9,"y":0.6,"width":0.6,"depth":0.6,"rotation":0},{"name":"Торшер","kind":"floorlamp","x":5.2,"y":3.6,"width":0.4,"depth":0.4,"rotation":0}]}"##)
        let kitchen = room("Кухня", [(6.6, 0), (10.6, 0), (10.6, 5), (6.6, 5)],
                           [seg(.door, 6.6, 1.5, 6.6, 2.5), seg(.window, 7.5, 0, 9.8, 0)],
                           ##"{"title":"Кухня","style":"Минимализм","roomPurpose":"Кухня","palette":["#F1EEE9","#D9D2C7","#3A3F44","#C8644E"],"walls":{"color":"#F1EEE9"},"floor":{"color":"#D9D2C7"},"furniture":[{"name":"Кухня","kind":"kitchen","x":10.25,"y":2.5,"width":3.6,"depth":0.65,"rotation":270},{"name":"Остров","kind":"table","x":8.4,"y":2.6,"width":1.8,"depth":0.9,"rotation":90},{"name":"Стул","kind":"chair","x":7.6,"y":2.3,"width":0.45,"depth":0.45,"rotation":90},{"name":"Стул","kind":"chair","x":7.6,"y":3.0,"width":0.45,"depth":0.45,"rotation":90}]}"##)
        let bedroom = room("Спальня", [(0, 5.1), (4.5, 5.1), (4.5, 9), (0, 9)],
                           [seg(.door, 1.2, 5.1, 2.1, 5.1), seg(.window, 0.9, 9, 3.6, 9)],
                           ##"{"title":"Спальня","style":"Минимализм","roomPurpose":"Спальня","palette":["#E9E4DC","#A88B6F","#5B6B73","#C8644E"],"walls":{"color":"#E6E0D8"},"floor":{"color":"#A88B6F"},"furniture":[{"name":"Кровать","kind":"bed","x":2.5,"y":7.6,"width":1.8,"depth":2.1,"rotation":180},{"name":"Шкаф","kind":"storage","x":4.15,"y":6.6,"width":1.8,"depth":0.6,"rotation":270},{"name":"Бра","kind":"sconce","x":1.4,"y":8.9,"width":0.2,"depth":0.2,"rotation":0}]}"##)
        return Apartment(id: id, name: "Квартира у моря", rooms: [living, kitchen, bedroom])
    }

}

extension DemoContent {
    /// Ракурсы фото‑тура по квартире: в каждой комнате — от входа и глубже, с поворотом взгляда.
    static func tourPoses(_ map: WalkMap) -> [(room: Int, pose: WalkPose)] {
        map.tour().flatMap { shot in [0.2, 0.8].map { (shot.room, WalkMap.pose(shot, at: shot.duration * $0)) } }
    }
    /// Отделка демо‑дома: бежевая штукатурка, графитовая металлочерепица.
    static var houseLook: TwinLook {
        var look = TwinLook()
        look.facade = .plaster
        look.wallColor = 1
        look.covering = .metaltile
        look.roofColor = 0
        return look
    }
    /// Ракурсы дома (радианы вокруг) и «золотой час» — длинные мягкие тени.
    static let houseAngles: [Double] = [0.55, 2.35, 4.05]
    static var goldenHour: Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Moscow") ?? .current
        return c.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 18, minute: 40)) ?? Date()
    }
    @MainActor static func placeHouseCamera(_ c: TwinSceneController, angle: Double, height: Float = 0.45) {
        let d = Float(max(8, c.twin.size * 1.25))
        let r = d * 1.28
        c.cameraNode.position = SCNVector3(r * Float(cos(angle)), d * height, r * Float(sin(angle)))
        c.cameraNode.look(at: SCNVector3(0, Float(c.twin.eave * 0.55), 0))
    }
}

#if DEBUG
/// CI: кадры‑основы для фото‑демо — 6 ракурсов квартиры и 3 дома, 1600 × 1200, в Documents/demo-frames.
struct DemoFramesRoute: View {
    @State private var status = "Рендер кадров…"
    var body: some View {
        Text(status).font(.headline).padding(40).task { await render() }
    }
    private func render() async {
        guard let device = MTLCreateSystemDefaultDevice() else { status = "Нет GPU"; return }
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("demo-frames", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = CGSize(width: 1600, height: 1200)
        await Task.yield()
        let layout = DemoContent.apartment().layout
        let map = WalkMap(layout: layout)
        let stage = WalkthroughStage(map: map, bodies: layout.wallBodies(), scannedVariant: false)
        stage.camera.camera?.fieldOfView = 74
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.camera
        for (i, item) in DemoContent.tourPoses(map).enumerated() {
            stage.activate(room: item.room)
            stage.place(item.pose)
            let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
            try? image.pngData()?.write(to: folder.appendingPathComponent("apt-\(i).png"))
            status = "Квартира: \(i + 1)"
            await Task.yield()
        }
        if let twin = HouseTwin.from(DemoContent.house()) {
            let c = TwinSceneController(twin: twin, look: DemoContent.houseLook, stateKey: "demo-frames")
            c.setSun(DemoContent.goldenHour)
            let houseRenderer = SCNRenderer(device: device, options: nil)
            houseRenderer.scene = c.scene
            houseRenderer.pointOfView = c.cameraNode
            for (i, angle) in DemoContent.houseAngles.enumerated() {
                DemoContent.placeHouseCamera(c, angle: angle)
                let image = houseRenderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
                try? image.pngData()?.write(to: folder.appendingPathComponent("house-\(i).png"))
                status = "Дом: \(i + 1)"
                await Task.yield()
            }
        }
        try? Data("ok".utf8).write(to: folder.appendingPathComponent("done"))
        status = "Готово"
    }
}
#endif

/// SceneKit без жестов — для живых демо.
struct LiveSceneView: UIViewRepresentable {
    let scene: SCNScene
    let camera: SCNNode
    var playing = true
    var antialias: SCNAntialiasingMode = .multisampling2X
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = scene
        view.pointOfView = camera
        view.antialiasingMode = antialias
        view.preferredFramesPerSecond = 30
        view.isPlaying = playing
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) { view.isPlaying = playing }
}

// MARK: Квартира с дизайном

@MainActor final class LiveWalkDemoModel: ObservableObject {
    let map: WalkMap
    let bodies: [WallBody]
    let shots: [WalkShot]
    let poseState = WalkPoseState()
    @Published private(set) var stage: WalkthroughStage?
    @Published private(set) var room: Int?
    @Published private(set) var dark = 1.0
    @Published private(set) var playing = false
    private var ticker: FrameTicker?
    private var time = 0.0

    init() {
        let layout = DemoContent.apartment().layout
        map = WalkMap(layout: layout)
        bodies = layout.wallBodies()
        shots = map.tour()
        if let first = shots.first { poseState.pose = first.from }
    }

    func start() async {
        if stage == nil {
            await Task.yield()
            let built = WalkthroughStage(map: map, bodies: bodies, scannedVariant: false)
            built.place(poseState.pose)
            built.activate(room: shots.first?.room)
            stage = built
        }
        playing = true
        if ticker == nil { ticker = FrameTicker { [weak self] dt in self?.step(dt) } }
        ticker?.start()
    }

    func stop() { ticker?.stop(); playing = false }

    func restartTour() { time = 0 }

    private func step(_ dt: Double) {
        guard let stage, !shots.isEmpty else { return }
        time += dt
        if time > WalkMap.duration(shots) { time = 0 }
        guard let frame = WalkMap.tourFrame(shots, at: time) else { return }
        poseState.pose = frame.pose
        stage.place(frame.pose)
        let current = shots[frame.shot].room
        if current != room { room = current; stage.activate(room: current) }
        if abs(frame.dark - dark) > 0.02 || (frame.dark == 0 && dark != 0) { dark = frame.dark }
    }
}

/// Живая квартира: настоящий 3D с дизайном, камера идёт по комнатам, мини‑карта в углу.
struct LiveWalkDemo: View {
    var showMap = true
    var paused = false
    /// Сменился — тур начинается сначала (с первой комнаты).
    var restart = false
    @StateObject private var model = LiveWalkDemoModel()

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let stage = model.stage {
                LiveSceneView(scene: stage.scene, camera: stage.camera, playing: model.playing)
                    .transition(.opacity)
            }
            Color.black.opacity(model.dark).allowsHitTesting(false)
            if showMap, model.stage != nil {
                WalkMiniMapView(map: model.map, state: model.poseState, current: model.room)
                    .frame(width: 92, height: 92 * mapAspect)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                    .padding(10)
            }
        }
        .task { if !paused { await model.start() } }
        .onChange(of: paused) { _, value in if value { model.stop() } else { Task { await model.start() } } }
        .onChange(of: restart) { _, _ in model.restartTour() }
        .onDisappear { model.stop() }
        .accessibilityHidden(true)
    }

    private var mapAspect: CGFloat {
        let b = model.map.bounds
        return min(1.2, max(0.55, CGFloat(max(0.5, b.maxY - b.minY) / max(0.5, b.maxX - b.minX))))
    }
}

// MARK: Дом с отделкой

@MainActor final class LiveTwinDemoModel: ObservableObject {
    @Published private(set) var controller: TwinSceneController?
    @Published private(set) var playing = false
    private var ticker: FrameTicker?
    private var angle = 0.6
    private var clock = 0.0
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Moscow") ?? .current
        return c
    }()

    func start() {
        if controller == nil, let twin = HouseTwin.from(DemoContent.house()) {
            controller = TwinSceneController(twin: twin, look: DemoContent.houseLook, stateKey: "demo")
        }
        playing = true
        if ticker == nil { ticker = FrameTicker { [weak self] dt in self?.step(dt) } }
        ticker?.start()
    }

    func stop() { ticker?.stop(); playing = false }

    private func step(_ dt: Double) {
        guard let c = controller else { return }
        angle += dt * 0.16
        clock += dt
        // Облёт по кругу, чуть сверху.
        let d = Float(max(8, c.twin.size * 1.25))
        let r = d * 1.3, h = d * 0.5
        c.cameraNode.position = SCNVector3(r * Float(cos(angle)), h, r * Float(sin(angle)))
        c.cameraNode.look(at: SCNVector3(0, Float(c.twin.eave * 0.55), 0))
        // Солнце идёт по небу с 14:00 до 19:00 летнего дня — тени живые.
        let minutes = 14 * 60 + (clock.truncatingRemainder(dividingBy: 40) / 40) * 300
        if let date = calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: Int(minutes) / 60, minute: Int(minutes) % 60)) {
            c.setSun(date)
        }
    }
}

/// Живой цифровой двойник: дом с отделкой, камера облетает, солнце и тени двигаются.
struct LiveTwinDemo: View {
    var paused = false
    @StateObject private var model = LiveTwinDemoModel()
    var body: some View {
        ZStack {
            Color.black
            if let c = model.controller {
                LiveSceneView(scene: c.scene, camera: c.cameraNode, playing: model.playing, antialias: .multisampling4X)
                    .transition(.opacity)
            }
        }
        .task { if !paused { model.start() } }
        .onChange(of: paused) { _, value in if value { model.stop() } else { model.start() } }
        .onDisappear { model.stop() }
        .accessibilityHidden(true)
    }
}

/// Картинка видеоинструкции: для дизайна, прогулки и обмера дома — живой 3D, для остального — анимация.
struct IntroVisual: View {
    let intro: FeatureIntro
    var paused = false
    var body: some View {
        switch intro {
        case .walkthrough, .design, .roomScan, .roomMaterials, .apartment:
            DemoApartmentVisual(showMap: true, paused: paused)
        case .houseScan, .houseResult:
            DemoHouseVisual(paused: paused)
        default:
            FeatureScene(kind: intro.scene, paused: paused)
        }
    }
}
