import ARKit
import AVFoundation
import Combine
import RealityKit
import SwiftUI

// MARK: - «Снять двор»: обойти участок вдоль забора с телефоном в руках
// Начинают у входной двери — так двор сразу встаёт вокруг дома на свои места. Дальше просто идут: граница пишется сама,
// деревья и террасу отмечают по дороге. Лидар не нужен. Правила границы — Core/LiveHouse.swift (`LiveYard`, `YardFrame`).

@MainActor final class YardScanModel: NSObject, ObservableObject, ARSessionDelegate {
    enum Step: Equatable { case door, walk, terrace, done }

    @Published private(set) var step = Step.door
    /// Камера поняла, где она: можно начинать и отмечать.
    @Published private(set) var ready = false
    @Published private(set) var problem: String?
    @Published private(set) var failed = false
    /// Камера давно не узнаёт место: дальше решает человек.
    @Published private(set) var lost = false
    @Published private(set) var access = AVCaptureDevice.authorizationStatus(for: .video)
    /// Всё — в метрах плана.
    @Published private(set) var path: [PlanPoint] = []
    @Published private(set) var terrace: [PlanPoint] = []
    @Published private(set) var trees: [LiveYard.Tree] = []
    @Published private(set) var here: PlanPoint?
    @Published private(set) var loop = false

    /// Дверь, от которой меряем: отмечена на схеме. Дверей на улицу несколько — человек выбирает, у какой встать.
    @Published private(set) var site: WalkSite?
    let doors: [UUID]
    /// Контуры комнат первого этажа — дом на схеме.
    let house: [[PlanPoint]]
    private let plans: [FloorPlan]
    /// Как стоит дом: по нему двор найдёт своё место, когда комнаты поправят.
    private var base: YardBase?
    private(set) var arView: ARView?
    private var frame: YardFrame?
    private var timer: AnyCancellable?
    private var ground: Float?
    private var trail: [AnchorEntity] = []
    /// Колышки у деревьев, по порядку.
    private var pegs: [AnchorEntity] = []
    private var lastSpot: SIMD3<Float>?
    private var refusal: Task<Void, Never>?
    private var search: Task<Void, Never>?

    /// Точка пути — через полметра: чаще рука дрожит, реже теряются углы.
    private static let spacing = 0.5

    static var supported: Bool { ARWorldTrackingConfiguration.isSupported }

    init(plans: [FloorPlan], sample: LiveYard? = nil) {
        self.plans = plans
        site = LiveHouse.entrance(plans: plans)
        doors = LiveHouse.doors(plans: plans)
        let whole = Apartment(id: UUID(), name: "", rooms: plans)
        let level = whole.levels.filter { $0 >= 0 }.min()
        house = level.map { ApartmentLayout(whole, level: $0).rooms.map(\.plan.outline) } ?? []
        super.init()
        if let sample {
            path = sample.border
            terrace = sample.terrace
            trees = sample.trees
            step = .done
        }
    }

    /// Что получилось: углы вместо дрожащей линии.
    var yard: LiveYard {
        let border = step == .done && trail.isEmpty && path.count < 13 ? path : LiveYard.corners(LiveYard.closed(path))
        return LiveYard(border: border, terrace: terrace.count > 3 ? LiveYard.corners(LiveYard.closed(terrace), tolerance: 0.3) : [], trees: trees, base: base)
    }

    var walked: Double { zip(path, path.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } }
    /// Есть что сохранить.
    var enough: Bool { LiveYard.enough(path) }

    // MARK: Камера

    func ask() {
        switch access {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { _ in
                Task { @MainActor in self.access = AVCaptureDevice.authorizationStatus(for: .video) }
            }
        case .denied, .restricted:
            MaketCamera.openSettings(from: .yardScan)
        default: break
        }
    }

    func start(_ view: ARView) {
        arView = view
        failed = false
        view.session.delegate = self
        view.session.run(Self.config, options: [.resetTracking, .removeExistingAnchors])
        timer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func stop() {
        timer?.cancel()
        timer = nil
        waitForPlace(false)
        arView?.session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private static var config: ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        return config
    }

    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let message: String?
        let normal: Bool
        var searching = false
        switch camera.trackingState {
        case .normal: normal = true; message = nil
        case .limited(.excessiveMotion): normal = false; message = "Идите медленнее"
        case .limited(.insufficientFeatures): normal = false; message = "Темно или нечего разглядеть. Наведите телефон на дом или забор"
        case .limited(.relocalizing): normal = false; searching = true; message = "Наведите камеру туда, где уже снимали, — продолжим с того же места"
        default: normal = false; message = "Поводите телефоном: камера осматривается"
        }
        Task { @MainActor [searching] in
            self.ready = normal
            self.problem = message
            self.waitForPlace(searching)
        }
    }

