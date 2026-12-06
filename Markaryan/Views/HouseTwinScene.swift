import SwiftUI
import SceneKit
import UIKit
import simd

// MARK: - 3D двойника: чистая модель дома по обмеру с настоящими фактурами, солнцем и тенями

struct TwinLook: Equatable {
    var facade: TwinFacade = .plaster
    var wallColor = 0
    var covering: TwinCovering = .metaltile
    var roofColor = 0
    var frameColor = 0

    static let wallColors: [(String, UIColor)] = [
        ("Белый", UIColor(red: 0.95, green: 0.94, blue: 0.91, alpha: 1)), ("Бежевый", UIColor(red: 0.89, green: 0.83, blue: 0.72, alpha: 1)),
        ("Серый", UIColor(red: 0.72, green: 0.73, blue: 0.72, alpha: 1)), ("Графит", UIColor(red: 0.30, green: 0.31, blue: 0.32, alpha: 1)),
        ("Терракота", UIColor(red: 0.70, green: 0.40, blue: 0.29, alpha: 1)), ("Оливковый", UIColor(red: 0.55, green: 0.58, blue: 0.45, alpha: 1)),
    ]
    static let roofColors: [(String, UIColor)] = [
        ("Графит RAL 7024", UIColor(red: 0.28, green: 0.29, blue: 0.31, alpha: 1)), ("Шоколад RAL 8017", UIColor(red: 0.27, green: 0.20, blue: 0.17, alpha: 1)),
        ("Вишня RAL 3005", UIColor(red: 0.37, green: 0.13, blue: 0.15, alpha: 1)), ("Зелёный RAL 6005", UIColor(red: 0.12, green: 0.27, blue: 0.21, alpha: 1)),
        ("Серый RAL 7004", UIColor(red: 0.61, green: 0.61, blue: 0.61, alpha: 1)), ("Красный RAL 3011", UIColor(red: 0.47, green: 0.13, blue: 0.12, alpha: 1)),
    ]
    static let frameColors: [(String, UIColor)] = [
        ("Белые", .white), ("Графит", UIColor(red: 0.25, green: 0.26, blue: 0.28, alpha: 1)), ("Золотой дуб", UIColor(red: 0.62, green: 0.42, blue: 0.22, alpha: 1)),
    ]
    var wall: UIColor { Self.wallColors[min(wallColor, Self.wallColors.count - 1)].1 }
    var roof: UIColor { Self.roofColors[min(roofColor, Self.roofColors.count - 1)].1 }
    var frame: UIColor { Self.frameColors[min(frameColor, Self.frameColors.count - 1)].1 }
}

