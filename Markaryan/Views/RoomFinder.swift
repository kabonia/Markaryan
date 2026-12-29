import SwiftUI
import ARKit

// MARK: - Какая это комната и где в ней телефон
// Камера видит стены, `PlanLocator` кладёт на них планы комнат объекта: какая подошла лучше — в той и стоим. Комната
// симметричная — «Повернуть» перебирает подходящие положения; стен камере не хватило — человек сам показывает два угла одной
// стены. Угадали или нет, снимать можно всегда: без комнаты просто не будет точного места.

@MainActor final class RoomFinder: ObservableObject {
    enum Phase: Equatable {
        /// Стен пока мало.
        case looking
        /// Легла; `sure` — без сомнений.
        case found(sure: Bool)
    }

    @Published private(set) var phase = Phase.looking
    @Published private(set) var room: UUID?
    /// Сколько положений подходит: больше одного — есть что повернуть.
    @Published private(set) var options = 0
    /// Идёт показ углов руками: какой угол ждём.
    @Published private(set) var corner: Corner?
    /// Стен давно не находим — пора предложить показать их самому.
    @Published private(set) var needsHelp = false

    enum Corner: Equatable { case left(wall: Int), right(wall: Int) }

    private(set) var walls: [RoomWall] = []
    private(set) var fit: PlanLocator.Fit?
    /// Высота пола в камере; пола ещё не видели — на уровне груди от него.
    private(set) var floor = -1.4
    private(set) var floorSeen = false

    private struct Entry: Sendable { let id: UUID; let walls: [RoomWall] }
    private var rooms: [Entry] = []
    private var picked = false
    private var byHand = false
    private var fits: [PlanLocator.Fit] = []
    private var busy = false
    private var misses = 0
    private var lastRun = 0.0
    private var firstCorner: PlanPoint?

    /// `first` — комната, откуда пришли: её и ищем, пока человек не выберет другую.
    func start(_ plans: [FloorPlan], first: UUID?, on stage: CameraStage) {
        stage.remembers = { [weak self] in self?.fit != nil }
        stage.onFresh = { [weak self] in
            self?.lose()
            self?.floorSeen = false
        }
        guard rooms.isEmpty else { return }
        rooms = plans.map { Entry(id: $0.id, walls: RoomWalls.list($0)) }.filter { $0.walls.count >= 3 }
        picked = first != nil && rooms.contains { $0.id == first }
        if picked || rooms.count == 1 { choose(picked ? first : rooms.first?.id) }
    }

    var hasRooms: Bool { !rooms.isEmpty }
    /// Эту комнату камера может узнать: у неё есть стены.
    func knows(_ id: UUID) -> Bool { rooms.contains { $0.id == id } }

    /// Комнату назвал человек.
    func pick(_ id: UUID) {
        picked = true
        guard id != room || byHand else { return }
        choose(id)
        lose()
    }

    private func choose(_ id: UUID?) {
        room = id
        walls = rooms.first { $0.id == id }?.walls ?? []
    }

    private func lose() {
        fit = nil
        fits = []
        options = 0
        byHand = false
        corner = nil
        phase = .looking
        misses = 0
        needsHelp = false
    }

    /// Легла не той стороной — следующее подходящее положение.
    func turn() {
        guard let fit, let at = fits.firstIndex(where: { $0.pose.isNear(fit.pose) }), fits.count > 1 else { return }
        take(fits[(at + 1) % fits.count], sure: true)
    }

    // MARK: Кадр

    func tick(_ frame: ARFrame) {
        let eye = frame.camera.transform.columns.3
        guard frame.timestamp - lastRun > (fit == nil ? 0.5 : 1.5), !busy else { return }
        lastRun = frame.timestamp
        let here = PlanPoint(x: Double(eye.x), y: Double(eye.z))
        lookAtFloor(frame, eye: Double(eye.y))
        guard !byHand else { return }
        let planes = frame.anchors.compactMap { $0 as? ARPlaneAnchor }
        let seen = planes.compactMap { Self.wall($0, eye: here) }, doors = planes.compactMap(Self.opening)
        let list = picked ? rooms.filter { $0.id == room } : rooms
        guard seen.count >= 2, !list.isEmpty else { miss(); return }
        busy = true
        Task.detached(priority: .userInitiated) {
            let found = list.map { (id: $0.id, fits: PlanLocator.find($0.walls, seen: seen, eye: here, doors: doors)) }.filter { !$0.fits.isEmpty }
            await MainActor.run { self.settle(found) }
        }
    }

