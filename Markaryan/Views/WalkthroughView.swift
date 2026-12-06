import SwiftUI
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
    let map: WalkMap
    let scene = SCNScene()
    let camera = SCNNode()
    private var design: [SCNNode] = []
    private var scanned: [SCNNode] = []
    private var lights: [SCNNode] = []
    private let sun = SCNNode()
    private let ambient = SCNNode()
    private var lit: Int?
    private var baseIntensity: [ObjectIdentifier: CGFloat] = [:]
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
    /// Тип объекта: у квартиры и помещения нет улицы, за окнами — вид с этажа (`WindowBackdrop`).
    let setting: ObjectSetting
    /// Фон за окнами квартиры; nil — дом (небо с холмами и газон).
    let backdrop: BackdropPlan?

    /// Комнаты и коробки других этажей — без главного потока (те же сцены, что строит `init`).
    nonisolated static func prebuild(map: WalkMap, bodies: [WallBody]?, house: WalkHouse?, level: Int) -> WalkPrebuilt {
        let hasDesign = map.rooms.contains { !$0.plan.proposals.isEmpty }
        var design: [SCNScene] = [], asIs: [SCNScene?] = []
        for (index, room) in map.rooms.enumerated() {
            let body = bodies.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            design.append(Room3DBuilder.scene(plan: room.plan, proposal: room.plan.proposals.last, mode: .interior, walk: true, body: body))
            asIs.append(hasDesign ? Room3DBuilder.scene(plan: room.plan, proposal: nil, mode: .interior, walk: true, body: body) : nil)
        }
        let shells = house.map { house in
            house.floors.filter { $0.level != level }.map { house.shell($0, offset: house.stack.offset($0.level, from: level)) }
        }
        return WalkPrebuilt(design: design, asIs: asIs, shells: shells)
    }

    /// `house` — дом в несколько этажей: этаж `level` строится на нуле, остальные этажи — коробками на своей высоте,
    /// фасад и участок — всего дома (вышли на улицу — видно весь дом, из окна второго этажа — двор внизу).
    /// `prebuilt` — комнаты, собранные заранее не на главном потоке (`prebuild`).
    init(map: WalkMap, bodies: [WallBody]?, scannedVariant: Bool = true, house: WalkHouse? = nil, level: Int = 0,
         setting: ObjectSetting = .demoHouse, prebuilt: WalkPrebuilt? = nil) {
        self.map = map
        self.setting = setting
        hasDesign = map.rooms.contains { !$0.plan.proposals.isEmpty }
        // На улицу выходят только с первого этажа (через входную дверь); у квартиры улицы нет вовсе.
        let street = setting.kind.hasExterior && (house.map { $0.isGround(level) } ?? true)
        site = street ? WalkSite(map: map) : nil
        backdrop = setting.kind.inBuilding ? BackdropPlan.make(setting: setting, map: map, levelIndex: house.map { $0.number(level) - 1 } ?? 0) : nil
        let lift = house?.stack.elevation(level) ?? 0
        for (index, room) in map.rooms.enumerated() {
            let body = bodies.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            let designScene = prebuilt.flatMap { $0.design.indices.contains(index) ? $0.design[index] : nil }
                ?? Room3DBuilder.scene(plan: room.plan, proposal: room.plan.proposals.last, mode: .interior, walk: true, body: body)
            let (group, light) = Self.group(designScene, keepLights: true)
            design.append(group); lights.append(light)
            scene.rootNode.addChildNode(group)
            scene.rootNode.addChildNode(light)
            light.isHidden = true
            if hasDesign && scannedVariant {
                let asIsScene = prebuilt.flatMap { $0.asIs.indices.contains(index) ? $0.asIs[index] : nil }
                    ?? Room3DBuilder.scene(plan: room.plan, proposal: nil, mode: .interior, walk: true, body: body)
                let (asIs, _) = Self.group(asIsScene, keepLights: false)
                asIs.isHidden = true
                scanned.append(asIs)
                scene.rootNode.addChildNode(asIs)
            }
        }
        for group in lights {
            for lamp in group.childNodes {
                baseIntensity[ObjectIdentifier(lamp)] = lamp.light?.intensity ?? 120
                // Широкое мягкое пятно вместо яркой точки на потолке и стенах.
                lamp.light?.spotInnerAngle = 0
                lamp.light?.spotOuterAngle = 125
                lamp.light?.attenuationStartDistance = 0.2
                lamp.light?.attenuationEndDistance = 4.5
            }
        }
        // Улица: фасад, кровля, терраса, двор — тот же дом снаружи.
        if let house {
            // Весь дом: другие этажи — коробками (без света, одной геометрией на комнату), фасад и участок — по первому этажу.
            let shells = prebuilt?.shells
                ?? house.floors.filter { $0.level != level }.map { house.shell($0, offset: house.stack.offset($0.level, from: level)) }
            for shell in shells { scene.rootNode.addChildNode(shell) }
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
        if let backdrop {
            // Квартира: под окнами первого этажа — двор на 1,2 м ниже пола; выше — только вид с высоты (фон).
            if backdrop.groundPlane { scene.rootNode.addChildNode(WalkWindowDressing.courtyard(map: map, drop: 1.2 + lift)) }
            for node in WalkWindowDressing.parapets(map: map) { scene.rootNode.addChildNode(node) }
        } else {
            // Земля вокруг дома — её видно в окна.
            let ground = SCNFloor()
            ground.reflectivity = 0
            let grass = SCNMaterial(); grass.lightingModel = .physicallyBased
            grass.diffuse.contents = UIColor(red: 0.42, green: 0.47, blue: 0.33, alpha: 1); grass.roughness.contents = 1
            ground.materials = [grass]
            let groundNode = SCNNode(geometry: ground); groundNode.position.y = Float(-0.06 - lift)
            scene.rootNode.addChildNode(groundNode)
        }
        Self.sharpen(scene.rootNode)

        sun.light = SCNLight(); sun.light?.type = .directional; sun.light?.castsShadow = true
        sun.light?.shadowRadius = 6; sun.light?.shadowSampleCount = 8; sun.light?.shadowColor = UIColor.black.withAlphaComponent(0.35)
        sun.light?.shadowMapSize = CGSize(width: 2048, height: 2048)
        sun.eulerAngles = SCNVector3(-Float.pi / 3.2, Float.pi / 5, 0)
        scene.rootNode.addChildNode(sun)
        ambient.light = SCNLight(); ambient.light?.type = .ambient
        scene.rootNode.addChildNode(ambient)

        let cam = SCNCamera()
        cam.zNear = 0.05; cam.zFar = 300
        cam.projectionDirection = .horizontal
        cam.fieldOfView = 78
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.screenSpaceAmbientOcclusionIntensity = 0.55
        cam.screenSpaceAmbientOcclusionRadius = 0.18
        cam.vignettingIntensity = 0.2
        cam.bloomIntensity = 0
        camera.camera = cam
        scene.rootNode.addChildNode(camera)
        buildBeacon()
        setEvening(false)
    }

    /// Метка цели: золотое кольцо на земле и тонкий луч — видно издалека, куда идти.
    private func buildBeacon() {
        let gold = SCNMaterial()
        gold.lightingModel = .constant
        gold.diffuse.contents = UIColor(red: 0.87, green: 0.71, blue: 0.39, alpha: 1)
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

    /// Вышли на улицу или вернулись: вечерний свет у входа горит только снаружи.
    func setOutside(_ value: Bool) {
        isOutside = value
        exterior?.lamps.isHidden = !(evening && value)
    }

    /// Точки съёмки улицы для «Живого рендера 360°»: фасад, терраса и двор одеваются одним рендером.
    func streetSpots() -> [Live360Spot] {
        guard let site, let exterior else { return [] }
        let roots = [exterior.root]
        return site.renderSpots(map: map).enumerated().map { index, point in
            Live360Spot(id: index, title: "Улица", eye: SIMD3<Float>(Float(point.x), 1.6, Float(point.y)),
                        nodes: roots, occluders: design + roots, exterior: true, floorRect: nil, inside: nil)
        }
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

    func setAfter(_ after: Bool) {
        guard hasDesign else { return }
        self.after = after
        for (index, node) in design.enumerated() {
            node.isHidden = !after
            if scanned.indices.contains(index) { scanned[index].isHidden = after }
        }
    }

    func setEvening(_ value: Bool) {
        evening = value
        if let backdrop {
            // Квартира: вид с этажа за окнами, солнце — там же, где на панораме.
            WindowBackdrop.apply(backdrop, evening: value, to: scene, sun: sun)
        } else {
            scene.background.contents = Self.sky(evening: value)
            scene.lightingEnvironment.contents = Self.sky(evening: value)
            scene.lightingEnvironment.intensity = value ? 0.06 : 0.42
        }
        sun.light?.intensity = value ? 0 : 650
        sun.light?.color = UIColor(red: 1, green: 0.96, blue: 0.9, alpha: 1)
        ambient.light?.intensity = value ? 28 : 95
        ambient.light?.color = value ? UIColor(red: 0.75, green: 0.8, blue: 1, alpha: 1) : UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 1)
        for group in lights {
            for lamp in group.childNodes {
                let base = baseIntensity[ObjectIdentifier(lamp)] ?? 120
                lamp.light?.intensity = value ? base * 1.0 : base * 0.4
                lamp.light?.color = value ? UIColor(red: 1, green: 0.84, blue: 0.62, alpha: 1) : UIColor(red: 1, green: 0.93, blue: 0.82, alpha: 1)
            }
        }
        camera.camera?.exposureOffset = value ? 0.1 : -0.2
        for glow in exterior?.glow ?? [] { glow.emission.intensity = value ? 1.0 : 0.15 }
        exterior?.lamps.isHidden = !(value && isOutside)
    }

    /// Свет — в комнате, где стоим (так прогулка плавная даже в большой квартире).
    func activate(room: Int?) {
        guard let room, room != lit, lights.indices.contains(room) else { return }
        lights.indices.forEach { lights[$0].isHidden = $0 != room }
        lit = room
    }

    func place(_ pose: WalkPose) { place(pose, node: camera) }

    /// Комнаты (с дизайном или как сняты) — их одевает «Живой рендер 360°».
    var designGroups: [SCNNode] { design }

    /// Точка съёмки 360° комнаты: точка подписи (всегда внутри, даже у Г‑образной) на высоте глаз;
    /// пол — прямоугольник плана и сам многоугольник; заслоняют вид все комнаты (видно и через проёмы).
    func live360Spot(_ room: Int) -> Live360Spot? {
        guard map.rooms.indices.contains(room), design.indices.contains(room) else { return nil }
        let r = map.rooms[room], plan = r.plan, b = plan.bounds
        return Live360Spot(id: room, title: r.name, eye: SIMD3<Float>(Float(r.label.x), 1.5, Float(r.label.y)),
                           nodes: [design[room]], occluders: design, exterior: false,
                           floorRect: SIMD4<Float>(Float(b.minX), Float(b.minY), Float(b.maxX), Float(b.maxY)),
                           inside: { x, z in plan.contains(PlanPoint(x: x, y: z)) },
                           references: FurniturePhotos.references(for: plan.proposals.last?.furniture ?? []),
                           context: promptContext)
    }

    /// Для ИИ‑рендеров интерьера: квартира, этаж и вид за окнами (у дома — пусто, промпт как раньше).
    var promptContext: String {
        guard let backdrop else { return "" }
        var lifted = setting
        lifted.floor = backdrop.floor
        return lifted.interiorContextEnglish
    }

    func place(_ pose: WalkPose, node: SCNNode) {
        let eye = SIMD3<Float>(Float(pose.x), Float(WalkMap.eye), Float(pose.y))
        let look = SIMD3<Float>(Float(cos(pose.yaw) * cos(pose.pitch)), Float(sin(pose.pitch)), Float(sin(pose.yaw) * cos(pose.pitch)))
        node.simdPosition = eye
        node.simdLook(at: eye + look, up: SIMD3<Float>(0, 1, 0), localFront: SIMD3<Float>(0, 0, -1))
    }

    /// Кадр для фото‑тура: отдельная камера, 1536 × 1152, сглаживание 4×.
    func photoFrame(_ pose: WalkPose, room: Int, device: MTLDevice) -> UIImage {
        let shooter = SCNNode()
        shooter.camera = (camera.camera?.copy() as? SCNCamera) ?? SCNCamera()
        shooter.camera?.fieldOfView = 74
        scene.rootNode.addChildNode(shooter)
        defer { shooter.removeFromParentNode() }
        place(pose, node: shooter)
        // Прогулка по рендеру — всегда по дизайну, даже если сейчас включено «Сейчас» (иначе в кадры попадали
        // предметы из скана — «шкафы»).
        let wasAfter = after
        if !wasAfter { setAfter(true) }
        defer { if !wasAfter { setAfter(false) } }
        let previous = lit
        activate(room: room)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = shooter
        let image = withoutBeacon { renderer.snapshot(atTime: 0, with: CGSize(width: 2048, height: 1536), antialiasingMode: .multisampling4X) }
        activate(room: previous)
        return image
    }

    /// Небо со склонами гор на горизонте (день) или ночное — шесть граней куба.
    private static var skies: [Bool: [UIImage]] = [:]
    static func sky(evening: Bool) -> [UIImage] {
        if let cached = skies[evening] { return cached }
        let size = CGSize(width: 512, height: 512)
        let top = evening ? UIColor(red: 0.04, green: 0.06, blue: 0.14, alpha: 1) : UIColor(red: 0.36, green: 0.58, blue: 0.86, alpha: 1)
        let horizon = evening ? UIColor(red: 0.16, green: 0.15, blue: 0.25, alpha: 1) : UIColor(red: 0.86, green: 0.91, blue: 0.95, alpha: 1)
        let hills = evening ? UIColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1) : UIColor(red: 0.55, green: 0.6, blue: 0.62, alpha: 1)
        let ground = evening ? UIColor(red: 0.05, green: 0.06, blue: 0.05, alpha: 1) : UIColor(red: 0.42, green: 0.47, blue: 0.33, alpha: 1)
        func side(_ seed: Double) -> UIImage {
            UIGraphicsImageRenderer(size: size).image { ctx in
                let cg = ctx.cgContext
                let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, horizon.cgColor] as CFArray, locations: [0, 1])!
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height / 2), options: [])
                ground.setFill(); cg.fill(CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2))
                let ridge = UIBezierPath()
                ridge.move(to: CGPoint(x: 0, y: size.height / 2))
                for x in stride(from: 0.0, through: Double(size.width), by: 8) {
                    let y = Double(size.height) / 2 - 28 - 22 * sin(x / 61 + seed) - 12 * sin(x / 23 + seed * 2.3)
                    ridge.addLine(to: CGPoint(x: x, y: y))
                }
                ridge.addLine(to: CGPoint(x: size.width, y: size.height / 2)); ridge.close()
                hills.setFill(); ridge.fill()
                if evening {
                    UIColor.white.withAlphaComponent(0.7).setFill()
                    var s = seed * 1000
                    for _ in 0..<40 { s = (s * 9301 + 49297).truncatingRemainder(dividingBy: 233280); let x = s / 233280 * Double(size.width); s = (s * 9301 + 49297).truncatingRemainder(dividingBy: 233280); let y = s / 233280 * Double(size.height) * 0.4; cg.fillEllipse(in: CGRect(x: x, y: y, width: 1.6, height: 1.6)) }
                }
            }
        }
        // Все шесть граней куба — одного размера, иначе небо не загрузится и останется чёрным.
        func flat(_ color: UIColor) -> UIImage { UIGraphicsImageRenderer(size: size).image { ctx in color.setFill(); ctx.fill(CGRect(origin: .zero, size: size)) } }
        let images = [side(0.3), side(1.7), flat(top), flat(ground), side(2.9), side(4.1)]
        skies[evening] = images
        return images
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
    let map: WalkMap
    let bodies: [WallBody]?
    let shots: [WalkShot]
    let poseState = WalkPoseState()
    @Published private(set) var stage: WalkthroughStage?
    @Published var room: Int?
    @Published var touring = false
    @Published var after = true { didSet { stage?.setAfter(after) } }
    @Published var evening = false { didSet { stage?.setEvening(evening); applyLive360() } }
    /// «Живой рендер 360°»: одетые рендером материалы комнат; «Рендер» (true) или «3D» (false).
    var live360Materials: [SCNMaterial] = []
    @Published var live360Ready = false
    @Published var live360On = false { didSet { applyLive360() } }
    /// Улица: рендер 360° фасада, террасы и двора (одевает всё снаружи).
    var streetMaterials: [SCNMaterial] = []
    @Published var streetReady = false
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

    func applyLive360() {
        let dressed = live360Materials + streetMaterials
        guard !dressed.isEmpty else { return }
        Live360Maker.set(dressed, mix: live360On ? 1 : 0, evening: evening)
        // Рендер показываем как нарисован — без тонкомпрессии, затенения и затемнения краёв 3D‑камеры.
        if let camera = stage?.camera.camera {
            camera.wantsHDR = !live360On
            camera.screenSpaceAmbientOcclusionIntensity = live360On ? 0 : 0.55
            camera.vignettingIntensity = live360On ? 0 : 0.2
        }
    }
    @Published var dark = 0.0
    @Published var caption: String?
    /// Пока пишется видео, живое 3D не рисуется — вся мощность iPhone идёт на ролик.
    @Published var paused = false
    /// Джойстик: x — вбок, y — вперёд (−1…1).
    var stick = CGVector.zero { didSet { if stick != .zero { stopTour(); glide = nil } } }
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
        shots = map.tour()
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
        // Этаж дома уже построен (вернулись по лестнице) — сразу идём дальше.
        guard stage == nil else { resume(); return }
        // Комнаты собираются не на главном потоке: экран прогулки выезжает сразу («Строим 3D…»), кнопка «Прогулка»
        // срабатывает с первого касания, анимация открытия не замирает.
        let input = HouseBuildBox(value: (map: map, bodies: bodies, house: house, level: level))
        let prebuilt = await Task.detached(priority: .userInitiated) {
            HouseBuildBox(value: WalkthroughStage.prebuild(map: input.value.map, bodies: input.value.bodies,
                                                          house: input.value.house, level: input.value.level))
        }.value.value
        // Закрыли, пока строилось, или сцену уже поставил другой вызов.
        guard stage == nil, !Task.isCancelled else { return }
        let built = WalkthroughStage(map: map, bodies: bodies, house: house, level: level, setting: setting, prebuilt: prebuilt)
        if startAtWindow, let spot = windowSpots.first {
            poseState.pose = spot.pose
            autoTour = false
        }
        built.place(poseState.pose)
        built.activate(room: map.room(at: poseState.pose.point) ?? shots.first?.room)
        stage = built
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
        poseState.pose = pose
        if let stage {
            stage.place(pose)
            arrive(pose)
        }
        if let caption { showCaption(caption) }
    }

    /// Остановиться: джойстик отпущен, тур и переход прерваны (уходим на другой этаж).
    func halt() {
        stick = .zero
        stopTour()
        glide = nil
        dark = 0
    }

    func resume() {
        paused = false
        if ticker == nil { ticker = FrameTicker { [weak self] dt in self?.step(dt) } }
        ticker?.start()
    }

    func stop() { ticker?.stop(); ticker = nil }

    private func step(_ dt: Double) {
        guard let stage else { return }
        var pose = poseState.pose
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
        } else {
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

    /// Сразу встать на остановку (без перехода).
    func jump(to stop: WalkStop) {
        guard let site else { return }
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
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.5)) { self?.caption = nil }
        }
    }

    func look(dx: Double, dy: Double) {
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
        guard !shots.isEmpty else { return }
        glide = nil
        tourTime = 0
        touring = true
    }

    func stopTour() {
        guard touring else { return }
        touring = false
        dark = 0
    }
}

