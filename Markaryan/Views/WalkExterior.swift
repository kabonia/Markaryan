import SwiftUI
import SceneKit

// MARK: - Улица в 3D‑прогулке: фасад, кровля, терраса с мебелью, двор с дорожкой, забором и деревьями.
// Дом снаружи строится по тем же стенам, что и комнаты (WallBody): вышли через дверь — и это тот же дом.

enum WalkExteriorBuilder {
    struct Built {
        /// Всё, что видно с улицы: его одевает «Живой рендер 360°» улицы.
        let root: SCNNode
        /// Фонари, бра у входа и гирлянда: вечером светятся.
        let glow: [SCNMaterial]
        /// Свет у входа и на террасе — включается вечером.
        let lamps: SCNNode
        /// Высота карниза (низ кровли), м; у дома в несколько этажей — верх фасада первого этажа.
        let eave: Double
        /// Фасады этажей по порядку (первый, затем верхние): каждый — на отметке пола своего этажа.
        var floors: [SCNNode] = []
    }

    /// Категория узлов улицы (фасад, кровля, терраса, участок, деревья, забор, ворота): только её (и копии переходов 360°,
    /// `Live360Viewer.overlayBit`) светит вечерний свет у входа и в подшивке. Лампы без теней — с общей маской они
    /// светили комнаты сквозь фасад. Бит 3 свободен: 0 — общий, 4 — потолки (`WalkthroughStage.ceilingBit`),
    /// 5…31 кроме 19 — комнаты (`WalkthroughStage.roomBitPool`), 19 — зритель 360°. Солнце, небо и общий свет — со всеми
    /// битами: фасад и участок днём освещены как раньше.
    static let exteriorBit = 1 << 3

    /// Этаж над первым: его комнаты и стены в общих координатах дома и отметка пола, м.
    struct Level {
        let map: WalkMap
        let bodies: [WallBody]?
        let base: Double
        /// Проёмы лестниц в перекрытии над этажом (`HouseStack.wells(onCeilingOf:)`): в кровле‑перекрытии — дыра.
        var ceilingWells: [[PlanPoint]] = []
        /// Проёмы лестниц в полу этажа (`HouseStack.wells(onFloorOf:)`): в штукатурке низа перекрытия — дыра.
        var floorWells: [[PlanPoint]] = []
    }

    // MARK: Простые детали

    private static func material(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, roughness: CGFloat = 0.85, metalness: CGFloat = 0) -> SCNMaterial {
        Room3DBuilder.material(UIColor(red: r, green: g, blue: b, alpha: 1), roughness: roughness, metalness: metalness)
    }

    private static func box(_ w: Double, _ h: Double, _ d: Double, _ m: SCNMaterial, x: Double, y: Double, z: Double, chamfer: Double = 0.008) -> SCNNode {
        let geometry = SCNBox(width: CGFloat(max(0.01, w)), height: CGFloat(max(0.01, h)), length: CGFloat(max(0.01, d)),
                              chamferRadius: CGFloat(min(chamfer, min(w, h, d) / 2)))
        geometry.materials = [m]
        let node = SCNNode(geometry: geometry)
        node.position = SCNVector3(Float(x), Float(y), Float(z))
        return node
    }

    private static func cylinder(_ radius: Double, _ height: Double, _ m: SCNMaterial, x: Double, y: Double, z: Double) -> SCNNode {
        let geometry = SCNCylinder(radius: CGFloat(radius), height: CGFloat(height))
        geometry.radialSegmentCount = 18
        geometry.materials = [m]
        let node = SCNNode(geometry: geometry)
        node.position = SCNVector3(Float(x), Float(y), Float(z))
        return node
    }

    private static func ball(_ radius: Double, _ m: SCNMaterial, x: Double, y: Double, z: Double, squash: Double = 1) -> SCNNode {
        let geometry = SCNSphere(radius: CGFloat(radius))
        geometry.segmentCount = 20
        geometry.materials = [m]
        let node = SCNNode(geometry: geometry)
        node.position = SCNVector3(Float(x), Float(y), Float(z))
        node.scale = SCNVector3(1, Float(squash), 1)
        return node
    }

    /// Призма по многоугольнику плана (x, y плана = x, z мира) от bottom до top, м.
    private static func prism(_ polygon: [PlanPoint], from bottom: Double, to top: Double, _ m: SCNMaterial, name: String? = nil) -> SCNNode? {
        guard top - bottom > 0.004, polygon.count >= 3 else { return nil }
        let path = UIBezierPath()
        path.move(to: CGPoint(x: polygon[0].x, y: polygon[0].y))
        for point in polygon.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
        path.close()
        let shape = SCNShape(path: path, extrusionDepth: CGFloat(top - bottom))
        shape.materials = [m]
        let node = SCNNode(geometry: shape)
        node.eulerAngles.x = .pi / 2
        node.position.y = Float((bottom + top) / 2)
        node.name = name
        return node
    }

    /// Призма по контуру комнаты с проёмами лестниц (чётно‑нечётная заливка, как у потолка комнаты); без проёмов — `prism`.
    private static func holedPrism(_ outline: [PlanPoint], holes: [[PlanPoint]], from bottom: Double, to top: Double, _ m: SCNMaterial) -> SCNNode? {
        guard !holes.isEmpty else { return prism(outline, from: bottom, to: top, m) }
        guard top - bottom > 0.004, outline.count >= 3 else { return nil }
        let shape = SCNShape(path: Room3DBuilder.holedPath(outline, holes: holes), extrusionDepth: CGFloat(top - bottom))
        shape.materials = [m]
        let node = SCNNode(geometry: shape)
        node.eulerAngles.x = .pi / 2
        node.position.y = Float((bottom + top) / 2)
        return node
    }

    /// Многоугольник плана — замкнутым контуром в путь (x, y плана).
    private static func path(_ polygon: [PlanPoint], into path: UIBezierPath) {
        guard let first = polygon.first else { return }
        path.move(to: CGPoint(x: first.x, y: first.y))
        for point in polygon.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
        path.close()
    }

    /// Полоса вдоль отрезка s–e: от near до far по направлению o (м).
    private static func quad(_ s: PlanPoint, _ e: PlanPoint, _ o: PlanPoint, _ near: Double, _ far: Double) -> [PlanPoint] {
        let a: PlanPoint = o * near
        let b: PlanPoint = o * far
        let p0: PlanPoint = s + a
        let p1: PlanPoint = e + a
        let p2: PlanPoint = e + b
        let p3: PlanPoint = s + b
        return [p0, p1, p2, p3]
    }

    // MARK: Текстуры

