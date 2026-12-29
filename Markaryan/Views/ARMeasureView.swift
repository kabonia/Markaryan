import SwiftUI
import ARKit
import RealityKit
import AVFoundation
import Combine
import simd

enum ARMode: String, CaseIterable, Identifiable {
    case distance = "Длина", area = "Площадь", preview = "Макет"
    var id: String { rawValue }
}
/// Площадь чего: пол — углами по кругу, стена — два нижних угла и верх.
enum ARSurface: Hashable { case floor, wall }

/// Рулетку открыли ради одного размера («Размеры по фото» просит померить высоту): «Записать» отдаёт его и закрывает камеру.
struct RulerAsk {
    /// Уже переведено: «Высота».
    let title: String
    let take: (Double) -> Void
    /// Просьба живёт минуту: рулетка тогда не открылась (нет доступа к камере) — следующий раз её открывают уже за другим.
    private let asked = Date()

    init(title: String, take: @escaping (Double) -> Void) {
        self.title = title
        self.take = take
    }

    /// Ставит экран перед открытием, рулетка забирает один раз.
    @MainActor static var next: RulerAsk?

    @MainActor static func claim() -> RulerAsk? {
        defer { next = nil }
        return next.flatMap { Date().timeIntervalSince($0.asked) < 60 ? $0 : nil }
    }
}

/// То, что рисуется поверх камеры и меняется десятки раз в секунду: линии замеров, крестик у угла, краска на стене. Отдельно от
/// модели — иначе с каждым кадром перерисовывались бы и кнопки.
@MainActor final class RulerOverlay: ObservableObject {
    struct Magnet: Equatable {
        enum Kind { case corner, edge, point }
        var kind: Kind
        var point: CGPoint
        /// Русский ключ.
        var title: String { kind == .corner ? "к углу" : kind == .edge ? "к краю" : "к точке" }
    }

    @Published private(set) var lines: [PhotoMarks.Line] = []
    @Published private(set) var fills: [MarksOverlay.Fill] = []
    @Published private(set) var magnet: Magnet?
    /// Длина до крестика, пока вторая точка не поставлена.
    @Published private(set) var live: Double?

    func show(_ lines: [PhotoMarks.Line], _ fills: [MarksOverlay.Fill]) {
        if lines != self.lines { self.lines = lines }
        if fills != self.fills { self.fills = fills }
    }

    func stick(_ magnet: Magnet?) { if magnet != self.magnet { self.magnet = magnet } }
    func measure(_ length: Double?) { if length != live { live = length } }
}

/// С чем открыли рулетку: длина, площадь или новая комната («Скан комнаты» на обычном iPhone, «Обвести пол камерой»).
enum RulerStart: Equatable {
    case length, area, room

    /// Ставит навигатор перед открытием, экран забирает один раз.
    @MainActor static var next: RulerStart = .length
}

