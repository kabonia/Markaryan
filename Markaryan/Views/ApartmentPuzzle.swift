import SwiftUI

// MARK: - «Вся квартира»: комнаты прилетают на места, дом раскрывается по этажам
// Куда встать комнатам и где дыра — Core/FlatPuzzle.swift, здесь — сохранить, вернуть как было и показать это движением.

extension AppStore {
    /// Комнаты встают на места одной квартирой. Имя и номер — у той, что уже собрана; «Отменить» возвращает каждую как была.
    func joinRooms(_ result: FlatPuzzle.Result) {
        let ids = Set(result.rooms.map(\.id)), before = floorPlans.filter { ids.contains($0.id) }
        guard before.count > 1 else { return }
        let groups = Dictionary(grouping: before.filter { $0.apartmentID != nil }) { $0.apartmentID }
        let main = groups.max { $0.value.count < $1.value.count }?.value.first
        let home = main?.apartmentID ?? UUID(), title = main?.apartmentName ?? objectKind.ownTitle.tr
        let poses = Dictionary(result.rooms.map { ($0.id, $0.pose) }, uniquingKeysWith: { first, _ in first })
        floorPlans = floorPlans.map { plan in
            guard let pose = poses[plan.id] else { return plan }
            var joined = plan
            joined.placement = pose
            joined.apartmentID = home
            joined.apartmentName = title
            return joined
        }
        track("flat_joined")
        let key = FlatPuzzle.key(before)
        UndoCenter.shared.offer("Комнаты сложились в квартиру".tr) { [weak self] in
            guard let self else { return }
            FlatMemory.decline(key)
            let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.floorPlans = self.floorPlans.map { plan in
                guard let was = old[plan.id], plan.apartmentID == home else { return plan }
                var back = plan
                back.placement = was.placement
                back.apartmentID = was.apartmentID
                back.apartmentName = was.apartmentName
                return back
            }
        }
    }

    /// Комнату сняли для пустого места: она на нём — и в квартире.
    func settle(_ id: UUID, _ wish: FlatWish, pose: PlanPlacement) {
        guard let near = floorPlans.first(where: { $0.apartmentID == wish.home }), let index = floorPlans.firstIndex(where: { $0.id == id }) else { return }
        let was = floorPlans[index]
        var plan = was
        plan.placement = pose
        plan.level = wish.level == 0 ? nil : wish.level
        plan.apartmentID = near.apartmentID
        plan.apartmentName = near.apartmentName
        floorPlans[index] = plan
        track("flat_gap_scanned")
        UndoCenter.shared.offer(String(format: "«%@» — на своём месте".tr, plan.name.tr)) { [weak self] in
            guard let self, let index = self.floorPlans.firstIndex(where: { $0.id == id }) else { return }
            self.floorPlans[index].placement = was.placement
            self.floorPlans[index].level = was.level
            self.floorPlans[index].apartmentID = was.apartmentID
            self.floorPlans[index].apartmentName = was.apartmentName
            FlatMemory.decline(FlatPuzzle.key(self.floorPlans))
        }
    }

    /// Комната по пустому месту: стены и двери — от соседей, размеры примерные.
    @discardableResult func fillGap(_ gap: FlatPuzzle.Gap, home: Apartment) -> UUID? {
        guard let near = home.rooms.first, near.apartmentID != nil else { return nil }
        let name = MeasuredRoomNames.unique(gap.guess.tr, among: floorPlans.map(\.name))
        var plan = FlatPuzzle.room(gap, name: name, ceiling: near.ceilingHeight).measured(.sketch, ceilingGuessed: true)
        plan.apartmentID = near.apartmentID
        plan.apartmentName = near.apartmentName
        floorPlans.append(plan)
        track("flat_gap_filled")
        let id = plan.id
        UndoCenter.shared.offer(String(format: "Добавлено: %@".tr, name)) { [weak self] in
            guard let self, let added = self.floorPlans.first(where: { $0.id == id }) else { return }
            self.deletePlan(added)
        }
        return id
    }
}

/// «Снять за минуту»: для какого места снимают и какие комнаты были до съёмки.
struct FlatWish: Codable {
    let home: UUID
    let known: Set<UUID>
    let outline: [PlanPoint]
    let level: Int
    var at = Date()
}

/// От чего человек отказался: разобранное обратно и «здесь ничего нет»; и место, куда встанет снятая комната.
enum FlatMemory {
    private static let key = "flat.declined", limit = 60