    private static let fenceTexture: UIImage = {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.2, green: 0.17, blue: 0.14, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var dice = ExteriorDice(seed: 21)
            for index in 0..<8 {
                let shade = dice.next() * 0.06
                UIColor(red: 0.43 + shade, green: 0.31 + shade, blue: 0.21 + shade, alpha: 1).setFill()
                context.fill(CGRect(x: CGFloat(index) * 32 + 2, y: 0, width: 28, height: 256))
                UIColor(red: 0.3, green: 0.21, blue: 0.14, alpha: 0.35).setFill()
                for _ in 0..<5 { context.fill(CGRect(x: CGFloat(index) * 32 + 4 + CGFloat(dice.next() * 22), y: 0, width: 1, height: 256)) }
            }
        }
    }()

    private static let pavingTexture: UIImage = {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.62, green: 0.6, blue: 0.57, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var dice = ExteriorDice(seed: 5)
            for _ in 0..<900 {
                let shade = dice.next()
                UIColor(red: 0.5 + 0.2 * shade, green: 0.49 + 0.2 * shade, blue: 0.46 + 0.2 * shade, alpha: 0.5).setFill()
                let r = 1 + dice.next() * 3
                context.cgContext.fillEllipse(in: CGRect(x: dice.next() * 256, y: dice.next() * 256, width: r, height: r))
            }
        }
    }()

    private static func tiled(_ m: SCNMaterial, _ image: UIImage, x: Double, y: Double) {
        m.diffuse.contents = image
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(max(0.1, x)), Float(max(0.1, y)), 1)
    }

    // MARK: Сборка

    /// `groundWells` — проёмы лестниц в перекрытии над первым этажом (дыра в его кровле‑перекрытии).
    static func build(map: WalkMap, bodies: [WallBody]?, site: WalkSite, upper: [Level] = [], groundWells: [[PlanPoint]] = []) -> Built {
        let root = SCNNode()
        root.name = "walkExterior"
        func add(_ node: SCNNode?) { if let node { root.addChildNode(node) } }

        // Материалы.
        let plaster = material(0.93, 0.91, 0.87, roughness: 0.93)
        plaster.normal.contents = Room3DBuilder.plasterNormal
        plaster.normal.intensity = 0.35
        plaster.normal.wrapS = .repeat
        plaster.normal.wrapT = .repeat
        plaster.normal.contentsTransform = SCNMatrix4MakeScale(0.8, 0.8, 1)
        let cladding = material(0.43, 0.31, 0.21, roughness: 0.65)
        if let finish = WallFinishCatalog.finish("panel-walnut") { WallFinishCatalog.apply(finish, base: nil, to: cladding) }
        let plinth = material(0.27, 0.27, 0.28, roughness: 0.8)
        let trim = material(0.15, 0.16, 0.18, roughness: 0.45, metalness: 0.25)
        let roofing = material(0.17, 0.18, 0.2, roughness: 0.55, metalness: 0.2)
        // Фальцевая кровля: стоячий фальц каждые 0,45 м вдоль ската (шаг — по длине конька, см. скаты ниже).
        let ridgeCap = material(0.17, 0.18, 0.2, roughness: 0.55, metalness: 0.2)
        roofing.normal.contents = ExteriorArt.roofSeams
        roofing.normal.intensity = 1
        roofing.normal.wrapS = .repeat
        roofing.normal.wrapT = .repeat
        roofing.normal.mipFilter = .linear
        let fascia = material(0.12, 0.12, 0.13, roughness: 0.6)
        let leaf = material(0.36, 0.25, 0.17, roughness: 0.5)
        let wood = material(0.5, 0.36, 0.24, roughness: 0.6)
        let darkWood = material(0.24, 0.18, 0.14, roughness: 0.7)
        let cushion = material(0.9, 0.87, 0.8, roughness: 0.95)
        let stone = material(0.62, 0.6, 0.57, roughness: 0.9)
        let greens = [material(0.2, 0.4, 0.19, roughness: 0.95), material(0.27, 0.47, 0.22, roughness: 0.95), material(0.16, 0.33, 0.17, roughness: 0.95)]
        // Стекло фасада снаружи: чистое стекло (ClearGlass) с холодным серо‑голубым тоном неба, без бликов ламп;
        // сквозь него виден интерьер. Лицом наружу и одностороннее — изнутри отсекается (вид из окна не темнеет).
        let facadeGlass = ClearGlass.material(opacity: 0.12, tint: UIColor(red: 0.36, green: 0.44, blue: 0.52, alpha: 1))
        let soffit = material(0.86, 0.82, 0.75, roughness: 0.85)
        soffit.normal.contents = Room3DBuilder.plasterNormal
        soffit.normal.intensity = 0.25
        soffit.normal.wrapS = .repeat
        soffit.normal.wrapT = .repeat
        let concrete = material(0.55, 0.55, 0.53, roughness: 0.9)
        let foundationStone = material(0.47, 0.46, 0.44, roughness: 0.92)
        let glowWarm = material(1, 0.86, 0.6, roughness: 0.4)
        glowWarm.emission.contents = UIColor(red: 1, green: 0.8, blue: 0.5, alpha: 1)
        glowWarm.emission.intensity = 0.15
        // Окна и двери с типом — снаружи такие же, как из комнаты: рама окна — цвет и ширина профиля снаружи
        // (`Room3DBuilder.windowLook`), полотно входной двери — по материалу (`Room3DBuilder.doorLeafLook`).
        var windowTrims: [String: SCNMaterial] = [:]
        func windowTrim(_ spec: WindowSpec?) -> (material: SCNMaterial, face: Double)? {
            guard let spec else { return nil }
            let look = Room3DBuilder.windowLook(spec)
            let key = "\(spec.profile.rawValue)|\(spec.colorOutside ?? "")"
            if let made = windowTrims[key] { return (made, look.face) }
            let made = Room3DBuilder.material(look.outside, roughness: look.outsideRoughness, metalness: look.outsideMetalness)
            windowTrims[key] = made
            return (made, look.face)
        }
        var doorLeaves: [DoorMaterial: SCNMaterial] = [:]
        func doorLeaf(_ spec: DoorSpec?) -> SCNMaterial {
            guard let spec else { return leaf }
            if spec.material == .glass { return facadeGlass }
            if let made = doorLeaves[spec.material] { return made }
            let look = Room3DBuilder.doorLeafLook(spec)
            let made = Room3DBuilder.material(look.color, roughness: look.roughness, metalness: look.metalness)
            doorLeaves[spec.material] = made
            return made
        }

        let thickness = WalkSite.wallThickness
        let heights = map.rooms.map { max(2.2, min($0.plan.ceilingHeight, 8)) }
        // Дом в несколько этажей: фасад первого этажа — до пола второго, над каждым этажом — плоская кровля
        // (где над ним нет комнат), вокруг — тот же участок. Один этаж — как раньше, двускатная кровля.
        let stacked = !upper.isEmpty
        let flatRoof = material(0.46, 0.46, 0.45, roughness: 0.95)
        let eave = stacked ? (upper.first?.base ?? (heights.max() ?? 2.7) + 0.3) : (heights.max() ?? 2.7) + 0.3
        var houseBox = site.house
        for level in upper {
            let b = level.map.bounds
            houseBox = (min(houseBox.minX, b.minX), min(houseBox.minY, b.minY), max(houseBox.maxX, b.maxX), max(houseBox.maxY, b.maxY))
        }

        func atEntrance(_ a: PlanPoint, _ b: PlanPoint, _ outward: PlanPoint) -> Bool {
            guard outward.dot(site.out) > 0.9 else { return false }
            let middle = (a + b) * 0.5
            let forward = (middle - site.center).dot(site.out)
            let sideways = (middle - site.terraceCenter).dot(site.along)
            return abs(forward - thickness) < 0.45 && abs(sideways) < site.terraceWidth / 2 + 0.3
        }
        /// Вдоль наружных стен первого этажа — под клумбы: у глухой стены кусты до 0,9 м, под окном — ниже подоконника.
        var bedSpans: [Garden.Span] = []
        /// Ворота гаражей первого этажа (наружная грань, наружу): к ним — въезд.
        var garageGaps: [(s: PlanPoint, e: PlanPoint, o: PlanPoint, exit: Bool)] = []
        /// Секционные ворота — отдельно от фасада (он у дома в несколько этажей сливается в одну геометрию и теряет имена).
        let garageDoors = SCNNode()
        garageDoors.name = "door-garage"
        var floorNodes: [SCNNode] = []
        /// Стёкла фасада — отдельно от фасада (он у дома в несколько этажей сливается в одну геометрию и теряет имена).
        let panes = SCNNode()
        panes.name = "windowPanes"

        /// 1. Фасад этажа: «рубашка» по наружной грани стен — штукатурка, у входа — деревянные рейки, внизу — цоколь.
        /// Всё — в своём узле на отметке пола этажа (`base`), высоты — от пола этажа; `top` — верх фасада этажа.
        func facade(_ floorMap: WalkMap, _ floorBodies: [WallBody]?, base: Double, top eaveTop: Double, above: WalkMap?, roofed: Bool,
                    ceilingWells: [[PlanPoint]] = [], floorWells: [[PlanPoint]] = []) {
            let ground = base == 0
            let node = SCNNode()
            node.name = "walkFacade-\(floorNodes.count)"
            node.position.y = Float(base)
            root.addChildNode(node)
            floorNodes.append(node)
            func put(_ child: SCNNode?) { if let child { node.addChildNode(child) } }
            let floorHeights = floorMap.rooms.map { max(2.2, min($0.plan.ceilingHeight, 8)) }
            let bottomEdge = ground ? -0.06 : -HouseStack.slab
            // Верх перекрытия этажа: кровля — чуть выше фасада; под этажом выше — на 5 мм ниже верха его плиты
            // (−0,035) и на 1 см ниже низа его перекрытия (−0,03): никаких совпадающих граней.
            let capTop = roofed ? eaveTop + 0.04 : eaveTop - 0.04
            func outside(_ a: PlanPoint, _ b: PlanPoint, _ outward: PlanPoint) -> Bool {
                let middle = (a + b) * 0.5
                return floorMap.room(at: middle + outward * 0.45) == nil && floorMap.room(at: middle + outward * 0.9) == nil
            }
            /// Над стеной нет комнаты следующего этажа: по верху фасада — тёмный отлив парапета.
            func exposed(_ a: PlanPoint, _ b: PlanPoint, _ outward: PlanPoint) -> Bool {
                guard let above else { return true }
                return above.room(at: (a + b) * 0.5 - outward * 0.3) == nil
            }
            func skin(_ a: PlanPoint, _ b: PlanPoint, _ outward: PlanPoint, from bottom: Double, to top: Double, wood entrance: Bool, extend: Double = 0.035) {
                let length = a.distance(to: b)
                guard length > 0.02, top - bottom > 0.01 else { return }
                let unit = (b - a) * (1 / length)
                let start = a - unit * extend, end = b + unit * extend
                let shell = quad(start, end, outward, 0, 0.035)
                put(Room3DBuilder.meterPrism(shell, from: CGFloat(bottom), to: CGFloat(top), material: entrance ? cladding : plaster))
                if ground, bottom < 0.1 {
                    // Цоколь из камня 35 см: дом стоит на фундаменте, а не на траве.
                    put(prism(quad(start, end, outward, 0, 0.06), from: -0.06, to: min(top, 0.35), foundationStone, name: "foundation"))
                }
            }
            for (index, room) in floorMap.rooms.enumerated() {
                let body = floorBodies.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? WallBody(plan: room.plan)
                let wallHeight = floorHeights[index]
                // Перегородки внутри комнаты (`inner`) — не фасад.
                for piece in body.pieces where !piece.shared && !piece.inner {
                    let a = piece.outerStart, b = piece.outerEnd
                    guard outside(a, b, piece.outward) else { continue }
                    let entrance = ground && atEntrance(a, b, piece.outward)
                    skin(a, b, piece.outward, from: bottomEdge, to: eaveTop, wood: entrance)
                    if stacked, exposed(a, b, piece.outward) {
                        let reach: PlanPoint = (b - a) * (0.04 / max(0.05, a.distance(to: b)))
                        let band = quad(a - reach, b + reach, piece.outward, -0.02, 0.07)
                        put(prism(band, from: eaveTop - 0.02, to: capTop + 0.05, fascia, name: "parapet"))
                    }
                    // Клумба вдоль глухой стены первого этажа (у входа — нет: там облицовка и терраса).
                    if ground, !entrance, a.distance(to: b) > 0.6 {
                        bedSpans.append(Garden.Span(a: a, b: b, outward: piece.outward, maxHeight: 0.9))
                    }
                }
                for gap in body.gaps {
                    let s = gap.outerStart, e = gap.outerEnd
                    let width = s.distance(to: e)
                    guard width > 0.2, outside(s, e, gap.outward) else { continue }
                    let unit = (e - s) * (1 / width)
                    let o = gap.outward
                    let opening = gap.opening
                    let entrance = ground && atEntrance(s, e, o)
                    // Ворота гаража: закрытые секционные (если выходим не через них), к ним — въезд.
                    let garage = ground && opening.kind == .door && WalkSite.isGarageDoor(opening, room: room)
                    let isExit = site.door.map { PlanMath.distance(($0.start + $0.end) * 0.5, toSegment: opening.start, opening.end) < 0.1 } ?? false
                    var sill = 0.0
                    var top = 2.05
                    switch opening.kind {
                    case .window:
                        sill = min(max(0, opening.elevation ?? 0.85), wallHeight - 0.15)
                        top = min(opening.height > 0.3 ? sill + opening.height : 2.2, wallHeight - 0.1)
                    case .door:
                        top = min(opening.height > 1.5 ? opening.height : 2.05, wallHeight - 0.05)
                    case .opening:
                        top = min(opening.height > 1.5 ? opening.height : 2.1, wallHeight - 0.05)
                    case .wall:
                        continue
                    }
                    if sill > 0.02 || !ground { skin(s, e, o, from: bottomEdge, to: max(sill, 0.001), wood: entrance, extend: 0) }
                    skin(s, e, o, from: top, to: eaveTop, wood: entrance, extend: 0)
                    if stacked, exposed(s, e, o) {
                        put(prism(quad(s, e, o, -0.02, 0.07), from: eaveTop - 0.02, to: capTop + 0.05, fascia, name: "parapet"))
                    }
                    // Наличники: стойки, перемычка, отлив под окном, импост у широкого окна. Окно с типом — рама его
                    // профиля снаружи (цвет, ширина); без типа — графит 7 см.
                    let typedFrame = opening.kind == .window ? windowTrim(opening.window) : nil
                    let frameMaterial = typedFrame?.material ?? trim
                    let frameFace = typedFrame?.face ?? 0.07
                    let jamb: PlanPoint = unit * frameFace
                    put(prism(quad(s, s + jamb, o, 0, 0.06), from: sill, to: top, frameMaterial))
                    put(prism(quad(e - jamb, e, o, 0, 0.06), from: sill, to: top, frameMaterial))
                    put(prism(quad(s, e, o, 0, 0.06), from: top - frameFace, to: top, frameMaterial))
                    if opening.kind == .window, top - sill > 0.1 {
                        // Стекло снаружи — в плоскости чуть снаружи внутреннего стекла комнаты.
                        let pane = SCNPlane(width: CGFloat(max(0.05, width - 0.12)), height: CGFloat(top - sill - 0.08))
                        pane.materials = [facadeGlass]
                        let paneNode = SCNNode(geometry: pane)
                        let center = (gap.innerStart + gap.innerEnd) * 0.5 + o * (gap.thickness * 0.6)
                        paneNode.position = SCNVector3(Float(center.x), Float(base + (sill + top) / 2), Float(center.y))
                        paneNode.eulerAngles.y = Float(atan2(o.x, o.y))
                        paneNode.castsShadow = false
                        // После всего непрозрачного (комнаты за стеклом уже в буфере): стекло только тонирует то, что за ним.
                        paneNode.renderingOrder = 1001
                        paneNode.name = "facadeGlass"
                        panes.addChildNode(paneNode)
                    }
                    if opening.kind == .window {
                        if sill > 0.1 {
                            let lip: PlanPoint = unit * 0.05
                            put(prism(quad(s - lip, e + lip, o, 0, 0.11), from: sill - 0.05, to: sill, trim))
                        }
                        if width > 1.15 {
                            let m: PlanPoint = (s + e) * 0.5
                            let half: PlanPoint = unit * 0.025
                            put(prism(quad(m - half, m + half, o, -0.06, 0.02), from: sill, to: top, frameMaterial))
                        }
                        // Под окном первого этажа — низкая клумба: не выше подоконника, вид из окна открыт.
                        if ground, width > 0.6 {
                            bedSpans.append(Garden.Span(a: s, b: e, outward: o, maxHeight: min(0.5, max(0.25, sill - 0.1))))
                        }
                    } else if garage {
                        garageGaps.append((s, e, o, isExit))
                        if !isExit {
                            let center = (gap.innerStart + gap.innerEnd) * 0.5 + o * (gap.thickness * 0.55)
                            garageDoors.addChildNode(Garden.sectionalDoor(width: width - 0.02, height: max(0.5, top - 0.01), at: center, outward: o))
                        }
                        // Бетонный порог‑пандус ворот: от внутренней грани стены и на 22 см наружу.
                        put(prism(quad(gap.innerStart, gap.innerEnd, o, 0, gap.thickness + 0.22), from: -0.06, to: -0.002, concrete, name: "threshold"))
                    } else if opening.kind == .door, ground {
                        // Дверь распахнута наружу: через неё и выходим.
                        let swing = 1.85
                        let swingAlong: PlanPoint = unit * cos(swing)
                        let swingOut: PlanPoint = o * sin(swing)
                        let direction: PlanPoint = swingAlong + swingOut
                        let pivot = SCNNode()
                        let hinge = s + o * 0.04
                        pivot.position = SCNVector3(Float(hinge.x), 0, Float(hinge.y))
                        pivot.eulerAngles.y = Float(atan2(-direction.y, direction.x))
                        // Полотно — по типу двери, как из комнаты; стеклянное — стекло фасада, отдельно от фасада (он у дома
                        // в несколько этажей сливается в одну геометрию и теряет имя и порядок прозрачных).
                        let glassLeaf = opening.door?.material == .glass
                        let panel = box(width - 0.04, top - 0.02, 0.045, doorLeaf(opening.door), x: (width - 0.04) / 2, y: (top - 0.02) / 2, z: 0,
                                        chamfer: 0.006)
                        if glassLeaf {
                            panel.name = "facadeGlass"
                            panel.castsShadow = false
                            panel.renderingOrder = 1001
                        }
                        pivot.addChildNode(panel)
                        pivot.addChildNode(box(0.03, 0.14, 0.11, trim, x: width - 0.14, y: 1.02, z: 0, chamfer: 0.01))
                        if glassLeaf { panes.addChildNode(pivot) } else { node.addChildNode(pivot) }
                        // Порог: от внутренней грани стены и на 22 см наружу — без щели под коробкой двери.
                        put(prism(quad(gap.innerStart, gap.innerEnd, o, 0, gap.thickness + 0.22), from: -0.06, to: -0.002, stone, name: "threshold"))
                    }
                }
                // Плоская кровля этажа: перекрытие над комнатой и стенами (под комнатами этажа выше — его пол).
                if stacked {
                    let topLimit = capTop
                    // Над потолком комнаты (он на 2 см выше стен): изнутри виден потолок, а не кровля.
                    let from = min(wallHeight + 0.05, topLimit - 0.02)
                    let cap = flatRoof
                    // Над лестницей — проём (марш уходит на этаж выше, а не в плиту).
                    put(holedPrism(room.plan.outline, holes: ceilingWells, from: from, to: topLimit, cap))
                    for piece in body.pieces { put(prism(piece.polygon, from: from, to: topLimit, cap)) }
                    for gap in body.gaps { put(prism(gap.polygon, from: from, to: topLimit, cap)) }
                    // Низ перекрытия верхнего этажа (над крыльцом, над консолью): светлая штукатурка подшивки на 5 мм ниже
                    // плиты пола комнаты (−0,24) и на 5 мм выше потолков этажа ниже (−0,27) — снизу видна она, а не плита.
                    if !ground {
                        put(holedPrism(room.plan.outline, holes: floorWells, from: -0.265, to: -0.245, soffit))
                        for piece in body.pieces { put(prism(piece.polygon, from: -0.265, to: -0.245, soffit)) }
                    }
                }
            }
        }

        facade(map, bodies, base: 0, top: eave, above: upper.first?.map, roofed: false, ceilingWells: groundWells)
        for (k, level) in upper.enumerated() {
            let floorHeight = level.map.rooms.map { max(2.2, min($0.plan.ceilingHeight, 8)) }.max() ?? 2.7
            let next = upper.indices.contains(k + 1) ? upper[k + 1] : nil
            let top = next.map { $0.base - level.base } ?? floorHeight + 0.3
            facade(level.map, level.bodies, base: level.base, top: top, above: next?.map, roofed: next == nil,
                   ceilingWells: level.ceilingWells, floorWells: level.floorWells)
        }
        // Сотни кусков фасада и кровли этажа — одной геометрией на этаж: 60 кадров в секунду и на большом доме.
        if stacked {
            for (k, node) in floorNodes.enumerated() {
                let flat = node.flattenedClone()
                flat.name = node.name
                root.replaceChildNode(node, with: flat)
                floorNodes[k] = flat
            }
        }
        root.addChildNode(panes)
        root.addChildNode(garageDoors)

        // 2. Кровля одноэтажного дома: два ската‑плиты по 12 см со свесом карниза 0,5 м, фронтоны — в плоскости
        // фасада (той же штукатуркой), подшивка — только под карнизом, лобовая доска — только по кромке карниза; труба.
        if !stacked {
            let x0 = site.house.minX - thickness, x1 = site.house.maxX + thickness
            let z0 = site.house.minY - thickness, z1 = site.house.maxY + thickness
            let ridgeAlongX = x1 - x0 >= z1 - z0
            let across = ridgeAlongX ? z1 - z0 : x1 - x0
            let ridgeLength = ridgeAlongX ? x1 - x0 : z1 - z0
            let half = across / 2
            let rise = min(3.4, max(1.3, across * 0.3))
            let pitch = atan(rise / max(0.5, half))
            let slab = 0.12, overhang = 0.5, gableOverhang = 0.3
            let skinOut = 0.035
            // Верх ската над наружной гранью стены: низ плиты ложится ровно на верх фасада.
            let topAtWall = eave + slab / cos(pitch)
            let roofNode = SCNNode()
            roofNode.name = "roof"
            roofNode.position = SCNVector3(Float((x0 + x1) / 2), 0, Float((z0 + z1) / 2))
            // Локально: x — поперёк конька, z — вдоль него.
            if ridgeAlongX { roofNode.eulerAngles.y = .pi / 2 }
            root.addChildNode(roofNode)
            func local(_ node: SCNNode, _ name: String) { node.name = name; roofNode.addChildNode(node) }
            let slopeLength = (half + overhang) / cos(pitch)
            // Верх ската SCNBox: u — вниз по скату, v — вдоль конька: фальцы (линии постоянного v) идут по скату через 0,45 м.
            roofing.normal.contentsTransform = SCNMatrix4MakeScale(1, Float(max(1, (ridgeLength + 2 * gableOverhang) / 0.45)), 1)
            for side in [-1.0, 1.0] {
                let plate = SCNBox(width: CGFloat(slopeLength), height: CGFloat(slab), length: CGFloat(ridgeLength + 2 * gableOverhang), chamferRadius: 0.004)
                // Порядок граней SCNBox: перед, право, зад, лево, верх, низ.
                plate.materials = [fascia, fascia, fascia, fascia, roofing, soffit]
                let node = SCNNode(geometry: plate)
                let midX = side * (half + overhang) / 2
                let midTop = topAtWall + (half - (half + overhang) / 2) * tan(pitch)
                // Центр плиты — на полтолщины ниже середины верхней грани, по нормали ската.
                let normal = (x: side * sin(pitch), y: cos(pitch))
                node.position = SCNVector3(Float(midX - normal.x * slab / 2), Float(midTop - normal.y * slab / 2), 0)
                node.eulerAngles.z = Float(-side * pitch)
                local(node, "roof")
                // Подшивка карниза: от фасада до кромки свеса, на высоте низа плиты у кромки.
                let soffitY = eave - overhang * tan(pitch)
                let soffitWidth = overhang - skinOut
                local(box(soffitWidth, 0.02, ridgeLength + 2 * skinOut, soffit, x: side * (half + skinOut + soffitWidth / 2), y: soffitY - 0.01, z: 0, chamfer: 0.002), "roof")
                // Лобовая доска по кромке карниза.
                let edgeTop = topAtWall - overhang * tan(pitch)
                let boardBottom = soffitY - 0.06
                local(box(0.03, edgeTop - boardBottom + 0.02, ridgeLength + 2 * gableOverhang, fascia, x: side * (half + overhang + 0.015), y: (edgeTop + 0.02 + boardBottom) / 2, z: 0, chamfer: 0.004), "roof")
            }
            // Конёк.
            local(box(0.2, 0.05, ridgeLength + 2 * gableOverhang, ridgeCap, x: 0, y: topAtWall + rise + 0.02, z: 0, chamfer: 0.01), "roof")
            // Фронтоны: треугольник в плоскости торцевого фасада, от верха стены до низа скатов.
            for end in [-1.0, 1.0] {
                let gable = UIBezierPath()
                gable.move(to: CGPoint(x: -(half + skinOut), y: 0))
                gable.addLine(to: CGPoint(x: half + skinOut, y: 0))
                gable.addLine(to: CGPoint(x: 0, y: rise))
                gable.close()
                let depth = thickness + skinOut
                let shape = SCNShape(path: gable, extrusionDepth: CGFloat(depth))
                shape.materials = [plaster]
                let node = SCNNode(geometry: shape)
                // Наружная грань — на грани штукатурки фасада.
                let faceZ = end * (ridgeLength / 2 + skinOut) - end * depth / 2
                node.position = SCNVector3(0, Float(eave), Float(faceZ))
                local(node, "wall")
            }
            // Труба: выше конька на 0,45 м.
            let chimneyX = across * 0.16, chimneyZ = ridgeLength * 0.22
            let chimneyTop = topAtWall + rise + 0.45
            local(box(0.55, chimneyTop - eave, 0.55, plinth, x: chimneyX, y: (eave + chimneyTop) / 2, z: chimneyZ, chamfer: 0.01), "chimney")
            local(box(0.68, 0.07, 0.68, fascia, x: chimneyX, y: chimneyTop + 0.035, z: chimneyZ, chamfer: 0.01), "chimney")
        }

        // 3. Газон участка.
        let plot = site.plot
        let lawnWidth = plot.maxX - plot.minX + 1, lawnDepth = plot.maxY - plot.minY + 1
        // Трава в трёх масштабах (пятна, травинки, рельеф) и крупная неравномерность с полосами покоса вдоль выхода —
        // не плоский цвет. UV газона — 0…1 на весь участок: шаг травы 3 м.
        let lawnMaterial = GroundMaterials.grass(scaleX: Float(lawnWidth / 3), scaleY: Float(lawnDepth / 3),
                                                 macro: ExteriorArt.lawnMacro(width: lawnWidth, depth: lawnDepth, stripesAlongU: abs(site.along.x) >= abs(site.along.y), seed: 811))
        // Газон — с вырезом под домом (комнаты, стены, проёмы первого этажа): под полом — плита, а не трава.
        let lawnPath = UIBezierPath(rect: CGRect(x: plot.minX - 0.5, y: plot.minY - 0.5, width: lawnWidth, height: lawnDepth))
        func cutOut(_ polygon: [PlanPoint]) {
            guard polygon.count >= 3 else { return }
            Self.path(polygon, into: lawnPath)
        }
        for (index, room) in map.rooms.enumerated() {
            cutOut(room.plan.floorPolygon.count >= 3 ? room.plan.floorPolygon : room.plan.outline)
            let body = bodies.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? WallBody(plan: room.plan)
            for piece in body.pieces { cutOut(piece.polygon) }
            for gap in body.gaps { cutOut(gap.polygon) }
        }
        lawnPath.usesEvenOddFillRule = true
        lawnPath.flatness = 0.02
        let lawnShape = SCNShape(path: lawnPath, extrusionDepth: 0.02)
        lawnShape.materials = [lawnMaterial]
        let lawn = SCNNode(geometry: lawnShape)
        lawn.eulerAngles.x = .pi / 2
        lawn.position = SCNVector3(0, -0.06, 0)
        lawn.name = "lawn"
        root.addChildNode(lawn)

        // 4. Всё у входа — в своих осях: x — вдоль фасада, z — от стены наружу, начало — середина двери.
        let frame = SCNNode()
        frame.position = SCNVector3(Float(site.center.x), 0, Float(site.center.y))
        frame.eulerAngles.y = Float(atan2(-site.along.y, site.along.x))
        root.addChildNode(frame)
        func put(_ node: SCNNode, _ name: String = "terrace") {
            node.name = name
            frame.addChildNode(node)
        }

        let deckWidth = site.terraceWidth, deckDepth = site.terraceDepth
        let shift = (site.terraceCenter - site.center).dot(site.along)
        let near = thickness, far = thickness + deckDepth
        // Настил террасы.
        let deckMaterial = material(0.5, 0.36, 0.24, roughness: 0.7)
        tiled(deckMaterial, Room3DBuilder.woodTexture(base: UIColor(red: 0.52, green: 0.38, blue: 0.26, alpha: 1)), x: deckWidth / 1.6, y: deckDepth / 1.6)
        let deck = SCNBox(width: CGFloat(deckWidth), height: 0.1, length: CGFloat(deckDepth), chamferRadius: 0.01)
        deck.materials = [darkWood, darkWood, darkWood, darkWood, deckMaterial, darkWood]
        let deckNode = SCNNode(geometry: deck)
        deckNode.position = SCNVector3(Float(shift), -0.056, Float((near + far) / 2))
        put(deckNode)
        put(box(deckWidth + 0.5, 0.04, 0.34, stone, x: shift, y: -0.04, z: far + 0.2))

        // Пергола: стойки, прогоны, стропила и гирлянда.
        let left = shift - deckWidth / 2 + 0.16, right = shift + deckWidth / 2 - 0.16
        let postHeight = min(2.5, eave - 0.35)
        for x in [left, right] {
            for z in [near + 0.22, far - 0.16] { put(box(0.12, postHeight, 0.12, darkWood, x: x, y: postHeight / 2 - 0.02, z: z)) }
        }
        for z in [near + 0.22, far - 0.16] { put(box(deckWidth + 0.3, 0.14, 0.09, darkWood, x: shift, y: postHeight + 0.05, z: z)) }
        let rafters = max(4, Int(deckWidth / 0.55))
        for k in 0...rafters {
            let x = shift - deckWidth / 2 + deckWidth * Double(k) / Double(rafters)
            put(box(0.05, 0.11, deckDepth + 0.25, darkWood, x: x, y: postHeight + 0.17, z: (near + far) / 2 + 0.05))
        }
        let bulbs = max(5, Int(deckWidth / 0.5))
        for k in 0...bulbs {
            let t = Double(k) / Double(bulbs)
            let sag = 0.14 * sin(t * .pi)
            put(ball(0.035, glowWarm, x: shift - deckWidth / 2 + 0.2 + (deckWidth - 0.4) * t, y: postHeight - 0.06 - sag, z: far - 0.16), "lamp")
        }

        // Мебель: с одной стороны — диван и столик, с другой — обеденный стол и стулья (если терраса широкая).
        let roomy = deckWidth >= 3.6 && deckDepth >= 3
        let loungeX = roomy ? shift - deckWidth * 0.24 : shift + deckWidth * 0.2
        let loungeZ = near + deckDepth * (roomy ? 0.62 : 0.6)
        if deckDepth >= 2.4 {
            let sofaWidth = min(1.9, deckWidth * (roomy ? 0.38 : 0.5))
            // Диван спинкой к краю террасы, лицом к дому.
            put(box(sofaWidth, 0.3, 0.82, darkWood, x: loungeX, y: 0.15, z: loungeZ, chamfer: 0.02))
            put(box(sofaWidth, 0.42, 0.16, darkWood, x: loungeX, y: 0.5, z: loungeZ + 0.33, chamfer: 0.02))
            put(box(0.14, 0.26, 0.82, darkWood, x: loungeX - sofaWidth / 2 + 0.07, y: 0.42, z: loungeZ, chamfer: 0.02))
            put(box(0.14, 0.26, 0.82, darkWood, x: loungeX + sofaWidth / 2 - 0.07, y: 0.42, z: loungeZ, chamfer: 0.02))
            let seats = sofaWidth > 1.5 ? 3 : 2
            let seatWidth = (sofaWidth - 0.32) / Double(seats)
            for k in 0..<seats {
                let x = loungeX - sofaWidth / 2 + 0.16 + seatWidth * (Double(k) + 0.5)
                put(box(seatWidth - 0.03, 0.13, 0.6, cushion, x: x, y: 0.365, z: loungeZ - 0.06, chamfer: 0.04))
                put(box(seatWidth - 0.03, 0.34, 0.13, cushion, x: x, y: 0.56, z: loungeZ + 0.2, chamfer: 0.04))
            }
            // Столик перед диваном.
            put(box(0.85, 0.04, 0.5, wood, x: loungeX, y: 0.36, z: loungeZ - 0.95, chamfer: 0.01))
            for dx in [-0.36, 0.36] { for dz in [-0.19, 0.19] { put(box(0.04, 0.34, 0.04, trim, x: loungeX + dx, y: 0.17, z: loungeZ - 0.95 + dz)) } }
        }
        if roomy {
            let tableX = shift + deckWidth * 0.26, tableZ = near + deckDepth * 0.52
            put(box(1.3, 0.045, 0.8, wood, x: tableX, y: 0.74, z: tableZ, chamfer: 0.012))
            for dx in [-0.56, 0.56] { for dz in [-0.31, 0.31] { put(box(0.05, 0.72, 0.05, trim, x: tableX + dx, y: 0.36, z: tableZ + dz)) } }
            for dx in [-0.34, 0.34] {
                for side in [-1.0, 1.0] {
                    let z = tableZ + side * 0.66
                    put(box(0.42, 0.04, 0.42, darkWood, x: tableX + dx, y: 0.45, z: z, chamfer: 0.01))
                    put(box(0.42, 0.42, 0.04, darkWood, x: tableX + dx, y: 0.68, z: z + side * 0.2, chamfer: 0.01))
                    for lx in [-0.18, 0.18] { for lz in [-0.18, 0.18] { put(box(0.03, 0.44, 0.03, trim, x: tableX + dx + lx, y: 0.22, z: z + lz)) } }
                    put(box(0.38, 0.04, 0.38, cushion, x: tableX + dx, y: 0.49, z: z, chamfer: 0.015))
                }
            }
        }
        // Кашпо с кустами по дальним углам террасы.
        for x in [left + 0.25, right - 0.25] {
            put(box(0.42, 0.46, 0.42, plinth, x: x, y: 0.21, z: far - 0.5, chamfer: 0.02))
            put(ball(0.33, greens[1], x: x, y: 0.66, z: far - 0.5, squash: 0.9), "tree")
            put(ball(0.2, greens[0], x: x + 0.12, y: 0.86, z: far - 0.44), "tree")
        }

        // Бра у входа.
        let doorSide = site.doorWidth / 2 + 0.3
        put(box(0.1, 0.22, 0.09, trim, x: -doorSide, y: 1.85, z: thickness + 0.08), "wall")
        put(box(0.07, 0.14, 0.05, glowWarm, x: -doorSide, y: 1.83, z: thickness + 0.14), "lamp")

        // Дорожка к калитке и фонари вдоль неё.
        let pavingMaterial = material(0.62, 0.6, 0.57, roughness: 0.9)
        tiled(pavingMaterial, pavingTexture, x: 1, y: 1)
        var pathZ = far + 0.75
        var step = 0
        while pathZ < site.frontReach - 0.5 {
            let wobble = step % 2 == 0 ? 0.04 : -0.04
            // Плиты утоплены в газон: верх на 5 мм выше травы (−0,05), без «парящих» торцов.
            put(box(1.0, 0.04, 0.52, pavingMaterial, x: wobble, y: -0.065, z: pathZ, chamfer: 0.012), "path")
            pathZ += 0.68
            step += 1
        }
        var lampZ = far + 1.6
        var lampSide = 1.0
        while lampZ < site.frontReach - 1.2 {
            let x = lampSide * 0.95
            put(cylinder(0.03, 0.92, trim, x: x, y: 0.39, z: lampZ), "path")
            put(ball(0.085, glowWarm, x: x, y: 0.88, z: lampZ), "lamp")
            lampZ += 3.2
            lampSide = -lampSide
        }
        // Калитка: два столба повыше.
        for x in [-0.85, 0.85] {
            put(box(0.16, 1.94, 0.16, darkWood, x: x, y: 0.88, z: site.frontReach, chamfer: 0.01), "fence")
            put(box(0.2, 0.05, 0.2, fascia, x: x, y: 1.87, z: site.frontReach), "fence")
        }

        // Сад и въезд: въезд к воротам гаража прокладывается до забора — в заборе под него проезд.
        var garden = Garden(site: site, map: map, plot: site.plot, houseBox: houseBox, terraceShift: shift, terraceWidth: deckWidth, terraceFar: far)
        if let gap = garageGaps.first(where: { !$0.exit }) ?? garageGaps.first { garden.planDrive(gap.s, gap.e, outward: gap.o) }

        // 5. Забор по границе участка (в проёме калитки и проезда — разрывы).
        let fenceMaterial = material(0.43, 0.31, 0.21, roughness: 0.8)
        let gate = site.gate
        var fenceGaps: [(point: PlanPoint, half: Double)] = [(gate, 0.85)]
        if let car = garden.carGate {
            fenceGaps.append(car)
            // Столбы проезда — по краям разрыва вдоль своей стороны забора.
            let onHorizontal = abs(car.point.y - plot.minY) < 0.05 || abs(car.point.y - plot.maxY) < 0.05
            let side = onHorizontal ? PlanPoint(x: 1, y: 0) : PlanPoint(x: 0, y: 1)
            for sign in [-1.0, 1.0] {
                let p = car.point + side * (sign * car.half)
                let post = box(0.18, 2.04, 0.18, darkWood, x: p.x, y: 0.95, z: p.y, chamfer: 0.01)
                post.name = "fence"
                add(post)
                let cap = box(0.22, 0.05, 0.22, fascia, x: p.x, y: 1.99, z: p.y)
                cap.name = "fence"
                add(cap)
            }
        }
        func fence(from a: PlanPoint, to b: PlanPoint) {
            let length = a.distance(to: b)
            guard length > 0.3 else { return }
            let middle = (a + b) * 0.5
            let alongX = abs(b.x - a.x) > abs(b.y - a.y)
            let panelMaterial = (fenceMaterial.copy() as? SCNMaterial) ?? fenceMaterial
            tiled(panelMaterial, fenceTexture, x: length / 1.3, y: 1)
            let panel = SCNBox(width: CGFloat(alongX ? length : 0.04), height: 1.45, length: CGFloat(alongX ? 0.04 : length), chamferRadius: 0)
            panel.materials = [panelMaterial]
            let node = SCNNode(geometry: panel)
            // Всё забора — с заглублением в газон (низ −0,07), без щели над травой.
            node.position = SCNVector3(Float(middle.x), 0.655, Float(middle.y))
            node.name = "fence"
            root.addChildNode(node)
            let cap = box(alongX ? length : 0.09, 0.05, alongX ? 0.09 : length, fascia, x: middle.x, y: 1.405, z: middle.y)
            cap.name = "fence"
            add(cap)
            let posts = max(1, Int(length / 2.4))
            for k in 0...posts {
                let p = a + (b - a) * (Double(k) / Double(posts))
                let post = box(0.1, 1.56, 0.1, darkWood, x: p.x, y: 0.71, z: p.y, chamfer: 0.006)
                post.name = "fence"
                add(post)
            }
        }
        let cornersOfPlot = [PlanPoint(x: plot.minX, y: plot.minY), PlanPoint(x: plot.maxX, y: plot.minY), PlanPoint(x: plot.maxX, y: plot.maxY), PlanPoint(x: plot.minX, y: plot.maxY)]
        for k in 0..<4 {
            let a = cornersOfPlot[k], b = cornersOfPlot[(k + 1) % 4]
            let length = a.distance(to: b)
            let unit = (b - a) * (1 / max(1e-9, length))
            // Разрывы на этой стороне (калитка, проезд) — по порядку, перекрывающиеся сливаются.
            var cuts: [(Double, Double)] = fenceGaps.filter { PlanMath.distance($0.point, toSegment: a, b) < 0.05 }
                .map { ((($0.point - a).dot(unit)) - $0.half, (($0.point - a).dot(unit)) + $0.half) }
                .sorted { $0.0 < $1.0 }
            var merged: [(Double, Double)] = []
            for cut in cuts {
                if let last = merged.last, cut.0 <= last.1 { merged[merged.count - 1].1 = max(last.1, cut.1) } else { merged.append(cut) }
            }
            cuts = merged
            var from = 0.0
            for cut in cuts {
                if cut.0 - from > 0.3 { fence(from: a + unit * from, to: a + unit * cut.0) }
                from = max(from, cut.1)
            }
            if length - from > 0.3 { fence(from: a + unit * from, to: b) }
        }

        // 6. Сад и всё вокруг: деревья (сосна, берёза, клён), клумбы у стен и вдоль дорожки, живая изгородь у уличного
        // забора, въезд; за забором — тротуар, дорога с бордюрами и фонарями, участки соседей и сосновый лес до 150 м.
        // Всё по зёрнам из плана — одинаково при каждом открытии; окна, двери, дорожка, терраса и въезд свободны.
        for node in garden.trees() { add(node) }
        add(garden.beds(bedSpans))
        add(garden.hedge())
        add(garden.driveway())
        for node in garden.street(glow: glowWarm) { add(node) }
        for node in garden.neighbours() { add(node) }
        add(garden.forest())

        // Подшивка под консолью этажа выше (над крыльцом, над въездом): встроенные светильники, вечером светят вниз.
        var soffitLights: [PlanPoint] = []
        if let first = upper.first {
            var candidates: [PlanPoint] = []
            for room in first.map.rooms {
                let b = room.plan.bounds
                var y = b.minY + 0.45
                while y < b.maxY - 0.3 {
                    var x = b.minX + 0.45
                    while x < b.maxX - 0.3 {
                        let p = PlanPoint(x: x, y: y)
                        if room.plan.contains(p), map.room(at: p) == nil, map.clearance(p) > 0.6, first.map.clearance(p) > 0.45,
                           !first.floorWells.contains(where: { PlanMath.contains($0, p) }) {
                            candidates.append(p)
                        }
                        x += 0.9
                    }
                    y += 0.9
                }
            }
            if !candidates.isEmpty {
                // Самые удалённые друг от друга (до 4): первый — ближе к середине консоли.
                let mean = candidates.reduce(PlanPoint(x: 0, y: 0)) { $0 + $1 } * (1 / Double(candidates.count))
                if let start = candidates.min(by: { $0.distance(to: mean) < $1.distance(to: mean) }) { soffitLights.append(start) }
                while soffitLights.count < 4 {
                    guard let next = candidates.max(by: { a, b in
                        soffitLights.map { $0.distance(to: a) }.min() ?? 0 < soffitLights.map { $0.distance(to: b) }.min() ?? 0
                    }), (soffitLights.map { $0.distance(to: next) }.min() ?? 0) >= 1.4 else { break }
                    soffitLights.append(next)
                }
            }
            for p in soffitLights {
                let disc = cylinder(0.045, 0.01, glowWarm, x: p.x, y: first.base - 0.265 - 0.004, z: p.y)
                disc.name = "lamp-soffit"
                disc.castsShadow = false
                add(disc)
            }
        }

        // 7. Вечерний свет: у входа и над террасой (включается только на улице вечером).
        let lamps = SCNNode()
        lamps.isHidden = true
        func lamp(_ x: Double, _ y: Double, _ z: Double, intensity: CGFloat, reach: CGFloat) {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = .omni
            node.light?.intensity = intensity
            node.light?.color = UIColor(red: 1, green: 0.84, blue: 0.62, alpha: 1)
            node.light?.attenuationStartDistance = 0.5
            node.light?.attenuationEndDistance = reach
            node.light?.categoryBitMask = WalkExteriorBuilder.exteriorBit | Live360Viewer.overlayBit
            node.position = SCNVector3(Float(x), Float(y), Float(z))
            lamps.addChildNode(node)
        }
        /// Встроенный светильник подшивки: тёплый луч вниз на крыльцо и въезд (как споты в комнатах), без теней.
        func downlight(_ p: PlanPoint, y: Double) {
            let offset = p - site.center
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = .spot
            node.light?.intensity = 220
            node.light?.color = UIColor(red: 1, green: 0.84, blue: 0.62, alpha: 1)
            node.light?.spotInnerAngle = 35
            node.light?.spotOuterAngle = 90
            node.light?.attenuationStartDistance = 0.4
            node.light?.attenuationEndDistance = 5
            node.light?.castsShadow = false
            node.light?.categoryBitMask = WalkExteriorBuilder.exteriorBit | Live360Viewer.overlayBit
            node.position = SCNVector3(Float(offset.dot(site.along)), Float(y), Float(offset.dot(site.out)))
            node.eulerAngles.x = -.pi / 2
            lamps.addChildNode(node)
        }
        lamp(shift, postHeight - 0.3, (near + far) / 2, intensity: 520, reach: 9)
        lamp(0, 1.1, far + 3.2, intensity: 260, reach: 8)
        if !soffitLights.isEmpty, let first = upper.first {
            // Мягкий тёплый свет на саму подшивку (снизу она светлая) и пятна света вниз от каждого светильника.
            let mean = soffitLights.reduce(PlanPoint(x: 0, y: 0)) { $0 + $1 } * (1 / Double(soffitLights.count))
            let offset = mean - site.center
            lamp(offset.dot(site.along), first.base - 0.6, offset.dot(site.out), intensity: 240, reach: 7)
            for p in soffitLights { downlight(p, y: first.base - 0.265 - 0.03) }
        }
        frame.addChildNode(lamps)
        // Всё построенное — ещё и в категорию улицы: его светит вечерний свет у входа (общий бит 0 остаётся).
        root.enumerateHierarchy { node, _ in node.categoryBitMask |= WalkExteriorBuilder.exteriorBit }

        return Built(root: root, glow: [glowWarm], lamps: lamps, eave: eave, floors: floorNodes)
    }
}