    /// Место ищем четверть минуты, потом предлагаем закончить или начать заново.
    private func waitForPlace(_ on: Bool) {
        guard on else {
            search?.cancel()
            search = nil
            lost = false
            return
        }
        guard search == nil else { return }
        search = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { self?.lost = true }
        }
    }

    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.ready = false
            self.failed = true
            self.problem = "Камера остановилась."
        }
    }

    // MARK: Обход

    private var camera: simd_float4x4? { arView?.session.currentFrame?.camera.transform }

    /// Дверь на схеме не та, у которой стоит человек.
    func nextDoor() {
        guard let at = site?.door.flatMap({ doors.firstIndex(of: $0.id) }) else { return }
        site = LiveHouse.entrance(plans: plans, door: doors[(at + 1) % doors.count])
        Haptics.selection()
    }

    /// Спиной к двери: отсюда камера знает, где дом и куда «наружу».
    func begin() {
        guard ready, let camera, let site else { return }
        let look = -SIMD3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z), spot = camera.columns.3
        guard let frame = YardFrame(start: PlanPoint(x: Double(spot.x), y: Double(spot.z)), look: PlanPoint(x: Double(look.x), y: Double(look.z)), site: site) else {
            refuse("Поднимите телефон: он должен смотреть вперёд, а не в землю")
            return
        }
        self.frame = frame
        base = YardBase(plans, door: site.door?.id)
        path = []
        terrace = []
        trees = []
        loop = false
        lastSpot = nil
        Haptics.success()
        withAnimation(.snappy) { step = .walk }
    }

    private func tick() {
        guard step == .walk || step == .terrace, ready, let frame, let camera else { return }
        let spot = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
        let point = frame.plan(PlanPoint(x: Double(spot.x), y: Double(spot.z)))
        here = point
        findGround(spot.y)
        // Пока идут к забору или к террасе, линии нет: она начинается с «Я у забора» и «Я у террасы». Круг замкнут — граница готова.
        guard walking, step == .terrace || !loop else { return }
        let line = step == .walk ? path : terrace
        if let last = line.last, last.distance(to: point) < (step == .walk ? Self.spacing : 0.3) { return }
        if step == .walk { path.append(point) } else { terrace.append(point) }
        draw(to: spot)
        if step == .walk, !loop, LiveYard.isLoop(path) {
            loop = true
            Haptics.success()
        }
    }

    /// Линия пишется. До первой точки человек только подходит к забору или к террасе.
    @Published private(set) var walking = false

    func arrived() {
        guard ready else { return }
        if step == .terrace { terrace = [] }
        lastSpot = nil
        walking = true
        Haptics.success()
    }

    func toTerrace() {
        walking = false
        withAnimation(.snappy) { step = .terrace }
    }

    /// Терраса готова или передумали. Круг ещё не замкнут — обратно к забору, и граница продолжится оттуда.
    func backToFence() {
        if terrace.count < 4 { terrace = [] }
        walking = loop
        withAnimation(.snappy) { step = .walk }
    }

    /// Дерево под крестиком: ствол у земли.
    func tree(leafy: Bool) {
        guard let spot = aim(), let frame else {
            refuse("Наведите крестик на землю у ствола")
            return
        }
        let place = frame.plan(PlanPoint(x: Double(spot.x), y: Double(spot.z)))
        trees.append(LiveYard.Tree(x: place.x, y: place.y, height: leafy ? 7 : 12, leafy: leafy))
        mark(spot)
        Haptics.success()
    }

    func undoTree() {
        guard !trees.isEmpty else { return }
        trees.removeLast()
        pegs.popLast()?.removeFromParent()
        Haptics.tap()
    }

    func finish() {
        stop()
        Haptics.success()
        withAnimation(.snappy) { step = .done }
    }

    func again() {
        (trail + pegs).forEach { $0.removeFromParent() }
        trail = []
        pegs = []
        path = []
        terrace = []
        trees = []
        loop = false
        walking = false
        ground = nil
        here = nil
        problem = nil
        withAnimation(.snappy) { step = .door }
    }

    private func refuse(_ text: String) {
        problem = text
        Haptics.warning()
        refusal?.cancel()
        refusal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, self?.problem == text { self?.problem = nil }
        }
    }

    // MARK: Земля и линия на ней

    /// Земля — самая близкая к ногам площадка: на 0,8–2,2 м ниже телефона.
    private func findGround(_ eye: Float) {
        var lowest: Float?
        for case let plane as ARPlaneAnchor in arView?.session.currentFrame?.anchors ?? [] {
            let y = plane.transform.columns.3.y
            guard eye - y > 0.8, eye - y < 2.2 else { continue }
            lowest = min(lowest ?? y, y)
        }
        ground = lowest ?? ground ?? (eye - 1.45)
    }

    private func aim() -> SIMD3<Float>? {
        guard ready, let view = arView else { return nil }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if let hit = view.raycast(from: center, allowing: .estimatedPlane, alignment: .any).first?.worldTransform.columns.3 { return SIMD3(hit.x, hit.y, hit.z) }
        guard let y = ground, let ray = view.ray(through: center), ray.direction.y < -0.05 else { return nil }
        let t = (y - ray.origin.y) / ray.direction.y
        return t > 0 && t < 18 ? ray.origin + ray.direction * t : nil
    }

    /// Золотая линия на земле там, где прошли.
    private func draw(to spot: SIMD3<Float>) {
        let floor: Float = ground ?? (spot.y - 1.45)
        let foot = SIMD3<Float>(spot.x, floor, spot.z)
        defer { lastSpot = foot }
        guard let view = arView, let last = lastSpot else { return }
        let delta = foot - last, length = simd_length(delta)
        guard length > 0.05, length < 4 else { return }
        let anchor = AnchorEntity(world: (foot + last) / 2)
        let line = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.07, 0.02, length)), materials: [UnlitMaterial(color: Brand.markFill)])
        line.orientation = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: simd_normalize(delta))
        anchor.addChild(line)
        view.scene.addAnchor(anchor)
        trail.append(anchor)
    }

    private func mark(_ spot: SIMD3<Float>) {
        guard let view = arView else { return }
        let anchor = AnchorEntity(world: spot)
        let peg = ModelEntity(mesh: .generateBox(size: SIMD3<Float>(0.07, 0.9, 0.07)), materials: [UnlitMaterial(color: Brand.markFill)])
        peg.position.y = 0.45
        anchor.addChild(peg)
        view.scene.addAnchor(anchor)
        pegs.append(anchor)
    }
}

