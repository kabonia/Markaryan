import SwiftUI
import SceneKit

// MARK: - Студия: «Весь дом» — все этажи на настоящей высоте, фасады, кровли и участок; облёт снаружи, разрез по этажу
// (этажи выше приподнимаются и становятся прозрачными), касание любого этажа — правка на нём. Активный этаж — тот же,
// что правится (`ProStudioController.rooms`): он стоит на нуле сцены, весь дом сдвинут под него.

/// Ракурс «Весь дом».
enum StudioHousePreset: String, CaseIterable, Identifiable {
    /// Облёт дома снаружи: все этажи целиком, кровля, участок.
    case outside
    /// Дом в разрезе (как кукольный домик): без кровли и этажей выше, стены активного этажа во всю высоту, без
    /// потолков, фасады и участок вокруг; крутится, приближается, предметы правятся на месте. Только у дома.
    case cutaway
    /// Разрез по активному этажу: стены по пояс, этажи выше приподняты и прозрачны.
    case inside
    /// План этажа сверху: этажи выше убраны.
    case top

    var id: String { rawValue }
    var title: String {
        switch self {
        case .outside: return "Снаружи"
        case .cutaway: return "В разрезе"
        case .inside: return "Внутри"
        case .top: return "Сверху"
        }
    }
    var icon: String {
        switch self {
        case .outside: return "house"
        case .cutaway: return "house.lodge"
        case .inside: return "cube.transparent"
        case .top: return "square.dashed"
        }
    }
    /// Квартира и помещение (без фасадов и кровли): «Снаружи» — это «Целиком».
    func title(exterior: Bool) -> String { self == .outside && !exterior ? "Целиком" : title }
    func icon(exterior: Bool) -> String { self == .outside && !exterior ? "cube" : icon }

    /// Ракурсы в колонке: «Снаружи» («Целиком»), «Внутри», «Сверху»; у дома ещё «В разрезе» — по кнопке, сам он не
    /// открывается (у квартиры и помещения нет фасадов и участка).
    static func presets(exterior: Bool) -> [StudioHousePreset] { exterior ? [.outside, .inside, .cutaway, .top] : [.outside, .inside, .top] }
}

/// Узлы «Весь дом»: этажи (комнаты целиком + фасад этажа), участок; строятся один раз, правленый этаж — заново.
@MainActor final class StudioHouseStage {
    /// Весь дом; сдвинут по высоте так, что пол активного этажа — на нуле сцены.
    let root = SCNNode()
    private(set) var stack = HouseStack(ceilings: [:])
    /// Этаж → узел «hlevel-N»: комнаты «hroom-K» (оболочка одной геометрией + предметы «furniture-I») и фасад этажа.
    private var floors: [Int: SCNNode] = [:]
    private var facades: [Int: SCNNode] = [:]
    private var site: SCNNode?
    /// Деревья участка (без леса за ним): в разрезе дерево между камерой и домом уходит — дом виден с любой стороны.
    private var plotTrees: [(node: SCNNode, radius: Float, top: Float)] = []
    private var clearedFrom: SIMD3<Float>?
    /// Рамка всех этажей на плане.
    private(set) var bounds = (minX: 0.0, minY: 0.0, maxX: 1.0, maxY: 1.0)
    private(set) var isBuilt = false
    /// Этажи, правленные после постройки (их коробку — заново), и правка стен (фасады — заново).
    var dirty: Set<Int> = []
    var wallsDirty = false
    /// «Снаружи» ещё раз — дом поворачивается на четверть.
    var turn = 0
    /// Фасады, кровли и участок — только у дома; квартира — этажи коробками, как разрез.
    var exterior = true

    init() {
        root.name = "studioHouse"
        root.isHidden = true
    }

    /// Этажи в общих координатах проекта (как их раскладывает студия).
    nonisolated static func layouts(_ plans: [FloorPlan]) -> [(level: Int, layout: ApartmentLayout)] {
        guard let first = plans.first else { return [] }
        let whole = Apartment(id: first.apartmentID ?? first.id, name: first.apartmentName ?? "", rooms: plans)
        return whole.levels.map { (level: $0, layout: ApartmentLayout(whole, level: $0)) }
    }

