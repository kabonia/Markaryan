import SwiftUI
import Combine
import SceneKit
import AVFoundation

// MARK: - 3D‑прогулка: идёте по своей квартире с новым дизайном, мини‑карта плана в углу, авто‑тур как в кино,
// видео тура для соцсетей и объявлений (16:9 и 9:16), «Как сейчас / С дизайном», «День / Вечер», ИИ‑кадр.

extension WalkMap {
    init(layout: ApartmentLayout) {
        self.init(rooms: layout.rooms.map { WalkRoom(id: $0.id, name: $0.name, plan: $0.plan, label: $0.labelPoint) })
    }
}

// MARK: Сцена

/// Тяжёлая часть сцены прогулки — комнаты (с дизайном и «как сейчас») и коробки других этажей. Собирается не на
/// главном потоке (`WalkthroughStage.prebuild`); сцена из готового ставится на главном за один шаг.
struct WalkPrebuilt {
    let design: [SCNScene]
    let asIs: [SCNScene?]
    let shells: [SCNNode]?
}

/// Все комнаты в одной сцене: в каждой — свой дизайн (или как снято), свой свет; небо и земля за окнами.
@MainActor final class WalkthroughStage {
    private(set) var map: WalkMap
    let scene = SCNScene()
    let camera = SCNNode()
    private var design: [SCNNode] = []
    private var scanned: [SCNNode] = []
    private var lights: [SCNNode] = []
    private let sun = SCNNode()
    private let ambient = SCNNode()
    /// Отражённый свет снизу на потолки (категория `ceilingBit`).
    private let bounce = SCNNode()
    /// Категория узлов потолка: их одних освещает `bounce` (бит 0 — общий свет — у них остаётся).
    nonisolated static let ceilingBit = 1 << 4
    private var lit: Int?
    /// Как в студии: рельеф материалов, тени под мебелью, свет из окон своей комнаты, её отражение в полу. nil, самая слабая
    /// ступень и эскизы для ИИ (`flat`) — прежний ровный свет.
    var look: SceneQuality? { didSet { if look != oldValue { restyle() } } }
    /// Свет сцены сменился: ближайшие кадры — не о скорости телефона.
    var relit: (() -> Void)?
    private let insideLight = StudioInsideLight()
    private var flattened = false
    private var rich: Bool { (look ?? .plain) > .plain && !flattened }
    /// Споты всех комнат: при свете из окон не горят.
    private let lampRoot = SCNNode()
    /// Вечером со двора свет горит в каждом окне: одна лампа без теней на комнату с окнами. В гараже света нет.
    private let windowLamps = SCNNode()
    /// Все биты комнат: свет окон и отражение в полу — для комнат, а не для двора за стеной.
    private var roomReach = 0
    /// День на улице, пока смотрят из дома: в окно она светлее комнаты.
    private let skylight = SCNNode()
    private var baseIntensity: [ObjectIdentifier: CGFloat] = [:]
    /// Доля яркости ламп соседних комнат (`activate(room:)`); лампы своей комнаты — 1.
    private var lampShare: [ObjectIdentifier: CGFloat] = [:]
    /// Лампы соседних комнат (через дверь или проём) — на 0,6: комната за дверью не серая коробка. Светят они только
    /// свою комнату (`roomBits`), не пол и стены этой комнаты сквозь перегородку.
    private static let neighbourShare: CGFloat = 0.6
    /// Сколько спотов соседних комнат горит (ближние к проёму — первыми).
    private static let neighbourSpots = 8
    /// Биты категорий комнат (`roomBits`): младшие 32 бита без общего (0), бита улицы (`exteriorBit`, 3), потолочного
    /// (`ceilingBit`, 4) и бита зрителя 360° (`Live360Viewer.overlayBit`, 19).
    nonisolated static let roomBitPool: [Int] = (5...31).filter { $0 != 19 }.map { 1 << $0 }
    /// Категория улицы (фасад, участок, двор) — та же, что ставит `WalkExteriorBuilder` (бит 3): вечерние фонари
    /// и подсветка свеса светят только её (и копии 360°), а не комнаты сквозь фасад. Солнце, небо и общий свет
    /// (маска по умолчанию) светят улицу, как раньше.
    nonisolated static let exteriorBit = WalkExteriorBuilder.exteriorBit
    /// Комнаты других этажей — для света в их окнах (`windowLamps`).
    nonisolated static let floorsBit = 1 << 2
    /// Досягаемость светильника комнаты: свет гаснет к 5 м (`attenuationEndDistance`), плюс запас на толщину стен.
    nonisolated static let lampReach = 5.5
    /// Проём без двери не уже этого (м) — комнаты одно пространство, свет их ламп общий (`roomBits`).
    nonisolated static let openSpan = 1.5
    private(set) var evening = false
    /// Показан дизайн (true) или комната как сейчас (false).
    private(set) var after = true
    let hasDesign: Bool
    /// Улица вокруг дома: участок, терраса у входа, фасад. nil — строить не из чего.
    let site: WalkSite?
    private(set) var exterior: WalkExteriorBuilder.Built?
    private var isOutside = false
    /// Золотая метка цели маршрута.
    private let beacon = SCNNode()
    /// Тип объекта: у квартиры и помещения нет улицы, за окнами — вид с этажа (`WindowStreet`).
    let setting: ObjectSetting
    /// Фон за окнами квартиры; nil — дом (небо с холмами и газон).
    let backdrop: BackdropPlan?
    /// Коробки других этажей, улица за окнами квартиры, парапеты балконов и земля вокруг дома — для эскизов и 360°.
    private var shells: [SCNNode] = []
    private var street: SCNNode?
    private var parapets: [SCNNode] = []
    private var ground: SCNNode?
    /// Квартира: фотореалистичный вид за окнами («плашка» 360°) стоит фоном сцены вместо нарисованного вида.
    private(set) var plateApplied = false
    private var plateBackground: UIImage?
    /// Грани плашки окна — образец вида за окном для ИИ в комнатах.
    private(set) var plateFaces: [UIImage]?
    /// Дом: готовые кубы кольца улицы — на время снимка комнаты ложатся на фасад, двор и землю.
    private(set) var streetCubes: [Live360Cube] = []
    /// Небо из кубов улицы (фон на время снимка комнаты).
    private var streetSky: UIImage?
    /// Текстуры панорам улицы для снимков комнат — уходят вместе со сценой прогулки.
    private let projectionCache = Live360Projection.Cache()
    private let device = MTLCreateSystemDefaultDevice()
    /// Зритель «Живого рендера 360°» этой сцены (создаётся при первом входе в 360°).
    private var liveViewer: Live360Viewer?

    /// Комнаты и коробки других этажей — без главного потока (те же сцены, что строит `init`).
    nonisolated static func prebuild(map: WalkMap, bodies: [WallBody]?, house: WalkHouse?, level: Int, rich: Bool = false) -> WalkPrebuilt {
        let hasDesign = map.rooms.contains { !$0.plan.proposals.isEmpty }
        let cuts = house?.cuts(level: level) ?? [:]
        var design: [SCNScene] = [], asIs: [SCNScene?] = []
        for (index, room) in map.rooms.enumerated() {
            let body = bodies.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            design.append(roomScene(room, body: body, cuts: cuts[index], design: true, rich: rich))
            asIs.append(hasDesign ? roomScene(room, body: body, cuts: cuts[index], design: false, rich: rich) : nil)
        }
        let shells = house.map { house in
            house.floors.filter { $0.level != level }.map { house.shell($0, offset: house.stack.offset($0.level, from: level)) }
        }
        return WalkPrebuilt(design: design, asIs: asIs, shells: shells)
    }

    /// Комната прогулки: проёмы лестниц в полу и потолке этого этажа; с дизайном — обжитая (книги, пледы, посуда),
    /// «как сейчас» — как снята. Без дома (план в один этаж) — проём над своей лестницей из каталога, как у 3D комнаты
    /// (`Room3DBuilder.autoCuts`): марш не упирается в сплошной потолок. Этажа выше нет — проём закрыт крышкой на уровне
    /// его пола (ниша над маршем, а не вид на изнанку кровли).
    nonisolated static func roomScene(_ room: WalkRoom, body: WallBody?, cuts: RoomCuts?, design: Bool, rich: Bool = false) -> SCNScene {
        let proposal = design ? room.plan.proposals.last : nil
        let ceiling = Double(max(2.2, min(room.plan.ceilingHeight, 8)))
        let own = cuts == nil ? Room3DBuilder.autoCuts(plan: room.plan, proposal: proposal?.placed(in: room.plan), ceiling: ceiling) : nil
        let scene = Room3DBuilder.scene(plan: room.plan, proposal: proposal, mode: .interior, walk: true, body: body,
                                        cuts: cuts ?? own, livedIn: design)
        if let own, !own.ceilingHoles.isEmpty { capWells(scene, plan: room.plan, cuts: own, ceiling: ceiling) }
        if rich {
            var plan = room.plan
            let placed = proposal?.placed(in: plan)
            plan.proposals = placed.map { [$0] } ?? []
            StudioRealism.dress(scene.rootNode, room: StudioRoom(plan: plan, proposalID: placed?.id, turn: 0, shift: PlanPoint(x: 0, y: 0)), interior: false)
        }
        return scene
    }