private struct YardCamera: UIViewRepresentable {
    let model: YardScanModel
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        model.start(view)
        return view
    }
    func updateUIView(_ view: ARView, context: Context) {}
    static func dismantleUIView(_ view: ARView, coordinator: ()) { view.session.pause() }
}

// MARK: - Экран

struct YardScanScreen: View {
    @StateObject private var model: YardScanModel
    @State private var treeAsk = false
    @State private var erasing: Erase?
    private let done: (LiveYard?) -> Void

    /// Обход уже есть, а его стирают: выйти или начать сначала.
    private enum Erase { case leave, again }

    @MainActor init(plans: [FloorPlan], sample: LiveYard? = nil, done: @escaping (LiveYard?) -> Void) {
        _model = StateObject(wrappedValue: YardScanModel(plans: plans, sample: sample))
        self.done = done
    }

    var body: some View {
        Group {
            if model.step == .done { result }
            else if !YardScanModel.supported || model.site == nil { unsupported }
            else if model.access != .authorized { permission }
            else { camera }
        }
        .onDisappear { model.stop() }
        .confirmationDialog("Стереть обход?", isPresented: Binding(get: { erasing != nil }, set: { if !$0 { erasing = nil } }), titleVisibility: .visible) {
            if model.enough, model.step != .done { Button("Закончить здесь") { model.finish() } }
            if erasing == .leave { Button("Стереть", role: .destructive) { done(nil) } }
            if erasing == .again { Button("Начать заново", role: .destructive) { again() } }
            Button("Отмена", role: .cancel) {}
        }
        .holdsScreen(!model.path.isEmpty)
        .helperScreen("Снять двор")
        .hidesAssistantOrb()
    }

    // MARK: Съёмка

