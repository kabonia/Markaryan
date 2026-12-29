import ARKit
import CoreLocation
import SceneKit
import SwiftUI

// MARK: - «На земле»: граница участка золотой линией на траве и будущий дом в полный рост
//
// Место берём так: сначала GPS и компас (ошибка несколько метров — так и пишем), потом человек встаёт на угол и говорит об этом, второй
// угол выправляет и поворот (Core/SiteFix). Дом стоит там же, где на плане участка; участка нет — в двенадцати метрах перед человеком.

/// Из чего дом, который ставим на землю.
enum SiteHouse {
    /// Снятый с улицы или собранный из комнат макет: снаружи — с выбранной отделкой.
    case twin(HouseResult)
    /// Комнаты объекта: дом с фасадом, крышей и всем, что внутри, — в окна можно заглянуть.
    case rooms([FloorPlan])
    /// Только постройка с плана участка.
    case plain(ParcelBuilding)

    /// Дом этого объекта: комнаты, если их хватает на дом, иначе снятый макет, иначе то, что стоит на плане. nil — ставить нечего.
    @MainActor static func known(_ store: AppStore, plan: ParcelPlan?, house: HouseResult? = nil) -> SiteHouse? {
        if let house { return .twin(house) }
        if store.objectKind.hasExterior, let home = Apartment.group(store.floorPlans).filter({ $0.rooms.count > 1 }).max(by: { $0.rooms.count < $1.rooms.count }) { return .rooms(home.rooms) }
        if let page = HouseScanCenter.shared.latest(in: store.activeProjectID), let scanned = HouseScanCenter.result(page.scan) { return .twin(scanned) }
        return plan?.buildings.first { $0.kind == .house }.map(SiteHouse.plain)
    }
}

@MainActor final class SiteARModel: NSObject, ObservableObject {
    @Published private(set) var fix: SiteFix?
    @Published private(set) var standing: SiteFix.Standing?
    @Published private(set) var matches: [Int: SIMD2<Double>] = [:]
    @Published private(set) var notice: String?
    @Published private(set) var failed = false
    /// После звонка или кармана камера не узнаёт место: где участок, сейчас неизвестно.
    @Published private(set) var lost = false
    /// Человек не на участке: границы здесь нет, а дом стоит перед ним.
    @Published private(set) var away = false
    @Published private(set) var houseShown = false
    @Published private(set) var building = false
    /// Дом сдвинули или повернули: место можно оставить на плане.
    @Published private(set) var houseMoved = false
    @Published var problem: String?

    let plan: ParcelPlan?
    let house: SiteHouse?
    fileprivate weak var view: ARSCNView?
    private let ground = SCNNode(), border = SCNNode(), houseNode = SCNNode()
    private var pieces: [(node: SCNNode, at: SIMD2<Double>)] = []
    private var low: Float = -1.5
    private var watch: Task<Void, Never>?
    /// Середина дома: восток, север от начала камеры, и поворот против часовой.
    private var place = SIMD2<Double>(0, 0)
    private var turn = 0.0
    /// Куда смотрит фасад неповёрнутого дома, градусы против часовой от востока.
    private var front = -90.0