    /// Построить весь дом. `chosen` — концепция каждой комнаты (id плана → id концепции), иначе последняя.
    /// Тяжёлая часть (комнаты всех этажей, склейка геометрии) — не на главном потоке: экран не замирает, пока дом
    /// собирается; потом узлы ставятся в сцену одним шагом.
    func buildInBackground(plans: [FloorPlan], chosen: [UUID: UUID]) async {
        let input = HouseBuildBox(value: (plans, chosen))
        let made = await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<[(Int, SCNNode)]> in
            let layouts = StudioHouseStage.layouts(input.value.0)
            let nodes = layouts.map { ($0.level, StudioHouseStage.floorNode($0.level, layout: $0.layout, chosen: input.value.1)) }
            // Изменения SceneKit — применить здесь, до показа: иначе он дописывает их в своём потоке, когда этаж уже рисуется.
            SCNTransaction.flush()
            return HouseBuildBox(value: nodes)
        }.value
        build(plans: plans, chosen: chosen, prebuilt: Dictionary(made.value, uniquingKeysWith: { a, _ in a }))
    }

    func build(plans: [FloorPlan], chosen: [UUID: UUID], prebuilt: [Int: SCNNode] = [:]) {
        floors.values.forEach { $0.removeFromParentNode() }
        facades.removeAll()
        cutMaterials.removeAll()
        plotTrees.removeAll()
        clearedFrom = nil
        floors.removeAll()
        site?.removeFromParentNode()
        site = nil
        let layouts = Self.layouts(plans)
        stack = HouseStack(rooms: layouts.flatMap { entry in entry.layout.rooms.map { (level: entry.level, plan: $0.plan) } })
        var box = (minX: Double.infinity, minY: Double.infinity, maxX: -Double.infinity, maxY: -Double.infinity)
        for entry in layouts {
            let b = entry.layout.rooms.map(\.plan.bounds)
            box = (min(box.minX, b.map(\.minX).min() ?? box.minX), min(box.minY, b.map(\.minY).min() ?? box.minY),
                   max(box.maxX, b.map(\.maxX).max() ?? box.maxX), max(box.maxY, b.map(\.maxY).max() ?? box.maxY))
            let node = prebuilt[entry.level] ?? Self.floorNode(entry.level, layout: entry.layout, chosen: chosen)
            node.position.y = Float(stack.elevation(entry.level))
            root.addChildNode(node)
            floors[entry.level] = node
        }
        if box.minX.isFinite { bounds = box }
        buildExterior(layouts)
        dirty.removeAll()
        wallsDirty = false
        isBuilt = true
    }

    /// Перестроить правленые этажи (и фасады, если правили стены).
    func refresh(plans: [FloorPlan], chosen: [UUID: UUID], keep active: Int?) {
        guard isBuilt else { return }
        let stale = dirty.filter { $0 != active }
        guard !stale.isEmpty || wallsDirty else { return }
        let layouts = Self.layouts(plans)
        for entry in layouts where stale.contains(entry.level) {
            let old = floors[entry.level]
            let node = Self.floorNode(entry.level, layout: entry.layout, chosen: chosen)
            if let old {
                node.position = old.position
                node.opacity = old.opacity
                node.isHidden = old.isHidden
                old.removeFromParentNode()
            }
            if let facade = facades[entry.level] { facade.removeFromParentNode(); node.addChildNode(facade) }
            root.addChildNode(node)
            floors[entry.level] = node
            dirty.remove(entry.level)
        }
        if wallsDirty {
            facades.values.forEach { $0.removeFromParentNode() }
            facades.removeAll()
            cutMaterials.removeAll()
            site?.removeFromParentNode()
            buildExterior(layouts)
            wallsDirty = false
        }
    }

    /// Фасады этажей, плоские кровли и участок — тем же построителем, что улица прогулки.
    private func buildExterior(_ layouts: [(level: Int, layout: ApartmentLayout)]) {
        guard exterior, let ground = layouts.first else { return }
        let groundMap = WalkMap(layout: ground.layout)
        guard let walkSite = WalkSite(map: groundMap) else { return }
        let upper = layouts.dropFirst().map { entry in
            WalkExteriorBuilder.Level(map: WalkMap(layout: entry.layout), bodies: entry.layout.wallBodies(), base: stack.elevation(entry.level))
        }
        let built = WalkExteriorBuilder.build(map: groundMap, bodies: ground.layout.wallBodies(), site: walkSite, upper: Array(upper))
        // Склейку фасадов этажей SceneKit доделывает у себя: до неё у склеенной геометрии нет материалов (срез разреза).
        SCNTransaction.flush()
        built.lamps.isHidden = true
        for (index, facade) in built.floors.enumerated() where layouts.indices.contains(index) {
            let level = layouts[index].level
            facade.removeFromParentNode()
            facade.position.y = 0
            facade.name = "hfacade-\(level)"
            floors[level]?.addChildNode(facade)
            facades[level] = facade
        }
        built.root.name = "hsite"
        // Трава за участком — до горизонта (её край прячет дымка неба студии), дом не висит над пустотой.
        let meadow = SCNFloor()
        meadow.reflectivity = 0
        let grass = SCNMaterial()
        grass.lightingModel = .physicallyBased
        grass.diffuse.contents = UIColor(red: 0.42, green: 0.56, blue: 0.31, alpha: 1)
        grass.roughness.contents = 1
        meadow.materials = [grass]
        let meadowNode = SCNNode(geometry: meadow)
        meadowNode.name = "meadow"
        meadowNode.position.y = -0.09
        built.root.addChildNode(meadowNode)
        root.addChildNode(built.root)
        site = built.root
        var trees: [(node: SCNNode, radius: Float, top: Float)] = []
        built.root.enumerateHierarchy { node, _ in
            guard node.name == "tree", let geometry = node.geometry else { return }
            let (lo, hi) = geometry.boundingBox
            let scale = node.simdScale.x
            trees.append((node: node, radius: max(1.2, max(hi.x - lo.x, hi.z - lo.z) / 2 * scale), top: hi.y * scale))
        }
        plotTrees = trees
    }

    /// Рамка видимых этажей (с кровлей, если она видна) в координатах сцены — по ней камера облетает дом и считает
    /// приближение; участок и трава до горизонта в неё не входят. nil — дом не построен.
    func houseBox() -> CameraRigMath.Box? {
        var parts = floors.values.filter { !$0.isHidden }
        if let site { parts += site.childNodes.filter { $0.name == "roof" && !$0.isHidden } }
        var result: CameraRigMath.Box?
        for part in parts {
            guard let box = StudioCameraRig.worldBox(of: part) else { continue }
            result = result.map { CameraRigMath.Box(min: pointwiseMin($0.min, box.min), max: pointwiseMax($0.max, box.max)) } ?? box
        }
        return result
    }

    /// Разрез: деревья участка, что на экране закрывают дом и стоят ближе к камере, чем он, тают; остальные (сбоку,
    /// за домом) — на месте. `view` nil — все деревья видны (снаружи, сверху). Считается, когда камера сдвинулась
    /// хотя бы на 30 см или повернулась.
    func clearTrees(in view: SCNView?) {
        guard !plotTrees.isEmpty else { return }
        guard let view, let pov = view.pointOfView, view.bounds.width > 10 else {
            guard clearedFrom != nil else { return }
            clearedFrom = nil
            setTrees { _ in false }
            return
        }
        let pose = pov.presentation.simdWorldTransform
        let eye = SIMD3<Float>(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z)
        let forward = -SIMD3<Float>(pose.columns.2.x, pose.columns.2.y, pose.columns.2.z)
        let key = eye + forward * 2
        if let last = clearedFrom, simd_distance(key, last) < 0.3 { return }
        clearedFrom = key
        // Дом на экране: рамка углов пятна дома от пола нижнего этажа до потолка активного.
        let floorY = root.simdWorldPosition.y + Float(stack.elevation(stack.levels.first ?? 0))
        let topY = cutTop
        var house = CGRect.null
        for x in [bounds.minX, bounds.maxX] {
            for z in [bounds.minY, bounds.maxY] {
                for y in [floorY, topY] {
                    let corner = SIMD3<Float>(Float(x), y, Float(z))
                    guard simd_dot(corner - eye, forward) > 0.1 else { continue }
                    let p = view.projectPoint(SCNVector3(corner))
                    house = house.union(CGRect(x: CGFloat(p.x), y: CGFloat(p.y), width: 0, height: 0))
                }
            }
        }
        let center = SIMD3<Float>(Float(bounds.minX + bounds.maxX) / 2, floorY + 1, Float(bounds.minY + bounds.maxY) / 2)
        let houseDistance = simd_distance(center, eye)
        let right = SIMD3<Float>(pose.columns.0.x, pose.columns.0.y, pose.columns.0.z)
        setTrees { tree in
            guard !house.isNull else { return false }
            let base = tree.node.simdWorldPosition
            let crown = base + SIMD3<Float>(0, tree.top * 0.62, 0)
            // Дальше середины дома или за камерой — не мешает.
            guard simd_dot(crown - eye, forward) > 0.3, simd_distance(crown, eye) < houseDistance else { return false }
            let c = view.projectPoint(SCNVector3(crown))
            let edge = view.projectPoint(SCNVector3(crown + right * tree.radius))
            let top = view.projectPoint(SCNVector3(base + SIMD3<Float>(0, tree.top, 0)))
            let foot = view.projectPoint(SCNVector3(base))
            let r = CGFloat(hypot(edge.x - c.x, edge.y - c.y))
            let shape = CGRect(x: CGFloat(c.x) - r, y: CGFloat(min(top.y, foot.y)), width: 2 * r, height: CGFloat(abs(foot.y - top.y)))
            return shape.insetBy(dx: r * 0.15, dy: 0).intersects(house)
        }
    }

    private func setTrees(_ blocks: ((node: SCNNode, radius: Float, top: Float)) -> Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.35
        for tree in plotTrees {
            let opacity: CGFloat = blocks(tree) ? 0 : 1
            if tree.node.opacity != opacity { tree.node.opacity = opacity }
        }
        SCNTransaction.commit()
    }

    /// Этаж целиком: каждая комната — оболочка одной геометрией (стены во всю высоту, потолок) и предметы отдельно
    /// (по ним касанием выбирают предмет на любом этаже); без света — дом освещает солнце студии.
    nonisolated private static func floorNode(_ level: Int, layout: ApartmentLayout, chosen: [UUID: UUID]) -> SCNNode {
        let node = SCNNode()
        node.name = "hlevel-\(level)"
        let bodies = layout.wallBodies()
        for (index, room) in layout.rooms.enumerated() {
            let plan = room.plan
            let proposal = chosen[room.id].flatMap { id in plan.proposals.first { $0.id == id } } ?? plan.proposals.last
            let built = Room3DBuilder.scene(plan: plan, proposal: proposal, mode: .interior, body: bodies.indices.contains(index) ? bodies[index] : nil)
            let roomNode = SCNNode()
            roomNode.name = "hroom-\(index)"
            let shell = SCNNode()
            for child in built.rootNode.childNodes where child.camera == nil && child.light == nil {
                child.removeFromParentNode()
                child.enumerateHierarchy { item, _ in item.light = nil }
                if let name = child.name, name.hasPrefix("furniture-") {
                    let flat = child.flattenedClone()
                    flat.name = name
                    roomNode.addChildNode(flat)
                } else {
                    shell.addChildNode(child)
                }
            }
            let flatShell = shell.flattenedClone()
            flatShell.name = "hshell"
            roomNode.addChildNode(flatShell)
            node.addChildNode(roomNode)
        }
        return node
    }

    /// Раскладка по ракурсу: активный этаж — на нуле; выше — приподняты и прозрачны (разрез) или убраны (сверху).
    func layout(active: Int, preset: StudioHousePreset, furniture: Bool, animated: Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.55 : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.9, 0.3, 1)
        root.position.y = Float(-stack.elevation(active))
        for (level, node) in floors {
            let base = Float(stack.elevation(level))
            let above = level > active
            switch preset {
            case .outside:
                node.isHidden = false
                node.opacity = 1
                node.position.y = base
            case .cutaway:
                // Этажи ниже — целиком, выше — убраны; у активного — только фасад (комнаты рисует студия, стены во всю
                // высоту), без перекрытия над ним.
                node.isHidden = above
                node.opacity = 1
                node.position.y = base
            case .inside, .top:
                // Активный этаж рисует сама студия (стены по пояс) — его коробка не нужна.
                node.isHidden = level == active || (above && preset == .top)
                let rank = Float(stack.levels.filter { $0 > active && $0 <= level }.count)
                node.position.y = above ? base + 1.4 * rank : base
                node.opacity = above ? 0.14 : 1
            }
            let cut = preset == .cutaway && level == active
            for child in node.childNodes where child.name?.hasPrefix("hroom-") == true { child.isHidden = cut }
        }
        // Кровля (скаты, фронтоны, труба) — только «Снаружи»; в разрезе и сверху видно, что внутри. Трава до горизонта —
        // только «В разрезе» (там небо с дымкой); в остальных ракурсах участок — как прежде, на светлом фоне студии.
        site?.childNodes.filter { $0.name == "roof" }.forEach { $0.isHidden = preset != .outside }
        site?.childNode(withName: "meadow", recursively: false)?.isHidden = preset != .cutaway
        applyCut(active: active, cutaway: preset == .cutaway)
        if preset != .cutaway { clearTrees(in: nil) }
        setFurniture(furniture)
        SCNTransaction.commit()
    }

    /// Срез: фасад активного этажа и стёкла (окна и стеклянные двери фасада — у участка, отдельно от этажей: стекло
    /// этажей выше не висит в воздухе) — по потолку активного этажа; остальные фасады — целиком. Склеенная геометрия
    /// фасада получает материалы не сразу (SceneKit доделывает склейку у себя): пока их нет — срез ещё раз чуть позже.
    private func applyCut(active: Int, cutaway: Bool, tries: Int = 0) {
        let height = cutaway ? (stack.floor(active)?.height ?? 2.7) + 0.005 : nil
        cutTop = Float(height ?? 2.7)
        var done = true
        for (level, facade) in facades { done = setCut(level == active ? height : nil, facade: facade) && done }
        for name in ["windowPanes", "door-garage"] {
            if let node = site?.childNode(withName: name, recursively: false) { done = setCut(height, facade: node) && done }
        }
        cutRetry += 1
        guard !done, tries < 40 else { return }
        let attempt = cutRetry
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            // Раскладку с тех пор меняли — у неё свой срез.
            guard let self, self.cutRetry == attempt else { return }
            self.applyCut(active: active, cutaway: cutaway, tries: tries + 1)
        }
    }
    private var cutRetry = 0
    /// Высота среза (потолок активного этажа) в координатах сцены.
    private var cutTop: Float = 2.7

    /// Срез фасада этажа по высоте (в координатах сцены: пол активного этажа — ноль): выше — не рисуется, сверху видно
    /// комнаты. Фасад этажа склеен в одну геометрию вместе с перекрытием — режет шейдер, у копий материалов (те же
    /// материалы у участка и других этажей). nil — фасад целиком, родные материалы.
    /// false — у какой-то геометрии материалов ещё нет (её не трогали: пустой список рисуется белым и без среза).
    @discardableResult private func setCut(_ height: Double?, facade: SCNNode) -> Bool {
        var done = true
        for node in Self.subtree(facade) {
            guard let geometry = node.geometry else { continue }
            let key = ObjectIdentifier(geometry)
            if let height {
                if cutMaterials[key] == nil {
                    guard !geometry.materials.isEmpty else { done = false; continue }
                    cutMaterials[key] = geometry.materials
                    geometry.materials = geometry.materials.map { original in
                        let copy = (original.copy() as? SCNMaterial) ?? original
                        // Свой шейдер поверхности у материала фасада — не трогаем (два набора #pragma не склеить).
                        var modifiers = copy.shaderModifiers ?? [:]
                        if modifiers[.surface] == nil { modifiers[.surface] = Self.cutShader }
                        copy.shaderModifiers = modifiers
                        return copy
                    }
                }
                for material in geometry.materials { material.setValue(NSNumber(value: Float(height)), forKey: "cutHeight") }
            } else if let originals = cutMaterials.removeValue(forKey: key) {
                geometry.materials = originals
            }
        }
        return done
    }
    private var cutMaterials: [ObjectIdentifier: [SCNMaterial]] = [:]

    /// Узел и все его потомки. Фасад этажа дома в несколько этажей склеен в одну геометрию у самого узла (детей нет) —
    /// обход только по детям его бы пропустил.
    private static func subtree(_ node: SCNNode) -> [SCNNode] {
        var nodes = [node]
        node.enumerateChildNodes { child, _ in nodes.append(child) }
        return nodes
    }

    /// Отбросить всё выше `cutHeight` (мировая высота точки — из видовых координат).
    private static let cutShader = """
    #pragma arguments
    float cutHeight;
    #pragma body
    float4 cutWorld = scn_frame.inverseViewTransform * float4(_surface.position, 1.0);
    if (cutWorld.y > cutHeight) { discard_fragment(); }

    """

    /// Слой «Мебель»: предметы на всех этажах.
    func setFurniture(_ visible: Bool) {
        for node in floors.values {
            for room in node.childNodes where room.name?.hasPrefix("hroom-") == true {
                for item in room.childNodes where item.name?.hasPrefix("furniture-") == true { item.isHidden = !visible }
            }
        }
    }

    /// Этаж «призрак» (прозрачный сверху) — касания проходят сквозь него.
    func isGhost(_ level: Int) -> Bool { (floors[level]?.opacity ?? 1) < 0.5 }

    /// Касание: этаж, комната и предмет под пальцем (nil — не дом: активный этаж студии, участок или пусто).
    /// `cut` — этаж «В разрезе»: его фасад и плита спрятаны только шейдером, касание проходит сквозь них к комнатам студии.
    func pick(_ hits: [SCNHitTestResult], cut: Int? = nil) -> (level: Int, room: Int?, item: Int?)? {
        for hit in hits {
            var node: SCNNode? = hit.node
            var item: Int?, room: Int?, level: Int?
            var ours = false
            while let current = node {
                if let name = current.name {
                    if item == nil, name.hasPrefix("furniture-") { item = Int(name.dropFirst(10)) }
                    if room == nil, name.hasPrefix("hroom-") { room = Int(name.dropFirst(6)) }
                    if level == nil, name.hasPrefix("hlevel-") { level = Int(name.dropFirst(7)) }
                    if name == "studioHouse" { ours = true }
                    if name.hasPrefix("room-") { return nil }
                }
                node = current.parent
            }
            guard ours else { return nil }
            guard let level else { continue }
            if isGhost(level) || level == cut { continue }
            return (level, room, room == nil ? nil : item)
        }
        return nil
    }
}

