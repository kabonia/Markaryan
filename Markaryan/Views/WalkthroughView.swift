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

    init(map: WalkMap, bodies: [WallBody]?, scannedVariant: Bool = true) {
        self.map = map
        hasDesign = map.rooms.contains { !$0.plan.proposals.isEmpty }
        for (index, room) in map.rooms.enumerated() {
            let body = bodies.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            let (group, light) = Self.group(Room3DBuilder.scene(plan: room.plan, proposal: room.plan.proposals.last, mode: .interior, walk: true, body: body), keepLights: true)
            design.append(group); lights.append(light)
            scene.rootNode.addChildNode(group)
            scene.rootNode.addChildNode(light)
            light.isHidden = true
            if hasDesign && scannedVariant {
                let (asIs, _) = Self.group(Room3DBuilder.scene(plan: room.plan, proposal: nil, mode: .interior, walk: true, body: body), keepLights: false)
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
        Self.sharpen(scene.rootNode)
        // Земля вокруг дома — её видно в окна.
        let ground = SCNFloor()
        ground.reflectivity = 0
        let grass = SCNMaterial(); grass.lightingModel = .physicallyBased
        grass.diffuse.contents = UIColor(red: 0.42, green: 0.47, blue: 0.33, alpha: 1); grass.roughness.contents = 1
        ground.materials = [grass]
        let groundNode = SCNNode(geometry: ground); groundNode.position.y = -0.06
        scene.rootNode.addChildNode(groundNode)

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
        setEvening(false)
    }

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
        scene.background.contents = Self.sky(evening: value)
        scene.lightingEnvironment.contents = Self.sky(evening: value)
        scene.lightingEnvironment.intensity = value ? 0.06 : 0.42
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
                           references: FurniturePhotos.references(for: plan.proposals.last?.furniture ?? []))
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
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 2048, height: 1536), antialiasingMode: .multisampling4X)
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
        func flat(_ color: UIColor) -> UIImage { UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { ctx in color.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64)) } }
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

    func applyLive360() {
        guard !live360Materials.isEmpty else { return }
        Live360Maker.set(live360Materials, mix: live360On ? 1 : 0, evening: evening)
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

    init(map: WalkMap, bodies: [WallBody]?) {
        self.map = map
        self.bodies = bodies
        shots = map.tour()
        if let first = shots.first { poseState.pose = first.from }
    }

    func build() async {
        guard stage == nil else { return }
        await Task.yield()
        let built = WalkthroughStage(map: map, bodies: bodies)
        built.place(poseState.pose)
        built.activate(room: map.room(at: poseState.pose.point) ?? shots.first?.room)
        stage = built
        room = nil
        resume()
        startTour()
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
                pose = WalkPose(x: g.from.x + (g.to.x - g.from.x) * u, y: g.from.y + (g.to.y - g.from.y) * u, yaw: g.from.yaw + turn * u, pitch: pose.pitch)
            }
            glide = g.t >= g.duration ? nil : g
            if glide == nil { dark = 0 }
        } else if stick != .zero {
            let speed = 1.4 * dt
            let forward = pose.direction, side = PlanPoint(x: -forward.y, y: forward.x)
            let d = forward * (-Double(stick.dy) * speed) + side * (Double(stick.dx) * speed)
            let next = map.move(from: pose.point, by: d)
            pose.x = next.x; pose.y = next.y
        } else {
            return
        }
        poseState.pose = pose
        stage.place(pose)
        if let r = map.room(at: pose.point), r != room { setRoom(r) }
    }

    private func setRoom(_ r: Int) {
        room = r
        stage?.activate(room: r)
        let item = map.rooms[r]
        showCaption(item.name + " · " + Units.area(item.area))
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
        pose.pitch = min(0.55, max(-0.65, pose.pitch - dy * 0.0045))
        poseState.pose = pose
        stage?.place(pose)
    }

    /// Подойти к точке: по прямой, если путь свободен; иначе — переход с затемнением.
    func go(to target: PlanPoint) {
        stopTour()
        let from = poseState.pose
        guard map.room(at: target) != nil else { return }
        var spot = target
        if map.clearance(spot) < WalkMap.radius {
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
    static func transform(_ map: WalkMap, in rect: CGRect, margin: CGFloat) -> (scale: CGFloat, origin: CGPoint) {
        let b = map.bounds
        let w = max(0.5, b.maxX - b.minX), h = max(0.5, b.maxY - b.minY)
        let scale = min((rect.width - 2 * margin) / CGFloat(w), (rect.height - 2 * margin) / CGFloat(h))
        let origin = CGPoint(x: rect.midX - CGFloat(w) * scale / 2 - CGFloat(b.minX) * scale, y: rect.midY - CGFloat(h) * scale / 2 - CGFloat(b.minY) * scale)
        return (scale, origin)
    }

    static func plan(_ p: CGPoint, _ map: WalkMap, in rect: CGRect, margin: CGFloat) -> PlanPoint {
        let t = transform(map, in: rect, margin: margin)
        return PlanPoint(x: Double((p.x - t.origin.x) / t.scale), y: Double((p.y - t.origin.y) / t.scale))
    }

    static func draw(_ cg: CGContext, rect: CGRect, map: WalkMap, pose: WalkPose?, current: Int?, labels: Bool, line: CGFloat = 1.4) {
        let t = transform(map, in: rect, margin: max(8, rect.width * 0.06))
        func p(_ q: PlanPoint) -> CGPoint { CGPoint(x: t.origin.x + CGFloat(q.x) * t.scale, y: t.origin.y + CGFloat(q.y) * t.scale) }
        cg.saveGState()
        let frame = UIBezierPath(roundedRect: rect, cornerRadius: min(16, rect.width * 0.08))
        cg.addPath(frame.cgPath); cg.clip()
        cg.setFillColor(paper.cgColor); cg.fill(rect)
        // Сетка 1 м.
        cg.setStrokeColor(UIColor.white.withAlphaComponent(0.06).cgColor); cg.setLineWidth(0.5)
        let b = map.bounds
        var gx = floor(b.minX) - 1
        while gx <= b.maxX + 1 { cg.move(to: p(PlanPoint(x: gx, y: b.minY - 1))); cg.addLine(to: p(PlanPoint(x: gx, y: b.maxY + 1))); gx += 1 }
        var gy = floor(b.minY) - 1
        while gy <= b.maxY + 1 { cg.move(to: p(PlanPoint(x: b.minX - 1, y: gy))); cg.addLine(to: p(PlanPoint(x: b.maxX + 1, y: gy))); gy += 1 }
        cg.strokePath()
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
    var body: some View {
        Canvas { context, size in
            context.withCGContext { cg in
                WalkMiniMap.draw(cg, rect: CGRect(origin: .zero, size: size), map: map, pose: state.pose, current: current, labels: labels, line: labels ? 2 : 1.3)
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
            Circle().fill(.black.opacity(0.28)).overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
            Circle().fill(.white.opacity(0.9)).frame(width: 46, height: 46).shadow(color: .black.opacity(0.3), radius: 6)
                .overlay(Image(systemName: "figure.walk").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.paperInk))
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
    @State private var confirmCine: [PhotoTourFrame]?
    @State private var cineCover: CineCover?
    @StateObject private var cine = CineWalkMaker()
    /// Есть ли готовые кадры фотореалистичной прогулки и сколько ракурсов — для подписи на кнопке.
    @State private var tourInfo: (ready: Bool, count: Int)?
    /// Прогулка по готовому рендеру (главный режим, когда кадры есть).
    @State private var renderWalk: RenderWalkCover?
    /// Предложение создать прогулку по рендеру — при первом открытии, если кадров ещё нет.
    @State private var startCard = false
    @State private var live360Progress: (done: Int, total: Int)?
    @State private var confirmLive360 = false
    struct RenderWalkCover: Identifiable { let id = UUID(); let frames: [PhotoTourFrame]; var justSaved = false }
    struct PhotoTourCover: Identifiable { let id = UUID(); let frames: [PhotoTourFrame] }
    struct CineCover: Identifiable { let id = UUID(); let video: URL; let track: CineTrack?; let frames: [PhotoTourFrame] }
    /// Кино‑прогулку снимает сам iPhone (глубина кадров — нейросетью на iPhone).
    private var cineAvailable: Bool { true }

    /// Для «Открыть» с плашки задач: тот же экран прогулки (готовый тур и 360° подхватываются из сохранённого).
    private let reopenBodies: [WallBody]?

    init(map: WalkMap, bodies: [WallBody]?, title: String) {
        _model = StateObject(wrappedValue: WalkthroughModel(map: map, bodies: bodies))
        self.title = title
        reopenBodies = bodies
    }

    /// Вернуться к этой прогулке с плашки задач (экран свернули, задача дорисовалась).
    private var reopen: @MainActor () -> Void {
        let map = model.map, bodies = reopenBodies, title = title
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
            if startCard && photoProgress == nil && cine.progress == nil { startCardView }
            if let exporting { exportOverlay(exporting) }
            if let photoProgress { photoTourOverlay(photoProgress) }
            if let live360Progress { live360Overlay(live360Progress) }
            if let progress = cine.progress { CineWalkProgressOverlay(progress: progress, stage: cine.stage) }
        }
        .statusBarHidden()
        .task {
            let key = PhotoTourStore.key(model.map)
            tourInfo = (PhotoTourStore.exists(key), PhotoTourStore.poses(model.map).count)
            // Гуляем по готовому рендеру: кадры есть — сразу они; нет — сначала предложение их сделать.
            // Прогулка открывается сразу с джойстиком: фото‑тур по точкам убран, кино снимается отдельно.
            await model.build()
            loadLive360()
        }
        .onDisappear { model.stop() }
        .sheet(item: $video) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: Binding(get: { aiShot != nil }, set: { if !$0 { aiShot = nil } })) {
            if let aiShot { NavigationStack { RenderResultView(image: aiShot, title: title) } }
        }
        .featureIntro(.walkthrough)
        .fullScreenCover(item: $photoTour) { cover in PhotoTourScreen(frames: cover.frames, map: model.map, title: title) }
        .fullScreenCover(item: $renderWalk) { cover in
            RenderWalkView(frames: cover.frames, map: model.map, title: title,
                           onCine: { Task { await makeCine(frames: cover.frames) } }, onModel: {}, justSaved: cover.justSaved)
        }
        .fullScreenCover(item: $cineCover) { cover in
            CineWalkScreen(video: cover.video, track: cover.track, map: model.map, frames: cover.frames, title: title, key: PhotoTourStore.key(model.map))
        }
        .confirmationDialog(photoTourQuestion, isPresented: $confirmPhotoTour, titleVisibility: .visible) {
            Button("Снять кино‑прогулку") { Task { await makePhotoTour() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("ИИ отрисует ракурсы комнат в фотокачестве, и вы пройдёте по ним, как по готовому интерьеру. Кадры сохранятся на iPhone — повторно смотреть бесплатно.")
        }
        .confirmationDialog(live360Question, isPresented: $confirmLive360, titleVisibility: .visible) {
            Button("Сделать живой рендер 360°") { Task { await makeLive360() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("В каждой комнате ИИ нарисует фотореалистичную панораму строго по вашей 3D‑модели, и вы будете ходить по ней джойстиком: стены, мебель и окна — как на рендере, ничего не гнётся. Оплата один раз: дальше открывается бесплатно.")
        }
        .confirmationDialog(cineQuestion, isPresented: Binding(get: { confirmCine != nil }, set: { if !$0 { confirmCine = nil } }), titleVisibility: .visible) {
            Button("Снять кино‑прогулку") { if let frames = confirmCine { Task { await makeCine(frames: frames) } } }
            Button("Смотреть фото‑тур") { if let frames = confirmCine { photoTour = PhotoTourCover(frames: frames) } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Кадры уже готовы: iPhone превратит их в видео с живым движением камеры. Около минуты, бесплатно.")
        }
    }

    private var cineQuestion: String { "Кино‑прогулка 4K".tr }

    private var photoTourQuestion: String {
        let count = PhotoTourStore.poses(model.map).count
        // Уже нарисованные в прошлый раз кадры оплачены — платятся только недостающие.
        let missing = max(0, count - PhotoTourStore.partialCount(PhotoTourStore.key(model.map), count: count))
        let value = "\n" + "Оплата один раз: прогулка сохранится — гулять по ней, снимать видео 4K и отправлять клиенту ссылкой бесплатно.".tr
        guard let credits = BillingCenter.shared.credits(for: "imageEdit"), BillingCenter.shared.me?.enabled == true else {
            return String(format: "Прогулка по рендеру: %lld кадров".tr, count) + value
        }
        return String(format: "Прогулка по рендеру: %lld кадров — %lld кредитов".tr, missing, missing * credits) + value
    }

    /// Фотореалистичная прогулка: готовое видео — сразу смотреть; есть кадры — снять видео или смотреть фото‑тур; иначе — всё с нуля.
    /// Кино‑прогулка: кадры уже есть — iPhone сразу снимает видео; нет — сначала рисуем кадры, затем видео.
    private func openCine() {
        if let cached = PhotoTourStore.load(PhotoTourStore.key(model.map)) { Task { await makeCine(frames: cached) } }
        else { confirmPhotoTour = true }
    }

    private func openPhotoTour() {
        let key = PhotoTourStore.key(model.map)
        if let cached = PhotoTourStore.load(key) {
            renderWalk = RenderWalkCover(frames: cached)
        } else {
            confirmPhotoTour = true
        }
    }

    /// Кадры → iPhone снимает кино‑прогулку; не вышло — показываем хотя бы фото‑тур.
    private func makeCine(frames: [PhotoTourFrame]) async {
        model.stopTour()
        do {
            let result = try await cine.make(key: PhotoTourStore.key(model.map), frames: frames, map: model.map, title: title)
            store.registerMeaningfulAction()
            cineCover = CineCover(video: result.video, track: result.track, frames: result.frames)
        } catch {
            note = error.localizedDescription
            HelperCenter.shared.failed(error, action: "Кино‑прогулка")
            photoTour = PhotoTourCover(frames: frames)
        }
    }

    /// Ракурсы комнат из 3D → ИИ‑фотореализм → фото‑тур (кадры сохраняются, повторный просмотр бесплатный).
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
        LiveProgress.shared.start(liveID, kind: "walk", title: "Прогулка по рендеру".tr, symbol: "sparkles",
                                  stage: String(format: "Готово кадров: %lld из %lld".tr, images.count, poses.count),
                                  steps: poses.map { roomName($0.room) }, expected: max(30, waves * 75), open: reopen)
        // 3D‑кадры — на iPhone (быстро), фотореализм — на сервере, по 4 одновременно.
        var pending = missing.map { (index: $0, base: stage.photoFrame(poses[$0].pose, room: poses[$0].room, device: device)) }[...]
        let render: @MainActor (Int, UIImage) async -> (Int, UIImage?, String?) = { index, base in
            let room = poses[index].room
            let samples = model.map.rooms.indices.contains(room) ? FurniturePhotos.references(for: model.map.rooms[room].plan.proposals.last?.furniture ?? []) : []
            // Ключ задачи — кадр этой прогулки: оборвалась связь (свернули приложение) — повтор после возврата, готовый кадр бесплатно.
            do {
                let image = try await RenderRetry.run {
                    try await store.photorealRender(base, prompt: PhotoTourStore.interiorPrompt, references: samples, library: .walks, requestKey: "walk:\(key):\(index)").image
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
            LiveProgress.shared.finish(liveID, stage: "Прогулка готова — можно гулять".tr, action: "Гулять".tr)
            note = "Прогулка сохранена в этой квартире: «Прогулка по рендеру» откроет её снова бесплатно. Видео и кадры — в меню прогулки, сохраняются в «Фото».".tr
        } else {
            // Часть кадров не вышла — гуляем по готовым, недостающие дорисуются при повторе (готовые уже оплачены).
            let text = String(format: "Готово %lld из %lld кадров. Нажмите «Прогулка по рендеру» ещё раз — дорисуем только недостающие.".tr, frames.count, poses.count)
            note = text + (failure.map { " " + $0 } ?? "")
            LiveProgress.shared.finish(liveID, stage: text, failed: true, action: "Открыть".tr)
        }
        Haptics.success()
        // Кадры готовы — сразу кино; фото‑тур по точкам больше не показываем.
        if frames.count == poses.count { await makeCine(frames: frames) }
    }

    private func photoTourOverlay(_ p: (done: Int, total: Int)) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(Theme.goldLight).frame(width: 220)
            Text(String(format: "Рисуем фото‑тур: %lld из %lld".tr, p.done, p.total)).font(.headline).foregroundStyle(.white).monospacedDigit()
            Text("Рисуем по 4 кадра одновременно — обычно 2–3 минуты. Можно свернуть приложение: прогулка дорисуется, а в Dynamic Island видно, сколько осталось.").font(.footnote).foregroundStyle(.white.opacity(0.7))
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
                    WalkMiniMapView(map: model.map, state: model.poseState, current: model.room)
                        .frame(width: 150, height: 150 * min(1.2, max(0.55, mapAspect)))
                        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                }
                .buttonStyle(PremiumCardPressStyle())
                .accessibilityLabel("План: нажмите, чтобы открыть и перейти в любую точку")
                Spacer()
                Button { model.stop(); dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle())
                }
                .accessibilityLabel("Закрыть")
            }
            .padding(.horizontal, 16).padding(.top, 8)
            if let caption = model.caption {
                Text(caption).font(.system(.headline, design: .default, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 9).background(.black.opacity(0.45), in: Capsule())
                    .padding(.top, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if model.after, let room = model.room, model.map.rooms.indices.contains(room), model.map.rooms[room].plan.proposals.isEmpty, model.stage?.hasDesign == true {
                Text("В этой комнате ещё нет дизайна — она показана как снята. Создайте дизайн в разделе «Дизайн».").font(.caption.weight(.semibold))
                    .foregroundStyle(.white).multilineTextAlignment(.center).padding(10)
                    .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)).padding(.top, 10).padding(.horizontal, 24)
            }
            Spacer()
            if let note { Text(note.tr).font(.caption).foregroundStyle(.white).padding(10).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)).padding(.bottom, 8) }
            if let saved {
                SavedNoticeBar(notice: saved, onShare: { video = saved.files.first.map { SharedFile(url: $0) } }, onClose: { withAnimation { self.saved = nil } })
                    .padding(.bottom, 8)
            }
            HStack(alignment: .bottom) {
                WalkJoystick { model.stick = $0 }
                Spacer()
                VStack(alignment: .trailing, spacing: 10) {
                    // Переключатели показывают оба варианта и выбранный — не надо гадать, это состояние или действие.
                    if model.stage?.hasDesign == true {
                        segmented("Сейчас", "С дизайном", icons: ("cube", "sparkles"), right: model.after) { model.after = $0 }
                    }
                    segmented("День", "Вечер", icons: ("sun.max.fill", "moon.stars.fill"), right: model.evening) { value in withAnimation { model.evening = value } }
                    pill(model.touring ? "Остановить тур" : "Авто‑тур по комнатам", icon: model.touring ? "pause.fill" : "play.fill") {
                        if model.touring { model.stopTour() } else { model.startTour() }
                    }
                    if model.live360Ready {
                        segmented("3D", "Рендер 360°", icons: ("cube", "sparkles"), right: model.live360On) { value in withAnimation { model.live360On = value } }
                    } else {
                        Button { Haptics.tap(); confirmLive360 = true } label: {
                            VStack(alignment: .trailing, spacing: 2) {
                                Label("Живой рендер 360°", systemImage: "cube.transparent").font(.subheadline.weight(.bold))
                                Text(live360Price).font(.caption2.weight(.semibold)).opacity(0.85)
                            }
                            .foregroundStyle(Theme.onAccent).padding(.horizontal, 14).padding(.vertical, 9)
                            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(PremiumPressStyle())
                        .disabled(live360Progress != nil)
                    }
                    Button { Haptics.tap(); openCine() } label: {
                        VStack(alignment: .trailing, spacing: 2) {
                            Label("Кино‑прогулка", systemImage: "film.stack").font(.subheadline.weight(.bold))
                            Text(photoTourPrice).font(.caption2.weight(.semibold)).opacity(0.85)
                        }
                        .foregroundStyle(Theme.onAccent).padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(PremiumPressStyle())
                    .disabled(photoProgress != nil || cine.progress != nil)
                    Menu {
                        Section("Фото этого вида") {
                            Button { photo4K(vertical: false) } label: { Label("Фото 4K — 3840 × 2160", systemImage: "photo") }
                            Button { photo4K(vertical: true) } label: { Label("Фото 4K вертикальное", systemImage: "photo.artframe") }
                            Button { Task { await makeAIShot() } } label: { Label("ИИ‑кадр в фотокачестве", systemImage: "wand.and.stars") }
                        }
                        Section("Видео тура") {
                            Button { Task { await export(vertical: false, uhd: true) } } label: { Label("Видео 4K 16:9 — YouTube, объявление", systemImage: "4k.tv") }
                            Button { Task { await export(vertical: true, uhd: true) } } label: { Label("Видео 4K 9:16 — Reels, Stories, TikTok", systemImage: "rectangle.portrait") }
                            Button { Task { await export(vertical: true, uhd: false) } } label: { Label("Быстрое видео 1080p — для мессенджеров", systemImage: "paperplane") }
                        }
                    } label: {
                        Label((aiBusy ? "Рисуем…" : "Видео и кадры").tr, systemImage: "video.fill").font(.subheadline.weight(.bold))
                            .foregroundStyle(Theme.onAccent).padding(.horizontal, 14).padding(.vertical, 10)
                            .background(Theme.accentGradient, in: Capsule())
                    }
                    .disabled(aiBusy)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 14)
            Text((model.live360On ? "Это живой рендер 360°: идите джойстиком, тяните по экрану — смотреть. Комнаты нарисованы ИИ строго по 3D‑модели." : "Это 3D‑модель без рендера. Тяните по экрану — смотреть, джойстик — идти. Гулять по готовому рендеру — «Прогулка по рендеру».").tr)
                .font(.caption2).foregroundStyle(.white.opacity(0.9)).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 16).padding(.bottom, 6)
        }
        .overlay {
            if bigMap { bigPlan }
        }
    }

    private var mapAspect: CGFloat {
        let b = model.map.bounds
        return CGFloat(max(0.5, b.maxY - b.minY) / max(0.5, b.maxX - b.minX))
    }

    /// Первое, что видит человек без готовых кадров: прогулка — по рендеру, 3D‑модель — по желанию.
    private var startCardView: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { startCard = false }
            VStack(alignment: .leading, spacing: 12) {
                Label("Прогулка по готовому рендеру", systemImage: "sparkles").font(.system(.title3, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                Text(String(format: "ИИ отрисует %lld кадров вашего дизайна в фотокачестве, и вы пройдёте по ним, как по готовому интерьеру: пальцем — осмотреться, «Вперёд» — шаг в следующую точку. Около 20–40 секунд на кадр.".tr, photoTourCount))
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Text(photoTourPrice).font(.footnote.weight(.semibold)).foregroundStyle(Theme.orange)
                PrimaryButton(title: "Живой рендер 360° — ходить по рендеру", icon: "cube.transparent") {
                    startCard = false
                    confirmLive360 = true
                }
                Text(live360Price).font(.footnote.weight(.semibold)).foregroundStyle(Theme.orange)
                Button { Haptics.tap(); startCard = false; Task { await makePhotoTour() } } label: {
                    Text("Фото‑тур по кадрам").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.orange).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                Button { Haptics.tap(); startCard = false } label: {
                    Text("Пока посмотреть 3D‑модель без рендера").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .readableWidth(560)
            .padding(16)
        }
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
        if model.live360Ready { startCard = false; renderWalk = nil }
    }

    /// Каждая комната: снимок 360° на iPhone (сразу, со светом этой комнаты) → ИИ‑панорама и пол — по 3 комнаты параллельно.
    /// Готовое сохраняется по комнатам: сбой — при повторе рисуются только недостающие, оплаченные второй раз не платятся.
    private func makeLive360() async {
        guard let stage = model.stage, let device = MTLCreateSystemDefaultDevice() else { return }
        model.stopTour()
        let key = live360Key, rooms = Array(model.map.rooms.indices)
        guard !rooms.isEmpty else { return }
        live360Progress = (0, rooms.count)
        defer { live360Progress = nil }
        let liveID = "live360-\(key)"
        let name = { (room: Int) -> String in model.map.rooms.indices.contains(room) ? model.map.rooms[room].name : "" }
        LiveProgress.shared.start(liveID, kind: "walk", title: "Живой рендер 360°".tr, symbol: "sparkles",
                                  stage: String(format: "Готово комнат: %lld из %lld".tr, 0, rooms.count), steps: rooms.map(name),
                                  expected: Double((rooms.count + 2) / 3) * 70, open: reopen)
        // Снимаем всегда дизайн и днём; вечер — потом тоном. После — всё как было.
        let wasAfter = model.after, wasEvening = model.evening, previous = model.room
        if !wasAfter { model.after = true }
        if wasEvening { model.evening = false }
        let camera = stage.camera.camera
        let finish: @MainActor (Int, Live360Maker.Capture, Live360Spot) async -> (Int, Live360Result?, String?) = { room, capture, spot in
            do { return (room, try await Live360Maker.finish(capture, spot: spot, store: store, key: live360Key), nil) }
            catch { return (room, nil, error.localizedDescription) }
        }
        var results: [Int: Live360Result] = [:]
        var failure: String?
        let started = Date()
        var pending = rooms[...]
        // Следующая комната: готовая — из сохранённого, новая — снимок 360° сейчас (со светом этой комнаты).
        func next() -> (room: Int, capture: Live360Maker.Capture, spot: Live360Spot)? {
            while let room = pending.popFirst() {
                guard let spot = stage.live360Spot(room) else { continue }
                if let cached = Live360Store.load(key: key, spot: room) { results[room] = cached; continue }
                stage.activate(room: room)
                guard let capture = Live360Maker.capture(spot, scene: stage.scene, camera: camera, device: device) else { continue }
                return (room, capture, spot)
            }
            return nil
        }
        await withTaskGroup(of: (Int, Live360Result?, String?).self) { group in
            for _ in 0..<3 { if let item = next() { group.addTask { await finish(item.room, item.capture, item.spot) } } }
            for await (room, result, error) in group {
                if let result {
                    results[room] = result
                    Live360Store.save(result, key: key, spot: room)
                } else if failure == nil { failure = error }
                live360Progress = (results.count, rooms.count)
                let progress = Double(results.count) / Double(rooms.count)
                LiveProgress.shared.update(liveID, stage: String(format: "Готово комнат: %lld из %lld".tr, results.count, rooms.count) + " · " + name(room),
                                           progress: progress, step: results.count, remaining: LiveProgress.remaining(startedAt: started, progress: progress, fallback: 70))
                if let item = next() { group.addTask { await finish(item.room, item.capture, item.spot) } }
            }
        }
        if !wasAfter { model.after = false }
        if wasEvening { model.evening = true }
        stage.activate(room: previous ?? model.map.room(at: model.poseState.pose.point))
        for room in rooms {
            guard let result = results[room], let spot = stage.live360Spot(room) else { continue }
            model.live360Materials += Live360Maker.apply(result, to: spot, device: device, mix: 1)
        }
        guard !model.live360Materials.isEmpty else {
            note = failure ?? "Не получилось нарисовать рендер 360°.".tr
            LiveProgress.shared.finish(liveID, stage: note ?? "", failed: true)
            return
        }
        model.live360Ready = true
        model.live360On = true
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

    private func live360Overlay(_ p: (done: Int, total: Int)) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(Theme.goldLight).frame(width: 220)
            Text(String(format: "Рисуем рендер 360°: %lld из %lld комнат".tr, p.done, p.total)).font(.headline).foregroundStyle(.white).monospacedDigit()
            Text("iPhone снимает каждую комнату в 360° по 3D‑модели, ИИ рисует её фотореалистично — по 3 комнаты одновременно, около минуты. Можно свернуть приложение: прогресс — в Dynamic Island.")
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
        if photoTourReady { return "Готово — смотреть бесплатно".tr }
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
        .background(Color.black.opacity(0.45), in: Capsule())
    }

    private func segment(_ text: String, icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(text.tr, systemImage: icon).font(.caption.weight(.bold))
                .foregroundStyle(on ? Theme.onAccent : .white.opacity(0.85))
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(on ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func pill(_ text: String, icon: String, filled: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(text.tr, systemImage: icon).font(.subheadline.weight(.semibold))
                .foregroundStyle(filled ? Theme.onAccent : .white)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(filled ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.black.opacity(0.45)), in: Capsule())
        }
        .buttonStyle(PremiumPressStyle())
    }

    /// Большой план: касание — перейти в эту точку.
    private var bigPlan: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture { withAnimation { bigMap = false } }
            VStack(spacing: 12) {
                GeometryReader { geo in
                    WalkMiniMapView(map: model.map, state: model.poseState, current: model.room, labels: true)
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            let target = WalkMiniMap.plan(location, model.map, in: CGRect(origin: .zero, size: geo.size), margin: max(8, geo.size.width * 0.06))
                            Haptics.tap()
                            model.go(to: target)
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { bigMap = false }
                        }
                }
                .aspectRatio(1 / max(0.55, min(1.6, mapAspect)), contentMode: .fit)
                Text("Коснитесь места на плане — перейдём туда").font(.footnote).foregroundStyle(.white.opacity(0.85))
            }
            .padding(24)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }

    private func exportOverlay(_ progress: Double) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: progress).tint(Theme.goldLight).frame(width: 220)
            Text("Снимаем видео тура…".tr + " \(Int(progress * 100)) %").font(.headline).foregroundStyle(.white).monospacedDigit()
            Text("Всё считается на iPhone — бесплатно. 4K — 2–5 минут, не сворачивайте приложение.").font(.footnote).foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center).padding(.horizontal, 30)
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
        let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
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

    private func export(vertical: Bool, uhd: Bool) async {
        guard exporting == nil else { return }
        model.stopTour()
        model.stop()
        model.paused = true
        exporting = 0
        defer { exporting = nil; model.resume() }
        do {
            let url = try await WalkthroughVideo.render(map: model.map, bodies: model.bodies, shots: model.shots, after: model.after, evening: model.evening,
                                                        vertical: vertical, uhd: uhd, title: title) { exporting = $0 }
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
        let frame = renderer.snapshot(atTime: 0, with: CGSize(width: 1536, height: 1152), antialiasingMode: .multisampling4X)
        let prompt = "Turn this 3D render into a photorealistic high-end interior photograph: real materials and textures, soft natural daylight from the windows, realistic lamps and shadows, professional real-estate photography. Keep the exact room geometry, walls, windows, doors, furniture positions and colors."
        do {
            aiShot = try await store.photorealRender(frame, prompt: prompt).image
            Haptics.success()
        } catch { note = error.localizedDescription }
    }
}

// MARK: Видео тура

enum WalkthroughVideo {
    enum Failure: LocalizedError {
        case gpu, writer
        var errorDescription: String? { "Не получилось записать видео — попробуйте ещё раз." }
    }

    /// Кадр за кадром: 3D, мини‑карта, подпись комнаты, знак приложения; переходы между комнатами — затемнением.
    /// `uhd` — 4K (3840 × 2160 или 2160 × 3840), иначе Full HD.
    @MainActor static func render(map: WalkMap, bodies: [WallBody]?, shots: [WalkShot], after: Bool, evening: Bool, vertical: Bool, uhd: Bool = true, title: String,
                                  progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        guard let device = MTLCreateSystemDefaultDevice() else { throw Failure.gpu }
        let long: CGFloat = uhd ? 3840 : 1920, short: CGFloat = uhd ? 2160 : 1080
        let size = vertical ? CGSize(width: short, height: long) : CGSize(width: long, height: short)
        let fps = 30
        let stage = WalkthroughStage(map: map, bodies: bodies)
        stage.setAfter(after)
        stage.setEvening(evening)
        stage.camera.camera?.fieldOfView = vertical ? 64 : 80
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.camera

        let safe = title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — 3D‑тур\(uhd ? " 4K" : "")\(vertical ? " 9x16" : "").mp4")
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
    init(plan: FloorPlan) {
        let layout = Apartment(id: plan.id, name: plan.name, rooms: [plan]).layout
        self.init(map: WalkMap(layout: layout), bodies: layout.wallBodies(), title: plan.name)
    }
    /// Вся квартира: комнаты на своих местах, через двери.
    init(apartment: Apartment) {
        let layout = apartment.layout
        self.init(map: WalkMap(layout: layout), bodies: layout.wallBodies(), title: apartment.name)
    }
}

struct WalkthroughHeroCard: View {
    var subtitle: String
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Lux.goldGradient).frame(width: 54, height: 54)
                Image(systemName: "figure.walk").font(.title2.weight(.bold)).foregroundStyle(Theme.onAccent)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Прогулка по дизайну").font(.system(.title3, design: .default, weight: .bold)).foregroundStyle(.white)
                Text(subtitle.tr).font(.caption).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) { chip("Кино 4K"); chip("Мини‑карта"); chip("3D") }
            }
            Spacer(minLength: 0)
            Image(systemName: "play.circle.fill").font(.system(size: 34)).foregroundStyle(Theme.goldLight)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Lux.backdrop, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
    }
    private func chip(_ text: String) -> some View {
        Text(text.tr).font(.caption2.weight(.bold)).foregroundStyle(Theme.goldLight)
            .padding(.horizontal, 8).padding(.vertical, 4).background(.white.opacity(0.1), in: Capsule())
    }
}