    private func settle(_ found: [(id: UUID, fits: [PlanLocator.Fit])]) {
        busy = false
        guard !byHand, corner == nil else { return }
        let ranked = found.sorted { ($0.fits.first?.score ?? 0) > ($1.fits.first?.score ?? 0) }
        guard var best = ranked.first, let score = best.fits.first?.score else { miss(); return }
        // В другую комнату переходим, только если она подходит заметно лучше: у соседних бывают похожие углы.
        if let room, best.id != room, let same = ranked.first(where: { $0.id == room }), score - (same.fits.first?.score ?? 0) < 0.15 { best = same }
        if best.id != room { choose(best.id); fit = nil }
        fits = best.fits
        if options != fits.count { options = fits.count }
        // Уже легла — держимся того же положения, иначе план прыгал бы между похожими.
        let near = fit.flatMap { old in fits.first { $0.pose.isNear(old.pose) } }
        guard let next = near ?? fits.first, next.score >= (fit == nil ? 0.5 : 0.35) else { miss(); return }
        misses = 0
        let sureRoom = picked || rooms.count == 1 || ranked.count == 1 || score - (ranked.dropFirst().first?.fits.first?.score ?? 0) >= 0.1
        take(next, sure: near != nil && phase == .found(sure: true) || PlanLocator.isSure(fits) && sureRoom)
    }

    private func take(_ next: PlanLocator.Fit, sure: Bool) {
        let first = fit == nil
        fit = next
        needsHelp = false
        let now = Phase.found(sure: sure)
        if phase != now { phase = now }
        if first { Haptics.success() }
    }

    private func miss() {
        misses += 1
        // Потеряли из виду на секунду — план остаётся: телефон помнит, где он.
        if fit == nil, misses > 14, hasRooms, !needsHelp { needsHelp = true }
    }

    // MARK: Показать углы руками

    func startCorners(wall: Int) {
        firstCorner = nil
        corner = .left(wall: wall)
    }

    func cancelCorners() { corner = nil }

    /// Точка на полу под прицелом. nil — всё хорошо, иначе — что не так (русский ключ).
    func mark(_ point: PlanPoint) -> String? {
        switch corner {
        case .left(let wall)?:
            firstCorner = point
            corner = .right(wall: wall)
            Haptics.tap()
            return nil
        case .right(let index)?:
            guard let firstCorner, let wall = walls.first(where: { $0.index == index }) else { corner = nil; return nil }
            guard let pose = PlanLocator.pose(of: wall, left: firstCorner, right: point) else {
                corner = .left(wall: index)
                return "Длина не сходится с планом. Проверьте стену и покажите углы ещё раз"
            }
            corner = nil
            byHand = true
            fits = []
            options = 0
            take(PlanLocator.Fit(pose: pose, score: 1, matches: []), sure: true)
            return nil
        case nil:
            return nil
        }
    }

    // MARK: Плоскости

    private func lookAtFloor(_ frame: ARFrame, eye: Double) {
        var best: (area: Double, y: Double)?
        for case let plane as ARPlaneAnchor in frame.anchors where plane.alignment == .horizontal {
            let y = Double(plane.transform.columns.3.y)
            guard eye - y > 0.5, eye - y < 2.6 else { continue }
            let points = plane.geometry.boundaryVertices
            let xs = points.map { Double($0.x) }, zs = points.map { Double($0.z) }
            var area = ((xs.max() ?? 0) - (xs.min() ?? 0)) * ((zs.max() ?? 0) - (zs.min() ?? 0))
            switch plane.classification {
            case .floor: area += 100
            case .table, .seat, .ceiling: continue
            default: break
            }
            // Стол тоже плоский и большой: при равных — то, что ниже.
            if area > 0.25, best == nil || area > best!.area * 1.5 || (area > best!.area * 0.4 && y < best!.y - 0.15) { best = (area, y) }
        }
        guard let best else { if !floorSeen { floor = eye - 1.4 }; return }
        floor = best.y
        floorSeen = true
    }

    /// Стена из плоскости: край на полу от угла до угла. Фасады шкафов и спинки дивана — низкие — не берём.
    private static func wall(_ plane: ARPlaneAnchor, eye: PlanPoint) -> PlanLocator.Seen? {
        guard plane.alignment == .vertical else { return nil }
        switch plane.classification {
        case .door, .window, .table, .seat, .floor, .ceiling: return nil
        default: break
        }
        let m = plane.transform, points = plane.geometry.boundaryVertices.map { m * SIMD4<Float>($0.x, $0.y, $0.z, 1) }
        guard points.count >= 3 else { return nil }
        let normal = SIMD2(Double(m.columns.1.x), Double(m.columns.1.z)), size = (normal.x * normal.x + normal.y * normal.y).squareRoot()
        guard size > 0.8 else { return nil }
        let run = PlanPoint(x: -normal.y / size, y: normal.x / size)
        let along = points.map { Double($0.x) * run.x + Double($0.z) * run.y }, heights = points.map { Double($0.y) }
        guard let from = along.min(), let to = along.max(), let low = heights.min(), let high = heights.max(), to - from > 0.4, high - low > 0.6 else { return nil }
        let centre = PlanPoint(x: Double(m.columns.3.x), y: Double(m.columns.3.z)), at = centre.x * run.x + centre.y * run.y
        return PlanLocator.Seen(centre + run * (from - at), centre + run * (to - at), eye: eye)
    }