enum ARPreviewKind: String, CaseIterable, Identifiable {
    case slab = "Плита", walls = "Стены", roof = "Крыша", window = "Окно", door = "Дверь", septic = "Септик"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .slab: return "square.3.layers.3d"
        case .walls: return "square.split.2x2"
        case .roof: return "house"
        case .window: return "macwindow"
        case .door: return "door.left.hand.open"
        case .septic: return "cylinder"
        }
    }
}
enum ARBlueprintPreset: CaseIterable, Identifiable {
    case slab, walls, roof, window, door, septic
    var id: String { title }
    var title: String { switch self { case .slab: return "Плита 8 × 10 м"; case .walls: return "Коробка 8 × 10 м"; case .roof: return "Кровля 8 × 10 м"; case .window: return "Окно 1,5 × 1,4 м"; case .door: return "Дверь 0,9 × 2,1 м"; case .septic: return "Септик 2 × 2 м" } }
    var kind: ARPreviewKind { switch self { case .slab: return .slab; case .walls: return .walls; case .roof: return .roof; case .window: return .window; case .door: return .door; case .septic: return .septic } }
    var dimensions: (String, String, String) { switch self { case .slab: return ("10", "8", "0,25"); case .walls: return ("10", "8", "3"); case .roof: return ("10", "8", "2,4"); case .window: return ("1,5", "0,18", "1,4"); case .door: return ("0,9", "0,08", "2,1"); case .septic: return ("2", "2", "2") } }
}
@MainActor final class ARMeasureModel: NSObject, ObservableObject, ARSessionDelegate {
    @Published var mode: ARMode = .distance { didSet { if mode != oldValue { tune() } } }
    @Published var previewKind: ARPreviewKind = .slab
    @Published var surface: ARSurface = .floor { didSet { if surface != oldValue { tune() } } }
    /// Что мешает прямо сейчас: камера ещё не готова или точка не подошла. nil — экран говорит, что делать дальше. Русский ключ.
    @Published var problem: String? = "Медленно наведите камеру на освещённую поверхность"
    /// Камера остановилась с ошибкой: внизу — «Заново», а не кнопки точек.
    @Published private(set) var failed = false
    /// Прежнее место не находится дольше восьми секунд — в шапке появляется «Начать заново».
    @Published private(set) var isLost = false
    /// Выбирают кадр для «Фото с размерами»: точек сейчас не ставят.
    @Published var framing = false
    /// Открыт лист результата: окон на стене не ищем, иначе в листе и на камере они разойдутся.
    var isReading = false
    /// Макет поставлен на площадке.
    @Published private(set) var placed = false
    @Published var points: [SIMD3<Float>] = []
    @Published var ready = false
    @Published var permission = false
    @Published var denied = false
    @Published var lengthText = "3"
    @Published var widthText = "2"
    @Published var heightText = "0,2"
    /// Замеры подряд: следующий не стирает прежние, и все попадают на одно фото.
    @Published private(set) var kept: [RulerMark] = []
    /// Подпись текущего замера: «Ниша под шкаф».
    @Published private(set) var title = ""
    /// Окна и двери измеренной стены: найденные самим iPhone и отмеченные крестиком.
    @Published private(set) var gaps: [WallGap] = []
    /// Человек отмечает окно двумя углами.
    @Published private(set) var gapping = false
    @Published private var gapCorner: SIMD2<Double>?
    let overlay = RulerOverlay()
    var arView: ARView?
    private var readinessTimer: AnyCancellable?
    private var drawTimer: AnyCancellable?
    private var hold = SnapHold()
    /// Точка прежнего замера, к которой прилипли: её место в комнате известно точно.
    private var stuck: SIMD3<Float>?
    private var lastGapLook = Date.distantPast
    private var findingGaps = false
    private var removedGaps: [WallGap] = []
    /// Номер текущего замера: подписали ещё раз — запись в комнате заменится, а не появится вторая.
    private var markID = UUID()
    private var search: Task<Void, Never>?
    private var anchors: [AnchorEntity] = []
    private var previewAnchor: AnchorEntity?
    private var trackingNormal = false
    private var floorY: Float?
    /// Отказ («точки слишком близко») виден несколько секунд, потом снова — что делать.
    private var refusal: Task<Void, Never>?
    var supported: Bool { ARWorldTrackingConfiguration.isSupported }
    var distance: Double {
        guard points.count == 2 else { return 0 }
        return MeasurementGeometry.distance(points[0], points[1])
    }
    var area: Double { surface == .wall ? (wall?.area ?? 0) : MeasurementGeometry.floorArea(points) }
    var perimeter: Double { points.indices.reduce(0) { $0 + MeasurementGeometry.distance(points[$1], points[($1 + 1) % points.count]) } }
    var wall: WallCapture.Size? { WallCapture.size(points) }
    /// Замер по двум точкам, который сейчас на экране.
    var current: RulerMark? {
        guard mode == .distance, points.count == 2 else { return nil }
        return RulerMark(id: markID, a: points[0], b: points[1], length: distance, title: title)
    }
    /// Все замеры длины, по порядку.
    var marks: [RulerMark] { kept + (current.map { [$0] } ?? []) }
    /// Те, что стоят на своих местах в комнате: они и попадут на фото.
    var placedMarks: [RulerMark] { marks.filter(\.isPlaced) }
    /// Есть что терять: после звонка камера ищет прежнее место, а не начинает заново.
    private var remembers: Bool { !points.isEmpty || !kept.isEmpty || placed }
    /// Стена за вычетом окон и дверей.
    var paintArea: Double { max(0, area - gaps.reduce(0) { $0 + $1.area }) }
    var waitsGapCorner: Bool { gapCorner != nil }
    /// Результат уже есть: длина по двум точкам, пол — по трём углам, стена — два угла и верх, макет поставлен.
    var measured: Bool {
        switch mode {
        case .distance: return points.count == 2
        case .area: return surface == .wall ? wall != nil : points.count >= 3 && area > 0
        case .preview: return placed
        }
    }
    /// Opens the camera immediately if access was granted earlier (no extra tap on every launch).
    func checkExistingAccess() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: permission = true; denied = false
        case .denied, .restricted: denied = true
        default: denied = false
        }
    }
    func requestAccess() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: permission = true
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video) { granted in Task { @MainActor in self.permission = granted; self.denied = !granted } }
        default: denied = true
        }
    }
    func start(_ view: ARView) {
        arView = view
        view.session.delegate = self
        failed = false
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        watchCentre()
    }
    /// Стену меряют с датчиком глубины: он сам узнаёт на ней окна и двери.
    private var config: ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        if mode == .area, surface == .wall, ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        }
        return config
    }
    /// Сменили, что меряем: датчик нужен только стене.
    private func tune() {
        guard readinessTimer != nil, let arView else { return }
        arView.session.run(config)
    }
    /// Вернулись с проверки комнаты: камера снова идёт, углы на своих местах.
    func resume() {
        guard readinessTimer == nil, !failed, let arView else { return }
        arView.session.run(config)
        watchCentre()
    }
    private func watchCentre() {
        readinessTimer?.cancel()
        // Check the centre point ~8 times per second instead of on every camera frame (60 fps):
        // less CPU and heat, the reticle still feels instant.
        readinessTimer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        // Линии замеров стоят на своих местах, пока телефон двигается: 30 раз в секунду хватает.
        drawTimer?.cancel()
        drawTimer = Timer.publish(every: 1 / 30, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.draw() }
        }
    }
    func stop() {
        readinessTimer?.cancel()
        readinessTimer = nil
        drawTimer?.cancel()
        drawTimer = nil
        seek(false)
        arView?.session.pause()
    }

    // MARK: Прилипает к углу и краю

    /// Как далеко точка вправе уйти от крестика, точек экрана.
    private static let reach: CGFloat = 30

    /// Восемь раз в секунду: есть ли угол или край рядом с крестиком, найдена ли поверхность и сколько уже до крестика.
    private func look() {
        guard let view = arView else { return }
        guard !framing else {
            overlay.stick(nil)
            overlay.measure(nil)
            return
        }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        stick(near: center, in: view)
        let hit = centerHit()
        if ready != (hit != nil) { ready = hit != nil }
        if mode == .distance, points.count == 1, let hit { overlay.measure(MeasurementGeometry.distance(points[0], hit)) } else { overlay.measure(nil) }
        if mode == .area, surface == .wall, points.count == 3, !isReading, !findingGaps, Date().timeIntervalSince(lastGapLook) > 1 {
            lastGapLook = Date()
            findGaps()
        }
    }

    private func stick(near center: CGPoint, in view: ARView) {
        stuck = nil
        guard trackingNormal, mode != .preview, let frame = view.session.currentFrame else {
            hold.drop()
            overlay.stick(nil)
            return
        }
        // Конец прежнего замера: следующий часто начинают с него же.
        if mode == .distance {
            let ends = kept.filter(\.isPlaced).flatMap { [$0.a, $0.b] } + (points.count == 1 ? [] : points)
            let near = ends.compactMap { end -> (SIMD3<Float>, CGPoint, CGFloat)? in
                guard let at = place(end, frame, view) else { return nil }
                return (end, at, hypot(at.x - center.x, at.y - center.y))
            }.min { $0.2 < $1.2 }
            if let near, near.2 < Self.reach, points.first != near.0 {
                stuck = near.0
                if overlay.magnet?.kind != .point { Haptics.selection() }
                overlay.stick(.init(kind: .point, point: near.1))
                return
            }
        }
        if hold.take(edge(near: center, in: view, frame)) { Haptics.selection() }
        overlay.stick(hold.held.map { .init(kind: $0.kind == .corner ? .corner : .edge, point: CGPoint(x: $0.x, y: $0.y)) })
    }

    /// Угол или край в кадре рядом с крестиком — уже в точках экрана.
    private func edge(near center: CGPoint, in view: ARView, _ frame: ARFrame) -> EdgeSnap? {
        let size = view.bounds.size
        guard size.width > 1, size.height > 1 else { return nil }
        let orientation = view.window?.windowScene?.interfaceOrientation ?? .portrait
        let toView = frame.displayTransform(for: orientation, viewportSize: size), toImage = toView.inverted()
        let buffer = frame.capturedImage
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        // Первая плоскость кадра — яркость, цвет для краёв не нужен.
        let w = CVPixelBufferGetWidthOfPlane(buffer, 0), h = CVPixelBufferGetHeightOfPlane(buffer, 0), row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        guard w > 200, h > 200, row >= w, let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let at = CGPoint(x: center.x / size.width, y: center.y / size.height).applying(toImage)
        // Сколько точек экрана в одном пикселе кадра.
        let next = CGPoint(x: at.x + 1 / CGFloat(w), y: at.y).applying(toView), here = at.applying(toView)
        let unit = hypot((next.x - here.x) * size.width, (next.y - here.y) * size.height)
        guard unit > 0.01, unit.isFinite else { return nil }
        let side = 96, step = max(1, Int((130 / CGFloat(side) / unit).rounded()))
        let left = Int((at.x * CGFloat(w)).rounded()) - side * step / 2, top = Int((at.y * CGFloat(h)).rounded()) - side * step / 2
        guard left >= 0, top >= 0, left + side * step <= w, top + side * step <= h else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side {
            let line = base.advanced(by: (top + y * step) * row + left)
            for x in 0..<side { pixels[y * side + x] = line.load(fromByteOffset: x * step, as: UInt8.self) }
        }
        guard let found = EdgeFinder.find(pixels, width: side, height: side, reach: Double(Self.reach / unit / CGFloat(step))) else { return nil }
        let image = CGPoint(x: (CGFloat(left) + found.x * CGFloat(step)) / CGFloat(w), y: (CGFloat(top) + found.y * CGFloat(step)) / CGFloat(h))
        let shown = image.applying(toView)
        return EdgeSnap(kind: found.kind, x: Double(shown.x * size.width), y: Double(shown.y * size.height))
    }

    /// Где точка комнаты на экране; nil — за спиной.
    private func place(_ point: SIMD3<Float>, _ frame: ARFrame, _ view: ARView) -> CGPoint? {
        let camera = LidarScanModel.flat(frame.camera.transform)
        guard FrontClip.line(point, point, camera: camera) != nil else { return nil }
        return screen(point, frame, view)
    }

    private func screen(_ point: SIMD3<Float>, _ frame: ARFrame, _ view: ARView) -> CGPoint {
        frame.camera.projectPoint(point, orientation: view.window?.windowScene?.interfaceOrientation ?? .portrait, viewportSize: view.bounds.size)
    }

    // MARK: Линии и краска поверх камеры

    private struct WallFrame {
        let origin: SIMD3<Float>
        let along: SIMD3<Float>
        let normal: SIMD3<Float>
        let length: Double

        func point(_ x: Double, _ y: Double) -> SIMD3<Float> { origin + along * Float(x) + SIMD3(0, Float(y), 0) }
        func place(_ p: SIMD3<Float>) -> SIMD2<Double> { SIMD2(Double(simd_dot(p - origin, along)), Double(p.y - origin.y)) }
    }

    private var wallFrame: WallFrame? {
        guard mode == .area, surface == .wall, points.count >= 2, let normal = WallCapture.normal(points[0], points[1]) else { return nil }
        let flat = SIMD3<Float>(points[1].x - points[0].x, 0, points[1].z - points[0].z), length = simd_length(flat)
        guard length > 0.05 else { return nil }
        return WallFrame(origin: points[0], along: flat / length, normal: normal, length: Double(length))
    }

    private func draw() {
        guard let view = arView, let frame = view.session.currentFrame, !(marks.isEmpty && points.isEmpty) else { overlay.show([], []); return }
        let made = drawing(frame, view, aiming: !framing)
        overlay.show(made.lines, made.fills)
    }

    /// Линии и краска для этого кадра: на экран и на фото — одни и те же.
    private func drawing(_ frame: ARFrame, _ view: ARView, aiming: Bool = true) -> (lines: [PhotoMarks.Line], fills: [MarksOverlay.Fill]) {
        let camera = LidarScanModel.flat(frame.camera.transform)
        var lines: [PhotoMarks.Line] = [], fills: [MarksOverlay.Fill] = []
        func line(_ id: UUID, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ text: String) {
            guard let cut = FrontClip.line(a, b, camera: camera) else { return }
            lines.append(PhotoMarks.Line(id: id, a: screen(cut.0, frame, view), b: screen(cut.1, frame, view), text: text))
        }
        for mark in placedMarks { line(mark.id, mark.a, mark.b, Self.caption(mark)) }
        if aiming, mode == .distance, points.count == 1, let hit = centerHit() {
            line(markID, points[0], hit, Units.length(MeasurementGeometry.distance(points[0], hit)))
        }
        if mode == .area, surface == .floor, points.count >= 2 {
            let closed = points.count >= 3
            for index in points.indices where closed || index + 1 < points.count {
                let a = points[index], b = points[(index + 1) % points.count]
                line(Self.sideID(index), a, b, Units.length(MeasurementGeometry.distance(a, b)))
            }
        }
        if let wall = wallFrame {
            let top: Double
            if points.count == 3 { top = Double(points[2].y - (points[0].y + points[1].y) / 2) } else { top = aiming && !gapping ? Double((centerHit()?.y ?? points[0].y) - points[0].y) : 0 }
            func quad(_ gap: WallGap, isGap: Bool, text: String = "") {
                let corners = [wall.point(gap.x, gap.y), wall.point(gap.x + gap.width, gap.y), wall.point(gap.x + gap.width, gap.y + gap.height), wall.point(gap.x, gap.y + gap.height)]
                let ahead = FrontClip.polygon(corners, camera: camera)
                if ahead.count >= 3 { fills.append(MarksOverlay.Fill(corners: ahead.map { screen($0, frame, view) }, isGap: isGap, text: text)) }
            }
            if top > 0.3 {
                for piece in WallGaps.pieces(gaps, length: wall.length, height: top) { quad(piece, isGap: false) }
                for gap in gaps where !gap.isLoose { quad(gap, isGap: true, text: "−" + Units.area(gap.area)) }
                line(Self.sideID(0), wall.point(0, 0), wall.point(wall.length, 0), Units.length(wall.length))
                line(Self.sideID(1), wall.point(wall.length, 0), wall.point(wall.length, top), Units.length(top))
            }
            // Окно, которое сейчас отмечают: от первого угла до крестика.
            if aiming, gapping, let first = gapCorner, let hit = centerHit() {
                let second = wall.place(hit)
                quad(Self.gap(first, second), isGap: true)
            }
        }
        return (lines, fills)
    }

    private static let sides = (0..<24).map { _ in UUID() }
    private static func sideID(_ index: Int) -> UUID { sides[index % sides.count] }

    static func caption(_ mark: RulerMark) -> String { mark.title.isEmpty ? Units.length(mark.length) : mark.title + " · " + Units.length(mark.length) }

    /// Снимок и всё, что на нём отмечено; `missing` — сколько размеров осталось за краем кадра.
    func picture(_ completion: @escaping (UIImage?, _ missing: Int, _ total: Int) -> Void) {
        guard let view = arView, let frame = view.session.currentFrame else { completion(nil, 0, 0); return }
        let made = drawing(frame, view, aiming: false), size = view.bounds.size
        // Крестика и панелей на снимке нет — только комната; линии — отдельно, те же, что на экране.
        view.snapshot(saveToHDR: false) { image in
            Task { @MainActor in
                guard let image else { completion(nil, 0, 0); return }
                let missing = PhotoMarks.place(made.lines, in: size) { _ in CGSize(width: 60, height: 24) }.missing.count
                completion(MarksPicture.make(image, size: size, lines: made.lines, fills: made.fills), missing, made.lines.count)
            }
        }
    }

    // MARK: Окна на стене

    /// Окна и двери, которые узнал сам iPhone: плоскостями и, если есть датчик глубины, его сеткой.
    private func findGaps() {
        guard let wall = wallFrame, let height = self.wall?.height, let frame = arView?.session.currentFrame else { return }
        var found: [WallGap] = []
        for case let plane as ARPlaneAnchor in frame.anchors where plane.alignment == .vertical {
            let door: Bool
            switch plane.classification {
            case .window: door = false
            case .door: door = true
            default: continue
            }
            let extent = plane.planeExtent, turn = extent.rotationOnYAxis, c = cos(turn), s = sin(turn)
            let corners: [SIMD3<Float>] = [(-1, -1), (1, -1), (1, 1), (-1, 1)].map { (x: Float, z: Float) in
                let lx = x * extent.width / 2, lz = z * extent.height / 2
                let local = SIMD4<Float>(plane.center.x + lx * c + lz * s, plane.center.y, plane.center.z - lx * s + lz * c, 1)
                let world = plane.transform * local
                return SIMD3(world.x, world.y, world.z)
            }
            // Окно этой стены, а не той, что напротив.
            guard corners.allSatisfy({ abs(simd_dot($0 - wall.origin, wall.normal)) < 0.35 }) else { continue }
            let flat = corners.map { wall.place($0) }
            let xs = flat.map(\.x), ys = flat.map(\.y)
            guard let left = xs.min(), let right = xs.max(), let low = ys.min(), let high = ys.max() else { continue }
            found.append(WallGap(door: door, x: left, y: door ? 0 : low, width: right - left, height: door ? high : high - low, found: true))
        }
        let meshes = HouseBuildBox(value: frame.anchors.compactMap { $0 as? ARMeshAnchor })
        guard !meshes.value.isEmpty else { apply(found, wall.length, height); return }
        let origin = wall.origin, along = wall.along, normal = wall.normal, length = wall.length
        let planes = found
        findingGaps = true
        Task { [weak self] in
            let seen = await Task.detached(priority: .userInitiated) { () -> [WallGap] in
                var glass: [SIMD2<Double>] = [], doors: [SIMD2<Double>] = []
                for anchor in meshes.value {
                    let chunk = LidarScanModel.chunk(anchor)
                    for face in chunk.classes.indices where chunk.classes[face] == 6 || chunk.classes[face] == 7 {
                        guard chunk.faces.count > face * 3 + 2 else { break }
                        var middle = SIMD3<Float>(0, 0, 0)
                        for corner in 0..<3 { middle += chunk.vertices[Int(chunk.faces[face * 3 + corner])] }
                        let world = LidarMesher.apply(chunk.transform, middle / 3) - origin
                        guard abs(simd_dot(world, normal)) < 0.35 else { continue }
                        let point = SIMD2(Double(simd_dot(world, along)), Double(world.y))
                        if chunk.classes[face] == 6 { glass.append(point) } else { doors.append(point) }
                    }
                }
                return WallGaps.found(glass, door: false, length: length, height: height) + WallGaps.found(doors, door: true, length: length, height: height)
            }.value
            self?.findingGaps = false
            self?.apply(planes + seen, length, height)
        }
    }

    private func apply(_ found: [WallGap], _ length: Double, _ height: Double) {
        // Стену уже перемерили или убрали: найденное — не о ней.
        guard !isReading, points.count == 3, let wall, abs(wall.length - length) < 0.001 else { return }
        let fresh = found.filter { gap in !removedGaps.contains { WallGaps.shared($0, gap) > 0.3 * min($0.area, gap.area) } }
        let merged = WallGaps.merged(gaps.filter { !$0.found } + gaps.filter(\.found) + fresh, length: length, height: height)
        guard merged.count != gaps.count || zip(merged, gaps).contains(where: { abs($0.area - $1.area) > 0.05 }) else { return }
        if merged.count > gaps.count { Haptics.success() }
        gaps = merged
    }

    /// «Окно»: дальше крестиком отмечают два его угла.
    func startGap() { gapping = true; gapCorner = nil }
    func stopGap() { gapping = false; gapCorner = nil }

    private func addGapCorner() {
        guard let wall = wallFrame, let height = self.wall?.height, let hit = centerHit() else { refuse("Наведите крестик на угол окна"); return }
        let point = wall.place(hit)
        guard let first = gapCorner else { gapCorner = point; Haptics.tap(); return }
        guard let gap = WallGaps.trimmed(Self.gap(first, point), length: wall.length, height: height) else { refuse("Это слишком маленькое окно — наведите на противоположный угол"); return }
        gaps = WallGaps.merged([gap] + gaps, length: wall.length, height: height)
        stopGap()
        Haptics.success()
    }

    private static func gap(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> WallGap {
        let low = min(a.y, b.y), high = max(a.y, b.y)
        // От пола и выше полутора метров — это дверь.
        return WallGap(door: low < 0.15 && high > 1.6, x: min(a.x, b.x), y: low, width: abs(a.x - b.x), height: high - low)
    }

    /// В списке результата окно убрали или поправили.
    func setGaps(_ list: [WallGap]) {
        removedGaps += gaps.filter { gap in gap.found && !list.contains { $0.id == gap.id } }
        gaps = list
    }

    // MARK: Подпись и следующий замер

    func setTitle(_ text: String) {
        if points.count == 2, mode == .distance { title = text } else if !kept.isEmpty { kept[kept.count - 1].title = text }
    }

    /// Следующий замер: этот остаётся на экране.
    func keep() {
        guard let current else { return }
        kept.append(current)
        points.removeAll()
        title = ""
        markID = UUID()
    }

    /// Камера остановилась и включается заново: отсчёт другой, прежние размеры остаются только числами.
    func restart() {
        reset()
        for index in kept.indices { kept[index].isPlaced = false }
        if let arView { start(arView) }
    }
    func apply(_ preset: ARBlueprintPreset) { previewKind = preset.kind; let values = preset.dimensions; lengthText = values.0; widthText = values.1; heightText = values.2 }
    func snapshot(_ completion: @escaping (UIImage?) -> Void) { arView?.snapshot(saveToHDR: false) { image in Task { @MainActor in completion(image) } } }

    /// Точка под крестиком, а если рядом угол или край — на нём. Крестик стоит в центре картинки, и луч идёт из того же центра.
    func centerHit() -> SIMD3<Float>? {
        guard trackingNormal, let view = arView else { return nil }
        if let stuck { return stuck }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY), aim = overlay.magnet?.point ?? center
        if mode == .area {
            // Верх стены и её окна — луч до плоскости стены: на гладкой стене под потолком камера сама точек не находит.
            if surface == .wall, points.count >= 2, let normal = WallCapture.normal(points[0], points[1]) {
                guard let ray = view.ray(through: aim) else { return nil }
                return WallCapture.hit(from: ray.origin, along: ray.direction, plane: points[0], normal: normal)
            }
            // Пол уже найден по первому углу — остальные углы на нём же, даже если камера ещё не «дорисовала» пол до стены.
            if let y = floorY {
                guard let ray = view.ray(through: aim) else { return nil }
                return WallCapture.hit(from: ray.origin, along: ray.direction, plane: SIMD3(0, y, 0), normal: SIMD3(0, 1, 0))
            }
        }
        let alignment: ARRaycastQuery.TargetAlignment = mode == .distance ? .any : .horizontal
        let found = view.raycast(from: center, allowing: .existingPlaneGeometry, alignment: alignment).first
            // Длина на гладкой стене: найденной плоскости ещё нет — берём ту, что камера прикидывает.
            ?? (mode == .distance ? view.raycast(from: center, allowing: .estimatedPlane, alignment: .any).first : nil)
        guard let transform = found?.worldTransform else { return nil }
        let position = SIMD3<Float>(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
        // Угол или край — на той же поверхности, что под крестиком: сам по себе край мог бы «провалиться» в дальнюю комнату за дверью.
        if overlay.magnet != nil, let ray = view.ray(through: aim) {
            let normal = SIMD3<Float>(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z)
            if let near = WallCapture.hit(from: ray.origin, along: ray.direction, plane: position, normal: normal), simd_distance(near, position) < 0.6 { return near }
        }
        return position
    }
    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let normal: Bool
        let message: String?
        switch camera.trackingState {
        case .normal: normal = true; message = nil
        case .limited(.excessiveMotion): normal = false; message = "Двигайте iPhone медленнее"
        case .limited(.insufficientFeatures): normal = false; message = "Мало ориентиров: включите свет или наведите на что‑нибудь с рисунком"
        case .limited(.relocalizing): normal = false; message = "Наведите камеру туда, где уже отмечали, — продолжим с того же места"
        default: normal = false; message = "Осмотритесь камерой вокруг — она ищет пол и стены"
        }
        let seeks: Bool
        if case .limited(.relocalizing) = camera.trackingState { seeks = true } else { seeks = false }
        Task { @MainActor in
            self.trackingNormal = normal
            self.problem = message
            if !normal { self.ready = false }
            self.seek(seeks)
        }
    }
    private func seek(_ on: Bool) {
        search?.cancel()
        search = nil
        if isLost { isLost = false }
        guard on else { return }
        search = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.isLost = true }
        }
    }
    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in self.ready = false; self.trackingNormal = false }
    }
    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor in if !self.remembers, self.readinessTimer != nil, let view = self.arView { self.start(view) } }
    }
    /// Позвонили или свернули приложение: точки остаются, камера ищет прежнее место.
    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool {
        Thread.isMainThread ? MainActor.assumeIsolated { remembers } : true
    }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.problem = String(format: "Камера недоступна: %@. Нажмите «Заново».".tr, message)
            self.ready = false; self.trackingNormal = false; self.failed = true
        }
    }
    func reset() {
        anchors.forEach { $0.removeFromParent() }; anchors.removeAll(); previewAnchor?.removeFromParent(); previewAnchor = nil; points.removeAll(); floorY = nil; placed = false
        title = ""
        markID = UUID()
        framing = false
        gaps = []
        removedGaps = []
        stopGap()
    }
    /// Начать всё сначала: и прежние замеры.
    func resetAll() { reset(); kept = [] }
    /// «Начать заново»: если камера ищет прежнее место, искать ей больше нечего.
    func startOver() {
        resetAll()
        if !trackingNormal, let arView { start(arView) }
    }
    func undo() {
        if gapping { if gapCorner != nil { gapCorner = nil } else { stopGap() }; return }
        // Отмеченное последним окно — раньше самой стены.
        if mode == .area, surface == .wall, points.count == 3, let index = gaps.firstIndex(where: { !$0.found }) { gaps.remove(at: index); return }
        // Прежний замер возвращается целиком: его можно поправить.
        if points.isEmpty, mode == .distance, let last = kept.popLast() {
            if last.isPlaced { (points, title, markID) = ([last.a, last.b], last.title, last.id) }
            return
        }
        guard !points.isEmpty else { return }
        points.removeLast()
        title = ""
        markID = UUID()
        gaps = []
        removedGaps = []
        if points.isEmpty { floorY = nil }
        if trackingNormal { problem = nil }
        redraw()
    }
    /// Почему не вышло — текстом и толчком, на несколько секунд.
    func refuse(_ text: String) {
        problem = text
        Haptics.warning()
        refusal?.cancel()
        refusal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, self?.problem == text { self?.problem = nil }
        }
    }
    func addPoint() {
        if gapping { addGapCorner(); return }
        guard var hit = centerHit() else { refuse("Сначала найдите поверхность: крестик должен стать жёлтым"); return }
        if mode == .preview { placePreview(at: hit); return }
        if mode == .distance && points.count == 2 { keep() }
        let limit = mode == .area && surface == .wall ? 3 : 24
        guard points.count < limit else { refuse("До 24 углов в одной комнате"); return }
        if mode == .area, !(surface == .wall && points.count == 2) {
            if floorY == nil { floorY = hit.y }
            hit.y = floorY ?? hit.y
        }
        if points.contains(where: { simd_distance($0, hit) < 0.02 }) { refuse("Здесь точка уже есть — наведите на следующий угол"); return }
        if mode == .area, surface == .floor, wouldIntersect(hit) { refuse("Стены пересекаются. Обходите углы по порядку, вдоль стен"); return }
        if mode == .area, surface == .wall, points.count == 2, WallCapture.size(points + [hit]) == nil { refuse("Верх стены выше: ведите крестик к потолку"); return }
        problem = nil
        points.append(hit); redraw()
        Haptics.tap()
    }
    /// Последняя линия к новому углу пересекает уже отмеченные стены. Замыкающую линию не считаем: следующие углы её уберут.
    func wouldIntersect(_ point: SIMD3<Float>) -> Bool {
        guard points.count >= 3 else { return false }
        return MeasurementGeometry.crosses(points, to: point)
    }
    func redraw() {
        anchors.forEach { $0.removeFromParent() }; anchors.removeAll()
        // Длина и стена рисуются поверх камеры вместе с размерами (`MarksOverlay`), в сцене — только пол.
        guard let view = arView, mode == .area else { return }
        let material = SimpleMaterial(color: Brand.markFill, isMetallic: false)
        for (index, point) in points.enumerated() {
            let anchor = AnchorEntity(world: point)
            anchor.addChild(ModelEntity(mesh: .generateSphere(radius: 0.014), materials: [material]))
            view.scene.addAnchor(anchor); anchors.append(anchor)
            if index > 0, !(surface == .wall && mode == .area && index == 2) { line(points[index-1], point) }
        }
        guard mode == .area, points.count == 3 || surface == .floor, points.count > 2, let last = points.last else { return }
        if surface == .floor { line(last, points[0]); return }
        // Стена — рамкой: два нижних угла и та же пара наверху.
        let rise = SIMD3<Float>(0, last.y - points[0].y, 0)
        line(points[0], points[0] + rise); line(points[1], points[1] + rise); line(points[0] + rise, points[1] + rise)
    }
    func line(_ start: SIMD3<Float>, _ end: SIMD3<Float>) {
        guard let view = arView else { return }
        let delta = end - start, length = simd_length(delta)
        guard length > 0 else { return }
        let anchor = AnchorEntity(world: (start + end) / 2)
        let line = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.007, length, 0.007)), materials: [SimpleMaterial(color: Brand.markFill, isMetallic: false)])
        line.orientation = simd_quatf(from: SIMD3<Float>(0,1,0), to: simd_normalize(delta))
        anchor.addChild(line); view.scene.addAnchor(anchor); anchors.append(anchor)
    }
    func placePreview(at hit: SIMD3<Float>) {
        guard let length = CalculationEngine.parse(lengthText), let width = CalculationEngine.parse(widthText), let height = CalculationEngine.parse(heightText), (0.05...30).contains(length), (0.05...30).contains(width), (0.02...10).contains(height), let view = arView else {
            refuse("Размеры: длина и ширина 0,05–30 м, высота 0,02–10 м"); return
        }
        previewAnchor?.removeFromParent()
        let previewLength = Float(length), previewWidth = Float(width), previewHeight = Float(height)
        let anchor = AnchorEntity(world: hit)

        switch previewKind {
        case .slab:
            break
        case .walls:
            addWalls(to: anchor, width: previewWidth, length: previewLength, height: previewHeight)
        case .roof:
            addRoof(to: anchor, width: previewWidth, length: previewLength, height: previewHeight)
        case .window:
            // У окна и двери «длина» — это ширина проёма, «ширина» — толщина.
            addWindow(to: anchor, width: previewLength, height: previewHeight)
        case .door:
            addDoor(to: anchor, width: previewLength, height: previewHeight)
        case .septic:
            addSeptic(to: anchor, diameter: previewWidth, height: previewHeight)
        }
        if previewKind != .slab {
            finishPreview(anchor)
            return
        }

        // Construction preview: a gravel base, concrete slab, rebar grid and a high-contrast perimeter.
        // The materials are deliberately matte so the object stays legible under changing outdoor light.
        let base = ModelEntity(
            mesh: .generateBox(size: SIMD3<Float>(previewWidth + 0.12, 0.025, previewLength + 0.12)),
            materials: [material(color: UIColor(red: 0.26, green: 0.28, blue: 0.26, alpha: 1), roughness: 1)]
        )
        base.position.y = 0.0125
        anchor.addChild(base)

        let slab = ModelEntity(
            mesh: .generateBox(size: SIMD3<Float>(previewWidth, previewHeight, previewLength)),
            materials: [material(color: UIColor(red: 0.52, green: 0.54, blue: 0.52, alpha: 1), roughness: 0.92)]
        )
        slab.position.y = previewHeight / 2 + 0.025
        anchor.addChild(slab)

        let edgeMaterial = material(color: Brand.markFill, roughness: 0.58)
        let topY = previewHeight + 0.04
        let edgeThickness: Float = 0.018
        for (position, size) in [
            (SIMD3<Float>(0, topY, -previewLength / 2), SIMD3<Float>(previewWidth, edgeThickness, edgeThickness)),
            (SIMD3<Float>(0, topY, previewLength / 2), SIMD3<Float>(previewWidth, edgeThickness, edgeThickness)),
            (SIMD3<Float>(-previewWidth / 2, topY, 0), SIMD3<Float>(edgeThickness, edgeThickness, previewLength)),
            (SIMD3<Float>(previewWidth / 2, topY, 0), SIMD3<Float>(edgeThickness, edgeThickness, previewLength))
        ] {
            let edge = ModelEntity(mesh: .generateBox(size: size), materials: [edgeMaterial])
            edge.position = position
            anchor.addChild(edge)
        }

        let rebarMaterial = material(color: UIColor(red: 0.16, green: 0.2, blue: 0.19, alpha: 0.88), roughness: 0.52)
        let spacing: Float = max(0.18, min(0.35, max(previewWidth, previewLength) / 12))
        let barLength = max(Float(0), previewLength - 0.08)
        let barWidth = max(Float(0), previewWidth - 0.08)
        stride(from: -previewWidth / 2 + spacing, through: previewWidth / 2 - spacing, by: spacing).forEach { x in
            let bar = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.009, 0.009, barLength)), materials: [rebarMaterial])
            bar.position = [x, topY + 0.025, 0]
            anchor.addChild(bar)
        }
        stride(from: -previewLength / 2 + spacing, through: previewLength / 2 - spacing, by: spacing).forEach { z in
            let bar = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(barWidth, 0.009, 0.009)), materials: [rebarMaterial])
            bar.position = [0, topY + 0.04, z]
            anchor.addChild(bar)
        }

        finishPreview(anchor)
    }

    private func finishPreview(_ anchor: AnchorEntity) {
        arView?.scene.addAnchor(anchor)
        previewAnchor = anchor
        placed = true
        Haptics.success()
    }

    private func addWalls(to anchor: AnchorEntity, width: Float, length: Float, height: Float) {
        let wall: Float = min(0.25, max(0.08, min(width, length) / 20))
        let concrete = material(color: UIColor(red: 0.62, green: 0.61, blue: 0.57, alpha: 0.82), roughness: 0.9)
        for (position, size) in [
            (SIMD3<Float>(0, height / 2, -length / 2 + wall / 2), SIMD3<Float>(width, height, wall)),
            (SIMD3<Float>(0, height / 2, length / 2 - wall / 2), SIMD3<Float>(width, height, wall)),
            (SIMD3<Float>(-width / 2 + wall / 2, height / 2, 0), SIMD3<Float>(wall, height, length)),
            (SIMD3<Float>(width / 2 - wall / 2, height / 2, 0), SIMD3<Float>(wall, height, length))
        ] {
            let entity = ModelEntity(mesh: .generateBox(size: size), materials: [concrete])
            entity.position = position
            anchor.addChild(entity)
        }
        // Shallow block joints sit clearly in front of the wall plane, avoiding coplanar flicker.
        let joint = material(color: UIColor(red: 0.31, green: 0.30, blue: 0.27, alpha: 1), roughness: 1)
        let frontZ = -length / 2 - 0.012
        let row: Float = 0.22
        stride(from: row, through: height - row / 2, by: row).forEach { y in
            let seam = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(max(0.08, width - 0.08), 0.012, 0.016)), materials: [joint])
            seam.position = [0, y, frontZ]
            anchor.addChild(seam)
        }
        stride(from: -width / 2 + 0.3, through: width / 2 - 0.15, by: 0.6).forEach { x in
            let seam = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.012, height - 0.08, 0.016)), materials: [joint])
            seam.position = [x, height / 2, frontZ]
            anchor.addChild(seam)
        }
    }

    private func addRoof(to anchor: AnchorEntity, width: Float, length: Float, height: Float) {
        let rise = max(0.25, height)
        let halfRun = width / 2
        let slopeLength = sqrt(halfRun * halfRun + rise * rise)
        let roof = material(color: UIColor(red: 0.18, green: 0.22, blue: 0.24, alpha: 0.9), roughness: 0.72)
        let angle = atan2(rise, halfRun)
        for side: Float in [-1, 1] {
            let panel = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(slopeLength, 0.07, length)), materials: [roof])
            panel.position = SIMD3<Float>(side * halfRun / 2, rise / 2, 0)
            panel.orientation = simd_quatf(angle: -side * angle, axis: SIMD3<Float>(0, 0, 1))
            let seamMaterial = material(color: UIColor(red: 0.09, green: 0.12, blue: 0.14, alpha: 1), roughness: 0.62)
            stride(from: -slopeLength / 2 + 0.22, through: slopeLength / 2 - 0.15, by: 0.32).forEach { x in
                let seam = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.024, 0.024, max(0.1, length - 0.05))), materials: [seamMaterial])
                seam.position = [x, 0.05, 0]
                panel.addChild(seam)
            }
            anchor.addChild(panel)
        }
    }

    private func addWindow(to anchor: AnchorEntity, width: Float, height: Float) {
        let frame = material(color: UIColor(red: 0.1, green: 0.12, blue: 0.13, alpha: 0.95), roughness: 0.45)
        let glass = material(color: UIColor(red: 0.22, green: 0.53, blue: 0.65, alpha: 1), roughness: 0.16, metallic: 0.12)
        let depth: Float = 0.06, edge: Float = min(0.1, max(0.035, min(width, height) / 12))
        let pane = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(width, height, depth / 2)), materials: [glass])
        pane.position.y = height / 2
        anchor.addChild(pane)
        for (position, size) in [
            (SIMD3<Float>(0, height, 0), SIMD3<Float>(width + edge, edge, depth)),
            (SIMD3<Float>(0, 0, 0), SIMD3<Float>(width + edge, edge, depth)),
            (SIMD3<Float>(-width / 2, height / 2, 0), SIMD3<Float>(edge, height, depth)),
            (SIMD3<Float>(width / 2, height / 2, 0), SIMD3<Float>(edge, height, depth))
        ] {
            let entity = ModelEntity(mesh: .generateBox(size: size), materials: [frame]); entity.position = position; anchor.addChild(entity)
        }
    }

    private func addDoor(to anchor: AnchorEntity, width: Float, height: Float) {
        let frame = material(color: UIColor(red: 0.11, green: 0.09, blue: 0.07, alpha: 0.95), roughness: 0.68)
        let wood = material(color: UIColor(red: 0.49, green: 0.27, blue: 0.13, alpha: 0.92), roughness: 0.78)
        let depth: Float = 0.08, edge: Float = min(0.1, max(0.04, min(width, height) / 14))
        let panel = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(width, height, depth)), materials: [wood]); panel.position.y = height / 2; anchor.addChild(panel)
        let panelDetail = material(color: UIColor(red: 0.29, green: 0.15, blue: 0.07, alpha: 1), roughness: 0.84)
        for y in [height * 0.26, height * 0.5, height * 0.74] {
            let rail = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(max(0.08, width - 0.15), 0.025, 0.02)), materials: [panelDetail])
            rail.position = [0, y, depth / 2 + 0.014]
            anchor.addChild(rail)
        }
        for (position, size) in [
            (SIMD3<Float>(-width / 2, height / 2, 0), SIMD3<Float>(edge, height + edge, depth * 1.3)),
            (SIMD3<Float>(width / 2, height / 2, 0), SIMD3<Float>(edge, height + edge, depth * 1.3)),
            (SIMD3<Float>(0, height, 0), SIMD3<Float>(width + edge, edge, depth * 1.3))
        ] {
            let entity = ModelEntity(mesh: .generateBox(size: size), materials: [frame]); entity.position = position; anchor.addChild(entity)
        }
    }

    private func addSeptic(to anchor: AnchorEntity, diameter: Float, height: Float) {
        let side = max(0.16, diameter)
        let body = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(side, height, side)), materials: [material(color: UIColor(red: 0.42, green: 0.44, blue: 0.47, alpha: 0.9), roughness: 0.76)])
        body.position.y = height / 2
        anchor.addChild(body)
        let bandMaterial = material(color: UIColor(red: 0.20, green: 0.21, blue: 0.23, alpha: 1), roughness: 0.86)
        for y in [height * 0.22, height * 0.5, height * 0.78] {
            let band = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(side + 0.012, 0.035, side + 0.012)), materials: [bandMaterial])
            band.position = [0, y, 0]
            anchor.addChild(band)
        }
        let hatch = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(side * 0.45, 0.04, side * 0.45)), materials: [material(color: Brand.markFill, roughness: 0.55)])
        hatch.position.y = height + 0.02
        anchor.addChild(hatch)
    }

    private func material(color: UIColor, roughness: Float, metallic: Float = 0) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor.tint = color
        material.roughness = PhysicallyBasedMaterial.Roughness(floatLiteral: roughness)
        material.metallic = PhysicallyBasedMaterial.Metallic(floatLiteral: metallic)
        return material
    }
}
struct ARCameraView: UIViewRepresentable {
    let model: ARMeasureModel
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        model.start(view); return view
    }
    func updateUIView(_ uiView: ARView, context: Context) {}
    static func dismantleUIView(_ uiView: ARView, coordinator: ()) { uiView.session.pause() }
}
/// «Рулетка»: длина, площадь пола и стены, макет постройки в натуральную величину — и обмер комнаты по углам пола.
/// Внизу во время съёмки только узкая полоса: крестик и угол комнаты под ним видны всегда. Что делать с результатом — после «Готово».
struct ARMeasureView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @StateObject private var model = ARMeasureModel()
    /// Открыли, чтобы снять комнату: только углы пола, а «Готово» ведёт к проверке комнаты.
    @State private var forRoom = false
    @State private var started = false
    /// Какую комнату снимаем заново; nil — новая.
    @State private var retaking: UUID?
    /// «?» — памятка (экран без навигационной панели: кнопка «?» модификатора тут не видна).
    @State private var showHelp = false
    @State private var result: RulerResult?
    /// Комната по углам: проверка перед сохранением — поверх камеры, «Назад» возвращает к углам.
    @State private var draft: FloorPlan?
    /// Обвели, но не сохранили (iOS закрыла приложение): предложить вернуть.
    @State private var lost: RoomScanDraft?
    /// Комната сохранена, рулетка закрывается: камеру больше не включаем.
    @State private var leaving = false
    @State private var showSizes = false
    @State private var confirmClose = false
    /// Другой режим при отмеченных точках: сначала спросить.
    @State private var confirmReset = false
    /// Снимок AR для «Отправить»: лист открывается по самому снимку — не пустым, если снимок ещё не дошёл до экрана.
    @State private var snapshot: SnapshotShare?
    private struct SnapshotShare: Identifiable { let id = UUID(); let image: UIImage }
    /// Все размеры на одном фото: посмотреть, отправить мастеру, положить в комнату.
    @State private var photo: RulerPhoto?
    /// Ответ на сказанное: «Записано в «Спальню»», «Войдёт, останется 4 см». Уже переведено, на несколько секунд.
    @State private var said: String?
    @State private var saidCount = 0
    /// Открыли ради одного размера: «Записать» вернёт его туда, откуда пришли.
    @State private var ask: RulerAsk?
    /// Комната снята: четыре картинки «что дальше» вместо голого плана.
    @State private var ready: UUID?
    /// Для снимков экрана: полоса и крестик поверх ровного фона — в симуляторе камеры нет.
    private let shot: [SIMD3<Float>]?
    private var cameraOn: Bool { shot != nil || (model.supported && model.permission) }

    init(shot: [SIMD3<Float>]? = nil) { self.shot = shot }

    /// Название — то же слово, что на плитке, с которой пришли.
    private var title: String {
        guard forRoom else { return model.mode == .area ? "Площадь" : "Рулетка" }
        return RoomScanView.lidarAvailable ? "Обвести пол камерой" : "Скан комнаты"
    }

    var body: some View {
        ZStack {
            if let ready {
                RoomReadyView(rooms: [ready]) { place in
                    dismiss()
                    RoomReadyView.open(room: ready, apartment: nil, then: place, store: store)
                }
                .transition(.opacity)
            } else if cameraOn {
                Color.black.ignoresSafeArea()
                if shot == nil {
                    ARCameraView(model: model).ignoresSafeArea().hidesAssistantOrb()
                } else {
                    Theme.rgb(0x8C8A84).ignoresSafeArea().hidesAssistantOrb()
                }
                RulerOverlayView(overlay: model.overlay).ignoresSafeArea()
                if !model.framing { CameraReticle(ready: model.ready) }
                hud
            } else {
                introPage
            }
        }
        .onAppear { begin(); model.resume() }
        // Доступ к камере включили в «Настройках», а приложение осталось открытым.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in if !model.permission { model.checkExistingAccess() } }
        .onDisappear { model.stop(); RoomRetaking.shared.stop() }
        // Углы набраны: ссылка и голос их не закроют.
        .holdsScreen(!model.points.isEmpty || !model.kept.isEmpty || draft != nil)
        .helperScreen(title)
        // Шапка своя, одной строкой: системная полоса ставила над ней вторую «?».
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showHelp) { FeatureIntroSheet(intro: .ar) }
        .sheet(isPresented: $showSizes) { sizesSheet }
        .sheet(item: $result) { item in
            RulerResultSheet(result: item, saveRoom: saveRoom, transfer: transfer, snapshot: startFraming, again: startAgain, gapsChanged: { model.setGaps($0) })
        }
        .onChange(of: result?.id) { _, open in model.isReading = open != nil }
        .sheet(item: $photo) { shot in RulerPhotoSheet(photo: shot) { photo = nil; startFraming() } }
        .sheet(item: $snapshot) { shot in ActivityShareSheet(items: [BrandGraphics.watermarked(shot.image)]) }
        .fullScreenCover(item: $draft, onDismiss: { if !leaving { model.resume() } }) { plan in
            RoomFinishView(plan: plan, retaking: retaking, back: { draft = nil }, keepDraft: { RoomScanDraft(plan: $0, floorY: 0, retaking: retaking).save(object, floor: true) }) { saved in open(saved) }
        }
        .confirmationDialog("Закрыть? Отмеченные точки не сохранятся.", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Закрыть", role: .destructive) {
                if forRoom { RoomScanDraft.clear(object, floor: true) }
                dismiss()
            }
            Button("Остаться", role: .cancel) {}
        }
        .confirmationDialog(lostTitle, isPresented: Binding(get: { lost != nil }, set: { if !$0 { lost = nil } }), titleVisibility: .visible, presenting: lost) { room in
            Button("Вернуть снятую комнату") {
                retaking = room.retaking
                model.stop()
                draft = room.plan
            }
            Button("Не надо", role: .destructive) { UndoCenter.shared.deleted("Снятая комната убрана".tr, files: [RoomScanDraft.trash(object, floor: true)]) {} }
        } message: { _ in Text("Снята, но не сохранена") }
        .confirmationDialog("Начать заново? Отмеченные точки сотрутся.", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Начать заново", role: .destructive) { model.startOver() }
            Button("Остаться", role: .cancel) {}
        }
    }

    private func begin() {
        guard !started else { return }
        started = true
        let start = RulerStart.next
        RulerStart.next = .length
        forRoom = start == .room
        retaking = forRoom ? RoomRetaking.shared.take() : nil
        if start != .length { model.mode = .area }
        ask = RulerAsk.claim()
        if let shot {
            model.points = shot
            model.ready = true
            return
        }
        model.checkExistingAccess()
        guard forRoom, let saved = RoomScanDraft.load(object, floor: true) else { return }
        // Вопрос — когда рулетка уже открылась.
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(600)); if model.points.isEmpty { lost = saved } }
    }

    private var object: UUID { store.activeProjectID ?? AppStore.looseWorkID }

    private var lostTitle: String {
        guard let plan = lost?.plan else { return "" }
        return (plan.name.isEmpty ? "Комната" : plan.name).tr + " · " + Units.area(plan.area)
    }

    private func close() {
        if model.points.isEmpty, model.kept.isEmpty { dismiss() } else { confirmClose = true }
    }

    // MARK: Поверх камеры

    private var hud: some View {
        VStack(spacing: 10) {
            topBar
            // Смена режима стирает точки — пока они есть, переключателя нет.
            if !forRoom, ask == nil, model.points.isEmpty, model.kept.isEmpty, !model.placed { modePicker }
            if let said {
                ScanCoachPill(text: said, icon: "text.bubble").padding(.horizontal, 12).transition(.opacity)
            } else {
                ScanCoachPill(text: model.problem ?? instruction, icon: model.problem != nil ? "exclamationmark" : (model.ready ? "scope" : "viewfinder"))
                    .padding(.horizontal, 12)
            }
            Spacer(minLength: 0)
            strip
        }
        .padding(.top, 8)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.mode)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.points.count)
    }

    /// Одна строка: крестик, название, фонарик, «?» и «Начать заново». Не помещаются все (узкий экран, крупный шрифт) — «?»
    /// уступает место: памятка нужна до первых углов.
    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            topRow(help: true)
            topRow(help: !canRestart)
        }
        .padding(.horizontal, 12)
    }

    /// Углов уже два и больше или прежнее место не находится: «Начать заново» — с вопросом.
    private var canRestart: Bool { !model.framing && (model.mode == .area && model.points.count >= 2 || !model.kept.isEmpty || model.isLost) }

    private func topRow(help: Bool) -> some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { close() }
            Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene)
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 14).frame(minHeight: 48)
                .glassSurface(in: MaketPlate(), tone: .dark)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            TorchButton()
            if help { CircleGlassButton("questionmark", label: "Как пользоваться", tone: .dark) { showHelp = true } }
            if canRestart { CircleGlassButton("arrow.counterclockwise", label: "Начать заново", tone: .dark) { confirmReset = true } }
        }
    }

    private var modePicker: some View {
        VStack(spacing: 6) {
            MaketSegments(selection: $model.mode, items: [(.distance, "Длина", nil), (.area, "Площадь", nil), (.preview, "Макет", nil)], fill: true)
            if model.mode == .area {
                MaketSegments(selection: $model.surface, items: [(.floor, "Пол", nil), (.wall, "Стена", nil)], fill: true)
            }
        }
        .padding(.horizontal, 12)
        .readableWidth(600)
    }

    /// Что сделать сейчас. Русский ключ.
    private var instruction: String {
        if model.framing { return "Отойдите, чтобы в кадр вошли все размеры" }
        guard model.ready else { return "Наведите крестик на пол или стену и медленно ведите iPhone — он станет жёлтым" }
        let count = model.points.count
        switch (model.mode, model.surface) {
        case (.distance, _):
            if count == 0 { return model.kept.isEmpty ? "Наведите крестик на начало — к углу и краю он прилипнет сам" : "Следующий размер: наведите на начало" }
            return count == 1 ? "Теперь — на конец" : (ask == nil ? "Размер готов — меряйте дальше, все останутся на фото" : "Размер готов")
        case (.area, .floor):
            if count == 0 { return "Наведите крестик в угол пола и отметьте его" }
            return count < 3 ? "Следующий угол — по кругу, вдоль стены" : "Отметьте все углы по кругу, потом — «Готово»"
        case (.area, .wall):
            if model.gapping { return model.waitsGapCorner ? "Теперь — противоположный угол окна" : "Наведите крестик на угол окна" }
            if count == 3 { return model.gaps.isEmpty ? "Стена закрашена. Есть окно или дверь — вычтите" : "Окна вычтены — краска посчитана" }
            return count == 0 ? "Наведите крестик в нижний левый угол стены" : (count == 1 ? "Теперь — в нижний правый угол" : "Теперь — на верх стены, под потолок")
        case (.preview, _):
            return model.placed ? "Макет на месте: обойдите его вокруг" : "Наведите крестик туда, где он будет стоять"
        }
    }

    // MARK: Узкая полоса внизу

    private var strip: some View {
        CameraStrip {
            if model.failed {
                PrimaryButton(title: "Заново", icon: "arrow.counterclockwise") { model.restart() }
            } else if model.framing {
                HStack(spacing: 8) {
                    CameraStripButton(symbol: "xmark", title: "Отмена") { model.framing = false }
                    PrimaryButton(title: "Снять", icon: "camera") { takePhoto() }
                }
            } else if model.mode == .preview { previewControls } else {
                if !readout.isEmpty { readoutLine }
                measureControls
            }
        }
    }

    private var readout: String {
        switch model.mode {
        case .distance: return model.points.count == 2 ? "≈ " + Units.length(model.distance) : ""
        case .area:
            if model.wall != nil, model.surface == .wall { return "≈ " + Units.area(model.paintArea) }
            if model.surface == .wall { return model.points.count >= 2 ? "≈ " + Units.length(MeasurementGeometry.distance(model.points[0], model.points[1])) : "" }
            return model.points.count >= 3 ? "≈ " + Units.area(model.area) : ""
        case .preview: return ""
        }
    }

    private var readoutLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(readout).maketFont(28, .semibold, relativeTo: .title, digits: true).tracking(-0.6).foregroundStyle(Theme.onScene)
                .contentTransition(.numericText())
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: readout)
            Spacer(minLength: 0)
            if !readoutNote.isEmpty {
                Text(verbatim: readoutNote).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene.opacity(0.8))
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    /// Рядом с числом: сколько углов, что вычли, как назвали и сколько размеров уже на фото. Уже переведено.
    private var readoutNote: String {
        switch (model.mode, model.surface) {
        case (.area, .floor): return String(format: "Углов: %d".tr, model.points.count)
        case (.area, .wall):
            guard model.points.count == 3 else { return "" }
            return model.gaps.isEmpty ? "под краску".tr : String(format: "под краску, без окон %@".tr, Units.area(model.gaps.reduce(0) { $0 + $1.area }))
        case (.distance, _):
            if !model.title.isEmpty { return model.title }
            return model.kept.isEmpty ? "" : String(format: "На фото: %lld".tr, model.placedMarks.count)
        default: return ""
        }
    }

    private var measureControls: some View {
        HStack(spacing: 8) {
            if model.points.isEmpty, model.kept.isEmpty, model.mode == .distance {
                // Отменять нечего — на этом месте дорога к «Уровню».
                CameraStripButton(symbol: "level.fill", title: "Уровень") { AppNavigator.shared.open(.bubbleLevel) }
            } else {
                CameraStripButton(symbol: "arrow.uturn.backward", title: "Отменить", enabled: !model.points.isEmpty || !model.kept.isEmpty) { model.undo() }
                    .accessibilityLabel(Text((model.mode == .area && model.surface == .floor ? "Отменить угол" : "Отменить точку").tr))
            }
            if model.gapping {
                Button { model.addPoint() } label: { MaketButtonFace(title: "Отметить угол", icon: "plus") }
                    .buttonStyle(PressScaleStyle(scale: 0.98)).disabled(!model.ready)
            } else if model.measured, model.mode == .distance, let ask {
                PrimaryButton(title: String(format: "Записать: %@".tr, ask.title), icon: "checkmark") { give(ask) }
            } else if model.measured, model.mode == .distance {
                RulerVoiceButton(hear: hear, problem: { tell($0) })
                PrimaryButton(title: "Ещё размер", icon: "plus") { model.keep() }
                CameraStripButton(symbol: "checkmark", title: "Готово") { finish() }
            } else if model.measured, model.surface == .wall {
                PrimaryButton(title: "Готово", icon: "checkmark") { finish() }
                CameraStripButton(symbol: "macwindow", title: "Окно") { model.startGap() }
            } else {
                // Рядом ещё две кнопки: на узком экране слово важнее значка.
                Button { mark() } label: {
                    MaketButtonFace(title: pointTitle, icon: model.mode == .area && model.surface == .floor ? nil : "plus")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(!model.ready)
                if model.mode == .area, model.surface == .floor {
                    CameraStripButton(symbol: "checkmark", title: "Готово", enabled: model.measured) { finish() }
                } else if model.mode == .distance, !model.kept.isEmpty, model.points.isEmpty {
                    CameraStripButton(symbol: "checkmark", title: "Готово") { finish() }
                }
            }
        }
    }

    private var pointTitle: String { model.mode == .area ? (model.surface == .wall && model.points.count == 2 ? "Отметить верх" : "Отметить угол") : "Отметить точку" }

    private func mark() {
        let before = model.points.count
        model.addPoint()
        // Стена закрашена — видно, что посчитано; окна iPhone вычтет сам или их отметят.
        if model.mode == .area, model.surface == .wall, model.measured, before == 2 { Haptics.success() }
    }

    // MARK: Голосом

    /// Слышим подпись замера, комнату и вопрос «влезет ли».
    private func hear(_ text: String) {
        guard let mark = model.marks.last else { return }
        let rooms = RoomTasks.Rooms(store.floorPlans.map { (id: $0.id, name: $0.name.tr) })
        switch RulerWords.hear(text, length: mark.length, imperial: Units.imperial, isRoom: { !rooms.named(in: $0).isEmpty }) {
        case .title(let title):
            model.setTitle(title)
            let named = rooms.named(in: text), only = store.floorPlans.count == 1 ? store.floorPlans.first?.id : nil
            let size = Units.length(mark.length)
            if let room = named.count == 1 ? named.first : only, let plan = store.floorPlans.first(where: { $0.id == room }) {
                var signed = mark
                signed.title = title
                store.noteSizes([signed], room: room)
                answer(String(format: "%@: %@. Записала в «%@»".tr, title, size, plan.name.tr))
            } else {
                answer(title + ": " + size)
            }
        case .fits(let item, _, let spare):
            let what = item.isEmpty ? "" : item.prefix(1).uppercased() + item.dropFirst() + ". "
            let left = Units.length(abs(spare))
            // Камера ошибается на пару сантиметров — впритык говорим прямо.
            if abs(spare) < 0.03 { answer(what + "Впритык: проверьте обычной рулеткой".tr) }
            else { answer(what + String(format: (spare > 0 ? "Войдёт, останется %@" : "Не войдёт, не хватает %@").tr, left)) }
        case .nothing: tell("Скажите, что меряете: «ниша под шкаф, в спальню»".tr)
        }
    }

    private func answer(_ text: String) {
        Haptics.success()
        tell(text)
        Task { await HumanVoice.shared.sayOffline(text) }
    }

    private func tell(_ text: String) {
        saidCount += 1
        let own = saidCount
        withAnimation(.snappy) { said = text }
        UIAccessibility.post(notification: .announcement, argument: text)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if own == saidCount { withAnimation(.snappy) { said = nil } }
        }
    }

    /// Размер — туда, откуда его попросили.
    private func give(_ ask: RulerAsk) {
        let length = model.distance
        Haptics.success()
        model.resetAll()
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            ask.take(length)
        }
    }

    private func finish() {
        switch model.mode {
        case .distance:
            guard let last = model.marks.last else { return }
            result = RulerResult(kind: .length(last.length), marks: model.marks)
        case .area:
            if model.surface == .wall {
                if let wall = model.wall { result = RulerResult(kind: .wall(wall), gaps: model.gaps) }
            } else if MeasurementGeometry.selfIntersects(model.points) {
                model.refuse("Последняя стена пересекает другие. Отметьте недостающий угол или отмените лишний")
            } else if forRoom {
                saveRoom()
            } else {
                result = RulerResult(kind: .floor(area: model.area, perimeter: model.perimeter))
            }
        case .preview: break
        }
    }

    // MARK: Макет постройки

    private var previewSizes: String { model.lengthText + " × " + model.widthText + " × " + model.heightText + " " + "м".tr }

    @ViewBuilder private var previewControls: some View {
        if model.placed {
            HStack(spacing: 8) {
                CameraStripButton(symbol: "arrow.uturn.backward", title: "Убрать") { model.reset() }
                PrimaryButton(title: "Снимок с размерами", icon: "camera") { takeSnapshot() }
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ARPreviewKind.allCases) { kind in
                        GlassChip(kind.rawValue, icon: kind.icon, selected: model.previewKind == kind) { choose(kind) }
                    }
                }
            }
            HStack(spacing: 8) {
                CameraStripButton(symbol: "ruler", title: "Размеры") { showSizes = true }
                PrimaryButton(title: "Поставить макет", icon: model.previewKind.icon) { model.addPoint() }.disabled(!model.ready)
            }
            Text(verbatim: previewSizes).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.onScene.opacity(0.85))
        }
    }

    /// Другой предмет — сразу с его обычными размерами: плита 0,25 м высотой не должна стать дверью 0,25 м.
    private func choose(_ kind: ARPreviewKind) {
        guard model.previewKind != kind else { return }
        if let preset = ARBlueprintPreset.allCases.first(where: { $0.kind == kind }) { model.apply(preset) } else { model.previewKind = kind }
    }

    private var sizesSheet: some View {
        NavigationStack {
            MaketForm {
                Section {
                    dimension(model.previewKind == .window || model.previewKind == .door ? "Ширина, м" : "Длина, м", $model.lengthText)
                    dimension(model.previewKind == .window || model.previewKind == .door ? "Толщина, м" : "Ширина, м", $model.widthText)
                    dimension("Высота, м", $model.heightText)
                } header: { Text(model.previewKind.rawValue.tr) } footer: {
                    Text(previewSizesValid ? "Макет показывает место и размер, это не чертёж." : "Длина и ширина — от 0,05 до 30 м, высота — от 0,02 до 10 м.")
                }
                Section("Типовые размеры") {
                    ForEach(ARBlueprintPreset.allCases) { preset in
                        Button { model.apply(preset); showSizes = false } label: {
                            Label(preset.title.tr, systemImage: preset.kind.icon).foregroundStyle(Theme.ink).frame(minHeight: 44)
                        }
                    }
                }
            }
            .pageTitle("Размеры макета")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { showSizes = false }.disabled(!previewSizesValid) } }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(!previewSizesValid)
    }

    /// Те же пределы, что у размещения макета.
    private var previewSizesValid: Bool {
        guard let length = CalculationEngine.parse(model.lengthText), let width = CalculationEngine.parse(model.widthText),
              let height = CalculationEngine.parse(model.heightText) else { return false }
        return (0.05...30).contains(length) && (0.05...30).contains(width) && (0.02...10).contains(height)
    }

    private func dimension(_ label: String, _ binding: Binding<String>) -> some View {
        HStack {
            Text(label.tr)
            Spacer()
            TextField("0", text: binding).keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.body.monospacedDigit()).frame(maxWidth: 110)
        }
        .frame(minHeight: 44)
    }

    // MARK: Без камеры

    private var introPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: title)
                if model.supported {
                    MaketEmptyState(clip: "ruler", title: "Нужна камера", text: "Наводите крестик и отмечайте точки — длина и площадь посчитаются сами. Видео не записывается.",
                                    button: model.denied ? "Открыть настройки" : "Включить камеру", icon: "camera") {
                        if model.denied { MaketCamera.openSettings(from: forRoom ? (RoomScanView.lidarAvailable ? .outlineFloor : .scanRoom) : (model.mode == .area ? .area : .ruler)) } else { model.requestAccess() }
                    }
                    MaketLink("Как пользоваться") { showHelp = true }
                } else {
                    MaketEmptyState(clip: "ruler", title: "Рулетка здесь не работает", text: "На этом устройстве камера не меряет расстояния. Впишите размеры с обычной рулетки.",
                                    button: "По размерам", icon: "ruler") { leave(to: .roomBySize) }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
    }

    private func leave(to place: AppPlace) {
        dismiss()
        AppNavigator.shared.go(place)
    }

    // MARK: Что с результатом

    /// Комната по углам пола: дальше — её название, потолок, окна и двери.
    private func saveRoom() {
        result = nil
        guard draft == nil, let plan = FloorPlanBuilder.fromContour(model.points, name: "") else { return }
        Task { @MainActor in
            // Лист результата должен закрыться раньше, чем откроется проверка.
            if !forRoom { try? await Task.sleep(for: .milliseconds(450)) }
            // Пока проверяют комнату, камера не нужна; «Назад» её вернёт, углы останутся.
            model.stop()
            draft = plan.measured(.camera, ceilingGuessed: true)
        }
        store.track("contour_done")
    }

    private func open(_ room: UUID) {
        store.track("contour_plan_saved")
        RoomScanDraft.clear(object, kept: true, floor: true)
        leaving = true
        model.resetAll()
        // Новая комната — четыре картинки «что дальше»; пересняли — сразу к ней.
        if retaking == nil, RoomReadyView.fits {
            ready = room
            draft = nil
            return
        }
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            // Проверка закрыта вместе с рулеткой: экран больше ничего не держит.
            draft = nil
            store.planToOpen = room
        }
    }

    private func startAgain() {
        result = nil
        // Прежние размеры остаются на экране: следующий встанет рядом с ними.
        if model.mode == .distance { model.keep() } else { model.reset() }
    }

    /// Лист закрывается: человек отходит, чтобы всё вошло, и снимает сам.
    private func startFraming() {
        result = nil
        withAnimation(.snappy) { model.framing = true }
    }

    /// Все размеры на одном фото.
    private func takePhoto() {
        model.framing = false
        model.picture { image, missing, total in
            guard let image else { Haptics.warning(); return }
            let title = model.mode == .distance ? model.placedMarks.last { !$0.title.isEmpty }?.title ?? "" : readoutCaption
            store.track("ruler_photo")
            photo = RulerPhoto(image: image, missing: missing, total: total, marks: model.placedMarks, caption: title)
        }
    }

    private func takeSnapshot() {
        let caption = model.mode == .preview ? model.previewKind.rawValue.tr + " · " + previewSizes : readoutCaption
        result = nil
        model.snapshot { image in
            guard let image else { return }
            // После закрытия листа результата, иначе лист отправки не откроется.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                snapshot = SnapshotShare(image: RulerSnapshot.captioned(image, caption))
            }
        }
    }

    private var readoutCaption: String {
        if model.mode == .area, model.surface == .wall, let wall = model.wall {
            let whole = "≈ " + Units.length(wall.length) + " × " + Units.length(wall.height) + " · " + Units.area(wall.area)
            return model.gaps.isEmpty ? whole : whole + ", " + String(format: "под краску %@".tr, Units.area(model.paintArea))
        }
        return readout
    }

    private func transfer(_ transfer: ARTransfer) {
        store.track("ar_transfer_\(transfer.kind.rawValue)")
        result = nil
        model.reset()
        dismiss()
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(500)); store.arTransfer = transfer }
    }
}