    init(plan: ParcelPlan?, house: SiteHouse?) {
        self.plan = plan
        self.house = house
        super.init()
    }

    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }

    fileprivate func start(_ view: ARSCNView) {
        self.view = view
        ground.addChildNode(border)
        view.scene.rootNode.addChildNode(ground)
        view.scene.rootNode.addChildNode(houseNode)
        houseNode.isHidden = true
        let sun = SCNNode(), light = SCNLight()
        light.type = .directional
        light.intensity = 900
        sun.light = light
        sun.eulerAngles = SCNVector3(-0.95, 0.6, 0)
        view.scene.rootNode.addChildNode(sun)
        run(view)
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                self?.look()
            }
        }
        Task { await locate() }
    }

    fileprivate func stop() {
        watch?.cancel()
        view?.session.pause()
    }

    private func run(_ view: ARSCNView) {
        let config = ARWorldTrackingConfiguration()
        config.worldAlignment = .gravityAndHeading
        config.planeDetection = [.horizontal]
        config.environmentTexturing = .automatic
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
    }

    func restart() {
        guard let view else { return }
        failed = false
        lose(false)
        houseMoved = false
        hideHouse()
        run(view)
        forget()
    }

    /// Углы отметили не те: место — снова по GPS, углы — с первого.
    func forget() {
        matches = [:]
        fix = nil
        standing = nil
        away = false
        problem = nil
        clearBorder()
        Task { await locate() }
    }

    /// Пока место не нашлось, линия и дом висели бы где попало.
    fileprivate func lose(_ on: Bool) {
        guard on != lost else { return }
        lost = on
        ground.isHidden = on
        houseNode.isHidden = on || !houseShown
        if on { standing = nil }
    }

    // MARK: Где мы

    private var camera: simd_float4x4? { view?.session.currentFrame?.camera.transform }
    /// Где человек: восток и север от начала камеры.
    private var here: SIMD2<Double>? { camera.map { SIMD2(Double($0.columns.3.x), Double(-$0.columns.3.z)) } }

    private func locate() async {
        guard let anchor = plan?.anchor else {
            if plan != nil { notice = "Участок не на карте. Встаньте на любой угол и нажмите «Я на углу»." }
            return
        }
        notice = "Ищем место по GPS…"
        guard !PreciseLocation.denied, let found = await PreciseLocation.current() else {
            notice = "Место не определилось. Встаньте на угол участка и нажмите «Я на углу»."
            return
        }
        // GPS отвечает раньше камеры: без неё неизвестно, где стоит человек.
        for _ in 0..<60 where here == nil { try? await Task.sleep(for: .milliseconds(150)) }
        notice = nil
        guard matches.isEmpty, let here else { return }
        apply(SiteFix(gps: GeoPoint(lat: found.coordinate.latitude, lon: found.coordinate.longitude), accuracy: found.horizontalAccuracy, anchor: anchor, at: here))
    }

    private func look() {
        guard !lost, let view, let frame = view.session.currentFrame else { return }
        let planes = frame.anchors.compactMap { $0 as? ARPlaneAnchor }.filter { $0.alignment == .horizontal }
        let eye = frame.camera.transform.columns.3
        // Земля — самая большая площадка под телефоном; не нашли — полтора метра вниз.
        let under = planes.filter { (0.7...2.6).contains(eye.y - $0.transform.columns.3.y) }
        let level = under.max { $0.planeExtent.width * $0.planeExtent.height < $1.planeExtent.width * $1.planeExtent.height }?.transform.columns.3.y ?? eye.y - 1.5
        low += (level - low) * 0.15
        houseNode.position.y = low
        for piece in pieces { piece.node.position.y = height(at: piece.at, planes) }
        measure()
    }

    /// Далеко ли до границы. Дошли до участка — появляется граница, и дом встаёт на своё место.
    private func measure() {
        guard let fix, let plan, let here else { if standing != nil { standing = nil }; return }
        standing = fix.standing(here, plan.polygon)
        let far = fix.away(standing)
        guard far != away else { return }
        away = far
        border.isHidden = far
        if !far, houseShown, !houseMoved { settle() }
    }

    /// Высота земли в точке: площадка, что под ней, иначе общий уровень.
    private func height(at p: SIMD2<Double>, _ planes: [ARPlaneAnchor]) -> Float {
        for plane in planes {
            let m = plane.transform, y = m.columns.3.y
            guard abs(y - low) < 1.2 else { continue }
            let local = m.inverse * SIMD4<Float>(Float(p.x), y, Float(-p.y), 1)
            // Прямоугольник плоскости повёрнут внутри неё самой.
            let turn = plane.planeExtent.rotationOnYAxis, dx = local.x - plane.center.x, dz = local.z - plane.center.z
            let across = dx * cos(turn) - dz * sin(turn), along = dx * sin(turn) + dz * cos(turn)
            if abs(across) < plane.planeExtent.width / 2, abs(along) < plane.planeExtent.height / 2 { return y + 0.02 }
        }
        return low + 0.02
    }

    // MARK: Углы

    /// Угол, который предложить: ближайший по нынешнему положению.
    var suggested: Int {
        guard let plan else { return 0 }
        let free = plan.corners.indices.filter { matches[$0] == nil }
        guard let fix, let here else { return free.first ?? 0 }
        return free.min { GeoMath.length(fix.world(plan.corners[$0].v), here) < GeoMath.length(fix.world(plan.corners[$1].v), here) } ?? 0
    }

    func stand(on corner: Int) {
        guard let plan, plan.corners.indices.contains(corner), let here else { return }
        var next = matches
        next[corner] = here
        let list = next.keys.sorted().compactMap { index in next[index].map { SiteFix.Match(corner: plan.corners[index].v, at: $0) } }
        switch SiteFix.on(list, compass: fix ?? SiteFix()) {
        case .success(let found):
            matches = next
            notice = nil
            problem = nil
            apply(found)
            Haptics.success()
        case .failure(.apart(let ground, let drawn)):
            problem = String(format: "Между углами %@, а на плане %@. Проверьте, тот ли это угол.".tr, Units.length(ground, digits: 1), Units.length(drawn, digits: 1))
            Haptics.warning()
        case .failure(.same):
            problem = "Это то же место. Отойдите к другому углу.".tr
            Haptics.warning()
        }
    }

    private func apply(_ new: SiteFix) {
        fix = new
        drawBorder()
        measure()
        // Дом с плана переезжает вместе с планом, пока его не двигали руками. Участок далеко — дом остаётся перед человеком.
        if houseShown, !houseMoved, !away { settle() }
    }

    private func clearBorder() {
        border.childNodes.forEach { $0.removeFromParentNode() }
        border.isHidden = false
        pieces = []
    }

    private func drawBorder() {
        guard let plan, let fix else { return }
        clearBorder()
        border.isHidden = away
        let gold = SCNMaterial()
        gold.lightingModel = .constant
        gold.diffuse.contents = Brand.markFill
        let polygon = plan.polygon
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count], long = GeoMath.length(a, b)
            // Кусками по полтора метра: каждый лежит на своей высоте, и линия идёт по земле, а не сквозь бугор.
            let parts = max(1, Int((long / 1.5).rounded(.up)))
            for k in 0..<parts {
                let p = a + (b - a) * (Double(k) / Double(parts)), q = a + (b - a) * (Double(k + 1) / Double(parts))
                let from = fix.world(p), to = fix.world(q), middle = (from + to) / 2
                let strip = SCNBox(width: 0.09, height: 0.02, length: GeoMath.length(from, to) + 0.03, chamferRadius: 0)
                strip.materials = [gold]
                let node = SCNNode(geometry: strip)
                node.position = SCNVector3(Float(middle.x), low, Float(-middle.y))
                node.eulerAngles.y = Float(atan2(to.x - from.x, -(to.y - from.y)))
                border.addChildNode(node)
                pieces.append((node, middle))
            }
            let at = fix.world(a), post = SCNNode(geometry: SCNCylinder(radius: 0.035, height: 1.1))
            post.geometry?.materials = [gold]
            post.pivot = SCNMatrix4MakeTranslation(0, -0.55, 0)
            post.position = SCNVector3(Float(at.x), low, Float(-at.y))
            let tag = SCNPlane(width: 0.34, height: 0.34)
            tag.firstMaterial?.diffuse.contents = Self.number(i + 1)
            tag.firstMaterial?.lightingModel = .constant
            tag.firstMaterial?.isDoubleSided = true
            let sign = SCNNode(geometry: tag)
            sign.position.y = 0.75
            sign.constraints = [SCNBillboardConstraint()]
            post.addChildNode(sign)
            border.addChildNode(post)
            pieces.append((post, at))
        }
    }

    private static func number(_ value: Int) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96)).image { context in
            Brand.markFill.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 4, y: 4, width: 88, height: 88))
            let text = NSAttributedString(string: "\(value)", attributes: [.font: UIFont.systemFont(ofSize: 50, weight: .bold), .foregroundColor: UIColor.black])
            let size = text.size()
            text.draw(at: CGPoint(x: 48 - size.width / 2, y: 48 - size.height / 2))
        }
    }

    // MARK: Дом

    /// Постройка на плане: по ней дом знает своё место.
    private var planned: ParcelBuilding? {
        if case .plain(let building)? = house { return building }
        return plan?.buildings.first { $0.kind == .house }
    }

    func showHouse() async {
        guard let house, !building else { return }
        problem = nil
        if houseNode.childNodes.isEmpty {
            building = true
            let made = await Self.node(house, planned)
            building = false
            guard let made else { problem = "Дом не построился. Проверьте свободное место на iPhone и попробуйте ещё раз.".tr; return }
            houseNode.addChildNode(made.node)
            front = made.front
        }
        houseShown = true
        settle()
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.5
        houseNode.isHidden = lost
        SCNTransaction.commit()
        Haptics.success()
    }

    func hideHouse() {
        houseShown = false
        houseNode.isHidden = true
    }

    /// Место дома: с плана участка, а без него или далеко от него — перед человеком.
    private func settle() {
        if let fix, let planned, !away {
            place = fix.world(planned.center)
            turn = planned.angle + fix.turn
            put(animated: true)
        } else { bringHere(note: false) }
    }

    /// Поставить дом в двенадцати метрах перед собой, фасадом к человеку.
    func bringHere(note: Bool = true) {
        guard let m = camera, let here else { return }
        let ahead = SIMD2(Double(-m.columns.2.x), Double(m.columns.2.z)), long = max(0.01, GeoMath.length(ahead, SIMD2(0, 0)))
        let size = planned.map { max($0.width, $0.length) } ?? 12
        place = here + ahead / long * (6 + size)
        turn = atan2(-ahead.y, -ahead.x) * 180 / .pi - front
        put(animated: true)
        if note { houseMoved = true }
    }

    func turnHouse() {
        turn += 15
        put(animated: true)
        houseMoved = true
        Haptics.selection()
    }

    private func put(animated: Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated && !UIAccessibility.isReduceMotionEnabled ? 0.4 : 0
        houseNode.position = SCNVector3(Float(place.x), low, Float(-place.y))
        houseNode.eulerAngles.y = Float(turn * .pi / 180)
        SCNTransaction.commit()
    }

    /// Дом там, где стоит сейчас, — постройкой на плане; nil — план ещё не сел на землю. По GPS не пишем: ошибка уехала бы в отступы.
    var placed: ParcelBuilding? {
        guard let fix, fix.walked, var home = planned else { return nil }
        let at = fix.plan(place)
        home.x = (at.x * 10).rounded() / 10
        home.y = (at.y * 10).rounded() / 10
        home.angle = ParcelShape.normal(turn - fix.turn)
        return home
    }

    /// Дом поставили по месту, а план лежит по GPS или ещё не лёг: чтобы записать, нужен угол участка.
    var needsCorner: Bool { houseMoved && !away && planned != nil && plan?.corners.isEmpty == false && fix?.walked != true }

    func kept() { houseMoved = false }

    /// Узел дома: середина пятна — в нуле, низ — на земле, — и куда смотрит его фасад.
    private static func node(_ house: SiteHouse, _ planned: ParcelBuilding?) async -> (node: SCNNode, front: Double)? {
        let box = SCNNode()
        var front = -90.0
        switch house {
        case .plain(let building):
            box.addChildNode(ParcelModels.node(building))
            if building.length > building.width { front = 0 }
        case .twin(let result):
            guard let controller = TwinSceneController.own(result), let url = controller.usdz(scale: 1) else { return nil }
            let loaded = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: try? SCNScene(url: url)) }.value.value
            guard let loaded else { return nil }
            let corners = controller.twin.polygon, body = SCNNode()
            for child in loaded.rootNode.childNodes { body.addChildNode(child) }
            let x = ((corners.map(\.x).min() ?? 0) + (corners.map(\.x).max() ?? 0)) / 2, z = ((corners.map(\.z).min() ?? 0) + (corners.map(\.z).max() ?? 0)) / 2
            body.position = SCNVector3(Float(-x), 0, Float(-z))
            box.addChildNode(body)
            let walls = controller.twin.walls, door = controller.twin.openings.first(where: \.isDoor)?.wall
            if let out = (door.flatMap { walls.indices.contains($0) ? walls[$0] : nil } ?? walls.max { $0.length < $1.length })?.outward { front = atan2(-out.z, out.x) * 180 / .pi }
        case .rooms(let plans):
            let stage = StudioHouseStage()
            await stage.buildInBackground(plans: plans, chosen: [:])
            guard stage.isBuilt else { return nil }
            stage.root.isHidden = false
            // Участок у человека свой: от построенного остаётся только дом с крышей.
            stage.root.childNode(withName: "hsite", recursively: false)?.childNodes.forEach { if $0.name != "roof" { $0.removeFromParentNode() } }
            let b = stage.bounds
            stage.root.position = SCNVector3(Float(-(b.minX + b.maxX) / 2), 0, Float(-(b.minY + b.maxY) / 2))
            let turned = SCNNode()
            turned.addChildNode(stage.root)
            // Длинная сторона дома — вдоль длинной стороны постройки на плане.
            if let out = LiveHouse.entrance(plans: plans)?.out { front = atan2(-out.y, out.x) * 180 / .pi }
            if let planned, (b.maxX - b.minX >= b.maxY - b.minY) != (planned.width >= planned.length) { turned.eulerAngles.y = .pi / 2; front += 90 }
            box.addChildNode(turned)
        }
        return (box, front)
    }
}