    /// Крышка над проёмом лестницы без этажа выше: на верху облицовки проёма (низ пола «этажа выше», как у
    /// `Room3DBuilder` в прогулке), материалом потолка комнаты; узел «ceiling» — его, как и потолок, светит отражённый
    /// свет (`markCeilings`).
    nonisolated private static func capWells(_ scene: SCNScene, plan: FloorPlan, cuts: RoomCuts, ceiling: Double) {
        let b = plan.bounds
        let outline = plan.floorPolygon.count >= 3 ? plan.floorPolygon
            : [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
        let storey = cuts.storey ?? ceiling + HouseStack.slab
        let materials = scene.rootNode.childNode(withName: "ceiling", recursively: false)?.geometry?.materials ?? []
        for hole in cuts.ceilingHoles {
            let clipped = HouseStack.clip(outline, to: hole)
            guard clipped.count >= 3 else { continue }
            let shape = SCNShape(path: Room3DBuilder.holedPath(clipped, holes: []), extrusionDepth: 0.02)
            if !materials.isEmpty { shape.materials = materials }
            let cap = SCNNode(geometry: shape)
            cap.eulerAngles.x = .pi / 2
            // Облицовка проёма — до storey − 0,021: крышка ложится на неё без щели.
            cap.position.y = Float(storey - 0.011)
            cap.name = "ceiling"
            scene.rootNode.addChildNode(cap)
        }
    }

    /// `house` — дом в несколько этажей: этаж `level` строится на нуле, остальные этажи — коробками на своей высоте,
    /// фасад и участок — всего дома (вышли на улицу — видно весь дом, из окна второго этажа — двор внизу).
    /// `prebuilt` — комнаты, собранные заранее не на главном потоке (`prebuild`).
    init(map: WalkMap, bodies: [WallBody]?, scannedVariant: Bool = true, house: WalkHouse? = nil, level: Int = 0,
         setting: ObjectSetting = .demoHouse, prebuilt: WalkPrebuilt? = nil, look: SceneQuality? = nil) {
        self.map = map
        self.setting = setting
        self.look = look
        hasDesign = map.rooms.contains { !$0.plan.proposals.isEmpty }
        // На улицу выходят только с первого этажа (через входную дверь); у квартиры улицы нет вовсе.
        let street = setting.kind.hasExterior && (house.map { $0.isGround(level) } ?? true)
        site = street ? WalkSite(map: map) : nil
        backdrop = setting.kind.inBuilding ? BackdropPlan.make(setting: setting, map: map, levelIndex: house.map { $0.number(level) - 1 } ?? 0) : nil
        let lift = house?.stack.elevation(level) ?? 0
        let cuts = house?.cuts(level: level) ?? [:]
        let categories = Self.roomBits(map)
        roomReach = categories.reduce(0, |)
        scene.rootNode.addChildNode(lampRoot)
        for (index, room) in map.rooms.enumerated() {
            let body = bodies.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            let designScene = prebuilt.flatMap { $0.design.indices.contains(index) ? $0.design[index] : nil }
                ?? Self.roomScene(room, body: body, cuts: cuts[index], design: true, rich: rich)
            let (group, light) = Self.group(designScene, keepLights: true)
            group.name = "room-\(index)"
            Self.confine(group, bit: categories[index])
            Self.confine(light, bit: categories[index])
            design.append(group); lights.append(light)
            scene.rootNode.addChildNode(group)
            lampRoot.addChildNode(light)
            light.isHidden = true
            if hasDesign && scannedVariant {
                let asIsScene = prebuilt.flatMap { $0.asIs.indices.contains(index) ? $0.asIs[index] : nil }
                    ?? Self.roomScene(room, body: body, cuts: cuts[index], design: false, rich: rich)
                let (asIs, _) = Self.group(asIsScene, keepLights: false)
                asIs.name = "room-\(index)-asis"
                Self.confine(asIs, bit: categories[index])
                asIs.isHidden = true
                scanned.append(asIs)
                scene.rootNode.addChildNode(asIs)
            }
        }
        for group in lights {
            for lamp in group.childNodes {
                baseIntensity[ObjectIdentifier(lamp)] = lamp.light?.intensity ?? 120
                // Пятно светильника (углы и затухание по времени суток) — `tuneLamps`.
                lamp.light?.attenuationEndDistance = 5
            }
        }
        // Улица: фасад, кровля, терраса, двор — тот же дом снаружи.
        if let house {
            // Весь дом: другие этажи — коробками (без света, одной геометрией на комнату), фасад и участок — по первому этажу.
            let shells = prebuilt?.shells
                ?? house.floors.filter { $0.level != level }.map { house.shell($0, offset: house.stack.offset($0.level, from: level)) }
            for shell in shells { scene.rootNode.addChildNode(shell) }
            self.shells = shells
            // Проём лестницы открыт: споты комнаты у проёма светят и в него — на марш и пол этажа ниже (а этаж ниже
            // виден только сквозь проём). Коробки этажей ниже — ещё и в категорию комнат с проёмом в полу этого этажа.
            var wellBits = 0
            for (index, cut) in cuts where !cut.floorHoles.isEmpty && categories.indices.contains(index) { wellBits |= categories[index] }
            if wellBits != 0 {
                for shell in shells where shell.position.y < 0 {
                    shell.enumerateHierarchy { node, _ in node.categoryBitMask |= wellBits }
                }
            }
            if setting.kind.hasExterior, let built = house.exterior() {
                built.root.position.y = Float(-lift)
                scene.rootNode.addChildNode(built.root)
                exterior = built
            }
        } else if let site {
            let built = WalkExteriorBuilder.build(map: map, bodies: bodies, site: site)
            scene.rootNode.addChildNode(built.root)
            exterior = built
        }
        // Фонари улицы светят только улицу (`exteriorBit`): вечером свет у входа и под свесом не ложится на стены и пол
        // комнат сквозь фасад.
        if let exterior { Self.isolateStreetLamps(exterior) }
        // Слитый в одну геометрию фасад откликается на все биты: свет комнат ложился бы на стены снаружи.
        for node in exterior?.floors ?? [] { node.categoryBitMask &= ~(roomReach | Self.floorsBit) }
        // Секционные ворота гаража строит фасад, но изнутри они — стена гаража: их светят лампы гаража (без бита
        // комнаты вечером ворота были бы тёмными — только общий свет и зонд). Гараж — в 0,6 м от полотна внутрь
        // (локальная +z ворот — наружу); ручка снаружи (z > 0) — без бита.
        if site != nil, let root = exterior?.root {
            root.enumerateHierarchy { node, _ in
                guard node.geometry != nil, node.name == "door-garage", node.position.z <= 0.01 else { return }
                let axis = node.simdWorldTransform.columns.2, at = node.simdWorldTransform.columns.3
                let flat = (axis.x * axis.x + axis.z * axis.z).squareRoot()
                guard flat > 1e-3 else { return }
                let inside = PlanPoint(x: Double(at.x - axis.x / flat * 0.6), y: Double(at.z - axis.z / flat * 0.6))
                if let room = self.map.room(at: inside), categories.indices.contains(room) { WalkthroughStage.confine(node, bit: categories[room]) }
            }
        }
        if let backdrop {
            let b = map.bounds
            let ring = WindowStreet(backdrop.view).ring(around: PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2))
            // Улицу отражает и пол комнаты.
            for card in ring.childNodes { card.categoryBitMask |= roomReach }
            scene.rootNode.addChildNode(ring)
            self.street = ring
            parapets = WalkWindowDressing.parapets(map: map)
            for node in parapets {
                // Парапет стоит у окна внутри балкона — его светят лампы балкона (и только они).
                if let room = map.room(at: PlanPoint(x: Double(node.position.x), y: Double(node.position.z))) {
                    Self.confine(node, bit: categories[room])
                }
                scene.rootNode.addChildNode(node)
            }
        } else {
            // Земля вокруг дома — её видно в окна.
            let ground = SCNFloor()
            ground.reflectivity = 0
            // Та же трава, что на газоне участка (у SCNFloor UV — метры: плитка травы 3 м).
            ground.materials = [GroundMaterials.grass(scale: 1 / 3)]
            let groundNode = SCNNode(geometry: ground); groundNode.position.y = Float(-0.08 - lift)
            groundNode.name = "walkGround"
            // Газон у дома светят и фонари улицы (их свет — только для категории улицы).
            groundNode.categoryBitMask |= Self.exteriorBit
            scene.rootNode.addChildNode(groundNode)
            self.ground = groundNode
        }
        Self.sharpen(scene.rootNode)

        sun.light = SCNLight(); sun.light?.type = .directional; sun.light?.castsShadow = true
        // Тень солнца — полная (альфа 1): при 0,35 в тени оставалось 65 % солнца — ниши, свесы и комнаты под кровлей
        // светились как открытая стена, а снаружи не было ни одной читаемой тени. Каскады — чёткие тени вблизи
        // (столбики, перила, свес кровли) без «мыла» карты на 300 м.
        sun.light?.shadowColor = UIColor.black
        sun.light?.shadowMapSize = CGSize(width: 2048, height: 2048)
        sun.light?.maximumShadowDistance = 50
        sun.light?.shadowCascadeCount = 3
        sun.light?.shadowCascadeSplittingFactor = 0.35
        sun.eulerAngles = SCNVector3(-Float.pi / 3.2, Float.pi / 5, 0)
        // Дом: солнце — по участку (косой свет на входной фасад: видны облицовка, откосы, цоколь), одно для всех этажей.
        if let backdrop {
            // У квартиры — с той стороны, куда смотрит больше окон, но не в лоб.
            let s = backdrop.sunDirection
            sun.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 0, -1), to: -simd_normalize(SIMD3<Float>(Float(s.x), Float(s.up), Float(s.y))))
        } else if let lightSite = site ?? house.flatMap({ $0.floors.first.flatMap { WalkSite(map: $0.map) } }) {
            Self.aimSun(sun, site: lightSite)
        }
        scene.rootNode.addChildNode(sun)
        ambient.light = SCNLight(); ambient.light?.type = .ambient
        scene.rootNode.addChildNode(ambient)
        // Отражённый от пола свет на потолок: споты светят только вниз, зонд снизу тёмный — белый потолок был серым
        // (вдвое темнее стен). Слабый свет снизу вверх, только для потолков (своя категория), без теней.
        bounce.light = SCNLight()
        bounce.light?.type = .directional
        bounce.light?.castsShadow = false
        bounce.light?.categoryBitMask = Self.ceilingBit
        bounce.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        scene.rootNode.addChildNode(bounce)
        Self.markCeilings(scene.rootNode)
        skylight.light = SCNLight()
        skylight.light?.type = .ambient
        skylight.light?.color = UIColor(red: 0.93, green: 0.97, blue: 1, alpha: 1)
        skylight.light?.categoryBitMask = Self.exteriorBit
        skylight.isHidden = true
        scene.rootNode.addChildNode(skylight)
        scene.rootNode.addChildNode(insideLight.root)
        if site != nil {
            func lights(_ room: WalkRoom) -> Bool { !room.plan.windows.isEmpty && RoomKind.fromScan(room.plan) != .garage }
            for (room, bit) in zip(map.rooms, categories) where lights(room) { windowLamps.addChildNode(Self.windowLamp(room, floor: 0, bit: bit)) }
            if let house {
                for floor in house.floors where floor.level != level {
                    let base = house.stack.offset(floor.level, from: level)
                    for room in floor.map.rooms where lights(room) { windowLamps.addChildNode(Self.windowLamp(room, floor: base, bit: Self.floorsBit)) }
                }
                for shell in shells { shell.enumerateHierarchy { node, _ in node.categoryBitMask |= Self.floorsBit } }
            }
            windowLamps.isHidden = true
            scene.rootNode.addChildNode(windowLamps)
        }

        let cam = SCNCamera()
        cam.zNear = 0.05; cam.zFar = 300
        cam.projectionDirection = .horizontal
        cam.fieldOfView = 78
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        camera.camera = cam
        scene.rootNode.addChildNode(camera)
        buildBeacon()
        setEvening(false)
    }

    /// Метка цели: жёлтое кольцо на земле и тонкий луч — видно издалека, куда идти.
    private func buildBeacon() {
        let gold = SCNMaterial()
        gold.lightingModel = .constant
        gold.diffuse.contents = Brand.markFill
        let ring = SCNTorus(ringRadius: 0.36, pipeRadius: 0.03)
        ring.materials = [gold]
        let ringNode = SCNNode(geometry: ring)
        ringNode.position.y = 0.05
        ringNode.runAction(.repeatForever(.sequence([.scale(to: 1.3, duration: 0.9), .scale(to: 1.0, duration: 0.9)])))
        beacon.addChildNode(ringNode)
        let glow = SCNMaterial()
        glow.lightingModel = .constant
        glow.diffuse.contents = UIColor(red: 0.94, green: 0.83, blue: 0.56, alpha: 1)
        glow.transparency = 0.4
        glow.writesToDepthBuffer = false
        let pillar = SCNCylinder(radius: 0.025, height: 2.1)
        pillar.materials = [glow]
        let pillarNode = SCNNode(geometry: pillar)
        pillarNode.position.y = 1.1
        beacon.addChildNode(pillarNode)
        beacon.castsShadow = false
        beacon.isHidden = true
        scene.rootNode.addChildNode(beacon)
    }

    func showBeacon(at point: PlanPoint?) {
        guard let point else { beacon.isHidden = true; return }
        beacon.position = SCNVector3(Float(point.x), 0, Float(point.y))
        beacon.isHidden = false
    }

    /// Снимки для ИИ, фото и видео — без метки маршрута.
    func withoutBeacon<T>(_ body: () -> T) -> T {
        let hidden = beacon.isHidden
        beacon.isHidden = true
        defer { beacon.isHidden = hidden }
        return body()
    }

    /// Вышли на улицу или вернулись: вечерний свет у входа горит только снаружи; днём на улице — свой свет
    /// (небо и яркое солнце с полными тенями), в доме — свет комнаты.
    func setOutside(_ value: Bool) {
        isOutside = value
        exterior?.lamps.isHidden = !(evening && value)
        applyLighting(outside: value)
    }

    /// Объектив экрана по форме вида: в портрете — вертикальный угол 90° (≈ 49° по ширине, как основная камера
    /// телефона), иначе горизонтальные 78°. Горизонтальные 78° в портрете давали ~121° по высоте: круглые споты
    /// у края кадра — овалами, стены заваливались, пол у ног «раздувался».
    func fitLens(to size: CGSize) {
        guard size.width > 1, size.height > 1, let lens = camera.camera else { return }
        Self.shapeLens(lens, portrait: size.height > size.width)
    }

    /// Тело — с объективом под кадр `portrait` (фото 4K любой ориентации), потом объектив как был.
    func withLens<T>(portrait: Bool, _ body: () -> T) -> T {
        guard let lens = camera.camera else { return body() }
        let direction = lens.projectionDirection, angle = lens.fieldOfView
        Self.shapeLens(lens, portrait: portrait)
        defer { lens.projectionDirection = direction; lens.fieldOfView = angle }
        return body()
    }

    private static func shapeLens(_ lens: SCNCamera, portrait: Bool) {
        let direction: SCNCameraProjectionDirection = portrait ? .vertical : .horizontal
        let angle: CGFloat = portrait ? 90 : 78
        if lens.projectionDirection != direction { lens.projectionDirection = direction }
        if lens.fieldOfView != angle { lens.fieldOfView = angle }
    }

    /// Солнце дома: с улицы со стороны входа, повёрнуто на 40° — входной фасад в косом свете (не в лоб), высота 38°.
    private static func aimSun(_ sun: SCNNode, site: WalkSite) {
        let turn = 40.0 * Double.pi / 180, elevation = 38.0 * Double.pi / 180
        let x = site.out.x * cos(turn) - site.out.y * sin(turn)
        let z = site.out.x * sin(turn) + site.out.y * cos(turn)
        let length = max(1e-6, (x * x + z * z).squareRoot())
        // К солнцу; свет идёт обратно.
        let toSun = SIMD3<Float>(Float(x / length * cos(elevation)), Float(sin(elevation)), Float(z / length * cos(elevation)))
        sun.simdPosition = .zero
        sun.simdLook(at: -toSun, up: SIMD3<Float>(0, 1, 0), localFront: SIMD3<Float>(0, 0, -1))
    }

    /// Потолки (и облицовка проёма лестницы) — в категорию отражённого света, общий свет остаётся. Архитектура
    /// других этажей (`walkShellArchitecture`, одна геометрия на комнату) — тоже: свет снизу ложится только на грани,
    /// смотрящие вниз (потолок этажа выше в проёме лестницы), стены и пол он не трогает.
    private static func markCeilings(_ root: SCNNode) {
        root.enumerateHierarchy { node, _ in
            guard let name = node.name, name == "ceiling" || name == "wellLiner" || name.hasPrefix("walkShellArchitecture") else { return }
            node.enumerateHierarchy { child, _ in child.categoryBitMask |= ceilingBit }
        }
    }

    /// Всё, что меняется с часом и видом: улица за окном, абажуры, лампы мебели, тени под ней, свет и объектив.
    private func restyle() {
        if look != nil {
            for group in design + scanned { style(group) }
        }
        if let street {
            StudioRealism.shine(street, evening: evening, flat: !rich, soft: false)
            // Вид из окна уже нарисован для этой квартиры — днём за окнами он.
            street.isHidden = plateApplied && !evening
        }
        applyLighting(outside: isOutside)
    }

    private func style(_ group: SCNNode) {
        StudioRealism.turn(group, evening: evening, flat: !rich)
        StudioRealism.dim(group, to: rich ? (evening ? StudioTune.lampEvening : StudioTune.lampRoom) : .greatestFiniteMagnitude)
        group.childNode(withName: StudioRealism.overlay, recursively: false)?.isHidden = !rich
    }

    /// Тело — при ровном свете и без накладок: эскизы для ИИ и всё, что берёт свет прогулки себе.
    func flat<T>(_ body: () -> T) -> T {
        guard rich else { return body() }
        flattened = true
        restyle()
        defer {
            flattened = false
            restyle()
        }
        return body()
    }

    /// Свет сцены: в доме — от окон комнаты, где стоят, на улице и в эскизах — ровный.
    private func applyLighting(outside: Bool) {
        let room = rich && !outside ? lit : nil, dusk = rich && outside && evening && backdrop == nil
        lampRoot.isHidden = room != nil || dusk
        windowLamps.isHidden = !dusk
        insideLight.root.isHidden = room == nil
        skylight.isHidden = room == nil || evening
        if let room { roomLight(room) } else { evenLight(outside: outside, dusk: dusk) }
        relit?()
    }

    private func roomLight(_ room: Int) {
        let rooms = map.rooms.map { StudioRoom(plan: $0.plan, proposalID: after ? $0.plan.proposals.last?.id : nil, turn: 0, shift: PlanPoint(x: 0, y: 0)) }
        insideLight.show(room, in: rooms, evening: evening, level: look ?? .full, reach: roomReach | Live360Viewer.overlayBit)
        if let around = insideLight.around {
            scene.lightingEnvironment.contents = around.image
            scene.lightingEnvironment.intensity = around.gain
        }
        ambient.light?.intensity = CGFloat(StudioTune.ambient + insideLight.fill * 500)
        ambient.light?.color = evening ? UIColor(red: 1, green: 0.9, blue: 0.79, alpha: 1) : UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 1)
        bounce.light?.intensity = 0
        skylight.light?.intensity = StudioTune.outdoors
        sun.light?.intensity = evening ? 0 : StudioTune.sun
        sun.light?.color = UIColor(red: 1, green: 0.965, blue: 0.9, alpha: 1)
        sun.light?.shadowRadius = 2
        sun.light?.shadowSampleCount = 16
        // Открыт рендер 360° — объектив у него.
        guard let lens = camera.camera, liveViewer?.holdsCamera != true else { return }
        StudioLook.apply(look ?? .full, to: lens, eye: true)
        lens.exposureOffset -= insideLight.glare
    }

    /// Снаружи днём — дневное небо (зенит, светлый горизонт, отсвет травы) и солнце с полными тенями. На экране (`airy`) небо
    /// светит в тени щедро: фасад против солнца остаётся светлым, двор не чернеет. Эскизам для ИИ — прежний контраст ~6:1.
    /// В доме — ровный зонд интерьера, споты и отражённый свет на потолок.
    private func evenLight(outside: Bool, dusk: Bool) {
        let value = evening
        let street = outside && backdrop == nil && !value, airy = street && rich
        let probe: UIImage = airy ? Self.airyProbe : street ? Self.outdoorProbe : Room3DBuilder.interiorProbe(evening: value)
        if (scene.lightingEnvironment.contents as? UIImage) !== probe { scene.lightingEnvironment.contents = probe }
        scene.lightingEnvironment.intensity = airy ? 1 : street ? 0.45 : dusk ? StudioTune.duskSky : (value ? 0.2 : 0.9)
        if let lamps = exterior?.lamps { StudioRealism.share(lamps, dusk ? StudioTune.porch : 1) }
        if dusk { StudioRealism.share(windowLamps, StudioTune.window) }
        sun.light?.intensity = value ? 0 : airy ? 1700 : street ? 2200 : 650
        sun.light?.color = street ? UIColor(red: 1, green: 0.95, blue: 0.88, alpha: 1) : UIColor(red: 1, green: 0.96, blue: 0.9, alpha: 1)
        sun.light?.shadowRadius = street ? 2.5 : 4
        sun.light?.shadowSampleCount = street ? 16 : 8
        ambient.light?.intensity = street ? 0 : (value ? 28 : 95)
        ambient.light?.color = value ? UIColor(red: 0.75, green: 0.8, blue: 1, alpha: 1) : UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 1)
        // Отражённый свет на потолок: днём — от светлого пола и стен, вечером — тёплый от ламп.
        bounce.light?.intensity = value ? 110 : 420
        bounce.light?.color = value ? UIColor(red: 1, green: 0.86, blue: 0.68, alpha: 1) : UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 1)
        guard let lens = camera.camera, liveViewer?.holdsCamera != true else { return }
        lens.wantsHDR = true
        lens.whitePoint = dusk ? StudioTune.duskWhite : airy ? StudioTune.white : 1.6
        lens.exposureOffset = dusk ? StudioTune.dusk : value ? 0.1 : airy ? 0 : street ? -0.7 : -0.2
        lens.saturation = airy ? 1.04 : 1
        lens.contrast = airy ? 0.06 : 0
        lens.vignettingIntensity = 0.12
        lens.vignettingPower = 0
        // Светильник и окно чуть светятся вокруг; слабый телефон рисует без этого и без теней в углах.
        lens.bloomThreshold = 1
        lens.bloomBlurRadius = 9
        lens.bloomIntensity = (look ?? .plain) > .plain && !flattened ? 0.14 : 0
        let shade = look == nil || look == .full || flattened
        lens.screenSpaceAmbientOcclusionIntensity = !shade ? 0 : street ? 0.7 : 0.45
        lens.screenSpaceAmbientOcclusionRadius = street ? 0.9 : 0.22
        lens.screenSpaceAmbientOcclusionBias = 0.03
    }

    /// Дневное небо для света улицы (равнопромежуточная проекция): зенит синий, горизонт светлый, снизу — отсвет травы.
    /// Солнечного пятна в зонде нет: ключевой свет — направленное солнце, второе пятно дало бы блик не с той стороны.
    private static let outdoorProbe = skyProbe(ground: [0.30, 0.33, 0.22])
    /// На экране газон и настил под солнцем отсвечивают вверх сильнее: низ навеса и свесов не уходит в тёмную зелень.
    private static let airyProbe = skyProbe(ground: [0.52, 0.51, 0.44])

    private static func skyProbe(ground: [Double]) -> UIImage {
        let width = 512, height = 256
        let zenith: [Double] = [0.30, 0.45, 0.75], horizon: [Double] = [0.80, 0.85, 0.90]
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            // Высота над горизонтом: +π/2 — зенит (верх картинки), −π/2 — надир.
            let part: Double = (Double(row) + 0.5) / Double(height)
            let elevation: Double = (0.5 - part) * Double.pi
            let s: Double = sin(elevation)
            // Небо светлеет к горизонту плавно, земля — быстро (отсвет у самого горизонта).
            let k: Double = s >= 0 ? pow(s, 0.6) : min(1, -s * 3)
            let to: [Double] = s >= 0 ? zenith : ground
            var rgb: [UInt8] = [0, 0, 0]
            for c in 0..<3 {
                let value: Double = horizon[c] + (to[c] - horizon[c]) * k
                rgb[c] = UInt8(max(0, min(255, (value * 255).rounded())))
            }
            for column in 0..<width {
                let i = (row * width + column) * 4
                pixels[i] = rgb[0]; pixels[i + 1] = rgb[1]; pixels[i + 2] = rgb[2]
            }
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let image: CGImage? = pixels.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        return image.map { UIImage(cgImage: $0) } ?? UIImage()
    }

    var streetRoots: [SCNNode] { exterior.map { [$0.root] } ?? [] }

    /// Чёткие текстуры в 4K: мип‑уровни и анизотропная фильтрация — пол и стены не «мылятся» вдали и под углом.
    private static func sharpen(_ root: SCNNode) {
        root.enumerateHierarchy { node, _ in
            for material in node.geometry?.materials ?? [] {
                for property in [material.diffuse, material.normal, material.roughness] {
                    property.mipFilter = .linear
                    property.minificationFilter = .linear
                    property.magnificationFilter = .linear
                    property.maxAnisotropy = 16
                }
            }
        }
    }

    /// Узлы комнаты без её камеры, солнца и общего света; светильники — отдельной группой (включаются по комнатам).
    private static func group(_ built: SCNScene, keepLights: Bool) -> (SCNNode, SCNNode) {
        let group = SCNNode(), light = SCNNode()
        for child in built.rootNode.childNodes {
            switch child.name {
            case "camera", "sun", "ambient": continue
            case "roomLight":
                if keepLights { child.removeFromParentNode(); light.addChildNode(child) }
            default:
                child.removeFromParentNode(); group.addChildNode(child)
            }
        }
        return (group, light)
    }

    /// Бит категории каждой комнаты этажа (из `roomBitPool`). Споты прогулки — без теней, и свет лампы шёл сквозь стены:
    /// споты соседней комнаты (горят на 0,6) светили через перегородку на пол и стены у двери — днём на ~0,6 м, вечером
    /// на ~1,5 м. Теперь светильники комнаты светят только узлы с её битом, а то, что видно в дверь, — соседняя комната —
    /// освещено её собственными лампами. Комнаты, соединённые проёмом без двери шире `openSpan` (кухня‑гостиная), — одно
    /// пространство: у них один бит, свет ламп общий (без тёмной полосы по линии проёма). Зонам, между которыми меньше
    /// `lampReach`, — разные биты (жадно, по порядку комнат); если на огромном этаже биты кончились — бит той из близких
    /// зон, что дальше всех.
    nonisolated static func roomBits(_ map: WalkMap) -> [Int] {
        let outlines = map.rooms.map(\.plan.outline)
        /// Расстояние от точки до контура комнаты `j`.
        func reach(_ p: PlanPoint, _ j: Int) -> Double {
            let outline = outlines[j]
            guard outline.count >= 2 else { return .infinity }
            return outline.indices.map { PlanMath.distance(p, toSegment: outline[$0], outline[($0 + 1) % outline.count]) }.min() ?? .infinity
        }
        /// Зазор между контурами двух комнат (0 — касаются или заходят друг в друга).
        func gap(_ i: Int, _ j: Int) -> Double {
            let a = outlines[i], b = outlines[j]
            guard a.count >= 3, b.count >= 3 else { return 0 }
            if a.contains(where: { PlanMath.contains(b, $0) }) || b.contains(where: { PlanMath.contains(a, $0) }) { return 0 }
            return min(a.map { reach($0, j) }.min() ?? .infinity, b.map { reach($0, i) }.min() ?? .infinity)
        }
        // Зоны света: комнаты через широкий проём без двери (тот же признак соседства, что у `WalkMap.neighbours`).
        var parent = Array(outlines.indices)
        func root(_ i: Int) -> Int {
            var r = i
            while parent[r] != r { r = parent[r] }
            return r
        }
        for (i, room) in map.rooms.enumerated() {
            for opening in room.plan.segments where opening.kind == .opening && opening.length >= openSpan {
                let mid = (opening.start + opening.end) * 0.5
                for j in outlines.indices where j != i && reach(mid, j) < 0.45 {
                    let a = root(i), b = root(j)
                    if a != b { parent[max(a, b)] = min(a, b) }
                }
            }
        }
        let zones = outlines.indices.map { root($0) }
        var colour: [Int: Int] = [:]
        for zone in zones where colour[zone] == nil {
            let members = zones.indices.filter { zones[$0] == zone }
            // Занятые биты близких зон: бит → зазор до ближайшей из них.
            var near: [Int: Double] = [:]
            for (other, bit) in colour {
                let rooms = zones.indices.filter { zones[$0] == other }
                let d = members.flatMap { a in rooms.map { b in gap(a, b) } }.min() ?? .infinity
                if d < lampReach { near[bit] = min(near[bit] ?? d, d) }
            }
            let free = roomBitPool.first { near[$0] == nil }
            colour[zone] = free ?? roomBitPool.max { (near[$0] ?? 0) < (near[$1] ?? 0) } ?? roomBitPool[0]
        }
        return zones.map { colour[$0] ?? roomBitPool[0] }
    }

    /// Улица — ещё и в категорию `exteriorBit` (общий бит 0 остаётся: солнце, небо, общий свет и зонд светят её как
    /// раньше); её фонари (`Built.lamps`) светят только улицу и копии переходов 360° — не комнаты за фасадом.
    private static func isolateStreetLamps(_ built: WalkExteriorBuilder.Built) {
        built.root.enumerateHierarchy { node, _ in node.categoryBitMask |= exteriorBit }
        let reach = exteriorBit | Live360Viewer.overlayBit
        built.lamps.enumerateHierarchy { node, _ in node.light?.categoryBitMask = reach }
    }

    /// Лампа комнаты для вида со двора: посередине, под потолком, гаснет к стенам соседей.
    private static func windowLamp(_ room: WalkRoom, floor: Double, bit: Int) -> SCNNode {
        let node = SCNNode(), light = SCNLight()
        light.type = .omni
        light.color = UIColor(red: 1, green: 0.84, blue: 0.62, alpha: 1)
        light.intensity = 100 * CGFloat(min(1.6, max(0.6, (room.area / 16).squareRoot())))
        light.attenuationStartDistance = 1
        light.attenuationEndDistance = CGFloat(lampReach)
        light.castsShadow = false
        light.categoryBitMask = bit
        node.light = light
        node.position = SCNVector3(Float(room.label.x), Float(floor + min(2.3, room.plan.ceilingHeight - 0.5)), Float(room.label.y))
        return node
    }

    /// Узлы комнаты — ещё и в категорию `bit` (общий бит 0 и потолочный остаются: солнце, общий свет, отражённый свет
    /// и зонд — как были). Её светильники (споты и лампы мебели) светят только эту категорию и копии переходов 360°
    /// (у копий один бит `Live360Viewer.overlayBit`; их, как и раньше, светят лампы — там, где панорамы не видно).
    private static func confine(_ root: SCNNode, bit: Int) {
        let reach = bit | Live360Viewer.overlayBit
        root.enumerateHierarchy { node, _ in
            node.categoryBitMask |= bit
            node.light?.categoryBitMask = reach
        }
    }

    /// Перекрасили комнату: на место прежних стен, пола и мебели встаёт собранная заново. Светильники те же.
    func refinish(_ room: Int, map: WalkMap, with built: SCNScene) {
        guard design.indices.contains(room) else { return }
        self.map = map
        let (group, _) = Self.group(built, keepLights: false)
        group.name = "room-\(room)"
        Self.confine(group, bit: Self.roomBits(map)[room])
        Self.sharpen(group)
        Self.markCeilings(group)
        group.isHidden = design[room].isHidden
        if look != nil { style(group) }
        scene.rootNode.replaceChildNode(design[room], with: group)
        design[room] = group
        if rich { applyLighting(outside: isOutside) }
        liveViewer?.invalidate()
    }

    // MARK: Дом поверх настоящих стен

    /// Копия комнат этажа для камеры: материалы и светильники те же самые, второй раз ничего не строится.
    func home() -> SCNNode {
        flat {
            let root = SCNNode()
            for (index, node) in design.enumerated() {
                let copy = node.clone()
                copy.isHidden = false
                root.addChildNode(copy)
                let lamps = lights[index].clone()
                lamps.name = "lamps-\(index)"
                root.addChildNode(lamps)
            }
            for lamp in [ambient, bounce, sun] { root.addChildNode(lamp.clone()) }
            // Свет у копии свой: прогулка под ней живёт при своём.
            root.enumerateHierarchy { node, _ in node.light = node.light?.copy() as? SCNLight }
            return root
        }
    }

    /// Свет в копии — там, где человек стоит.
    func light(_ home: SCNNode, room: Int?) {
        guard let room, lights.indices.contains(room) else { return }
        activate(room: room)
        for (index, group) in lights.enumerated() {
            guard let copy = home.childNode(withName: "lamps-\(index)", recursively: false) else { continue }
            copy.isHidden = group.isHidden
            for (mine, theirs) in zip(group.childNodes, copy.childNodes) {
                if theirs.isHidden != mine.isHidden { theirs.isHidden = mine.isHidden }
                if let power = mine.light?.intensity, theirs.light?.intensity != power { theirs.light?.intensity = power }
            }
        }
    }

    func setAfter(_ after: Bool) {
        guard hasDesign else { return }
        self.after = after
        for (index, node) in design.enumerated() {
            node.isHidden = !after
            if scanned.indices.contains(index) { scanned[index].isHidden = after }
        }
        // Отражения и свет — по отделке, которая сейчас показана.
        if rich { applyLighting(outside: isOutside) }
        // Копии 3D для переходов 360° — по тому, что сейчас показано.
        liveViewer?.invalidate()
    }

    func setEvening(_ value: Bool) {
        evening = value
        if backdrop == nil {
            scene.background.contents = houseSky(evening: value)
        } else if !value, plateApplied, let plateBackground {
            scene.background.contents = plateBackground
        } else {
            // Выше щитов улицы — просто небо.
            scene.background.contents = value ? UIColor(red: 0.02, green: 0.09, blue: 0.22, alpha: 1) : UIColor(red: 0.8, green: 0.86, blue: 0.92, alpha: 1)
        }
        restyle()
        tuneLamps()
        for glow in exterior?.glow ?? [] { glow.emission.intensity = value ? 1.0 : 0.15 }
        exterior?.lamps.isHidden = !(value && isOutside)
    }

    /// Споты комнат: вечером — полная яркость и широкое мягкое пятно; днём — ×0,2, пятно уже (20°/55°) и затухание
    /// с 0,8 м: дневной свет даёт окно, лампы не пересвечивают потолок у светильников (блик в проёме входа с улицы).
    /// Лампы соседних комнат — с долей `lampShare`.
    private func tuneLamps() {
        for group in lights {
            for lamp in group.childNodes {
                guard let light = lamp.light else { continue }
                let id = ObjectIdentifier(lamp)
                let base = baseIntensity[id] ?? 120
                light.intensity = base * (evening ? 1.0 : 0.2) * (lampShare[id] ?? 1)
                light.color = evening ? UIColor(red: 1, green: 0.84, blue: 0.62, alpha: 1) : UIColor(red: 1, green: 0.93, blue: 0.82, alpha: 1)
                light.spotInnerAngle = evening ? 30 : 20
                light.spotOuterAngle = evening ? 80 : 55
                light.attenuationStartDistance = evening ? 0.3 : 0.8
            }
        }
    }

    /// Свет — в комнате, где стоим (так прогулка плавная даже в большой квартире), и в соседних через дверь или проём:
    /// их споты, ближние к проёму (не больше `neighbourSpots`), — на 0,6, чтобы комната за дверью не была серой.
    /// Каждая лампа светит только свою комнату (`roomBits`): споты соседа не ложатся сквозь перегородку на эту.
    func activate(room: Int?) {
        guard let room, room != lit, lights.indices.contains(room) else { return }
        lit = room
        var near: [(group: Int, lamp: SCNNode, distance: Double, order: Int)] = []
        for (other, door) in map.neighbours(of: room) where other != room && lights.indices.contains(other) {
            let middle = (door.start + door.end) * 0.5
            for lamp in lights[other].childNodes where lamp.light != nil {
                let spot = PlanPoint(x: Double(lamp.position.x), y: Double(lamp.position.z))
                near.append((other, lamp, spot.distance(to: middle), near.count))
            }
        }
        near.sort { $0.distance != $1.distance ? $0.distance < $1.distance : $0.order < $1.order }
        let chosen = Set(near.prefix(Self.neighbourSpots).map { ObjectIdentifier($0.lamp) })
        let joined = Set(near.map(\.group))
        lampShare = [:]
        for (index, group) in lights.enumerated() {
            let own = index == room
            group.isHidden = !(own || joined.contains(index))
            for lamp in group.childNodes {
                let id = ObjectIdentifier(lamp)
                let on = own || chosen.contains(id)
                if lamp.isHidden == on { lamp.isHidden = !on }
                if on, !own { lampShare[id] = Self.neighbourShare }
            }
        }
        tuneLamps()
        if rich { applyLighting(outside: isOutside) }
    }

    func place(_ pose: WalkPose) { place(pose, node: camera) }

    /// Комнаты с дизайном (по одной группе на комнату, «room-<номер>»).
    var designGroups: [SCNNode] { design }
    /// Споты комнат (по группе на комнату, порядок — `map.rooms`): проверка CI гасит чужие и сверяет, что свет
    /// не проходит сквозь стены.
    var lampGroups: [SCNNode] { lights }

    /// Для ИИ‑рендеров интерьера: квартира, этаж и вид за окнами (у дома — пусто, промпт как раньше).
    var promptContext: String {
        guard let backdrop else { return "" }
        var lifted = setting
        lifted.floor = backdrop.floor
        return lifted.interiorContextEnglish
    }

    /// Показать видеоядру комнаты заранее, маленькими кадрами, пока висит «Строим 3D…»: картинки и краски комнаты оно готовит при
    /// первом показе, и кадр замирал бы в каждой двери. Дольше `limit` секунд не ждём — остальное соберётся по пути.
    /// У дома сначала двор: там свой свет, и первая же дверь наружу остановила бы картинку.
    func rehearse(_ spots: [WalkPose], limit: Double = 2.5) async {
        if rich, let site, !isOutside {
            setOutside(true)
            await rehearse([site.pose(.porch, map: map), site.pose(.facade, map: map)], turns: 1, limit: 1)
            setOutside(false)
        }
        await rehearse(spots, turns: 4, limit: limit)
    }

    private func rehearse(_ spots: [WalkPose], turns: Int, limit: Double) async {
        guard rich, let device, let lens = camera.camera?.copy() as? SCNCamera else { return }
        // Квадратный кадр в четверть круга: четыре поворота — вся комната.
        lens.projectionDirection = .vertical
        lens.fieldOfView = 92
        let eye = SCNNode(), renderer = SCNRenderer(device: device, options: nil)
        eye.camera = lens
        scene.rootNode.addChildNode(eye)
        renderer.scene = scene
        renderer.pointOfView = eye
        let views = spots.flatMap { spot in (0..<turns).map { WalkPose(x: spot.x, y: spot.y, yaw: spot.yaw + Double($0) * .pi / 2, pitch: 0) } }
        let input = HouseBuildBox(value: (eye: eye, renderer: renderer)), smoothing = StudioLook.smoothing(look ?? .full)
        await Task.detached(priority: .userInitiated) {
            let from = ProcessInfo.processInfo.systemUptime
            for view in views where ProcessInfo.processInfo.systemUptime - from < limit {
                Self.aim(input.value.eye, at: view)
                SCNTransaction.flush()
                _ = input.value.renderer.snapshot(atTime: 0, with: CGSize(width: 128, height: 128), antialiasingMode: smoothing)
            }
        }.value
        eye.removeFromParentNode()
    }

    func place(_ pose: WalkPose, node: SCNNode) { Self.aim(node, at: pose) }

    nonisolated private static func aim(_ node: SCNNode, at pose: WalkPose) {
        let eye = SIMD3<Float>(Float(pose.x), Float(WalkMap.eye), Float(pose.y))
        let look = SIMD3<Float>(Float(cos(pose.yaw) * cos(pose.pitch)), Float(sin(pose.pitch)), Float(sin(pose.yaw) * cos(pose.pitch)))
        node.simdPosition = eye
        node.simdLook(at: eye + look, up: SIMD3<Float>(0, 1, 0), localFront: SIMD3<Float>(0, 0, -1))
    }

    /// Кадр для фото‑тура: отдельная камера, 1536 × 1152, сглаживание 4×.
    func photoFrame(_ pose: WalkPose, room: Int, device: MTLDevice) -> UIImage {
        // Открыт просмотр 360° — снимаем комнату, а не стенки его куба.
        Live360Viewer.liveScene(scene) {
            // Прогулка по рендеру — всегда по дизайну, даже если сейчас включено «Сейчас» (иначе в кадры попадали
            // предметы из скана — «шкафы»), и со светом комнаты, даже если человек вышел во двор.
            let wasAfter = after, wasOutside = isOutside, previous = lit
            if wasOutside { setOutside(false) }
            if !wasAfter { setAfter(true) }
            activate(room: room)
            defer {
                activate(room: previous)
                if !wasAfter { setAfter(false) }
                if wasOutside { setOutside(true) }
            }
            // Объектив — уже под свет этой комнаты.
            let shooter = SCNNode()
            shooter.camera = (camera.camera?.copy() as? SCNCamera) ?? SCNCamera()
            // Кадр 4:3 — горизонтальный угол, как бы ни стоял объектив экрана (в портрете он вертикальный).
            shooter.camera?.projectionDirection = .horizontal
            shooter.camera?.fieldOfView = 74
            scene.rootNode.addChildNode(shooter)
            defer { shooter.removeFromParentNode() }
            place(pose, node: shooter)
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = scene
            renderer.pointOfView = shooter
            return withoutBeacon { renderer.snapshot(atTime: 0, with: CGSize(width: 2048, height: 1536), antialiasingMode: .multisampling4X) }
        }
    }

    /// Небо дома под солнце этой сцены: ореол — там, откуда светит `sun`.
    private func houseSky(evening: Bool) -> UIImage {
        Self.sky(evening: evening, toSun: -sun.simdWorldFront, mapping: Live360Backdrop.mapping(device: device))
    }

    /// Готовые небеса (день и вечер под одно солнце).
    private static var skies: [String: UIImage] = [:]

    /// Небо дома — равнопромежуточная панорама 2:1 (фон сцены): от зенита к светлому горизонту, ореол солнца (днём —
    /// бледный, на высоте солнца), мягкие полупрозрачные полосы облаков у горизонта и выше, склоны гор по кругу; вечером —
    /// тёплая заря у горизонта под солнцем и звёзды. Рисуется в осях `CubeStitch` (u = 0 — взгляд вдоль −Z, по часовой
    /// к +X; v = 0 — зенит) и кладётся так, как фон кладёт SceneKit на этом устройстве (`Live360Backdrop.mapping`, как
    /// небо улицы из кубов): ореол стоит ровно в стороне солнца, тени и небо согласны. Облака и звёзды — с постоянным
    /// зерном: кадры CI от запуска к запуску одинаковые. `toSun` — направление к солнцу в мире сцены.
    static func sky(evening: Bool, toSun: SIMD3<Float>, mapping: Live360Backdrop.Mapping) -> UIImage {
        let length = simd_length(toSun)
        let sunDir = length > 1e-5 ? toSun / length : SIMD3<Float>(0, 0.6, -0.8)
        var sunU = Double(atan2(sunDir.x, -sunDir.z)) / (2 * Double.pi)
        if sunU < 0 { sunU += 1 }
        let sunE = Double(asin(max(-1, min(1, sunDir.y))))
        let key = "\(evening)|\(Int((sunU * 720).rounded()))|\(Int((sunE * 360 / Double.pi).rounded()))|\(mapping.u0)|\(mapping.sign)|\(mapping.flip)"
        if let cached = skies[key] { return cached }
        let image = drawSky(evening: evening, sunU: sunU, sunE: sunE, mapping: mapping)
        if skies.count >= 4 { skies.removeAll() }
        skies[key] = image
        return image
    }

    /// Рисунок неба `sky` (без кэша): вне главного актора — локальные функции рисования вызываются из замыкания
    /// `UIGraphicsImageRenderer`, а оно не изолировано. `sunU` — u солнца в осях `CubeStitch`, `sunE` — его высота, рад.
    nonisolated private static func drawSky(evening: Bool, sunU: Double, sunE: Double, mapping: Live360Backdrop.Mapping) -> UIImage {
        let width = 3072.0, height = 1536.0
        let size = CGSize(width: width, height: height)
        let degree = height / 180
        let top = evening ? UIColor(red: 0.04, green: 0.06, blue: 0.14, alpha: 1) : UIColor(red: 0.36, green: 0.58, blue: 0.86, alpha: 1)
        let horizon = evening ? UIColor(red: 0.16, green: 0.15, blue: 0.25, alpha: 1) : UIColor(red: 0.86, green: 0.91, blue: 0.95, alpha: 1)
        let hills = evening ? UIColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1) : UIColor(red: 0.55, green: 0.6, blue: 0.62, alpha: 1)
        let ground = evening ? UIColor(red: 0.05, green: 0.06, blue: 0.05, alpha: 1) : UIColor(red: 0.34, green: 0.36, blue: 0.32, alpha: 1)
        func wrap(_ u: Double) -> Double {
            let r = u.truncatingRemainder(dividingBy: 1)
            return r < 0 ? r + 1 : r
        }
        // Точка панорамы (u; высота e, рад) → пиксель фона SceneKit; столбец фона → u панорамы.
        func px(_ u: Double) -> Double { wrap(mapping.u0 + mapping.sign * u) * width }
        func py(_ e: Double) -> Double {
            let v = 0.5 - e / Double.pi
            return (mapping.flip ? 1 - v : v) * height
        }
        func u(atX x: Double) -> Double { wrap(mapping.sign * (x / width - mapping.u0)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            /// Рисунок у столбца `u` — и его копии на ширину панорамы левее и правее (шов панорамы).
            func each(_ u: Double, _ body: (Double) -> Void) {
                // Без вызова px: локальная функция внутри замыкания рендера не изолирована главным актором.
                var r = (mapping.u0 + mapping.sign * u).truncatingRemainder(dividingBy: 1)
                if r < 0 { r += 1 }
                let x = r * width
                for shift in [-width, 0, width] { body(x + shift) }
            }
            // Земля ниже горизонта; небо — до 45° цвет зенита, ниже — к светлому горизонту.
            ground.setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            let skyTop: CGFloat = mapping.flip ? CGFloat(height / 2) : 0
            let skyRect = CGRect(x: 0, y: skyTop, width: CGFloat(width), height: CGFloat(height / 2))
            cg.saveGState()
            cg.clip(to: skyRect)
            if let gradient = CGGradient(colorsSpace: space, colors: [top.cgColor, top.cgColor, horizon.cgColor] as CFArray, locations: [0, 0.5, 1]) {
                cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: py(Double.pi / 2)), end: CGPoint(x: 0, y: py(0)), options: [])
            }
            if evening {
                // Заря: солнце село — тёплая полоса у горизонта с его стороны.
                let warm = UIColor(red: 0.95, green: 0.55, blue: 0.32, alpha: 1)
                let glow = [warm.withAlphaComponent(0.5).cgColor, warm.withAlphaComponent(0.16).cgColor, warm.withAlphaComponent(0).cgColor] as CFArray
                if let g = CGGradient(colorsSpace: space, colors: glow, locations: [0, 0.4, 1]) {
                    each(sunU) { x in
                        cg.saveGState()
                        cg.translateBy(x: x, y: py(0))
                        cg.scaleBy(x: 1, y: 0.3)
                        cg.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: width * 0.2, options: [])
                        cg.restoreGState()
                    }
                }
                // Звёзды: у зенита точка в панораме шире — на небе она та же.
                var stars = SeededRandom(seed: 0x5157A2)
                cg.setFillColor(UIColor(white: 1, alpha: 0.7).cgColor)
                for _ in 0..<180 {
                    let at = stars.next(), e = asin(stars.range(0.22, 0.98))
                    let w = 2.4 / max(0.2, cos(e))
                    cg.fillEllipse(in: CGRect(x: px(at) - w / 2, y: py(e) - 1.2, width: w, height: 2.4))
                }
            } else if sunE > 0.02 {
                // Ореол солнца: широкое бледное свечение, плотнее у диска, и сам диск. Круг на высоте e в панораме
                // шире в 1/cos e раз.
                let stretch = 1 / max(0.3, cos(sunE))
                let wide = [UIColor(red: 1, green: 0.98, blue: 0.9, alpha: 0.38).cgColor, UIColor(red: 1, green: 0.98, blue: 0.9, alpha: 0).cgColor] as CFArray
                let core = [UIColor(white: 1, alpha: 0.85).cgColor, UIColor(red: 1, green: 0.97, blue: 0.88, alpha: 0.32).cgColor,
                            UIColor(red: 1, green: 0.97, blue: 0.88, alpha: 0).cgColor] as CFArray
                let wideGradient = CGGradient(colorsSpace: space, colors: wide, locations: [0, 1])
                let coreGradient = CGGradient(colorsSpace: space, colors: core, locations: [0, 0.25, 1])
                each(sunU) { x in
                    cg.saveGState()
                    cg.translateBy(x: x, y: py(sunE))
                    cg.scaleBy(x: stretch, y: 1)
                    if let wideGradient {
                        cg.drawRadialGradient(wideGradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 32 * degree, options: [])
                    }
                    if let coreGradient {
                        cg.drawRadialGradient(coreGradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 9 * degree, options: [])
                    }
                    cg.setFillColor(UIColor(red: 1, green: 0.98, blue: 0.93, alpha: 1).cgColor)
                    cg.fillEllipse(in: CGRect(x: -1.3 * degree, y: -1.3 * degree, width: 2.6 * degree, height: 2.6 * degree))
                    cg.restoreGState()
                }
            }
            // Облака: несколько мягких полос из полупрозрачных эллипсов с размытым краем — низкие у горизонта, редкие
            // выше (снизу — чуть темнее, как тень облака).
            var dice = SeededRandom(seed: 0xC10D5)
            let cloud = evening ? UIColor(red: 0.3, green: 0.29, blue: 0.4, alpha: 0.24) : UIColor(white: 1, alpha: 0.42)
            let shade = evening ? UIColor(red: 0.1, green: 0.11, blue: 0.18, alpha: 0.2) : UIColor(red: 0.78, green: 0.83, blue: 0.9, alpha: 0.26)
            let cloudGradient = CGGradient(colorsSpace: space, colors: [cloud.cgColor, cloud.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])
            let shadeGradient = CGGradient(colorsSpace: space, colors: [shade.cgColor, shade.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])
            /// Мягкий эллипс: центр (x, y), полуоси rx × ry, к краю прозрачнее.
            func puff(_ gradient: CGGradient?, x: Double, y: Double, rx: Double, ry: Double) {
                guard let gradient, rx > 0.5, ry > 0.5 else { return }
                cg.saveGState()
                cg.translateBy(x: x, y: y)
                cg.scaleBy(x: rx / ry, y: 1)
                cg.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: ry, options: [])
                cg.restoreGState()
            }
            for band in 0..<12 {
                let center = dice.next()
                let rise = (band < 8 ? dice.range(5, 24) : dice.range(35, 62)) * Double.pi / 180
                let span = dice.range(0.03, 0.075)
                let thick = dice.range(1.5, 3.5) * Double.pi / 180
                let puffs = 5 + Int(dice.next() * 5)
                for k in 0..<puffs {
                    let du = (Double(k) / Double(puffs - 1) - 0.5) * span + dice.range(-0.004, 0.004)
                    let e = rise + dice.range(-0.35, 0.35) * thick
                    let rx = span / Double(puffs) * dice.range(1.6, 2.4) * width / max(0.3, cos(e))
                    let ry = thick * dice.range(0.55, 0.95) / Double.pi * height
                    each(center + du) { x in
                        puff(shadeGradient, x: x, y: py(e - thick * 0.18), rx: rx, ry: ry)
                        puff(cloudGradient, x: x, y: py(e), rx: rx, ry: ry)
                    }
                }
            }
            cg.restoreGState()
            // Склоны гор по кругу (без шва: частоты — целое число раз на оборот).
            let ridge = UIBezierPath()
            ridge.move(to: CGPoint(x: 0, y: py(0)))
            var column = 0.0
            while column <= width {
                let t = 2 * Double.pi * u(atX: column)
                let degrees = 6.5 + 4.6 * sin(5 * t + 0.3) + 2.6 * sin(14 * t + 1.7)
                ridge.addLine(to: CGPoint(x: column, y: py(max(0.2, degrees) * Double.pi / 180)))
                column += 6
            }
            ridge.addLine(to: CGPoint(x: width, y: py(0)))
            ridge.close()
            hills.setFill()
            ridge.fill()
        }
        return image
    }
}