// MARK: - Студия: вход в «Весь дом», ракурсы, этажи, касания

extension ProStudioController {
    /// В доме больше одного этажа — есть «Весь дом».
    /// «Весь дом»: дом в несколько этажей — или любой дом (у него фасады, кровля и участок, разрез — с одного этажа).
    var hasHouse: Bool { levels.count > 1 || setting.kind.hasExterior }

    /// Разрез «Весь дом»: у дома — «В разрезе» (фасады, участок, стены во всю высоту), у квартиры — «Внутри».
    var houseCutPreset: StudioHousePreset { setting.kind.hasExterior ? .cutaway : .inside }

    /// Дом в разрезе: комнаты этажа студии — стены во всю высоту без потолков (как у глаз, но сверху открыто).
    var dollhouse: Bool { wholeHouse && housePreset == .cutaway }

    /// Концепции комнат, выбранные в студии (активный этаж), — их и показывает весь дом.
    private var chosenProposals: [UUID: UUID] {
        rooms.reduce(into: [UUID: UUID]()) { result, room in if let id = room.proposalID { result[room.id] = id } }
    }

    /// «Весь дом»: строится при первом входе (с подсказкой), дальше — мгновенно.
    func enterHouse(_ preset: StudioHousePreset = .outside) {
        guard hasHouse else { return }
        if mode != .inside { mode = .inside }
        houseStage.exterior = setting.kind.hasExterior
        if !houseStage.isBuilt {
            toast = setting.kind.hasExterior ? "Собираем весь дом…".tr : "Собираем всю квартиру…".tr
            Task { @MainActor [weak self] in
                // Кадр с подсказкой успевает показаться до сборки.
                try? await Task.sleep(nanoseconds: 60_000_000)
                guard let self else { return }
                await self.houseStage.buildInBackground(plans: self.plans, chosen: self.chosenProposals)
                self.toast = nil
                self.showHouse(preset, animated: false)
            }
            return
        }
        showHouse(preset, animated: wholeHouse)
    }