extension SiteARModel: ARSessionDelegate {
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) { Task { @MainActor in self.failed = true } }
    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        var searching = false
        if case .limited(.relocalizing) = camera.trackingState { searching = true }
        Task { @MainActor [searching] in self.lose(searching) }
    }
}

private struct SiteARContainer: UIViewRepresentable {
    let model: SiteARModel

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false
        view.automaticallyUpdatesLighting = true
        view.session.delegate = model
        model.start(view)
        return view
    }
    func updateUIView(_ view: ARSCNView, context: Context) {}
    func makeCoordinator() -> SiteARModel { model }
    static func dismantleUIView(_ view: ARSCNView, coordinator: SiteARModel) { coordinator.stop() }
}

// MARK: - Экран

struct SiteARView: View {
    @StateObject private var model: SiteARModel
    /// Сразу показать дом, а не границу.
    let startsWithHouse: Bool
    /// Дом оставили на новом месте: план участка меняет хозяин экрана.
    var keep: ((ParcelBuilding) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false

    init(plan: ParcelPlan?, house: SiteHouse?, startsWithHouse: Bool = false, keep: ((ParcelBuilding) -> Void)? = nil) {
        _model = StateObject(wrappedValue: SiteARModel(plan: plan, house: house))
        self.startsWithHouse = startsWithHouse
        self.keep = keep
    }

    private var blocked: Bool { MaketCamera.blocked || !SiteARModel.isSupported }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !blocked { SiteARContainer(model: model).ignoresSafeArea() }
        }
        .overlay(alignment: .top) { header }
        .overlay(alignment: .bottom) { if blocked || model.failed { trouble } else { panel } }
        .hidesAssistantOrb()
        .statusBarHidden()
        .holdsScreen(!model.matches.isEmpty || model.houseMoved)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .task {
            guard startsWithHouse, !blocked else { return }
            // Камере нужно оглядеться: дом, поставленный в первую секунду, уплывает.
            try? await Task.sleep(for: .seconds(2))
            await model.showHouse()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
            Spacer(minLength: 0)
            if let way = accuracy {
                Text(verbatim: way).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .padding(.horizontal, 14).frame(minHeight: 44).background(Theme.darkGlass, in: MaketPlate())
            }
        }
        .padding(.horizontal, 14).padding(.top, 8)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Насколько верить линии.
    private var accuracy: String? {
        switch model.fix?.way {
        case .gps(let error)?: return String(format: "примерно ±%@".tr, Units.length(error.rounded(.up), digits: 0))
        case .corner?: return "один угол отмечен".tr
        case .corners(let count)?: return String(format: "по земле, углов: %lld".tr, count)
        case nil: return nil
        }
    }

