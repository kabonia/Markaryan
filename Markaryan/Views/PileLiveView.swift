import SwiftUI
import ARKit
import RealityKit

// MARK: - Куча в камере: обошли — кубы на экране
// iPhone Pro видит саму поверхность: золотая сетка лежит на песке, кубы растут, пока человек идёт вокруг, круг замкнулся — готово.
// Обычный iPhone видит землю: точки ставят по низу кучи, высота выходит из откоса материала. Счёт — `MeshMeasure` и Core/PileLive.swift.

@MainActor final class PileLooker: ObservableObject {
    /// Что насчитали к этой секунде.
    struct Count: Equatable {
        var volume: Double
        var height: Double
        var area: Double
        var pit: Bool
    }

    @Published private(set) var count: Count?
    @Published private(set) var trail = CircleTrail()
    /// Прицел стоит на куче, счёт идёт.
    @Published private(set) var isOn = false
    /// Секунды идут, а кучи под прицелом не видно.
    @Published private(set) var isLost = false
    /// Точки по низу — обычный iPhone.
    @Published private(set) var dots: [P3] = []
    @Published var pit = false { didSet { if pit != oldValue { redraw() } } }

    /// Золотая сетка: рисуется каждый кадр, экран от неё не перерисовывается.
    private(set) var net: [[P3]] = []
    private(set) var toe: [P3] = []

    let hasMesh = CameraStage.hasMesh
    var material: PileMaterial = .at(0)

    private weak var stage: CameraStage?
    private var seed: P2?
    private var busy = false
    private var missed = 0
    private var volumes: [Double] = []

    func start(_ stage: CameraStage) {
        self.stage = stage
        stage.onTick = { [weak self] frame in self?.look(frame) }
        stage.remembers = { [weak self] in self.map { $0.isOn || !$0.dots.isEmpty } ?? false }
        stage.onFresh = { [weak self] in self?.again() }
    }

    // MARK: iPhone Pro — живая поверхность

    /// Это куча: считаем то, на что смотрит прицел.
    func aim() {
        guard let place = ground(any: true) else { Haptics.warning(); return }
        Haptics.tap()
        seed = P2(x: place.x, z: place.z)
        (volumes, net, toe, count, isLost, missed, trail) = ([], [], [], nil, false, 0, CircleTrail())
        isOn = true
    }

    func again() {
        (seed, isOn, isLost, count) = (nil, false, false, nil)
        (volumes, net, toe, dots, trail) = ([], [], [], [], CircleTrail())
    }