/// Фактуры рисуются в телефоне: размер узора в метрах задаёт масштаб на модели.
enum TwinTextures {
    private static func image(_ size: CGSize, _ draw: (CGContext, CGSize) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext, size) }
    }
    private static func shade(_ c: UIColor, _ k: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: s, brightness: max(0, min(1, b * k)), alpha: 1)
    }

    /// Фасад: картинка и сколько метров она покрывает.
    static func facade(_ kind: TwinFacade, _ color: UIColor) -> (UIImage, CGSize) {
        switch kind {
        case .plaster:
            var seed: UInt64 = 7
            return (image(CGSize(width: 256, height: 256)) { ctx, size in
                color.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                for _ in 0..<2600 {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let x = CGFloat(seed >> 40 & 255), y = CGFloat(seed >> 20 & 255), k = 0.9 + CGFloat(seed & 31) / 155
                    shade(color, k).setFill(); ctx.fill(CGRect(x: x, y: y, width: 2, height: 2))
                }
            }, CGSize(width: 1, height: 1))
        case .siding:
            return (image(CGSize(width: 256, height: 256)) { ctx, size in
                let board = size.height / 5
                for i in 0..<5 {
                    let y = CGFloat(i) * board
                    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [shade(color, 1.04).cgColor, shade(color, 0.86).cgColor] as CFArray, locations: [0, 1])!
                    ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: y, width: size.width, height: board))
                    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: y), end: CGPoint(x: 0, y: y + board), options: [])
                    ctx.restoreGState()
                    shade(color, 0.6).setFill(); ctx.fill(CGRect(x: 0, y: y + board - 3, width: size.width, height: 3))
                }
            }, CGSize(width: 1, height: 1))
        case .brick:
            return (image(CGSize(width: 520, height: 300)) { ctx, size in
                UIColor(white: 0.82, alpha: 1).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                let row = size.height / 4, brick = size.width / 2
                for r in 0..<4 {
                    let shift = r % 2 == 0 ? 0 : brick / 2
                    for k in -1..<3 {
                        let x = CGFloat(k) * brick + shift
                        shade(color, 0.9 + CGFloat((r * 3 + k + 5) % 4) * 0.05).setFill()
                        ctx.fill(CGRect(x: x + 5, y: CGFloat(r) * row + 5, width: brick - 10, height: row - 10))
                    }
                }
            }, CGSize(width: 0.52, height: 0.30))
        case .blockhouse:
            return (image(CGSize(width: 256, height: 256)) { ctx, size in
                let log = size.height / 7
                for i in 0..<7 {
                    let y = CGFloat(i) * log
                    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [shade(color, 0.72).cgColor, shade(color, 1.08).cgColor, shade(color, 0.7).cgColor] as CFArray, locations: [0, 0.45, 1])!
                    ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: y, width: size.width, height: log))
                    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: y), end: CGPoint(x: 0, y: y + log), options: [])
                    ctx.restoreGState()
                }
            }, CGSize(width: 1, height: 0.98))
        }
    }

    /// Кровля: u — вдоль карниза, v — вверх по скату.
    static func roof(_ kind: TwinCovering, _ color: UIColor) -> (UIImage, CGSize) {
        switch kind {
        case .metaltile:
            return (image(CGSize(width: 330, height: 105)) { ctx, size in
                let wave = size.width / 6
                for i in 0..<6 {
                    let x = CGFloat(i) * wave
                    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [shade(color, 0.7).cgColor, shade(color, 1.25).cgColor, shade(color, 0.8).cgColor] as CFArray, locations: [0, 0.5, 1])!
                    ctx.saveGState(); ctx.clip(to: CGRect(x: x, y: 0, width: wave, height: size.height))
                    ctx.drawLinearGradient(grad, start: CGPoint(x: x, y: 0), end: CGPoint(x: x + wave, y: 0), options: [])
                    ctx.restoreGState()
                }
                UIColor.black.withAlphaComponent(0.45).setFill(); ctx.fill(CGRect(x: 0, y: size.height - 8, width: size.width, height: 8))
            }, CGSize(width: 1.1, height: 0.35))
        case .profroof:
            return (image(CGSize(width: 250, height: 50)) { ctx, size in
                color.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                for i in 0..<5 {
                    let x = CGFloat(i) * size.width / 5
                    shade(color, 1.3).setFill(); ctx.fill(CGRect(x: x, y: 0, width: 10, height: size.height))
                    shade(color, 0.7).setFill(); ctx.fill(CGRect(x: x + 10, y: 0, width: 5, height: size.height))
                }
            }, CGSize(width: 1.0, height: 0.2))
        case .seam:
            return (image(CGSize(width: 128, height: 64)) { ctx, size in
                color.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                shade(color, 1.35).setFill(); ctx.fill(CGRect(x: size.width - 8, y: 0, width: 4, height: size.height))
                shade(color, 0.65).setFill(); ctx.fill(CGRect(x: size.width - 4, y: 0, width: 4, height: size.height))
            }, CGSize(width: 0.5, height: 0.25))
        case .softroof:
            return (image(CGSize(width: 300, height: 200)) { ctx, size in
                shade(color, 0.6).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                let tab = size.width / 3, row = size.height / 2
                for r in 0..<2 {
                    let shift = r == 0 ? 0 : tab / 2
                    for k in -1..<4 {
                        shade(color, 0.85 + CGFloat((k * 7 + r * 3 + 9) % 5) * 0.08).setFill()
                        let path = UIBezierPath(roundedRect: CGRect(x: CGFloat(k) * tab + shift + 3, y: CGFloat(r) * row + 3, width: tab - 6, height: row - 4), cornerRadius: 6)
                        path.fill()
                    }
                }
            }, CGSize(width: 1.0, height: 0.4))
        }
    }

    static var panel: UIImage {
        image(CGSize(width: 120, height: 182)) { ctx, size in
            UIColor(red: 0.08, green: 0.12, blue: 0.24, alpha: 1).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.75, alpha: 0.6).setFill()
            for i in 1..<6 { ctx.fill(CGRect(x: CGFloat(i) * size.width / 6, y: 0, width: 1, height: size.height)) }
            for j in 1..<10 { ctx.fill(CGRect(x: 0, y: CGFloat(j) * size.height / 10, width: size.width, height: 1)) }
            UIColor(white: 0.85, alpha: 1).setStroke(); ctx.setLineWidth(4); ctx.stroke(CGRect(origin: .zero, size: size))
        }
    }

    static var sky: UIImage {
        image(CGSize(width: 8, height: 256)) { ctx, size in
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(red: 0.45, green: 0.66, blue: 0.90, alpha: 1).cgColor, UIColor(red: 0.86, green: 0.92, blue: 0.97, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
    }
}

/// Что человек сделал с предметом у дома: спрятал, передвинул, поправил тип.
struct TwinObjectState: Codable, Equatable {
    var hidden: Bool
    var dx = 0.0
    var dz = 0.0
    var kind: String?
}

@MainActor final class TwinSceneController: ObservableObject {
    let scene = SCNScene()
    let twin: HouseTwin
    private let stateKey: String
    private let objectsNode = SCNNode()
    /// Предметы у дома: оставить, убрать, передвинуть (сохраняется в телефоне для этого обмера).
    @Published private(set) var objectStates: [Int: TwinObjectState] = [:] { didSet { if objectStates != oldValue { resetLive360() } } }
    /// Какой предмет сейчас двигаем пальцем (nil — камера крутится как обычно).
    @Published var movingObject: Int?
    /// Что человек сам поставил на участок (деревья, дорожки, бассейн…) — хранится на iPhone для этого обмера.
    @Published private(set) var userObjects: [TwinObject] = [] { didSet { if userObjects != oldValue { resetLive360() } } }
    private var userKey: String { stateKey + ".added" }
    private struct SavedObject: Codable { var id: Int; var kind: String; var x: Double; var z: Double; var length: Double; var width: Double; var height: Double; var yaw: Double; var asset: String? }

    /// Что можно поставить на участок: вид, название, значок, размер (длина, ширина, высота, м).
    static let plotKinds: [(kind: String, title: String, icon: String, size: (Double, Double, Double))] = [
        ("tree", "Дерево", "tree.fill", (3, 3, 5)), ("bush", "Куст", "leaf.fill", (1.2, 1.2, 1.2)),
        ("flowerbed", "Клумба", "camera.macro", (2, 1, 0.3)), ("garden", "Грядка", "carrot.fill", (3, 1.2, 0.25)),
        ("path", "Дорожка", "road.lanes", (6, 1.2, 0.05)), ("fence", "Забор, секция 3 м", "square.split.bottomrightquarter", (3, 0.1, 1.8)),
        ("pool", "Бассейн", "figure.pool.swim", (6, 3, 0.1)), ("gazebo", "Беседка", "house.fill", (3.5, 3.5, 3)),
        ("structure", "Баня или сарай", "house.lodge.fill", (4, 3, 3.2)), ("greenhouse", "Теплица", "sun.max.fill", (4, 3, 2.2)),
        ("playground", "Детская площадка", "figure.play", (4, 3, 2.4)), ("parking", "Парковка", "parkingsign", (5.5, 3, 0.05)),
        ("car", "Машина", "car.fill", (4.5, 1.8, 1.5)),
    ]
    let cameraNode = SCNNode()
    /// Управление камерой (StudioCameraRig.swift): щипок к точке, инерция, упоры, глаз не заходит в стены.
    let cameraRig = StudioCameraRig()
    /// Габариты дома для рига камеры.
    var cameraBox: CameraRigMath.Box? {
        let points = housePoints
        guard let first = points.first else { return nil }
        let lo: SIMD3<Double> = points.reduce(first) { simd_min($0, $1) }
        let hi: SIMD3<Double> = points.reduce(first) { simd_max($0, $1) }
        return CameraRigMath.Box(min: lo, max: hi)
    }
    /// Стрелка «север» на земле — подсказка в 3D; на фото для рендера её прячем (ИИ превращает её в красный предмет).
    private(set) var compass = SCNNode()
    private let houseNode = SCNNode()
    private let panelsNode = SCNNode()
    private let sunNode = SCNNode()
    private let ambient = SCNNode()
    @Published var look: TwinLook { didSet { if look != oldValue { buildHouse(); resetLive360() } } }
    @Published var showPanels = false { didSet { panelsNode.isHidden = !showPanels } }
    @Published private(set) var sun: (azimuth: Double, elevation: Double) = (180, 45)

    // MARK: Живой рендер 360°

    /// Одетые рендером материалы дома, предметов, рельефа и земли; «Рендер» (true) или «3D» (false).
    var live360Materials: [SCNMaterial] = []
    @Published var live360Ready = false
    @Published var live360On = false { didSet { Live360Maker.set(live360Materials, mix: live360On ? 1 : 0, evening: false) } }

    /// Что одевает рендер — дом, предметы, рельеф и земля; оно же заслоняет вид из точек съёмки.
    var live360Roots: [SCNNode] { [houseNode, objectsNode] + scene.rootNode.childNodes.filter { $0.name == "terrain" || $0.name == "floor" } }

    /// Пять точек съёмки: четыре вокруг дома на высоте глаз (из каждой видно по два фасада) и одна сверху сбоку — кровля.
    func live360Spots() -> [Live360Spot] {
        let ground = Float(twin.terrainHeights.compactMap { $0 }.min() ?? 0)
        let radius = Float(max(7, twin.size * 0.8 + 3))
        let roots = live360Roots
        var spots: [Live360Spot] = []
        for (index, degrees) in [45.0, 135.0, 225.0, 315.0].enumerated() {
            let a = degrees * .pi / 180
            spots.append(Live360Spot(id: index, title: "", eye: SIMD3<Float>(Float(sin(a)) * radius, ground + 1.6, Float(-cos(a)) * radius),
                                     nodes: roots, occluders: roots, exterior: true, floorRect: nil, inside: nil))
        }
        let top = 160.0 * .pi / 180
        spots.append(Live360Spot(id: 4, title: "", eye: SIMD3<Float>(Float(sin(top)) * radius * 0.45, ground + Float(twin.eave) + max(7, Float(twin.size) * 0.7), Float(-cos(top)) * radius * 0.45),
                                 nodes: roots, occluders: roots, exterior: true, floorRect: nil, inside: nil))
        return spots
    }

    /// Отделку поменяли — прежний рендер уже не тот: снова 3D, рендер — заново.
    func resetLive360() { live360On = false; live360Ready = false; live360Materials = [] }

    init(twin: HouseTwin, look: TwinLook, stateKey: String = "") {
        self.twin = twin
        self.look = look
        self.stateKey = "twinObjects." + stateKey
        scene.background.contents = TwinTextures.sky
        // Земля — принимает тени; рельеф из обмера лежит поверх, дальше — ровная земля чуть ниже.
        let floor = SCNFloor()
        floor.reflectivity = 0
        let grass = SCNMaterial()
        grass.diffuse.contents = UIColor(red: 0.58, green: 0.70, blue: 0.44, alpha: 1)
        grass.lightingModel = .physicallyBased
        grass.roughness.contents = 1.0
        floor.materials = [grass]
        let floorNode = SCNNode(geometry: floor)
        floorNode.name = "floor"
        scene.rootNode.addChildNode(floorNode)
        if let terrain = terrainNode() {
            let lowest = twin.terrainHeights.compactMap { $0 }.min() ?? 0
            floorNode.position = SCNVector3(0, Float(lowest - 0.06), 0)
            scene.rootNode.addChildNode(terrain)
        }
        if let data = UserDefaults.standard.data(forKey: self.stateKey), let saved = try? JSONDecoder().decode([Int: TwinObjectState].self, from: data) {
            objectStates = saved
        }
        if let data = UserDefaults.standard.data(forKey: self.stateKey + ".added"), let saved = try? JSONDecoder().decode([SavedObject].self, from: data) {
            userObjects = saved.map { TwinObject(id: $0.id, kind: $0.kind, center: P2(x: $0.x, z: $0.z), base: 0, length: $0.length, width: $0.width,
                                                 height: $0.height, yawDeg: $0.yaw, crown: nil, hiddenByDefault: false, asset: $0.asset) }
        }
        scene.rootNode.addChildNode(objectsNode)
        scene.rootNode.addChildNode(houseNode)
        scene.rootNode.addChildNode(panelsNode)
        panelsNode.isHidden = true
        // Солнце с тенями.
        let light = SCNLight()
        light.type = .directional
        light.intensity = 1100
        light.castsShadow = true
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.shadowSampleCount = 8
        light.shadowRadius = 2
        light.shadowColor = UIColor.black.withAlphaComponent(0.55)
        light.orthographicScale = CGFloat(twin.size * 1.4)
        light.automaticallyAdjustsShadowProjection = true
        light.maximumShadowDistance = CGFloat(twin.size * 4)
        sunNode.light = light
        scene.rootNode.addChildNode(sunNode)
        let a = SCNLight(); a.type = .ambient; a.intensity = 520; ambient.light = a
        scene.rootNode.addChildNode(ambient)
        // Камера: с юго‑востока, чуть сверху.
        let camera = SCNCamera()
        camera.fieldOfView = 48
        camera.zNear = 0.1
        camera.zFar = 600
        cameraNode.camera = camera
        let d = Float(max(8, twin.size * 1.25))
        cameraNode.position = SCNVector3(d * 0.85, d * 0.55, d * 1.05)
        cameraNode.aim(at: SCNVector3(0, Float(twin.eave * 0.6), 0))
        scene.rootNode.addChildNode(cameraNode)
        compass = northArrow()
        scene.rootNode.addChildNode(compass)
        buildHouse()
        buildPanels()
        buildObjects()
        setSun(Date())
    }

    // MARK: Рельеф

    /// Сетка высот из обмера → поверхность с травой; клетки без съёмки пропускаются.
    private func terrainNode() -> SCNNode? {
        guard let o = twin.terrainOrigin, twin.terrainCols > 1, twin.terrainRows > 1 else { return nil }
        let cols = twin.terrainCols, rows = twin.terrainRows, cell = twin.terrainCell
        func h(_ i: Int, _ j: Int) -> Double? {
            guard i >= 0, j >= 0, i < cols, j < rows else { return nil }
            return twin.terrainHeights[j * cols + i]
        }
        var vertices: [SCNVector3] = [], normals: [SCNVector3] = [], uvs: [CGPoint] = [], index: [Int: Int32] = [:]
        for j in 0..<rows {
            for i in 0..<cols {
                guard let y = h(i, j) else { continue }
                let x = o.x + (Double(i) + 0.5) * cell, z = o.z + (Double(j) + 0.5) * cell
                index[j * cols + i] = Int32(vertices.count)
                vertices.append(SCNVector3(Float(x), Float(y), Float(z)))
                let dx = ((h(i + 1, j) ?? y) - (h(i - 1, j) ?? y)) / (2 * cell), dz = ((h(i, j + 1) ?? y) - (h(i, j - 1) ?? y)) / (2 * cell)
                let n = P3(x: -dx, y: 1, z: -dz).unit
                normals.append(SCNVector3(Float(n.x), Float(n.y), Float(n.z)))
                uvs.append(CGPoint(x: x / 2, y: z / 2))
            }
        }
        var tris: [Int32] = []
        for j in 0..<(rows - 1) {
            for i in 0..<(cols - 1) {
                guard let a = index[j * cols + i], let b = index[j * cols + i + 1], let c = index[(j + 1) * cols + i + 1], let d = index[(j + 1) * cols + i] else { continue }
                tris += [a, d, c, a, c, b]
            }
        }
        guard !tris.isEmpty else { return nil }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals), SCNGeometrySource(textureCoordinates: uvs)],
                                   elements: [SCNGeometryElement(indices: tris, primitiveType: .triangles)])
        var seed: UInt64 = 3
        let grass = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { ctx in
            UIColor(red: 0.56, green: 0.68, blue: 0.42, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            for _ in 0..<3500 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let k = 0.82 + CGFloat(seed & 63) / 210
                UIColor(red: 0.56 * k, green: 0.68 * k, blue: 0.42 * k, alpha: 1).setFill()
                ctx.fill(CGRect(x: CGFloat(seed >> 40 & 255), y: CGFloat(seed >> 20 & 255), width: 2, height: 3))
            }
        }
        geometry.materials = [material(grass, tile: CGSize(width: 1, height: 1), roughness: 0.95)]
        let node = SCNNode(geometry: geometry)
        node.name = "terrain"
        node.castsShadow = false
        return node
    }

    // MARK: Предметы у дома

    func state(of id: Int) -> TwinObjectState {
        objectStates[id] ?? TwinObjectState(hidden: twin.surroundingObjects.first { $0.id == id }?.hiddenByDefault ?? false)
    }
    func setHidden(_ id: Int, _ hidden: Bool) { var s = state(of: id); s.hidden = hidden; save(id, s) }
    func setKind(_ id: Int, _ kind: String) { var s = state(of: id); s.kind = kind; save(id, s) }
    func move(_ id: Int, to p: P2) {
        guard let o = (twin.surroundingObjects + userObjects).first(where: { $0.id == id }) else { return }
        var s = state(of: id); s.dx = p.x - o.center.x; s.dz = p.z - o.center.z; s.hidden = false; save(id, s)
    }
    func resetObjects() { objectStates = [:]; UserDefaults.standard.removeObject(forKey: stateKey); buildObjects() }

    /// Поставить на участок: перед домом, со сдвигом, чтобы новые предметы не вставали друг в друга.
    func addUserObject(_ kind: String) {
        guard let info = Self.plotKinds.first(where: { $0.kind == kind }) else { return }
        let middle = TwinMath.centroid(twin.polygon)
        let n = Double(userObjects.count)
        let reach = max(4, twin.size * 0.75) + info.size.0 / 2
        let angle = 0.6 + n * 0.9
        let center = P2(x: middle.x + cos(angle) * reach, z: middle.z + sin(angle) * reach)
        let id = 100_000 + (userObjects.map(\.id).max().map { $0 - 100_000 + 1 } ?? 0)
        userObjects.append(TwinObject(id: id, kind: kind, center: center, base: 0, length: info.size.0, width: info.size.1,
                                      height: info.size.2, yawDeg: 0, crown: kind == "tree" ? info.size.0 / 2 : nil, hiddenByDefault: false))
        saveUserObjects()
        movingObject = id
    }

    /// Своя модель из файла — на участок в реальном размере (длина — по x, ширина — по z), дальше двигается пальцем.
    func addUserModel(_ meta: ImportedModels.Meta) {
        let middle = TwinMath.centroid(twin.polygon)
        let n = Double(userObjects.count)
        let reach = max(4, twin.size * 0.75) + meta.width / 2
        let angle = 0.6 + n * 0.9
        let center = P2(x: middle.x + cos(angle) * reach, z: middle.z + sin(angle) * reach)
        let id = 100_000 + (userObjects.map(\.id).max().map { $0 - 100_000 + 1 } ?? 0)
        userObjects.append(TwinObject(id: id, kind: "model", center: center, base: 0, length: meta.width, width: meta.depth,
                                      height: meta.height, yawDeg: 0, crown: nil, hiddenByDefault: false, asset: meta.key))
        saveUserObjects()
        movingObject = id
    }

    func removeUserObject(_ id: Int) {
        userObjects.removeAll { $0.id == id }
        objectStates[id] = nil
        if movingObject == id { movingObject = nil }
        saveUserObjects()
    }

    private func saveUserObjects() {
        let saved = userObjects.map { SavedObject(id: $0.id, kind: $0.kind, x: $0.center.x, z: $0.center.z, length: $0.length, width: $0.width, height: $0.height, yaw: $0.yawDeg, asset: $0.asset) }
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: userKey) }
        buildObjects()
    }
    private func save(_ id: Int, _ s: TwinObjectState) {
        objectStates[id] = s
        if let data = try? JSONEncoder().encode(objectStates) { UserDefaults.standard.set(data, forKey: stateKey) }
        buildObjects()
    }

    private func buildObjects() {
        objectsNode.childNodes.forEach { $0.removeFromParentNode() }
        for o in twin.surroundingObjects + userObjects {
            let st = state(of: o.id)
            guard !st.hidden else { continue }
            let center = P2(x: o.center.x + st.dx, z: o.center.z + st.dz)
            let node = objectNode(o, kind: st.kind ?? o.kind)
            node.position = SCNVector3(Float(center.x), Float(twin.groundHeight(at: center)), Float(center.z))
            node.eulerAngles.y = Float(-o.yawDeg * .pi / 180)
            node.name = "obj-\(o.id)"
            if movingObject == o.id { node.opacity = 0.75 }
            objectsNode.addChildNode(node)
        }
    }

    /// Простая аккуратная модель предмета по его размерам (длина — по x, ширина — по z, высота — вверх).
    private func objectNode(_ o: TwinObject, kind: String) -> SCNNode {
        if let asset = o.asset, let model = ImportedModels.node(asset, width: max(0.05, o.length), depth: max(0.05, o.width), height: max(0.05, o.height)) {
            model.enumerateHierarchy { node, _ in node.castsShadow = true }
            return model
        }
        let root = SCNNode()
        let l = max(0.3, o.length), w = max(0.3, o.width), h = max(0.3, o.height)
        func box(_ bx: Double, _ by: Double, _ bz: Double, _ y: Double, _ m: SCNMaterial, chamfer: Double = 0.05) -> SCNNode {
            let g = SCNBox(width: CGFloat(bx), height: CGFloat(by), length: CGFloat(bz), chamferRadius: CGFloat(chamfer))
            g.materials = [m]
            let n = SCNNode(geometry: g); n.position = SCNVector3(0, Float(y), 0); n.castsShadow = true
            return n
        }
        switch kind {
        case "car":
            let palette: [UIColor] = [UIColor(white: 0.92, alpha: 1), UIColor(white: 0.62, alpha: 1), UIColor(white: 0.12, alpha: 1),
                                      UIColor(red: 0.16, green: 0.27, blue: 0.48, alpha: 1), UIColor(red: 0.55, green: 0.1, blue: 0.1, alpha: 1)]
            let paint = color(palette[o.id % palette.count], roughness: 0.25, metalness: 0.6)
            let carL = max(3.6, min(5.2, l)), carW = max(1.7, min(2.0, w)), carH = max(1.35, min(1.9, h))
            root.addChildNode(box(carL, carH * 0.5, carW, 0.25 + carH * 0.25, paint, chamfer: 0.12))
            let glass = color(UIColor(red: 0.15, green: 0.2, blue: 0.26, alpha: 1), roughness: 0.05, metalness: 0.7)
            let cabin = box(carL * 0.55, carH * 0.42, carW * 0.88, 0.25 + carH * 0.71, glass, chamfer: 0.12)
            cabin.position.x = Float(-carL * 0.05)
            root.addChildNode(cabin)
            let tyre = color(UIColor(white: 0.08, alpha: 1), roughness: 0.9)
            for (sx, sz) in [(1.0, 1.0), (1.0, -1.0), (-1.0, 1.0), (-1.0, -1.0)] {
                let g = SCNCylinder(radius: 0.33, height: 0.24); g.materials = [tyre]
                let wheel = SCNNode(geometry: g)
                wheel.eulerAngles.x = .pi / 2
                wheel.position = SCNVector3(Float(sx * carL * 0.33), 0.33, Float(sz * (carW / 2 - 0.08)))
                root.addChildNode(wheel)
            }
        case "person":
            let body = SCNCapsule(capRadius: 0.2, height: CGFloat(max(1.0, h - 0.25)))
            body.materials = [color(UIColor(red: 0.3, green: 0.35, blue: 0.45, alpha: 1), roughness: 0.8)]
            let n = SCNNode(geometry: body); n.position = SCNVector3(0, Float(max(1.0, h - 0.25) / 2), 0)
            root.addChildNode(n)
            let head = SCNSphere(radius: 0.12); head.materials = [color(UIColor(red: 0.85, green: 0.7, blue: 0.6, alpha: 1))]
            let hn = SCNNode(geometry: head); hn.position = SCNVector3(0, Float(h - 0.12), 0)
            root.addChildNode(hn)
        case "tree":
            let crown = max(0.8, o.crown ?? max(l, w) / 2)
            let trunkH = max(1.0, h - crown * 1.6)
            let trunk = SCNCylinder(radius: CGFloat(max(0.1, min(0.3, crown * 0.12))), height: CGFloat(trunkH + crown * 0.5))
            trunk.materials = [color(UIColor(red: 0.36, green: 0.26, blue: 0.18, alpha: 1), roughness: 0.9)]
            let t = SCNNode(geometry: trunk); t.position = SCNVector3(0, Float((trunkH + crown * 0.5) / 2), 0); t.castsShadow = true
            root.addChildNode(t)
            let leaves = color(UIColor(red: 0.22, green: 0.42, blue: 0.2, alpha: 1), roughness: 0.95)
            for (dy, r, dx) in [(0.0, 1.0, 0.0), (crown * 0.45, 0.75, crown * 0.3), (crown * 0.2, 0.7, -crown * 0.35)] {
                let s = SCNSphere(radius: CGFloat(crown * r)); s.materials = [leaves]; s.segmentCount = 18
                let n = SCNNode(geometry: s); n.position = SCNVector3(Float(dx), Float(trunkH + crown * 0.8 + dy), 0); n.castsShadow = true
                root.addChildNode(n)
            }
        case "bush":
            let s = SCNSphere(radius: 0.5); s.materials = [color(UIColor(red: 0.27, green: 0.47, blue: 0.24, alpha: 1), roughness: 0.95)]
            let n = SCNNode(geometry: s); n.scale = SCNVector3(Float(l), Float(h), Float(w)); n.position = SCNVector3(0, Float(h / 2), 0); n.castsShadow = true
            root.addChildNode(n)
        case "fence":
            root.addChildNode(box(l, h, 0.06, h / 2, color(UIColor(red: 0.45, green: 0.38, blue: 0.3, alpha: 1), roughness: 0.8), chamfer: 0))
        case "path", "parking":
            let stone = color(kind == "path" ? UIColor(red: 0.72, green: 0.68, blue: 0.6, alpha: 1) : UIColor(white: 0.42, alpha: 1), roughness: 0.9)
            root.addChildNode(box(o.length, 0.05, o.width, 0.03, stone, chamfer: 0))
        case "pool":
            root.addChildNode(box(o.length + 0.4, 0.08, o.width + 0.4, 0.04, color(UIColor(white: 0.9, alpha: 1), roughness: 0.6), chamfer: 0))
            let water = color(UIColor(red: 0.2, green: 0.6, blue: 0.82, alpha: 1), roughness: 0.05, metalness: 0.1)
            water.transparency = 0.85
            root.addChildNode(box(o.length, 0.06, o.width, 0.06, water, chamfer: 0))
        case "flowerbed", "garden":
            root.addChildNode(box(o.length, 0.2, o.width, 0.1, color(UIColor(red: 0.36, green: 0.27, blue: 0.2, alpha: 1), roughness: 1), chamfer: 0.02))
            let plants = kind == "garden" ? [UIColor(red: 0.3, green: 0.55, blue: 0.25, alpha: 1)]
                : [UIColor(red: 0.85, green: 0.3, blue: 0.4, alpha: 1), UIColor(red: 0.95, green: 0.8, blue: 0.3, alpha: 1), UIColor(red: 0.6, green: 0.4, blue: 0.85, alpha: 1)]
            let rows = max(2, Int(o.length / 0.4)), cols = max(1, Int(o.width / 0.4))
            for i in 0..<rows {
                for j in 0..<cols {
                    let sphere = SCNSphere(radius: 0.12); sphere.materials = [color(plants[(i + j) % plants.count], roughness: 0.9)]
                    let n = SCNNode(geometry: sphere)
                    n.position = SCNVector3(Float(-o.length / 2 + (Double(i) + 0.5) * o.length / Double(rows)), 0.28,
                                            Float(-o.width / 2 + (Double(j) + 0.5) * o.width / Double(cols)))
                    root.addChildNode(n)
                }
            }
        case "gazebo", "playground":
            let wood = color(UIColor(red: 0.5, green: 0.36, blue: 0.24, alpha: 1), roughness: 0.85)
            for (sx, sz) in [(1.0, 1.0), (1.0, -1.0), (-1.0, 1.0), (-1.0, -1.0)] {
                let post = SCNBox(width: 0.12, height: CGFloat(h * 0.8), length: 0.12, chamferRadius: 0); post.materials = [wood]
                let n = SCNNode(geometry: post); n.position = SCNVector3(Float(sx * (l / 2 - 0.1)), Float(h * 0.4), Float(sz * (w / 2 - 0.1))); n.castsShadow = true
                root.addChildNode(n)
            }
            if kind == "gazebo" {
                let roof = SCNPyramid(width: CGFloat(l + 0.3), height: CGFloat(h * 0.3), length: CGFloat(w + 0.3))
                roof.materials = [color(look.roof, roughness: 0.4, metalness: 0.3)]
                let rn = SCNNode(geometry: roof); rn.position = SCNVector3(0, Float(h * 0.8), 0); rn.castsShadow = true
                root.addChildNode(rn)
                root.addChildNode(box(l * 0.5, 0.75, w * 0.35, 0.375, wood))
            } else {
                root.addChildNode(box(l, 0.1, 0.1, h * 0.8, wood, chamfer: 0))
                let slide = box(0.5, 0.05, w * 0.9, h * 0.3, color(UIColor(red: 0.9, green: 0.35, blue: 0.25, alpha: 1), roughness: 0.4))
                slide.eulerAngles.x = 0.6
                root.addChildNode(slide)
            }
        case "greenhouse":
            let glass = color(UIColor(red: 0.85, green: 0.95, blue: 0.95, alpha: 1), roughness: 0.05, metalness: 0.1)
            glass.transparency = 0.35
            root.addChildNode(box(l, h * 0.7, w, h * 0.35, glass, chamfer: 0))
            let top = SCNCylinder(radius: CGFloat(w / 2), height: CGFloat(l)); top.materials = [glass]
            let tn = SCNNode(geometry: top); tn.eulerAngles.z = .pi / 2; tn.position = SCNVector3(0, Float(h * 0.7), 0)
            root.addChildNode(tn)
        case "structure":
            let wallMat = color(UIColor(red: 0.62, green: 0.55, blue: 0.47, alpha: 1), roughness: 0.85)
            root.addChildNode(box(l, h * 0.72, w, h * 0.36, wallMat, chamfer: 0))
            let roof = SCNPyramid(width: CGFloat(l + 0.4), height: CGFloat(h * 0.28), length: CGFloat(w + 0.4))
            roof.materials = [color(look.roof, roughness: 0.4, metalness: 0.3)]
            let rn = SCNNode(geometry: roof); rn.position = SCNVector3(0, Float(h * 0.72), 0); rn.castsShadow = true
            root.addChildNode(rn)
        default:
            root.addChildNode(box(l, h, w, h / 2, color(UIColor(white: 0.6, alpha: 1), roughness: 0.8)))
        }
        return root
    }

    // MARK: Ракурс для фото

    /// Точки дома: углы стен у земли и под карнизом, скаты и фронтоны крыши (в координатах сцены).
    private var housePoints: [SIMD3<Double>] {
        var points: [P3] = twin.polygon.flatMap { [P3(x: $0.x, y: 0, z: $0.z), P3(x: $0.x, y: twin.eave, z: $0.z)] }
        points += twin.facets.flatMap(\.points)
        points += twin.gables.flatMap { $0 }
        return points.map { p in
            let w = houseNode.convertPosition(v3(p), to: nil)
            return SIMD3<Double>(Double(w.x), Double(w.y), Double(w.z))
        }
    }

    /// Ракурс архитектурного фотографа: дом точно по центру кадра 4 : 3, горизонт ровный, дом занимает `fill`
    /// ширины или высоты кадра. `angle` — с какой стороны (радианы вокруг дома), `elevation` — насколько сверху.
    func frameHouse(_ node: SCNNode, angle: Double, elevation: Double = 0.3, fill: Double = 0.62, aspect: Double = 4.0 / 3.0) {
        let points = housePoints
        guard let first = points.first else { return }
        let lo: SIMD3<Double> = points.reduce(first) { simd_min($0, $1) }
        let hi: SIMD3<Double> = points.reduce(first) { simd_max($0, $1) }
        let center: SIMD3<Double> = (lo + hi) / 2
        let vfov: Double = Double(node.camera?.fieldOfView ?? 48) * .pi / 180
        let tanV: Double = tan(vfov / 2)
        let tanH: Double = tanV * aspect
        let flat: Double = cos(elevation)
        let back = SIMD3<Double>(flat * cos(angle), sin(elevation), flat * sin(angle))
        var distance: Double = max(6, simd_length(hi - lo)) * 1.6
        var target = center
        // Подгонка по проекции точек дома: прицел — в середину проекции, расстояние — под нужный размер.
        for _ in 0..<4 {
            let eye = center + back * distance
            let forward = simd_normalize(target - eye)
            let right = simd_normalize(simd_cross(forward, SIMD3<Double>(0, 1, 0)))
            let up = simd_cross(right, forward)
            var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
            var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
            for point in points {
                let v = point - eye
                let z = simd_dot(v, forward)
                guard z > 0.1 else { continue }
                let x: Double = simd_dot(v, right) / z
            let y: Double = simd_dot(v, up) / z
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
            guard maxX > minX, maxY > minY else { break }
            let depth: Double = simd_length(target - eye)
            let shiftX: Double = (minX + maxX) / 2 * depth
            let shiftY: Double = (minY + maxY) / 2 * depth
            target += right * shiftX
            target += up * shiftY
            let growX: Double = (maxX - minX) / 2 / (tanH * fill)
            let growY: Double = (maxY - minY) / 2 / (tanV * fill)
            distance *= max(growX, growY, 0.2)
        }
        let eye = center + back * distance
        node.position = SCNVector3(Float(eye.x), Float(eye.y), Float(eye.z))
        node.aim(at: SCNVector3(Float(target.x), Float(target.y), Float(target.z)))
    }

    // MARK: Солнце

    /// Положение солнца на дату и время; ночью тени выключаются, остаётся рассеянный свет.
    @discardableResult func setSun(_ date: Date) -> (azimuth: Double, elevation: Double) {
        let pos = TwinSun.position(date: date, latitude: twin.latitude ?? 55.75, longitude: twin.longitude ?? 37.62)
        sun = pos
        let dir = TwinSun.vector(azimuth: pos.azimuth, elevation: max(2, pos.elevation))
        let distance = Float(max(30, twin.size * 4))
        sunNode.position = SCNVector3(Float(dir.x) * distance, Float(dir.y) * distance, Float(dir.z) * distance)
        sunNode.look(at: SCNVector3(0, 0, 0))
        let day = pos.elevation > 0
        sunNode.light?.intensity = day ? CGFloat(400 + 900 * min(1, pos.elevation / 40)) : 0
        sunNode.light?.color = pos.elevation < 12 ? UIColor(red: 1, green: 0.82, blue: 0.62, alpha: 1) : UIColor.white
        ambient.light?.intensity = day ? 520 : 220
        return pos
    }

    // MARK: Дом

    private func material(_ image: UIImage, tile: CGSize, roughness: Double, metalness: Double = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = image
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(1 / tile.width), Float(1 / tile.height), 1)
        m.roughness.contents = roughness
        m.metalness.contents = metalness
        m.isDoubleSided = true
        return m
    }

    private func color(_ c: UIColor, roughness: Double = 0.6, metalness: Double = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = c
        m.roughness.contents = roughness
        m.metalness.contents = metalness
        m.isDoubleSided = true
        return m
    }

    private func v3(_ p: P3) -> SCNVector3 { SCNVector3(Float(p.x), Float(p.y), Float(p.z)) }

    /// Выпуклый многоугольник с UV в метрах (u, v — направления узора).
    private func polygon(_ pts: [P3], u: P3, v: P3, material: SCNMaterial) -> SCNNode {
        let n = (pts[1] - pts[0]).cross(pts[2] - pts[0]).unit
        let o = pts[0]
        let vertices = pts.map(v3)
        let normals = Array(repeating: v3(n), count: pts.count)
        let uvs = pts.map { CGPoint(x: ($0 - o).dot(u), y: ($0 - o).dot(v)) }
        var indices: [Int32] = []
        for i in 1..<(pts.count - 1) { indices += [0, Int32(i), Int32(i + 1)] }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals), SCNGeometrySource(textureCoordinates: uvs)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.castsShadow = true
        return node
    }

    /// Труба/брус между двумя точками.
    private func bar(_ a: P3, _ b: P3, radius: Double, material: SCNMaterial) -> SCNNode {
        let length = (b - a).length
        let cylinder = SCNCylinder(radius: CGFloat(radius), height: CGFloat(length))
        cylinder.materials = [material]
        let node = SCNNode(geometry: cylinder)
        node.position = v3((a + b) * 0.5)
        let dir = (b - a).unit
        // Цилиндр по оси y → поворачиваем к направлению отрезка.
        let up = simd_float3(0, 1, 0), d = simd_float3(Float(dir.x), Float(dir.y), Float(dir.z))
        node.simdOrientation = simd_quatf(from: up, to: d)
        return node
    }

    /// Крыша скрыта (слой «Потолок и крыша» в студии): видно стены и планировку сверху.
    private(set) var roofHidden = false

    /// Показать или спрятать скаты и конёк. Узлы крыши помечены именем "roof".
    func setRoofHidden(_ hidden: Bool) {
        roofHidden = hidden
        houseNode.enumerateChildNodes { node, _ in
            if node.name == "roof" { node.isHidden = hidden }
        }
    }

    private func buildHouse() {
        houseNode.childNodes.forEach { $0.removeFromParentNode() }
        let (wallImage, wallTile) = TwinTextures.facade(look.facade, look.wall)
        let wallMaterial = material(wallImage, tile: wallTile, roughness: look.facade == .siding ? 0.55 : 0.85)
        let (roofImage, roofTile) = TwinTextures.roof(look.covering, look.roof)
        let roofMaterial = material(roofImage, tile: roofTile, roughness: look.covering == .softroof ? 0.9 : 0.4, metalness: look.covering == .softroof ? 0 : 0.35)
        let up = P3(x: 0, y: 1, z: 0)
        // Стены.
        for w in twin.walls {
            let a0 = P3(x: w.a.x, y: 0, z: w.a.z), b0 = P3(x: w.b.x, y: 0, z: w.b.z)
            let dir = P3(x: w.direction.x, y: 0, z: w.direction.z)
            houseNode.addChildNode(polygon([a0, b0, P3(x: w.b.x, y: w.height, z: w.b.z), P3(x: w.a.x, y: w.height, z: w.a.z)], u: dir, v: up, material: wallMaterial))
        }
        // Фронтоны.
        for g in twin.gables where g.count == 3 {
            houseNode.addChildNode(polygon(g, u: (g[1] - g[0]).unit, v: up, material: wallMaterial))
        }
        // Цоколь — тёмная полоса 0,5 м.
        let plinth = color(UIColor(white: 0.36, alpha: 1), roughness: 0.9)
        for w in twin.walls {
            let o = P3(x: w.outward.x, y: 0, z: w.outward.z) * 0.015
            let a0 = P3(x: w.a.x, y: 0, z: w.a.z) + o, b0 = P3(x: w.b.x, y: 0, z: w.b.z) + o
            houseNode.addChildNode(polygon([a0, b0, b0 + up * 0.5, a0 + up * 0.5], u: P3(x: w.direction.x, y: 0, z: w.direction.z), v: up, material: plinth))
        }
        // Скаты.
        for f in twin.facets {
            var u = f.normal.cross(up)
            if u.length < 1e-6 { u = P3(x: 1, y: 0, z: 0) }
            u = u.unit
            var v = u.cross(f.normal).unit
            if v.y < 0 { v = v * -1 }
            let facet = polygon(f.points, u: u, v: v, material: roofMaterial)
            facet.name = "roof"
            facet.isHidden = roofHidden
            houseNode.addChildNode(facet)
        }
        // Конёк, желоба и водосточные трубы.
        let metal = color(look.roof, roughness: 0.35, metalness: 0.5)
        let gutterMetal = color(UIColor(white: 0.85, alpha: 1), roughness: 0.3, metalness: 0.6)
        let tops = twin.facets.flatMap(\.points).filter { $0.y > twin.ridge - 0.02 }
        if let a = tops.min(by: { $0.x + $0.z < $1.x + $1.z }), let b = tops.max(by: { $0.x + $0.z < $1.x + $1.z }), (b - a).length > 0.3, twin.roofKind == .gable {
            let ridgeBar = bar(a + up * 0.05, b + up * 0.05, radius: 0.09, material: metal)
            ridgeBar.name = "roof"
            ridgeBar.isHidden = roofHidden
            houseNode.addChildNode(ridgeBar)
        }
        var pipes: [P3] = []
        if twin.pitchDeg >= 5 {
            for f in twin.facets {
                let low = f.points.sorted { $0.y < $1.y }.prefix(2)
                guard low.count == 2, abs(low[low.startIndex].y - low[low.startIndex + 1].y) < 0.02 else { continue }
                let a = low[low.startIndex] - up * 0.08, b = low[low.startIndex + 1] - up * 0.08
                guard (b - a).length > 1.5 else { continue }
                houseNode.addChildNode(bar(a, b, radius: 0.06, material: gutterMetal))
                for end in [a, b] where !pipes.contains(where: { ($0 - end).length < 1.5 }) { pipes.append(end) }
            }
        }
        for p in pipes {
            // Труба — у угла дома, внутрь от края свеса.
            let inward = P3(x: -p.x, y: 0, z: -p.z).unit * min(0.35, twin.overhangEave * 0.7)
            let top = p + inward
            houseNode.addChildNode(bar(P3(x: top.x, y: 0.15, z: top.z), top, radius: 0.045, material: gutterMetal))
        }
        // Окна и двери на своих местах.
        let frame = color(look.frame, roughness: 0.5)
        let glass = color(UIColor(red: 0.18, green: 0.25, blue: 0.32, alpha: 1), roughness: 0.08, metalness: 0.6)
        let door = color(UIColor(red: 0.36, green: 0.24, blue: 0.16, alpha: 1), roughness: 0.6)
        let garage = color(UIColor(white: 0.78, alpha: 1), roughness: 0.5)
        for o in twin.openings where twin.walls.indices.contains(o.wall) {
            let w = twin.walls[o.wall]
            let base = w.a + w.direction * o.along
            let out = w.outward
            let node = SCNNode()
            let x = simd_float3(Float(-w.direction.x), 0, Float(-w.direction.z)), y = simd_float3(0, 1, 0), z = simd_float3(Float(out.x), 0, Float(out.z))
            let pos = simd_float3(Float(base.x + out.x * 0.02), Float(o.bottom + o.height / 2), Float(base.z + out.z * 0.02))
            node.simdTransform = simd_float4x4(columns: (simd_float4(x, 0), simd_float4(y, 0), simd_float4(z, 0), simd_float4(pos, 1)))
            let box = SCNBox(width: CGFloat(o.width), height: CGFloat(o.height), length: 0.06, chamferRadius: 0.01)
            box.materials = [o.isDoor ? (o.kind == "garage_door" ? garage : door) : frame]
            node.addChildNode(SCNNode(geometry: box))
            if !o.isDoor {
                let pane = SCNPlane(width: CGFloat(max(0.1, o.width - 0.14)), height: CGFloat(max(0.1, o.height - 0.14)))
                pane.materials = [glass]
                let paneNode = SCNNode(geometry: pane)
                paneNode.position = SCNVector3(0, 0, 0.032)
                node.addChildNode(paneNode)
                // Импост по центру у широких окон.
                if o.width > 1.0 {
                    let mullion = SCNBox(width: 0.05, height: CGFloat(o.height - 0.1), length: 0.07, chamferRadius: 0)
                    mullion.materials = [frame]
                    node.addChildNode(SCNNode(geometry: mullion))
                }
            }
            houseNode.addChildNode(node)
        }
    }

    private func buildPanels() {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = TwinTextures.panel
        m.roughness.contents = 0.15
        m.metalness.contents = 0.4
        m.isDoubleSided = true
        for p in SolarPlanner.plan(twin).placements {
            let c = p.corners
            let u = (c[1] - c[0]), v = (c[3] - c[0])
            let node = polygon(c, u: u.unit * (1 / max(0.01, u.length)), v: v.unit * (1 / max(0.01, v.length)), material: m)
            panelsNode.addChildNode(node)
        }
    }

    /// Стрелка на север (−z) — рядом с домом на земле.
    private func northArrow() -> SCNNode {
        let s = max(1.8, twin.size * 0.11)
        let x = -twin.size * 0.45, z = twin.size * 0.45
        let pts = [P3(x: x, y: 0.03, z: z - s), P3(x: x + s * 0.35, y: 0.03, z: z), P3(x: x - s * 0.35, y: 0.03, z: z)]
        let node = polygon(pts, u: P3(x: 1, y: 0, z: 0), v: P3(x: 0, y: 0, z: 1), material: color(UIColor(red: 0.85, green: 0.2, blue: 0.18, alpha: 1)))
        node.castsShadow = false
        let text = SCNText(string: AppLanguage.isRussian ? "С" : "N", extrusionDepth: 0.02)
        text.font = UIFont.systemFont(ofSize: 1, weight: .bold)
        text.materials = [color(UIColor(red: 0.85, green: 0.2, blue: 0.18, alpha: 1))]
        let label = SCNNode(geometry: text)
        label.scale = SCNVector3(Float(s * 0.6), Float(s * 0.6), Float(s * 0.6))
        label.eulerAngles.x = -.pi / 2
        label.position = SCNVector3(Float(x - s * 0.18), 0.03, Float(z - s * 1.15))
        node.addChildNode(label)
        return node
    }

    // MARK: AR

    /// Модель дома в натуральную величину для Blender, Unity, Sketchfab (GLB).
    func glb() -> URL? {
        let export = SCNScene()
        export.rootNode.addChildNode(houseNode.clone())
        if showPanels { export.rootNode.addChildNode(panelsNode.clone()) }
        return try? GLBExport.export(scene: export, name: "Дом".tr)
    }

    /// Модель для AR Quick Look: «на столе» (1:50) или в натуральную величину.
    func usdz(scale: Float) -> URL? {
        let export = SCNScene()
        let root = SCNNode()
        root.addChildNode(houseNode.clone())
        if showPanels { root.addChildNode(panelsNode.clone()) }
        root.scale = SCNVector3(scale, scale, scale)
        export.rootNode.addChildNode(root)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(scale < 0.5 ? "Дом на столе.usdz" : "Дом 1:1.usdz")
        try? FileManager.default.removeItem(at: url)
        return export.write(to: url, options: nil, delegate: nil, progressHandler: nil) ? url : nil
    }
}