    private func showHouse(_ preset: StudioHousePreset, animated: Bool) {
        houseStage.refresh(plans: plans, chosen: chosenProposals, keep: preset == .outside ? nil : level)
        if preset == .outside {
            selection = nil
            // Снаружи касание этажа открывает разрез, а рулетка его перехватывала бы: при любом входе — снова «Выбор»
            // (чип «Весь дом», выбор этажа «Весь дом», «Вписать»).
            if tool == .measure { tool = .select }
            clearMeasure()
        }
        if houseStage.root.parent == nil { scene.rootNode.addChildNode(houseStage.root) }
        let wasDollhouse = dollhouse
        wholeHouse = true
        housePreset = preset
        houseStage.root.isHidden = false
        applyHouse(animated: animated)
        refreshBackdrop()
        applyLayers()
        if wasDollhouse != dollhouse { dollhouseChanged() }
        frameHouseAnimated(animated || preset != .outside)
    }

    /// Вошли в разрез или вышли из него: комнаты этажа — стены во всю высоту или по пояс (в фоне), фон — небо или студия.
    private func dollhouseChanged() {
        hideInteriorTops()
        syncInterior()
        applyLayers()
    }

    /// Обратно к одному этажу.
    func exitHouse() {
        guard wholeHouse else { return }
        let wasDollhouse = dollhouse
        wholeHouse = false
        houseStage.root.isHidden = true
        houseStage.root.removeFromParentNode()
        roomsNode.isHidden = false
        marker.isHidden = false
        if wasDollhouse { dollhouseChanged() }
        refreshBackdrop()
        applyLayers()
        applyCamera(.corner, cycle: false)
    }