    private var trouble: some View {
        VStack(spacing: 12) {
            Text(MaketCamera.blocked ? "Нет доступа к камере. Разрешите её в Настройках iPhone." : SiteARModel.isSupported ? "Камера остановилась." : "Этот iPhone не умеет ставить предметы на землю через камеру.")
                .font(.headline).foregroundStyle(Theme.onScene).multilineTextAlignment(.center)
            if MaketCamera.blocked { PrimaryButton(title: "Открыть Настройки", icon: "gear") { MaketCamera.openSettings(from: .parcel) } }
            else if model.failed { PrimaryButton(title: "Перезапустить камеру", icon: "arrow.clockwise") { model.restart() } }
        }
        .modifier(SitePanel())
    }

    private var panel: some View {
        VStack(spacing: 12) {
            VStack(spacing: 3) {
                Text(verbatim: headline).maketFont(24, .semibold, relativeTo: .title2, digits: true).foregroundStyle(tint).contentTransition(.numericText())
                Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.onHeroMuted)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if choosing, !model.lost { corners } else { buttons }
        }
        .modifier(SitePanel())
        .animation(.snappy, value: choosing)
        .animation(.snappy, value: model.houseShown)
    }

    private var tint: Color {
        if model.lost || (model.problem == nil && (model.houseShown || model.away)) { return Theme.onScene }
        return model.problem != nil || model.standing?.inside == false ? Theme.sceneDanger : Theme.onScene
    }