// MARK: - Результат

struct RulerResult: Identifiable {
    enum Kind { case length(Double), floor(area: Double, perimeter: Double), wall(WallCapture.Size) }
    let id = UUID()
    let kind: Kind
    /// Все размеры подряд — у длины.
    var marks: [RulerMark] = []
    /// Окна и двери — у стены.
    var gaps: [WallGap] = []
}

/// «Готово»: что намерили и что с этим сделать. Лист, а не карточка поверх камеры: пока меряют, он ничего не закрывает.
struct RulerResultSheet: View {
    let result: RulerResult
    let saveRoom: () -> Void
    let transfer: (ARTransfer) -> Void
    let snapshot: () -> Void
    let again: () -> Void
    /// Окно убрали или поправили: на камере оно изменится тоже.
    var gapsChanged: ([WallGap]) -> Void = { _ in }

    private struct Opening: Identifiable { var width: String; var height: String; let gap: WallGap; var id: UUID { gap.id } }
    @State private var openings: [Opening] = []
    @State private var filled = false
    @State private var bought = false
    /// Какой из размеров подряд идёт в расчёт; сначала — последний.
    @State private var chosen: UUID?
    /// Расчёт закроет рулетку, а остальные размеры никуда не записаны.
    @State private var leaving: ARTransfer?
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private var openingsArea: Double {
        openings.reduce(0) { $0 + metres($1.width) * metres($1.height) }
    }

