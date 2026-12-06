import SwiftUI
import SceneKit

// MARK: - Прогулка по дому в несколько этажей: между этажами — по лестнице или кнопкой этажа, не выходя из прогулки;
// с первого этажа — на улицу через входную дверь, снаружи виден весь дом. Каждый этаж — своя сцена: строится один раз,
// вернулись на этаж — он уже готов (60 кадров: рисуется один этаж с интерьером, остальные — лёгкими коробками).

/// Дом для прогулки: этажи в общих координатах (`ApartmentLayout(_:level:)`), их высоты и лестницы.
struct WalkHouse {
    struct Floor {
        let level: Int
        let map: WalkMap
        let bodies: [WallBody]
    }

    /// Снизу вверх; только этажи с комнатами.
    let floors: [Floor]
    let stack: HouseStack

    /// nil — в квартире один этаж (прогулка как обычно).
    init?(apartment: Apartment) {
        let levels = apartment.levels
        guard levels.count > 1 else { return nil }
        let built = levels.map { level -> Floor in
            let layout = ApartmentLayout(apartment, level: level)
            return Floor(level: level, map: WalkMap(layout: layout), bodies: layout.wallBodies())
        }
        let filled = built.filter { !$0.map.rooms.isEmpty }
        guard filled.count > 1 else { return nil }
        floors = filled
        stack = HouseStack(rooms: filled.flatMap { floor in floor.map.rooms.map { (level: floor.level, plan: $0.plan) } })
    }

    func floor(_ level: Int) -> Floor? { floors.first { $0.level == level } }
    func isGround(_ level: Int) -> Bool { floors.first?.level == level }
    /// Номер этажа для людей: 1, 2, 3…
    func number(_ level: Int) -> Int { (floors.firstIndex { $0.level == level } ?? 0) + 1 }

    /// Куда встать на этаже без лестницы: середина первой комнаты.
    static func start(_ floor: Floor) -> WalkPose {
        let label = floor.map.rooms.first?.label ?? PlanPoint(x: 0, y: 0)
        return WalkPose(x: label.x, y: label.y, yaw: 0)
    }

    /// Куда смотреть, встав на этаж: туда, где больше всего свободного места (с лестницы — не в стену площадки).
    static func openYaw(_ map: WalkMap, at point: PlanPoint, preferred: Double) -> Double {
        func reach(_ yaw: Double) -> Double {
            let step = PlanPoint(x: cos(yaw), y: sin(yaw)) * 0.25
            var distance = 0.0
            var q = point
            for _ in 0..<24 {
                let next = q + step
                guard map.room(at: next) != nil, map.clearPath(q, next) else { break }
                q = next
                distance += 0.25
            }
            return distance
        }
        let candidates = (0..<8).map { preferred + Double($0) * .pi / 4 }
        let reaches = candidates.map(reach)
        let best = reaches.max() ?? 0
        // Свой взгляд (по ходу лестницы) — если перед ним хотя бы 2 м или почти столько же, сколько у лучшего.
        if reaches[0] >= min(2, best * 0.85) { return preferred }
        return candidates[reaches.firstIndex(of: best) ?? 0]
    }

    /// Другой этаж в сцене прогулки: комнаты с мебелью и потолками, без света; каждая — одной геометрией.
    /// Без главного потока: строится и в фоне (`WalkthroughStage.prebuild`).
    func shell(_ floor: Floor, offset: Double) -> SCNNode {
        let node = SCNNode()
        node.name = "walkFloor-\(floor.level)"
        for (index, room) in floor.map.rooms.enumerated() {
            let body = floor.bodies.indices.contains(index) ? floor.bodies[index] : nil
            let built = Room3DBuilder.scene(plan: room.plan, proposal: room.plan.proposals.last, mode: .interior, body: body)
            let group = SCNNode()
            for child in built.rootNode.childNodes where child.camera == nil && child.light == nil {
                child.removeFromParentNode()
                group.addChildNode(child)
            }
            group.enumerateHierarchy { child, _ in child.light = nil }
            node.addChildNode(group.flattenedClone())
        }
        node.position.y = Float(offset)
        return node
    }

    /// Фасады всех этажей, плоские кровли и участок у входа первого этажа (nil — входа наружу нет).
    @MainActor func exterior() -> WalkExteriorBuilder.Built? {
        guard let ground = floors.first, let site = WalkSite(map: ground.map) else { return nil }
        let upper = floors.dropFirst().map { WalkExteriorBuilder.Level(map: $0.map, bodies: $0.bodies, base: stack.elevation($0.level)) }
        return WalkExteriorBuilder.build(map: ground.map, bodies: ground.bodies, site: site, upper: Array(upper))
    }
}

/// Кнопки этажей в прогулке.
struct WalkFloorSwitch {
    /// Снизу вверх.
    let levels: [Int]
    let current: Int
    let select: (Int) -> Void
}