    private var headline: String {
        if model.lost { return "Место потерялось".tr }
        if model.building { return "Строим дом…".tr }
        if model.houseShown { return "Ваш дом уже здесь".tr }
        if model.away { return "Вы далеко от участка".tr }
        guard let standing = model.standing else { return model.plan == nil ? "Осмотритесь вокруг".tr : "Граница участка".tr }
        let far = Units.length(standing.distance, digits: 1)
        return String(format: (standing.inside ? "До границы %@" : "Вы за границей: %@").tr, far)
    }

    private var note: String {
        if model.lost { return "Наведите камеру туда, где уже были.".tr }
        if let problem = model.problem { return problem }
        if model.houseShown {
            if model.away { return "Участок далеко: дом стоит перед вами.".tr }
            if asksCorner { return "Чтобы записать это место на плане, встаньте на угол участка: по GPS выходит с ошибкой.".tr }
            if case .rooms? = model.house { return "В настоящую величину. Обойдите его и загляните в окна.".tr }
            return "В настоящую величину. Обойдите его вокруг.".tr
        }
        if model.away { return "Граница появится на месте. Если вы уже там, встаньте на угол участка.".tr }
        if let notice = model.notice { return notice.tr }
        switch model.fix?.way {
        case .gps?: return "Примерно, по GPS. Встаньте на угол участка — линия сядет точнее.".tr
        case .corner?: return "Отметьте второй угол — выправится и поворот.".tr
        case .corners?: return "Забор ставить по этой линии можно только после замера геодезиста.".tr
        case nil: return "Медленно поведите телефоном по земле.".tr
        }
    }