    /// Поля окон — в тех же единицах, что и всё вокруг: «1,5» или «4' 11"».
    private func text(_ metres: Double) -> String {
        Units.imperial ? Sketch.lengthText(metres, imperial: true) : CalculationEngine.inputText((metres * 100).rounded() / 100)
    }
    private func metres(_ text: String) -> Double { max(0, Sketch.parseLength(text, imperial: Units.imperial) ?? 0) }

    private var mark: RulerMark? { result.marks.first { $0.id == chosen } ?? result.marks.last }

    private func name(_ mark: RulerMark) -> String {
        mark.title.isEmpty ? String(format: "Размер %lld".tr, (result.marks.firstIndex { $0.id == mark.id } ?? 0) + 1) : mark.title
    }

    private var area: Double {
        switch result.kind {
        case .length: return 0
        case .floor(let area, _): return area
        case .wall(var wall): wall.openings = openingsArea; return wall.area
        }
    }

    private var title: String {
        switch result.kind {
        case .length: return "Длина"
        case .floor: return "Площадь пола"
        case .wall: return "Площадь стены"
        }
    }

    private var value: String {
        if case .length(let length) = result.kind { return Units.length(length) }
        return Units.area(area, digits: 2)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: title)
                if result.marks.count > 1 { marksCard } else {
                    Text("≈ " + value).maketFont(40, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1).foregroundStyle(Theme.ink)
                        .contentTransition(.numericText())
                }
                if case .wall(let wall) = result.kind {
                    wallCard(wall)
                    paintCard
                }
                Text("Камера ошибается на несколько сантиметров. Перед закупкой проверьте рулеткой.").captionStyle()
                    .fixedSize(horizontal: false, vertical: true)
                if case .floor = result.kind { PrimaryButton(title: "Сохранить как комнату", icon: "square.split.bottomrightquarter") { saveRoom() } }
                if case .length = result.kind {
                    PrimaryButton(title: "Фото с размерами", icon: "camera") { snapshot() }
                    RulerRoomRow(marks: result.marks)
                }
                SectionHeader("Посчитать", note: result.marks.count > 1 ? mark.map { name($0) + " · " + Units.length($0.length) } : nil)
                MaketActionGroup { ForEach(Array(targets.enumerated()), id: \.offset) { index, target in row(target, last: index == targets.count - 1) } }
                MaketActionGroup {
                    if case .length = result.kind {
                        MaketActionRow(symbol: "plus", title: "Измерить ещё", detail: "эти размеры останутся на экране", chevron: false) { again() }
                    } else {
                        MaketActionRow(symbol: "camera", title: "Фото с размерами", detail: "отправить мастеру или положить в комнату", separator: true) { snapshot() }
                        MaketActionRow(symbol: "arrow.counterclockwise", title: "Измерить ещё", detail: "точки уберём, камера останется", chevron: false) { again() }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .onAppear(perform: fill)
        .onChange(of: openings.map { $0.width + $0.height }) { _, _ in if filled { gapsChanged(wallGaps) } }
        .confirmationDialog("Рулетка закроется, остальные размеры не сохранятся.", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible, presenting: leaving) { target in
            Button("Посчитать", role: .destructive) { transfer(target) }
            Button("Остаться", role: .cancel) {}
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
    }

    /// Что уже вычли на камере, — строками с размерами.
    private func fill() {
        guard !filled else { return }
        filled = true
        openings = result.gaps.map { Opening(width: text($0.width), height: text($0.height), gap: $0) }
    }

    private func add(door: Bool, _ width: Double, _ height: Double) {
        openings.append(Opening(width: text(width), height: text(height), gap: WallGap(door: door, x: 0, y: 0, width: width, height: height, isLoose: true)))
    }

    /// Обратно на камеру. Поправленное человеком — его: размер, который распознал iPhone, поверх не ляжет.
    private var wallGaps: [WallGap] {
        openings.compactMap { opening in
            let width = metres(opening.width), height = metres(opening.height)
            guard width > 0, height > 0 else { return nil }
            var gap = opening.gap
            if opening.width != text(gap.width) || opening.height != text(gap.height) { (gap.width, gap.height, gap.found) = (width, height, false) }
            return gap
        }
    }

    /// Несколько размеров подряд — списком, как мерили; касание выбирает, какой посчитать.
    private var marksCard: some View {
        VStack(spacing: 0) {
            ForEach(result.marks) { item in
                let on = item.id == mark?.id
                Button { Haptics.selection(); chosen = item.id } label: {
                    HStack(spacing: 12) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Theme.accent : Theme.faint).accessibilityHidden(true)
                        Text(verbatim: name(item)).font(.headline).foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text(verbatim: "≈ " + Units.length(item.length)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.99))
                .overlay(alignment: .top) { if item.id != result.marks.first?.id { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4).softCard()
    }

    // MARK: Краска

    private var cans: String {
        WallPaint.buy(area).map { can in String(format: "%lld × %@ л".tr, can.count, CalculationEngine.format(can.size)) }.joined(separator: " + ")
    }

    @ViewBuilder private var paintCard: some View {
        if area > 0.1 {
            VStack(alignment: .leading, spacing: 10) {
                Text(String(format: "Краски хватит: %@".tr, cans)).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Text(String(format: "%@ л на два слоя, с запасом 10 %%. Точный расход — на банке.".tr, CalculationEngine.format((WallPaint.litres(area) * 10).rounded() / 10)))
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if bought {
                    Label("Краска в списке закупки", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(Theme.success).frame(minHeight: 48)
                } else {
                    PrimaryButton(title: "В закупку", icon: "cart") { buy() }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    private func buy() {
        let io = ShoppingListStore(), key = (store.activeProjectID ?? AppStore.looseWorkID).uuidString
        let before = io.load(key)
        var list = before ?? ShoppingList(projectKey: key, title: store.projectDisplayName)
        for can in WallPaint.buy(area) {
            list.addCustom(name: String(format: "Краска для стен, %@ л".tr, CalculationEngine.format(can.size)), unit: "шт", count: Double(can.count))
        }
        do { try io.save(list) } catch {
            HelperCenter.shared.failed(error, action: "Рулетка")
            return
        }
        withAnimation(.snappy) { bought = true }
        Haptics.success()
        store.track("ruler_paint_bought")
        UndoCenter.shared.offer("Краска в списке закупки".tr) {
            withAnimation(.snappy) { bought = false }
            if let before { try? io.save(before) } else if var list = io.load(key) { list.items = []; try? io.save(list) }
        }
    }

    private struct Target { let title: String; let symbol: String; let transfer: ARTransfer }

    /// Куда подставится число: длина — длиной, пол и стена — площадью (окна и двери уже вычтены).
    private var targets: [Target] {
        switch result.kind {
        case .length(let last):
            let length = mark?.length ?? last
            func long(_ title: String, _ symbol: String, _ kind: CalculationKind, _ key: String = "length") -> Target {
                Target(title: title, symbol: symbol, transfer: ARTransfer(kind: kind, key: key, value: length))
            }
            return [long("Забор — длина", "square.split.1x2", .fence), long("Плита — длина", "square.3.layers.3d", .slab),
                    long("Плита — ширина", "square.3.layers.3d", .slab, "width"),
                    long("Ленточный фундамент — длина лент", "square.dashed", .strip), long("Кладка — длина стен", "square.split.2x2", .masonry)]
        case .floor(let area, let perimeter):
            func floor(_ kind: CalculationKind, _ symbol: String, _ extra: [String: Double] = [:]) -> Target {
                Target(title: kind.title, symbol: symbol, transfer: ARTransfer(kind: kind, key: "area", value: area, extra: extra))
            }
            return [floor(.tiles, "square.grid.2x2"), floor(.laminate, "rectangle.split.3x1", ["perimeter": perimeter]),
                    floor(.screed, "square.stack.3d.down.right"), floor(.selfLeveling, "drop"), floor(.insulation, "square.3.layers.3d")]
        case .wall(let wall):
            func side(_ kind: CalculationKind, _ symbol: String) -> Target {
                // Окна и двери уже вычтены: у калькулятора, где есть такое поле, — ноль, а не число из примера.
                let extra: [String: Double] = kind.fields.contains { $0.id == "openings" } ? ["openings": 0] : [:]
                return Target(title: kind.title, symbol: symbol, transfer: ARTransfer(kind: kind, key: "area", value: area, extra: extra))
            }
            let gaps = openings.reduce(0) { $0 + metres($1.width) }
            let paper = ARTransfer(kind: .wallpaper, key: "perimeter", value: wall.length, extra: ["height": wall.height, "openings": gaps])
            return [side(.paint, "paintbrush"), Target(title: CalculationKind.wallpaper.title, symbol: "doc.plaintext", transfer: paper),
                    side(.tiles, "square.grid.2x2"), side(.plaster, "square.stack.3d.down.right"), side(.drywall, "rectangle.split.3x1")]
        }
    }

    /// Кроме выбранного есть размеры, которых нет ни в одной комнате: с рулеткой они пропадут.
    private var losesSizes: Bool {
        let noted = Set(store.floorPlans.flatMap { $0.measure?.notes.map(\.id) ?? [] })
        return result.marks.contains { $0.id != mark?.id && !noted.contains($0.id) }
    }

    private func row(_ target: Target, last: Bool) -> some View {
        MaketActionRow(symbol: target.symbol, title: target.title, separator: !last) { if losesSizes { leaving = target.transfer } else { transfer(target.transfer) } }
    }

    private func wallCard(_ wall: WallCapture.Size) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(format: "Длина %@ · высота %@".tr, Units.length(wall.length), Units.length(wall.height)))
                .font(.headline).foregroundStyle(Theme.ink)
            ForEach(rows: $openings) { $opening in
                HStack(spacing: 8) {
                    Text((opening.gap.door ? "Дверь" : "Окно").tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    field($opening.width, label: "Ширина")
                    Text(verbatim: "×").foregroundStyle(Theme.muted)
                    field($opening.height, label: "Высота")
                    Text(verbatim: Units.imperial ? "ft" : "м".tr).foregroundStyle(Theme.muted).accessibilityHidden(true)
                    CircleGlassButton("xmark", label: "Убрать", size: 44) { openings.removeAll { $0.id == opening.id } }
                }
            }
            HStack(spacing: 8) {
                GlassChip("Вычесть окно", icon: "minus") { add(door: false, 1.5, 1.5) }
                GlassChip("Вычесть дверь", icon: "minus") { add(door: true, 0.9, 2.05) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func field(_ text: Binding<String>, label: String) -> some View {
        TextField("0", text: text).keyboardType(Units.imperial ? .numbersAndPunctuation : .decimalPad).multilineTextAlignment(.center).font(.headline.monospacedDigit())
            .frame(width: Units.imperial ? 72 : 64).frame(minHeight: 44).fieldSurface(12)
            .accessibilityLabel(Text(verbatim: Units.lengthUnitTitle(label)))
    }
}

/// Снимок с камеры, внизу — графитовая плашка с размером.
enum RulerSnapshot {
    @MainActor static func captioned(_ image: UIImage, _ text: String) -> UIImage {
        guard !text.isEmpty else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let side = min(image.size.width, image.size.height)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            image.draw(at: .zero)
            let font = UIFont.systemFont(ofSize: side * 0.055, weight: .heavy)
            let words = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.white])
            let size = words.size(), pad = side * 0.035
            let plate = CGRect(x: (image.size.width - size.width) / 2 - pad, y: image.size.height * 0.8, width: size.width + pad * 2, height: size.height + pad)
            UIColor(Theme.photoTag).setFill()
            UIBezierPath(roundedRect: plate, cornerRadius: pad * 0.6).fill()
            words.draw(at: CGPoint(x: plate.minX + pad, y: plate.minY + pad / 2))
        }
    }
}