    /// Ракурс «Весь дом»; «Снаружи» ещё раз — дом поворачивается.
    func setHousePreset(_ preset: StudioHousePreset) {
        guard wholeHouse else { enterHouse(preset); return }
        // «Снаружи» или «В разрезе» ещё раз — дом поворачивается на четверть (другая сторона участка).
        if preset == housePreset, preset == .outside || preset == .cutaway { houseStage.turn = (houseStage.turn + 1) % 4 }
        showHouse(preset, animated: true)
    }

    /// Этаж разреза в «Весь дом» (правка — на нём).
    func houseLevel(_ newLevel: Int) {
        guard levels.contains(newLevel) else { return }
        if newLevel != level { setLevel(newLevel) }
        if wholeHouse, housePreset == .outside { setHousePreset(.inside) }
    }

    /// После смены этажа: правленый прежний этаж — заново, раскладка и кадр — под новый.
    func houseLevelChanged() {
        guard wholeHouse else { return }
        houseStage.refresh(plans: plans, chosen: chosenProposals, keep: level)
        applyHouse(animated: true)
        frameHouseAnimated(true)
    }

    /// Правка в студии: коробка этажа (и фасады при правке стен) перестроятся, когда понадобятся.
    func houseEdited(walls: Bool) {
        guard houseStage.isBuilt else { return }
        houseStage.dirty.insert(level)
        if walls { houseStage.wallsDirty = true }
    }

