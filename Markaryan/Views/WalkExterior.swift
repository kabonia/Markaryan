import SwiftUI
import SceneKit

// MARK: - Улица в 3D‑прогулке: фасад, кровля, терраса с мебелью, двор с дорожкой, забором и деревьями.
// Дом снаружи строится по тем же стенам, что и комнаты (WallBody): вышли через дверь — и это тот же дом.

@MainActor enum WalkExteriorBuilder {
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

    /// Простой повторяемый генератор случайных чисел: двор одинаковый при каждом открытии.
    private struct Dice {
        var seed: UInt64
        mutating func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(UInt32.max >> 1)
        }
    }

    // MARK: Текстуры

    private static let grassTexture: UIImage = {
        let size = CGSize(width: 512, height: 512)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.31, green: 0.44, blue: 0.22, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var dice = Dice(seed: 7)
            let cg = context.cgContext
            cg.setLineCap(.round)
            for _ in 0..<5200 {
                let x = dice.next() * 512, y = dice.next() * 512
                let shade = dice.next()
                let color = UIColor(red: 0.22 + 0.2 * shade, green: 0.36 + 0.24 * shade, blue: 0.14 + 0.1 * shade, alpha: 0.55)
                cg.setStrokeColor(color.cgColor)
                cg.setLineWidth(1 + dice.next() * 1.2)
                cg.move(to: CGPoint(x: x, y: y))
                cg.addLine(to: CGPoint(x: x + (dice.next() - 0.5) * 5, y: y - 3 - dice.next() * 6))
                cg.strokePath()
            }
        }
    }()

    private static let fenceTexture: UIImage = {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.2, green: 0.17, blue: 0.14, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var dice = Dice(seed: 21)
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
            var dice = Dice(seed: 5)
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
        let fascia = material(0.12, 0.12, 0.13, roughness: 0.6)
        let leaf = material(0.36, 0.25, 0.17, roughness: 0.5)
        let wood = material(0.5, 0.36, 0.24, roughness: 0.6)
        let darkWood = material(0.24, 0.18, 0.14, roughness: 0.7)
        let cushion = material(0.9, 0.87, 0.8, roughness: 0.95)
        let stone = material(0.62, 0.6, 0.57, roughness: 0.9)
        let trunk = material(0.33, 0.24, 0.17, roughness: 0.9)
        let greens = [material(0.2, 0.4, 0.19, roughness: 0.95), material(0.27, 0.47, 0.22, roughness: 0.95), material(0.16, 0.33, 0.17, roughness: 0.95)]
        // Стекло фасада снаружи: чистое стекло (ClearGlass) с холодным серо‑голубым тоном неба, без бликов ламп;
        // сквозь него виден интерьер. Лицом наружу и одностороннее — изнутри отсекается (вид из окна не темнеет).
        let facadeGlass = ClearGlass.material(opacity: 0.12, tint: UIColor(red: 0.36, green: 0.44, blue: 0.52, alpha: 1))
        let soffit = material(0.86, 0.82, 0.75, roughness: 0.8)
        let foundationStone = material(0.47, 0.46, 0.44, roughness: 0.92)
        let glowWarm = material(1, 0.86, 0.6, roughness: 0.4)
        glowWarm.emission.contents = UIColor(red: 1, green: 0.8, blue: 0.5, alpha: 1)
        glowWarm.emission.intensity = 0.15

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
        var bushSpots: [(point: PlanPoint, outward: PlanPoint)] = []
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
                for piece in body.pieces where !piece.shared {
                    let a = piece.outerStart, b = piece.outerEnd
                    guard outside(a, b, piece.outward) else { continue }
                    let entrance = ground && atEntrance(a, b, piece.outward)
                    skin(a, b, piece.outward, from: bottomEdge, to: eaveTop, wood: entrance)
                    if stacked, exposed(a, b, piece.outward) {
                        let reach: PlanPoint = (b - a) * (0.04 / max(0.05, a.distance(to: b)))
                        let band = quad(a - reach, b + reach, piece.outward, -0.02, 0.07)
                        put(prism(band, from: eaveTop - 0.02, to: capTop + 0.05, fascia, name: "parapet"))
                    }
                    // Кусты вдоль глухих стен первого этажа — через каждые ~2 м.
                    let length = a.distance(to: b)
                    if ground, length > 1.6, !entrance {
                        let count = max(1, Int(length / 2.1))
                        for k in 0..<count {
                            let t = (Double(k) + 0.5) / Double(count)
                            let onWall: PlanPoint = a + (b - a) * t
                            bushSpots.append((onWall + piece.outward * 0.5, piece.outward))
                        }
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
                    // Наличники: стойки, перемычка, отлив под окном, импост у широкого окна.
                    let jamb: PlanPoint = unit * 0.07
                    put(prism(quad(s, s + jamb, o, 0, 0.06), from: sill, to: top, trim))
                    put(prism(quad(e - jamb, e, o, 0, 0.06), from: sill, to: top, trim))
                    put(prism(quad(s, e, o, 0, 0.06), from: top - 0.07, to: top, trim))
                    if opening.kind == .window, top - sill > 0.1 {
                        // Стекло снаружи — в плоскости чуть снаружи внутреннего стекла комнаты.
                        let pane = SCNPlane(width: CGFloat(max(0.05, width - 0.12)), height: CGFloat(top - sill - 0.08))
                        pane.materials = [facadeGlass]
                        let paneNode = SCNNode(geometry: pane)
                        let center = (gap.innerStart + gap.innerEnd) * 0.5 + o * (gap.thickness * 0.6)
                        paneNode.position = SCNVector3(Float(center.x), Float(base + (sill + top) / 2), Float(center.y))
                        paneNode.eulerAngles.y = Float(atan2(o.x, o.y))
                        paneNode.castsShadow = false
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
                            put(prism(quad(m - half, m + half, o, -0.06, 0.02), from: sill, to: top, trim))
                        }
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
                        pivot.addChildNode(box(width - 0.04, top - 0.02, 0.045, leaf, x: (width - 0.04) / 2, y: (top - 0.02) / 2, z: 0, chamfer: 0.006))
                        pivot.addChildNode(box(0.03, 0.14, 0.11, trim, x: width - 0.14, y: 1.02, z: 0, chamfer: 0.01))
                        node.addChildNode(pivot)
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
                    // Низ перекрытия верхнего этажа (над крыльцом, над консолью): штукатурка, выше потолков этажа ниже.
                    if !ground {
                        put(holedPrism(room.plan.outline, holes: floorWells, from: -0.22, to: -0.03, plaster))
                        for piece in body.pieces { put(prism(piece.polygon, from: -0.22, to: -0.03, plaster)) }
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
            local(box(0.2, 0.05, ridgeLength + 2 * gableOverhang, roofing, x: 0, y: topAtWall + rise + 0.02, z: 0, chamfer: 0.01), "roof")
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
        let lawnMaterial = material(0.31, 0.44, 0.22, roughness: 1)
        tiled(lawnMaterial, grassTexture, x: lawnWidth / 3, y: lawnDepth / 3)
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
            put(box(1.0, 0.04, 0.52, pavingMaterial, x: wobble, y: -0.035, z: pathZ, chamfer: 0.012), "path")
            pathZ += 0.68
            step += 1
        }
        var lampZ = far + 1.6
        var lampSide = 1.0
        while lampZ < site.frontReach - 1.2 {
            let x = lampSide * 0.95
            put(cylinder(0.03, 0.85, trim, x: x, y: 0.4, z: lampZ), "path")
            put(ball(0.085, glowWarm, x: x, y: 0.88, z: lampZ), "lamp")
            lampZ += 3.2
            lampSide = -lampSide
        }
        // Калитка: два столба повыше.
        for x in [-0.85, 0.85] {
            put(box(0.16, 1.9, 0.16, darkWood, x: x, y: 0.9, z: site.frontReach, chamfer: 0.01), "fence")
            put(box(0.2, 0.05, 0.2, fascia, x: x, y: 1.87, z: site.frontReach), "fence")
        }

        // 5. Забор по границе участка (в проёме калитки — разрыв).
        let fenceMaterial = material(0.43, 0.31, 0.21, roughness: 0.8)
        let gate = site.gate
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
            node.position = SCNVector3(Float(middle.x), 0.72, Float(middle.y))
            node.name = "fence"
            root.addChildNode(node)
            let cap = box(alongX ? length : 0.09, 0.05, alongX ? 0.09 : length, fascia, x: middle.x, y: 1.47, z: middle.y)
            cap.name = "fence"
            add(cap)
            let posts = max(1, Int(length / 2.4))
            for k in 0...posts {
                let p = a + (b - a) * (Double(k) / Double(posts))
                let post = box(0.1, 1.56, 0.1, darkWood, x: p.x, y: 0.76, z: p.y, chamfer: 0.006)
                post.name = "fence"
                add(post)
            }
        }
        let cornersOfPlot = [PlanPoint(x: plot.minX, y: plot.minY), PlanPoint(x: plot.maxX, y: plot.minY), PlanPoint(x: plot.maxX, y: plot.maxY), PlanPoint(x: plot.minX, y: plot.maxY)]
        for k in 0..<4 {
            let a = cornersOfPlot[k], b = cornersOfPlot[(k + 1) % 4]
            if PlanMath.distance(gate, toSegment: a, b) < 0.05 {
                let length = a.distance(to: b)
                let unit = (b - a) * (1 / max(1e-9, length))
                let s = (gate - a).dot(unit)
                if s - 0.85 > 0.3 { fence(from: a, to: a + unit * (s - 0.85)) }
                if length - s - 0.85 > 0.3 { fence(from: a + unit * (s + 0.85), to: b) }
            } else {
                fence(from: a, to: b)
            }
        }

        // 6. Деревья по краям участка и кусты у стен.
        func clearOfHouse(_ p: PlanPoint, margin: Double) -> Bool {
            let insideHouse = p.x > houseBox.minX - margin && p.x < houseBox.maxX + margin && p.y > houseBox.minY - margin && p.y < houseBox.maxY + margin
            let forward = (p - site.center).dot(site.out), sideways = (p - site.center).dot(site.along)
            let onPath = forward > 0 && abs(sideways - shift) < deckWidth / 2 + 1.2 && forward < far + 1
            let onWalk = forward > 0 && abs(sideways) < 1.8
            return !insideHouse && !onPath && !onWalk
        }
        var dice = Dice(seed: 99)
        // Сосны: ствол (нижняя часть голая) и 4–5 ярусов хвои; рост, наклон и оттенок — свои у каждой, но одни и те же
        // при каждом открытии.
        let needles = [material(0.13, 0.27, 0.15, roughness: 0.95), material(0.17, 0.31, 0.17, roughness: 0.95),
                       material(0.11, 0.23, 0.14, roughness: 0.95), material(0.2, 0.33, 0.19, roughness: 0.95)]
        func pine(_ p: PlanPoint) {
            let scale = 0.9 + dice.next() * 0.6
            let tiers = 4 + (dice.next() < 0.5 ? 1 : 0)
            let tint = Int(dice.next() * Double(needles.count)) % needles.count
            let node = SCNNode()
            // Ствол кончается внутри верхнего яруса (0,4 м выше его основания, где конус ещё шире ствола), а не торчит
            // над макушкой: вершина верхнего конуса — 2,0 + 0,78·(ярусы − 1) + 1,25.
            let trunkHeight = 2.0 + 0.78 * Double(tiers - 1) + 0.4
            node.addChildNode(cylinder(0.11, trunkHeight, trunk, x: 0, y: trunkHeight / 2, z: 0))
            for k in 0..<tiers {
                let t = Double(k) / Double(max(1, tiers - 1))
                let radius = 1.25 - 0.75 * t
                let cone = SCNCone(topRadius: 0, bottomRadius: CGFloat(radius), height: CGFloat(1.5 - 0.25 * t))
                cone.radialSegmentCount = 16
                cone.materials = [needles[(tint + k) % needles.count]]
                let tier = SCNNode(geometry: cone)
                tier.position = SCNVector3(Float((dice.next() - 0.5) * 0.12), Float(2.0 + Double(k) * 0.78 + (1.5 - 0.25 * t) / 2), Float((dice.next() - 0.5) * 0.12))
                tier.eulerAngles.y = Float(dice.next() * 6.28)
                node.addChildNode(tier)
            }
            let tree = node.flattenedClone()
            tree.position = SCNVector3(Float(p.x), -0.05, Float(p.y))
            tree.scale = SCNVector3(Float(scale), Float(scale), Float(scale))
            tree.eulerAngles = SCNVector3(Float((dice.next() - 0.5) * 0.06), Float(dice.next() * 6.28), Float((dice.next() - 0.5) * 0.06))
            tree.name = "tree"
            root.addChildNode(tree)
        }
        // Места: по периметру участка в 1,6 м от забора, через ~3 м с разбросом; не у дома, не на дорожке и террасе.
        func pineSpots(step: Double) -> [PlanPoint] {
            var spots: [PlanPoint] = []
            var spotDice = Dice(seed: 404)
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
                    let p = a + unit * t + normal * ((spotDice.next() - 0.5) * 1.2)
                    if clearOfHouse(p, margin: 2.4), !site.onTerrace(p), p.distance(to: gate) > 2.2,
                       !spots.contains(where: { $0.distance(to: p) < 2.2 }) {
                        spots.append(p)
                    }
                    t += step * (0.8 + spotDice.next() * 0.4)
                }
            }
            return spots
        }
        var spots = pineSpots(step: 3.2)
        if spots.count < 10 { spots = pineSpots(step: 2.4) }
        for spot in spots.prefix(20) { pine(spot) }
        for (k, spot) in bushSpots.prefix(28).enumerated() where !site.onTerrace(spot.point) && !site.inPassage(spot.point, map: map) && map.room(at: spot.point) == nil {
            let radius = 0.3 + dice.next() * 0.14
            let bush = ball(radius, greens[k % 3], x: spot.point.x, y: radius * 0.72 - 0.05, z: spot.point.y, squash: 0.85)
            bush.name = "tree"
            add(bush)
            if k % 2 == 0 {
                let sideStep = PlanPoint(x: -spot.outward.y * 0.38, y: spot.outward.x * 0.38)
                let p: PlanPoint = spot.point + sideStep
                let small = ball(radius * 0.72, greens[(k + 1) % 3], x: p.x, y: radius * 0.5 - 0.05, z: p.y, squash: 0.85)
                small.name = "tree"
                add(small)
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
            node.position = SCNVector3(Float(x), Float(y), Float(z))
            lamps.addChildNode(node)
        }
        lamp(shift, postHeight - 0.3, (near + far) / 2, intensity: 520, reach: 9)
        lamp(0, 1.1, far + 3.2, intensity: 260, reach: 8)
        frame.addChildNode(lamps)

        return Built(root: root, glow: [glowWarm], lamps: lamps, eave: eave, floors: floorNodes)
    }
}