// MARK: Эскизы для ИИ и «Живой рендер 360°»

extension WalkthroughStage {
    /// Проходы эскиза этой сцены (кино‑прогулка, ИИ‑кадр, точки 360°): снимаются всегда с дизайном.
    func sketchRig(device: MTLDevice) -> SketchRig {
        withCaptureState(room: nil, eye: nil) { SketchRig(scene: scene, device: device) }
    }

    /// Эскиз кадра из позы `pose`: дизайн, днём, свет комнаты `room`, без метки маршрута и колец 360°;
    /// за окнами — фотореалистичный вид, если он уже есть. После снимка всё как было. `exposure` — общая экспозиция
    /// (кадры одного плана кино‑прогулки — с одной, без «дыхания» яркости); nil — автоэкспозиция кадра.
    func sketch(_ pose: WalkPose, room: Int, fov: Double, size: CGSize, rig: SketchRig, exposure: Float? = nil) -> SketchPasses? {
        sketch(pose, room: room, fov: fov, size: size, rig: rig, keepEvening: false, exposure: exposure)
    }

    /// То же; `keepEvening` — оставить вечер, если он включён (ИИ‑кадр текущего вида).
    func sketch(_ pose: WalkPose, room: Int?, fov: Double, size: CGSize, rig: SketchRig, keepEvening: Bool, exposure: Float? = nil) -> SketchPasses? {
        guard let shot = sketchSnapshot(pose, room: room, fov: fov, size: size, rig: rig, keepEvening: keepEvening, exposure: exposure) else { return nil }
        return SketchRig.analyze(shot)
    }

    /// То же, но разбор пикселей (глубина, нормали, рёбра, классы, маски) — вне главного потока: на главном — только
    /// снимки SceneKit в состоянии сцены для эскиза.
    func sketchAsync(_ pose: WalkPose, room: Int?, fov: Double, size: CGSize, rig: SketchRig, keepEvening: Bool = false,
                     exposure: Float? = nil) async -> SketchPasses? {
        guard let shot = sketchSnapshot(pose, room: room, fov: fov, size: size, rig: rig, keepEvening: keepEvening, exposure: exposure) else { return nil }
        return await SketchRig.analyzeDetached(shot)
    }

    /// Снимки SceneKit эскиза из позы `pose` (главный поток, синхронно, сцена — как для эскиза и обратно).
    private func sketchSnapshot(_ pose: WalkPose, room: Int?, fov: Double, size: CGSize, rig: SketchRig, keepEvening: Bool,
                                exposure: Float?) -> SketchSnapshot? {
        let eye = SIMD3<Float>(Float(pose.x), Float(WalkMap.eye), Float(pose.y))
        return withCaptureState(room: room, eye: eye, keepEvening: keepEvening) {
            let shooter = SCNNode()
            let lens = RenderSketch.sketchCamera(from: camera.camera, fov: fov)
            lens.categoryBitMask = -1
            shooter.camera = lens
            scene.rootNode.addChildNode(shooter)
            defer { shooter.removeFromParentNode() }
            place(pose, node: shooter)
            return rig.snapshot(pointOfView: shooter, size: size, exposure: exposure, interior: map.room(at: pose.point) != nil)
        }
    }

    /// Всё, что видно на эскизе и в переходах 360°: комнаты (с дизайном и как сейчас), другие этажи, улица дома,
    /// парапеты и земля. Щитов с видом у квартиры тут нет: за ними переход показывает даль с самого рендера.
    var sketchRoots: [SCNNode] {
        var roots = design + scanned + shells
        if let exterior { roots.append(exterior.root) }
        roots += parapets
        if let ground { roots.append(ground) }
        return roots
    }

    /// За окнами уже фотореалистичный мир: квартира — плашка вида из окна, дом — кольцо улицы 360°.
    var outsideReady: Bool { plateApplied || !streetCubes.isEmpty }

    /// Состояние сцены для снимка: дизайн, день (если не `keepEvening`), свет комнаты, без метки и зрителя 360°;
    /// у дома из комнаты — улица из кубов кольца на фасаде и земле и небо из них. Всё синхронно и возвращается.
    func withCaptureState<T>(room: Int?, eye: SIMD3<Float>?, keepEvening: Bool = false, _ body: () -> T) -> T {
        Live360Viewer.liveScene(scene) {
            flat { captureState(room: room, eye: eye, keepEvening: keepEvening, body) }
        }
    }

    private func captureState<T>(room: Int?, eye: SIMD3<Float>?, keepEvening: Bool, _ body: () -> T) -> T {
        let wasAfter = after, wasEvening = evening, previous = lit, beaconHidden = beacon.isHidden
        if !wasAfter { setAfter(true) }
        if wasEvening, !keepEvening { setEvening(false) }
        if let room { activate(room: room) }
        beacon.isHidden = true
        // Свет — по месту снимка: из комнаты — интерьер, с улицы — дневное небо и солнце (где бы ни стоял зритель).
        let shotOutside = eye.map { map.room(at: PlanPoint(x: Double($0.x), y: Double($0.z))) == nil } ?? isOutside
        let relit = shotOutside != isOutside
        if relit { applyLighting(outside: shotOutside) }
        var projection: Live360Projection?
        var background: Any?
        var swappedBackground = false
        // Вечерний снимок (`keepEvening` при включённом вечере) — без дневной улицы из кубов: её неосвещённая
        // проекция и дневное небо легли бы в сумеречный кадр.
        if !(wasEvening && keepEvening), let eye, let device, !streetCubes.isEmpty,
           map.room(at: PlanPoint(x: Double(eye.x), y: Double(eye.z))) != nil {
            projection = Live360Projection.apply(streetCubes, near: eye, to: streetRoots + (ground.map { [$0] } ?? []), device: device,
                                                 cache: projectionCache)
            if !evening, let streetSky {
                background = scene.background.contents
                scene.background.contents = streetSky
                swappedBackground = true
            }
        }
        defer {
            projection?.restore()
            if swappedBackground { scene.background.contents = background }
            beacon.isHidden = beaconHidden
            if relit { applyLighting(outside: isOutside) }
            if let previous { activate(room: previous) }
            if wasEvening, !keepEvening { setEvening(true) }
            if !wasAfter { setAfter(false) }
        }
        return body()
    }

    /// Зритель 360° сцены (один на сцену): копии для переходов — из всего, что видно на эскизе.
    var viewer: Live360Viewer {
        if let liveViewer { return liveViewer }
        let made = Live360Viewer(scene: scene, camera: camera, nodes: sketchRoots)
        liveViewer = made
        return made
    }

    /// Квартира: нарисованный ИИ вид за окнами (плашка) — фоном сцены днём, вместо снимка улицы.
    func applyPlate(_ cube: Live360Cube) async {
        guard backdrop != nil, let image = await Live360Backdrop.background(cube.pano) else { return }
        plateBackground = image
        plateFaces = cube.faces
        plateApplied = true
        liveViewer?.invalidate()
        setEvening(evening)
    }

    /// Дом: готовые кубы кольца улицы (для снимков комнат) и небо из них.
    func setStreet(_ cubes: [Live360Cube]) async {
        streetCubes = cubes
        // Прежние кубы улицы больше не нужны — и их текстуры тоже.
        projectionCache.removeAll()
        guard !cubes.isEmpty else { streetSky = nil; return }
        let panos = cubes.map(\.pano), depths = cubes.map(\.depth)
        let layout = Live360Backdrop.mapping(device: device)
        let width = 1024
        streetSky = await Task.detached(priority: .utility) { () -> UIImage? in
            let rgba = panos.compactMap { pano -> RGBAImage? in
                RenderSketch.rgba(pano, width: width, height: width / 2).map { RGBAImage(width: width, height: width / 2, pixels: $0) }
            }
            guard rgba.count == panos.count else { return nil }
            let sky = Live360Backdrop.sky(panos: rgba, depths: depths, width: width)
            return Live360V2.image(Live360Backdrop.remap(sky, mapping: layout, width: width))
        }.value
    }

    /// Плашка вида из окна квартиры: шесть граней из глаза у окон, вся геометрия спрятана — только улица за окнами.
    /// На главном потоке — только кадры SceneKit; эскиз из картинки (рёбра, яркость) — вне его.
    func plateSketches(rig: SketchRig, size: Int) async -> Live360Sketches? {
        guard backdrop != nil else { return nil }
        let eye = plateEye
        let shots: [UIImage]? = withCaptureState(room: nil, eye: nil) {
            let template = camera.camera
            let cameras = (0..<6).map { Live360V2.faceCamera(eye: eye, face: $0, fov: Live360V2.faceFOV, template: template) }
            for node in cameras { scene.rootNode.addChildNode(node) }
            defer { cameras.forEach { $0.removeFromParentNode() } }
            let hidden = scene.rootNode.childNodes.filter { $0.camera == nil && $0 !== street }
            let square = CGSize(width: size, height: size)
            let exposure = rig.autoExposure(pointsOfView: Live360V2.sideFaces.map { cameras[$0] }, size: CGSize(width: 256, height: 256), hidden: hidden)
            var out: [UIImage] = []
            // Нужен только кадр фона (эскиз — из картинки вне главного потока): без проходов глубины и нормалей.
            for node in cameras {
                guard let beauty = rig.beauty(pointOfView: node, size: square, exposure: exposure, hidden: hidden, interior: false) else { return nil }
                out.append(beauty)
            }
            return out
        }
        guard let shots, shots.count == 6 else { return nil }
        let fov = Live360V2.faceFOV
        let passes = await Task.detached(priority: .userInitiated) { shots.map { SketchPasses(image: $0, fov: fov) } }.value
        return await Live360Sketches.make(passes)
    }

    /// Глаз плашки: середина окон квартиры на высоте глаз.
    var plateEye: SIMD3<Float> {
        let windows = map.rooms.flatMap { $0.plan.windows }
        guard !windows.isEmpty else {
            let b = map.bounds
            return SIMD3<Float>(Float((b.minX + b.maxX) / 2), Float(WalkMap.eye), Float((b.minY + b.maxY) / 2))
        }
        let x = windows.map { ($0.start.x + $0.end.x) / 2 }.reduce(0, +) / Double(windows.count)
        let y = windows.map { ($0.start.y + $0.end.y) / 2 }.reduce(0, +) / Double(windows.count)
        return SIMD3<Float>(Float(x), Float(WalkMap.eye), Float(y))
    }

    /// Высота пола под точкой 360° (для колец): в доме — пол, снаружи — земля.
    func ringHeight(exterior: Bool) -> Float { exterior ? -0.05 : 0.015 }

    /// Повернуть камеру по позе, не трогая её положения (взгляд в режиме 360°).
    func orient(_ pose: WalkPose) {
        let look = SIMD3<Float>(Float(cos(pose.yaw) * cos(pose.pitch)), Float(sin(pose.pitch)), Float(sin(pose.yaw) * cos(pose.pitch)))
        let eye = camera.simdWorldPosition
        camera.simdLook(at: eye + look, up: SIMD3<Float>(0, 1, 0), localFront: SIMD3<Float>(0, 0, -1))
    }

    /// Поза камеры в осях плана (поворот — от +x к +y плана, наклон — вверх).
    var cameraPose: WalkPose {
        let p = camera.simdWorldPosition, f = camera.simdWorldFront
        return WalkPose(x: Double(p.x), y: Double(p.z), yaw: atan2(Double(f.z), Double(f.x)), pitch: asin(max(-1, min(1, Double(f.y)))))
    }
}

// MARK: Ходьба, тур, состояние экрана

/// Положение камеры — отдельно, чтобы 60 раз в секунду перерисовывалась только мини‑карта.
@MainActor final class WalkPoseState: ObservableObject {
    @Published var pose = WalkPose(x: 0, y: 0, yaw: 0)
}

@MainActor final class FrameTicker: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private let tick: @MainActor (Double) -> Void
    init(_ tick: @escaping @MainActor (Double) -> Void) { self.tick = tick }
    func start() {
        guard link == nil else { return }
        last = 0
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }
    func stop() { link?.invalidate(); link = nil }
    /// Шаг — по настоящему времени между кадрами (тур идёт с реальной скоростью при любой частоте кадров).
    @objc private func step(_ l: CADisplayLink) {
        let dt = last == 0 ? 1.0 / 60 : l.timestamp - last
        last = l.timestamp
        tick(min(0.05, max(0.001, dt)))
    }
}

@MainActor final class WalkthroughModel: ObservableObject {
    @Published private(set) var map: WalkMap
    let bodies: [WallBody]?
    let shots: [WalkShot]
    let poseState = WalkPoseState()
    @Published private(set) var stage: WalkthroughStage?
    @Published var room: Int?
    @Published var touring = false
    @Published var after = true { didSet { stage?.setAfter(after) } }
    @Published var evening = false { didSet { stage?.setEvening(evening) } }
    /// «Живой рендер 360°»: открыт ли рендер (стоим в точке съёмки) и какая точка графа.
    @Published private(set) var in360 = false
    @Published private(set) var current360: Int?
    /// Готовые точки 360° (id) этого этажа; старый рендер v1 — показывается без переходов по глубине.
    @Published private(set) var available360: Set<String> = []
    @Published private(set) var legacy360 = false
    /// Авто‑прогулка по точкам 360°.
    @Published private(set) var tour360 = false
    /// Участок вокруг дома; nil — улицы нет.
    let site: WalkSite?
    /// Стоим на улице (вышли из дома).
    @Published private(set) var outside = false
    /// Маршрут «изнутри — наружу»: текущий шаг (nil — пройден) и показывать ли подсказчик.
    @Published private(set) var goal: WalkGoal? = .look
    @Published var guideOn = true { didSet { updateBeacon() } }
    /// Сколько шагов маршрута пройдено — для анимации карточки.
    @Published private(set) var goalsDone = 0
    private var turned = 0.0
    private var walked = 0.0

    @Published var dark = 0.0
    @Published var caption: String?
    /// Пока пишется видео, живое 3D не рисуется — вся мощность iPhone идёт на ролик.
    @Published var paused = false
    /// Джойстик: x — вбок, y — вперёд (−1…1).
    var stick = CGVector.zero { didSet { if stick != .zero { stopTour(); glide = nil; tour360 = false } } }
    /// Поворачивается телефон — поворачивается и взгляд.
    @Published var gazeOn = WalkGazeSensor.wanted { didSet { WalkGazeSensor.wanted = gazeOn; if gazeOn { gaze.start() } else { gaze.stop() } } }
    private let gaze = WalkGazeSensor()
    /// Коснулись стены: полоса красок внизу. nil — закрыта.
    @Published var painting: WalkPainting?
    private var repaintJob: Task<Void, Never>?
    /// Номер последней перекраски каждой комнаты: образцы листают быстро, собираем только ту, что выбрана.
    private var repaints: [Int: Int] = [:]
    /// «Гуляем вместе»: соединение с остальными; nil — гуляем одни.
    @Published var company: WalkCompany? {
        didSet {
            company?.onRepaint = { [weak self] who, room, level, walls, floor in self?.tried(who, room: room, level: level, walls: walls, floor: floor) ?? false }
            company?.replay(level: level)
        }
    }
    private var ticker: FrameTicker?
    private var tourTime = 0.0
    private var glide: (from: WalkPose, to: WalkPose, t: Double, duration: Double, jump: Bool)?
    private var captionTask: Task<Void, Never>?

    /// Дом в несколько этажей (nil — один этаж) и этаж этой прогулки.
    let house: WalkHouse?
    let level: Int
    /// Шагнули на лестницу или в проём — перейти на этаж (этаж, где встать).
    var onFloor: ((Int, WalkPose) -> Void)?
    /// Авто‑прогулка при первом входе (на другой этаж приходят пешком — без неё).
    var autoTour = true
    /// Тип объекта (квартира, дом, помещение), этаж и вид из окна.
    let setting: ObjectSetting
    /// Квартира: точки у окон (балкон первым) — полоса «Окна» вместо остановок улицы.
    let windowSpots: [WindowSpot]
    /// Открыть сразу у окна (студия → «Вид из окна»): без авто‑прогулки.
    var startAtWindow = false

    init(map: WalkMap, bodies: [WallBody]?, house: WalkHouse? = nil, level: Int = 0, setting: ObjectSetting? = nil) {
        self.map = map
        self.bodies = bodies
        self.house = house
        self.level = level
        let setting = setting ?? .forMap(map)
        self.setting = setting
        let street = setting.kind.hasExterior && (house.map { $0.isGround(level) } ?? true)
        site = street ? WalkSite(map: map) : nil
        windowSpots = setting.kind.inBuilding ? WindowViews.spots(map: map) : []
        shots = map.showing { room in
            room.area < 6 || RoomKind.keyword(room.name).map { [.bathroom, .hall, .warehouse, .garage].contains($0) } == true
        }
        if let first = shots.first { poseState.pose = first.from }
    }

    /// Этаж этой прогулки: у второго уровня двухуровневой квартиры — на один выше.
    var floorSetting: ObjectSetting {
        var lifted = setting
        lifted.floor = setting.floorNumber + (house.map { $0.number(level) - 1 } ?? 0)
        return lifted
    }
    /// Квартира: «Квартира · 7 этаж · вид на двор»; дом — nil.
    var windowCaption: String? { setting.kind.inBuilding ? floorSetting.subtitleLocalized : nil }
    /// Первая комната прогулки квартиры подписывается типом, этажом и видом.
    private var announced = false

    /// Подойти к окну: путь свободен — пешком, иначе — переход с затемнением; взгляд наружу и чуть вниз.
    func goToWindow(_ spot: WindowSpot) {
        if in360 { leave360() }
        stopTour()
        guideOn = false
        let from = poseState.pose, target = spot.pose
        let distance = from.point.distance(to: target.point)
        guard distance > 0.15 || abs(remainder(target.yaw - from.yaw, 2 * .pi)) > 0.05 || abs(target.pitch - from.pitch) > 0.02 else { return }
        let walkable = distance < 12 && map.clearPath(from.point, target.point)
        windowGlide = target
        glide = (from, target, 0, walkable ? max(0.8, distance / 1.6) : 0.9, !walkable)
    }
    /// Цель перехода к окну: в пути взгляд плавно опускается (у других переходов наклон остаётся, как был).
    private var windowGlide: WalkPose?

    func build() async {
        closed = false
        // Этаж дома уже построен (вернулись по лестнице) — сразу идём дальше.
        guard stage == nil else { resume(); return }
        // Комнаты собираются не на главном потоке: экран прогулки выезжает сразу («Строим 3D…»), кнопка «Прогулка»
        // срабатывает с первого касания, анимация открытия не замирает.
        let input = HouseBuildBox(value: (map: map, bodies: bodies, house: house, level: level)), look = StudioLook.start
        let prebuilt = await Task.detached(priority: .userInitiated) {
            let made = WalkthroughStage.prebuild(map: input.value.map, bodies: input.value.bodies,
                                                 house: input.value.house, level: input.value.level, rich: look > .plain)
            // Изменения SceneKit — применить здесь, до показа: иначе он дописывает их в своём потоке, когда прогулка уже рисуется.
            SCNTransaction.flush()
            return HouseBuildBox(value: made)
        }.value.value
        // Закрыли, пока строилось, или сцену уже поставил другой вызов.
        guard stage == nil, !Task.isCancelled else { return }
        let built = WalkthroughStage(map: map, bodies: bodies, house: house, level: level, setting: setting, prebuilt: prebuilt, look: look)
        if startAtWindow, let spot = windowSpots.first {
            poseState.pose = spot.pose
            autoTour = false
        }
        built.place(poseState.pose)
        built.activate(room: map.room(at: poseState.pose.point) ?? shots.first?.room)
        if evening { built.setEvening(true) }
        if !after { built.setAfter(false) }
        await built.rehearse(shots.map(\.from))
        guard stage == nil, !Task.isCancelled else { return }
        stage = built
        company?.replay(level: level)
        room = nil
        updateBeacon()
        resume()
        if autoTour { startTour() }
        if startAtWindow, let caption = windowCaption {
            room = map.room(at: poseState.pose.point)
            showCaption(caption)
            announced = true
        }
    }

    /// Встать на этаже в точку (пришли по лестнице или кнопкой «Этаж»): без тура и без разгона джойстика.
    func enter(at pose: WalkPose, caption: String?) {
        halt()
        autoTour = false
        if in360 { leave360() }
        poseState.pose = pose
        if let stage {
            stage.place(pose)
            arrive(pose)
            // На этом этаже уже есть рендер 360° — сразу в ближайшую к приходу точку.
            if !available360.isEmpty, !userLeft360, !evening { enter360() }
        }
        if let caption { showCaption(caption) }
    }

    /// Остановиться: джойстик отпущен, тур и переход прерваны (уходим на другой этаж).
    func halt() {
        stick = .zero
        stopTour()
        tour360 = false
        glide = nil
        dark = 0
    }

    /// Экран закрыт: запись, которая ещё сворачивается, прогулку заново не запустит.
    private var closed = false

    func close() {
        closed = true
        stop()
    }