    /// Видимость: «Снаружи» — дом целиком (этаж студии спрятан), разрез и «Сверху» — этаж студии и дом вокруг.
    func applyHouse(animated: Bool) {
        guard wholeHouse else { return }
        let outside = housePreset == .outside
        roomsNode.isHidden = outside
        marker.isHidden = outside
        houseStage.layout(active: level, preset: housePreset, furniture: furnitureShown, animated: animated)   // и «Скрыть мебель»
    }

    private func frameHouseAnimated(_ animated: Bool) {
        let size = view.map(\.bounds.size).flatMap { $0.width > 10 && $0.height > 10 ? $0 : nil } ?? canvasSize
        let aspect = size.height > 10 ? size.width / size.height : 0.5
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.65 : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
        frameHouse(aspect: aspect)
        SCNTransaction.commit()
    }

    /// Кадр «Весь дом» по ракурсу.
    func frameHouse(aspect: CGFloat) {
        switch housePreset {
        case .inside: frameCamera(top: false, aspect: aspect)
        case .top: frameCamera(top: true, aspect: aspect)
        case .outside: frameWholeHouse(aspect: aspect)
        case .cutaway: frameWholeHouse(aspect: aspect, cut: true)
        }
    }

    /// Облёт снаружи: весь дом с кровлей в кадре, взгляд чуть сверху, из угла участка. `cut` — разрез: дом до
    /// активного этажа, взгляд круче сверху (видно комнаты и мебель), чуть ближе.
    private func frameWholeHouse(aspect: CGFloat, cut: Bool = false) {
        // Разрез — по комнатам активного этажа (координаты сцены), снаружи — по рамке всех этажей.
        let b = cut ? bounds : houseStage.bounds
        let floor = Float(-houseStage.stack.elevation(level))
        // В разрезе видно дом от земли до потолка активного этажа (выше — убрано).
        let cutHeight = houseStage.stack.elevation(level) + (houseStage.stack.floor(level)?.height ?? 2.7)
        let height = Float(max(3, cut ? cutHeight : houseStage.stack.height))
        let w = Float(b.maxX - b.minX), d = Float(b.maxY - b.minY)
        let center = SIMD3<Float>(Float(b.minX + b.maxX) / 2, floor + height * 0.38, Float(b.minY + b.maxY) / 2)
        let radius = max(3, (w * w + d * d + height * height).squareRoot() / 2)
        let vfov = Float(camera.camera?.fieldOfView ?? 38) * .pi / 180
        let half = min(vfov / 2, atan(tan(vfov / 2) * Float(aspect)))
        let distance = radius / sin(half) * (cut ? 0.9 : 0.98)
        let azimuth: Float = 0.62 + Float(houseStage.turn) * .pi / 2
        let elevation: Float = cut ? 0.62 : 0.4
        let direction = SIMD3<Float>(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))
        // Внизу экрана — панель: дом чуть выше середины кадра.
        let up = lookBasis(from: center + direction * distance, to: center).1
        let aim = center - up * (radius * 0.12)
        let eye = aim + direction * distance
        camera.simdPosition = eye
        camera.simdOrientation = simd_quatf(simd_float3x3(columns: lookBasis(from: eye, to: aim)))
        pivot = SCNVector3(aim.x, aim.y, aim.z)
        if let view {
            view.defaultCameraController.target = pivot
            view.pointOfView = camera
        }
    }

    /// Касание в «Весь дом»: этаж — разрез по нему, предмет — выбрать (правка — на плане этажа). false — не дом.
    func houseTap(_ point: CGPoint) -> Bool {
        guard wholeHouse, let view else { return false }
        let hits = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true])
        guard let picked = houseStage.pick(hits, cut: housePreset == .cutaway ? level : nil) else { return false }
        Haptics.tap()
        let preset: StudioHousePreset = housePreset == .outside ? .inside : housePreset
        if picked.level != level { setLevel(picked.level) }
        if preset != housePreset { showHouse(preset, animated: true) }
        if let room = picked.room, rooms.indices.contains(room) {
            focus = room
            if let item = picked.item, rooms[room].furniture.indices.contains(item) {
                selection = Selection(room: room, item: item)
                toast = String(format: "Этаж %lld · %@".tr, (levels.firstIndex(of: level) ?? 0) + 1, rooms[room].furniture[item].name.tr)
            } else {
                selection = nil
            }
        }
        return true
    }
}