// MARK: - Земля: газон участка и земля вокруг

/// Трава для земли прогулки: три масштаба (пятна оттенков 0,2–0,6 м, травинки, карта нормалей) и крупная
/// неравномерность поверх (`multiply`) с некратным шагом — не плоский цвет и без видимой сетки повторов.
enum GroundMaterials {
    /// `scale` — сколько раз 3‑метровая плитка травы повторяется на единицу UV поверхности: у SCNShape участка
    /// (UV 0…1 на весь газон) — размер газона / 3, у SCNFloor (UV — метры) — 1/3.
    static func grass(scale: Float) -> SCNMaterial { grass(scaleX: scale, scaleY: scale, macro: nil) }

    /// Как `grass(scale:)`, но шаг по осям свой; `macro` — своя картинка неравномерности на всю поверхность
    /// (UV 0…1, без повтора), например с полосами покоса; nil — бесшовный шум с некратным шагом.
    static func grass(scaleX: Float, scaleY: Float, macro: UIImage?) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = ExteriorArt.grass
        m.normal.contents = ExteriorArt.grassNormal
        m.normal.intensity = 0.5
        m.roughness.contents = NSNumber(value: 0.96)
        m.metalness.contents = NSNumber(value: 0)
        let tile = SCNMatrix4MakeScale(max(0.01, scaleX), max(0.01, scaleY), 1)
        for property in [m.diffuse, m.normal] {
            property.wrapS = .repeat
            property.wrapT = .repeat
            property.mipFilter = .linear
            property.maxAnisotropy = 8
            property.contentsTransform = tile
        }
        if let macro {
            m.multiply.contents = macro
            m.multiply.wrapS = .clamp
            m.multiply.wrapT = .clamp
        } else {
            m.multiply.contents = ExteriorArt.grassMacro
            m.multiply.wrapS = .repeat
            m.multiply.wrapT = .repeat
            // Некратно шагу травы: пятна не повторяются вместе с травинками.
            m.multiply.contentsTransform = SCNMatrix4MakeScale(max(0.002, scaleX / 7.7), max(0.002, scaleY / 6.3), 1)
        }
        m.multiply.mipFilter = .linear
        return m
    }
}

/// Повторяемый генератор случайных чисел: двор, сад и улица одинаковые при каждом открытии.
private struct ExteriorDice {
    var seed: UInt64
    mutating func next() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 33) / Double(UInt32.max >> 1)
    }
    /// Случайное от a до b.
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * min(1, next()) }
}

// MARK: - Процедурные текстуры улицы