    private static func opening(_ plane: ARPlaneAnchor) -> PlanPoint? {
        switch plane.classification {
        case .door, .window:
            let points = plane.geometry.boundaryVertices.map { plane.transform * SIMD4<Float>($0.x, $0.y, $0.z, 1) }
            guard !points.isEmpty else { return nil }
            let count = Double(points.count)
            return PlanPoint(x: points.reduce(0) { $0 + Double($1.x) } / count, y: points.reduce(0) { $0 + Double($1.z) } / count)
        default: return nil
        }
    }
}

// MARK: - Где это — на экране

/// Плашка «Ванная, стена А» и что с ней сделать: другая комната, повернуть, показать углы.
struct RoomFinderBar: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var finder: RoomFinder
    /// Уточнение после названия комнаты — уже переведено.
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(store.floorPlans.filter { finder.knows($0.id) }) { plan in
                    Button { finder.pick(plan.id) } label: {
                        if finder.room == plan.id { Label(plan.name.tr, systemImage: "checkmark") } else { Text(plan.name.tr) }
                    }
                }
                if finder.room != nil {
                    Menu {
                        ForEach(finder.walls.filter { !$0.isShort }) { wall in
                            Button(MaketWalls.title(wall.index, length: wall.length)) { finder.startCorners(wall: wall.index) }
                        }
                    } label: { Label("Показать стену самому", systemImage: "hand.point.up.left") }
                }
            } label: { place }
            if case .found = finder.phase, finder.options > 1 {
                Button { Haptics.selection(); finder.turn() } label: {
                    Label("Повернуть", systemImage: "arrow.triangle.2.circlepath").labelStyle(.titleAndIcon).font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.onScene).padding(.horizontal, 12).frame(minHeight: 48).glassSurface(in: MaketPlate(), tone: .dark)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityHint(Text("План лёг не той стороной"))
            }
        }
    }

    private var place: some View {
        HStack(spacing: 8) {
            Image(systemName: isFound ? "mappin.and.ellipse" : "viewfinder").foregroundStyle(isFound ? Theme.sceneAccent : Theme.onScene).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: name).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let detail { Text(verbatim: detail).font(.footnote).lineLimit(2).opacity(0.85) }
            }
            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).opacity(0.7).accessibilityHidden(true)
        }
        .foregroundStyle(Theme.onScene)
        .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 48)
        .glassSurface(in: MaketPlate(), tone: .dark)
        .contentShape(Rectangle())
    }

    private var isFound: Bool { if case .found = finder.phase { return true } else { return false } }

    private var name: String {
        guard let room = store.floorPlans.first(where: { $0.id == finder.room }) else { return "Какая это комната?".tr }
        return room.name.tr
    }
}

/// Два угла одной стены — когда камера сама стен не нашла: чистая, гладкая или пустая комната.
struct CornerMarkBar: View {
    @ObservedObject var finder: RoomFinder
    let stage: CameraStage
    @Binding var trouble: String?

    var body: some View {
        MaketButtonRow {
            MaketButton(title: isLeft ? "Левый угол здесь" : "Правый угол здесь", icon: "scope", fill: true) { mark() }
            MaketButton(title: "Отмена", icon: nil, primary: false) { finder.cancelCorners(); trouble = nil }
        }
        .environment(\.colorScheme, .dark)
    }

    private var isLeft: Bool { if case .left = finder.corner { return true } else { return false } }

    private func mark() {
        guard let hit = stage.ray(stage.middle), hit.ray.y < -0.05 else { trouble = "Наведите прицел на пол в углу"; Haptics.warning(); return }
        let far = (finder.floor - hit.eye.y) / hit.ray.y
        guard far > 0.2, far < 12 else { trouble = "Наведите прицел на пол в углу"; Haptics.warning(); return }
        trouble = finder.mark(PlanPoint(x: hit.eye.x + hit.ray.x * far, y: hit.eye.z + hit.ray.z * far))
        if trouble != nil { Haptics.warning() }
    }
}
