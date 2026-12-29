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
        self.init(floors: built)
    }

    /// Этажи, уже разложенные в общих координатах (присланный дом).
    init?(floors built: [Floor]) {
        let filled = built.filter { !$0.map.rooms.isEmpty }
        guard filled.count > 1 else { return nil }
        let stack = HouseStack(rooms: filled.flatMap { floor in floor.map.rooms.map { (level: floor.level, plan: $0.plan) } })
        self.stack = stack
        // Ограждение проёма над лестницей на верхнем этаже — сквозь него не пройти (вниз — только по маршу).
        floors = filled.map { floor in
            let rails = stack.stairs.filter { $0.upper == floor.level }.flatMap { stack.rails($0) }
            let segments = rails.flatMap { line in zip(line, line.dropFirst()).map { ($0, $1) } }
            guard !segments.isEmpty else { return floor }
            var map = floor.map
            map.addBlockers(segments)
            return Floor(level: floor.level, map: map, bodies: floor.bodies)
        }
    }

    private init(floors: [Floor], stack: HouseStack) {
        self.floors = floors
        self.stack = stack
    }

    /// Тот же дом, где этаж `level` такой, каким его видят сейчас: в прогулке могли перекрасить стены.
    func with(_ map: WalkMap, on level: Int) -> WalkHouse {
        WalkHouse(floors: floors.map { $0.level == level ? Floor(level: level, map: map, bodies: $0.bodies) : $0 }, stack: stack)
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

    /// Другой этаж в сцене прогулки: комнаты с мебелью и потолками, без света. Архитектура комнаты (пол, плита, стены,
    /// потолок, проёмы, стекло) — одной геометрией; каждый предмет (лестница с маршем и перилами, ковёр, банкетка),
    /// ограждение проёма, вещи «обжитого дома» и светильники — отдельно, как в `ProStudioHouse.floorNode`. Сплющенная
    /// целиком комната теряла мебель: в проём лестницы со второго этажа была видна пустая шахта без марша.
    /// Без главного потока: строится и в фоне (`WalkthroughStage.prebuild`).
    func shell(_ floor: Floor, offset: Double) -> SCNNode {
        let node = SCNNode()
        node.name = "walkFloor-\(floor.level)"
        let roomCuts = self.cuts(level: floor.level)
        for (index, room) in floor.map.rooms.enumerated() {
            let body = floor.bodies.indices.contains(index) ? floor.bodies[index] : nil
            let built = Room3DBuilder.scene(plan: room.plan, proposal: room.plan.proposals.last, mode: .interior, walk: true, body: body,
                                            cuts: roomCuts[index] ?? RoomCuts(), livedIn: true)
            node.addChildNode(Self.shellRoom(built, name: "walkShell-\(floor.level)-\(index)"))
        }
        node.position.y = Float(offset)
        return node
    }

    /// Комната другого этажа: архитектура — одной геометрией, предметы — каждый своей (имена сохранены: по ним
    /// находят марш и предметы в проверках), светильники комнаты — одной геометрией на комнату. Без света и камер.
    static func shellRoom(_ built: SCNScene, name: String) -> SCNNode {
        let room = SCNNode()
        room.name = name
        let architecture = SCNNode(), fixtures = SCNNode(), glass = SCNNode()
        for child in built.rootNode.childNodes where child.camera == nil && child.light == nil {
            child.removeFromParentNode()
            child.enumerateHierarchy { item, _ in item.light = nil }
            let childName = child.name ?? ""
            if childName.hasPrefix("furniture-") || childName.hasPrefix("decor-") || childName == "stairRail" {
                let flat = child.flattenedClone()
                flat.name = childName
                room.addChildNode(flat)
            } else if childName == "lamp" {
                fixtures.addChildNode(child)
            } else if childName == "glass" {
                glass.addChildNode(child)
            } else {
                architecture.addChildNode(child)
            }
        }
        if !architecture.childNodes.isEmpty {
            let flat = architecture.flattenedClone()
            flat.name = "walkShellArchitecture"
            room.addChildNode(flat)
        }
        // Светильники и стекло тени не отбрасывают: солнце входит в окна и ложится пятнами на пол.
        for (group, groupName) in [(fixtures, "lamp"), (glass, "glass")] where !group.childNodes.isEmpty {
            let flat = group.flattenedClone()
            flat.name = groupName
            flat.castsShadow = false
            // Стекло — после непрозрачного, как стекло комнат (1000) и фасада (1001): сплющенная копия порядок теряет.
            if groupName == "glass" { flat.renderingOrder = 1000 }
            room.addChildNode(flat)
        }
        return room
    }

    /// Фасады всех этажей, плоские кровли и участок у входа первого этажа (nil — входа наружу нет).
    @MainActor func exterior() -> WalkExteriorBuilder.Built? {
        guard let ground = floors.first, let site = WalkSite(map: ground.map) else { return nil }
        // Проёмы лестниц — и в кровле‑перекрытии фасада, и в штукатурке низа этажа выше: колодец открыт насквозь.
        let upper = floors.dropFirst().map {
            WalkExteriorBuilder.Level(map: $0.map, bodies: $0.bodies, base: stack.elevation($0.level),
                                      ceilingWells: stack.wells(onCeilingOf: $0.level), floorWells: stack.wells(onFloorOf: $0.level))
        }
        return WalkExteriorBuilder.build(map: ground.map, bodies: ground.bodies, site: site, upper: Array(upper),
                                         groundWells: stack.wells(onCeilingOf: ground.level))
    }
}