    func resume() {
        guard !closed else { return }
        paused = false
        if ticker == nil { ticker = FrameTicker { [weak self] dt in self?.step(dt) } }
        ticker?.start()
        if gazeOn { gaze.start() }
    }

    func stop() { ticker?.stop(); ticker = nil; gaze.stop() }

    private func step(_ dt: Double) {
        guard let stage else { return }
        company?.step(dt, me: poseState.pose, level: level, stage: stage)
        let turn = gazeOn ? gaze.next() : nil
        if in360 {
            if let turn, !tour360 { look360(dx: turn.yaw / 0.0055, dy: -turn.pitch / 0.0045) }
            step360(dt)
            return
        }
        var pose = poseState.pose
        if let turn, !touring { turnHead(turn, &pose) }
        if touring, let frame = WalkMap.tourFrame(shots, at: tourTime) {
            tourTime += dt
            pose = frame.pose
            dark = frame.dark
            let tourRoom = shots[frame.shot].room
            if tourRoom != room { setRoom(tourRoom) }
            if tourTime > WalkMap.duration(shots) { touring = false; dark = 0 }
        } else if var g = glide {
            g.t += dt
            let u = WalkMap.smooth(g.t / g.duration)
            if g.jump {
                dark = u < 0.5 ? u * 2 : (1 - u) * 2
                pose = u < 0.5 ? g.from : g.to
            } else {
                let turn = remainder(g.to.yaw - g.from.yaw, 2 * .pi)
                let pitch = g.to == windowGlide ? g.from.pitch + (g.to.pitch - g.from.pitch) * u : pose.pitch
                pose = WalkPose(x: g.from.x + (g.to.x - g.from.x) * u, y: g.from.y + (g.to.y - g.from.y) * u, yaw: g.from.yaw + turn * u, pitch: pitch)
            }
            glide = g.t >= g.duration ? nil : g
            if glide == nil { dark = 0 }
        } else if stick != .zero {
            let speed = 1.4 * dt
            let forward = pose.direction, side = PlanPoint(x: -forward.y, y: forward.x)
            let d = forward * (-Double(stick.dy) * speed) + side * (Double(stick.dx) * speed)
            let next = site?.move(in: map, from: pose.point, by: d) ?? map.move(from: pose.point, by: d)
            walked += next.distance(to: pose.point)
            pose.x = next.x; pose.y = next.y
        } else if turn == nil || touring {
            return
        }
        // Дом в несколько этажей: шаг на лестницу — подъём, в проём наверху — спуск.
        if !touring, let house, let jump = house.stack.transition(level: level, from: poseState.pose.point, to: pose.point) {
            halt()
            onFloor?(jump.level, WalkPose(x: jump.point.x, y: jump.point.y, yaw: jump.yaw, pitch: pose.pitch))
            return
        }
        poseState.pose = pose
        stage.place(pose)
        arrive(pose)
    }

    func reelPlace(_ pose: WalkPose) {
        poseState.pose = pose
        stage?.place(pose)
        arrive(pose)
    }

    /// Где оказались: комната или улица — свет, подпись и шаг маршрута.
    private func arrive(_ pose: WalkPose) {
        let found = map.room(at: pose.point)
        if let found, found != room { setRoom(found) }
        let street = found == nil && (site?.isStreet(pose.point, map: map) ?? false)
        if street != outside, found != nil || street {
            outside = street
            stage?.setOutside(street)
            if street {
                room = nil
                showCaption("Улица: терраса, фасад и двор".tr)
            }
        }
        if !touring { checkGoal(pose) }
    }

    // MARK: Маршрут и остановки

    /// Куда идти на этом шаге маршрута (золотая метка в 3D, кольцо на плане, стрелка подсказчика).
    var goalPoint: PlanPoint? {
        guard let site, let goal else { return nil }
        switch goal {
        case .look: return nil
        case .door: return site.center - site.out * 0.45
        case .exit: return site.center + site.out * (WalkSite.wallThickness + 1.3)
        case .terrace: return site.terraceCenter
        case .facade: return site.pose(.facade, map: map).point
        case .yard: return site.pose(.yard, map: map).point
        }
    }

    private func updateBeacon() {
        stage?.showBeacon(at: guideOn ? goalPoint : nil)
    }

    private func checkGoal(_ pose: WalkPose) {
        guard guideOn, let site, let current = goal else { return }
        guard WalkGoal.reached(current, pose: pose, site: site, map: map, turned: turned, walked: walked) else { return }
        turned = 0
        walked = 0
        goalsDone += 1
        goal = WalkGoal(rawValue: current.rawValue + 1)
        Haptics.success()
        updateBeacon()
    }

    /// Пройти маршрут заново.
    func restartGuide() {
        turned = 0
        walked = 0
        goalsDone += 1
        goal = .look
        guideOn = true
        updateBeacon()
    }

    /// Перейти к остановке: путь свободен — идём сами (в дверь — пешком), иначе — переход с затемнением.
    func travel(to stop: WalkStop) {
        guard let site else { return }
        if in360 { leave360() }
        stopTour()
        let from = poseState.pose
        let target = site.pose(stop, map: map)
        let distance = from.point.distance(to: target.point)
        skipGuide(to: stop)
        guard distance > 0.2 else { jump(to: stop); return }
        let walkable = distance < 16 && map.clearPath(from.point, target.point)
        glide = (from, target, 0, walkable ? max(1.0, distance / 1.7) : 0.9, !walkable)
    }

    /// Перешли кнопкой дальше по маршруту — подсказка не зовёт назад, а продолжает с этого места.
    private func skipGuide(to stop: WalkStop) {
        guard guideOn, let current = goal else { return }
        guard let target = WalkGoal.allCases.first(where: { $0.stop == stop }) else { return }
        guard target.rawValue > current.rawValue else { return }
        goal = target
        turned = 0
        walked = 0
        updateBeacon()
    }

    /// Сразу встать на остановку (без перехода); `advancingGuide` — и шаг маршрута сразу с этой остановки.
    func jump(to stop: WalkStop, advancingGuide: Bool = false) {
        guard let site else { return }
        if advancingGuide { skipGuide(to: stop) }
        if in360 { leave360() }
        stopTour()
        glide = nil
        let target = site.pose(stop, map: map)
        poseState.pose = target
        stage?.place(target)
        arrive(target)
    }

    private func setRoom(_ r: Int) {
        room = r
        stage?.activate(room: r)
        let item = map.rooms[r]
        if setting.kind.inBuilding, Balcony.isBalcony(item.plan) {
            // «Лоджия · 7 этаж · вид на двор».
            showCaption(item.name + " · " + floorSetting.windowViewLocalized)
        } else if !announced, let caption = windowCaption {
            showCaption(caption)
        } else {
            showCaption(item.name + " · " + Units.area(item.area))
        }
        announced = true
    }

    func showCaption(_ text: String) {
        captionTask?.cancel()
        withAnimation(.easeOut(duration: 0.3)) { caption = text }
        captionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: StudioReel.nap(2_600_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.5)) { self?.caption = nil }
        }
    }

    /// Повернули телефон: и стоя на месте, и на ходу — путь перехода от этого не сбивается.
    private func turnHead(_ turn: (yaw: Double, pitch: Double), _ pose: inout WalkPose) {
        if var g = glide {
            g.from.yaw += turn.yaw
            g.to.yaw += turn.yaw
            glide = g
        }
        pose.yaw += turn.yaw
        pose.pitch = min(outside ? 0.85 : 0.6, max(-0.75, pose.pitch + turn.pitch))
        turned += abs(turn.yaw)
    }

    /// Встать в точку и смотреть, куда просят: дверь открыта — пешком, стена на пути — с затемнением.
    func walk(to pose: WalkPose) {
        if in360 { leave360() }
        stopTour()
        let from = poseState.pose, distance = from.point.distance(to: pose.point)
        let open = distance < 9 && map.clearPath(from.point, pose.point)
        glide = (from, pose, 0, open ? max(0.7, distance / 1.8) : 0.8, !open)
    }

    /// Касание в 3D: пол — идём туда, дверь — в соседнюю комнату, стена — перекрасить её, ничего не закрывая.
    func touch(_ hit: WalkTouch) {
        let here = map.room(at: poseState.pose.point)
        company?.point(at: hit, level: level)
        if let here, hit.room == here || hit.room == nil, let next = map.passage(near: hit.point, from: here, reach: hit.kind == .floor ? 0.25 : 0.16) {
            Haptics.tap()
            painting = nil
            walk(to: next.pose)
            return
        }
        switch hit.kind {
        case .floor:
            Haptics.tap()
            go(to: hit.point)
        case .wall:
            guard let room = hit.room else { return }
            Haptics.tap()
            // Стена видна через дверь — сначала зайти: перекрашивают ту комнату, где стоят.
            if let here, room != here {
                let c = map.rooms[room].label
                if let next = map.neighbours(of: here).first(where: { $0.room == room }).flatMap({ map.passage(near: ($0.door.start + $0.door.end) * 0.5, from: here) }) { walk(to: next.pose) } else { go(to: c) }
                return
            }
            guard after, !outside else { return }
            withAnimation(.snappy) { painting = painting?.room == room ? nil : WalkPainting(room: room) }
        case .thing:
            break
        }
    }

    // MARK: Перекрасить, не выходя

    /// Отделка комнаты, какой она сейчас показана.
    func design(of room: Int) -> DesignProposal? { map.rooms.indices.contains(room) ? map.rooms[room].plan.proposals.last : nil }

    /// Новая отделка комнаты: 3D меняется на месте. Возвращает план с этой отделкой — его сохраняют.
    func refinish(_ room: Int, _ change: (inout DesignProposal) -> Void) -> FloorPlan? {
        guard map.rooms.indices.contains(room) else { return nil }
        var plan = map.rooms[room].plan
        if plan.proposals.isEmpty { plan.proposals = [WalkPainting.blank(for: plan)] }
        change(&plan.proposals[plan.proposals.count - 1])
        plan.proposals[plan.proposals.count - 1].editedAt = Date()
        show(plan, room: room)
        return plan
    }

    /// Другой участник примеряет отделку: видно у всех, в комнату хозяина она сама не записывается.
    private func tried(_ who: String?, room: Int, level: Int, walls: DesignFinish, floor: DesignFinish) -> Bool {
        guard stage != nil, level == self.level, map.rooms.indices.contains(room) else { return false }
        _ = refinish(room) { design in
            design.walls = walls
            design.floor = floor
        }
        if let who { showCaption(String(format: "%@ примеряет: %@".tr, who, map.rooms[room].name.tr)) }
        return true
    }

    /// Показать комнату с этим планом (новая отделка или «Отменить»).
    func show(_ plan: FloorPlan, room: Int) {
        map.refinish(room, plan: plan)
        lookKey = Live360Store.key(rooms: map.rooms.map(\.plan))
        tourKey = PhotoTourStore.key(map)
        let before = repaintJob, turn = (repaints[room] ?? 0) + 1
        repaints[room] = turn
        let rich = (stage?.look ?? .plain) > .plain
        let input = HouseBuildBox(value: (room: map.rooms[room], body: bodies.flatMap { $0.indices.contains(room) ? $0[room] : nil }, cuts: house?.cuts(level: level)[room]))
        repaintJob = Task { [weak self] in
            await before?.value
            guard self?.repaints[room] == turn else { return }
            let built = await Task.detached(priority: .userInitiated) {
                let made = WalkthroughStage.roomScene(input.value.room, body: input.value.body, cuts: input.value.cuts, design: true, rich: rich)
                SCNTransaction.flush()
                return HouseBuildBox(value: made)
            }.value.value
            guard let self, let stage = self.stage, self.repaints[room] == turn else { return }
            stage.refinish(room, map: self.map, with: built)
            // Кадры 360° этой комнаты нарисованы с прежней отделкой: под новую — свои.
            self.available360 = []
            await self.load360(autoEnter: false)
        }
    }

    func look(dx: Double, dy: Double) {
        if in360 { look360(dx: dx, dy: dy); return }
        stopTour(); glide = nil
        var pose = poseState.pose
        pose.yaw += dx * 0.0055
        // На улице можно смотреть выше — на кровлю.
        pose.pitch = min(outside ? 0.85 : 0.55, max(-0.65, pose.pitch - dy * 0.0045))
        turned += abs(dx) * 0.0055
        poseState.pose = pose
        stage?.place(pose)
        checkGoal(pose)
    }

    /// Подойти к точке: по прямой, если путь свободен; иначе — переход с затемнением.
    func go(to target: PlanPoint) {
        if in360 { go360(to: target); return }
        stopTour()
        let from = poseState.pose
        let street = map.room(at: target) == nil
        if street, !(site?.standable(target, map: map) ?? false) { return }
        var spot = target
        if !street, map.clearance(spot) < WalkMap.radius {
            // Чуть отступаем от стены к середине комнаты.
            if let r = map.room(at: target) { let c = map.rooms[r].label; spot = target + (c - target) * min(1, 0.35 / max(0.01, target.distance(to: c))) }
        }
        let distance = from.point.distance(to: spot)
        guard distance > 0.15 else { return }
        let yaw = atan2(spot.y - from.y, spot.x - from.x)
        let to = WalkPose(x: spot.x, y: spot.y, yaw: yaw, pitch: from.pitch)
        if map.clearPath(from.point, spot) {
            glide = (from, to, 0, max(0.6, distance / 1.6), false)
        } else {
            glide = (from, to, 0, 0.8, true)
        }
    }

    func startTour() {
        if in360 { startTour360(); return }
        guard !shots.isEmpty else { return }
        glide = nil
        tourTime = 0
        touring = true
    }

    func stopTour() {
        tour360 = false
        guard touring else { return }
        touring = false
        dark = 0
    }

    // MARK: «Живой рендер 360°»: точки съёмки, кубы, переходы

    /// Ключ облика этажа: общий у 360°, улицы, кино‑прогулки, фото‑тура и ИИ‑кадра. Карта не меняется — считается
    /// один раз (кодирование всех комнат и хэш), экран спрашивает его на каждой перерисовке.
    private(set) lazy var lookKey: String = Live360Store.key(rooms: map.rooms.map(\.plan))
    /// Ключ кадров кино‑прогулки этой карты (номер её задачи — «walk-<ключ>»).
    private(set) lazy var tourKey: String = PhotoTourStore.key(map)

    /// Точки съёмки этажа и переходы между ними (комнаты; у первого этажа дома — и кольцо улицы).
    var captureGraph: CaptureGraph {
        if let graph = graphCache { return graph }
        // Проёмы в полу этажа (лестница пришла снизу): над колодцем точек нет; ограждения — в преградах карты.
        let holes = house.map { $0.cuts(level: level).values.flatMap(\.floorHoles) } ?? []
        var points = CapturePoints.rooms(map: map, holes: holes)
        if let site { points += CapturePoints.exterior(map: map, site: site) }
        let graph = CapturePoints.graph(map: map, points: points)
        graphCache = graph
        return graph
    }
    private var graphCache: CaptureGraph?
    /// Граф показа: v2 — точки съёмки, v1 — точки старых панорам (подпись комнаты и точки улицы).
    private var shownGraph: CaptureGraph?
    /// Последние открытые кубы (два — текущая точка и та, куда переходим): кубы с диска — JPEG, разжимаются по требованию.
    private var cubeCache: [(id: String, cube: Live360Cube)] = []
    /// «Сейчас»/«С дизайном» до входа в 360°: рендер 360° — всегда с дизайном (копии перехода — те же комнаты, что
    /// на фото), при выходе — как было.
    private var afterBefore360: Bool?
    /// Что выбрал человек, даже если сейчас открыто фото 360°.
    var chosenDesign: Bool { afterBefore360 ?? after }
    /// Есть ли у этажа выбор «Сейчас» или «С дизайном».
    var hasDesign: Bool { stage?.hasDesign ?? map.rooms.contains { !$0.plan.proposals.isEmpty } }
    private var forwardLatch = false
    private var dwell = 0.0
    private var tourOrder: [Int] = []
    private var tourStep = 0
    private var hopTask: Task<Void, Never>?
    private var enterTask: Task<Void, Never>?
    private var hopID = 0

    /// Есть что показать в 360°.
    var has360: Bool { !available360.isEmpty }
    /// Готовые точки 360° на плане.
    var points360: [PlanPoint] { shownGraph?.points.filter { available360.contains($0.id) }.map(\.point) ?? [] }
    /// Все точки комнат нарисованы (v2) и ни в одной нет грани точного 3D вместо рендера.
    var rooms360Done: Bool {
        let rooms = captureGraph.points.filter { !$0.exterior }
        return !legacy360 && !rooms.isEmpty && rooms.allSatisfy { available360.contains($0.id) && !redraw360.contains($0.id) }
    }
    /// Кольцо улицы нарисовано (или улицы нет) и без граней точного 3D.
    var street360Done: Bool {
        let ring = captureGraph.points.filter(\.exterior)
        return !legacy360 && ring.allSatisfy { available360.contains($0.id) && !redraw360.contains($0.id) }
    }
    /// Готовые точки, которые надо перерисовать: в кубе есть грань точного 3D (ИИ исказил геометрию) или точка
    /// съёмки сдвинулась. Показываются, но готовым платным рендером не считаются — «дорисовать недостающие» их рисует заново.
    @Published private(set) var redraw360: Set<String> = []

    /// Точку надо (до)рисовать: куба нет, в нём грань точного 3D вместо рендера или он снят не там, где точка сейчас.
    nonisolated static func needs360(_ point: CapturePoint, key: String) -> Bool {
        guard Live360Store.hasV2(point.id, key: key), let meta = Live360Store.metaV2(point.id, key: key) else { return true }
        if meta.fallback.contains(true) { return true }
        guard meta.eye.count == 3 else { return true }
        let dx = Double(meta.eye[0]) - point.x, dz = Double(meta.eye[2]) - point.y
        return (dx * dx + dz * dz).squareRoot() > 0.05
    }

    /// Плашку вида из окна надо (до)рисовать: её нет или в ней грань точного 3D.
    nonisolated static func needsPlate(key: String) -> Bool {
        guard Live360Store.hasV2("plate", key: key), let meta = Live360Store.metaV2("plate", key: key) else { return true }
        return meta.fallback.contains(true)
    }

    /// Точка съёмки → что снимать и что сказать ИИ (факты комнаты, вид за окнами, фото мебели).
    func live360Point(_ point: CapturePoint) -> Live360Point {
        let eye = SIMD3<Float>(Float(point.x), Float(WalkMap.eye), Float(point.y))
        guard let room = point.room, map.rooms.indices.contains(room) else {
            return Live360Point(id: point.id, title: "Улица".tr, eye: eye, view: .exterior, facts: "")
        }
        let plan = map.rooms[room].plan
        var facts = Room3DBuilder.facts(plan: plan, proposal: plan.proposals.last)
        if let context = stage?.promptContext, !context.isEmpty { facts += (facts.isEmpty ? "" : " ") + context }
        return Live360Point(id: point.id, title: map.rooms[room].name, eye: eye, view: point.exterior ? .exterior : .interior, facts: facts,
                            products: FurniturePhotos.references(for: plan.proposals.last?.furniture ?? []))
    }

    /// Что уже нарисовано для этого этажа: точки v2 (или старый рендер v1), плашка окна, кольцо улицы
    /// (верхний этаж дома — кольцо первого этажа). Есть рендер — сразу открываем его (если шла авто‑прогулка — она
    /// идёт по точкам 360°), кроме `autoEnter: false` (открыли у окна или на остановке) и когда 360° выключили сами.
    func load360(autoEnter: Bool = true) async {
        guard let stage else { return }
        let key = lookKey
        let graph = Live360Store.loadGraph(key: key) ?? captureGraph
        if graphCache == nil { graphCache = graph }
        let ready = Set(Live360Store.idsV2(key: key)).intersection(graph.points.map(\.id))
        let ids = ready.filter { Live360Store.hasV2($0, key: key) }
        if stage.backdrop != nil, !stage.plateApplied, let plate = await Live360V2.loadAsync("plate", key: key) { await stage.applyPlate(plate) }
        let ring = await Self.loadCubes(graph.points.filter { $0.exterior && ids.contains($0.id) }.map(\.id), key: key)
        var street = ring
        if street.isEmpty { street = await groundRing() }
        if !street.isEmpty { await stage.setStreet(street) }
        if !ids.isEmpty {
            legacy360 = false
            shownGraph = graph
            available360 = ids
            // Сверка — с точками, где они сейчас (граф точек мог измениться после рендера): сдвинутая точка — к перерисовке.
            let fresh = captureGraph.points
            redraw360 = Set(graph.points.filter { saved in
                ids.contains(saved.id) && Self.needs360(fresh.first { $0.id == saved.id } ?? saved, key: key)
            }.map(\.id))
        } else if let old = legacyGraph(key: key) {
            redraw360 = []
            legacy360 = true
            shownGraph = old
            available360 = Set(old.points.map(\.id))
        }
        guard has360, !in360, autoEnter, !userLeft360, !evening else { return }
        enter360(tour: touring)
    }

    /// 360° выключили сами (переключатель «3D»): готовые точки рендера больше не забирают в 360°.
    var userLeft360 = false

    /// Запустили рендер 360° — его точки снова можно открывать сами.
    func allow360() { userLeft360 = false }

    /// Верхний этаж дома: кольцо улицы первого этажа (его ключ облика), глаза — на высоте этого этажа
    /// (сцена этажа стоит на 0, фасад и двор — ниже на подъём этажа). Так вид из окон наверху — та же улица.
    func groundRing() async -> [Live360Cube] {
        guard site == nil, setting.kind.hasExterior, let house, let ground = house.floors.first, ground.level != level else { return [] }
        let key = Live360Store.key(rooms: ground.map.rooms.map(\.plan))
        let ids = Live360Store.loadGraph(key: key).map { $0.points.filter(\.exterior).map(\.id) }
            ?? Live360Store.idsV2(key: key).filter { $0.hasPrefix("x") }
        let drop = Float(house.stack.offset(level, from: ground.level))
        return await Self.loadCubes(ids, key: key).map { cube in
            Live360Cube(id: cube.id, eye: cube.eye - SIMD3<Float>(0, drop, 0), faces: cube.faces, pano: cube.pano, depth: cube.depth, verified: cube.verified)
        }
    }

    /// Кубы точек `ids` с диска (что есть целиком) — по очереди хранилища, не держа главный поток.
    static func loadCubes(_ ids: [String], key: String) async -> [Live360Cube] {
        var cubes: [Live360Cube] = []
        for id in ids {
            if let cube = await Live360V2.loadAsync(id, key: key) { cubes.append(cube) }
        }
        return cubes
    }

    /// Новая готовая точка (рендер идёт): сразу видна; первая — открывает 360°.
    func add360(_ cube: Live360Cube) {
        if legacy360 {
            legacy360 = false
            available360 = []
            shownGraph = captureGraph
            if in360 { leave360() }
        }
        if shownGraph == nil { shownGraph = captureGraph }
        remember(cube)
        available360.insert(cube.id)
        // Куб уже записан (очередь хранилища последовательная): грань точного 3D — точка остаётся к перерисовке.
        if let point = captureGraph.points.first(where: { $0.id == cube.id }) {
            if Self.needs360(point, key: lookKey) { redraw360.insert(cube.id) } else { redraw360.remove(cube.id) }
        }
        if in360 { updateHotspots(); return }
        // Открываем 360° только точкой там, где стоим (та же комната или улица), и если 360° не выключали сами:
        // готовая точка улицы не уводит из комнаты посреди рендера.
        guard !userLeft360, let point = shownGraph?.points.first(where: { $0.id == cube.id }) else { return }
        let here = map.room(at: poseState.pose.point)
        let same = here.map { point.room == $0 && !point.exterior } ?? (point.exterior == outside)
        if same { enter360() }
    }

    /// Старый рендер v1: панорамы в точках подписи комнат (и точках улицы) — показ без переходов по глубине.
    private func legacyGraph(key: String) -> CaptureGraph? {
        var points: [CapturePoint] = []
        for (index, room) in map.rooms.enumerated() where Live360Store.hasV1(key: key, spot: index) {
            points.append(CapturePoint(id: "v1-\(index)", room: index, x: room.label.x, y: room.label.y, exterior: false))
        }
        if let site {
            let streetKey = key + "-street"
            for (index, spot) in site.renderSpots(map: map).enumerated() where Live360Store.hasV1(key: streetKey, spot: index) {
                points.append(CapturePoint(id: "v1x\(index)", room: nil, x: spot.x, y: spot.y, exterior: true))
            }
        }
        guard !points.isEmpty else { return nil }
        // Переходы v1 — только затемнением, рёбра не нужны (кольца — у ближайших точек).
        let edges = points.indices.map { i in
            points.indices.filter { $0 != i }.sorted { points[i].point.distance(to: points[$0].point) < points[i].point.distance(to: points[$1].point) }.prefix(3).map { $0 }
        }
        return CaptureGraph(points: points, edges: edges)
    }

    /// Куб точки: из памяти, с диска (v2) или из старой панорамы (v1: 21:9 → полная 2:1 повтором крайних строк).
    private func cube360(_ index: Int) async -> Live360Cube? {
        guard let graph = shownGraph, graph.points.indices.contains(index) else { return nil }
        let point = graph.points[index]
        if let hit = cubeCache.first(where: { $0.id == point.id }) { return hit.cube }
        let key = lookKey
        var cube: Live360Cube?
        if !legacy360 {
            cube = await Live360V2.loadAsync(point.id, key: key)
        } else {
            let spotKey = point.exterior ? key + "-street" : key
            let spot = Int(String(point.id.reversed().prefix(while: \.isNumber).reversed())) ?? 0
            if let old = Live360Store.load(key: spotKey, spot: spot) {
                let eye = SIMD3<Float>(Float(point.x), point.exterior ? 1.6 : 1.5, Float(point.y))
                cube = await Self.legacyCube(old.pano, id: point.id, eye: eye)
            }
        }
        if let cube { remember(cube) }
        return cube
    }

    private func remember(_ cube: Live360Cube) {
        cubeCache.removeAll { $0.id == cube.id }
        cubeCache.append((cube.id, cube))
        if cubeCache.count > 2 { cubeCache.removeFirst() }
    }

    /// Старая панорама 21:9 → куб (без глубины: переходы к ней — только затемнением).
    nonisolated private static func legacyCube(_ pano: UIImage, id: String, eye: SIMD3<Float>) async -> Live360Cube? {
        let width = Live360.width, height = Live360.height, span = Live360.vf
        let made: (faces: [RGBAImage], pano: RGBAImage)? = await Task.detached(priority: .userInitiated) {
            guard let pixels = RenderSketch.rgba(pano, width: width, height: height) else { return nil }
            let full = CubeStitch.padded(RGBAImage(width: width, height: height, pixels: pixels), latitudeSpan: span, width: 2048)
            return (CubeStitch.faces(fromEquirect: full, size: 1024), full)
        }.value
        guard let made else { return nil }
        let faces = made.faces.compactMap { Live360V2.image($0) }
        guard faces.count == 6, let full = Live360V2.image(made.pano) else { return nil }
        let depth = [Float](repeating: .infinity, count: Live360V2.depthWidth * Live360V2.depthHeight)
        return Live360Cube(id: id, eye: eye, faces: faces, pano: full, depth: depth, verified: false)
    }

    /// Готовые точки графа показа.
    private var shownIndices: [Int] {
        guard let graph = shownGraph else { return [] }
        return graph.points.indices.filter { available360.contains(graph.points[$0].id) }
    }

    /// Граф показа только с готовыми точками (номера точек — те же).
    private var readyGraph: CaptureGraph? {
        guard let graph = shownGraph else { return nil }
        let edges = graph.edges.map { $0.filter { graph.points.indices.contains($0) && available360.contains(graph.points[$0].id) } }
        return CaptureGraph(points: graph.points, edges: edges)
    }

    /// Войти в 360° в готовой точке, ближайшей к тому, где стоим (взгляд — прежний): сначала — в той же комнате,
    /// потом — так же внутри или снаружи, и только потом — любая. `tour` — сразу авто‑прогулка по точкам.
    func enter360(tour: Bool = false) {
        guard let stage, let graph = shownGraph, !in360 else { return }
        let here = poseState.pose.point
        let ready = shownIndices
        let room = outside ? nil : map.room(at: here)
        var pool = room.map { r in ready.filter { graph.points[$0].room == r && !graph.points[$0].exterior } } ?? []
        if pool.isEmpty { pool = ready.filter { graph.points[$0].exterior == outside } }
        if pool.isEmpty { pool = ready }
        guard let index = pool.min(by: { graph.points[$0].point.distance(to: here) < graph.points[$1].point.distance(to: here) }) else { return }
        stopTour()
        glide = nil
        stick = .zero
        enterTask?.cancel()
        enterTask = Task { [weak self] in
            guard let self, let cube = await self.cube360(index), !Task.isCancelled else { return }
            guard !self.in360 else { return }
            // Рендер снят с дизайном: копии 3D для переходов и запасной 3D — тоже с дизайном, а не «как сейчас»
            // (иначе при переходе фото дивана ложится на другую мебель скана).
            if !self.after, stage.hasDesign {
                self.afterBefore360 = false
                self.after = true
            }
            stage.place(self.poseState.pose)
            stage.viewer.show(cube)
            self.in360 = true
            self.arrive360(index)
            if tour { self.startTour360() }
        }
    }

    /// Выйти из 360° в 3D‑прогулку — в позу точки (место точки, взгляд — как смотрели).
    func leave360() {
        guard in360, let stage else { enterTask?.cancel(); return }
        enterTask?.cancel()
        hopTask?.cancel()
        hopTask = nil
        tour360 = false
        let view = stage.cameraPose
        let point = current360.flatMap { i in shownGraph.flatMap { $0.points.indices.contains(i) ? $0.points[i] : nil } }
        stage.viewer.setHotspots([])
        stage.viewer.exit()
        // Пока смотрели рендер, могли выйти на улицу: объектив — под то место, где стоим.
        stage.setOutside(outside)
        in360 = false
        current360 = nil
        dark = 0
        if let previous = afterBefore360 {
            afterBefore360 = nil
            after = previous
        }
        var pose = poseState.pose
        if let point {
            pose = WalkPose(x: point.x, y: point.y, yaw: view.yaw, pitch: max(-0.65, min(0.55, view.pitch)))
        }
        poseState.pose = pose
        stage.place(pose)
        arrive(pose)
    }

    /// Переключатель «3D / Рендер 360°».
    func set360(_ on: Bool) {
        userLeft360 = !on
        if on { enter360() } else { leave360() }
    }

    /// Пришли в точку: кольца у соседей, комната и свет, точка на плане.
    private func arrive360(_ index: Int) {
        guard let stage, let graph = shownGraph, graph.points.indices.contains(index) else { return }
        current360 = index
        let point = graph.points[index]
        let view = stage.cameraPose
        poseState.pose = WalkPose(x: point.x, y: point.y, yaw: view.yaw, pitch: view.pitch)
        if let room = point.room, room != self.room { setRoom(room) }
        if point.exterior != outside {
            outside = point.exterior
            stage.setOutside(point.exterior)
            if point.exterior { room = nil }
        }
        updateHotspots()
    }

    /// Кольца у соседей. Кольцо, которое из точки закрыто стеной или высокой мебелью (по точной глубине куба),
    /// не висит поверх фото: у соседа за дверью оно встаёт на пол в проёме этой двери, иначе — не рисуется
    /// (туда ведут джойстик и план).
    private func updateHotspots() {
        guard let stage, in360, let graph = readyGraph, let current = current360, graph.edges.indices.contains(current) else { return }
        let from = graph.points[current]
        let cube = stage.viewer.current
        var spots: [(index: Int, position: SIMD3<Float>)] = []
        for i in graph.edges[current] {
            let p = graph.points[i]
            let height = stage.ringHeight(exterior: p.exterior)
            let position = SIMD3<Float>(Float(p.x), height, Float(p.y))
            // Старый рендер — без точной глубины: видимость кольца не проверить, поэтому кольца — только у точек той же
            // комнаты (или улицы); к остальным ведут джойстик и план, а не кольцо «сквозь стену».
            if legacy360 {
                let sameSpace = p.exterior == from.exterior && (p.exterior || p.room == from.room)
                if sameSpace { spots.append((i, position)) }
                continue
            }
            guard let cube, !Self.ringVisible(position, in: cube) else { spots.append((i, position)); continue }
            if let door = doorRing(from: from, to: p, height: stage.ringHeight(exterior: from.exterior)), Self.ringVisible(door, in: cube) {
                spots.append((i, door))
            }
        }
        stage.viewer.setHotspots(spots)
    }

    /// Двери между пространствами точек: между комнатами — их общие двери и проёмы, комната ↔ улица — входная дверь.
    private func doors(between a: CapturePoint, and b: CapturePoint) -> [PlanSegment] {
        switch (a.room, b.room) {
        case let (ra?, rb?) where ra != rb && map.rooms.indices.contains(ra):
            return map.neighbours(of: ra).filter { $0.room == rb }.map(\.door)
        case (let ra?, .none) where b.exterior && map.rooms.indices.contains(ra):
            return map.entrance(of: ra).map { [$0] } ?? []
        case (.none, let rb?) where a.exterior && map.rooms.indices.contains(rb):
            return map.entrance(of: rb).map { [$0] } ?? []
        default:
            return []
        }
    }

    /// Кольцо в проёме двери между пространствами точек (на полу, на 0,35 м в сторону текущей точки); nil — не через дверь.
    private func doorRing(from a: CapturePoint, to b: CapturePoint, height: Float) -> SIMD3<Float>? {
        let mid = { (d: PlanSegment) in PlanPoint(x: (d.start.x + d.end.x) / 2, y: (d.start.y + d.end.y) / 2) }
        guard let door = doors(between: a, and: b).min(by: { mid($0).distance(to: a.point) < mid($1).distance(to: a.point) }) else { return nil }
        let m = mid(door)
        let dx = a.x - m.x, dy = a.y - m.y, length = (dx * dx + dy * dy).squareRoot()
        let shift = length > 1e-6 ? min(0.35, length) / length : 0
        return SIMD3<Float>(Float(m.x + dx * shift), height, Float(m.y + dy * shift))
    }

    /// Путь перехода между точками в плане: [] — по прямой (ничего не мешает), две точки по обе стороны проёма двери —
    /// если по прямой камера прошла бы сквозь стену или фасад; nil — пройти нельзя (переход затемнением).
    private func hopPath(from a: CapturePoint, to b: CapturePoint) -> [PlanPoint]? {
        if map.clearPath(a.point, b.point) { return [] }
        var best: (path: [PlanPoint], length: Double)?
        for door in doors(between: a, and: b) {
            let d = door.end - door.start
            guard d.length > 0.2 else { continue }
            let m = (door.start + door.end) * 0.5
            var n = PlanPoint(x: -d.y, y: d.x) * (1 / d.length)
            if (a.point - m).dot(n) < 0 { n = n * -1 }
            // Сквозь проём — по его нормали: 0,45 м до и после (не задевая откосы).
            let before = m + n * 0.45, after = m - n * 0.45
            guard map.clearPath(a.point, before), map.clearPath(before, after), map.clearPath(after, b.point) else { continue }
            let length = a.point.distance(to: before) + before.distance(to: after) + after.distance(to: b.point)
            if best.map({ length < $0.length }) ?? true { best = ([before, after], length) }
        }
        return best?.path
    }

    /// Видно ли кольцо из глаза куба: по точной глубине (центр и четыре точки обода); куб без глубины — видно.
    private static func ringVisible(_ position: SIMD3<Float>, in cube: Live360Cube) -> Bool {
        let w = Live360V2.depthWidth, h = Live360V2.depthHeight
        guard cube.depth.count == w * h else { return true }
        let offsets: [SIMD3<Float>] = [.zero, SIMD3(0.22, 0, 0), SIMD3(-0.22, 0, 0), SIMD3(0, 0, 0.22), SIMD3(0, 0, -0.22)]
        for offset in offsets {
            let d = position + offset - cube.eye
            let distance = Double(simd_length(d))
            guard distance > 0.05 else { return true }
            let uv = CubeStitch.equirectUV(SIMD3<Double>(Double(d.x), Double(d.y), Double(d.z)))
            let i = min(w - 1, max(0, Int(uv.u * Double(w)))), j = min(h - 1, max(0, Int(uv.v * Double(h))))
            let depth = Double(cube.depth[j * w + i])
            if !depth.isFinite || depth >= distance - 0.3 { return true }
        }
        return false
    }

    /// Перейти к точке `index`: сосед (прямая видимость или дверь) — переход по точной глубине, иначе — затемнением.
    func hop360(to index: Int) {
        guard in360, let graph = shownGraph, graph.points.indices.contains(index), index != current360 else { return }
        guard hopTask == nil || hopTask?.isCancelled == true else { return }
        let from = current360
        hopID += 1
        let id = hopID
        hopTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.hopID == id { self.hopTask = nil } }
            guard let stage = self.stage, let cube = await self.cube360(index), self.in360 else { return }
            let neighbour = from.map { graph.edges.indices.contains($0) && graph.edges[$0].contains(index) } ?? false
            // Сосед по графу — переход по точной глубине: по прямой или через проём двери (не сквозь стену);
            // пройти нельзя ни так, ни так — затемнением.
            var via: [SIMD3<Float>]?
            if neighbour, !self.legacy360, let i = from, let start = stage.viewer.current,
               let plan = self.hopPath(from: graph.points[i], to: graph.points[index]) {
                let y = (start.eye.y + cube.eye.y) / 2
                via = plan.map { SIMD3<Float>(Float($0.x), y, Float($0.y)) }
            }
            if let via {
                let turn = from.map { graph.points[$0].room != graph.points[index].room } ?? false
                await stage.viewer.hop(to: cube, turn: turn, via: via)
            } else {
                await self.fade {
                    guard self.in360, !Task.isCancelled else { return }
                    stage.viewer.show(cube)
                }
            }
            guard self.in360 else { return }
            self.arrive360(index)
        }
    }

    /// Переход затемнением (не соседняя точка или старый рендер).
    /// Выход из 360° (или отмена перехода) посреди затемнения — без подмены: иначе `show` снова вошёл бы в зрителя,
    /// из которого `leave360` уже вышел.
    private func fade(_ swap: () -> Void) async {
        for k in 1...8 {
            guard in360, !Task.isCancelled else { dark = 0; return }
            dark = Double(k) / 8
            try? await Task.sleep(nanoseconds: StudioReel.nap(22_000_000))
        }
        guard in360, !Task.isCancelled else { dark = 0; return }
        swap()
        for k in stride(from: 7, through: 0, by: -1) { dark = Double(k) / 8; try? await Task.sleep(nanoseconds: StudioReel.nap(22_000_000)) }
    }

    /// Кольцо на полу нажали — туда.
    func tapHotspot(_ index: Int) {
        tour360 = false
        hop360(to: index)
    }

    /// Готовая точка в направлении `heading`: сначала соседи по графу (переход по глубине), потом любая готовая точка того же
    /// пространства (та же комната или улица) в секторе ±50° — на улице так можно дойти и до дальних точек вокруг дома.
    private func pointToward(_ heading: Double) -> Int? {
        guard let current = current360, let graph = readyGraph else { return nil }
        if let next = CapturePoints.next(from: current, yaw: heading, graph: graph) { return next }
        let here = graph.points[current]
        var best: (index: Int, angle: Double, distance: Double)?
        for i in shownIndices where i != current {
            let p = graph.points[i]
            guard p.exterior == here.exterior, p.exterior || p.room == here.room else { continue }
            let d = p.point - here.point
            guard d.length > 0.3 else { continue }
            let angle = abs(remainder(atan2(d.y, d.x) - heading, 2 * Double.pi))
            guard angle <= 0.9 else { continue }
            let score = angle * 3 + d.length * 0.15
            if let b = best, score >= b.angle * 3 + b.distance * 0.15 { continue }
            best = (i, angle, d.length)
        }
        return best?.index
    }

    /// Джойстик вперёд — к соседней точке по направлению взгляда.
    func hopForward() {
        guard let stage, let current = current360, let graph = readyGraph else { return }
        guard let next = CapturePoints.next(from: current, yaw: stage.cameraPose.yaw, graph: graph) else { return }
        hop360(to: next)
    }

    /// Касание плана в 360°: ближайшая готовая точка той комнаты (или улицы).
    private func go360(to target: PlanPoint) {
        guard let graph = shownGraph else { return }
        tour360 = false
        let room = map.room(at: target)
        var candidates = shownIndices.filter { graph.points[$0].room == room && (room != nil || graph.points[$0].exterior) }
        if candidates.isEmpty { candidates = shownIndices }
        guard let best = candidates.min(by: { graph.points[$0].point.distance(to: target) < graph.points[$1].point.distance(to: target) }) else { return }
        hop360(to: best)
    }

    /// Осмотреться в точке: только поворот и наклон (во время перехода — нет).
    private func look360(dx: Double, dy: Double) {
        guard let stage, hopTask == nil else { return }
        tour360 = false
        var pose = stage.cameraPose
        pose.yaw += dx * 0.0055
        pose.pitch = min(1.2, max(-1.2, pose.pitch - dy * 0.0045))
        stage.orient(pose)
        poseState.pose.yaw = pose.yaw
        poseState.pose.pitch = pose.pitch
    }

    /// Авто‑прогулка по точкам 360°: порядок тура, 2,5 с в точке с медленным поворотом 15°/с.
    func startTour360() {
        guard in360, let graph = readyGraph else { return }
        let order = CapturePoints.tour(map: map, graph: graph).filter { available360.contains(graph.points[$0].id) }
        guard order.count > 1 else { return }
        tourOrder = order
        tourStep = current360.flatMap { order.firstIndex(of: $0) } ?? -1
        dwell = 0
        tour360 = true
    }

    private func step360(_ dt: Double) {
        guard let stage else { return }
        // Джойстик — идти, как в 3D: куда наклонили (относительно взгляда), туда и переход к ближайшей готовой точке;
        // держите — переходы идут один за другим. В ту сторону точек нет — вид поворачивается к джойстику.
        let push = hypot(Double(stick.dx), Double(stick.dy))
        if push > 0.45 {
            let heading = stage.cameraPose.yaw + atan2(Double(stick.dx), Double(-stick.dy))
            if hopTask == nil, let target = pointToward(heading) {
                hop360(to: target)
            } else if hopTask == nil, abs(stick.dx) > 0.3 {
                var pose = stage.cameraPose
                pose.yaw += remainder(heading - pose.yaw, 2 * Double.pi) * min(1, dt * 1.6)
                stage.orient(pose)
                poseState.pose.yaw = pose.yaw
            }
            return
        }
        guard tour360, hopTask == nil else { return }
        dwell += dt
        var pose = stage.cameraPose
        pose.yaw += 15 * Double.pi / 180 * dt
        pose.pitch += (-0.04 - pose.pitch) * min(1, dt * 2)
        stage.orient(pose)
        poseState.pose.yaw = pose.yaw
        guard dwell >= 2.5, !tourOrder.isEmpty else { return }
        dwell = 0
        tourStep += 1
        if tourStep >= tourOrder.count { tour360 = false; return }
        hop360(to: tourOrder[tourStep])
    }
}