// MARK: Мини‑карта в стиле синьки

enum WalkMiniMap {
    static let paper = UIColor(red: 0.07, green: 0.15, blue: 0.30, alpha: 0.92)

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
                     site: WalkSite? = nil, target: PlanPoint? = nil) {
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
            cg.setFillColor(UIColor(red: 0.3, green: 0.55, blue: 0.35, alpha: 0.18).cgColor); cg.fillPath()
            cg.move(to: p(fence[0])); fence.dropFirst().forEach { cg.addLine(to: p($0)) }; cg.closePath()
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.4).cgColor); cg.setLineWidth(1)
            cg.setLineDash(phase: 0, lengths: [4, 3]); cg.strokePath(); cg.setLineDash(phase: 0, lengths: [])
            cg.move(to: p(site.terrace[0])); site.terrace.dropFirst().forEach { cg.addLine(to: p($0)) }; cg.closePath()
            cg.setFillColor(UIColor(red: 0.87, green: 0.71, blue: 0.39, alpha: 0.38).cgColor); cg.fillPath()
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
        // Цель шага маршрута — золотое кольцо.
        if let target {
            let c = p(target)
            let r = max(5, rect.width * 0.035)
            let gold = UIColor(red: 0.87, green: 0.71, blue: 0.39, alpha: 1)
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
    var body: some View {
        Canvas { context, size in
            context.withCGContext { cg in
                WalkMiniMap.draw(cg, rect: CGRect(origin: .zero, size: size), map: map, pose: state.pose, current: current, labels: labels, line: labels ? 2 : 1.3,
                                 site: site, target: target)
            }
        }
    }
}