/// «Лифт» справа сверху: номера этажей столбиком (верхний — наверху), текущий — изумрудный.
struct WalkFloorPanel: View {
    let floors: WalkFloorSwitch

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Array(floors.levels.enumerated().reversed()), id: \.element) { index, level in
                floorButton(index: index, level: level)
            }
            Image(systemName: "stairs").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.muted)
                .frame(height: 16)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 2)
        .glassSurface(in: Capsule())
    }

    private func floorButton(index: Int, level: Int) -> some View {
        let on = level == floors.current
        return Button {
            guard !on else { return }
            floors.select(level)
        } label: {
            Text("\(index + 1)").font(.system(size: 15, weight: .heavy)).monospacedDigit()
                .foregroundStyle(on ? Color.white : Theme.ink)
                .frame(width: 36, height: 36)
                .background { if on { Circle().fill(Theme.accentGradient) } }
                .contentShape(Circle())
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(Text(String(format: "Этаж %lld".tr, index + 1)))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Прогулка по дому: сцены этажей (строятся по первому приходу и остаются), текущий этаж, переход с затемнением.
@MainActor final class WalkHouseSession: ObservableObject {
    let house: WalkHouse
    let title: String
    @Published private(set) var level: Int
    @Published private(set) var dark = 0.0
    private var models: [Int: WalkthroughModel] = [:]
    private var switching = false

    /// Тип объекта и этаж (nil — по комнатам: пример «Дом в соснах» — дом, иначе активный объект).
    private let setting: ObjectSetting?

    init(house: WalkHouse, title: String, level: Int?, setting: ObjectSetting? = nil) {
        self.house = house
        self.title = title
        self.setting = setting
        let wanted = level.flatMap { house.floor($0)?.level }
        self.level = wanted ?? house.floors[0].level
    }

    /// Модель этажа: одна на этаж за всю прогулку.
    func model(for level: Int) -> WalkthroughModel {
        if let cached = models[level] { return cached }
        let floor = house.floor(level) ?? house.floors[0]
        let model = WalkthroughModel(map: floor.map, bodies: floor.bodies, house: house, level: floor.level, setting: setting)
        // Авто‑прогулка — только на первом этаже, с которого начали; на другие этажи приходят сами.
        model.autoTour = models.isEmpty
        model.onFloor = { [weak self] target, pose in self?.go(to: target, pose: pose) }
        models[level] = model
        return model
    }

    var floorSwitch: WalkFloorSwitch {
        WalkFloorSwitch(levels: house.floors.map(\.level), current: level) { [weak self] target in self?.go(to: target, pose: nil) }
    }

    /// На этаж `target`: по лестнице — в точку, где она вывела; кнопкой — к лестнице (или в первую комнату).
    func go(to target: Int, pose: WalkPose?) {
        guard !switching, target != level, let floor = house.floor(target) else { return }
        switching = true
        let from = level
        models[from]?.halt()
        let landing = house.stack.arrival(on: target, from: from).map { WalkPose(x: $0.point.x, y: $0.point.y, yaw: $0.yaw) }
        var arrival = pose ?? landing ?? WalkHouse.start(floor)
        arrival.yaw = WalkHouse.openYaw(floor.map, at: arrival.point, preferred: arrival.yaw)
        let room = floor.map.room(at: arrival.point).map { floor.map.rooms[$0].name }
        let caption = String(format: "Этаж %lld".tr, house.number(target)) + (room.map { " · " + $0.tr } ?? "")
        Haptics.selection()
        withAnimation(.easeIn(duration: 0.18)) { dark = 1 }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let self else { return }
            let next = self.model(for: target)
            next.enter(at: arrival, caption: caption)
            self.level = target
            try? await Task.sleep(nanoseconds: 150_000_000)
            withAnimation(.easeOut(duration: 0.35)) { self.dark = 0 }
            self.switching = false
        }
    }
}

/// Экран прогулки по дому в несколько этажей.
struct WalkHouseView: View {
    @StateObject private var session: WalkHouseSession

    init(house: WalkHouse, title: String, level: Int? = nil, setting: ObjectSetting? = nil) {
        _session = StateObject(wrappedValue: WalkHouseSession(house: house, title: title, level: level, setting: setting))
    }

    var body: some View {
        ZStack {
            WalkthroughView(model: session.model(for: session.level), title: session.title, floors: session.floorSwitch)
                .id(session.level)
            Color.black.opacity(session.dark).ignoresSafeArea().allowsHitTesting(false)
        }
        .background(Color.black.ignoresSafeArea())
    }
}

extension WalkHouseView {
    /// Прогулка по квартире или дому: этажей несколько — по всему дому (с этажа `level`), один — как раньше.
    @MainActor @ViewBuilder static func any(_ apartment: Apartment, level: Int? = nil) -> some View {
        if let house = WalkHouse(apartment: apartment) {
            WalkHouseView(house: house, title: apartment.name, level: level)
        } else {
            WalkthroughView(apartment: apartment)
        }
    }
}