    // MARK: Кнопки

    private var asksCorner: Bool { keep != nil && model.needsCorner }

    private var onCorner: some View {
        PrimaryButton(title: "Я на углу", icon: "mappin.and.ellipse") { model.problem = nil; choosing = true }
    }

    private var cornersAgain: some View {
        MaketButton(title: "Начать углы заново", icon: nil, primary: false, fill: true) { choosing = false; model.forget() }
    }

    @ViewBuilder private var buttons: some View {
        if model.lost {
            MaketButton(title: "Перезапустить камеру", icon: "arrow.clockwise", primary: false, fill: true) { model.restart() }
        } else if model.houseShown {
            if model.houseMoved, let placed = model.placed, let keep {
                PrimaryButton(title: "Оставить дом здесь", icon: "checkmark") { keep(placed); model.kept(); Haptics.success() }
            } else if asksCorner { onCorner }
            HStack(spacing: 8) {
                small("Повернуть", "rotate.right") { model.turnHouse() }
                small("Поставить ко мне", "arrow.down.to.line") { model.bringHere() }
                small(model.plan == nil ? "Убрать" : "Граница", model.plan == nil ? "eye.slash" : "square.dashed") { model.hideHouse() }
            }
        } else {
            if let plan = model.plan, model.matches.count < plan.corners.count { onCorner }
            if !model.matches.isEmpty, model.problem != nil || model.matches.count == model.plan?.corners.count { cornersAgain }
            if model.house != nil {
                Button { Haptics.tap(); Task { await model.showHouse() } } label: { SecondaryActionLabel(title: "Дом в полный рост", icon: "house") }
                    .buttonStyle(PressScaleStyle(scale: 0.98)).disabled(model.building)
            }
        }
    }