/// Рисуются один раз; всё, что заходит за край, повторяется с другой стороны — текстуры без шва.
private enum ExteriorArt {
    static func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
        UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)).cgColor
    }

    /// RGBA‑холст size×size (sRGB): рисуем; `luma` — яркость пикселей (поле высот для карты нормалей).
    static func canvas(_ size: Int, luma wantLuma: Bool = false, _ draw: (CGContext) -> Void) -> (image: UIImage, luma: [Float]) {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (UIImage(), []) }
        draw(context)
        var luma: [Float] = []
        if wantLuma, let data = context.data {
            let pixels = data.bindMemory(to: UInt8.self, capacity: size * size * 4)
            luma = [Float](repeating: 0, count: size * size)
            for i in 0..<(size * size) {
                let r = Float(pixels[i * 4]), g = Float(pixels[i * 4 + 1]), b = Float(pixels[i * 4 + 2])
                luma[i] = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
            }
        }
        guard let image = context.makeImage() else { return (UIImage(), luma) }
        return (UIImage(cgImage: image), luma)
    }

    /// Фигура в `rect` и её копии со сдвигом на размер холста там, где она заходит за край.
    static func wrapped(_ rect: CGRect, _ size: CGFloat, _ body: (CGRect) -> Void) {
        for dx in [-size, 0, size] {
            for dy in [-size, 0, size] {
                let moved = rect.offsetBy(dx: dx, dy: dy)
                if moved.maxX > 0, moved.minX < size, moved.maxY > 0, moved.minY < size { body(moved) }
            }
        }
    }

    /// Мягкое круглое пятно (радиальный градиент к прозрачному), с повтором по краям.
    static func blotch(_ context: CGContext, _ size: CGFloat, x: Double, y: Double, radius: Double, _ c: (Double, Double, Double), alpha: Double) {
        let colors = [color(c.0, c.1, c.2, alpha), color(c.0, c.1, c.2, 0)] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) else { return }
        let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
        wrapped(rect, size) { r in
            let center = CGPoint(x: r.midX, y: r.midY)
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(radius), options: [])
        }
    }

    /// Карта нормалей по полю высот (касательное пространство, края — по кругу).
    static func normals(_ height: [Float], _ size: Int, strength: Float) -> UIImage {
        guard height.count == size * size, size > 1 else { return UIImage() }
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            let row = y * size, up = ((y + size - 1) % size) * size, down = ((y + 1) % size) * size
            for x in 0..<size {
                let left = (x + size - 1) % size, right = (x + 1) % size
                let dx = (height[row + right] - height[row + left]) * strength
                let dy = (height[down + x] - height[up + x]) * strength
                let inverse = 1 / (dx * dx + dy * dy + 1).squareRoot()
                let i = (row + x) * 4
                bytes[i] = UInt8(max(0, min(255, (0.5 - 0.5 * dx * inverse) * 255)))
                bytes[i + 1] = UInt8(max(0, min(255, (0.5 + 0.5 * dy * inverse) * 255)))
                bytes[i + 2] = UInt8(max(0, min(255, (0.5 + 0.5 * inverse) * 255)))
            }
        }
        return rgba(bytes, width: size, height: size)
    }

    /// Карта нормалей полос: профиль по высоте картинки (`profile(t)` — высота при t 0…1), по ширине — ровно.
    static func ribs(rows: Int, strength: Float, _ profile: (Float) -> Float) -> UIImage {
        let width = 4
        var bytes = [UInt8](repeating: 255, count: width * rows * 4)
        for y in 0..<rows {
            let t0 = Float(y) / Float(rows), t1 = Float(y + 1) / Float(rows)
            let slope = (profile(t1) - profile(t0)) * Float(rows) / 64 * strength
            let inverse = 1 / (slope * slope + 1).squareRoot()
            for x in 0..<width {
                let i = (y * width + x) * 4
                bytes[i] = 128
                bytes[i + 1] = UInt8(max(0, min(255, (0.5 + 0.5 * slope * inverse) * 255)))
                bytes[i + 2] = UInt8(max(0, min(255, (0.5 + 0.5 * inverse) * 255)))
            }
        }
        return rgba(bytes, width: width, height: rows)
    }

    static func rgba(_ bytes: [UInt8], width: Int, height: Int) -> UIImage {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return UIImage() }
        return UIImage(cgImage: image)
    }

    // MARK: Трава

    /// Травинки: короткие штрихи пучками оттенков (один путь на оттенок — быстро), с повтором по краям.
    private static func blades(_ context: CGContext, _ size: Int, count: Int, seed: UInt64, length: ClosedRange<Double>,
                               tones: [(Double, Double, Double)], alpha: Double, width: Double) {
        var dice = ExteriorDice(seed: seed)
        let s = Double(size)
        let paths = tones.map { _ in CGMutablePath() }
        for _ in 0..<count {
            let x = dice.next() * s, y = dice.next() * s
            let tone = min(tones.count - 1, Int(dice.next() * Double(tones.count)))
            let reach = dice.range(length.lowerBound, length.upperBound)
            let lean = (dice.next() - 0.5) * reach * 0.7
            for dx in [-s, 0, s] where x + dx > -16 && x + dx < s + 16 {
                for dy in [-s, 0, s] where y + dy > -16 && y + dy < s + 16 {
                    paths[tone].move(to: CGPoint(x: x + dx, y: y + dy))
                    paths[tone].addLine(to: CGPoint(x: x + dx + lean, y: y + dy - reach))
                }
            }
        }
        context.setLineCap(.round)
        context.setLineWidth(CGFloat(width))
        for (index, path) in paths.enumerated() {
            let c = tones[index]
            context.setStrokeColor(color(c.0, c.1, c.2, alpha))
            context.addPath(path)
            context.strokePath()
        }
    }

    /// Трава 1024² на 3 м: пятна оттенков (жёлто‑зелёные, сине‑зелёные, подсохшие), 20 тыс. травинок, тени у корней.
    static let grass: UIImage = {
        let size = 1024
        return canvas(size) { context in
            context.setFillColor(color(0.33, 0.47, 0.23))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            var dice = ExteriorDice(seed: 1207)
            let patches: [(Double, Double, Double)] = [(0.42, 0.5, 0.2), (0.25, 0.41, 0.23), (0.45, 0.46, 0.27), (0.29, 0.45, 0.19), (0.36, 0.52, 0.24)]
            for _ in 0..<54 {
                let c = patches[Int(dice.next() * Double(patches.count)) % patches.count]
                blotch(context, CGFloat(size), x: dice.next() * Double(size), y: dice.next() * Double(size), radius: dice.range(60, 200), c, alpha: dice.range(0.25, 0.45))
            }
            // Тени у корней: мелкие тёмные пятнышки.
            context.setFillColor(color(0.16, 0.24, 0.11, 0.45))
            for _ in 0..<3200 {
                let r = dice.range(1, 3)
                context.fillEllipse(in: CGRect(x: dice.next() * Double(size), y: dice.next() * Double(size), width: r, height: r))
            }
            blades(context, size, count: 12000, seed: 31, length: 4...11, tones: [(0.2, 0.32, 0.12), (0.25, 0.38, 0.15), (0.3, 0.44, 0.18), (0.24, 0.36, 0.17)], alpha: 0.6, width: 1.6)
            blades(context, size, count: 8000, seed: 32, length: 3...9, tones: [(0.4, 0.55, 0.24), (0.46, 0.58, 0.27), (0.5, 0.56, 0.3), (0.36, 0.52, 0.22)], alpha: 0.55, width: 1.2)
        }.image
    }()

    /// Рельеф травы 512² (тот же шаг 3 м): травинки — гребни.
    static let grassNormal: UIImage = {
        let size = 512
        let field = canvas(size, luma: true) { context in
            context.setFillColor(color(0.45, 0.45, 0.45))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            blades(context, size, count: 7000, seed: 33, length: 2...6, tones: [(0.75, 0.75, 0.75), (0.95, 0.95, 0.95), (0.6, 0.6, 0.6)], alpha: 0.8, width: 1.1)
            blades(context, size, count: 2500, seed: 34, length: 2...5, tones: [(0.2, 0.2, 0.2)], alpha: 0.6, width: 1)
        }
        return normals(field.luma, size, strength: 2.4)
    }()

    /// Крупная неравномерность (multiply, бесшовно): светлее/темнее на ±10 %.
    static let grassMacro: UIImage = {
        let size = 256
        return canvas(size) { context in
            context.setFillColor(color(0.95, 0.95, 0.95))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            var dice = ExteriorDice(seed: 77)
            for _ in 0..<46 {
                let v = dice.range(0.84, 1.0)
                blotch(context, CGFloat(size), x: dice.next() * Double(size), y: dice.next() * Double(size), radius: dice.range(18, 70), (v, v, v * 0.98), alpha: dice.range(0.4, 0.8))
            }
        }.image
    }()

    /// Неравномерность газона участка (multiply на весь газон, UV 0…1): пятна и полосы покоса 1,2 м поперёк `stripesAlongU`.
    static func lawnMacro(width: Double, depth: Double, stripesAlongU: Bool, seed: UInt64) -> UIImage {
        let size = 512
        return canvas(size) { context in
            context.setFillColor(color(0.95, 0.95, 0.95))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            // Полосы покоса: через одну светлее/темнее на ~4 %.
            let span = stripesAlongU ? width : depth
            let band = Double(size) * 1.2 / max(1.2, span)
            var k = 0
            var at = 0.0
            while at < Double(size) {
                if k % 2 == 1 {
                    context.setFillColor(color(0.9, 0.9, 0.89, 0.9))
                    let rect = stripesAlongU ? CGRect(x: at, y: 0, width: band, height: Double(size)) : CGRect(x: 0, y: at, width: Double(size), height: band)
                    context.fill(rect)
                }
                at += band
                k += 1
            }
            var dice = ExteriorDice(seed: seed)
            for _ in 0..<40 {
                let v = dice.range(0.82, 1.0)
                let radius = dice.range(10, 46)
                let center = (x: dice.next() * Double(size), y: dice.next() * Double(size))
                let colors = [color(v, v, v * 0.97, dice.range(0.35, 0.7)), color(v, v, v * 0.97, 0)] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
                    let c = CGPoint(x: center.x, y: center.y)
                    context.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: CGFloat(radius), options: [])
                }
            }
        }.image
    }

    // MARK: Листва, хвоя, кора

    /// Листва 256²: листики в нескольких тонах (снизу тёмные, сверху светлые) по тёмной основе и рельеф по ним.
    static func leaves(seed: UInt64, ground: (Double, Double, Double), tones: [(Double, Double, Double)], count: Int,
                       length: ClosedRange<Double>) -> (image: UIImage, normal: UIImage) {
        let size = 256
        let drawn = canvas(size, luma: true) { context in
            context.setFillColor(color(ground.0, ground.1, ground.2))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            var dice = ExteriorDice(seed: seed)
            for k in 0..<count {
                let depth: Double = Double(k) / Double(count) * Double(tones.count)
                let scatter: Double = dice.next() * 1.4
                let layer = min(tones.count - 1, Int(depth + scatter))
                let c = tones[layer]
                let w = dice.range(length.lowerBound, length.upperBound), h = w * dice.range(0.4, 0.6)
                let x = dice.next() * Double(size), y = dice.next() * Double(size)
                let angle = dice.next() * .pi
                context.setFillColor(color(c.0, c.1, c.2))
                wrapped(CGRect(x: x - w, y: y - w, width: 2 * w, height: 2 * w), CGFloat(size)) { r in
                    context.saveGState()
                    context.translateBy(x: r.midX, y: r.midY)
                    context.rotate(by: CGFloat(angle))
                    context.fillEllipse(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
                    context.restoreGState()
                }
            }
        }
        return (drawn.image, normals(drawn.luma, size, strength: 3.2))
    }

    /// Клён и кусты: тёмно‑зелёная листва.
    static let foliage = leaves(seed: 4242, ground: (0.16, 0.26, 0.11),
                                tones: [(0.2, 0.32, 0.13), (0.27, 0.4, 0.16), (0.34, 0.48, 0.2), (0.41, 0.55, 0.24), (0.5, 0.62, 0.3)],
                                count: 1700, length: 5...11)
    /// Берёза: мелкая светлая жёлто‑зелёная листва.
    static let birchLeaves = leaves(seed: 4343, ground: (0.2, 0.3, 0.12),
                                    tones: [(0.3, 0.43, 0.15), (0.38, 0.52, 0.19), (0.46, 0.59, 0.23), (0.54, 0.65, 0.28), (0.62, 0.7, 0.34)],
                                    count: 2100, length: 4...8)
    /// Самшит и стриженая изгородь: мелкие тёмные листья.
    static let boxwood = leaves(seed: 4444, ground: (0.09, 0.17, 0.08),
                                tones: [(0.13, 0.24, 0.1), (0.17, 0.3, 0.12), (0.22, 0.36, 0.15), (0.28, 0.42, 0.18)],
                                count: 3400, length: 3...6)

    /// Цветы 256²: зелёная основа и много мелких соцветий (гортензия — кремово‑белые, лаванда — сиреневые).
    static func blooms(seed: UInt64, ground: (Double, Double, Double), petals: [(Double, Double, Double)], count: Int, radius: ClosedRange<Double>) -> UIImage {
        canvas(256) { context in
            context.setFillColor(color(ground.0, ground.1, ground.2))
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            var dice = ExteriorDice(seed: seed)
            for _ in 0..<count {
                let c = petals[Int(dice.next() * Double(petals.count)) % petals.count]
                let r = dice.range(radius.lowerBound, radius.upperBound)
                let x = dice.next() * 256, y = dice.next() * 256
                // Тень под цветком, затем сам цветок: соцветие читается объёмным.
                context.setFillColor(color(c.0 * 0.55, c.1 * 0.55, c.2 * 0.55, 0.6))
                wrapped(CGRect(x: x - r + 0.8, y: y - r + 0.8, width: 2 * r, height: 2 * r), 256) { context.fillEllipse(in: $0) }
                context.setFillColor(color(c.0, c.1, c.2))
                wrapped(CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), 256) { context.fillEllipse(in: $0) }
            }
        }.image
    }

    static let hydrangea = blooms(seed: 4545, ground: (0.5, 0.55, 0.45),
                                  petals: [(0.95, 0.94, 0.9), (0.9, 0.9, 0.86), (0.97, 0.96, 0.93), (0.86, 0.88, 0.9)], count: 1400, radius: 2...4.5)
    static let lavender = blooms(seed: 4646, ground: (0.3, 0.36, 0.3),
                                 petals: [(0.47, 0.4, 0.66), (0.54, 0.46, 0.72), (0.42, 0.36, 0.6), (0.5, 0.52, 0.47)], count: 2600, radius: 1.2...2.6)

    /// Декоративный злак: вертикальные травинки соломенно‑зелёных тонов.
    static let tuft: UIImage = canvas(256) { context in
        context.setFillColor(color(0.24, 0.3, 0.15))
        context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        var dice = ExteriorDice(seed: 4747)
        context.setLineCap(.round)
        for _ in 0..<1800 {
            let v = dice.next()
            context.setStrokeColor(color(0.36 + 0.28 * v, 0.45 + 0.2 * v, 0.2 + 0.12 * v, 0.85))
            context.setLineWidth(CGFloat(dice.range(0.8, 1.8)))
            let x = dice.next() * 256, y = dice.next() * 256, reach = dice.range(14, 40), lean = dice.range(-5, 5)
            for dx in [-256.0, 0, 256] {
                for dy in [-256.0, 0, 256] {
                    context.move(to: CGPoint(x: x + dx, y: y + dy))
                    context.addLine(to: CGPoint(x: x + dx + lean, y: y + dy - reach))
                }
            }
            context.strokePath()
        }
    }.image

    /// Штукатурка соседних домов: мягкие пятна и мелкое зерно на цвете `base` (бесшовно, 2 × 2 м).
    static func render(_ base: (Double, Double, Double), seed: UInt64) -> UIImage {
        canvas(256) { context in
            context.setFillColor(color(base.0, base.1, base.2))
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            var dice = ExteriorDice(seed: seed)
            for _ in 0..<14 {
                let k = dice.range(0.9, 1.04)
                blotch(context, 256, x: dice.next() * 256, y: dice.next() * 256, radius: dice.range(30, 90), (base.0 * k, base.1 * k, base.2 * k), alpha: 0.5)
            }
            for _ in 0..<2600 {
                let k = dice.range(0.86, 1.08)
                context.setFillColor(color(base.0 * k, base.1 * k, base.2 * k, 0.7))
                context.fillEllipse(in: CGRect(x: dice.next() * 256, y: dice.next() * 256, width: 1.4, height: 1.4))
            }
        }.image
    }

    /// Гранит бордюра: серый с вкраплениями.
    static let granite: UIImage = canvas(128) { context in
        context.setFillColor(color(0.55, 0.55, 0.54))
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        var dice = ExteriorDice(seed: 74)
        for _ in 0..<1600 {
            let v = dice.range(0.25, 0.85)
            context.setFillColor(color(v, v, v * 0.98, 0.8))
            let r = dice.range(0.8, 2)
            context.fillEllipse(in: CGRect(x: dice.next() * 128, y: dice.next() * 128, width: r, height: r))
        }
    }.image

    /// Хвоя 256²: пучки иголок (короткие тёмные сине‑зелёные штрихи из центра пучка).
    static let needles: (image: UIImage, normal: UIImage) = {
        let size = 256
        let drawn = canvas(size, luma: true) { context in
            context.setFillColor(color(0.08, 0.15, 0.1))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            var dice = ExteriorDice(seed: 5151)
            let tones: [(Double, Double, Double)] = [(0.14, 0.25, 0.15), (0.2, 0.33, 0.19), (0.27, 0.41, 0.23), (0.35, 0.49, 0.28)]
            let paths = tones.map { _ in CGMutablePath() }
            for k in 0..<520 {
                let tone = min(tones.count - 1, Int(Double(k) / 520 * Double(tones.count) + dice.next()))
                let x = dice.next() * Double(size), y = dice.next() * Double(size)
                for _ in 0..<9 {
                    let angle = dice.next() * 2 * .pi
                    let reach = dice.range(5, 12)
                    for dx in [-Double(size), 0, Double(size)] where x + dx > -14 && x + dx < Double(size) + 14 {
                        for dy in [-Double(size), 0, Double(size)] where y + dy > -14 && y + dy < Double(size) + 14 {
                            paths[tone].move(to: CGPoint(x: x + dx, y: y + dy))
                            paths[tone].addLine(to: CGPoint(x: x + dx + cos(angle) * reach, y: y + dy + sin(angle) * reach))
                        }
                    }
                }
            }
            context.setLineCap(.round)
            context.setLineWidth(1.3)
            for (index, path) in paths.enumerated() {
                let c = tones[index]
                context.setStrokeColor(color(c.0, c.1, c.2))
                context.addPath(path)
                context.strokePath()
            }
        }
        return (drawn.image, normals(drawn.luma, size, strength: 3))
    }()

    /// Кора: основа, вертикальные пластины и трещины (сосна внизу, клён).
    static func bark(base: (Double, Double, Double), plate: (Double, Double, Double), crack: (Double, Double, Double), seed: UInt64) -> (image: UIImage, normal: UIImage) {
        let size = 256
        let drawn = canvas(size, luma: true) { context in
            context.setFillColor(color(base.0, base.1, base.2))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            var dice = ExteriorDice(seed: seed)
            for _ in 0..<90 {
                let w = dice.range(10, 30), h = dice.range(28, 90)
                let shade = dice.range(-0.05, 0.05)
                context.setFillColor(color(plate.0 + shade, plate.1 + shade, plate.2 + shade))
                wrapped(CGRect(x: dice.next() * Double(size), y: dice.next() * Double(size), width: w, height: h), CGFloat(size)) { r in
                    context.addPath(CGPath(roundedRect: r, cornerWidth: CGFloat(w * 0.35), cornerHeight: CGFloat(w * 0.35), transform: nil))
                    context.fillPath()
                }
            }
            context.setStrokeColor(color(crack.0, crack.1, crack.2))
            for _ in 0..<26 {
                var x = dice.next() * Double(size)
                context.setLineWidth(CGFloat(dice.range(1.5, 3.5)))
                let path = CGMutablePath()
                path.move(to: CGPoint(x: x, y: 0))
                for step in 1...8 {
                    x += (dice.next() - 0.5) * 8
                    path.addLine(to: CGPoint(x: x, y: Double(size) * Double(step) / 8))
                }
                context.addPath(path)
                context.strokePath()
            }
        }
        return (drawn.image, normals(drawn.luma, size, strength: 3.5))
    }

    static let pineBark = bark(base: (0.3, 0.25, 0.21), plate: (0.42, 0.34, 0.28), crack: (0.12, 0.1, 0.09), seed: 61)
    static let mapleBark = bark(base: (0.36, 0.33, 0.3), plate: (0.45, 0.42, 0.38), crack: (0.17, 0.15, 0.14), seed: 62)

    /// Верх ствола сосны: оранжевая шелушащаяся кора.
    static let pineUpper: UIImage = canvas(256) { context in
        context.setFillColor(color(0.72, 0.43, 0.23))
        context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        var dice = ExteriorDice(seed: 63)
        for _ in 0..<700 {
            let light = dice.next() < 0.5
            context.setFillColor(light ? color(0.84, 0.57, 0.33, 0.8) : color(0.55, 0.3, 0.16, 0.7))
            let w = dice.range(4, 14), h = dice.range(3, 8)
            wrapped(CGRect(x: dice.next() * 256, y: dice.next() * 256, width: w, height: h), 256) { context.fillEllipse(in: $0) }
        }
    }.image

    /// Берёза: белая кора с тёмными чечевичками поперёк ствола.
    static let birchBark: UIImage = canvas(256) { context in
        context.setFillColor(color(0.9, 0.89, 0.85))
        context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        var dice = ExteriorDice(seed: 64)
        for _ in 0..<60 {
            context.setFillColor(color(0.78, 0.77, 0.73, 0.6))
            wrapped(CGRect(x: dice.next() * 256, y: dice.next() * 256, width: dice.range(10, 40), height: dice.range(4, 12)), 256) { context.fillEllipse(in: $0) }
        }
        for _ in 0..<150 {
            context.setFillColor(color(0.1, 0.1, 0.1, dice.range(0.6, 0.95)))
            wrapped(CGRect(x: dice.next() * 256, y: dice.next() * 256, width: dice.range(6, 34), height: dice.range(1.5, 4)), 256) { context.fillEllipse(in: $0) }
        }
    }.image

    // MARK: Мульча, асфальт, брусчатка

    static let mulch: UIImage = canvas(256) { context in
        context.setFillColor(color(0.12, 0.085, 0.065))
        context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        var dice = ExteriorDice(seed: 71)
        for _ in 0..<2600 {
            let v = dice.range(0.15, 0.32)
            context.setFillColor(color(v, v * 0.68, v * 0.45))
            let w = dice.range(2, 7), h = dice.range(1.5, 3.5)
            let angle = dice.next() * .pi
            wrapped(CGRect(x: dice.next() * 256, y: dice.next() * 256, width: w, height: w), 256) { r in
                context.saveGState()
                context.translateBy(x: r.midX, y: r.midY)
                context.rotate(by: CGFloat(angle))
                context.fill(CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
                context.restoreGState()
            }
        }
    }.image

    static let asphalt: UIImage = canvas(256) { context in
        context.setFillColor(color(0.2, 0.2, 0.21))
        context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        var dice = ExteriorDice(seed: 72)
        for _ in 0..<5 {
            blotch(context, 256, x: dice.next() * 256, y: dice.next() * 256, radius: dice.range(30, 80), (0.17, 0.17, 0.18), alpha: 0.6)
        }
        for _ in 0..<6000 {
            let v = dice.range(0.1, 0.42)
            context.setFillColor(color(v, v, v * 1.02))
            let r = dice.range(0.8, 2.2)
            context.fillEllipse(in: CGRect(x: dice.next() * 256, y: dice.next() * 256, width: r, height: r))
        }
    }.image

    /// Брусчатка 1 × 1 м: кирпичики 20 × 10 см вперевязку, оттенки серо‑бежевые, швы тёмные; рельеф по швам.
    static let pavers: (image: UIImage, normal: UIImage) = {
        let size = 256
        let drawn = canvas(size, luma: true) { context in
            context.setFillColor(color(0.3, 0.29, 0.27))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            var dice = ExteriorDice(seed: 73)
            let brick = Double(size) / 5, row = Double(size) / 10
            for r in 0..<10 {
                let offset = r % 2 == 0 ? 0 : brick / 2
                for c in -1..<6 {
                    let v = dice.range(0.52, 0.66)
                    context.setFillColor(color(v, v * 0.97, v * 0.92))
                    let rect = CGRect(x: Double(c) * brick + offset + 1.2, y: Double(r) * row + 1.2, width: brick - 2.4, height: row - 2.4)
                    context.addPath(CGPath(roundedRect: rect, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
                    context.fillPath()
                }
            }
            for _ in 0..<900 {
                let v = dice.range(0.4, 0.75)
                context.setFillColor(color(v, v, v * 0.95, 0.35))
                let r = dice.range(1, 2.5)
                context.fillEllipse(in: CGRect(x: dice.next() * Double(size), y: dice.next() * Double(size), width: r, height: r))
            }
        }
        return (drawn.image, normals(drawn.luma, size, strength: 2.5))
    }()

    /// Рёбра секционных ворот: два мелких ребра на плитку.
    static let garageRibs: UIImage = ribs(rows: 64, strength: 3) { t in
        let d = abs(t - 0.5)
        return d < 0.06 ? Float(0.5 + 0.5 * cos(Double(d / 0.06) * .pi)) : 0
    }

    /// Фальцевая кровля: стоячий фальц раз в плитку (плитка — 0,45 м).
    static let roofSeams: UIImage = ribs(rows: 64, strength: 4) { t in
        let d = abs(t - 0.5)
        return d < 0.05 ? Float(1 - d / 0.05) : 0
    }
}

// MARK: - Своя сетка: кроны, кусты, клумбы, дорога

private typealias V3 = SIMD3<Double>
private func v3(_ p: PlanPoint, _ y: Double) -> V3 { V3(p.x, y, p.y) }
private func dot3(_ a: V3, _ b: V3) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
private func cross3(_ a: V3, _ b: V3) -> V3 { V3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
private func unit3(_ a: V3, _ fallback: V3 = V3(0, 1, 0)) -> V3 {
    let length = dot3(a, a).squareRoot()
    return length > 1e-12 ? a / length : fallback
}

/// Вершины, нормали, UV и затенение (цвет вершины: низ и сердцевина кроны темнее) — одной геометрией на группу:
/// несколько вызовов отрисовки вместо сотен узлов. Треугольники — по материалам (`Part`).
private struct ExteriorMesh {
    enum Part: Int, CaseIterable {
        case pineBark, pineUpper, birchBark, mapleBark, needles, leaves, birchLeaves, boxwood, hydrangea, lavender, tuft
        case mulch, pavers, asphalt, kerb, marking
    }
    enum Tree { case pine, birch, maple }
    enum Shrub { case hydrangea, boxwood, lavender, grass }

    private var positions: [SCNVector3] = []
    private var normals: [SCNVector3] = []
    private var uvs: [CGPoint] = []
    private var shades: [Float] = []
    private var parts = [[UInt32]](repeating: [], count: Part.allCases.count)

    var isEmpty: Bool { parts.allSatisfy(\.isEmpty) }

    /// `warm` — оттенок: у солнечных веток листва желтее, в тени кроны — синее.
    private mutating func vertex(_ p: V3, _ n: V3, u: Double, v: Double, shade: Double, warm: Double = 0) {
        positions.append(SCNVector3(Float(p.x), Float(p.y), Float(p.z)))
        normals.append(SCNVector3(Float(n.x), Float(n.y), Float(n.z)))
        uvs.append(CGPoint(x: u, y: v))
        let s = max(0.05, min(1.15, shade))
        shades.append(contentsOf: [Float(s * (1 + warm)), Float(s), Float(s * (0.98 - warm))])
    }

    /// Сетка (rows + 1) × (cols + 1) вершин, строки снизу вверх, столбцы — против часовой сверху: лицом наружу.
    private mutating func quads(_ part: Part, base: UInt32, rows: Int, cols: Int) {
        let stride = UInt32(cols + 1)
        for i in 0..<rows {
            for j in 0..<cols {
                let a = base + UInt32(i) * stride + UInt32(j), b = a + 1, c = a + stride, d = c + 1
                parts[part.rawValue].append(contentsOf: [a, c, b, b, c, d])
            }
        }
    }

    /// Неровный ком листвы (кусты и цветы): эллипсоид `radii` с плавными буграми (сумма волн со своей фазой; у полюсов — ровно).
    mutating func clump(_ part: Part, center c: V3, radii r: V3, seed: UInt64, rings: Int, segments: Int, bumps: Double,
                        repeatU: Double = 3, repeatV: Double = 2, light: Double = 1) {
        guard rings >= 2, segments >= 3 else { return }
        var dice = ExteriorDice(seed: seed)
        let waves = (0..<5).map { _ in
            (k: Double(1 + Int(dice.next() * 3.99)), m: Double(1 + Int(dice.next() * 2.99)), p: dice.next() * 2 * .pi, q: dice.next() * 2 * .pi, a: dice.range(0.4, 1))
        }
        let columns = segments + 1
        var grid = [V3](repeating: c, count: (rings + 1) * columns)
        for i in 0...rings {
            let theta = Double.pi * (1 - Double(i) / Double(rings))
            let st = sin(theta), ct = cos(theta)
            for j in 0...segments {
                let phi = 2 * Double.pi * Double(j % segments) / Double(segments)
                var bump = 0.0
                for w in waves { bump += w.a * sin(w.k * phi + w.p) * sin(w.m * theta + w.q) }
                let rad = max(0.45, 1 + bumps * bump / 3 * st)
                // i = 0 — низ (θ = π), i = rings — верх: строки снизу вверх, как у трубки.
                grid[i * columns + j] = V3(c.x + r.x * rad * st * cos(phi), c.y + r.y * rad * ct, c.z + r.z * rad * st * sin(phi))
            }
        }
        func at(_ i: Int, _ j: Int) -> V3 { grid[i * columns + ((j % segments) + segments) % segments] }
        let base = UInt32(positions.count)
        for i in 0...rings {
            for j in 0...segments {
                let p = grid[i * columns + j]
                var n: V3
                if i == 0 { n = V3(0, -1, 0) } else if i == rings { n = V3(0, 1, 0) } else {
                    n = cross3(at(i + 1, j) - at(i - 1, j), at(i, j + 1) - at(i, j - 1))
                }
                n = unit3(n, unit3(p - c))
                if dot3(n, p - c) < 0 { n = -n }
                let shade = light * (0.56 + 0.44 * (0.5 + 0.5 * n.y))
                vertex(p, n, u: Double(j) / Double(segments) * repeatU, v: Double(i) / Double(rings) * repeatV, shade: shade)
            }
        }
        quads(part, base: base, rows: rings, cols: segments)
    }

    /// Лапа листвы или хвои: звезда с рваным краем, середина приподнята, концы опущены. Из таких крона получается с просветами и
    /// неровная по краю, а не из шаров. `face` — куда лапа смотрит, `along` — куда вытянута (в `stretch` раз).
    mutating func spray(_ part: Part, at c: V3, face: V3, along: V3, radius r: Double, stretch: Double, spikes: Int, crown: V3, light: Double,
                        dice: inout ExteriorDice) {
        let up = unit3(face), across = unit3(cross3(up, along), V3(1, 0, 0)), ahead = cross3(across, up)
        let warm = dice.range(-0.07, 0.09), shiftU = dice.next(), shiftV = dice.next()
        let rim = (0..<spikes * 2).map { k -> (p: V3, u: Double, v: Double) in
            let a = (Double(k) + dice.range(-0.3, 0.3)) * .pi / Double(spikes)
            let reach = k % 2 == 0 ? dice.range(0.72, 1.2) : dice.range(0.42, 0.68)
            let x = cos(a) * reach * stretch, y = sin(a) * reach
            return (c + (ahead * x + across * y - up * (0.3 * reach * reach)) * r, x * r * 0.9 + shiftU, y * r * 0.9 + shiftV)
        }
        for side in [1.0, -1.0] {
            let base = UInt32(positions.count), middle = c + up * (side > 0 ? r * 0.2 : r * -0.06)
            /// Свет — как на круглой кроне, лапа его только ломает; изнанка и сердцевина темнее концов.
            func lit(_ p: V3, tip: Double) -> (V3, Double) {
                let n = unit3(unit3(p - crown) * 0.75 + up * (0.55 * side) + V3(0, 0.2, 0))
                return (n, light * (side > 0 ? 1 : 0.62) * (0.62 + 0.3 * tip + 0.12 * n.y))
            }
            let heart = lit(middle, tip: 0)
            vertex(middle, heart.0, u: shiftU, v: shiftV, shade: heart.1, warm: warm)
            for point in rim {
                let edge = lit(point.p, tip: 1)
                vertex(point.p, edge.0, u: point.u, v: point.v, shade: edge.1, warm: warm)
            }
            for k in 0..<UInt32(rim.count) {
                let a = base + 1 + k, b = base + 1 + (k + 1) % UInt32(rim.count)
                parts[part.rawValue].append(contentsOf: side > 0 ? [base, a, b] : [base, b, a])
            }
        }
    }

    /// Ствол или ветка: трубка по ломаной `path` (снизу вверх) с радиусами `radii`; v — по длине (`metersPerV` м на повтор).
    mutating func tube(_ part: Part, path: [V3], radii: [Double], segments: Int, repeatU: Double = 1, metersPerV: Double = 1, light: Double = 1) {
        guard path.count >= 2, radii.count == path.count, segments >= 3 else { return }
        let base = UInt32(positions.count)
        var travelled = 0.0
        for (i, p) in path.enumerated() {
            if i > 0 { travelled += dot3(p - path[i - 1], p - path[i - 1]).squareRoot() }
            let t = unit3(path[min(i + 1, path.count - 1)] - path[max(i - 1, 0)])
            let reference = abs(t.z) > 0.9 ? V3(1, 0, 0) : V3(0, 0, 1)
            let x = unit3(cross3(t, reference), V3(1, 0, 0))
            let z = cross3(x, t)
            for j in 0...segments {
                let phi = 2 * Double.pi * Double(j % segments) / Double(segments)
                let n = x * cos(phi) + z * sin(phi)
                vertex(p + n * radii[i], n, u: Double(j) / Double(segments) * repeatU, v: travelled / max(0.05, metersPerV),
                       shade: light * (0.8 + 0.2 * (0.5 + 0.5 * n.y)))
            }
        }
        quads(part, base: base, rows: path.count - 1, cols: segments)
    }

    /// Плита или брус по выпуклому многоугольнику плана: верх и бока; текстура — в метрах мира (`metersPerUV` на повтор).
    mutating func block(_ part: Part, _ polygon: [PlanPoint], bottom: Double, top: Double, metersPerUV: Double, sides: Bool = true, shade: Double = 1) {
        guard polygon.count >= 3, top > bottom else { return }
        var ring = polygon
        var area = 0.0
        for k in ring.indices {
            let p = ring[k], q = ring[(k + 1) % ring.count]
            area += p.x * q.y - q.x * p.y
        }
        // Обход, при котором верх смотрит вверх (лицевая сторона — против часовой, если смотреть сверху).
        if area > 0 { ring.reverse() }
        let m = max(0.05, metersPerUV)
        let base = UInt32(positions.count)
        for p in ring { vertex(v3(p, top), V3(0, 1, 0), u: p.x / m, v: p.y / m, shade: shade) }
        for k in 1..<(ring.count - 1) { parts[part.rawValue].append(contentsOf: [base, base + UInt32(k), base + UInt32(k + 1)]) }
        guard sides else { return }
        for k in ring.indices {
            let p = ring[k], q = ring[(k + 1) % ring.count]
            let e = q - p
            let length = e.length
            guard length > 1e-6 else { continue }
            let n = V3(-e.y / length, 0, e.x / length)
            let s0 = UInt32(positions.count)
            vertex(v3(p, bottom), n, u: 0, v: bottom / m, shade: shade * 0.85)
            vertex(v3(q, bottom), n, u: length / m, v: bottom / m, shade: shade * 0.85)
            vertex(v3(q, top), n, u: length / m, v: top / m, shade: shade)
            vertex(v3(p, top), n, u: 0, v: top / m, shade: shade)
            parts[part.rawValue].append(contentsOf: [s0, s0 + 1, s0 + 2, s0, s0 + 2, s0 + 3])
        }
    }

    // MARK: Деревья

    /// Дерево с основанием `base` высотой `height`, м. `lod`: 2 — рядом (ветки, полсотни лап в кроне), 1 — лес у участка,
    /// 0 — лес вдали: те же силуэты, в разы меньше вершин.
    /// Сосна: голый ствол, вверху — рыжая кора, крона ярусами в верхней половине. Берёза: белый ствол с наклоном, узкая
    /// овальная крона из пониклых прядей. Клён: толстый ствол, три ветви, круглая крона. Листва и хвоя — лапами (`spray`).
    mutating func tree(_ kind: Tree, at base: V3, height h: Double, seed: UInt64, lod: Int) {
        var dice = ExteriorDice(seed: seed)
        let far = lod <= 0, near = lod >= 2
        let leanX = dice.range(-1, 1), leanZ = dice.range(-1, 1), phase = dice.next() * 6.28
        let tint = dice.range(0.9, 1)
        switch kind {
        case .pine:
            let bend = 0.3 * h / 14
            func axis(_ y: Double) -> V3 {
                let t = y / h
                return base + V3(leanX * bend * t * t + 0.12 * sin(t * 5 + phase) * t, y, leanZ * bend * t * t + 0.12 * cos(t * 4 + phase) * t)
            }
            let r0 = 0.1 + 0.006 * h
            let split = 0.5 * h
            if !near {
                tube(.pineBark, path: [axis(-0.1), axis(split)], radii: [r0 * 1.2, r0 * 0.8], segments: far ? 5 : 7, metersPerV: 1.5)
                tube(.pineUpper, path: [axis(split), axis(0.96 * h)], radii: [r0 * 0.8, 0.05], segments: far ? 5 : 7, metersPerV: 1.2)
            } else {
                tube(.pineBark, path: [-0.1, 0.06 * h, 0.25 * h, split].map(axis), radii: [r0 * 1.35, r0 * 1.05, r0 * 0.95, r0 * 0.8], segments: 10, repeatU: 2, metersPerV: 1)
                tube(.pineUpper, path: [split, 0.7 * h, 0.85 * h, 0.97 * h].map(axis), radii: [r0 * 0.8, r0 * 0.6, r0 * 0.42, 0.035], segments: 8, repeatU: 2, metersPerV: 0.8)
            }
            // Крона ярусами: на каждом — ветки по кругу с плоскими лапами хвои, шире всего — в нижней трети.
            let crownBase = h * dice.range(0.55, 0.62), top = 0.96 * h, middle = axis(crownBase + (top - crownBase) * 0.45)
            let tiers = far ? 5 : near ? 7 : 6, branches = far ? 2 : near ? 5 : 4, spikes = far ? 4 : near ? 8 : 6
            var angle = dice.next() * 6.28
            for k in 0..<tiers {
                let t = Double(k) / Double(tiers - 1), y = crownBase + (top - crownBase) * t
                let swell = t < 0.3 ? 0.72 + t : max(0.16, 1.02 - 0.86 * pow((t - 0.3) / 0.7, 1.4))
                let wide = 0.16 * h * swell * (far ? 1.1 : 1)
                for j in 0..<branches {
                    angle += 6.28 / Double(branches) + dice.range(-0.35, 0.35)
                    let reach = wide * dice.range(0.62, 1.08), out = V3(cos(angle), 0, sin(angle))
                    let end = axis(y + dice.range(-0.02, 0.02) * h) + out * reach + V3(0, reach * 0.12, 0)
                    let size = max(0.05 * h, wide * dice.range(0.42, 0.58)) * (far ? 1.3 : near ? 1 : 1.08)
                    let face = V3(0, 1, 0) + out * dice.range(0.1, 0.5) + V3(dice.range(-0.2, 0.2), 0, dice.range(-0.2, 0.2))
                    spray(.needles, at: end, face: face, along: out, radius: size, stretch: 1.25, spikes: spikes, crown: middle, light: tint * dice.range(0.8, 1.08), dice: &dice)
                    guard near else { continue }
                    tube(.pineUpper, path: [axis(y - reach * 0.25), end], radii: [0.045 * h / 14, 0.015], segments: 4, metersPerV: 0.8, light: 0.85)
                    if j % 2 == 0, reach > 0.07 * h {
                        spray(.needles, at: axis(y) + out * (reach * 0.42) + V3(0, reach * 0.16, 0), face: V3(0, 1, 0) + out * 0.2, along: out, radius: size * 0.8,
                              stretch: 1.1, spikes: spikes - 1, crown: middle, light: tint * dice.range(0.62, 0.85), dice: &dice)
                    }
                }
            }
            spray(.needles, at: axis(top), face: V3(0, 1, 0), along: V3(1, 0, 0), radius: 0.055 * h, stretch: 1, spikes: spikes, crown: middle, light: tint, dice: &dice)
        case .birch:
            let bend = 0.5 * h / 12
            func axis(_ y: Double) -> V3 {
                let t = y / h
                return base + V3(leanX * bend * t + 0.08 * sin(t * 6 + phase), y, leanZ * bend * t + 0.08 * cos(t * 5 + phase))
            }
            let r0 = 0.07 + 0.005 * h
            tube(.birchBark, path: [-0.1, 0.2 * h, 0.45 * h, 0.7 * h, 0.92 * h].map(axis), radii: [r0 * 1.25, r0, r0 * 0.8, r0 * 0.55, 0.03],
                 segments: far ? 5 : 9, metersPerV: 1)
            // Пониклые пряди: лапы вытянуты вниз, крона — неровным яйцом.
            let count = far ? 11 : near ? 54 : 28, middle = axis(0.6 * h)
            for k in 0..<count {
                let t = (Double(k) + 0.5) / Double(count), a = Double(k) * 2.39996 + dice.range(-0.4, 0.4)
                let swell = sin(.pi * (0.12 + 0.8 * pow(1 - t, 0.85))), out = V3(cos(a), 0, sin(a))
                let reach = 0.2 * h * swell * (k % 3 == 2 ? dice.range(0.2, 0.5) : dice.range(0.7, 1.1))
                let y = 0.36 * h + 0.6 * h * t, size = h * (far ? 0.115 : near ? 0.062 : 0.078) * (0.7 + 0.5 * swell) * dice.range(0.8, 1.25)
                let end = axis(y) + out * reach
                spray(.birchLeaves, at: end, face: out + V3(dice.range(-0.4, 0.4), dice.range(0.1, 0.9), dice.range(-0.4, 0.4)), along: V3(0, -1, 0) + out * 0.35,
                      radius: size, stretch: 1.45, spikes: far ? 4 : near ? 7 : 6, crown: middle, light: tint * dice.range(k % 3 == 2 ? 0.6 : 0.8, 1.1), dice: &dice)
                if near, k % 4 == 0, reach > 0.25 {
                    tube(.birchBark, path: [axis(y - reach * 0.6), end], radii: [0.03, 0.01], segments: 4, metersPerV: 0.6, light: 0.9)
                }
            }
        case .maple:
            func axis(_ y: Double) -> V3 {
                let t = y / h
                return base + V3(leanX * 0.2 * t + 0.05 * sin(t * 4 + phase), y, leanZ * 0.2 * t)
            }
            let r0 = 0.12 + 0.01 * h
            tube(.mapleBark, path: [-0.1, 0.15 * h, (near ? 0.36 : 0.6) * h].map(axis), radii: [r0 * 1.3, r0 * 1.05, near ? r0 * 0.95 : r0 * 0.5], segments: far ? 5 : 10, repeatU: 2, metersPerV: 1)
            let start = dice.next() * 6.28
            let center = axis(0.64 * h)
            let reach = 0.3 * h
            if near {
                for l in 0..<3 {
                    let a = start + Double(l) * 2.1
                    let end = axis(0.7 * h) + V3(cos(a), 0, sin(a)) * (0.13 * h)
                    let middle = (axis(0.36 * h) + end) * 0.5 + V3(0, 0.05 * h, 0)
                    tube(.mapleBark, path: [axis(0.34 * h), middle, end], radii: [r0 * 0.6, r0 * 0.42, 0.06], segments: 7, metersPerV: 0.8)
                }
            }
            // Круглая крона: снаружи — много мелких лап вразнобой, внутри — несколько тёмных, чтобы небо не светило насквозь.
            let count = far ? 11 : near ? 52 : 28
            for k in 0..<count {
                let inner = k % 6 == 5
                let y = min(0.98, -0.5 + 1.47 * (Double(k) + 0.5) / Double(count)), ring = max(0, 1 - y * y).squareRoot()
                let a = start + Double(k) * 2.39996, direction = V3(cos(a) * ring, y * 0.86, sin(a) * ring)
                let size = reach * (far ? 0.56 : near ? 0.3 : 0.39) * dice.range(0.75, 1.25) * (inner ? 1.4 : 1)
                let turned = direction + V3(dice.range(-0.55, 0.55), dice.range(-0.25, 0.55), dice.range(-0.55, 0.55))
                spray(.leaves, at: center + direction * (reach * (inner ? 0.45 : dice.range(0.78, 1.04))), face: turned, along: V3(-sin(a), dice.range(-0.6, 0.2), cos(a)),
                      radius: size, stretch: 1.15, spikes: far ? 4 : near ? 8 : 6, crown: center - V3(0, reach * 0.2, 0), light: tint * (inner ? 0.6 : dice.range(0.78, 1.1)), dice: &dice)
            }
        }
    }

    /// Куст или цветы на клумбе высотой `height`, м (основание — `base`).
    mutating func shrub(_ kind: Shrub, at base: V3, height h: Double, seed: UInt64) {
        var dice = ExteriorDice(seed: seed)
        switch kind {
        case .hydrangea:
            let r = max(0.22, h * 0.55)
            let center = base + V3(0, h * 0.48, 0)
            clump(.leaves, center: center, radii: V3(r, h * 0.5, r * dice.range(0.85, 1.1)), seed: seed, rings: 6, segments: 10, bumps: 0.3, repeatU: 2, repeatV: 1)
            for k in 0..<(5 + Int(dice.next() * 3.99)) {
                let a = dice.next() * 6.28, lift = dice.range(0.35, 1.2)
                let head = center + V3(cos(a) * cos(lift) * r * 0.85, sin(lift) * h * 0.45, sin(a) * cos(lift) * r * 0.85)
                let size = dice.range(0.09, 0.13)
                clump(.hydrangea, center: head, radii: V3(size, size * 0.85, size), seed: seed &+ UInt64(k + 1), rings: 4, segments: 7, bumps: 0.25, repeatU: 1, repeatV: 1)
            }
        case .boxwood:
            clump(.boxwood, center: base + V3(0, h * 0.47, 0), radii: V3(h * 0.55, h * 0.5, h * 0.55), seed: seed, rings: 6, segments: 10, bumps: 0.1, repeatU: 2, repeatV: 1)
        case .lavender:
            clump(.lavender, center: base + V3(0, h * 0.4, 0), radii: V3(h * 0.75, h * 0.5, h * 0.75), seed: seed, rings: 5, segments: 9, bumps: 0.35, repeatU: 2, repeatV: 1)
        case .grass:
            for k in 0..<3 {
                let a = dice.next() * 6.28, d = k == 0 ? 0 : h * 0.22
                let size = k == 0 ? 1 : 0.7
                clump(.tuft, center: base + V3(cos(a) * d, h * 0.5 * size, sin(a) * d), radii: V3(h * 0.3 * size, h * 0.52 * size, h * 0.3 * size),
                      seed: seed &+ UInt64(k), rings: 5, segments: 8, bumps: 0.4, repeatU: 1, repeatV: 1)
            }
        }
    }

    /// Геометрия с материалами по частям (`materials[part.rawValue]`); nil — пусто.
    func geometry(_ materials: [SCNMaterial]) -> SCNGeometry? {
        var elements: [SCNGeometryElement] = []
        var used: [SCNMaterial] = []
        for part in Part.allCases where !parts[part.rawValue].isEmpty && materials.indices.contains(part.rawValue) {
            elements.append(SCNGeometryElement(indices: parts[part.rawValue], primitiveType: .triangles))
            used.append(materials[part.rawValue])
        }
        guard !elements.isEmpty else { return nil }
        let data = shades.withUnsafeBufferPointer { Data(buffer: $0) }
        let colors = SCNGeometrySource(data: data, semantic: .color, vectorCount: positions.count, usesFloatComponents: true,
                                       componentsPerVector: 3, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                       dataStride: MemoryLayout<Float>.size * 3)
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals),
                                             SCNGeometrySource(textureCoordinates: uvs), colors], elements: elements)
        geometry.materials = used
        return geometry
    }
}