extension WalkHouse {
    /// Разрезы перекрытий для каждой комнаты этажа (ключ — номер комнаты в `floor(level).map`; есть у каждой комнаты):
    /// проём в потолке над лестницей, что поднимается с этажа, проём в полу над лестницей, что пришла снизу,
    /// подъём марша до пола этажа выше и ограждение проёма — у комнаты, где лежит середина его звена.
    func cuts(level: Int) -> [Int: RoomCuts] {
        guard let floor = self.floor(level) else { return [:] }
        let rooms = floor.map.rooms
        var out: [Int: RoomCuts] = [:]
        for index in rooms.indices { out[index] = RoomCuts() }
        func outline(_ index: Int) -> [PlanPoint] {
            let plan = rooms[index].plan
            if plan.floorPolygon.count >= 3 { return plan.floorPolygon }
            let b = plan.bounds
            return [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
        }
        func touches(_ index: Int, _ well: [PlanPoint]) -> Bool { !HouseStack.clip(outline(index), to: well).isEmpty }
        // Лестница поднимается с этого этажа: проём в потолке и подъём марша.
        for stair in stack.stairs where stair.lower == level {
            let well = stack.well(stair)
            let storey = stack.storey(stair)
            for index in rooms.indices where touches(index, well) || PlanMath.contains(outline(index), stair.center) {
                var room = out[index] ?? RoomCuts()
                if touches(index, well) { room.ceilingHoles.append(well) }
                room.storey = max(room.storey ?? 0, storey)
                out[index] = room
            }
        }
        // Лестница пришла снизу: проём в полу и ограждение вокруг него.
        for stair in stack.stairs where stair.upper == level {
            let well = stack.well(stair)
            for index in rooms.indices where touches(index, well) {
                out[index, default: RoomCuts()].floorHoles.append(well)
            }
            let center = Room3DBuilder.centroid(well)
            for line in stack.rails(stair) {
                for (a, b) in zip(line, line.dropFirst()) {
                    let mid = (a + b) * 0.5
                    // Середина звена — на краю проёма: чуть в сторону от него, чтобы попасть в комнату, а не в щель.
                    let away = mid.distance(to: center) > 1e-6 ? (mid - center) * (0.05 / mid.distance(to: center)) : PlanPoint(x: 0, y: 0)
                    let owner = rooms.indices.first { PlanMath.contains(outline($0), mid + away) }
                        ?? rooms.indices.first { PlanMath.contains(outline($0), mid) }
                        ?? rooms.indices.first { touches($0, well) }
                    guard let owner else { continue }
                    out[owner, default: RoomCuts()].rails.append([a, b])
                }
            }
        }
        return out
    }

    /// Проверочная точка прогулки (скриншоты CI): door — у двери между комнатами, stair — у низа лестницы,
    /// well — у проёма на втором этаже, window — перед самым широким окном, garden — в саду перед входом (за террасой,
    /// дом целиком), street — у калитки лицом на улицу, yard — из угла участка, facade — перед фасадом (остановки
    /// маршрута `WalkSite.pose`).
    func debugPose(_ name: String) -> (level: Int, pose: WalkPose)? {
        guard let ground = floors.first else { return nil }
        let map = ground.map
        /// Нормаль двери или окна в комнату `index` (середина, внутрь).
        func inward(_ segment: PlanSegment, room index: Int) -> (mid: PlanPoint, n: PlanPoint)? {
            let length = segment.length
            guard length > 0.05 else { return nil }
            let mid = (segment.start + segment.end) * 0.5
            let u = (segment.end - segment.start) * (1 / length)
            var n = PlanPoint(x: -u.y, y: u.x)
            if !map.rooms[index].plan.contains(mid + n * 0.3) { n = n * -1 }
            return (mid, n)
        }
        func facing(_ n: PlanPoint) -> Double { atan2(n.y, n.x) }
        switch name {
        case "door":
            for index in map.rooms.indices {
                for door in map.rooms[index].plan.doors {
                    guard let face = inward(door, room: index),
                          let other = map.room(at: face.mid - face.n * 0.4), other != index else { continue }
                    let mid = face.mid, n = face.n
                    for depth in [1.2, 0.9, 0.6] {
                        let p = mid + n * depth
                        if map.room(at: p) == index {
                            return (ground.level, WalkPose(x: p.x, y: p.y, yaw: facing(n * -1), pitch: -0.45))
                        }
                    }
                }
            }
            return nil
        case "stair":
            guard let stair = stack.stairs.first(where: { $0.lower == ground.level }) else { return nil }
            let p = stair.arrivalDown.point
            return (ground.level, WalkPose(x: p.x, y: p.y, yaw: facing(stair.run), pitch: 0.35))
        case "well":
            guard let stair = stack.stairs.first(where: { $0.lower == ground.level }) ?? stack.stairs.first else { return nil }
            let p = stair.arrivalUp.point
            return (stair.upper, WalkPose(x: p.x, y: p.y, yaw: facing(stair.run * -1), pitch: -0.6))
        case "window":
            var best: (mid: PlanPoint, n: PlanPoint, width: Double)?
            for index in map.rooms.indices {
                for window in map.rooms[index].plan.windows where window.length > (best?.width ?? 0) {
                    guard let face = inward(window, room: index) else { continue }
                    best = (face.mid, face.n, window.length)
                }
            }
            guard let best else { return nil }
            var p = best.mid + best.n * 1.6
            if map.room(at: p) == nil { p = best.mid + best.n * 1.0 }
            return (ground.level, WalkPose(x: p.x, y: p.y, yaw: facing(best.n * -1), pitch: -0.04))
        case "garden":
            // За террасой и перголой, под открытым небом: в кадре газон, дом и консоль над входом, а не подшивка вблизи.
            guard let site = WalkSite(map: map) else { return nil }
            let distance = max(1.5, min(site.frontReach - 1.5, site.terraceDepth + WalkSite.wallThickness + 5.0))
            let p = site.center + site.out * distance
            return (ground.level, WalkPose(x: p.x, y: p.y, yaw: facing(site.out * -1), pitch: 0.10))
        case "street":
            // У калитки, лицом на улицу: тротуар, дорога, фонари, участки соседей, лес.
            guard let site = WalkSite(map: map) else { return nil }
            let p = site.gate - site.out * 1.0
            return (ground.level, WalkPose(x: p.x, y: p.y, yaw: facing(site.out), pitch: 0.02))
        case "yard":
            guard let site = WalkSite(map: map) else { return nil }
            return (ground.level, site.pose(.yard, map: map))
        case "facade":
            guard let site = WalkSite(map: map) else { return nil }
            return (ground.level, site.pose(.facade, map: map))
        default:
            return nil
        }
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
    var tone: GlassTone = .light
    private var ink: Color { tone == .light ? Theme.ink : Theme.onScene }

    var body: some View {
        VStack(spacing: 0) {
            // Подпись сверху: цифры ниже — этажи, а не счётчик.
            Text("Этаж").maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(ink)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(minWidth: 36).frame(height: 18)
                .accessibilityHidden(true)
            ForEach(Array(floors.levels.enumerated().reversed()), id: \.element) { index, level in
                floorButton(index: index, level: level)
            }
            Image(systemName: "stairs").font(.footnote.weight(.semibold)).foregroundStyle(ink)
                .frame(height: 16)
                .accessibilityHidden(true)
        }
        .padding(.top, 6).padding(.bottom, 2)
        .glassSurface(in: MaketPlate(), tone: tone)
    }

    private func floorButton(index: Int, level: Int) -> some View {
        let on = level == floors.current
        return Button {
            guard !on else { return }
            floors.select(level)
        } label: {
            Text("\(index + 1)").maketFont(15, .semibold, relativeTo: .subheadline).monospacedDigit()
                .foregroundStyle(on ? Theme.onAccent : ink)
                .frame(width: 36, height: 36)
                .background { if on { Circle().fill(Theme.accentGradient) } }
                .frame(width: 44, height: 44)   // кружок 36, касание — 44 pt
                .contentShape(Rectangle())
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
    /// Что выбрал человек: «С дизайном» или «Сейчас». На этаже без дизайна выбирать нечего.
    private var design = true

    /// Тип объекта и этаж (nil — по комнатам: пример «Дом в соснах» — дом, иначе активный объект).
    private let setting: ObjectSetting?
    /// Встать сразу в эту точку (проверочные скриншоты): без авто‑прогулки и подсказчика.
    private let start: WalkPose?

    init(house: WalkHouse, title: String, level: Int?, setting: ObjectSetting? = nil, start: (level: Int, pose: WalkPose)? = nil) {
        self.house = house
        self.title = title
        self.setting = setting
        let wanted = (start?.level ?? level).flatMap { house.floor($0)?.level }
        self.level = wanted ?? house.floors[0].level
        self.start = wanted != nil ? start?.pose : nil
    }

    /// Модель этажа: одна на этаж за всю прогулку.
    func model(for level: Int) -> WalkthroughModel {
        if let cached = models[level] { return cached }
        let floor = house.floor(level) ?? house.floors[0]
        let model = WalkthroughModel(map: floor.map, bodies: floor.bodies, house: house, level: floor.level, setting: setting)
        // Авто‑прогулка — только на первом этаже, с которого начали; на другие этажи приходят сами.
        model.autoTour = models.isEmpty
        model.onFloor = { [weak self] target, pose in self?.go(to: target, pose: pose) }
        if models.isEmpty, let start {
            model.autoTour = false
            model.guideOn = false
            model.enter(at: start, caption: nil)
            // Сцена строится в фоне: когда встала — ещё раз в ту же точку (улица, комната и свет — как при приходе).
            Task { @MainActor [weak model] in
                for _ in 0..<600 {
                    guard let model else { return }
                    if model.stage != nil {
                        model.enter(at: start, caption: nil)
                        return
                    }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
        }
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
            // Гуляем вместе — по лестнице идём с теми же людьми. Вечер, «Сейчас» и взгляд за телефоном — тоже с нами.
            if let below = self.models[from] {
                next.leave360()
                next.company = below.company
                if next.evening != below.evening { next.evening = below.evening }
                if below.hasDesign { self.design = below.chosenDesign }
                let after = next.hasDesign ? self.design : true
                if next.after != after { next.after = after }
                if next.gazeOn != below.gazeOn { next.gazeOn = below.gazeOn }
                if below.has360 { next.userLeft360 = below.userLeft360 }
            }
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

    /// Присланный дом: сессию собрал тот, кто вошёл по ссылке.
    init(session: WalkHouseSession) { _session = StateObject(wrappedValue: session) }

    init(house: WalkHouse, title: String, level: Int? = nil, setting: ObjectSetting? = nil, start: (level: Int, pose: WalkPose)? = nil) {
        _session = StateObject(wrappedValue: WalkHouseSession(house: house, title: title, level: level, setting: setting, start: start))
    }

    var body: some View {
        ZStack {
            WalkthroughView(model: session.model(for: session.level), title: session.title, floors: session.floorSwitch)
                .id(session.level)
            Theme.scene.opacity(session.dark).ignoresSafeArea().allowsHitTesting(false)
        }
        .background(Theme.scene.ignoresSafeArea())
    }
}

extension WalkHouseView {
    /// Прогулка по квартире или дому: этажей несколько — по всему дому (с этажа `level`), один — как раньше.
    /// `debugStart` — проверочная точка для скриншотов: door, stair, well, window, garden, street, yard или facade
    /// (`WalkHouse.debugPose`).
    @MainActor @ViewBuilder static func any(_ apartment: Apartment, level: Int? = nil, debugStart: String? = nil) -> some View {
        if let house = WalkHouse(apartment: apartment) {
            WalkHouseView(house: house, title: apartment.name, level: level, start: debugStart.flatMap { house.debugPose($0) })
        } else {
            WalkthroughView(apartment: apartment)
        }
    }
}