    private var camera: some View {
        ZStack {
            YardCamera(model: model).ignoresSafeArea()
            if model.step == .walk, model.walking {
                Image(systemName: "plus").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.5), radius: 4).accessibilityHidden(true)
            }
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    close
                    hint
                }
                Spacer(minLength: 0)
                map.frame(width: side, height: side).frame(maxWidth: .infinity, alignment: .trailing)
                controls
            }
            .padding(14)
        }
        .confirmationDialog(Text("Какое дерево?"), isPresented: $treeAsk, titleVisibility: .visible) {
            Button("Лиственное") { model.tree(leafy: true) }
            Button("Хвойное") { model.tree(leafy: false) }
            if !model.trees.isEmpty { Button("Убрать последнее", role: .destructive) { model.undoTree() } }
        }
    }

    private func again() {
        let view = model.step == .done ? nil : model.arView
        model.again()
        if let view { model.start(view) }
    }

    /// Готовый двор крестик не теряет, начатый обход — спрашивает.
    private func leave() {
        if model.step == .done { done(model.yard) } else if model.path.count > 8 { erasing = .leave } else { done(nil) }
    }

    private var close: some View {
        Button { Haptics.tap(); leave() } label: {
            Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                .frame(width: 48, height: 48).background(Color.black.opacity(0.78), in: Circle())
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(Text("Закрыть"))
    }

    private var hint: some View {
        Text((model.problem ?? words).tr).maketFont(18, .semibold).foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18).padding(.vertical, 13)
            .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .animation(.snappy, value: model.problem)
            .accessibilityAddTraits(.updatesFrequently)
    }

    /// Что делать прямо сейчас — одной фразой.
    private var words: String {
        switch model.step {
        case .door, .done: return model.doors.count > 1 ? "Встаньте у отмеченной двери спиной к дому" : "Встаньте у входной двери спиной к дому"
        case .terrace: return model.walking ? "Обойдите террасу по краю" : "Подойдите к террасе"
        case .walk:
            if model.loop { return "Круг замкнут. Нажмите «Готово»" }
            if model.walking { return "Идите вдоль забора по кругу" }
            return model.path.isEmpty ? "Подойдите к забору" : "Вернитесь к забору, где остановились"
        }
    }

    @ViewBuilder private var controls: some View {
        if model.failed || model.lost {
            VStack(spacing: 10) {
                if model.enough { PrimaryButton(title: "Закончить здесь", icon: "checkmark") { model.finish() } }
                MaketButton(title: "Начать заново", icon: "arrow.counterclockwise", primary: !model.enough, fill: true) {
                    if model.path.count > 8 { erasing = .again } else { again() }
                }
            }
        } else {
            switch model.step {
            case .door, .done:
                VStack(spacing: 10) {
                    if model.doors.count > 1 { MaketButton(title: "Другая дверь", icon: "door.left.hand.closed", primary: false, fill: true) { model.nextDoor() } }
                    PrimaryButton(title: "Я у двери", icon: "door.left.hand.open") { model.begin() }.disabled(!model.ready)
                }
            case .terrace where !model.walking:
                HStack(spacing: 8) {
                    CameraStripButton(symbol: "chevron.left", title: "Назад") { model.backToFence() }
                    PrimaryButton(title: "Я у террасы", icon: "square.dashed") { model.arrived() }.disabled(!model.ready)
                }
                .yardPlate()
            case .terrace:
                PrimaryButton(title: "Терраса готова", icon: "checkmark") { Haptics.success(); model.backToFence() }
            case .walk where !model.walking:
                HStack(spacing: 8) {
                    PrimaryButton(title: "Я у забора", icon: "figure.walk") { model.arrived() }.disabled(!model.ready)
                    if model.enough { CameraStripButton(symbol: "checkmark", title: "Готово") { model.finish() } }
                }
                .yardPlate()
            case .walk:
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: Units.length(model.walked, digits: 0)).maketFont(28, .semibold, relativeTo: .title, digits: true).foregroundStyle(Theme.onScene)
                        .padding(.horizontal, 4)
                    HStack(spacing: 8) {
                        CameraStripButton(symbol: "tree", title: "Дерево", enabled: model.ready) { treeAsk = true }
                        PrimaryButton(title: "Готово", icon: "checkmark") { model.finish() }.disabled(!model.enough)
                        CameraStripButton(symbol: "square.dashed", title: "Терраса", enabled: model.ready) { model.toTerrace() }
                    }
                }
                .yardPlate()
            }
        }
    }

    /// У двери схема крупнее: на ней ищут, у какой двери встать.
    private var side: CGFloat { model.step == .door ? 200 : 148 }

    private var map: some View {
        YardMap(house: model.house, border: model.path, terrace: model.terrace, trees: model.trees, here: model.here, door: model.step == .door ? model.site : nil, closed: false)
            .padding(8)
            .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityHidden(true)
    }

    // MARK: Итог

    private var result: some View {
        let yard = model.yard
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    Text("Двор в телефоне").maketFont(32, .bold, relativeTo: .largeTitle).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    close
                }
                YardMap(house: model.house, border: yard.border, terrace: yard.terrace, trees: yard.trees, here: nil, closed: true)
                    .frame(height: 320).padding(16)
                    .background(Color(red: 0.16, green: 0.24, blue: 0.13), in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    row("Участок", AppLanguage.isRussian ? CalculationEngine.format((yard.sotkas * 10).rounded() / 10) + " сот." : Units.area(yard.area, digits: 0))
                    row("Забор", Units.length(yard.length, digits: 0))
                    if !yard.terrace.isEmpty { row("Терраса", Units.area(LiveYard.area(yard.terrace), digits: 0)) }
                    if !yard.trees.isEmpty { row("Деревья", "\(yard.trees.count)") }
                }
                .padding(.horizontal, 16)
                .softCard()
                PrimaryButton(title: "Показать двор", icon: "house") { done(yard) }
                Button("Снять заново") { erasing = .again }.buttonStyle(.quiet).frame(maxWidth: .infinity)
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title.tr).maketFont(17, .regular).foregroundStyle(Theme.ink)
            Spacer()
            Text(verbatim: value).maketFont(17, .semibold, digits: true).foregroundStyle(Theme.ink)
        }
        .frame(minHeight: 52)
        .overlay(alignment: .top) { if title != "Участок" { Rectangle().fill(Theme.hairline).frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }

    // MARK: Без камеры

    private var permission: some View {
        page {
            MaketEmptyState(clip: "ruler", title: "Нужна камера", text: "Обойдите участок с телефоном: он сам запомнит забор и деревья. Видео не записывается.",
                            button: model.access == .notDetermined ? "Включить камеру" : "Открыть настройки", icon: "camera") { model.ask() }
        }
    }

    private var unsupported: some View {
        page {
            MaketEmptyState(clip: "ruler", title: "Снять двор здесь не получится", text: "На этом устройстве камера не меряет расстояния. Двор показан примерно, строить на нём можно.",
                            button: "Понятно", icon: "checkmark") { done(nil) }
        }
    }

    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                close
                content()
            }
            .padding(20).readableWidth()
        }
        .screenBackground()
    }
}