    /// Живёт сутки: до квартиры ещё надо доехать.
    static var wish: FlatWish? {
        get {
            guard let data = UserDefaults.standard.data(forKey: "flat.wish"), let wish = try? JSONDecoder().decode(FlatWish.self, from: data) else { return nil }
            return Date().timeIntervalSince(wish.at) < 86_400 ? wish : nil
        }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "flat.wish") }
    }

    static func declined(_ mark: String) -> Bool { (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(mark) }

    static func decline(_ mark: String) {
        let all = (UserDefaults.standard.stringArray(forKey: key) ?? []).filter { $0 != mark } + [mark]
        UserDefaults.standard.set(Array(all.suffix(limit)), forKey: key)
    }
}

// MARK: - Комнаты прилетают

/// Полёт из «сняты по одной» в собранную квартиру: каждая комната едет от своего прежнего места на макете к новому.
struct PuzzleFlight: Equatable {
    let id = UUID()
    let from: MaketLayout
    let to: MaketLayout
    let doors: Int
    static func == (a: PuzzleFlight, b: PuzzleFlight) -> Bool { a.id == b.id }
}

struct PuzzleFlightView: View, Animatable {
    let flight: PuzzleFlight
    /// 0 — где были, 1 — на местах.
    var share: Double
    var insets = EdgeInsets()

    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let frame = CGRect(x: insets.leading, y: insets.top, width: max(10, size.width - insets.leading - insets.trailing), height: max(10, size.height - insets.top - insets.bottom))
            let a = MaketProjection(layout: flight.from, threeD: true, angle: 0, frame: frame), b = MaketProjection(layout: flight.to, threeD: true, angle: 0, frame: frame)
            for (index, room) in flight.to.rooms.enumerated() {
                guard let old = flight.from.rooms.first(where: { $0.id == room.id }), old.outline.count == room.outline.count else { continue }
                // Комнаты вылетают друг за другом, как кусочки пазла.
                let count = Double(max(1, flight.to.rooms.count)), start = Double(index) / count * 0.45
                let t = min(1, max(0, (share - start) / 0.55)), eased = t * t * (3 - 2 * t)
                let hop = sin(eased * .pi) * 26
                let points = zip(old.outline, room.outline).map { was, now -> CGPoint in
                    let p = a.point(was, z: 0), q = b.point(now, z: 0)
                    return CGPoint(x: p.x + (q.x - p.x) * eased, y: p.y + (q.y - p.y) * eased - hop)
                }
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                context.fill(path, with: .color(eased >= 1 ? Theme.Model.floorSelected : Theme.Model.floor))
                context.stroke(path, with: .color(Theme.fill), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Дом по этажам

/// Весь дом сразу: этажи стоят друг на друге, а разведите пальцы — разлетаются вверх. Касание комнаты выбирает её.
struct MaketFloorsView: View {
    let plans: [FloorPlan]
    let levels: [Int]
    @Binding var selected: UUID?
    var insets = EdgeInsets()
    /// 0 — дом собран, 1 — этажи врозь.
    @Binding var spread: Double

    @GestureState private var pinch: CGFloat = 1
    @GestureState private var dragTurn = 0.0
    @State private var turn = 0.0
    @State private var scenes: [Int: MaketScene] = [:]

    private var live: Double { min(1.15, max(0, spread + Double(pinch - 1) * 1.1)) }

    var body: some View {
        GeometryReader { box in
            let frame = CGRect(x: insets.leading, y: insets.top, width: max(10, box.size.width - insets.leading - insets.trailing), height: max(10, box.size.height - insets.top - insets.bottom))
            FloorsCanvas(floors: floors, scenes: scenes, selected: selected, angle: turn + dragTurn, frame: frame, spread: live)
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { place in
                    let shape = FloorsShape(floors: floors, angle: turn + dragTurn, frame: frame, spread: live)
                    let hit = shape.room(at: place)
                    Haptics.selection()
                    withAnimation(.snappy) { selected = hit == selected ? nil : hit }
                }
                .gesture(DragGesture(minimumDistance: 14)
                    .updating($dragTurn) { value, state, _ in state = Double(value.translation.width) / 180 }
                    .onEnded { turn += Double($0.translation.width) / 180 })
                .simultaneousGesture(MagnifyGesture()
                    .updating($pinch) { value, state, _ in state = value.magnification }
                    .onEnded { value in
                        let end = spread + Double(value.magnification - 1) * 1.1
                        // Отпустили — дом сам раскрывается до конца или закрывается.
                        let open = spread < 0.5 ? end > 0.25 : end > 0.75
                        spread = min(1.15, max(0, end))
                        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { spread = open ? 1 : 0 }
                        Haptics.tap()
                    })
        }
        .task(id: floors.map(\.stamp).joined()) {
            for floor in floors { scenes[floor.level] = await MaketScenes.full(floor) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Дом по этажам"))
        .accessibilityHint(Text("Разведите пальцы, чтобы раскрыть этажи"))
    }

    private var floors: [MaketLayout] { levels.map { MaketLayout.cached(plans, level: $0) } }
}

/// Где на экране точка этажа: изометрия, как у макета, а этаж поднят на свою высоту.
private struct FloorsShape {
    let floors: [MaketLayout]
    private let c: Double
    private let s: Double
    private let center: PlanPoint
    private let lifts: [Double]
    private var scale = 1.0
    private var shift = CGPoint.zero

    init(floors: [MaketLayout], angle: Double, frame: CGRect, spread: Double) {
        self.floors = floors
        c = cos(angle)
        s = sin(angle)
        let all = floors.flatMap { $0.rooms.flatMap(\.outline) }
        let xs = all.map(\.x), ys = all.map(\.y)
        center = PlanPoint(x: ((xs.min() ?? 0) + (xs.max() ?? 1)) / 2, y: ((ys.min() ?? 0) + (ys.max() ?? 1)) / 2)
        // Собранный дом — этажи вплотную; раскрытый — просвет в полтора этажа, чтобы видно было комнаты нижнего.
        var lift = 0.0, list: [Double] = []
        for floor in floors {
            list.append(lift)
            let height = floor.rooms.map(\.height).max() ?? 2.7
            lift += height * 0.9 + spread * max(3.4, height * 1.5)
        }
        lifts = list
        var raw: [CGPoint] = []
        for (index, floor) in floors.enumerated() {
            for room in floor.rooms { for point in room.outline { raw.append(project(point, lifts[index])); raw.append(project(point, lifts[index] + 2.4)) } }
        }
        guard let left = raw.map(\.x).min(), let right = raw.map(\.x).max(), let top = raw.map(\.y).min(), let bottom = raw.map(\.y).max() else { return }
        scale = min(Double(frame.width) / max(0.5, Double(right - left)), Double(frame.height) / max(0.5, Double(bottom - top)), 90)
        shift = CGPoint(x: Double(frame.midX) - Double(left + right) / 2 * scale, y: Double(frame.midY) - Double(top + bottom) / 2 * scale)
    }

    private func project(_ p: PlanPoint, _ z: Double) -> CGPoint {
        let dx = p.x - center.x, dy = p.y - center.y, x = dx * c - dy * s, y = dx * s + dy * c
        return CGPoint(x: (x - y) * 0.866, y: (x + y) * 0.58 - z * 0.95)
    }

    func point(_ p: PlanPoint, z: Double, floor: Int) -> CGPoint {
        let raw = project(p, z + lifts[floor])
        return CGPoint(x: Double(raw.x) * scale + Double(shift.x), y: Double(raw.y) * scale + Double(shift.y))
    }

    func outline(_ room: MaketLayout.Room, floor: Int) -> Path {
        var path = Path()
        path.addLines(room.outline.map { point($0, z: 0, floor: floor) })
        path.closeSubpath()
        return path
    }

    /// Комната под пальцем: верхний этаж ближе.
    func room(at place: CGPoint) -> UUID? {
        for index in floors.indices.reversed() {
            if let hit = floors[index].rooms.last(where: { outline($0, floor: index).contains(place) }) { return hit.id }
        }
        return nil
    }
}

private struct FloorsCanvas: View, Animatable {
    let floors: [MaketLayout]
    let scenes: [Int: MaketScene]
    let selected: UUID?
    let angle: Double
    let frame: CGRect
    var spread: Double

    var animatableData: Double {
        get { spread }
        set { spread = newValue }
    }

    var body: some View {
        Canvas { context, _ in
            let shape = FloorsShape(floors: floors, angle: angle, frame: frame, spread: max(0, spread))
            for (index, floor) in floors.enumerated() {
                context.drawLayer { layer in
                    layer.addFilter(.blur(radius: 7))
                    layer.translateBy(x: 0, y: 9)
                    for room in floor.rooms { layer.fill(shape.outline(room, floor: index), with: .color(Theme.Model.shadow)) }
                }
                let scene = scenes[floor.level] ?? MaketScenes.walls(floor, stamp: floor.stamp)
                for room in scene.faces(turn: angle) {
                    MaketPainter.draw(room.faces, context, selected: room.id == selected, line: 0.8) { shape.point($0.at, z: $0.z, floor: index) }
                }
                // Имена этажей — когда они врозь: у собранного дома им не место.
                guard spread > 0.35, let left = floor.rooms.flatMap(\.outline).map({ shape.point($0, z: 0, floor: index) }).min(by: { $0.x < $1.x }) else { continue }
                let title = Text(verbatim: MaketLayout.floorTitle(floor.level)).font(.footnote.weight(.bold)).foregroundColor(Theme.muted)
                context.draw(title, at: CGPoint(x: max(frame.minX + 4, left.x), y: left.y + 16), anchor: .leading)
            }
        }
    }
}