struct TwinSceneView: UIViewRepresentable {
    @ObservedObject var controller: TwinSceneController

    final class Coordinator: NSObject {
        let controller: TwinSceneController
        weak var panRecognizer: UIPanGestureRecognizer?
        init(_ controller: TwinSceneController) { self.controller = controller }
        /// Ведём пальцем — выбранный предмет едет по земле (рельеф или ровная земля).
        @MainActor @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view = g.view as? SCNView, let id = controller.movingObject else { return }
            let hits = view.hitTest(g.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true])
            guard let hit = hits.first(where: { $0.node.name == "terrain" || $0.node.name == "floor" }) else { return }
            controller.move(id, to: P2(x: Double(hit.worldCoordinates.x), z: Double(hit.worldCoordinates.z)))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(controller) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.isEnabled = false
        view.addGestureRecognizer(pan)
        context.coordinator.panRecognizer = pan
        view.scene = controller.scene
        view.pointOfView = controller.cameraNode
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        let twinController = controller
        let rig = twinController.cameraRig
        rig.keepOutside = true
        rig.pitchRange = 2...85
        rig.framingLift = 0
        rig.modelBox = { [weak twinController] in twinController?.cameraBox }
        rig.pivotHint = { [weak twinController] in twinController.map { SCNVector3(0, Float($0.twin.eave * 0.6), 0) } }
        rig.install(on: view, camera: twinController.cameraNode)
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) {
        // Пока двигаем предмет — камера стоит, палец двигает предмет.
        controller.cameraRig.isEnabled = controller.movingObject == nil
        context.coordinator.panRecognizer?.isEnabled = controller.movingObject != nil
    }
}


extension SCNNode {
    /// Навести на точку без завала горизонта: «верх» — всегда вертикаль сцены.
    /// (`look(at:)` без `up` берёт нынешний «верх» узла, и при смене ракурса горизонт заваливается.)
    func aim(at target: SCNVector3) {
        look(at: target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
    }
}