// MARK: Мини‑карта: белые линии на графите

enum WalkMiniMap {
    static let paper = UIColor(red: 0.090, green: 0.094, blue: 0.102, alpha: 0.92)

    /// Масштаб плана в прямоугольник с полями; y плана вниз — как на экране.
    static func transform(_ map: WalkMap, in rect: CGRect, margin: CGFloat, site: WalkSite? = nil) -> (scale: CGFloat, origin: CGPoint) {
        // С участком — план всего двора, без него — только дом.
        let b = site?.plot ?? map.bounds
        let w = max(0.5, b.maxX - b.minX), h = max(0.5, b.maxY - b.minY)
        let scale = min((rect.width - 2 * margin) / CGFloat(w), (rect.height - 2 * margin) / CGFloat(h))
        let origin = CGPoint(x: rect.midX - CGFloat(w) * scale / 2 - CGFloat(b.minX) * scale, y: rect.midY - CGFloat(h) * scale / 2 - CGFloat(b.minY) * scale)
        return (scale, origin)
    }

    static func plan(_ p: CGPoint, _ map: WalkMap, in rect: CGRect, margin: CGFloat, site: WalkSite? = nil) -> PlanPoint {
        let t = transform(map, in: rect, margin: margin, site: site)
        return PlanPoint(x: Double((p.x - t.origin.x) / t.scale), y: Double((p.y - t.origin.y) / t.scale))
    }

    static func draw(_ cg: CGContext, rect: CGRect, map: WalkMap, pose: WalkPose?, current: Int?, labels: Bool, line: CGFloat = 1.4,
                     site: WalkSite? = nil, target: PlanPoint? = nil, points: [PlanPoint] = []) {
        let t = transform(map, in: rect, margin: max(8, rect.width * 0.06), site: site)
        func p(_ q: PlanPoint) -> CGPoint { CGPoint(x: t.origin.x + CGFloat(q.x) * t.scale, y: t.origin.y + CGFloat(q.y) * t.scale) }
        cg.saveGState()
        let frame = UIBezierPath(roundedRect: rect, cornerRadius: min(16, rect.width * 0.08))
        cg.addPath(frame.cgPath); cg.clip()
        cg.setFillColor(paper.cgColor); cg.fill(rect)
        // Сетка 1 м.
        cg.setStrokeColor(UIColor.white.withAlphaComponent(0.06).cgColor); cg.setLineWidth(0.5)
        let b = site?.plot ?? map.bounds
        var gx = floor(b.minX) - 1
        while gx <= b.maxX + 1 { cg.move(to: p(PlanPoint(x: gx, y: b.minY - 1))); cg.addLine(to: p(PlanPoint(x: gx, y: b.maxY + 1))); gx += 1 }
        var gy = floor(b.minY) - 1
        while gy <= b.maxY + 1 { cg.move(to: p(PlanPoint(x: b.minX - 1, y: gy))); cg.addLine(to: p(PlanPoint(x: b.maxX + 1, y: gy))); gy += 1 }
        cg.strokePath()
        // Участок: газон, забор пунктиром, терраса и дорожка к калитке.
        if let site {
            let plot = site.plot
            let fence = [PlanPoint(x: plot.minX, y: plot.minY), PlanPoint(x: plot.maxX, y: plot.minY), PlanPoint(x: plot.maxX, y: plot.maxY), PlanPoint(x: plot.minX, y: plot.maxY)]
            cg.move(to: p(fence[0])); fence.dropFirst().forEach { cg.addLine(to: p($0)) }; cg.closePath()
            cg.setFillColor(UIColor.white.withAlphaComponent(0.06).cgColor); cg.fillPath()
            cg.move(to: p(fence[0])); fence.dropFirst().forEach { cg.addLine(to: p($0)) }; cg.closePath()
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.4).cgColor); cg.setLineWidth(1)
            cg.setLineDash(phase: 0, lengths: [4, 3]); cg.strokePath(); cg.setLineDash(phase: 0, lengths: [])
            cg.move(to: p(site.terrace[0])); site.terrace.dropFirst().forEach { cg.addLine(to: p($0)) }; cg.closePath()
            cg.setFillColor(Brand.markFill.withAlphaComponent(0.25).cgColor); cg.fillPath()
            let pathStart: PlanPoint = site.center + site.out * (WalkSite.wallThickness + site.terraceDepth)
            cg.move(to: p(pathStart)); cg.addLine(to: p(site.gate))
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.32).cgColor); cg.setLineWidth(2); cg.strokePath()
        }
        // Полы комнат; текущая — светлее.
        for (index, room) in map.rooms.enumerated() {
            let outline = room.plan.outline
            guard let first = outline.first else { continue }
            cg.move(to: p(first)); outline.dropFirst().forEach { cg.addLine(to: p($0)) }; cg.closePath()
            cg.setFillColor(UIColor.white.withAlphaComponent(index == current ? 0.16 : 0.07).cgColor); cg.fillPath()
        }
        // Стены, окна.
        cg.setLineCap(.round)
        for room in map.rooms {
            for (a, z) in WalkMap.solidParts(of: room.plan) {
                cg.move(to: p(a)); cg.addLine(to: p(z))
            }
        }
        cg.setStrokeColor(UIColor.white.withAlphaComponent(0.92).cgColor); cg.setLineWidth(line); cg.strokePath()
        for room in map.rooms { for w in room.plan.windows { cg.move(to: p(w.start)); cg.addLine(to: p(w.end)) } }
        cg.setStrokeColor(UIColor(red: 0.55, green: 0.85, blue: 1, alpha: 1).cgColor); cg.setLineWidth(line * 1.6); cg.strokePath()
        if labels {
            for room in map.rooms {
                let text = NSAttributedString(string: room.name, attributes: [.font: UIFont.systemFont(ofSize: max(8, rect.width * 0.035), weight: .semibold), .foregroundColor: UIColor.white.withAlphaComponent(0.75)])
                let size = text.size(), c = p(room.label)
                UIGraphicsPushContext(cg)
                text.draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2))
                UIGraphicsPopContext()
            }
        }
        // Точки съёмки 360° — жёлтые точки.
        if !points.isEmpty {
            let r = max(2, rect.width * 0.014)
            cg.setFillColor(Brand.markFill.cgColor)
            for q in points {
                let c = p(q)
                cg.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            }
        }
        // Цель шага маршрута — жёлтое кольцо.
        if let target {
            let c = p(target)
            let r = max(5, rect.width * 0.035)
            let gold = Brand.markFill
            cg.setStrokeColor(gold.cgColor); cg.setLineWidth(2)
            cg.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            cg.setFillColor(gold.cgColor); cg.fillEllipse(in: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4))
        }
        // Где стоим и куда смотрим.
        if let pose {
            let c = p(pose.point)
            let reach = CGFloat(2.2) * t.scale, half = 0.55
            let a1 = pose.yaw - half, a2 = pose.yaw + half
            cg.saveGState()
            cg.move(to: c)
            cg.addLine(to: CGPoint(x: c.x + CGFloat(cos(a1)) * reach, y: c.y + CGFloat(sin(a1)) * reach))
            cg.addArc(center: c, radius: reach, startAngle: CGFloat(a1), endAngle: CGFloat(a2), clockwise: false)
            cg.closePath(); cg.clip()
            let cone = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(red: 1, green: 0.78, blue: 0.3, alpha: 0.6).cgColor, UIColor(red: 1, green: 0.78, blue: 0.3, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
            cg.drawRadialGradient(cone, startCenter: c, startRadius: 0, endCenter: c, endRadius: reach, options: [])
            cg.restoreGState()
            let r = max(3.5, rect.width * 0.022)
            cg.setFillColor(UIColor(red: 1, green: 0.62, blue: 0.2, alpha: 0.35).cgColor); cg.fillEllipse(in: CGRect(x: c.x - r * 2, y: c.y - r * 2, width: r * 4, height: r * 4))
            cg.setFillColor(UIColor(red: 1, green: 0.66, blue: 0.22, alpha: 1).cgColor); cg.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            cg.setStrokeColor(UIColor.white.cgColor); cg.setLineWidth(1.2); cg.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }
        cg.restoreGState()
        cg.addPath(frame.cgPath); cg.setStrokeColor(UIColor.white.withAlphaComponent(0.25).cgColor); cg.setLineWidth(1); cg.strokePath()
    }
}

struct WalkMiniMapView: View {
    let map: WalkMap
    @ObservedObject var state: WalkPoseState
    var current: Int?
    var labels = false
    /// Участок: передан — на плане весь двор.
    var site: WalkSite? = nil
    /// Цель шага маршрута.
    var target: PlanPoint? = nil
    /// Точки съёмки 360° (в режиме 360°).
    var points: [PlanPoint] = []
    var body: some View {
        Canvas { context, size in
            context.withCGContext { cg in
                WalkMiniMap.draw(cg, rect: CGRect(origin: .zero, size: size), map: map, pose: state.pose, current: current, labels: labels, line: labels ? 2 : 1.3,
                                 site: site, target: target, points: points)
            }
        }
    }
}

// MARK: Экран

struct WalkSceneView: UIViewRepresentable {
    let model: WalkthroughModel
    let stage: WalkthroughStage
    var paused = false
    /// Палец ведёт взгляд (true) или отпустил (false) — экран приглушает кнопки, пока смотрят вокруг.
    var onLook: ((Bool) -> Void)? = nil

    @MainActor final class Coordinator: NSObject {
        let model: WalkthroughModel
        var onLook: ((Bool) -> Void)?
        var last = CGPoint.zero
        init(_ model: WalkthroughModel, onLook: ((Bool) -> Void)? = nil) { self.model = model; self.onLook = onLook }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            switch g.state {
            case .began: onLook?(true)
            case .ended, .cancelled, .failed: onLook?(false)
            default: break
            }
            if g.state == .began { last = .zero }
            model.look(dx: Double(t.x - last.x), dy: Double(t.y - last.y))
            last = t
        }
        /// Касание золотого кольца в режиме 360° — переход к той точке.
        @objc func tap(_ g: UITapGestureRecognizer) {
            // Идёт авто‑прогулка — любое касание её останавливает.
            if model.touring || model.tour360 { Haptics.tap(); model.stopTour(); return }
            guard let view = g.view as? SCNView else { return }
            guard model.in360 else {
                if let hit = WalkTouch.find(in: view, at: g.location(in: view)) { model.touch(hit) }
                return
            }
            let hits = view.hitTest(g.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue,
                                                                    .categoryBitMask: Live360Viewer.overlayBit])
            for hit in hits {
                if let index = Live360Viewer.hotspot(of: hit.node) {
                    Haptics.tap()
                    model.tapHotspot(index)
                    return
                }
            }
        }
        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard !model.in360, let view = g.view as? SCNView,
                  let hit = view.hitTest(g.location(in: view), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first else { return }
            Haptics.tap()
            model.go(to: PlanPoint(x: Double(hit.worldCoordinates.x), y: Double(hit.worldCoordinates.z)))
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(model, onLook: onLook) }
    func makeUIView(context: Context) -> SCNView {
        let view = WalkSCNView()
        view.stage = stage
        view.scene = stage.scene
        view.pointOfView = stage.camera
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.isPlaying = true
        view.backgroundColor = .black
        view.addGestureRecognizer(UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:))))
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        view.addGestureRecognizer(tap)
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        single.require(toFail: tap)
        view.addGestureRecognizer(single)
        view.watchQuality()
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) {
        view.isPlaying = !paused
        context.coordinator.onLook = onLook
    }
}

/// Вид прогулки, который подстраивает объектив сцены под свою форму (портрет / ландшафт, поворот экрана).
final class WalkSCNView: SCNView {
    weak var stage: WalkthroughStage?
    private var fitted = CGSize.zero
    private var quality: WalkQuality?

    /// Свечение ламп и тени в углах — у всех сразу; не успевает — картинка сама становится проще.
    func watchQuality() {
        guard let stage else { return }
        let watch = WalkQuality(stage)
        quality = watch
        delegate = watch
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != fitted, bounds.width > 1, bounds.height > 1 else { return }
        fitted = bounds.size
        stage?.fitLens(to: bounds.size)
    }
}