    private func look(_ frame: ARFrame) {
        guard hasMesh, isOn, let seed else { return }
        walked(CameraStage.wide(frame.camera.transform.columns.3), around: seed)
        guard !busy else { return }
        busy = true
        let reach = min(12, max(4, (toe.map { P2(x: $0.x - seed.x, z: $0.z - seed.z).length }.max() ?? 0) + 2))
        // Куски далеко от кучи не трогаем вовсе.
        let near = frame.anchors.compactMap { $0 as? ARMeshAnchor }.filter { anchor in
            let at = CameraStage.wide(anchor.transform.columns.3)
            return abs(at.x - seed.x) < reach + 3 && abs(at.z - seed.z) < reach + 3
        }
        let box = HouseBuildBox(value: near)
        Task { [weak self] in
            let made = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: PileLooker.measure(box.value, seed: seed, reach: reach)) }.value.value
            self?.take(made)
            self?.busy = false
        }
    }

    private struct Made { var count: Count; var net: [[P3]]; var toe: [P3] }

    nonisolated private static func measure(_ anchors: [ARMeshAnchor], seed: P2, reach: Double) -> Made? {
        var soup = PileSoup()
        for anchor in anchors {
            let chunk = LidarScanModel.chunk(anchor)
            let points = chunk.vertices.map { p -> P3 in
                let q = LidarMesher.apply(chunk.transform, p)
                return P3(x: Double(q.x), y: Double(q.y), z: Double(q.z))
            }
            var faces: [(Int, Int, Int)] = []
            for at in stride(from: 0, to: chunk.faces.count - 2, by: 3) {
                faces.append((Int(chunk.faces[at]), Int(chunk.faces[at + 1]), Int(chunk.faces[at + 2])))
            }
            soup.add(points, faces: faces, around: seed, inside: reach)
        }
        guard !soup.isEmpty, let found = MeshMeasure.heapOrPit(soup.vertices, triangles: soup.triangles, seed: seed) else { return nil }
        let heap = found.heap
        return Made(count: Count(volume: heap.volume, height: heap.height, area: heap.footprint, pit: found.pit),
                    net: PileNet.lines(soup.vertices, triangles: soup.triangles, toe: heap.toe), toe: heap.toe)
    }

    private func take(_ made: Made?) {
        guard isOn else { return }
        guard var count = made?.count, let made else {
            missed += 1
            if missed > 4, self.count == nil { isLost = true }
            return
        }
        (missed, isLost) = (0, false)
        // Сетка дрожит — показываем середину последних трёх счётов.
        volumes.append(count.volume)
        if volumes.count > 3 { volumes.removeFirst() }
        count.volume = volumes.sorted()[volumes.count / 2]
        (net, toe) = (made.net, made.toe)
        if self.count != count { self.count = count }
    }

    /// Сколько круга обошли: угол, с которого смотрят на середину кучи.
    private func walked(_ eye: SIMD3<Double>, around seed: P2) {
        let middle = toe.isEmpty ? seed : P2(x: toe.map(\.x).reduce(0, +) / Double(toe.count), z: toe.map(\.z).reduce(0, +) / Double(toe.count))
        let was = trail.isClosed
        var next = trail
        next.add(atan2(eye.z - middle.z, eye.x - middle.x))
        guard next.lit != trail.lit else { trail = next; return }
        trail = next
        if next.isClosed, !was { Haptics.success() }
    }

    // MARK: Обычный iPhone — точки по низу

    /// Точка под прицелом на земле (или на самой куче — `any`).
    private func ground(any: Bool) -> P3? {
        guard let stage, let view = stage.view else { return nil }
        // Прицел на куче: ровная земля нашлась бы за ней, поэтому сначала — сама поверхность под прицелом.
        let near = view.raycast(from: stage.middle, allowing: .estimatedPlane, alignment: any ? .any : .horizontal).first
        let flat = view.raycast(from: stage.middle, allowing: .existingPlaneGeometry, alignment: .horizontal).first
        if let hit = any ? near ?? flat : flat ?? near {
            let p = CameraStage.wide(hit.worldTransform.columns.3)
            return P3(x: p.x, y: p.y, z: p.z)
        }
        // Земля гладкая, поверхности не видно — продолжаем уровень прежних точек.
        guard let level = dots.last?.y, let look = stage.ray(stage.middle), look.ray.y < -0.05 else { return nil }
        let far = (level - look.eye.y) / look.ray.y
        guard far > 0, far < 25 else { return nil }
        return P3(x: look.eye.x + look.ray.x * far, y: level, z: look.eye.z + look.ray.z * far)
    }

    func put() {
        guard let place = ground(any: false) else { Haptics.warning(); return }
        Haptics.tap()
        dots.append(place)
        redraw()
    }

    func undo() {
        guard !dots.isEmpty else { return }
        dots.removeLast()
        redraw()
    }

    private var outline: [P2] { PileOutline.ordered(dots.map { P2(x: $0.x, z: $0.z) }) }

    private func redraw() {
        guard !hasMesh else { return }
        let edge = outline
        guard edge.count >= 3 else { (count, net, toe) = (nil, [], []); return }
        let level = dots.map(\.y).reduce(0, +) / Double(dots.count)
        toe = edge.map { P3(x: $0.x, y: level, z: $0.z) }
        if pit {
            net = []
            count = Count(volume: 0, height: 0, area: PileOutline.area(edge), pit: true)
        } else if let heap = PileOutline.heap(edge, angle: material.angle) {
            net = PileNet.dome(edge, ground: level, angle: material.angle)
            count = Count(volume: heap.volume, height: heap.height, area: heap.area, pit: false)
        }
    }

    /// Готово — в расчёт.
    var result: PileCount? {
        guard let count else { return nil }
        let edge = toe.map { P2(x: $0.x, z: $0.z) }
        return hasMesh ? .shot(toe: edge, volume: count.volume, height: count.height, pit: count.pit) : .shot(toe: edge, volume: nil, height: nil, pit: count.pit)
    }
}

struct PileLiveView: View {
    @Environment(\.dismiss) private var dismiss
    let material: PileMaterial
    /// Открыли из «Ямы».
    var pit = false
    let done: (PileCount) -> Void

    @StateObject private var stage = CameraStage(pace: 0.7, mesh: true)
    @StateObject private var look = PileLooker()

    var body: some View {
        CameraStageScreen(stage: stage, title: "Сколько кубов в куче", hint: hint, icon: icon, place: .pile, close: { dismiss() }) {
            ZStack {
                CameraCanvas(stage: stage) { context, screen in draw(context, screen) }
                if look.hasMesh ? !look.isOn : true { Aim(on: false) }
            }
        } bottom: {
            VStack(spacing: 10) {
                if let count = look.count { answer(count) }
                if look.hasMesh { walking } else { dotting }
            }
            .environment(\.colorScheme, .dark)
        }
        .onAppear {
            look.material = material
            look.pit = pit
            look.start(stage)
        }
        .helperScreen("Сколько кубов в куче")
    }