// MARK: - Колонка ракурсов «Весь дом»: Снаружи / Внутри / Сверху, этажи, рулетка

struct StudioHouseColumn: View {
    @ObservedObject var studio: ProStudioController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(StudioHousePreset.presets(exterior: studio.setting.kind.hasExterior)) { preset in
                chip(preset.title(exterior: studio.setting.kind.hasExterior), preset.icon(exterior: studio.setting.kind.hasExterior),
                     on: studio.housePreset == preset && studio.tool != .measure) {
                    if studio.tool == .measure { studio.tool = .select }
                    studio.setHousePreset(preset)
                }
            }
            if studio.levels.count > 1 { floorStack }
            if studio.housePreset != .outside {
                chip("Рулетка", "ruler", on: studio.tool == .measure) {
                    studio.tool = studio.tool == .measure ? .select : .measure
                }
            }
        }
    }

    /// Этажи столбиком, верхний — наверху: касание — разрез по этажу.
    private var floorStack: some View {
        VStack(spacing: 3) {
            ForEach(Array(studio.levels.enumerated().reversed()), id: \.element) { index, level in
                floorButton(index: index, level: level)
            }
        }
        .padding(4)
        .frame(width: 116)
        .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Этажи"))
    }

    private func floorButton(index: Int, level: Int) -> some View {
        let on = studio.level == level && studio.housePreset != .outside
        return Button {
            Haptics.selection()
            withAnimation(.snappy) { studio.houseLevel(level) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.stack.3d.up").font(.system(size: 11, weight: .bold))
                Text(String(format: "Этаж %lld".tr, index + 1)).maketFont(13, .bold, relativeTo: .footnote).lineLimit(1)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
            .padding(.horizontal, 9).frame(minHeight: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if on { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accentGradient) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressScale)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func chip(_ title: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { action() } } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(title.tr).maketFont(13, .bold, relativeTo: .footnote).lineLimit(1)
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background {
                if on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.fill) }
            }
            .glassSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Перенос узлов SceneKit и планов между потоками при сборке дома (узлы ещё не в сцене — ими владеет один поток).
struct HouseBuildBox<T>: @unchecked Sendable { let value: T }