// MARK: - Сад, въезд, улица, соседи и лес

extension WalkExteriorBuilder {
    typealias Box = (minX: Double, minY: Double, maxX: Double, maxY: Double)

    /// Всё живое вокруг дома: деревья (сосна, берёза, клён), клумбы у стен и вдоль дорожки, живая изгородь, въезд
    /// в гараж, за забором — тротуар, дорога с бордюрами и фонарями, участки соседей и сосновый лес до горизонта.
    /// Места — по зёрнам из плана (одинаково при каждом открытии); окна, двери, дорожка, терраса, въезд и точки
    /// осмотра остаются свободными; дом не задевается.
    struct Garden {
        /// Полоса вдоль наружной стены первого этажа под клумбу: `maxHeight` — выше растения не будут (под окном — ниже подоконника).
        struct Span {
            let a: PlanPoint
            let b: PlanPoint
            let outward: PlanPoint
            let maxHeight: Double
        }

        /// Сторона забора с калиткой: начало — калитка, `n` — на улицу, `t` — вдоль забора; `uMin…uMax` — участок вдоль
        /// забора, `depth` — глубина участка от забора.
        struct Front {
            let origin: PlanPoint
            let n: PlanPoint
            let t: PlanPoint
            let uMin: Double
            let uMax: Double
            let depth: Double
            func point(_ u: Double, _ v: Double) -> PlanPoint { origin + t * u + n * v }
            func local(_ p: PlanPoint) -> (u: Double, v: Double) { ((p - origin).dot(t), (p - origin).dot(n)) }
            func rect(_ u0: Double, _ u1: Double, _ v0: Double, _ v1: Double) -> [PlanPoint] {
                [point(u0, v0), point(u1, v0), point(u1, v1), point(u0, v1)]
            }
        }