private extension View {
    /// Тёмная подложка под кнопками поверх камеры.
    func yardPlate() -> some View { padding(12).background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 28, style: .continuous)) }
}

// MARK: - Схема участка сверху

private struct YardMap: View {
    let house: [[PlanPoint]]
    let border: [PlanPoint]
    let terrace: [PlanPoint]
    let trees: [LiveYard.Tree]
    let here: PlanPoint?
    /// Дверь, у которой встать, и стрелка наружу.
    var door: WalkSite?
    let closed: Bool

    var body: some View {
        Canvas { context, size in
            let all = house.flatMap { $0 } + border + terrace + trees.map { PlanPoint(x: $0.x, y: $0.y) } + (here.map { [$0] } ?? [])
                + (door.map { [$0.center + $0.out * 2.6] } ?? [])
            guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(), let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else { return }
            let scale = min(size.width / max(maxX - minX, 6), size.height / max(maxY - minY, 6)) * 0.94
            func spot(_ p: PlanPoint) -> CGPoint {
                CGPoint(x: size.width / 2 + (p.x - (minX + maxX) / 2) * scale, y: size.height / 2 + (p.y - (minY + maxY) / 2) * scale)
            }
            func line(_ points: [PlanPoint], close: Bool) -> Path {
                var path = Path()
                guard let first = points.first else { return path }
                path.move(to: spot(first))
                for point in points.dropFirst() { path.addLine(to: spot(point)) }
                if close { path.closeSubpath() }
                return path
            }
            if closed { context.fill(line(border, close: true), with: .color(Color(red: 0.36, green: 0.52, blue: 0.26))) }
            context.fill(line(terrace, close: true), with: .color(Color(red: 0.62, green: 0.42, blue: 0.24)))
            for room in house { context.fill(line(room, close: true), with: .color(.white.opacity(0.92))) }
            context.stroke(line(border, close: closed), with: .color(Theme.accent), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            if let door {
                let tip = door.center + door.out * 2.2, half = door.along * max(0.6, door.doorWidth / 2)
                context.stroke(line([door.center - half, door.center + half], close: false), with: .color(Theme.accent), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                for wing in [door.along * 0.6, door.along * -0.6] {
                    context.stroke(line([door.center + door.out * 0.7, tip, tip - door.out * 0.7 + wing], close: false), with: .color(Theme.accent),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
            }
            for tree in trees {
                let p = spot(PlanPoint(x: tree.x, y: tree.y)), r = max(5, (tree.leafy ? 1.9 : 1.5) * scale)
                context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                             with: .color(tree.leafy ? Color(red: 0.55, green: 0.75, blue: 0.36) : Color(red: 0.16, green: 0.42, blue: 0.26)))
            }
            if let here {
                let p = spot(here)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(.white))
                context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(Theme.accent))
            }
        }
    }
}