    /// Какой это угол: предложенный — первым и жёлтым.
    @ViewBuilder private var corners: some View {
        if let plan = model.plan {
            let near = model.suggested
            HStack(spacing: 14) {
                SiteCornersPlan(plan: plan, near: near, done: Set(model.matches.keys)) { pick($0) }
                    .frame(width: 128, height: 128)
                VStack(alignment: .leading, spacing: 8) {
                    Text("На каком вы углу?").font(.headline).foregroundStyle(Theme.onScene)
                    MaketButton(title: String(format: "На угле %lld".tr, near + 1), icon: nil, fill: true) { pick(near) }
                    MaketButton(title: "Назад", icon: nil, primary: false, fill: true) { choosing = false }
                }
            }
            if !model.matches.isEmpty { cornersAgain }
        }
    }

    private func pick(_ corner: Int) {
        choosing = false
        model.stand(on: corner)
    }

    private func small(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.headline.weight(.semibold)).accessibilityHidden(true)
                Text(verbatim: title.tr).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Theme.onScene)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Theme.onScene.opacity(0.1), in: MaketPlate(limit: 13))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

private struct SitePanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16).frame(maxWidth: .infinity)
            .background(Theme.bar, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .environment(\.colorScheme, .dark)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.horizontal, 10).padding(.bottom, 8)
            .readableWidth(560)
    }
}

/// План участка с номерами углов: касание — «я здесь».
private struct SiteCornersPlan: View {
    let plan: ParcelPlan
    let near: Int
    let done: Set<Int>
    let pick: (Int) -> Void

    var body: some View {
        GeometryReader { box in
            let points = Self.fit(plan.polygon, box.size)
            ZStack {
                Path { path in path.addLines(points); path.closeSubpath() }.stroke(Theme.sceneAccent, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                ForEach(points.indices, id: \.self) { index in
                    Button { Haptics.tap(); pick(index) } label: {
                        Text(verbatim: "\(index + 1)").font(.system(size: 14, weight: .bold)).foregroundStyle(index == near ? Theme.onAccent : Theme.onScene)
                            .frame(width: 26, height: 26).background(index == near ? Theme.fill : Theme.darkGlass, in: Circle())
                            .overlay(Circle().strokeBorder(done.contains(index) ? Theme.success : Theme.onScene.opacity(0.6), lineWidth: 1.5))
                            .frame(width: 44, height: 44).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .position(points[index])
                    .accessibilityLabel(Text("Угол \(index + 1)"))
                }
            }
        }
    }

    private static func fit(_ polygon: [SIMD2<Double>], _ size: CGSize) -> [CGPoint] {
        let xs = polygon.map(\.x), ys = polygon.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let low = ys.min(), let high = ys.max() else { return [] }
        let margin = 18.0, k = min((size.width - margin * 2) / max(1, right - left), (size.height - margin * 2) / max(1, high - low))
        let dx = (size.width - (right - left) * k) / 2, dy = (size.height - (high - low) * k) / 2
        return polygon.map { CGPoint(x: dx + ($0.x - left) * k, y: dy + (high - $0.y) * k) }
    }
}