struct WalkJoystick: View {
    var tone: GlassTone = .light
    let onChange: (CGVector) -> Void
    @State private var knob = CGSize.zero
    private let radius: CGFloat = 52
    var body: some View {
        ZStack {
            Circle().fill(Color.clear).glassSurface(in: Circle(), tone: tone)
            Circle().strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1, dash: [3, 5])).padding(14)
            // Подпись внутри круга, под ручкой: раскладка не меняется, при движении ручки подпись гаснет.
            Text("Идти").font(.footnote.weight(.semibold)).foregroundStyle(tone == .light ? Theme.ink : Theme.onScene)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: 70, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 16)
                .opacity(knob == .zero ? 1 : 0)
                .accessibilityHidden(true)
            Circle().fill(Theme.accentGradient).frame(width: 50, height: 50)
                .overlay(Circle().strokeBorder(Theme.onScene.opacity(0.55), lineWidth: 1))
                .shadow(color: Theme.cardShadow, radius: 10, y: 4)
                .overlay(Image(systemName: "figure.walk").font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.onAccent)
                    .symbolEffect(.bounce, value: knob == .zero))
                .scaleEffect(knob == .zero ? 1 : 1.06)
                .offset(knob)
        }
        .frame(width: radius * 2 + 20, height: radius * 2 + 20)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                var d = v.translation
                let l = max(1, (d.width * d.width + d.height * d.height).squareRoot())
                if l > radius { d = CGSize(width: d.width / l * radius, height: d.height / l * radius) }
                knob = d
                onChange(CGVector(dx: d.width / radius, dy: d.height / radius))
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { knob = .zero }
                onChange(.zero)
            })
        .accessibilityLabel("Идти: потяните в нужную сторону")
    }
}

/// Подпись кнопки прогулки: обычно одной строкой и целиком, при крупном шрифте — до двух строк в доступной ширине.
private struct WalkPillText: ViewModifier {
    let wraps: Bool

    func body(content: Content) -> some View {
        if wraps {
            content.lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
        } else {
            content.lineLimit(1).fixedSize()
        }
    }
}