    private var icon: String { look.hasMesh && look.isOn ? "arrow.triangle.2.circlepath" : "scope" }

    private var hint: String? {
        if look.hasMesh {
            if !look.isOn { return pit ? "Наведите прицел на дно ямы" : "Наведите прицел на верхушку кучи" }
            if look.isLost { return "Ни кучи, ни ямы не видно. Покажите и землю вокруг" }
            if look.count == nil { return "Считаем… Держите в кадре кучу и землю вокруг" }
            return look.trail.isClosed ? nil : "Медленно идите вокруг: с каждым шагом счёт точнее"
        }
        switch look.dots.count {
        case 0: return pit ? "Наведите прицел на край ямы и поставьте точку" : "Наведите прицел на землю у низа кучи и поставьте точку"
        case 1, 2: return "Идите вокруг и ставьте точки через каждые два‑три шага"
        default: return "Чем больше точек по кругу, тем точнее"
        }
    }

    // MARK: Ответ

    private func answer(_ count: PileLooker.Count) -> some View {
        let area = count.pit && !look.hasMesh
        let main = area ? Units.area(count.area) : "≈ " + Units.volume(count.volume)
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: main).font(.system(size: 34, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.onScene)
                    .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                Text(verbatim: detail(count)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene.opacity(0.85)).lineLimit(2)
            }
            Spacer(minLength: 0)
            if look.hasMesh { TrailRing(trail: look.trail) }
        }
        .animation(.snappy, value: count)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func detail(_ count: PileLooker.Count) -> String {
        if count.pit, !look.hasMesh { return "Площадь ямы. Глубину впишете дальше".tr }
        let size = (count.pit ? "глубина" : "высота").tr + " " + Units.length(count.height)
        return Units.weight(count.volume * material.density) + " · " + size
    }

    // MARK: Кнопки

    @ViewBuilder private var walking: some View {
        if look.isOn {
            HStack(spacing: 10) {
                MaketButton(title: "Другая куча", icon: "scope", primary: false, fill: true) { look.again() }
                MaketButton(title: "Готово", icon: "checkmark", primary: true, fill: true, action: finish).disabled(look.count == nil)
            }
        } else {
            MaketButton(title: pit ? "Считать эту яму" : "Считать эту кучу", icon: "scope", fill: true) { look.aim() }.disabled(stage.problem != nil)
        }
    }

    private var dotting: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if !look.dots.isEmpty {
                    CircleGlassButton("arrow.uturn.backward", label: "Убрать точку", tone: .dark) { look.undo() }
                }
                MaketButton(title: "Точка", icon: "plus", primary: look.dots.count < 5, fill: true) { look.put() }.disabled(stage.problem != nil)
                if look.count != nil { MaketButton(title: "Готово", icon: "checkmark", primary: look.dots.count >= 5, fill: true, action: finish) }
            }
            if look.dots.isEmpty {
                Text("Этот iPhone видит землю, а не саму кучу: высоту посчитаем по тому, как ложится материал.").font(.footnote).foregroundStyle(Theme.onScene.opacity(0.85))
                    .multilineTextAlignment(.center).padding(.horizontal, 12).padding(.vertical, 8).background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private func finish() {
        guard let result = look.result else { Haptics.warning(); return }
        Haptics.success()
        done(result)
        dismiss()
    }

    // MARK: Рисунок

    private func draw(_ context: GraphicsContext, _ screen: ScreenView) {
        func place(_ p: P3) -> SIMD3<Double> { SIMD3(p.x, p.y, p.z) }
        var net = Path()
        for line in look.net {
            var last: CGPoint?
            for point in line {
                let at = screen.point(place(point))
                if let at, let from = last { net.move(to: from); net.addLine(to: at) }
                last = at
            }
        }
        context.stroke(net, with: .color(Theme.sceneAccent.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        if look.toe.count >= 3 {
            var edge = Path(), last = look.toe.last.flatMap { screen.point(place($0)) }
            for point in look.toe {
                let at = screen.point(place(point))
                if let at, let from = last { edge.move(to: from); edge.addLine(to: at) }
                last = at
            }
            context.stroke(edge, with: .color(Theme.onScene), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        for dot in look.dots {
            guard let at = screen.point(place(dot)) else { continue }
            let box = CGRect(x: at.x - 9, y: at.y - 9, width: 18, height: 18)
            context.fill(Path(ellipseIn: box.insetBy(dx: -3, dy: -3)), with: .color(.black.opacity(0.35)))
            context.fill(Path(ellipseIn: box), with: .color(Theme.sceneAccent))
        }
    }
}