        let site: WalkSite
        let map: WalkMap
        let plot: Box
        let houseBox: Box
        let front: Front
        /// Терраса в осях входа: сдвиг вдоль фасада, ширина, дальний край от линии двери.
        let terraceShift: Double
        let terraceWidth: Double
        let terraceFar: Double
        /// Точки осмотра и съёмки улицы: здесь не растут деревья.
        let keepClear: [PlanPoint]
        private let materials: [SCNMaterial]
        /// Образцы деревьев (общая геометрия копий).
        private let samples: [ExteriorMesh.Tree: [SCNGeometry]]
        /// Въезд (площадка у ворот и полоса до забора) и проезд в заборе.
        private(set) var drive: [[PlanPoint]] = []
        private(set) var carGate: (point: PlanPoint, half: Double)?

        init(site: WalkSite, map: WalkMap, plot: Box, houseBox: Box, terraceShift: Double, terraceWidth: Double, terraceFar: Double) {
            self.site = site
            self.map = map
            self.plot = plot
            self.houseBox = houseBox
            self.terraceShift = terraceShift
            self.terraceWidth = terraceWidth
            self.terraceFar = terraceFar
            // Сторона забора, на которой калитка.
            let gate = site.gate
            let sides: [(distance: Double, n: PlanPoint)] = [
                (abs(gate.y - plot.minY), PlanPoint(x: 0, y: -1)), (abs(gate.x - plot.maxX), PlanPoint(x: 1, y: 0)),
                (abs(gate.y - plot.maxY), PlanPoint(x: 0, y: 1)), (abs(gate.x - plot.minX), PlanPoint(x: -1, y: 0)),
            ]
            let n = sides.min { $0.distance < $1.distance }?.n ?? site.out
            let t = PlanPoint(x: -n.y, y: n.x)
            let corners = [PlanPoint(x: plot.minX, y: plot.minY), PlanPoint(x: plot.maxX, y: plot.minY),
                           PlanPoint(x: plot.maxX, y: plot.maxY), PlanPoint(x: plot.minX, y: plot.maxY)]
            let us = corners.map { ($0 - gate).dot(t) }, vs = corners.map { ($0 - gate).dot(n) }
            front = Front(origin: gate, n: n, t: t, uMin: us.min() ?? -10, uMax: us.max() ?? 10, depth: -(vs.min() ?? -20))
            keepClear = [WalkStop.porch, .terrace, .facade, .yard].map { site.pose($0, map: map).point } + site.renderSpots(map: map) + [gate]
            let made = Garden.makeMaterials()
            materials = made
            samples = Garden.makeSamples(made)
        }

        // MARK: Материалы

        private static func makeMaterials() -> [SCNMaterial] {
            ExteriorMesh.Part.allCases.map { part -> SCNMaterial in
                let m = SCNMaterial()
                m.lightingModel = .physicallyBased
                m.metalness.contents = NSNumber(value: 0)
                var roughness = 0.9
                var normal: UIImage?
                var normalIntensity: CGFloat = 0.8
                switch part {
                case .pineBark: m.diffuse.contents = ExteriorArt.pineBark.image; normal = ExteriorArt.pineBark.normal; roughness = 0.95
                case .pineUpper: m.diffuse.contents = ExteriorArt.pineUpper; roughness = 0.85
                case .birchBark: m.diffuse.contents = ExteriorArt.birchBark; roughness = 0.7
                case .mapleBark: m.diffuse.contents = ExteriorArt.mapleBark.image; normal = ExteriorArt.mapleBark.normal; roughness = 0.95
                case .needles: m.diffuse.contents = ExteriorArt.needles.image; normal = ExteriorArt.needles.normal; roughness = 0.88
                case .leaves: m.diffuse.contents = ExteriorArt.foliage.image; normal = ExteriorArt.foliage.normal; roughness = 0.82
                case .birchLeaves: m.diffuse.contents = ExteriorArt.birchLeaves.image; normal = ExteriorArt.birchLeaves.normal; roughness = 0.8
                case .boxwood: m.diffuse.contents = ExteriorArt.boxwood.image; normal = ExteriorArt.boxwood.normal; roughness = 0.85
                case .hydrangea: m.diffuse.contents = ExteriorArt.hydrangea; roughness = 0.9
                case .lavender: m.diffuse.contents = ExteriorArt.lavender; roughness = 0.92
                case .tuft: m.diffuse.contents = ExteriorArt.tuft; roughness = 0.92
                case .mulch: m.diffuse.contents = ExteriorArt.mulch; roughness = 1
                case .pavers: m.diffuse.contents = ExteriorArt.pavers.image; normal = ExteriorArt.pavers.normal; normalIntensity = 0.6; roughness = 0.88
                case .asphalt: m.diffuse.contents = ExteriorArt.asphalt; roughness = 0.93
                case .kerb: m.diffuse.contents = ExteriorArt.granite; roughness = 0.8
                case .marking: m.diffuse.contents = UIColor(red: 0.86, green: 0.86, blue: 0.82, alpha: 1); roughness = 0.75
                }
                m.roughness.contents = NSNumber(value: roughness)
                for property in [m.diffuse, m.normal] {
                    property.wrapS = .repeat
                    property.wrapT = .repeat
                    property.mipFilter = .linear
                    property.maxAnisotropy = 8
                }
                if let normal {
                    m.normal.contents = normal
                    m.normal.intensity = normalIntensity
                }
                return m
            }
        }

        // MARK: Где можно

        /// На въезде (или ближе `margin` к нему).
        func onDrive(_ p: PlanPoint, margin: Double = 0) -> Bool {
            for polygon in drive {
                if PlanMath.contains(polygon, p) { return true }
                guard margin > 0 else { continue }
                for k in polygon.indices where PlanMath.distance(p, toSegment: polygon[k], polygon[(k + 1) % polygon.count]) < margin { return true }
            }
            return false
        }

        /// На дорожке к калитке, на террасе или ближе `margin` к ним.
        func onWalk(_ p: PlanPoint, margin: Double) -> Bool {
            let forward = (p - site.center).dot(site.out), sideways = (p - site.center).dot(site.along)
            if forward > -0.2, forward < site.frontReach + 0.5, abs(sideways) < 0.6 + margin { return true }
            if site.onTerrace(p) { return true }
            let deck = site.terrace
            for k in deck.indices where PlanMath.distance(p, toSegment: deck[k], deck[(k + 1) % deck.count]) < margin { return true }
            return false
        }

        /// От габарита дома (с этажами выше) — не ближе `margin`.
        func clearOfHouse(_ p: PlanPoint, margin: Double) -> Bool {
            !(p.x > houseBox.minX - margin && p.x < houseBox.maxX + margin && p.y > houseBox.minY - margin && p.y < houseBox.maxY + margin)
        }