struct WalkthroughView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @StateObject private var model: WalkthroughModel
    let title: String
    @State private var bigMap = false
    /// «?» под крестиком — памятка прогулки (полноэкранный вид: кнопки «?» в навигационной панели здесь нет).
    @State private var showHelp = false
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Шрифт крупнее обычного: «Стоп» — своей строкой, подписи кнопок переносятся — два столбца не помещаются в ширину.
    private var bigText: Bool { typeSize > .large }
    @State private var exporting: Double?
    @State private var video: SharedFile?
    @State private var aiShot: UIImage?
    /// «Готово за 41 с» на экране ИИ‑кадра.
    @State private var aiShotTime: String?
    @State private var aiBusy = false
    @State private var note: String?
    /// Кнопки убраны целиком (не полупрозрачные: надписи поверх сцены иначе не прочесть): смотрят вокруг, кнопок не касались
    /// 3 с — окно, лестница и проём видны полностью. Отпустили — через секунду кнопки на месте.
    @State private var controlsAway = false
    @State private var controlsTouched = Date.distantPast
    @State private var lookingAround = false
    @State private var dimTask: Task<Void, Never>?
    @State private var photoTour: PhotoTourCover?
    /// Ход кино‑прогулки (опорные кадры ИИ, затем видео на iPhone).
    @State private var cineStatus: CineWalkPipeline.Status?
    @State private var cineCover: CineCover?
    /// Кино‑прогулка уже снята и лежит на iPhone — откроется сразу.
    @State private var cineReady = false
    /// Задачи съёмки — чтобы их можно было отменить кнопкой на экране ожидания.
    @State private var cineTask: Task<Void, Never>?
    @State private var exportTask: Task<Void, Never>?
    /// Следующий шаг после кино‑прогулки: смета дизайна комнаты.
    @State private var estimateNext = false
    @State private var estimateTarget: EstimateTarget?
    @StateObject private var cine = CineWalkMaker()
    /// Есть ли готовые кадры фотореалистичной прогулки и сколько ракурсов — для подписи на кнопке.
    @State private var tourInfo: (ready: Bool, count: Int)?
    @State private var live360Progress: (done: Int, total: Int)?
    /// Виды всех точек сняты: приложение можно свернуть, фото дорисуются без него (Core/FrameCourier.swift).
    @State private var prepared360 = false
    /// Номер задачи «Живой рендер 360°» — её ход крупно внизу прогулки.
    @State private var live360TaskID: String?
    /// Номера задач, что идут сейчас (плашка задач): рендер 360° и кино‑прогулка этого дома живут дольше экрана —
    /// открыли экран снова, пока они рисуются, — второй платный запуск не начинаем, а показываем ход того.
    @State private var runningTasks: Set<String> = []
    /// Лист перед оплатой: ролик, фото 360°, рендер этого вида.
    @State private var paying: WalkPaid?
    /// «Прогулка ссылкой» — для клиента, в браузере.
    @State private var linking = false
    /// «Гулять вместе»: лист приглашения.
    @State private var inviting = false
    /// «На месте»: дом поверх настоящих стен.
    @State private var bare: BareRoom?
    private struct BareRoom: Identifiable { let room: Int; var id: Int { room } }
    /// Цены и сроки (считаются по файлам на диске — не на каждом кадре прогулки): фото 360° комнат, улицы, ролик.
    @State private var prices: (rooms: WalkPrice, street: WalkPrice, film: WalkPrice) = (WalkPrice(), WalkPrice(), WalkPrice())
    /// «Виды прогулки» — три способа: что каждый даёт, цена и время, кнопка включить.
    @State private var showWays = false
    /// Вид, выбранный в листе «Виды прогулки»: включается после закрытия листа (вопрос с ценой — уже на экране).
    @State private var pendingWay: (() -> Void)? = nil
    /// Джойстиком уже ходили — подсказка «как ходить» над нижней полосой больше не нужна (на всех этажах и в следующий раз).
    @AppStorage("walk.joystickUsed") private var joystickUsed = false
    /// Для снимков экрана: сразу встать на остановку маршрута («walk-facade», «walk-yard»…).
    static var startStop: WalkStop?
    /// Студия просит открыть сразу кино‑прогулку (команда «.cineTour»): одноразовый флаг.
    static var startCine = false
    /// Для снимков экрана: открыть вечером («…-evening») — проверить контраст кнопок на тёмной сцене.
    static var startEvening = false
    /// Для снимков экрана: сразу с красками стены («walk-apartment-paint»).
    static var startPainting = false
    /// Кадры поверх прогулки; `notice` — пояснение над кадрами (видео не собралось — что это и что дальше).
    struct PhotoTourCover: Identifiable { let id = UUID(); let frames: [PhotoTourFrame]; var notice: String? = nil }
    struct CineCover: Identifiable { let id = UUID(); let video: URL; let track: CineTrack?; let frames: [PhotoTourFrame] }
    struct EstimateTarget: Identifiable { let id = UUID(); let plan: FloorPlan; let proposal: DesignProposal }

    /// Для «Открыть» с плашки задач: тот же экран прогулки (готовый тур и 360° подхватываются из сохранённого).
    private let reopenBodies: [WallBody]?

    /// `setting` — тип объекта и этаж (nil — пример «Дом в соснах» как дом, иначе активный объект);
    /// `startAtWindow` — открыть сразу у окна (квартира, «Вид из окна» в студии).
    init(map: WalkMap, bodies: [WallBody]?, title: String, setting: ObjectSetting? = nil, startAtWindow: Bool = false) {
        _model = StateObject(wrappedValue: {
            let model = WalkthroughModel(map: map, bodies: bodies, setting: setting)
            model.startAtWindow = startAtWindow
            return model
        }())
        self.title = title
        reopenBodies = bodies
        floors = nil
    }

    /// Этаж дома: модель этажа живёт в `WalkHouseSession` (вернулись на этаж — сцена уже построена).
    init(model: WalkthroughModel, title: String, floors: WalkFloorSwitch?) {
        _model = StateObject(wrappedValue: model)
        self.title = title
        reopenBodies = model.bodies
        self.floors = floors
    }

    /// Кнопки этажей справа сверху (дом в несколько этажей); nil — один этаж.
    private let floors: WalkFloorSwitch?

    /// Номера задач рендера 360° этого дома (комнаты и улица — один запас и одни точки кольца).
    private var live360IDs: [String] { ["live360-" + model.lookKey, "street360-" + model.lookKey] }

    /// Прогулка по примеру «Дом в соснах», а не по своему дому: платные рендеры нарисуют пример.
    private var isDemo: Bool { model.map.rooms.contains { $0.plan.apartmentID == DemoVilla.apartmentID } }

    /// Идущий рендер 360° этого дома — запущенный здесь или в прошлом открытии экрана; nil — не идёт.
    private var running360ID: String? {
        if live360Progress != nil, let live360TaskID { return live360TaskID }
        return live360IDs.first { runningTasks.contains($0) }
    }

    /// Идущая съёмка кино‑прогулки этой карты (здесь или в прошлом открытии экрана); nil — не идёт.
    private var runningCineID: String? {
        let id = "walk-" + model.tourKey
        return runningTasks.contains(id) ? id : nil
    }

    /// Плашка задач изменилась: задача, запущенная в прошлом открытии экрана, закончилась — подхватить её результат.
    private func tasksChanged(_ ids: Set<String>) {
        let ended = runningTasks.subtracting(ids)
        runningTasks = ids
        guard !ended.isEmpty, model.stage != nil else { return }
        if live360Progress == nil, live360IDs.contains(where: { ended.contains($0) }) {
            Task {
                await model.load360()
                refreshPrices()
            }
        }
        if cineStatus == nil, ended.contains("walk-" + model.tourKey) {
            let key = model.tourKey
            tourInfo = (PhotoTourStore.exists(key), PhotoTourStore.poses(model.map).count)
            cineReady = CineWalkStore.ready(key)
            refreshPrices()
        }
    }

    /// Вернуться к этой прогулке с плашки задач (экран свернули, задача дорисовалась).
    private var reopen: @MainActor () -> Void {
        let map = model.map, bodies = model.bodies, level = model.level, house = model.house?.with(map, on: level), title = title
        return { TaskCenter.shared.presented = .walk(map: map, bodies: bodies, house: house, level: level, title: title) }
    }

    var body: some View {
        ZStack {
            Theme.scene.ignoresSafeArea()
            if let stage = model.stage {
                WalkSceneView(model: model, stage: stage, paused: model.paused, onLook: { lookChanged($0) }).ignoresSafeArea()
            } else {
                VStack(spacing: 14) {
                    ProgressView().tint(Theme.onScene)
                    Text("Строим 3D: стены, свет, мебель…").font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.8))
                }
                // Пока строится — тоже можно выйти: большой дом на старом iPhone строится долго, а смахнуть экран нельзя.
                CircleGlassButton("xmark", label: "Закрыть") { model.stop(); dismiss() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.horizontal, 16).padding(.top, 8)
            }
            Theme.scene.opacity(model.dark).ignoresSafeArea().allowsHitTesting(false)
            // Кнопки поверх сцены растут до xxxLarge: крупнее они не помещаются на маленьком экране.
            if model.stage != nil { hud.dynamicTypeSize(...DynamicTypeSize.xxxLarge) }
            if let exporting { exportOverlay(exporting) }
            if let cineStatus { photoTourOverlay(cineStatus) }
            if let progress = cine.progress {
                CineWalkProgressOverlay(progress: progress, stage: cine.stage, onCancel: { cancelCine() })
            }
        }
        .statusBarHidden()
        .onAppear { ReelDirector.shared.walk = model }
        .onReceive(StudioReel.bus) { word in if word == "walk-look" { lookChanged(true) } }
        // Голос, ссылка и уведомление не закроют прогулку посреди записи: ролик снимается минуты.
        .holdsScreen(exporting != nil)
        .task {
            PhotoTourStore.adoptLegacy(model.map)
            let key = PhotoTourStore.key(model.map)
            tourInfo = (PhotoTourStore.exists(key), PhotoTourStore.poses(model.map).count)
            cineReady = CineWalkStore.ready(key)
            // Прогулка открывается сразу с джойстиком; видеоролик снимается отдельно — кнопкой «Видеоролик прогулки».
            await model.build()
            // Закрыли на экране сборки — поверх ушедшего экрана ничего не открываем (кино, остановку маршрута), просьбы гасим.
            if Task.isCancelled {
                Self.startStop = nil
                Self.startCine = false
                Self.startEvening = false
                StudioWalkWish.ways = false
                return
            }
            // Сцена прогулки — для 4K и пересъёмки видео кино‑прогулки по точной геометрии.
            CineWalkPipeline.liveStage = model.stage
            // Открыли у окна («Вид из окна») или на остановке маршрута — там и остаёмся, 360° не перехватывает вход.
            await model.load360(autoEnter: !model.startAtWindow && Self.startStop == nil)
            refreshPrices()
            if let stop = Self.startStop {
                Self.startStop = nil
                // Сразу на остановке — и маршрут с неё же (иначе карточка звала «к входной двери», стоя у фасада).
                model.jump(to: stop, advancingGuide: true)
            }
            if Self.startCine {
                Self.startCine = false
                openCine()
            }
            if Self.startEvening {
                Self.startEvening = false
                model.evening = true
            }
            if Self.startPainting {
                Self.startPainting = false
                model.stopTour()
                model.painting = WalkPainting(room: model.map.room(at: model.poseState.pose.point) ?? 0)
            }
            // «Фото 360°» из студии: сразу виды прогулки с ценой, а не просто комната.
            if StudioWalkWish.takeWays() { showWays = true }
        }
        .onDisappear {
            exportTask?.cancel()
            model.close()
            if let stage = model.stage, CineWalkPipeline.liveStage === stage { CineWalkPipeline.liveStage = nil }
        }
        // Фото 360° уже на экране; пока смотрят 3D, о готовом скажет плашка (запустили отсюда — оно откроется само).
        .showsResult(model.in360 ? ResultAddress(.walk, id: model.lookKey) : nil)
        .onReceive(TaskCenter.shared.$items.map { items in Set(items.lazy.filter { !$0.finished }.map(\.id)) }.removeDuplicates()) { tasksChanged($0) }
        // Открыт лист с ценой, а прайс только пришёл (или пополнили баланс) — цена на нём та же, что у сервера.
        .onReceive(BillingCenter.shared.$me.dropFirst().receive(on: RunLoop.main)) { _ in if paying != nil || showWays { refreshPrices() } }
        .sheet(item: $video) { file in ActivityShareSheet(items: [file.url]) }
        .fullScreenCover(isPresented: Binding(get: { aiShot != nil }, set: { if !$0 { aiShot = nil } })) {
            if let aiShot { RenderResultView(image: aiShot, title: title, done: aiShotTime) }
        }
        .sheet(isPresented: $linking) {
            WalkLinkSheet(source: .place(model.map, bodies: model.bodies, setting: model.setting), title: title)
        }
        .sheet(isPresented: $inviting) {
            WalkTogetherSheet(invite: { invitation() }) { company in model.company = company }
        }
        .fullScreenCover(item: $bare, onDismiss: { model.resume() }) { item in
            if let stage = model.stage { WalkBareView(stage: stage, room: item.room, title: title) }
        }
        .sheet(item: $paying) { kind in
            WalkPaySheet(kind: kind, price: price(of: kind), withStreet: model.site != nil && !prices.street.ready, demo: isDemo) { pay(kind) }
        }
        .sheet(isPresented: $showHelp) { FeatureIntroSheet(intro: .walkthrough) }
        .fullScreenCover(item: $photoTour) { cover in
            PhotoTourScreen(frames: cover.frames, map: model.map, title: title)
                .overlay(alignment: .topTrailing) {
                    if let notice = cover.notice { PhotoTourNoticeBar(text: notice) }
                }
        }
        .fullScreenCover(item: $cineCover, onDismiss: { openEstimateIfAsked() }) { cover in
            CineWalkScreen(video: cover.video, track: cover.track, map: model.map, frames: cover.frames, title: title,
                           key: PhotoTourStore.key(model.map), onNext: nextAfterCine)
        }
        .sheet(item: $estimateTarget) { target in
            NavigationStack { MarketEstimateView(plan: target.plan, proposal: target.proposal) }
                .environmentObject(store)
        }
    }

    private func price(of kind: WalkPaid) -> WalkPrice {
        switch kind {
        case .film: prices.film
        case .rooms: prices.rooms
        case .street: prices.street
        case .shot: WalkPrice.of(1, count: 1, minutes: 1)
        }
    }

    /// «Сделать» в листе перед оплатой.
    private func pay(_ kind: WalkPaid) {
        switch kind {
        case .film: film(prices.film)
        case .rooms: paid(.photo360, prices.rooms) { await makeLive360() }
        case .street: paid(.photo360, prices.street) { await makeLive360(streetOnly: true) }
        case .shot: paid(.render, price(of: .shot)) { await makeAIShot() }
        }
    }

    /// Платная работа — от имени запуска с ценой с кнопки: кадр дороже сервер не спишет, а спросит; в «На что ушли кредиты» —
    /// что делали и где.
    @discardableResult
    private func paid(_ work: AIWork, _ price: WalkPrice, _ job: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let launch = price.launch(work, place: aiPlace)
        return Task { @MainActor in
            await launch.run { await job() }
            // Остаток — и новая цена, если она выросла.
            await BillingCenter.shared.refreshBalance()
            refreshPrices()
        }
    }

    private func film(_ price: WalkPrice) { cineTask = paid(.walkVideo, price) { await makePhotoTour() } }

    /// Где делали: одна комната — она сама, дом и квартира — объект. Пример — без адреса.
    private var aiPlace: AIPlace {
        guard !isDemo else { return AIPlace(title: title) }
        let rooms = model.map.rooms
        return AIPlace(title: title, planID: rooms.count == 1 ? rooms.first?.plan.id : nil, objectID: store.activeProjectID)
    }

    /// «Займёт около N мин» у фото 360°: точки по 2–3 сразу быстрым движком, не быстрее темпа сервера (`RenderSpeed.seconds360`).
    private func minutes360(streetOnly: Bool) -> Int {
        RenderSpeed.minutes(RenderSpeed.seconds360(points: count360(streetOnly: streetOnly), fast: store.renderFast,
                                                   lanes: RenderSpeed.pointsInFlight(availableMemory: Live360V2.availableMemory()),
                                                   pace: store.renderPace))
    }

    /// Кино‑прогулка: готовое видео — сразу смотреть; есть только кадры — iPhone снимает видео (бесплатно);
    /// кадров нет — сначала вопрос с ценой, затем кадры и видео.
    private func openCine() {
        let key = PhotoTourStore.key(model.map)
        guard let frames = PhotoTourStore.load(key) else {
            refreshPrices()
            if AssistantBus.shared.askPaid(.cineTour, credits: filmCredits, start: { film(prices.film) }) { return }
            paying = .film
            return
        }
        if CineWalkStore.ready(key), let ready = CineWalkStore.video(key) {
            model.stopTour()
            cineCover = CineCover(video: ready, track: CineWalkStore.track(key), frames: frames)
            return
        }
        cineTask = Task { await makeCine(frames: frames) }
    }

    /// Цена ролика числом — для вопроса голосом: 0 — бесплатно или из пакета, nil — ещё не пришла.
    private var filmCredits: Int? {
        switch prices.film.pay {
        case .credits(let n, _): n
        case .free, .pack: 0
        default: nil
        }
    }

    /// Пояснение над кадрами, когда видео не собралось: человек заплатил за ролик и видит кадры без движения камеры.
    static let framesNotice = "Видео собрать не получилось — это его кадры. Закройте и нажмите «Видеоролик прогулки» ещё раз: соберём бесплатно, кадры уже оплачены."

    /// «Отмена» на экране съёмки: кадры остаются, видео можно снять позже.
    private func cancelCine() {
        cine.cancel()
        cineTask?.cancel()
        cineTask = nil
        note = "Съёмка остановлена. Кадры сохранены — нажмите «Видеоролик прогулки» ещё раз (кнопка «Фото и видео»): соберём видео бесплатно.".tr
    }

    /// Кадры → iPhone снимает кино‑прогулку; не вышло — показываем хотя бы кадры.
    private func makeCine(frames: [PhotoTourFrame]) async {
        model.stopTour()
        do {
            let result = try await cine.make(key: PhotoTourStore.key(model.map), frames: frames, map: model.map, title: title)
            store.registerMeaningfulAction()
            cineReady = true
            refreshPrices()
            cineCover = CineCover(video: result.video, track: result.track, frames: result.frames)
        } catch is CancellationError {
            // Отменили сами — подсказка уже на экране.
        } catch {
            note = error.localizedDescription
            HelperCenter.shared.noted(error, action: "Видеоролик прогулки")
            photoTour = PhotoTourCover(frames: frames, notice: Self.framesNotice)
        }
    }

    /// Комната, по дизайну которой считать смету: где стоим, иначе первая с дизайном.
    private var estimateSource: EstimateTarget? {
        var order: [Int] = []
        if let room = model.room { order.append(room) }
        order.append(contentsOf: model.map.rooms.indices)
        for index in order where model.map.rooms.indices.contains(index) {
            let plan = model.map.rooms[index].plan
            if let proposal = plan.chosenProposal { return EstimateTarget(plan: plan, proposal: proposal) }
        }
        return nil
    }

    /// Кнопка «Цена этого дизайна» в кино‑прогулке — только когда есть дизайн, по которому считать.
    private var nextAfterCine: (() -> Void)? {
        guard estimateSource != nil else { return nil }
        return { estimateNext = true }
    }

    /// Кино‑прогулка закрылась: если просили смету — открыть её.
    private func openEstimateIfAsked() {
        guard estimateNext else { return }
        estimateNext = false
        estimateTarget = estimateSource
    }

    /// Кино‑прогулка: опорные кадры на пути тура (эскиз из точного 3D → ИИ с проверкой геометрии, по 4 одновременно,
    /// каждый готовый сразу сохраняется — при повторе дорисовываются только недостающие), затем iPhone снимает видео
    /// проекцией кадров на 3D. Видео не вышло — показываем фото‑тур из тех же кадров.
    private func makePhotoTour() async {
        guard model.stage != nil, cineStatus == nil else { return }
        let key = model.tourKey
        let liveID = "walk-\(key)"
        // Съёмка этой карты уже идёт (экран закрыли и открыли снова) — второй запуск оплатил бы те же кадры ещё раз.
        guard !TaskCenter.shared.running.contains(where: { $0.id == liveID }) else {
            note = "Видеоролик прогулки уже снимается — ход на плашке задач."
            return
        }
        // Кадры и видео снимаются обычной 3D‑камерой прогулки.
        if model.in360 { model.leave360() }
        model.stopTour()
        note = nil
        let total = max(1, CineWalkPipeline.keyframes(for: model.map).count)
        cineStatus = CineWalkPipeline.Status(done: 0, total: total, title: "")
        ScreenAwake.hold("walkthrough")
        defer { cineStatus = nil; ScreenAwake.release("walkthrough") }
        LiveProgress.shared.start(liveID, kind: "walk", title: "Видеоролик прогулки".tr, symbol: "sparkles",
                                  stage: String(format: "Готово кадров: %lld из %lld".tr, 0, total), steps: [], place: title,
                                  expected: RenderSpeed.walkSeconds(frames: total, fast: store.renderFast, lanes: CineWalkPipeline.inFlight,
                                                                    pace: store.renderPace), open: reopen)
        let started = Date()
        var lastUpdate = Date.distantPast
        // Съёмка видео — своя часть задачи: оставшееся время считается по её ходу, а не по общему (иначе на съёмке
        // «осталось» растёт: доля стоит на 0,9, а прошедшее время идёт).
        var filmStarted: Date?
        do {
            let result = try await CineWalkPipeline.run(model: model, key: key, title: title, store: store) { status in
                cineStatus = status
                guard Date().timeIntervalSince(lastUpdate) > 1 || status.done == status.total else { return }
                lastUpdate = Date()
                let progress = Double(status.done) / Double(max(1, status.total))
                let filming = status.filming
                let text = filming ? status.title + " · \(Int(progress * 100)) %"
                    : String(format: "Готово кадров: %lld из %lld".tr, status.done, status.total) + (status.title.isEmpty ? "" : " · " + status.title)
                let remaining: Double
                if filming {
                    let since = filmStarted ?? Date()
                    filmStarted = since
                    remaining = LiveProgress.remaining(startedAt: since, progress: progress, fallback: 60)
                } else {
                    remaining = LiveProgress.remaining(startedAt: started, progress: progress * 0.9, fallback: 120)
                }
                LiveProgress.shared.update(liveID, stage: text, progress: filming ? 0.9 + progress * 0.1 : progress * 0.9, step: filming ? nil : status.done,
                                           remaining: remaining)
            }
            store.registerMeaningfulAction()
            tourInfo = (true, result.frames.count)
            refreshPrices()
            Haptics.success()
            if let video = result.video {
                cineReady = true
                LiveProgress.shared.finish(liveID, stage: "Видеоролик прогулки готов".tr, action: "Смотреть".tr)
                cineCover = CineCover(video: video, track: result.track, frames: result.frames)
            } else {
                LiveProgress.shared.finish(liveID, stage: "Кадры готовы — видео снимем в следующий раз".tr, action: "Открыть".tr)
                note = "Кадры видеоролика сохранены, видео не получилось — нажмите «Видеоролик прогулки» ещё раз (кнопка «Фото и видео»): соберём его бесплатно.".tr
                if !result.frames.isEmpty { photoTour = PhotoTourCover(frames: result.frames, notice: Self.framesNotice) }
            }
        } catch is CancellationError {
            LiveProgress.shared.finish(liveID, stage: "Съёмка остановлена".tr, failed: true)
            note = "Съёмка остановлена. Готовые кадры сохранены — при повторе дорисуем только недостающие."
            refreshPrices()
        } catch {
            note = error.localizedDescription
            LiveProgress.shared.finish(liveID, stage: error.localizedDescription, failed: true, action: "Открыть".tr)
            HelperCenter.shared.noted(error, action: "Видеоролик прогулки")
            refreshPrices()
        }
    }

    private func photoTourOverlay(_ status: CineWalkPipeline.Status) -> some View {
        let filming = status.filming
        let progress = Double(status.done) / Double(max(1, status.total))
        return Group {
            if filming {
                CineWalkProgressOverlay(progress: progress, stage: status.title, onCancel: { cancelCine() })
            } else {
                AIWaitCard(.walkVideo, stage: String(format: "Рисуем кадры видеоролика: %lld из %lld".tr, status.done, status.total),
                           progress: status.done > 0 ? progress : nil, app: FrameWait.film.now(prepared: status.prepared),
                           onHide: { dismiss() }, onCancel: { cancelCine() })
                    .overScene()
            }
        }
    }

    // MARK: Интерфейс поверх 3D

    private var hud: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { bigMap = true } } label: {
                    WalkMiniMapView(map: model.map, state: model.poseState, current: model.room,
                                    site: model.outside ? model.site : nil, target: model.guideOn && !model.in360 ? model.goalPoint : nil,
                                    points: model.in360 ? model.points360 : [])
                        .frame(width: 132, height: 132 * min(1.2, max(0.55, mapAspect)))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        // Значок в углу — видно, что мини‑план нажимается и открывает большой план.
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                                .frame(width: 26, height: 26).glassSurface(in: Circle())
                                .padding(4)
                        }
                        .padding(5)
                        .glassCard(radius: 19)
                        // Пример «Дом в соснах»: платные рендеры нарисуют его, а не ваш дом.
                        .overlay(alignment: .bottom) { if isDemo { DemoBadge().fixedSize().alignmentGuide(.bottom) { $0[.top] - 6 } } }
                }
                .buttonStyle(PremiumCardPressStyle())
                .accessibilityLabel("План: нажмите, чтобы открыть и перейти в любую точку")
                Spacer()
                if model.site != nil, !model.guideOn, !model.in360 {
                    Button {
                        Haptics.tap()
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                            if model.goal == nil { model.restartGuide() } else { model.guideOn = true }
                        }
                    } label: {
                        Label("Маршрут", systemImage: "signpost.right.fill").font(.subheadline.weight(.semibold)).foregroundStyle(model.hudInk)
                            .padding(.horizontal, 13).frame(minHeight: 44).glassSurface(in: MaketPlate(), tone: glassTone)
                    }
                    .buttonStyle(PremiumPressStyle())
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
                VStack(spacing: 10) {
                    CircleGlassButton("xmark", label: "Закрыть", tone: glassTone) { model.company?.leave(); model.stop(); dismiss() }
                    CircleGlassButton("questionmark", label: "Как пользоваться", tone: glassTone) { showHelp = true }
                    // Место шара Ники: сам он — в своём окне.
                    NikaOrbSlot(size: 48)
                    if let floors { WalkFloorPanel(floors: floors, tone: glassTone) }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8)
            // Ника стала плашкой — встаёт под верхним рядом, остальное опускается под неё.
            NikaRoom().padding(.horizontal, 12)
            if let company = model.company {
                WalkCompanyBar(company: company, tone: glassTone) { company.leave(); withAnimation { model.company = nil } }
                    .padding(.horizontal, 16).padding(.top, 10)
            }
            // Подсказчик: авто‑прогулка идёт — как взять управление; дальше — маршрут «изнутри — наружу» по шагам.
            if model.tour360 {
                Label("Авто‑прогулка. Коснитесь экрана — и смотрите сами.", systemImage: "play.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .glassSurface(in: MaketPlate(), tone: glassTone)
                    .padding(.top, 10).padding(.horizontal, 16)
                    .transition(.opacity)
            } else if model.legacy360, model.in360 {
                // Старый рендер: показ без переходов по глубине — предложить точный.
                Button { Haptics.tap(); refreshPrices(); paying = .rooms } label: {
                    VStack(spacing: 2) {
                        Label("Обновить фото 360° — будет точнее", systemImage: "arrow.triangle.2.circlepath").font(.subheadline.weight(.semibold))
                        Text(verbatim: prices.rooms.line).font(.headline)
                    }
                    .foregroundStyle(Theme.onAccent).padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Theme.accentGradient, in: MaketPlate())
                }
                .buttonStyle(PremiumPressStyle())
                .padding(.top, 10).padding(.horizontal, 16)
                .disabled(running360ID != nil)
            } else if model.touring {
                Label("Авто‑прогулка. Коснитесь экрана — и идите сами.", systemImage: "play.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(model.hudInk)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .glassSurface(in: MaketPlate(), tone: glassTone)
                    .padding(.top, 10).padding(.horizontal, 16)
                    .transition(.opacity)
            } else if model.site != nil, model.guideOn, !model.in360 {
                WalkCoachCard(model: model)
                    .padding(.horizontal, 16).padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if let caption = model.caption {
                Text(caption).font(.system(.headline, design: .default, weight: .semibold)).foregroundStyle(model.hudInk)
                    .padding(.horizontal, 16).padding(.vertical, 9).glassSurface(in: MaketPlate(), tone: glassTone)
                    .padding(.top, 10)
                    // Без съезда сверху: подпись проезжала под подсказкой над ней.
                    .transition(.opacity)
            }
            if !model.in360, model.after, let room = model.room, model.map.rooms.indices.contains(room), model.map.rooms[room].plan.proposals.isEmpty, model.stage?.hasDesign == true {
                VStack(spacing: 10) {
                    Text("У этой комнаты ещё нет дизайна — она показана как есть.").font(.subheadline.weight(.semibold))
                        .foregroundStyle(model.hudInk).multilineTextAlignment(.center)
                    Button("Сделать дизайн") { Haptics.tap(); makeDesign(room) }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
                .padding(12).glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous), tone: glassTone)
                .padding(.top, 10).padding(.horizontal, 24)
            }
            Spacer()
            if let note { noteBar(note) }
            if let id = running360ID {
                // Ход рендера — крупно внизу: проценты, сколько идёт и сколько осталось; гулять можно, пока рисуется
                // (и когда рендер запущен в прошлом открытии экрана).
                TaskProgressBar(id: id).padding(.horizontal, 16).padding(.bottom, 8)
                if live360Progress != nil {
                    Text(FrameWait.photo360.now(prepared: prepared360).tr).font(.subheadline.weight(.semibold)).foregroundStyle(model.hudInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14).padding(.vertical, 9).glassSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous), tone: glassTone)
                        .padding(.horizontal, 16).padding(.bottom, 8)
                }
            } else if cineStatus == nil, cine.progress == nil, let id = runningCineID {
                TaskProgressBar(id: id).padding(.horizontal, 16).padding(.bottom, 8)
            }
            if let painting = model.painting { WalkPaintStrip(model: model, painting: painting).transition(.move(edge: .bottom).combined(with: .opacity)) } else {
            VStack(alignment: .leading, spacing: 10) {
                if bigText, !controlsAway { tourPill.transition(.opacity) }
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        if !bigText, !controlsAway { tourPill.transition(.opacity) }
                        WalkJoystick(tone: glassTone) { vector in
                            model.stick = vector
                            lookChanged(vector != .zero)
                            if vector != .zero, !joystickUsed { joystickUsed = true }
                        }
                    }
                    Spacer()
                    viewControls
                        .opacity(controlsAway ? 0 : 1).allowsHitTesting(!controlsAway)
                        .simultaneousGesture(TapGesture().onEnded { controlsTouchedNow() })
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 10)
            bottomBar
                .opacity(controlsAway ? 0 : 1).allowsHitTesting(!controlsAway)
                .simultaneousGesture(TapGesture().onEnded { controlsTouchedNow() })
            }
        }
        .animation(.easeInOut(duration: 0.3), value: model.touring)
        .animation(.easeInOut(duration: 0.3), value: model.guideOn)
        .animation(.easeInOut(duration: 0.3), value: model.in360)
        .overlay {
            if bigMap { bigPlan }
        }
    }

    /// Сообщение над джойстиком — с крестиком: прочитали — убрали, вид не закрыт.
    private func noteBar(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text.tr).font(.subheadline.weight(.medium)).foregroundStyle(model.hudInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button { Haptics.tap(); withAnimation { note = nil } } label: {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(model.hudInkSecondary)
                    .frame(width: 22, height: 22)
                    .tapArea(12)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Закрыть")
        }
        .padding(12).glassCard(radius: 16, tone: glassTone).padding(.horizontal, 16).padding(.bottom, 8)
    }

    /// Смотрят вокруг или отпустили: кнопки внизу убираются (если их не касались 3 с) и возвращаются; с VoiceOver — всегда на месте.
    private func lookChanged(_ active: Bool) {
        guard active != lookingAround, !UIAccessibility.isVoiceOverRunning else { return }
        lookingAround = active
        dimTask?.cancel()
        if active {
            // Короткое касание не мигает кнопками; недавно нажимали кнопку — ждём, пока пройдут 3 с.
            let wait = max(0.6, 3 - Date().timeIntervalSince(controlsTouched))
            dimTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard !Task.isCancelled, lookingAround else { return }
                withAnimation(.easeInOut(duration: 0.35)) { controlsAway = true }
            }
        } else {
            dimTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: StudioReel.nap(1_200_000_000))
                guard !Task.isCancelled, !lookingAround else { return }
                withAnimation(.easeInOut(duration: 0.35)) { controlsAway = false }
            }
        }
    }

    /// Коснулись кнопок: 3 с они никуда не денутся.
    private func controlsTouchedNow() {
        controlsTouched = Date()
        dimTask?.cancel()
        if controlsAway { withAnimation(.easeOut(duration: 0.2)) { controlsAway = false } }
    }

    /// Нижняя строка: подсказка 360°, быстрые переходы дома, окна квартиры или подсказка управления.
    @ViewBuilder private var bottomBar: some View {
        if model.in360 {
            Text("Ведите пальцем — смотреть, джойстик — идти")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16).padding(.bottom, 6)
        } else if model.site != nil {
            VStack(spacing: 6) {
                controlsHint
                WalkStopsBar(model: model)
            }
            .padding(.bottom, 10)
        } else if !model.windowSpots.isEmpty {
            // Квартира: вместо «выйти на улицу» — к окнам и на балкон.
            VStack(spacing: 6) {
                controlsHint
                WindowStopsBar(model: model)
            }
            .padding(.bottom, 10)
        } else {
            Text("Коснитесь пола — пойдём туда, двери — в другую комнату, стены — перекрасить её.")
                .font(.subheadline.weight(.semibold)).foregroundStyle(model.hudInk).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous), tone: glassTone)
                .padding(.horizontal, 16).padding(.bottom, 6)
        }
    }

    /// Как ходить и смотреть — над полосой переходов дома и окон квартиры, пока джойстиком ни разу не ходили
    /// (общая подсказка управления в этих вариантах экрана не показывается).
    @ViewBuilder private var controlsHint: some View {
        if !joystickUsed, !model.touring, !model.tour360 {
            Text("Коснитесь пола — пойдём туда, двери — в другую комнату, стены — перекрасить её.")
                .font(.subheadline.weight(.semibold)).foregroundStyle(model.hudInk).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous), tone: glassTone)
                .padding(.horizontal, 16)
                .transition(.opacity)
        }
    }

    /// Лист «Виды прогулки»: чем отличаются, цены, день и вечер, и кнопки, которые включают вид (после закрытия листа).
    private var waysSheet: some View {
        WalkWaysSheet(rooms: prices.rooms, street: model.site != nil ? prices.street : nil, film: prices.film,
                      in360: model.in360, has360: model.has360, busy360: running360ID != nil,
                      filmBusy: cineStatus != nil || cine.running || runningCineID != nil,
                      evening: Binding(get: { model.evening }, set: { value in withAnimation { model.evening = value } }),
                      onModel: { pendingWay = { withAnimation { model.set360(false) } } },
                      onOpen360: { pendingWay = { withAnimation { model.set360(true) } } },
                      onRooms360: { pendingWay = { openRooms360() } },
                      onStreet360: { pendingWay = { openStreet360() } },
                      onVideo: { pendingWay = { openCine() } },
                      gaze: Binding(get: { model.gazeOn }, set: { model.gazeOn = $0 }),
                      onBare: isDemo || model.map.rooms.isEmpty ? nil : { pendingWay = { openBare() } },
                      onTogether: model.company == nil ? { pendingWay = { model.stopTour(); inviting = true } } : nil)
    }

    /// Фото 360° комнат из листа: стоим на улице — сначала в дом, затем лист с ценой.
    private func openRooms360() {
        if model.outside, model.site != nil { model.travel(to: .inside) }
        refreshPrices()
        paying = .rooms
    }

    /// Фото 360° улицы из листа: выходим к фасаду (там это фото и рисуется), затем лист с ценой.
    private func openStreet360() {
        if !model.outside { model.travel(to: .facade) }
        refreshPrices()
        paying = .street
    }

    /// Дом поверх настоящих стен — с комнаты, где сейчас стоим.
    private func openBare() {
        model.halt()
        model.painting = nil
        model.after = true
        model.paused = true
        bare = BareRoom(room: model.map.room(at: model.poseState.pose.point) ?? model.room ?? 0)
    }

    /// Дом для гостей: все этажи, как они сейчас показаны.
    private func invitation() -> WalkInvite {
        var floors = model.house.map { house in house.floors.map { (level: $0.level, map: $0.map) } } ?? [(level: model.level, map: model.map)]
        // Этот этаж — с отделкой, которую поменяли прямо в прогулке.
        if let index = floors.firstIndex(where: { $0.level == model.level }) { floors[index].map = model.map }
        return WalkInvite.pack(floors, title: title, level: model.level, house: model.setting.kind.hasExterior)
    }

    /// Комната без дизайна — на её шаг «Дизайн»: прогулка закроется сама.
    private func makeDesign(_ room: Int) {
        let plan = model.map.rooms[room].plan.id
        model.stop()
        open(.room(plan, .design))
    }

    /// Справа внизу только три дела: какой вид, как было и как станет, снять.
    private var viewControls: some View {
        VStack(alignment: .trailing, spacing: 10) {
            pill("Виды прогулки", icon: "square.grid.2x2") { refreshPrices(); showWays = true }
                .sheet(isPresented: $showWays, onDismiss: {
                    let action = pendingWay
                    pendingWay = nil
                    action?()
                }) { waysSheet }
            // Переключатель показывает оба варианта и выбранный — не надо гадать, это состояние или действие.
            if model.stage?.hasDesign == true, !model.outside, !model.in360 {
                segmented("Сейчас", "С дизайном", icons: ("cube", "sparkles"), right: model.after) { model.after = $0 }
            }
            shootMenu
        }
    }

    /// «Фото и видео»: платное (рисует ИИ) и бесплатное (считает iPhone) — разными разделами, цена или «бесплатно» видны
    /// в названии раздела и пункта.
    private var shootMenu: some View {
        Menu {
            Section("Показать близким — бесплатно") {
                if model.company == nil {
                    Button { model.stopTour(); inviting = true } label: { Label("Гулять вместе, каждый со своего телефона", systemImage: "person.2") }
                }
                Button { model.stopTour(); linking = true } label: { Label("Отправить ссылкой — откроется в браузере, 60 дней", systemImage: "link") }
            }
            Section("Рисует ИИ — как на фото") {
                Button { refreshPrices(); openCine() } label: { Label("Видеоролик прогулки".tr + " · " + prices.film.line, systemImage: "film") }
                    .disabled(cineStatus != nil || cine.running || runningCineID != nil)
                Button { paying = .shot } label: { Label(shotTitle, systemImage: "camera") }
            }
            Section("Фото этого вида — бесплатно") {
                Button { photo4K(vertical: false) } label: { Label("Фото горизонтальное, 4K", systemImage: "photo") }
                Button { photo4K(vertical: true) } label: { Label("Фото вертикальное, 4K", systemImage: "photo.artframe") }
            }
            Section("Запись прогулки в 3D — бесплатно") {
                Button { startExport(vertical: false, uhd: true) } label: {
                    Label { Text("Горизонтальное видео 4K"); Text("для YouTube и объявления") } icon: { Image(systemName: "4k.tv") }
                }
                Button { startExport(vertical: true, uhd: true) } label: {
                    Label { Text("Вертикальное видео 4K"); Text("для Reels, Stories, TikTok") } icon: { Image(systemName: "rectangle.portrait") }
                }
                Button { startExport(vertical: true, uhd: false) } label: {
                    Label { Text("Быстрое видео"); Text("для мессенджеров, файл меньше") } icon: { Image(systemName: "paperplane") }
                }
            }
        } label: {
            ZStack {
                Label("Рисуем…".tr, systemImage: "camera.fill").hidden()
                Label("Фото и видео".tr, systemImage: "camera.fill").hidden()
                Label((aiBusy ? "Рисуем…" : "Фото и видео").tr, systemImage: "camera.fill")
            }.font(.subheadline.weight(.semibold))
                .modifier(WalkPillText(wraps: bigText))
                .foregroundStyle(Theme.onAccent).padding(.horizontal, 14).frame(minHeight: 44)
                .background(Theme.accentGradient, in: MaketPlate())
                .contentShape(MaketPlate())
                .shadow(color: Theme.cardShadow, radius: 12, y: 6)
        }
        .disabled(aiBusy)
    }

    /// «Рендер этого вида» с ценой: один кадр с проверкой геометрии — с запасом на перерисовку (больше не спишется).
    private var shotTitle: String {
        ["Рендер этого вида".tr, price(of: .shot).short].compactMap { $0 }.joined(separator: " · ")
    }

    /// Пропорции мини‑плана: в доме — дом, на улице — весь участок.
    private var mapAspect: CGFloat {
        let b = (model.outside ? model.site?.plot : nil) ?? model.map.bounds
        return CGFloat(max(0.5, b.maxY - b.minY) / max(0.5, b.maxX - b.minX))
    }

    /// Большой план — всегда с участком, если он есть: можно перейти и во двор.
    private var bigAspect: CGFloat {
        let b = model.site?.plot ?? model.map.bounds
        return CGFloat(max(0.5, b.maxY - b.minY) / max(0.5, b.maxX - b.minX))
    }

    // MARK: Живой рендер 360°

    /// Сколько точек ещё не нарисовано (плашка окна квартиры считается одной точкой). Точка с гранью точного 3D
    /// (ИИ исказил геометрию) готовой не считается — её рисуем заново.
    private func missing360(streetOnly: Bool) -> (plate: Bool, ring: [CapturePoint], rooms: [CapturePoint]) {
        let key = model.lookKey
        let graph = model.captureGraph
        let ring = graph.points.filter { $0.exterior && WalkthroughModel.needs360($0, key: key) }
        guard !streetOnly else { return (false, ring, []) }
        let plate = model.stage?.backdrop != nil && WalkthroughModel.needsPlate(key: key)
        let order = CapturePoints.tour(map: model.map, graph: graph)
        let rooms = order.filter { graph.points.indices.contains($0) }.map { graph.points[$0] }
            .filter { !$0.exterior && WalkthroughModel.needs360($0, key: key) }
        return (plate, ring, rooms)
    }

    private func count360(streetOnly: Bool) -> Int {
        let m = missing360(streetOnly: streetOnly)
        return (m.plate ? 1 : 0) + m.ring.count + m.rooms.count
    }

    /// «30 кадров» с русскими окончаниями (21 кадр, 22 кадра); на других языках — «30 frames».
    static func framesText(_ n: Int) -> String {
        AppLanguage.isRussian ? "\(n) " + ShoppingText.plural(n, "кадр", "кадра", "кадров") : String(format: "%lld кадров".tr, n)
    }

    /// Цена и срок недостающих точек: шесть кадров 2K на точку (готовые — бесплатно).
    private func price360(streetOnly: Bool) -> WalkPrice {
        let points = count360(streetOnly: streetOnly)
        let done = streetOnly ? model.street360Done : model.rooms360Done && points == 0
        return WalkPrice.of(6 * points, count: points, minutes: minutes360(streetOnly: streetOnly), ready: done)
    }

    /// Цена и срок ролика: недостающие кадры; кадры есть, видео не снято — iPhone соберёт бесплатно.
    private var filmPrice: WalkPrice {
        let all = CineWalkPipeline.keyframes(for: model.map).count
        // Кадры уже оплачены: осталось собрать ролик — бесплатно, около минуты.
        if tourInfo?.ready == true { return WalkPrice(count: all, pay: .free, ready: cineReady) }
        let left = CineWalkPipeline.redrawCount(map: model.map)
        let seconds = RenderSpeed.walkSeconds(frames: max(1, left), fast: store.renderFast, lanes: CineWalkPipeline.inFlight, pace: store.renderPace)
        return WalkPrice.of(left, count: all, minutes: RenderSpeed.minutes(seconds) + 1)
    }

    /// Пересчитать цены (после открытия, рендера и съёмки).
    private func refreshPrices() { prices = (price360(streetOnly: false), price360(streetOnly: true), filmPrice) }

    /// Точки съёмки → шесть проверенных граней ИИ на точку → куб. Порядок: вид из окна квартиры (плашка), кольцо улицы
    /// дома, затем точки комнат по ходу тура. Точки — по одной (шесть граней точки и так рисуются параллельно, а 2K‑эскизы
    /// двух точек сразу — это память на грани вылета); каждая готовая сразу видна в 360°, сбой одной не останавливает
    /// остальные. Готовое сохраняется по точкам: при повторе рисуются только недостающие и те, где ИИ исказил геометрию.
    private func makeLive360(streetOnly: Bool = false) async {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice(), live360Progress == nil else { return }
        // Рендер 360° этого дома уже идёт (экран закрыли и открыли снова): второй запуск оплатил бы те же точки ещё
        // раз и снял бы «Стоп», нажатый для первого. Показываем ход того.
        if let other = live360IDs.first(where: { id in TaskCenter.shared.running.contains { $0.id == id } }) {
            live360TaskID = other
            note = "Фото 360° уже рисуются — ход на плашке задач."
            return
        }
        model.stopTour()
        // Рендер запросили сами — его точки снова открывают 360° (выключить можно и во время рендера).
        model.allow360()
        note = nil
        let key = model.lookKey
        let graph = model.captureGraph
        Live360Store.saveGraph(graph, key: key)
        let missing = missing360(streetOnly: streetOnly)
        let total = (missing.plate ? 1 : 0) + missing.ring.count + missing.rooms.count
        guard total > 0 else {
            // Всё уже нарисовано — не молчим: открываем готовое фото 360°.
            await model.load360(); refreshPrices()
            note = "Фото 360° здесь уже готово — открываем. Обратно в 3D — «Виды прогулки».".tr
            if model.has360, !model.in360 { model.set360(true) }
            return
        }
        RenderJobs.clear(key)
        let liveID = live360IDs[streetOnly ? 1 : 0]
        live360TaskID = liveID
        live360Progress = (0, total)
        prepared360 = false
        defer {
            live360Progress = nil
            FrameCourier.shared.stop(key)
        }
        let title = (streetOnly ? "Фото 360° улицы" : "Фото 360° комнат").tr
        // Точки идут по 2–3 сразу (шесть граней каждой — параллельно), не быстрее темпа сервера: средняя доля точки.
        let perPoint = RenderSpeed.seconds360(points: total, fast: store.renderFast,
                                              lanes: RenderSpeed.pointsInFlight(availableMemory: Live360V2.availableMemory()),
                                              pace: store.renderPace) / Double(max(1, total))
        LiveProgress.shared.start(liveID, kind: "walk", title: title, symbol: "sparkles",
                                  stage: String(format: "Готово точек обзора: %lld из %lld".tr, 0, total), steps: [], place: self.title,
                                  expected: Double(total) * perPoint, open: reopen)
        // Один движок и один «образец» дома на все точки (после перезапуска — из уже нарисованных).
        let job = RenderJobState.shared(key)
        // Движок — закреплённый за домом в прошлых запусках (в описании точки — закреплённый, а не движок первой грани),
        // предпочтительно той точки, чья строго проверенная грань станет образцом. Движок, которого на сервере больше
        // нет, не закрепляется: иначе каждый запуск снова слал бы ему первые грани впустую — тогда движки по порядку.
        let offered = Set(store.aiCapabilities.imageEngines.map(\.id))
        let usable = { (engine: String?) -> String? in engine.flatMap { offered.contains($0) ? $0 : nil } }
        var engine: String?
        var anchors: [RenderView: UIImage] = [:]
        for saved in Live360Store.idsV2(key: key) where saved != "plate" {
            guard let meta = Live360Store.metaV2(saved, key: key) else { continue }
            if engine == nil { engine = usable(meta.engine) }
            let side = Live360V2.sideFaces.first { k in
                meta.verified.indices.contains(k) && meta.verified[k] && !(meta.fallback.indices.contains(k) && meta.fallback[k])
            }
            guard let side, let face = Live360Store.faceV2(saved, face: side, key: key) else { continue }
            anchors[saved.hasPrefix("x") ? .exterior : .interior] = face
            if let own = usable(meta.engine) { engine = own }
            break
        }
        job.restore(engine: engine, anchors: anchors)
        // Свой запуск: перерисовки — из запаса ровно этой задачи (он в цене на экране), другая функция дома его не сбросит.
        let run = job.begin(frames: 6 * total)
        // Метка запуска в ключах запросов: перерисовка точки не получит из кэша сервера прежний (отвергнутый) кадр;
        // повтор после обрыва внутри запуска — тот же ключ, без второй оплаты.
        let nonce = String(UUID().uuidString.prefix(6))
        let rig = stage.sketchRig(device: device)
        var done = 0
        var failure: String?
        var exact = false
        let started = Date()
        var lastUpdate = Date.distantPast
        func progressed(_ name: String, force: Bool = false) {
            live360Progress = (done, total)
            // Плашку и Dynamic Island — не чаще раза в секунду (этапы граней ведёт сам конвейер).
            guard force || Date().timeIntervalSince(lastUpdate) > 1 else { return }
            lastUpdate = Date()
            let progress = Double(done) / Double(total)
            LiveProgress.shared.update(liveID, stage: String(format: "Готово точек обзора: %lld из %lld".tr, done, total) + (name.isEmpty ? "" : " · " + name),
                                       progress: progress, step: done,
                                       remaining: LiveProgress.remaining(startedAt: started, progress: progress, fallback: Double(total - done) * perPoint))
        }
        func stopped(_ error: Error) -> Bool {
            error is CancellationError || (error as? RenderStop) == .cancelled || (error as? URLError)?.code == .cancelled
        }
        // Сервер не нарисовал ни одной грани точки (не отвечает, кредиты кончились, нет сети): остальные точки не начинаем —
        // каждая ждала бы тот же срок впустую; готовое сохранено, «Фото 360°» ещё раз продолжит с недостающих.
        var unanswered = false

        // 1. Квартира: вид из окна — шесть граней только фона за окнами, проверка по самой картинке.
        if missing.plate, !RenderJobs.isStopped(key) {
            if let sketches = await stage.plateSketches(rig: rig, size: Live360V2.captureSize) {
                var recipe = RenderRecipe(feature: .windowPlate, view: .exterior)
                recipe.light = .day
                recipe.outside = .sketch
                recipe.allowDecor = false
                let point = Live360Point(id: "plate", title: "Вид из окна".tr, eye: stage.plateEye, view: .exterior, facts: stage.promptContext)
                // Журнал скорости: вид из окна — отдельной строкой (его грани и кредиты — в записи задачи 360°).
                let plateStarted = Date()
                do {
                    let cube = try await Live360V2.render(point, sketches: sketches, key: key, job: job, app: store, recipe: recipe,
                                                          composeOutside: false, run: run, nonce: nonce, report: { _ in })
                    let stored = await Live360V2.loadAsync("plate", key: key)
                    await stage.applyPlate(stored ?? cube)
                    let exactPlate = WalkthroughModel.needsPlate(key: key)
                    if exactPlate { exact = true } else { done += 1 }
                    PerfLog.record(kind: .window, seconds: Date().timeIntervalSince(plateStarted), outcome: exactPlate ? .best : .done, started: plateStarted)
                } catch {
                    PerfLog.record(kind: .window, seconds: Date().timeIntervalSince(plateStarted), outcome: stopped(error) ? .stopped : .failed,
                                   started: plateStarted)
                    if failure == nil { failure = error.localizedDescription }
                    if error is Live360Unanswered { unanswered = true }
                }
            } else if failure == nil {
                failure = "Не удалось снять 3D для рендера.".tr
            }
            progressed("Вид из окна".tr, force: true)
        }

        // Точки — по `RenderSpeed.pointsInFlight` одновременно (сейчас по одной; свободная память меряется перед каждой
        // точкой): снимок шести граней (на главном потоке — только SceneKit, по одному), затем ИИ по ним, пока следующая
        // точка уже снимается и рисуется. Пока у дома нет «образца манеры», первая точка идёт одна (`RenderSpeed.lanes`).
        // Эскизы граней отпускаются по мере проверки, готовый куб — из файлов (JPEG), а не полными картинками склейки.
        // `last` — за этими точками других нет: сняты они — приложение можно свернуть.
        func recipe360(_ feature: RenderFeature, _ point: Live360Point) -> RenderRecipe {
            var recipe = RenderRecipe(feature: feature, view: point.view)
            recipe.light = .day
            recipe.outside = .sketch
            return recipe
        }
        func renderPoints(_ points: [CapturePoint], feature: RenderFeature, last: Bool) async {
            let lanes = RenderSpeed.pointsInFlight(availableMemory: Live360V2.availableMemory())
            let anchored = points.first.map { job.anchor(model.live360Point($0).view) != nil } ?? true
            var finished = 0
            var queue = points.indices[...]
            var halted = false
            // Точки, до которых очередь ещё не дошла, снимаются заранее и ждут запросами на диске: свернут приложение — уйдут все.
            // Первую точку без «образца манеры» ждём: иначе остальные вышли бы в другой манере.
            var started = Set<Int>()
            let prepare = Task { @MainActor in
                while !anchored, finished == 0 {
                    try? await Task.sleep(nanoseconds: StudioReel.nap(400_000_000))
                    if Task.isCancelled { return }
                }
                for index in points.indices where !started.contains(index) {
                    // Шесть видов 2K — сотни мегабайт: на iPhone, где памяти мало, снимаем, когда идущая точка её отпустит.
                    while Live360V2.availableMemory() < RenderSpeed.memoryReserve + RenderSpeed.pointMemory {
                        try? await Task.sleep(nanoseconds: StudioReel.nap(1_000_000_000))
                        if Task.isCancelled { return }
                    }
                    if started.contains(index) { continue }
                    let p = points[index], point = model.live360Point(points[index])
                    let sketches = await Live360V2.captureSketches(point, scene: stage.scene, rig: rig, hidden: [], size: Live360V2.captureSize) { body in
                        stage.withCaptureState(room: p.room, eye: point.eye) { body() }
                    }
                    if Task.isCancelled { return }
                    guard let sketches, !started.contains(index) else { continue }
                    let inside = !p.exterior
                    await Live360V2.enlist(point, sketches: sketches, key: key, title: title, job: job, app: store, recipe: recipe360(feature, point),
                                           composeOutside: inside && stage.outsideReady, outsidePlates: inside ? stage.plateFaces : nil, nonce: nonce)
                }
                if last { prepared360 = true }
            }
            defer { prepare.cancel() }
            // Готовые кубы — в коробке на главном потоке: результат задачи группы — только номер точки и ошибка (Sendable).
            let cubes = Live360CubeBox()
            await withTaskGroup(of: (Int, Error?).self) { group in
                var running = 0
                while true {
                    while !halted, let index = queue.first,
                          RenderSpeed.canStart(running: running, lanes: RenderSpeed.lanes(lanes, anchored: anchored, finished: finished),
                                               availableMemory: Live360V2.availableMemory(), perItem: RenderSpeed.pointMemory) {
                        guard !RenderJobs.isStopped(key), !Task.isCancelled, !unanswered else { halted = true; break }
                        queue.removeFirst()
                        started.insert(index)
                        let p = points[index]
                        let point = model.live360Point(p)
                        let sketches = await Live360V2.captureSketches(point, scene: stage.scene, rig: rig, hidden: [], size: Live360V2.captureSize) { body in
                            stage.withCaptureState(room: p.room, eye: point.eye) { body() }
                        }
                        guard let sketches else {
                            if failure == nil { failure = "Не удалось снять 3D для рендера.".tr }
                            progressed(point.title, force: true)
                            continue
                        }
                        let inside = !p.exterior
                        let compose = inside && stage.outsideReady
                        let plates = inside ? stage.plateFaces : nil
                        let sent = recipe360(feature, point)
                        group.addTask { @MainActor in
                            do {
                                let cube = try await Live360V2.render(point, sketches: sketches, key: key, job: job, app: store, recipe: sent,
                                                                      composeOutside: compose, outsidePlates: plates, run: run, nonce: nonce, report: { _ in })
                                cubes.items[index] = cube
                                return (index, nil)
                            } catch {
                                return (index, error)
                            }
                        }
                        running += 1
                    }
                    guard let next = await group.next() else { break }
                    let (index, error) = next
                    let p = points[index]
                    let point = model.live360Point(p)
                    running -= 1
                    finished += 1
                    if error == nil, let cube = cubes.items.removeValue(forKey: index) {
                        // Копия с диска (JPEG, а не полные картинки склейки): чтение ждёт в очереди хранилища запись этой
                        // точки, не держа главный поток; после него проверки готовности точки уже не ждут.
                        let stored = await Live360V2.loadAsync(point.id, key: key)
                        model.add360(stored ?? cube)
                        if WalkthroughModel.needs360(p, key: key) { exact = true } else { done += 1 }
                    } else if let error {
                        if failure == nil { failure = error.localizedDescription }
                        // Кончились кредиты — сразу с кнопкой «Пополнить».
                        if !unanswered, let cause = (error as? Live360Unanswered)?.underlying { HelperCenter.shared.offerTopUp(cause) }
                        if error is Live360Unanswered { unanswered = true }
                        if stopped(error) || unanswered { halted = true }
                    }
                    progressed(point.title, force: true)
                }
            }
        }

        // 2. Дом: кольцо улицы — потом его фото ложится на фасад и двор за окнами комнат.
        if !missing.ring.isEmpty {
            await renderPoints(missing.ring, feature: .street360, last: missing.rooms.isEmpty)
            let ring = await WalkthroughModel.loadCubes(graph.points.filter(\.exterior).map(\.id), key: key)
            if !ring.isEmpty { await stage.setStreet(ring) }
        }
        // Верхний этаж дома: за окнами — кольцо улицы первого этажа (если оно уже нарисовано).
        if !missing.rooms.isEmpty, !stage.outsideReady {
            let upper = await model.groundRing()
            if !upper.isEmpty { await stage.setStreet(upper) }
        }
        // 3. Комнаты — по ходу тура.
        if !missing.rooms.isEmpty, !RenderJobs.isStopped(key) { await renderPoints(missing.rooms, feature: .live360, last: true) }

        if done == total {
            Haptics.success()
            store.registerMeaningfulAction()
            LiveProgress.shared.finish(liveID, stage: (streetOnly ? "Фото 360° улицы готовы — гуляйте" : "Фото 360° готовы — гуляйте").tr, action: "Гулять".tr)
            note = "Фото 360° сохранены: в следующий раз они откроются сразу и бесплатно. Жёлтые кольца на полу — переходы между точками."
        } else {
            let text = String(format: "Готово %lld из %lld точек обзора. Нажмите «Фото 360°» ещё раз — дорисуем только недостающие.".tr, done, total)
            // Точный 3D вместо грани показан, но не считается готовым: та же кнопка перерисует эти точки.
            let reason = failure ?? (exact ? GeometryLockedRender.fallbackNote.tr : nil)
            note = text + (reason.map { " " + $0 } ?? "")
            LiveProgress.shared.finish(liveID, stage: text, failed: true, action: "Открыть".tr)
        }
        await model.load360()
        refreshPrices()
    }

    /// Два варианта рядом, выбранный подсвечен.
    private func segmented(_ left: String, _ right: String, icons: (String, String), right isRight: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        // Слева джойстик и «Стоп»: слова важнее значков — не помещаются вместе, остаются слова целиком.
        ViewThatFits(in: .horizontal) {
            segments(left, right, icons: icons, right: isRight, set).fixedSize()
            segments(left, right, icons: nil, right: isRight, set).fixedSize()
            segments(left, right, icons: nil, right: isRight, set)
        }
        .padding(3)
        .glassSurface(in: MaketPlate(), tone: glassTone)
    }

    private func segments(_ left: String, _ right: String, icons: (String, String)?, right isRight: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 0) {
            segment(left, icon: icons?.0, on: !isRight) { set(false) }
            segment(right, icon: icons?.1, on: isRight) { set(true) }
        }
    }

    private func segment(_ text: String, icon: String?, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).accessibilityHidden(true) }
                Text(text.tr)
            }
                .font(.subheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? Theme.onChosen : model.hudInk)
                .padding(.horizontal, 11).frame(minHeight: 38)   // + 3 + 3 рамки = 44 pt
                .background(on ? Theme.chosen : Color.clear, in: MaketPlate())
                .contentShape(MaketPlate())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var tourPill: some View {
        let running = model.touring || model.tour360
        return pill(running ? "Стоп" : "Авто‑прогулка", icon: running ? "pause.fill" : "play.fill", reserve: "Авто‑прогулка") {
            if running { model.stopTour() } else { model.startTour() }
        }
    }

    /// Сцена тёмная (вечер в 3D): тёмное стекло и светлый текст (`WalkthroughModel.hudTone`, `hudInk`).
    private var glassTone: GlassTone { model.hudTone }

    /// `reserve` — самая длинная подпись этой кнопки: ширина не прыгает, когда «Авто‑прогулка» сменяется на «Стоп».
    private func pill(_ text: String, icon: String, filled: Bool = false, reserve: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            ZStack {
                if let reserve { Label(reserve.tr, systemImage: icon).hidden() }
                // Одной строкой и целиком: «Авто‑прог…» было непонятно.
                Label(text.tr, systemImage: icon)
            }
            .font(.subheadline.weight(.semibold))
            .modifier(WalkPillText(wraps: bigText))
            .foregroundStyle(filled ? Theme.onAccent : model.hudInk)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(filled ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), in: MaketPlate())
            .glassSurface(in: MaketPlate(), tone: glassTone)
            .contentShape(MaketPlate())
        }
        .buttonStyle(PremiumPressStyle())
    }

    /// Большой план: касание — перейти в эту точку.
    private var bigPlan: some View {
        ZStack {
            Theme.scene.opacity(0.35).ignoresSafeArea().onTapGesture { withAnimation { bigMap = false } }
            VStack(spacing: 12) {
                GeometryReader { geo in
                    WalkMiniMapView(map: model.map, state: model.poseState, current: model.room, labels: true,
                                    site: model.site, target: model.guideOn && !model.in360 ? model.goalPoint : nil,
                                    points: model.in360 ? model.points360 : [])
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            let target = WalkMiniMap.plan(location, model.map, in: CGRect(origin: .zero, size: geo.size), margin: max(8, geo.size.width * 0.06), site: model.site)
                            Haptics.tap()
                            model.go(to: target)
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { bigMap = false }
                        }
                }
                .aspectRatio(1 / max(0.55, min(1.6, bigAspect)), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                // Закрыть без перехода — видимой кнопкой (касание вокруг плана тоже закрывает).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { bigPlanHint; Spacer(minLength: 8); closePlanButton }
                    VStack(spacing: 8) { bigPlanHint; closePlanButton }
                }
            }
            .padding(12)
            .glassCard(radius: 28)
            .padding(18)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }

    private var bigPlanHint: some View {
        Label("Коснитесь места на плане — перейдём туда", systemImage: "hand.tap.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }

    private var closePlanButton: some View {
        Button { Haptics.tap(); withAnimation { bigMap = false } } label: {
            Label("Закрыть план", systemImage: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Theme.accentTint, in: MaketPlate())
                .contentShape(MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }

    private func exportOverlay(_ progress: Double) -> some View {
        WaitCard(title: "Снимаем видео прогулки…".tr + " \(Int(progress * 100)) %", clip: "reel", expected: 200, progress: progress,
                 lines: [.init("iphone", "Снимает сам iPhone — бесплатно, 2–5 минут. Не сворачивайте приложение.")],
                 onCancel: { exportTask?.cancel() })
            .overScene()
    }

    // MARK: Видео и ИИ‑кадр

    /// Фото текущего вида в 4K: тот же 3D, отрисованный на iPhone в 3840 × 2160 со сглаживанием 4×.
    private func photo4K(vertical: Bool) {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice() else { return }
        let safe = title.replacingOccurrences(of: "/", with: "-"), title = title
        note = "Сохраняем…".tr
        Task {
            // Снимок 4K занимает главный поток — сначала показываем, что он пошёл.
            try? await Task.sleep(for: .milliseconds(60))
            let renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = stage.scene
            renderer.pointOfView = stage.camera
            let size = vertical ? CGSize(width: 2160, height: 3840) : CGSize(width: 3840, height: 2160)
            // Объектив — под кадр, а не под экран: горизонтальное фото из портрета иначе вышло бы на 121° по ширине.
            let image = stage.withLens(portrait: vertical) {
                stage.withoutBeacon { renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X) }
            }
            let input = HouseBuildBox(value: image)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — 4K.jpg")
            // Фото — в «Мои файлы» и сразу в «Фото».
            let saved = await Task.detached(priority: .userInitiated) { () -> Bool in
                guard let data = input.value.jpegData(compressionQuality: 0.93), (try? data.write(to: url)) != nil else { return false }
                MyFiles.add(file: url, to: .photos, title: title)
                return true
            }.value
            guard saved else { note = "Не получилось сохранить фото."; return }
            note = nil
            Haptics.success()
            store.track("walkthrough_photo4k")
            if await MediaSaver.save(images: [image]) {
                UndoCenter.shared.saved("Сохранено в «Фото» и в «Фото и файлы».") { video = SharedFile(url: url) }
            } else {
                note = "Нет доступа к «Фото». Снимок сохранён в «Фото и файлы».".tr
                video = SharedFile(url: url)
            }
        }
    }

    /// Съёмка видео — задачей, которую можно отменить с экрана ожидания.
    private func startExport(vertical: Bool, uhd: Bool) {
        guard exporting == nil else { return }
        exportTask = Task { await export(vertical: vertical, uhd: uhd) }
    }

    private func export(vertical: Bool, uhd: Bool) async {
        guard exporting == nil else { return }
        model.stopTour()
        model.stop()
        model.paused = true
        exporting = 0
        // Съёмка идёт минуты: погасший экран обрывает запись видео.
        ScreenAwake.hold("walkthrough")
        defer { exporting = nil; model.resume(); ScreenAwake.release("walkthrough") }
        do {
            let url = try await WalkthroughVideo.render(map: model.map, bodies: model.bodies, house: model.house, level: model.level, shots: model.shots, after: model.after, evening: model.evening,
                                                        vertical: vertical, uhd: uhd, title: title, setting: model.setting) { exporting = $0 }
            Haptics.success()
            store.track("walkthrough_video")
            store.registerMeaningfulAction()
            // Видео — в «Мои файлы» и сразу в «Фото»; отправить — кнопкой рядом с подтверждением.
            MyFiles.add(file: url, to: .videos, title: title)
            if await MediaSaver.save(videos: [url]) {
                UndoCenter.shared.saved("Сохранено в «Фото» и в «Фото и файлы».") { video = SharedFile(url: url) }
            } else {
                note = "Нет доступа к «Фото». Видео сохранено в «Фото и файлы».".tr
                video = SharedFile(url: url)
            }
        } catch is CancellationError {
            note = "Съёмка видео отменена.".tr
        } catch {
            note = error.localizedDescription
        }
    }

    /// ИИ‑кадр текущего вида: точный эскиз из 3D (78°, 2048 × 1536, свет как сейчас) → общий конвейер с проверкой
    /// геометрии; ИИ исказил — показываем точный 3D‑кадр и говорим об этом.
    private func makeAIShot() async {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice() else { return }
        aiBusy = true; note = nil
        defer { aiBusy = false }
        let pose = stage.cameraPose
        let room = model.map.room(at: pose.point)
        let rig = stage.sketchRig(device: device)
        guard let passes = await stage.sketchAsync(pose, room: room ?? model.room, fov: 78, size: CGSize(width: 2048, height: 1536), rig: rig, keepEvening: true) else {
            note = "Не удалось снять 3D для рендера."
            return
        }
        var recipe = RenderRecipe(feature: .aiShot, view: room == nil ? .exterior : .interior, fov: 78, aspect: "4:3", resolution: "2K")
        recipe.light = model.evening ? .evening : .day
        recipe.outside = .sketch
        let plan: FloorPlan? = room.flatMap { model.map.rooms.indices.contains($0) ? model.map.rooms[$0].plan : nil }
        var facts = plan.map { Room3DBuilder.facts(plan: $0, proposal: $0.proposals.last) } ?? ""
        let context = stage.promptContext
        if room != nil, !context.isEmpty { facts += (facts.isEmpty ? "" : " ") + context }
        var request = LockedRenderRequest(sketch: passes, recipe: recipe, facts: facts)
        request.products = FurniturePhotos.references(for: plan?.proposals.last?.furniture ?? [])
        request.requestKey = "render:shot\(UUID().uuidString.prefix(8)):0"
        // Вечером — без дневного сада из кубов улицы за окнами и без дневного якоря дома: свет и вид за окнами — из
        // вечернего эскиза.
        request.composeOutside = stage.outsideReady && !model.evening
        request.useAnchor = !model.evening
        // Свой запуск на один кадр: перерисовка — из его запаса (он в цене на кнопке), а не из запаса рендера 360°
        // или кино‑прогулки этого дома, и их запас ИИ‑кадр не трогает.
        request.run = RenderRun(frames: 1)
        // Оплаченный кадр — сразу в «Мои файлы», как все остальные рендеры (раньше он жил только до закрытия окна).
        request.library = .walks
        do {
            let result = try await GeometryLockedRender.render(request, job: RenderJobState.shared(model.lookKey), store: store)
            aiShotTime = result.seconds.map { PerfText.done($0) }
            aiShot = result.image
            if result.fallback { note = result.fallbackMessage(" ") } else { Haptics.success() }
        } catch {
            note = Live360V2.isStop(error) ? nil : error.localizedDescription
            HelperCenter.shared.noted(error, action: "Рендер этого вида")
        }
    }
}

// MARK: Видео прогулки

enum WalkthroughVideo {
    enum Failure: LocalizedError {
        case gpu, writer
        var errorDescription: String? { "Не получилось записать видео — попробуйте ещё раз." }
    }

    /// Кадр за кадром: 3D, мини‑карта, подпись комнаты, знак приложения; переходы между комнатами — затемнением.
    /// `uhd` — 4K (3840 × 2160 или 2160 × 3840), иначе Full HD.
    @MainActor static func render(map: WalkMap, bodies: [WallBody]?, house: WalkHouse? = nil, level: Int = 0, shots: [WalkShot], after: Bool, evening: Bool,
                                  vertical: Bool, uhd: Bool = true, title: String,
                                  setting: ObjectSetting = .demoHouse, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        guard let device = MTLCreateSystemDefaultDevice() else { throw Failure.gpu }
        let long: CGFloat = uhd ? 3840 : 1920, short: CGFloat = uhd ? 2160 : 1080
        let size = vertical ? CGSize(width: short, height: long) : CGSize(width: long, height: short)
        let fps = 30
        // Дом собирается в фоне: ход записи виден сразу.
        let source = HouseBuildBox(value: (map: map, bodies: bodies, house: house, level: level))
        let prebuilt = await Task.detached(priority: .userInitiated) {
            let made = WalkthroughStage.prebuild(map: source.value.map, bodies: source.value.bodies, house: source.value.house, level: source.value.level, rich: true)
            SCNTransaction.flush()
            return HouseBuildBox(value: made)
        }.value.value
        try Task.checkCancellation()
        // Отражения в полу и тени в углах в 4K удвоили бы ожидание.
        let stage = WalkthroughStage(map: map, bodies: bodies, house: house, level: level, setting: setting, prebuilt: prebuilt, look: uhd ? .light : .full)
        stage.setAfter(after)
        stage.setEvening(evening)
        stage.camera.camera?.projectionDirection = .horizontal
        stage.camera.camera?.fieldOfView = vertical ? 64 : 80
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.camera

        let safe = title.replacingOccurrences(of: "/", with: "-")
        // У каждой записи своя папка: прерванная не сотрёт файл той, что начали следом.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("walk-" + UUID().uuidString.prefix(8), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(safe) — \("прогулка".tr)\(uhd ? " 4K" : "")\(vertical ? " 9x16" : "").mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: uhd ? 40_000_000 : 12_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        guard writer.canAdd(input) else { throw Failure.writer }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.writer }
        writer.startSession(atSourceTime: .zero)

        let total = WalkMap.duration(shots)
        let frames = max(1, Int(total * Double(fps)))
        var shown = -1
        var captionStart = 0.0
        for i in 0..<frames {
            let t = Double(i) / Double(fps)
            guard let f = WalkMap.tourFrame(shots, at: t) else { break }
            // «Отмена» на экране ожидания: бросаем запись и убираем недописанный файл.
            if Task.isCancelled {
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: folder)
                throw CancellationError()
            }
            if f.shot != shown { shown = f.shot; captionStart = t }
            stage.place(f.pose)
            stage.activate(room: shots[f.shot].room)
            // В 4K пикселей вчетверо больше — сглаживания 2× достаточно, ролик готов вдвое быстрее.
            let image = renderer.snapshot(atTime: t, with: size, antialiasingMode: uhd ? .multisampling2X : .multisampling4X)
            while !input.isReadyForMoreMediaData {
                // Запись сорвалась (приложение свернули, кончилось место) — «готов» уже не станет: выходим с ошибкой.
                if writer.status != .writing { throw writer.error ?? Failure.writer }
                try await Task.sleep(nanoseconds: StudioReel.nap(3_000_000))
            }
            guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? Failure.writer }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw Failure.writer }
            let room = map.rooms[shots[f.shot].room]
            let since = t - captionStart
            let captionAlpha = min(1, max(0, (since - 0.5) / 0.5)) * min(1, max(0, (shots[f.shot].duration - since - 0.6) / 0.5))
            compose(buffer, size: size, frame: image, map: map, pose: f.pose, current: shots[f.shot].room, dark: f.dark,
                    caption: room.name, subcaption: Units.area(room.area), captionAlpha: captionAlpha, vertical: vertical, title: title)
            _ = adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
            if i % 3 == 0 { progress(Double(i) / Double(frames)); await Task.yield() }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.writer }
        progress(1)
        return url
    }

    /// Рисуем кадр в буфер видео: картинка 3D, мини‑карта, подписи, затемнение.
    /// Кадр без мини‑карты и подписи (фото‑тур дома): картинка, знак приложения, затемнение.
    static func composePlain(_ buffer: CVPixelBuffer, size: CGSize, frame: UIImage, dark: Double, vertical: Bool, title: String) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let cg = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                 bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(cg)
        defer { UIGraphicsPopContext() }
        frame.draw(in: CGRect(origin: .zero, size: size))
        let unit = size.width / (vertical ? 1080 : 1920)
        let mark = NSAttributedString(string: "\(Brand.name) · \(title)", attributes: [.font: UIFont.systemFont(ofSize: 24 * unit, weight: .semibold), .foregroundColor: UIColor.white.withAlphaComponent(0.8)])
        let markSize = mark.size()
        let markAt = CGPoint(x: size.width - markSize.width - 44 * unit, y: size.height - markSize.height - (vertical ? 140 : 40) * unit)
        mark.draw(at: markAt)
        // Одна зелёная деталь стиля «Макет» — точка перед названием.
        Brand.markGreen.setFill()
        UIBezierPath(ovalIn: CGRect(x: markAt.x - 22 * unit, y: markAt.y + markSize.height / 2 - 6 * unit, width: 12 * unit, height: 12 * unit)).fill()
        if dark > 0.001 {
            cg.setFillColor(UIColor.black.withAlphaComponent(CGFloat(min(1, dark))).cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
        }
    }

    static func compose(_ buffer: CVPixelBuffer, size: CGSize, frame: UIImage, map: WalkMap, pose: WalkPose, current: Int, dark: Double,
                                caption: String, subcaption: String, captionAlpha: Double, vertical: Bool, title: String) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let cg = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                 bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(cg)
        defer { UIGraphicsPopContext() }
        frame.draw(in: CGRect(origin: .zero, size: size))
        let unit = size.width / (vertical ? 1080 : 1920)
        // Мини‑карта — слева сверху, как в турах дизайнеров.
        let b = map.bounds
        let aspect = CGFloat(max(0.5, b.maxY - b.minY) / max(0.5, b.maxX - b.minX))
        let mapWidth = (vertical ? 330 : 380) * unit
        let mapRect = CGRect(x: 40 * unit, y: (vertical ? 120 : 40) * unit, width: mapWidth, height: mapWidth * min(1.2, max(0.55, aspect)))
        WalkMiniMap.draw(cg, rect: mapRect, map: map, pose: pose, current: current, labels: false, line: 2.2 * unit)
        // Подпись комнаты.
        if captionAlpha > 0.01 {
            let titleFont = UIFont(descriptor: UIFont.systemFont(ofSize: 56 * unit, weight: .bold).fontDescriptor.withDesign(.serif) ?? UIFont.systemFont(ofSize: 56 * unit).fontDescriptor, size: 56 * unit)
            let heading = NSAttributedString(string: caption, attributes: [.font: titleFont, .foregroundColor: UIColor.white.withAlphaComponent(captionAlpha)])
            let sub = NSAttributedString(string: subcaption, attributes: [.font: UIFont.systemFont(ofSize: 32 * unit, weight: .semibold), .foregroundColor: UIColor(red: 1, green: 0.85, blue: 0.55, alpha: captionAlpha)])
            let y = size.height - (vertical ? 360 : 190) * unit
            let shade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(0.45 * captionAlpha).cgColor] as CFArray, locations: [0, 1])!
            cg.drawLinearGradient(shade, start: CGPoint(x: 0, y: y - 60 * unit), end: CGPoint(x: 0, y: size.height), options: [])
            heading.draw(at: CGPoint(x: 56 * unit, y: y))
            sub.draw(at: CGPoint(x: 58 * unit, y: y + 70 * unit))
        }
        // Знак приложения и название объекта.
        let mark = NSAttributedString(string: "\(Brand.name) · \(title)", attributes: [.font: UIFont.systemFont(ofSize: 24 * unit, weight: .semibold), .foregroundColor: UIColor.white.withAlphaComponent(0.8)])
        let markSize = mark.size()
        let markAt = CGPoint(x: size.width - markSize.width - 44 * unit, y: size.height - markSize.height - (vertical ? 140 : 40) * unit)
        mark.draw(at: markAt)
        // Одна зелёная деталь стиля «Макет» — точка перед названием.
        Brand.markGreen.setFill()
        UIBezierPath(ovalIn: CGRect(x: markAt.x - 22 * unit, y: markAt.y + markSize.height / 2 - 6 * unit, width: 12 * unit, height: 12 * unit)).fill()
        if dark > 0.001 {
            cg.setFillColor(UIColor.black.withAlphaComponent(CGFloat(min(1, dark))).cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
        }
    }
}