// MARK: Экран

struct WalkSceneView: UIViewRepresentable {
    let model: WalkthroughModel
    let stage: WalkthroughStage
    var paused = false

    @MainActor final class Coordinator: NSObject {
        let model: WalkthroughModel
        var last = CGPoint.zero
        init(_ model: WalkthroughModel) { self.model = model }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            if g.state == .began { last = .zero }
            model.look(dx: Double(t.x - last.x), dy: Double(t.y - last.y))
            last = t
        }
        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? SCNView,
                  let hit = view.hitTest(g.location(in: view), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first else { return }
            Haptics.tap()
            model.go(to: PlanPoint(x: Double(hit.worldCoordinates.x), y: Double(hit.worldCoordinates.z)))
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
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
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) { view.isPlaying = !paused }
}

struct WalkJoystick: View {
    let onChange: (CGVector) -> Void
    @State private var knob = CGSize.zero
    private let radius: CGFloat = 52
    var body: some View {
        ZStack {
            Circle().fill(Color.clear).glassSurface(in: Circle())
            Circle().strokeBorder(Theme.accent.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [3, 5])).padding(14)
            Circle().fill(Theme.accentGradient).frame(width: 50, height: 50)
                .overlay(Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1))
                .shadow(color: Theme.accent.opacity(0.35), radius: 10, y: 4)
                .overlay(Image(systemName: "figure.walk").font(.system(size: 19, weight: .bold)).foregroundStyle(.white)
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

struct WalkthroughView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: WalkthroughModel
    let title: String
    @State private var bigMap = false
    @State private var exporting: Double?
    @State private var video: SharedFile?
    @State private var saved: SavedNotice?
    @State private var aiShot: UIImage?
    @State private var aiBusy = false
    @State private var note: String?
    @State private var controlsHidden = false
    @State private var photoTour: PhotoTourCover?
    @State private var photoProgress: (done: Int, total: Int)?
    @State private var confirmPhotoTour = false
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
    @State private var confirmLive360 = false
    /// Рендер улицы 360°: фасад, терраса и двор.
    @State private var streetProgress: (done: Int, total: Int)?
    @State private var confirmStreet = false
    /// Для снимков экрана: сразу встать на остановку маршрута («walk-facade», «walk-yard»…).
    static var startStop: WalkStop?
    /// Студия просит открыть сразу кино‑прогулку (команда «.cineTour»): одноразовый флаг.
    static var startCine = false
    struct PhotoTourCover: Identifiable { let id = UUID(); let frames: [PhotoTourFrame] }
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

    /// Вернуться к этой прогулке с плашки задач (экран свернули, задача дорисовалась).
    private var reopen: @MainActor () -> Void {
        let map = model.map, bodies = model.bodies, title = title
        return { TaskCenter.shared.presented = .walk(map: map, bodies: bodies, title: title) }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let stage = model.stage {
                WalkSceneView(model: model, stage: stage, paused: model.paused).ignoresSafeArea()
            } else {
                VStack(spacing: 14) {
                    ProgressView().tint(.white)
                    Text("Строим 3D: стены, свет, мебель…").font(.subheadline).foregroundStyle(.white.opacity(0.8))
                }
            }
            Color.black.opacity(model.dark).ignoresSafeArea().allowsHitTesting(false)
            if model.stage != nil { hud }
            if let exporting { exportOverlay(exporting) }
            if let photoProgress { photoTourOverlay(photoProgress) }
            if let live360Progress { live360Overlay(live360Progress) }
            if let streetProgress { streetOverlay(streetProgress) }
            if let progress = cine.progress {
                CineWalkProgressOverlay(progress: progress, stage: cine.stage, onCancel: { cancelCine() })
            }
        }
        .statusBarHidden()
        .task {
            let key = PhotoTourStore.key(model.map)
            tourInfo = (PhotoTourStore.exists(key), PhotoTourStore.poses(model.map).count)
            cineReady = CineWalkStore.ready(key)
            // Прогулка открывается сразу с джойстиком; кино‑прогулка снимается отдельно, из меню «Снять».
            await model.build()
            loadLive360()
            loadStreet360()
            if let stop = Self.startStop {
                Self.startStop = nil
                model.jump(to: stop)
            }
            if Self.startCine {
                Self.startCine = false
                openCine()
            }
        }
        .onDisappear { model.stop() }
        .sheet(item: $video) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: Binding(get: { aiShot != nil }, set: { if !$0 { aiShot = nil } })) {
            if let aiShot { NavigationStack { RenderResultView(image: aiShot, title: title) } }
        }
        .featureIntro(.walkthrough)
        .fullScreenCover(item: $photoTour) { cover in PhotoTourScreen(frames: cover.frames, map: model.map, title: title) }
        .fullScreenCover(item: $cineCover, onDismiss: { openEstimateIfAsked() }) { cover in
            CineWalkScreen(video: cover.video, track: cover.track, map: model.map, frames: cover.frames, title: title,
                           key: PhotoTourStore.key(model.map), onNext: nextAfterCine)
        }
        .sheet(item: $estimateTarget) { target in
            NavigationStack { MarketEstimateView(plan: target.plan, proposal: target.proposal) }
                .environmentObject(store)
        }
        .confirmationDialog(photoTourQuestion, isPresented: $confirmPhotoTour, titleVisibility: .visible) {
            Button("Снять кино‑прогулку") { Task { await makePhotoTour() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("ИИ нарисует ракурсы комнат в фотокачестве, а iPhone соберёт из них видео с движением камеры. 2–3 минуты, можно свернуть.")
        }
        .confirmationDialog(live360Question, isPresented: $confirmLive360, titleVisibility: .visible) {
            Button("Сделать живой рендер 360°") { Task { await makeLive360() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("В каждой комнате ИИ нарисует фотореалистичную панораму строго по вашей 3D‑модели, и вы будете ходить по ней джойстиком: стены, мебель и окна — как на рендере, ничего не гнётся. Оплата один раз: дальше открывается бесплатно.")
        }
        .confirmationDialog(streetQuestion, isPresented: $confirmStreet, titleVisibility: .visible) {
            Button("Отрендерить улицу") { Task { await makeStreet360() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("ИИ нарисует фасад, террасу и двор в фотокачестве строго по 3D‑модели — и вы будете ходить по ним джойстиком, как по комнатам. Оплата один раз: дальше открывается бесплатно.")
        }
    }

    private var photoTourQuestion: String {
        let count = PhotoTourStore.poses(model.map).count
        // Уже нарисованные в прошлый раз кадры оплачены — платятся только недостающие.
        let missing = max(0, count - PhotoTourStore.partialCount(PhotoTourStore.key(model.map), count: count))
        let value = "\n" + "Оплата один раз: видео сохранится — смотреть, выгружать в 4K и отправлять клиенту бесплатно.".tr
        guard let credits = BillingCenter.shared.credits(for: "imageEdit"), BillingCenter.shared.me?.enabled == true else {
            return String(format: "Кино‑прогулка: %lld кадров".tr, count) + value
        }
        return String(format: "Кино‑прогулка: %lld кадров — %lld кредитов".tr, missing, missing * credits) + value
    }

    /// Кино‑прогулка: готовое видео — сразу смотреть; есть только кадры — iPhone снимает видео (бесплатно);
    /// кадров нет — сначала вопрос с ценой, затем кадры и видео.
    private func openCine() {
        let key = PhotoTourStore.key(model.map)
        guard let frames = PhotoTourStore.load(key) else {
            confirmPhotoTour = true
            return
        }
        if CineWalkStore.ready(key), let ready = CineWalkStore.video(key) {
            model.stopTour()
            cineCover = CineCover(video: ready, track: CineWalkStore.track(key), frames: frames)
            return
        }
        cineTask = Task { await makeCine(frames: frames) }
    }

    /// «Отмена» на экране съёмки: кадры остаются, видео можно снять позже.
    private func cancelCine() {
        cine.cancel()
        cineTask?.cancel()
        cineTask = nil
        note = "Съёмка остановлена. Кадры сохранены — «Снять → Кино‑прогулка» снимет видео бесплатно.".tr
    }

    /// Кадры → iPhone снимает кино‑прогулку; не вышло — показываем хотя бы кадры.
    private func makeCine(frames: [PhotoTourFrame]) async {
        model.stopTour()
        do {
            let result = try await cine.make(key: PhotoTourStore.key(model.map), frames: frames, map: model.map, title: title)
            store.registerMeaningfulAction()
            cineReady = true
            cineCover = CineCover(video: result.video, track: result.track, frames: result.frames)
        } catch is CancellationError {
            // Отменили сами — подсказка уже на экране.
        } catch {
            note = error.localizedDescription
            HelperCenter.shared.failed(error, action: "Кино‑прогулка")
            photoTour = PhotoTourCover(frames: frames)
        }
    }

    /// Комната, по дизайну которой считать смету: где стоим, иначе первая с дизайном.
    private var estimateSource: EstimateTarget? {
        var order: [Int] = []
        if let room = model.room { order.append(room) }
        order.append(contentsOf: model.map.rooms.indices)
        for index in order where model.map.rooms.indices.contains(index) {
            let plan = model.map.rooms[index].plan
            if let proposal = plan.proposals.last { return EstimateTarget(plan: plan, proposal: proposal) }
        }
        return nil
    }

    /// Кнопка «Смета этого дизайна» в кино‑прогулке — только когда есть дизайн, по которому считать.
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

    /// Ракурсы комнат из 3D → ИИ‑фотореализм → кино‑прогулка (кадры сохраняются, повторный просмотр бесплатный).
    /// Кадры рисуются по 4 одновременно (8 кадров ≈ 2–3 минуты, а не 8–10), каждый готовый сразу сохраняется:
    /// сбой или закрытие — при повторе дорисовываются только недостающие, готовые второй раз не оплачиваются.
    private func makePhotoTour() async {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice() else { return }
        model.stopTour()
        let key = PhotoTourStore.key(model.map)
        let poses = PhotoTourStore.poses(model.map)
        guard !poses.isEmpty else { return }
        var images = PhotoTourStore.partial(key, count: poses.count)
        photoProgress = (images.count, poses.count)
        defer { photoProgress = nil }
        // Dynamic Island: сколько кадров готово, комнаты — шаги, «живая» рулетка до расчётного окончания.
        let liveID = "walk-\(key)"
        let roomName = { (room: Int) -> String in model.map.rooms.indices.contains(room) ? model.map.rooms[room].name : "" }
        let missing = poses.indices.filter { images[$0] == nil }
        let waves = Double((missing.count + 3) / 4)
        LiveProgress.shared.start(liveID, kind: "walk", title: "Кино‑прогулка".tr, symbol: "sparkles",
                                  stage: String(format: "Готово кадров: %lld из %lld".tr, images.count, poses.count),
                                  steps: poses.map { roomName($0.room) }, expected: max(30, waves * 75), open: reopen)
        // 3D‑кадры — на iPhone (быстро), фотореализм — на сервере, по 4 одновременно.
        var pending = missing.map { (index: $0, base: stage.photoFrame(poses[$0].pose, room: poses[$0].room, device: device)) }[...]
        // Квартира: ИИ держит вид с этажа за окнами, а не дорисовывает сад.
        let prompt = PhotoTourStore.roomPrompt(for: model.floorSetting)
        let render: @MainActor (Int, UIImage) async -> (Int, UIImage?, String?) = { index, base in
            let room = poses[index].room
            let samples = model.map.rooms.indices.contains(room) ? FurniturePhotos.references(for: model.map.rooms[room].plan.proposals.last?.furniture ?? []) : []
            // Ключ задачи — кадр этой прогулки: оборвалась связь (свернули приложение) — повтор после возврата, готовый кадр бесплатно.
            do {
                let image = try await RenderRetry.run {
                    try await store.photorealRender(base, prompt: prompt, references: samples, library: .walks, requestKey: "walk:\(key):\(index)").image
                }
                return (index, image, nil)
            } catch { return (index, nil, error.localizedDescription) }
        }
        var failure: String?
        let started = Date()
        await withTaskGroup(of: (Int, UIImage?, String?).self) { group in
            for _ in 0..<4 {
                guard let item = pending.popFirst() else { break }
                group.addTask { await render(item.index, item.base) }
            }
            for await (index, image, error) in group {
                if let image {
                    images[index] = image
                    PhotoTourStore.savePartial(image, index: index, key: key)
                } else if failure == nil {
                    failure = error
                }
                photoProgress = (images.count, poses.count)
                let progress = Double(images.count) / Double(poses.count)
                LiveProgress.shared.update(liveID, stage: String(format: "Готово кадров: %lld из %lld".tr, images.count, poses.count) + " · " + roomName(poses[index].room),
                                           progress: progress, step: images.count, remaining: LiveProgress.remaining(startedAt: started, progress: progress, fallback: waves * 75))
                if let item = pending.popFirst() { group.addTask { await render(item.index, item.base) } }
            }
        }
        let frames = poses.indices.compactMap { index in images[index].map { PhotoTourFrame(image: $0, pose: poses[index].pose, room: poses[index].room) } }
        guard !frames.isEmpty else {
            note = failure
            LiveProgress.shared.finish(liveID, stage: failure ?? "Не получилось нарисовать кадры.".tr, failed: true)
            return
        }
        if frames.count == poses.count {
            PhotoTourStore.save(frames, key: key, title: title, rooms: poses.map { roomName($0.room) })
            PhotoTourStore.clearPartial(key)
            tourInfo = (true, poses.count)
            LiveProgress.shared.finish(liveID, stage: "Кадры готовы — снимаем видео".tr, action: "Открыть".tr)
            note = "Кино‑прогулка сохранена: «Снять → Кино‑прогулка» откроет её снова бесплатно. Видео 4K и кадры — там же.".tr
        } else {
            // Часть кадров не вышла — недостающие дорисуются при повторе (готовые уже оплачены).
            let text = String(format: "Готово %lld из %lld кадров. Нажмите «Снять → Кино‑прогулка» ещё раз — дорисуем только недостающие.".tr, frames.count, poses.count)
            note = text + (failure.map { " " + $0 } ?? "")
            LiveProgress.shared.finish(liveID, stage: text, failed: true, action: "Открыть".tr)
        }
        Haptics.success()
        // Кадры готовы — сразу кино.
        if frames.count == poses.count {
            let shoot = Task { await makeCine(frames: frames) }
            cineTask = shoot
            await shoot.value
        }
    }

    private func photoTourOverlay(_ p: (done: Int, total: Int)) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(Theme.mint).frame(width: 220)
            Text(String(format: "Рисуем кадры кино‑прогулки: %lld из %lld".tr, p.done, p.total)).font(.headline).foregroundStyle(.white).monospacedDigit()
            Text("Рисуем по 4 кадра одновременно — обычно 2–3 минуты. Можно свернуть приложение: кадры дорисуются, а в Dynamic Island видно, сколько осталось.").font(.footnote).foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center).padding(.horizontal, 30)
            MinimizeTaskButton { dismiss() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.85))
    }

    // MARK: Интерфейс поверх 3D

    private var hud: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { bigMap = true } } label: {
                    WalkMiniMapView(map: model.map, state: model.poseState, current: model.room,
                                    site: model.outside ? model.site : nil, target: model.guideOn ? model.goalPoint : nil)
                        .frame(width: 132, height: 132 * min(1.2, max(0.55, mapAspect)))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(5)
                        .glassCard(radius: 19)
                }
                .buttonStyle(PremiumCardPressStyle())
                .accessibilityLabel("План: нажмите, чтобы открыть и перейти в любую точку")
                Spacer()
                if model.site != nil, !model.guideOn {
                    Button {
                        Haptics.tap()
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                            if model.goal == nil { model.restartGuide() } else { model.guideOn = true }
                        }
                    } label: {
                        Label("Маршрут", systemImage: "signpost.right.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 13).frame(height: 44).background(Theme.accentGradient, in: Capsule())
                    }
                    .buttonStyle(PremiumPressStyle())
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
                VStack(spacing: 10) {
                    CircleGlassButton("xmark", label: "Закрыть") { model.stop(); dismiss() }
                    if let floors { WalkFloorPanel(floors: floors) }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8)
            // Подсказчик: авто‑прогулка идёт — как взять управление; дальше — маршрут «изнутри — наружу» по шагам.
            if model.touring {
                Label("Идёт авто‑прогулка. Коснитесь экрана или джойстика — и идите сами.", systemImage: "play.circle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .glassSurface(in: Capsule())
                    .padding(.top, 10).padding(.horizontal, 16)
                    .transition(.opacity)
            } else if model.site != nil, model.guideOn {
                WalkCoachCard(model: model)
                    .padding(.horizontal, 16).padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if let caption = model.caption {
                Text(caption).font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 16).padding(.vertical, 9).glassSurface(in: Capsule())
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if model.after, let room = model.room, model.map.rooms.indices.contains(room), model.map.rooms[room].plan.proposals.isEmpty, model.stage?.hasDesign == true {
                Text("В этой комнате ещё нет дизайна — она показана как снята. Создайте дизайн в разделе «Дизайн».").font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.ink).multilineTextAlignment(.center).padding(12)
                    .glassCard(radius: 16).padding(.top, 10).padding(.horizontal, 24)
            }
            Spacer()
            if let note { Text(note.tr).font(.caption.weight(.medium)).foregroundStyle(Theme.ink).padding(12).glassCard(radius: 16).padding(.horizontal, 16).padding(.bottom, 8) }
            if let saved {
                SavedNoticeBar(notice: saved, onShare: { video = saved.files.first.map { SharedFile(url: $0) } }, onClose: { withAnimation { self.saved = nil } })
                    .padding(.bottom, 8)
            }
            HStack(alignment: .bottom) {
                WalkJoystick { model.stick = $0 }
                Spacer()
                viewControls
            }
            .padding(.horizontal, 16).padding(.bottom, 10)
            if model.site != nil {
                WalkStopsBar(model: model).padding(.bottom, 10)
            } else if !model.windowSpots.isEmpty {
                // Квартира: вместо «выйти на улицу» — к окнам и на балкон.
                WindowStopsBar(model: model).padding(.bottom, 10)
            } else {
                Text("Тяните по экрану — смотреть, джойстик — идти. Дважды коснитесь пола — перейти туда.")
                    .font(.caption2.weight(.medium)).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .glassSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 16).padding(.bottom, 6)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: model.touring)
        .animation(.easeInOut(duration: 0.3), value: model.guideOn)
        .overlay {
            if bigMap { bigPlan }
        }
    }

    /// Справа внизу: как показывать (сейчас / дизайн, день / вечер, 3D / рендер), рендер одной кнопкой и «Снять».
    private var viewControls: some View {
        VStack(alignment: .trailing, spacing: 9) {
            // Переключатели показывают оба варианта и выбранный — не надо гадать, это состояние или действие.
            if model.stage?.hasDesign == true, !model.outside {
                segmented("Сейчас", "С дизайном", icons: ("cube", "sparkles"), right: model.after) { model.after = $0 }
            }
            segmented("День", "Вечер", icons: ("sun.max.fill", "moon.stars.fill"), right: model.evening) { value in withAnimation { model.evening = value } }
            if model.live360Ready || model.streetReady {
                segmented("3D", "Рендер 360°", icons: ("cube", "sparkles"), right: model.live360On) { value in withAnimation { model.live360On = value } }
            }
            // Рендер — там, где стоим: в доме — комнаты, на улице — фасад, терраса и двор.
            if model.outside, !model.streetReady {
                renderButton("Рендер улицы 360°", price: streetPrice, busy: streetProgress != nil) { confirmStreet = true }
            } else if !model.outside, !model.live360Ready {
                renderButton("Живой рендер 360°", price: live360Price, busy: live360Progress != nil) { confirmLive360 = true }
            }
            HStack(spacing: 8) {
                pill(model.touring ? "Стоп" : "Авто‑прогулка", icon: model.touring ? "pause.fill" : "play.fill") {
                    if model.touring { model.stopTour() } else { model.startTour() }
                }
                shootMenu
            }
        }
    }

    private func renderButton(_ title: String, price: String, busy: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .trailing, spacing: 2) {
                Label(title.tr, systemImage: "cube.transparent").font(.subheadline.weight(.bold))
                Text(price).font(.caption2.weight(.semibold)).opacity(0.85)
            }
            .foregroundStyle(Theme.onAccent).padding(.horizontal, 14).padding(.vertical, 9)
            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Theme.accent.opacity(0.32), radius: 12, y: 6)
        }
        .buttonStyle(PremiumPressStyle())
        .disabled(busy)
    }

    /// «Снять»: кино‑прогулка, фото и видео этого вида — в одном меню, чтобы не спорили с кнопкой рендера.
    private var shootMenu: some View {
        Menu {
            Section("Кино из рендеров") {
                Button { openCine() } label: { Label("Кино‑прогулка".tr + " · " + photoTourPrice, systemImage: "film.stack") }
                    .disabled(photoProgress != nil || cine.running)
            }
            Section("Фото этого вида") {
                Button { photo4K(vertical: false) } label: { Label("Фото 4K — 3840 × 2160", systemImage: "photo") }
                Button { photo4K(vertical: true) } label: { Label("Фото 4K вертикальное", systemImage: "photo.artframe") }
                Button { Task { await makeAIShot() } } label: { Label(aiShotTitle, systemImage: "wand.and.stars") }
            }
            Section("Видео прогулки") {
                Button { startExport(vertical: false, uhd: true) } label: { Label("Видео 4K 16:9 — YouTube, объявление", systemImage: "4k.tv") }
                Button { startExport(vertical: true, uhd: true) } label: { Label("Видео 4K 9:16 — Reels, Stories, TikTok", systemImage: "rectangle.portrait") }
                Button { startExport(vertical: true, uhd: false) } label: { Label("Быстрое видео 1080p — для мессенджеров", systemImage: "paperplane") }
            }
        } label: {
            Label((aiBusy ? "Рисуем…" : "Снять").tr, systemImage: "camera.fill").font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.onAccent).padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.accentGradient, in: Capsule())
                .shadow(color: Theme.accent.opacity(0.32), radius: 12, y: 6)
        }
        .disabled(aiBusy)
    }

    /// Подпись «ИИ‑кадра» с ценой: один платный кадр.
    private var aiShotTitle: String {
        let name = "ИИ‑кадр в фотокачестве".tr
        guard let credits = BillingCenter.shared.credits(for: "imageEdit"), BillingCenter.shared.me?.enabled == true else { return name }
        return name + " · " + String(format: "%lld кредитов".tr, credits)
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

    private var live360Key: String { Live360Store.key(rooms: model.map.rooms.map(\.plan)) }

    /// Цена: панорама и дорисовка пола на комнату (дорисовка — только если нужна).
    private var live360Price: String {
        let rooms = model.map.rooms.count
        // Панорама — кадр 4K: с ценой по размеру задачи он дороже обычного.
        guard let credits = BillingCenter.shared.frameCredits(resolution: "4K"), BillingCenter.shared.me?.enabled == true else {
            return String(format: "ИИ · %lld комнат · оплата один раз".tr, rooms)
        }
        return String(format: "ИИ · %lld комнат · до %lld кредитов".tr, rooms, rooms * credits * 2)
    }

    private var live360Question: String { "Живой рендер 360°".tr + " · " + live360Price }

    /// Уже оплаченный рендер 360° этой квартиры — сразу на 3D, без ИИ.
    private func loadLive360() {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice(), model.live360Materials.isEmpty else { return }
        let count = model.map.rooms.count
        guard Live360Store.exists(key: live360Key, spots: count) else { return }
        for room in 0..<count {
            guard let spot = stage.live360Spot(room), let result = Live360Store.load(key: live360Key, spot: room) else { continue }
            model.live360Materials += Live360Maker.apply(result, to: spot, device: device, mix: 1)
        }
        model.live360Ready = !model.live360Materials.isEmpty
        model.live360On = model.live360Ready
    }

    /// Каждая комната: снимок 360° на iPhone (сразу, со светом этой комнаты) → ИИ‑панорама — по 6 комнат параллельно.
    /// Быстрее, чем раньше: сначала комната, где стоим, потом ближние; каждая готовая сразу видна на прогулке (не ждём
    /// весь дом); пол под мебелью дорисовывается потом и не держит показ. Готовое сохраняется по комнатам:
    /// сбой — при повторе рисуются только недостающие, оплаченные второй раз не платятся.
    private func makeLive360() async {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice() else { return }
        model.stopTour()
        let key = live360Key
        let here = model.room ?? model.map.room(at: model.poseState.pose.point)
        let rooms = Self.live360Order(model.map.rooms.map(\.label), from: here)
        guard !rooms.isEmpty else { return }
        live360Progress = (0, rooms.count)
        defer { live360Progress = nil }
        let liveID = "live360-\(key)"
        let name = { (room: Int) -> String in model.map.rooms.indices.contains(room) ? model.map.rooms[room].name : "" }
        let parallel = 6
        LiveProgress.shared.start(liveID, kind: "walk", title: "Живой рендер 360°".tr, symbol: "sparkles",
                                  stage: String(format: "Готово комнат: %lld из %lld".tr, 0, rooms.count), steps: rooms.map(name),
                                  expected: Double((rooms.count + parallel - 1) / parallel) * 150, open: reopen)
        // Снимаем всегда дизайн и днём; вечер — потом тоном. После — всё как было.
        let wasAfter = model.after, wasEvening = model.evening, previous = model.room
        if !wasAfter { model.after = true }
        if wasEvening { model.evening = false }
        let camera = stage.camera.camera
        enum Done { case pano(Int, Live360Result?, String?), floor(Int, Live360Result?) }
        let finish: @MainActor (Int, Live360Maker.Capture, Live360Spot) async -> Done = { room, capture, spot in
            do { return .pano(room, try await Live360Maker.finish(capture, spot: spot, store: store, key: key, fillFloor: false), nil) }
            catch { return .pano(room, nil, error.localizedDescription) }
        }
        var results: [Int: Live360Result] = [:]
        var dressed: [Int: [SCNMaterial]] = [:]
        var failure: String?
        let started = Date()
        var pending = rooms[...]
        // Готовую комнату — сразу на прогулку: гуляем по ней, пока рисуются остальные.
        func show(_ room: Int, _ result: Live360Result) {
            guard let spot = stage.live360Spot(room) else { return }
            dressed[room] = Live360Maker.apply(result, to: spot, device: device, mix: 1)
            model.live360Materials = rooms.flatMap { dressed[$0] ?? [] }
            if !model.live360On { model.live360On = true } else { model.applyLive360() }
        }
        // Следующая комната: готовая — из сохранённого, новая — снимок 360° сейчас (со светом этой комнаты, по 3D:
        // уже одетые рендером соседи на время снимка — снова 3D, чтобы ИИ видел чистый эскиз).
        func next() -> (room: Int, capture: Live360Maker.Capture, spot: Live360Spot)? {
            while let room = pending.popFirst() {
                guard let spot = stage.live360Spot(room) else { continue }
                if let cached = Live360Store.load(key: key, spot: room) { results[room] = cached; show(room, cached); continue }
                stage.activate(room: room)
                let shown = model.live360On
                if shown { model.live360On = false }
                let capture = stage.withoutBeacon({ Live360Maker.capture(spot, scene: stage.scene, camera: camera, device: device) })
                if shown { model.live360On = true }
                guard let capture else { continue }
                return (room, capture, spot)
            }
            return nil
        }
        await withTaskGroup(of: Done.self) { group in
            for _ in 0..<parallel { if let item = next() { group.addTask { await finish(item.room, item.capture, item.spot) } } }
            for await done in group {
                switch done {
                case .floor(let room, let result):
                    // Пол под мебелью дорисован — обновить комнату и сохранённое.
                    if let result {
                        results[room] = result
                        Live360Store.save(result, key: key, spot: room)
                        show(room, result)
                    }
                case .pano(let room, let result, let error):
                    if let result {
                        results[room] = result
                        Live360Store.save(result, key: key, spot: room)
                        show(room, result)
                        if result.floor == nil, let spot = stage.live360Spot(room) {
                            group.addTask {
                                let floor = await Live360Maker.fillFloor(result, spot: spot, store: store, key: key)
                                return Done.floor(room, floor)
                            }
                        }
                    } else if failure == nil { failure = error }
                    live360Progress = (results.count, rooms.count)
                    let progress = Double(results.count) / Double(rooms.count)
                    LiveProgress.shared.update(liveID, stage: String(format: "Готово комнат: %lld из %lld".tr, results.count, rooms.count) + " · " + name(room),
                                               progress: progress, step: results.count, remaining: LiveProgress.remaining(startedAt: started, progress: progress, fallback: 150))
                    if let item = next() { group.addTask { await finish(item.room, item.capture, item.spot) } }
                }
            }
        }
        if !wasAfter { model.after = false }
        if wasEvening { model.evening = true }
        stage.activate(room: previous ?? model.map.room(at: model.poseState.pose.point))
        guard !model.live360Materials.isEmpty else {
            note = failure ?? "Не получилось нарисовать рендер 360°.".tr
            LiveProgress.shared.finish(liveID, stage: note ?? "", failed: true)
            return
        }
        model.live360Ready = true
        model.live360On = true
        model.applyLive360()
        Haptics.success()
        if results.count == rooms.count {
            LiveProgress.shared.finish(liveID, stage: "Рендер 360° готов — гуляйте".tr, action: "Гулять".tr)
            note = "Живой рендер 360° сохранён: в следующий раз он откроется сразу и бесплатно. «3D / Рендер 360°» — переключить вид."
        } else {
            let text = String(format: "Готово %lld из %lld комнат. Нажмите «Живой рендер 360°» ещё раз — дорисуем только недостающие.".tr, results.count, rooms.count)
            note = text + (failure.map { " " + $0 } ?? "")
            LiveProgress.shared.finish(liveID, stage: text, failed: true, action: "Открыть".tr)
            model.live360Ready = false // кнопка останется: дорисовать недостающие
        }
    }

    /// Порядок комнат рендера: сначала та, где стоим, потом ближние — первая готовая видна там, где смотрят.
    static func live360Order(_ labels: [PlanPoint], from here: Int?) -> [Int] {
        guard let here, labels.indices.contains(here) else { return Array(labels.indices) }
        let origin = labels[here]
        return labels.indices.sorted { a, b in
            let da = hypot(labels[a].x - origin.x, labels[a].y - origin.y), db = hypot(labels[b].x - origin.x, labels[b].y - origin.y)
            return da == db ? a < b : da < db
        }
    }

    // MARK: Рендер улицы 360°

    private var streetKey: String { live360Key + "-street" }

    private var streetPrice: String {
        let spots = model.site?.renderSpots(map: model.map).count ?? 0
        guard let credits = BillingCenter.shared.frameCredits(resolution: "4K"), BillingCenter.shared.me?.enabled == true else {
            return String(format: "ИИ · %lld ракурсов 360° · оплата один раз".tr, spots)
        }
        return String(format: "ИИ · %lld ракурсов 360° · %lld кредитов".tr, spots, spots * credits)
    }

    private var streetQuestion: String { "Рендер улицы 360°".tr + " · " + streetPrice }

    /// Уже оплаченный рендер улицы — сразу на фасад, террасу и двор.
    private func loadStreet360() {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice(), model.streetMaterials.isEmpty else { return }
        let key = streetKey, spots = stage.streetSpots()
        guard !spots.isEmpty, Live360Store.exists(key: key, spots: spots.count) else { return }
        let shots = spots.compactMap { spot in Live360Store.load(key: key, spot: spot.id).map { (result: $0, spot: spot) } }
        guard shots.count == spots.count else { return }
        model.streetMaterials = Live360Maker.applyMulti(shots, to: stage.streetRoots, device: device, mix: 1)
        model.streetReady = true
        model.live360On = true
    }

    /// Точки вокруг дома: снимки 360° на iPhone → ИИ‑панорамы → на фасад, террасу и двор. Готовое сохраняется по точкам.
    private func makeStreet360() async {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice() else { return }
        model.stopTour()
        note = nil
        let key = streetKey, spots = stage.streetSpots()
        guard !spots.isEmpty else { return }
        streetProgress = (0, spots.count)
        defer { streetProgress = nil }
        // Снимаем днём и в 3D‑виде; после — как было.
        let wasEvening = model.evening, wasOn = model.live360On
        if wasEvening { model.evening = false }
        if wasOn { model.live360On = false }
        let camera = stage.camera.camera
        var results: [Int: Live360Result] = [:]
        var jobs: [(Live360Spot, Live360Maker.Capture)] = []
        for spot in spots {
            if let cached = Live360Store.load(key: key, spot: spot.id) { results[spot.id] = cached; continue }
            let capture = stage.withoutBeacon { Live360Maker.capture(spot, scene: stage.scene, camera: camera, device: device) }
            if let capture { jobs.append((spot, capture)) }
        }
        if wasEvening { model.evening = true }
        if wasOn { model.live360On = true }
        streetProgress = (results.count, spots.count)
        let liveID = "street360-\(key)"
        LiveProgress.shared.start(liveID, kind: "walk", title: "Улица в 360°".tr, symbol: "house.fill",
                                  stage: String(format: "Готово ракурсов: %lld из %lld".tr, results.count, spots.count),
                                  steps: spots.map(\.title), expected: 90, open: reopen)
        let finish: @MainActor (Live360Spot, Live360Maker.Capture) async -> (Int, Live360Result?, String?) = { spot, capture in
            do { return (spot.id, try await Live360Maker.finish(capture, spot: spot, store: store, key: key), nil) }
            catch { return (spot.id, nil, error.localizedDescription) }
        }
        var failure: String?
        var pending = jobs[...]
        await withTaskGroup(of: (Int, Live360Result?, String?).self) { group in
            for _ in 0..<3 { if let job = pending.popFirst() { group.addTask { await finish(job.0, job.1) } } }
            for await (id, result, error) in group {
                if let result { results[id] = result; Live360Store.save(result, key: key, spot: id) } else if failure == nil { failure = error }
                streetProgress = (results.count, spots.count)
                LiveProgress.shared.update(liveID, stage: String(format: "Готово ракурсов: %lld из %lld".tr, results.count, spots.count),
                                           progress: Double(results.count) / Double(max(1, spots.count)), remaining: nil)
                if let job = pending.popFirst() { group.addTask { await finish(job.0, job.1) } }
            }
        }
        let shots = spots.compactMap { spot in results[spot.id].map { (result: $0, spot: spot) } }
        guard shots.count == spots.count else {
            note = failure ?? String(format: "Готово %lld из %lld ракурсов — нажмите ещё раз, дорисуем недостающие.".tr, shots.count, spots.count)
            LiveProgress.shared.finish(liveID, stage: note ?? "", failed: true, action: "Открыть".tr)
            return
        }
        LiveProgress.shared.finish(liveID, stage: "Улица в 360° готова — гуляйте".tr, action: "Гулять".tr)
        model.streetMaterials = Live360Maker.applyMulti(shots, to: stage.streetRoots, device: device, mix: 1)
        model.streetReady = true
        model.live360On = true
        store.registerMeaningfulAction()
        Haptics.success()
        note = "Улица сохранена: в следующий раз она откроется сразу и бесплатно. «3D / Рендер 360°» — переключить вид."
    }

    private func streetOverlay(_ p: (done: Int, total: Int)) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(Theme.mint).frame(width: 220)
            Text(String(format: "Рисуем улицу 360°: %lld из %lld ракурсов".tr, p.done, p.total)).font(.headline).foregroundStyle(.white).monospacedDigit()
            Text("iPhone снимает дом с участком в 360° по 3D‑модели, ИИ рисует фасад, террасу и двор фотореалистично — около минуты. Можно свернуть приложение: прогресс — в Dynamic Island.")
                .font(.footnote).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center).padding(.horizontal, 30)
            MinimizeTaskButton { dismiss() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.6).ignoresSafeArea())
    }

    @ViewBuilder private func live360Overlay(_ p: (done: Int, total: Int)) -> some View {
        if p.done > 0 {
            // Первые комнаты готовы — гуляем по ним: вместо затемнения — плашка сверху, прогулка не перекрыта.
            VStack {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text(String(format: "Рендер 360°: готово %lld из %lld — гуляйте, остальные дорисуются".tr, p.done, p.total))
                        .font(.footnote.weight(.semibold)).foregroundStyle(.white).monospacedDigit().lineLimit(2)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.black.opacity(0.55), in: Capsule())
                .padding(.top, 150)
                Spacer()
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        } else {
            live360Waiting(p)
        }
    }

    private func live360Waiting(_ p: (done: Int, total: Int)) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(Theme.mint).frame(width: 220)
            Text(String(format: "Рисуем рендер 360°: %lld из %lld комнат".tr, p.done, p.total)).font(.headline).foregroundStyle(.white).monospacedDigit()
            Text("iPhone снимает каждую комнату в 360° по 3D‑модели, ИИ рисует её фотореалистично — по 6 комнат одновременно. Готовые комнаты появляются сразу — можно гулять по ним. Свернули приложение — прогресс в Dynamic Island.")
                .font(.footnote).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center).padding(.horizontal, 30)
            MinimizeTaskButton { dismiss() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.6).ignoresSafeArea())
    }

    /// Готовые кадры и число ракурсов — считаются один раз при открытии (не на каждом кадре прогулки).
    private var photoTourReady: Bool { tourInfo?.ready ?? false }
    private var photoTourCount: Int { tourInfo?.count ?? 0 }

    /// Цена фотореалистичной прогулки под кнопкой: «8 кадров · 16 кредитов» (готовые кадры — бесплатно).
    private var photoTourPrice: String {
        if photoTourReady {
            return cineReady ? "Готово — смотреть бесплатно".tr : "Кадры готовы — снять видео, ~1 мин, бесплатно".tr
        }
        let count = photoTourCount
        guard let credits = BillingCenter.shared.credits(for: "imageEdit"), BillingCenter.shared.me?.enabled == true else {
            return String(format: "ИИ · %lld кадров и видео".tr, count)
        }
        return String(format: "ИИ · %lld кадров · %lld кредитов".tr, count, count * credits)
    }

    /// Два варианта рядом, выбранный подсвечен.
    private func segmented(_ left: String, _ right: String, icons: (String, String), right isRight: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 0) {
            segment(left, icon: icons.0, on: !isRight) { set(false) }
            segment(right, icon: icons.1, on: isRight) { set(true) }
        }
        .padding(3)
        .glassSurface(in: Capsule())
    }

    private func segment(_ text: String, icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(text.tr, systemImage: icon).font(.caption.weight(.bold))
                .foregroundStyle(on ? Theme.onAccent : Theme.inkSecondary)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(on ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), in: Capsule())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func pill(_ text: String, icon: String, filled: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(text.tr, systemImage: icon).font(.subheadline.weight(.semibold))
                .foregroundStyle(filled ? Theme.onAccent : Theme.ink)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(filled ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), in: Capsule())
                .glassSurface(in: Capsule())
        }
        .buttonStyle(PremiumPressStyle())
    }

    /// Большой план: касание — перейти в эту точку.
    private var bigPlan: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { withAnimation { bigMap = false } }
            VStack(spacing: 12) {
                GeometryReader { geo in
                    WalkMiniMapView(map: model.map, state: model.poseState, current: model.room, labels: true,
                                    site: model.site, target: model.guideOn ? model.goalPoint : nil)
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
                Label("Коснитесь места на плане — перейдём туда", systemImage: "hand.tap.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            }
            .padding(12)
            .glassCard(radius: 28)
            .padding(18)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }

    private func exportOverlay(_ progress: Double) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: progress).tint(Theme.mint).frame(width: 220)
            Text("Снимаем видео прогулки…".tr + " \(Int(progress * 100)) %").font(.headline).foregroundStyle(.white).monospacedDigit()
            Text("Всё считается на iPhone — бесплатно. 4K — 2–5 минут, не сворачивайте приложение.").font(.footnote).foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center).padding(.horizontal, 30)
            Button { Haptics.tap(); exportTask?.cancel() } label: {
                Text("Отмена").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 22).padding(.vertical, 11)
                    .background(Color.white.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.85))
    }

    // MARK: Видео и ИИ‑кадр

    /// Фото текущего вида в 4K: тот же 3D, отрисованный на iPhone в 3840 × 2160 со сглаживанием 4×.
    private func photo4K(vertical: Bool) {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.camera
        let size = vertical ? CGSize(width: 2160, height: 3840) : CGSize(width: 3840, height: 2160)
        let image = stage.withoutBeacon { renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X) }
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — 4K.jpg")
        guard let data = image.jpegData(compressionQuality: 0.93), (try? data.write(to: url)) != nil else { note = "Не получилось сохранить фото."; return }
        Haptics.success()
        store.track("walkthrough_photo4k")
        // Фото — в «Мои файлы» и сразу в «Фото» (раньше — только окно «Поделиться» и временная папка).
        MyFiles.add(image, to: .photos, title: title)
        Task {
            if await MediaSaver.save(images: [image]) {
                withAnimation { saved = SavedNotice(text: "Фото 4K сохранено в «Фото» и в «Мои файлы».".tr, files: [url]) }
            } else {
                note = "Нет доступа к «Фото» — фото есть в «Профиль → Мои файлы», можно отправить оттуда.".tr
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
        defer { exporting = nil; model.resume() }
        do {
            let url = try await WalkthroughVideo.render(map: model.map, bodies: model.bodies, shots: model.shots, after: model.after, evening: model.evening,
                                                        vertical: vertical, uhd: uhd, title: title, setting: model.setting) { exporting = $0 }
            Haptics.success()
            store.track("walkthrough_video")
            store.registerMeaningfulAction()
            // Видео — в «Мои файлы» и сразу в «Фото»; отправить — кнопкой рядом с подтверждением.
            MyFiles.add(file: url, to: .videos, title: title)
            if await MediaSaver.save(videos: [url]) {
                withAnimation { saved = SavedNotice(text: "Видео сохранено в «Фото» и в «Мои файлы».".tr, files: [url]) }
            } else {
                note = "Нет доступа к «Фото» — видео есть в «Профиль → Мои файлы», можно отправить оттуда.".tr
                video = SharedFile(url: url)
            }
        } catch is CancellationError {
            note = "Съёмка видео отменена.".tr
        } catch {
            note = error.localizedDescription
        }
    }

    private func makeAIShot() async {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice() else { return }
        aiBusy = true; note = nil
        defer { aiBusy = false }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.camera
        let frame = stage.withoutBeacon { renderer.snapshot(atTime: 0, with: CGSize(width: 2048, height: 1536), antialiasingMode: .multisampling4X) }
        let prompt = "Turn this 3D render into a photorealistic high-end interior photograph: real materials and textures, soft natural daylight from the windows, realistic lamps and shadows, professional real-estate photography. Keep the exact room geometry, walls, windows, doors, furniture positions and colors."
        do {
            aiShot = try await store.photorealRender(frame, prompt: prompt).image
            Haptics.success()
        } catch { note = error.localizedDescription }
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
    @MainActor static func render(map: WalkMap, bodies: [WallBody]?, shots: [WalkShot], after: Bool, evening: Bool, vertical: Bool, uhd: Bool = true, title: String,
                                  setting: ObjectSetting = .demoHouse, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        guard let device = MTLCreateSystemDefaultDevice() else { throw Failure.gpu }
        let long: CGFloat = uhd ? 3840 : 1920, short: CGFloat = uhd ? 2160 : 1080
        let size = vertical ? CGSize(width: short, height: long) : CGSize(width: long, height: short)
        let fps = 30
        let stage = WalkthroughStage(map: map, bodies: bodies, setting: setting)
        stage.setAfter(after)
        stage.setEvening(evening)
        stage.camera.camera?.fieldOfView = vertical ? 64 : 80
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.camera

        let safe = title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — \("прогулка".tr)\(uhd ? " 4K" : "")\(vertical ? " 9x16" : "").mp4")
        try? FileManager.default.removeItem(at: url)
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
                try? FileManager.default.removeItem(at: url)
                throw CancellationError()
            }
            if f.shot != shown { shown = f.shot; captionStart = t }
            stage.place(f.pose)
            stage.activate(room: shots[f.shot].room)
            // В 4K пикселей вчетверо больше — сглаживания 2× достаточно, ролик готов вдвое быстрее.
            let image = renderer.snapshot(atTime: t, with: size, antialiasingMode: uhd ? .multisampling2X : .multisampling4X)
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 3_000_000) }
            guard let pool = adaptor.pixelBufferPool else { throw Failure.writer }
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
        mark.draw(at: CGPoint(x: size.width - markSize.width - 44 * unit, y: size.height - markSize.height - (vertical ? 140 : 40) * unit))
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
        mark.draw(at: CGPoint(x: size.width - markSize.width - 44 * unit, y: size.height - markSize.height - (vertical ? 140 : 40) * unit))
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

struct WalkthroughHeroCard: View {
    var subtitle: String
    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile("figure.walk", palette: .green, size: 54)
            VStack(alignment: .leading, spacing: 5) {
                Text("Прогулка").font(.system(.title3, design: .default, weight: .heavy)).foregroundStyle(Theme.ink)
                Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) { chip("Кино‑прогулка"); chip("Мини‑карта"); chip("3D") }
            }
            Spacer(minLength: 0)
            Image(systemName: "play.circle.fill").font(.system(size: 34)).foregroundStyle(Theme.accent)
                .symbolRenderingMode(.hierarchical)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 22)
    }
    private func chip(_ text: String) -> some View {
        Text(text.tr).font(.caption2.weight(.bold)).foregroundStyle(Theme.accent)
            .padding(.horizontal, 8).padding(.vertical, 4).background(Theme.accentTint, in: Capsule())
    }
}