        /// Луч из точки участка `p` по направлению `d` до забора: длина и нормаль стороны (наружу).
        static func exit(from p: PlanPoint, direction d: PlanPoint, plot: Box) -> (distance: Double, normal: PlanPoint)? {
            var best: (distance: Double, normal: PlanPoint)?
            func consider(_ distance: Double, _ normal: PlanPoint) {
                guard distance > 0, distance.isFinite, distance < (best?.distance ?? .infinity) else { return }
                best = (distance, normal)
            }
            if d.x > 1e-6 { consider((plot.maxX - p.x) / d.x, PlanPoint(x: 1, y: 0)) }
            if d.x < -1e-6 { consider((plot.minX - p.x) / d.x, PlanPoint(x: -1, y: 0)) }
            if d.y > 1e-6 { consider((plot.maxY - p.y) / d.y, PlanPoint(x: 0, y: 1)) }
            if d.y < -1e-6 { consider((plot.minY - p.y) / d.y, PlanPoint(x: 0, y: -1)) }
            return best
        }

        // MARK: Въезд и ворота гаража

        /// Въезд от ворот гаража (наружная грань s–e, наружу o): площадка у ворот во всю их ширину и полоса 3,5 м до забора;
        /// полоса сдвигается вдоль ворот, если задевает дом, террасу или дорожку, — иначе остаётся только площадка.
        mutating func planDrive(_ s: PlanPoint, _ e: PlanPoint, outward o: PlanPoint) {
            let width = s.distance(to: e)
            guard width > 1 else { return }
            let unit = (e - s) * (1 / width)
            var apron = 1.2
            for d in stride(from: 0.3, through: 1.2, by: 0.3) {
                let row = [0.05, 0.5, 0.95].map { s + (e - s) * $0 + o * d }
                if row.contains(where: { map.room(at: $0) != nil || site.onTerrace($0) }) { apron = max(0.4, d - 0.3); break }
            }
            let lip: PlanPoint = unit * 0.15
            drive.append(WalkExteriorBuilder.quad(s - lip, e + lip, o, 0, apron))
            let laneHalf = min(1.75, width / 2 + 0.15)
            let slack = max(0, width / 2 + 0.15 - laneHalf)
            var offsets: [Double] = [0]
            var k = 0.4
            while k <= slack + 1e-9 { offsets += [k, -k]; k += 0.4 }
            if slack > 0 { offsets += [slack, -slack] }
            let middle = (s + e) * 0.5
            for offset in offsets {
                let start = middle + unit * offset + o * apron
                // Полоса — только к уличному забору (сбоку и сзади — соседи и лес); иначе — одна площадка у ворот.
                guard let hit = Garden.exit(from: start, direction: o, plot: plot), hit.distance > 0.8, hit.normal.dot(front.n) > 0.99 else { continue }
                var clear = true
                var t = 0.0
                while t <= hit.distance, clear {
                    for w in [-laneHalf, 0, laneHalf] {
                        let q = start + o * t + unit * w
                        if map.room(at: q) != nil || site.onTerrace(q) || onWalk(q, margin: 0.25) { clear = false; break }
                    }
                    t += 0.4
                }
                guard clear else { continue }
                let a = start - unit * laneHalf, b = start + unit * laneHalf
                drive.append([a, b, b + o * (hit.distance + 0.05), a + o * (hit.distance + 0.05)])
                carGate = (start + o * hit.distance, min(3, (laneHalf + 0.2) / max(0.35, abs(o.dot(hit.normal)))))
                break
            }
        }

        /// Закрытые секционные ворота в проёме (в толщине стены): снаружи — антрацит RAL 7016 с мелкими рёбрами и стыками
        /// четырёх панелей, изнутри — светлые; `outward` — наружу.
        static func sectionalDoor(width: Double, height: Double, at center: PlanPoint, outward: PlanPoint) -> SCNNode {
            let outer = WalkExteriorBuilder.material(0.22, 0.24, 0.26, roughness: 0.5, metalness: 0.25)
            outer.normal.contents = ExteriorArt.garageRibs
            outer.normal.intensity = 0.8
            outer.normal.wrapS = .repeat
            outer.normal.wrapT = .repeat
            outer.normal.contentsTransform = SCNMatrix4MakeScale(1, Float(max(1, height / 0.125)), 1)
            let inner = WalkExteriorBuilder.material(0.84, 0.84, 0.82, roughness: 0.6)
            let edge = WalkExteriorBuilder.material(0.2, 0.21, 0.22, roughness: 0.6, metalness: 0.2)
            let joint = WalkExteriorBuilder.material(0.08, 0.08, 0.09, roughness: 0.7)
            let node = SCNNode()
            node.name = "door-garage"
            node.position = SCNVector3(Float(center.x), 0, Float(center.y))
            // Локальная +z — наружу.
            node.eulerAngles.y = Float(atan2(outward.x, outward.y))
            let leaf = SCNBox(width: CGFloat(max(0.3, width)), height: CGFloat(height), length: 0.045, chamferRadius: 0.004)
            // Порядок граней SCNBox: перед (+z, наружу), право, зад (внутрь), лево, верх, низ.
            leaf.materials = [outer, edge, inner, edge, edge, edge]
            let leafNode = SCNNode(geometry: leaf)
            leafNode.position = SCNVector3(0, Float(height / 2 + 0.005), 0)
            node.addChildNode(leafNode)
            for k in 1..<4 {
                let groove = SCNBox(width: CGFloat(max(0.3, width) - 0.004), height: 0.012, length: 0.05, chamferRadius: 0)
                groove.materials = [joint]
                let g = SCNNode(geometry: groove)
                g.position = SCNVector3(0, Float(0.005 + height * Double(k) / 4), 0)
                node.addChildNode(g)
            }
            let handle = SCNBox(width: 0.16, height: 0.035, length: 0.03, chamferRadius: 0.008)
            handle.materials = [edge]
            let h = SCNNode(geometry: handle)
            h.position = SCNVector3(0, Float(min(0.55, height * 0.22)), 0.035)
            node.addChildNode(h)
            for child in node.childNodes { child.name = "door-garage" }
            return node
        }

        /// Плиты въезда (брусчатка); проезд в заборе на улице — тоже, до бордюра.
        func driveway() -> SCNNode? {
            var mesh = ExteriorMesh()
            for polygon in drive { mesh.block(.pavers, polygon, bottom: -0.09, top: -0.04, metersPerUV: 1) }
            if let gate = carGate, abs(front.local(gate.point).v) < 0.05 {
                let u = front.local(gate.point).u
                mesh.block(.pavers, front.rect(u - 1.75, u + 1.75, -0.02, Street.kerb.lowerBound), bottom: -0.09, top: -0.03, metersPerUV: 1)
            }
            guard let geometry = mesh.geometry(materials) else { return nil }
            let node = SCNNode(geometry: geometry)
            node.name = "path-drive"
            return node
        }

        // MARK: Деревья участка

        /// Деревья: по периметру участка (сосны, у дальних от дома мест — и берёзы, клёны) и пара деревьев перед фасадом,
        /// которые его обрамляют. Каждое — копия одного из семи образцов (общая геометрия) со своим поворотом и ростом.
        func trees() -> [SCNNode] {
            var nodes: [SCNNode] = []
            var planted: [PlanPoint] = []
            var dice = ExteriorDice(seed: 99)
            func plant(_ kind: ExteriorMesh.Tree, _ p: PlanPoint) {
                guard let options = samples[kind], !options.isEmpty else { return }
                let node = SCNNode(geometry: options[Int(dice.next() * Double(options.count)) % options.count])
                let scale = Float(dice.range(0.85, 1.15))
                node.scale = SCNVector3(scale, scale, scale)
                node.position = SCNVector3(Float(p.x), -0.05, Float(p.y))
                node.eulerAngles.y = Float(dice.next() * 6.28)
                node.name = "tree"
                nodes.append(node)
                planted.append(p)
            }
            /// Сколько места кроне нужно от дома, м: у сосны крона высоко (над кровлей), у берёзы и клёна — низко.
            func room(_ kind: ExteriorMesh.Tree) -> Double {
                switch kind {
                case .pine: return 3.2
                case .birch: return 3.4
                case .maple: return 4.4
                }
            }
            func fits(_ kind: ExteriorMesh.Tree, _ p: PlanPoint) -> Bool {
                site.contains(p, inset: 1.0) && map.room(at: p) == nil && clearOfHouse(p, margin: room(kind))
                    && !onWalk(p, margin: kind == .pine ? 1.2 : 2.0) && !onDrive(p, margin: kind == .pine ? 1.4 : 2.4)
                    && p.distance(to: site.gate) > 2.4 && front.local(p).v < -1.4
                    && !keepClear.contains { $0.distance(to: p) < (kind == .maple ? 3.2 : 2.4) }
                    && !planted.contains { $0.distance(to: p) < 2.4 }
            }
            // Пара деревьев перед фасадом: клён и берёза по сторонам террасы, на 3,5 м дальше неё (или ближе к забору).
            let local = (x: terraceWidth / 2 + 2.5, z: min(terraceFar + 3.5, site.frontReach - 2.6))
            let framing: [(ExteriorMesh.Tree, Double)] = [(.maple, -1), (.birch, 1)]
            for (kind, side) in framing {
                var placedHere = false
                for nudge in [(0.0, 0.0), (1.5, 0.0), (0.0, 1.5), (1.5, 1.5), (-1.0, 0.0), (3.0, 0.0)] where !placedHere {
                    let x = terraceShift + side * (local.x + nudge.0), z = local.z + nudge.1
                    let p = site.center + site.along * x + site.out * z
                    let choices: [ExteriorMesh.Tree] = [kind, .birch, .pine]
                    for k in choices where !placedHere && fits(k, p) { plant(k, p); placedHere = true }
                }
            }
            // По периметру: в 1,6 м от забора, через ~3 м с разбросом.
            func spots(step: Double) -> [PlanPoint] {
                var list: [PlanPoint] = []
                var spotDice = ExteriorDice(seed: 404)
                let inset = 1.6
                let corners = [PlanPoint(x: plot.minX + inset, y: plot.minY + inset), PlanPoint(x: plot.maxX - inset, y: plot.minY + inset),
                               PlanPoint(x: plot.maxX - inset, y: plot.maxY - inset), PlanPoint(x: plot.minX + inset, y: plot.maxY - inset)]
                for k in 0..<4 {
                    let a = corners[k], b = corners[(k + 1) % 4]
                    let length = a.distance(to: b)
                    guard length > 0.5 else { continue }
                    let unit = (b - a) * (1 / length)
                    let normal = PlanPoint(x: -unit.y, y: unit.x)
                    var t = spotDice.next() * step * 0.5
                    while t < length {
                        list.append(a + unit * t + normal * ((spotDice.next() - 0.5) * 1.2))
                        t += step * (0.8 + spotDice.next() * 0.4)
                    }
                }
                return list
            }
            var count = 0
            for step in [3.2, 2.4] where count < 12 {
                for p in spots(step: step) where count < 22 {
                    // Ближе к дому — сосны (крона над кровлей), дальше — и берёзы, и клёны.
                    let gap = max(abs(p.x - (houseBox.minX + houseBox.maxX) / 2) - (houseBox.maxX - houseBox.minX) / 2,
                                  abs(p.y - (houseBox.minY + houseBox.maxY) / 2) - (houseBox.maxY - houseBox.minY) / 2)
                    let roll = dice.next()
                    let wish: ExteriorMesh.Tree = gap < 4.6 ? .pine : roll < 0.62 ? .pine : roll < 0.84 ? .birch : .maple
                    let choices: [ExteriorMesh.Tree] = [wish, .pine]
                    for kind in choices where fits(kind, p) {
                        plant(kind, p)
                        count += 1
                        break
                    }
                }
            }
            return nodes
        }

        /// Образцы деревьев: 3 сосны, 2 берёзы, 2 клёна (основание в нуле).
        private static func makeSamples(_ materials: [SCNMaterial]) -> [ExteriorMesh.Tree: [SCNGeometry]] {
            var out: [ExteriorMesh.Tree: [SCNGeometry]] = [:]
            let list: [(ExteriorMesh.Tree, Double, UInt64)] = [(.pine, 12.5, 11), (.pine, 14.5, 12), (.pine, 16, 13), (.birch, 10.5, 21), (.birch, 12.5, 22),
                                                               (.maple, 9, 31), (.maple, 11, 32)]
            for (kind, height, seed) in list {
                var mesh = ExteriorMesh()
                mesh.tree(kind, at: V3(0, 0, 0), height: height, seed: seed, lod: 2)
                if let geometry = mesh.geometry(materials) { out[kind, default: []].append(geometry) }
            }
            return out
        }

        // MARK: Клумбы и живая изгородь

        /// Клумбы с мульчей вдоль стен первого этажа (у глухих стен — гортензии и самшит, под окнами — лаванда и злаки
        /// не выше подоконника) и по обе стороны дорожки к калитке. Одна геометрия на все клумбы.
        func beds(_ spans: [Span]) -> SCNNode? {
            var mesh = ExteriorMesh()
            var dice = ExteriorDice(seed: 515)
            func usable(_ q: PlanPoint) -> Bool {
                map.room(at: q) == nil && !site.inPassage(q, map: map) && !onWalk(q, margin: 0.25) && !onDrive(q, margin: 0.3)
                    && site.contains(q, inset: 0.4) && front.local(q).v < -1.0
            }
            /// Клумба вдоль отрезка a–b шириной от near до far по o; растения — по `kinds`, не выше `maxHeight`.
            func bed(_ a: PlanPoint, _ b: PlanPoint, _ o: PlanPoint, near: Double, far: Double, maxHeight: Double, kinds: [ExteriorMesh.Shrub]) {
                let length = a.distance(to: b)
                guard length > 0.5 else { return }
                let unit = (b - a) * (1 / length)
                // Куски, где клумба свободна: проверка через 0,3 м по середине и дальнему краю.
                var runs: [(Double, Double)] = []
                var from: Double?
                var t = 0.0
                while t <= length + 1e-9 {
                    let base = a + unit * t
                    let ok = usable(base + o * ((near + far) / 2)) && usable(base + o * far) && map.clearance(base + o * near) > 0.05
                    if ok, from == nil { from = t }
                    if !ok, let start = from { runs.append((start, t - 0.3)); from = nil }
                    t += 0.3
                }
                if let start = from { runs.append((start, length)) }
                for run in runs where run.1 - run.0 >= 0.6 {
                    let s = a + unit * run.0, e = a + unit * run.1
                    mesh.block(.mulch, WalkExteriorBuilder.quad(s, e, o, near, far), bottom: -0.065, top: -0.035, metersPerUV: 1.2)
                    let span = run.1 - run.0
                    let count = max(1, Int(span / 0.55))
                    for k in 0..<count {
                        let along = (Double(k) + 0.5 + dice.range(-0.2, 0.2)) / Double(count) * span
                        let depth = near + (far - near) * dice.range(0.35, 0.65)
                        let p = s + unit * along + o * depth
                        let kind = kinds[Int(dice.next() * Double(kinds.count)) % kinds.count]
                        let tall: Double
                        switch kind {
                        case .hydrangea: tall = dice.range(0.6, 0.9)
                        case .boxwood: tall = dice.range(0.45, 0.7)
                        case .lavender: tall = dice.range(0.32, 0.45)
                        case .grass: tall = dice.range(0.38, 0.5)
                        }
                        mesh.shrub(kind, at: v3(p, -0.04), height: min(tall, maxHeight), seed: UInt64(1000 + k) &+ UInt64(abs(Int(p.x * 97 + p.y * 31))))
                    }
                }
            }
            for span in spans {
                let low = span.maxHeight < 0.55
                bed(span.a, span.b, span.outward, near: 0.08, far: 0.78, maxHeight: span.maxHeight,
                    kinds: low ? [.lavender, .grass, .lavender] : [.hydrangea, .boxwood, .hydrangea, .grass])
            }
            // Вдоль дорожки к калитке: за фонариками, по обе стороны.
            let startZ = terraceFar + 1.0, endZ = site.frontReach - 1.6
            if endZ - startZ > 1 {
                for side in [-1.0, 1.0] {
                    let a = site.center + site.along * (side * 1.15) + site.out * startZ
                    let b = site.center + site.along * (side * 1.15) + site.out * endZ
                    bed(side < 0 ? b : a, side < 0 ? a : b, site.along * side, near: 0, far: 0.7, maxHeight: 0.6, kinds: [.lavender, .grass, .hydrangea, .lavender])
                }
            }
            guard let geometry = mesh.geometry(materials) else { return nil }
            let node = SCNNode(geometry: geometry)
            node.name = "tree-beds"
            return node
        }

        /// Стриженая живая изгородь 1,3 м вдоль уличного забора изнутри; у калитки и проезда — разрывы.
        func hedge() -> SCNNode? {
            var mesh = ExteriorMesh()
            var gaps: [(Double, Double)] = [(-1.3, 1.3)]
            if let gate = carGate, abs(front.local(gate.point).v) < 0.05 {
                let u = front.local(gate.point).u
                gaps.append((u - gate.half - 0.3, u + gate.half + 0.3))
            }
            var pieces: [(Double, Double)] = [(front.uMin + 0.25, front.uMax - 0.25)]
            for gap in gaps {
                pieces = pieces.flatMap { piece -> [(Double, Double)] in
                    guard gap.1 > piece.0, gap.0 < piece.1 else { return [piece] }
                    return [(piece.0, gap.0), (gap.1, piece.1)].filter { $0.1 - $0.0 > 0.4 }
                }
            }
            var dice = ExteriorDice(seed: 616)
            for piece in pieces {
                var u = piece.0
                while u < piece.1 - 0.05 {
                    let next = min(piece.1, u + 3)
                    mesh.block(.boxwood, front.rect(u, next, -0.58, -0.08), bottom: -0.06, top: 1.22, metersPerUV: 0.7)
                    u = next
                }
                // Неровная подстриженная макушка: невысокие подушки по верху.
                var w = piece.0 + 0.25
                while w < piece.1 - 0.2 {
                    let p = front.point(w, -0.33)
                    mesh.clump(.boxwood, center: v3(p, 1.22), radii: V3(0.3, dice.range(0.05, 0.09), 0.3), seed: UInt64(700) &+ UInt64(abs(Int(w * 13))),
                               rings: 4, segments: 8, bumps: 0.15, repeatU: 1, repeatV: 1)
                    w += 0.5
                }
            }
            guard let geometry = mesh.geometry(materials) else { return nil }
            let node = SCNNode(geometry: geometry)
            node.name = "tree-hedge"
            return node
        }

        // MARK: Улица