// MARK: Вход в прогулку

extension WalkthroughView {
    /// Одна комната.
    init(plan: FloorPlan, setting: ObjectSetting? = nil, startAtWindow: Bool = false) {
        self.init(apartment: Apartment(id: plan.id, name: plan.name, rooms: [plan]), title: plan.name, setting: setting, startAtWindow: startAtWindow)
    }
    /// Вся квартира: комнаты на своих местах, через двери.
    init(apartment: Apartment, setting: ObjectSetting? = nil, startAtWindow: Bool = false) {
        self.init(apartment: apartment, title: apartment.name, setting: setting, startAtWindow: startAtWindow)
    }
    /// Раскладка, стены и маршрут — один раз, в автозамыкании @StateObject, а не при каждой перерисовке экрана,
    /// который держит прогулку в fullScreenCover.
    private init(apartment: Apartment, title: String, setting: ObjectSetting?, startAtWindow: Bool) {
        _model = StateObject(wrappedValue: Self.makeModel(apartment, setting: setting, startAtWindow: startAtWindow))
        self.title = title
        reopenBodies = nil
        floors = nil
    }
    private static func makeModel(_ apartment: Apartment, setting: ObjectSetting?, startAtWindow: Bool) -> WalkthroughModel {
        let layout = apartment.layout
        let model = WalkthroughModel(map: WalkMap(layout: layout), bodies: layout.wallBodies(), setting: setting)
        model.startAtWindow = startAtWindow
        return model
    }
}

/// Пояснение над кадрами прогулки, когда видео не собралось: что это за кадры и как получить видео. Закрывается крестиком.
private struct PhotoTourNoticeBar: View {
    let text: String
    @State private var hidden = false

    var body: some View {
        if !hidden {
            HStack(alignment: .top, spacing: 8) {
                Text(text.tr).font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Button { Haptics.tap(); withAnimation { hidden = true } } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 22, height: 22)
                        .tapArea(12)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть")
            }
            .padding(12)
            .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            // Ниже шапки кадров (подпись и крестик) и правее мини‑плана слева сверху.
            .padding(.top, 62).padding(.leading, 136).padding(.trailing, 16)
            .transition(.opacity)
        }
    }
}