        /// Поперечный профиль улицы от забора (v, м): обочина, тротуар, бордюр, дорога, бордюр, тротуар напротив.
        enum Street {
            static let pavement = 1.2...2.7
            static let kerb = 2.7...2.85
            static let road = 2.85...9.35
            static let farKerb = 9.35...9.5
            static let farPavement = 9.5...11.0
            /// Забор участков напротив.
            static let opposite = 12.0
            /// Вдоль улицы в обе стороны от калитки, м (до края леса).
            static let reach = 150.0
        }

        /// Тротуар, бордюры, дорога с осевой разметкой, дорожка от калитки и фонари каждые 25 м (вечером светятся).
        func street(glow: SCNMaterial) -> [SCNNode] {
            var mesh = ExteriorMesh()
            let r = Street.reach
            mesh.block(.pavers, front.rect(-0.65, 0.65, -0.02, Street.pavement.lowerBound), bottom: -0.09, top: -0.035, metersPerUV: 1)
            mesh.block(.pavers, front.rect(-r, r, Street.pavement.lowerBound, Street.pavement.upperBound), bottom: -0.09, top: -0.035, metersPerUV: 1)
            mesh.block(.kerb, front.rect(-r, r, Street.kerb.lowerBound, Street.kerb.upperBound), bottom: -0.12, top: 0.02, metersPerUV: 0.6)
            mesh.block(.asphalt, front.rect(-r, r, Street.road.lowerBound, Street.road.upperBound), bottom: -0.12, top: -0.06, metersPerUV: 2.5, sides: false)
            mesh.block(.kerb, front.rect(-r, r, Street.farKerb.lowerBound, Street.farKerb.upperBound), bottom: -0.12, top: 0.02, metersPerUV: 0.6)
            mesh.block(.pavers, front.rect(-r, r, Street.farPavement.lowerBound, Street.farPavement.upperBound), bottom: -0.09, top: -0.035, metersPerUV: 1)
            let middle = (Street.road.lowerBound + Street.road.upperBound) / 2
            var u = -r + 2
            while u < r - 3 {
                mesh.block(.marking, front.rect(u, u + 3, middle - 0.06, middle + 0.06), bottom: -0.062, top: -0.057, metersPerUV: 1, sides: false)
                u += 9
            }
            var nodes: [SCNNode] = []
            if let geometry = mesh.geometry(materials) {
                let node = SCNNode(geometry: geometry)
                node.name = "path-street"
                node.castsShadow = false
                nodes.append(node)
            }
            // Фонари на обочине: столб 5,2 м, консоль к дороге, плафон снизу светится.
            let metal = WalkExteriorBuilder.material(0.2, 0.21, 0.22, roughness: 0.45, metalness: 0.6)
            let posts = SCNNode()
            var lamp = -50.0
            while lamp <= 50 {
                var at = lamp
                // Не перед калиткой и проездом.
                if abs(at) < 2.5 { at += 3 }
                if let gate = carGate, abs(front.local(gate.point).v) < 0.05, abs(at - front.local(gate.point).u) < gate.half + 1.5 {
                    at = front.local(gate.point).u + (gate.half + 1.6) * (at < front.local(gate.point).u ? -1 : 1)
                }
                let base = front.point(at, 0.75)
                let post = SCNNode(geometry: SCNCylinder(radius: 0.065, height: 5.3))
                post.geometry?.materials = [metal]
                post.position = SCNVector3(Float(base.x), 2.57, Float(base.y))
                posts.addChildNode(post)
                let head = front.point(at, 1.55)
                let arm = SCNNode(geometry: SCNBox(width: 0.06, height: 0.06, length: 0.06, chamferRadius: 0))
                arm.geometry?.materials = [metal]
                arm.position = SCNVector3(Float((base.x + head.x) / 2), 5.12, Float((base.y + head.y) / 2))
                arm.scale = front.n.x != 0 ? SCNVector3(Float(0.95 / 0.06), 1, 1) : SCNVector3(1, 1, Float(0.95 / 0.06))
                posts.addChildNode(arm)
                let housing = SCNNode(geometry: SCNBox(width: 0.24, height: 0.08, length: 0.24, chamferRadius: 0.02))
                housing.geometry?.materials = [metal]
                housing.position = SCNVector3(Float(head.x), 5.08, Float(head.y))
                posts.addChildNode(housing)
                let bulb = SCNNode(geometry: SCNBox(width: 0.2, height: 0.015, length: 0.2, chamferRadius: 0.004))
                bulb.geometry?.materials = [glow]
                bulb.position = SCNVector3(Float(head.x), 5.035, Float(head.y))
                bulb.name = "lamp-street"
                bulb.castsShadow = false
                nodes.append(bulb)
                lamp += 25
            }
            let flat = posts.flattenedClone()
            flat.name = "path-lampposts"
            nodes.append(flat)
            return nodes
        }

        // MARK: Соседи

        /// Участки соседей: слева и справа вдоль улицы и напротив — забор, дом (одно‑ или двухэтажный, своя штукатурка,
        /// окна в рамах, двускатная кровля) и деревья.
        func neighbours() -> [SCNNode] {
            var nodes: [SCNNode] = []
            let o = Street.opposite
            let side = 24.0
            let depth = max(18, front.depth)
            // Дома: середина (u, v), лицом к улице (знак n), ширина × глубина, этажи, штукатурка, кровля.
            let homes: [(u: Double, v: Double, facing: Double, w: Double, d: Double, storeys: Int, wall: (Double, Double, Double), roof: (Double, Double, Double))] = [
                (front.uMin - side / 2, -min(depth - 5, 13.5), 1, 9.5, 8.5, 2, (0.86, 0.8, 0.66), (0.36, 0.2, 0.16)),
                (front.uMax + side / 2, -min(depth - 5, 12.5), 1, 10.5, 8, 1, (0.8, 0.8, 0.78), (0.2, 0.22, 0.24)),
                (3.5, o + 12.5, -1, 11, 9, 2, (0.78, 0.6, 0.5), (0.24, 0.25, 0.27)),
            ]
            for (k, home) in homes.enumerated() {
                let c = front.point(home.u, home.v)
                nodes.append(house(at: c, facing: front.n * home.facing, width: home.w, depth: home.d, storeys: home.storeys,
                                   wall: home.wall, roof: home.roof, seed: UInt64(900 + k)))
            }
            // Заборы: по улице у соседей слева и справа, по улице напротив (с калиткой и воротами), боковые — до леса.
            let fences = SCNNode()
            func run(_ a: PlanPoint, _ b: PlanPoint) { fences.addChildNode(neighbourFence(from: a, to: b)) }
            run(front.point(front.uMin - side, 0), front.point(front.uMin - 0.05, 0))
            run(front.point(front.uMax + 0.05, 0), front.point(front.uMax + side, 0))
            run(front.point(front.uMin - side, 0), front.point(front.uMin - side, -depth))
            run(front.point(front.uMax + side, 0), front.point(front.uMax + side, -depth))
            run(front.point(-40, o), front.point(1.4, o))
            run(front.point(5.6, o), front.point(7.5, o))
            run(front.point(11.5, o), front.point(40, o))
            run(front.point(-40, o), front.point(-40, o + 30))
            run(front.point(40, o), front.point(40, o + 30))
            let flat = fences.flattenedClone()
            flat.name = "fence-neighbours"
            nodes.append(flat)
            // Деревья у соседей.
            let trees: [(ExteriorMesh.Tree, Double, Double)] = [
                (.birch, front.uMin - 5, -4.5), (.pine, front.uMin - 20, -min(depth - 2, 19)), (.maple, front.uMax + 6.5, -5),
                (.pine, front.uMax + 19, -min(depth - 2, 17)), (.birch, -9, o + 5), (.pine, 16, o + 6), (.pine, -16, o + 22), (.maple, 22, o + 20),
            ]
            var dice = ExteriorDice(seed: 919)
            for (kind, u, v) in trees {
                guard let options = samples[kind], !options.isEmpty else { continue }
                let p = front.point(u, v)
                let node = SCNNode(geometry: options[Int(dice.next() * Double(options.count)) % options.count])
                let scale = Float(dice.range(0.85, 1.15))
                node.scale = SCNVector3(scale, scale, scale)
                node.position = SCNVector3(Float(p.x), -0.08, Float(p.y))
                node.eulerAngles.y = Float(dice.next() * 6.28)
                node.name = "tree"
                nodes.append(node)
            }
            return nodes
        }

        /// Дом соседа: стены в штукатурке, цоколь, окна с рамами и отливами, дверь, двускатная кровля со свесами.
        private func house(at c: PlanPoint, facing f: PlanPoint, width w: Double, depth d: Double, storeys: Int,
                           wall: (Double, Double, Double), roof: (Double, Double, Double), seed: UInt64) -> SCNNode {
            let node = SCNNode()
            let h = 2.9 * Double(storeys) + 0.3
            func box(_ bw: Double, _ bh: Double, _ bd: Double, _ m: SCNMaterial, _ x: Double, _ y: Double, _ z: Double, chamfer: Double = 0.01) {
                let geometry = SCNBox(width: CGFloat(bw), height: CGFloat(bh), length: CGFloat(bd), chamferRadius: CGFloat(chamfer))
                geometry.materials = [m]
                let child = SCNNode(geometry: geometry)
                child.position = SCNVector3(Float(x), Float(y), Float(z))
                node.addChildNode(child)
            }
            let plaster = WalkExteriorBuilder.material(1, 1, 1, roughness: 0.92)
            plaster.diffuse.contents = ExteriorArt.render(wall, seed: seed)
            plaster.diffuse.wrapS = .repeat
            plaster.diffuse.wrapT = .repeat
            plaster.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(max(w, d) / 2), Float(h / 2), 1)
            let base = WalkExteriorBuilder.material(0.32, 0.31, 0.3, roughness: 0.9)
            let frame = WalkExteriorBuilder.material(0.93, 0.93, 0.92, roughness: 0.5)
            let glass = WalkExteriorBuilder.material(0.05, 0.06, 0.07, roughness: 0.3)
            let door = WalkExteriorBuilder.material(0.28, 0.2, 0.15, roughness: 0.6)
            let roofTop = WalkExteriorBuilder.material(CGFloat(roof.0), CGFloat(roof.1), CGFloat(roof.2), roughness: 0.55, metalness: 0.2)
            let roofEdge = WalkExteriorBuilder.material(0.14, 0.14, 0.15, roughness: 0.6)
            let soffit = WalkExteriorBuilder.material(0.82, 0.78, 0.72, roughness: 0.85)
            box(w, h, d, plaster, 0, h / 2 - 0.1, 0, chamfer: 0.02)
            box(w + 0.06, 0.55, d + 0.06, base, 0, 0.17, 0)
            // Окна: на улицу — по ряду на этаж, на торцах — по одному; дверь — посередине первого этажа.
            func window(_ x: Double, _ y: Double, face: Double, sideways: Bool, width ww: Double, height wh: Double) {
                let out = 0.02
                if sideways {
                    let fx = face * (w / 2 + out)
                    box(0.04, wh, ww, glass, fx, y, x)
                    box(0.08, 0.07, ww + 0.14, frame, fx + face * 0.02, y + wh / 2 + 0.035, x)
                    box(0.08, 0.07, ww + 0.14, frame, fx + face * 0.02, y - wh / 2 - 0.035, x)
                    box(0.08, wh, 0.07, frame, fx + face * 0.02, y, x - ww / 2 - 0.035)
                    box(0.08, wh, 0.07, frame, fx + face * 0.02, y, x + ww / 2 + 0.035)
                    box(0.06, wh, 0.05, frame, fx, y, x)
                } else {
                    let fz = face * (d / 2 + out)
                    box(ww, wh, 0.04, glass, x, y, fz)
                    box(ww + 0.14, 0.07, 0.08, frame, x, y + wh / 2 + 0.035, fz + face * 0.02)
                    box(ww + 0.24, 0.05, 0.14, frame, x, y - wh / 2 - 0.035, fz + face * 0.05)
                    box(0.07, wh, 0.08, frame, x - ww / 2 - 0.035, y, fz + face * 0.02)
                    box(0.07, wh, 0.08, frame, x + ww / 2 + 0.035, y, fz + face * 0.02)
                    box(0.05, wh, 0.06, frame, x, y, fz)
                }
            }
            let columns = max(2, Int((w - 1) / 2.6))
            for storey in 0..<storeys {
                let y = 2.9 * Double(storey) + 1.45
                for k in 0..<columns {
                    let x = -w / 2 + w * (Double(k) + 0.5) / Double(columns)
                    if storey == 0, k == columns / 2 { continue }
                    window(x, y, face: 1, sideways: false, width: 1.3, height: 1.4)
                }
                window(0, y, face: 1, sideways: true, width: 1.1, height: 1.4)
                window(0, y, face: -1, sideways: true, width: 1.1, height: 1.4)
            }
            let doorX = -w / 2 + w * (Double(columns / 2) + 0.5) / Double(columns)
            box(1.0, 2.15, 0.06, door, doorX, 1.0, d / 2 + 0.02)
            box(1.2, 0.08, 0.1, frame, doorX, 2.12, d / 2 + 0.04)
            // Кровля: два ската по 32°, свес 0,45 м, фронтоны в штукатурке.
            let pitch = 32.0 * Double.pi / 180, overhang = 0.45, thick = 0.14
            let half = d / 2
            let rise = half * tan(pitch)
            let slope = (half + overhang) / cos(pitch)
            for s in [-1.0, 1.0] {
                let plate = SCNBox(width: CGFloat(w + 0.8), height: CGFloat(thick), length: CGFloat(slope), chamferRadius: 0.01)
                plate.materials = [roofEdge, roofEdge, roofEdge, roofEdge, roofTop, soffit]
                let child = SCNNode(geometry: plate)
                let midZ = s * (half + overhang) / 2
                let midY = h + rise - ((half + overhang) / 2) * tan(pitch)
                child.position = SCNVector3(0, Float(midY + cos(pitch) * thick / 2), Float(midZ + s * sin(pitch) * thick / 2))
                child.eulerAngles.x = Float(s * pitch)
                node.addChildNode(child)
            }
            box(w + 0.8, 0.08, 0.2, roofEdge, 0, h + rise + 0.06, 0)
            for end in [-1.0, 1.0] {
                let gable = UIBezierPath()
                gable.move(to: CGPoint(x: -half, y: 0))
                gable.addLine(to: CGPoint(x: half, y: 0))
                gable.addLine(to: CGPoint(x: 0, y: rise))
                gable.close()
                let shape = SCNShape(path: gable, extrusionDepth: 0.2)
                shape.materials = [plaster]
                let child = SCNNode(geometry: shape)
                child.eulerAngles.y = .pi / 2
                child.position = SCNVector3(Float(end * (w / 2 - 0.1)), Float(h - 0.1), 0)
                node.addChildNode(child)
            }
            let flat = node.flattenedClone()
            flat.position = SCNVector3(Float(c.x), -0.08, Float(c.y))
            flat.eulerAngles.y = Float(atan2(f.x, f.y))
            flat.name = "terrain-neighbour"
            return flat
        }

        /// Забор соседей: доска на столбах, 1,6 м.
        private func neighbourFence(from a: PlanPoint, to b: PlanPoint) -> SCNNode {
            let node = SCNNode()
            let length = a.distance(to: b)
            guard length > 0.3 else { return node }
            let middle = (a + b) * 0.5
            let alongX = abs(b.x - a.x) > abs(b.y - a.y)
            let boards = WalkExteriorBuilder.material(0.4, 0.33, 0.27, roughness: 0.85)
            WalkExteriorBuilder.tiled(boards, WalkExteriorBuilder.fenceTexture, x: length / 1.3, y: 1)
            boards.multiply.contents = UIColor(red: 0.82, green: 0.8, blue: 0.78, alpha: 1)
            let panel = SCNBox(width: CGFloat(alongX ? length : 0.04), height: 1.6, length: CGFloat(alongX ? 0.04 : length), chamferRadius: 0)
            panel.materials = [boards]
            let panelNode = SCNNode(geometry: panel)
            panelNode.position = SCNVector3(Float(middle.x), 0.72, Float(middle.y))
            node.addChildNode(panelNode)
            let post = WalkExteriorBuilder.material(0.2, 0.18, 0.16, roughness: 0.8)
            let count = max(1, Int(length / 2.5))
            for k in 0...count {
                let p = a + (b - a) * (Double(k) / Double(count))
                let geometry = SCNBox(width: 0.1, height: 1.75, length: 0.1, chamferRadius: 0.006)
                geometry.materials = [post]
                let child = SCNNode(geometry: geometry)
                child.position = SCNVector3(Float(p.x), 0.79, Float(p.y))
                node.addChildNode(child)
            }
            return node
        }

        // MARK: Лес

        /// Сосновый лес вокруг до 150 м (с берёзами): ближе — гуще и подробнее, дальше — реже и проще; не на улице,
        /// не на участках, всё одной геометрией.
        func forest() -> SCNNode? {
            var mesh = ExteriorMesh()
            let center = PlanPoint(x: (houseBox.minX + houseBox.maxX) / 2, y: (houseBox.minY + houseBox.maxY) / 2)
            let side = 24.0
            let depth = max(18, front.depth)
            func outsidePlot(_ p: PlanPoint) -> Double {
                let dx = max(plot.minX - p.x, 0, p.x - plot.maxX), dy = max(plot.minY - p.y, 0, p.y - plot.maxY)
                return (dx * dx + dy * dy).squareRoot()
            }
            func blocked(_ p: PlanPoint) -> Bool {
                let (u, v) = front.local(p)
                if v > -1.5, v < Street.opposite + 0.5 { return true }
                if u > front.uMin - side - 1, u < front.uMax + side + 1, v > -depth - 1, v < 1 { return true }
                if u > -41, u < 41, v > Street.opposite - 1, v < Street.opposite + 31 { return true }
                return false
            }
            var dice = ExteriorDice(seed: 2024)
            for (cell, from, to, lod) in [(8.0, 5.0, 38.0, 1), (11.0, 38.0, 150.0, 0)] {
                var x = center.x - 150
                while x < center.x + 150 {
                    var y = center.y - 150
                    while y < center.y + 150 {
                        let p = PlanPoint(x: x + dice.range(0.1, 0.9) * cell, y: y + dice.range(0.1, 0.9) * cell)
                        let roll = dice.next(), size = dice.next()
                        let gap = outsidePlot(p)
                        if gap >= from, gap < to, p.distance(to: center) < 150, !blocked(p) {
                            let kind: ExteriorMesh.Tree = roll < 0.86 ? .pine : .birch
                            let height = kind == .pine ? 13 + 7 * size : 10 + 5 * size
                            mesh.tree(kind, at: V3(p.x, -0.08, p.y), height: height, seed: UInt64(abs(Int(p.x * 131 + p.y * 17))) &+ 5, lod: lod)
                        }
                        y += cell
                    }
                    x += cell
                }
            }
            guard let geometry = mesh.geometry(materials) else { return nil }
            let node = SCNNode(geometry: geometry)
            node.name = "tree-forest"
            node.castsShadow = false
            return node
        }
    }
}
