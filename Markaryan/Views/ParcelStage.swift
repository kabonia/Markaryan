import SwiftUI
import SceneKit
import UIKit

// MARK: - «Участок» в объёме: постройки двигают пальцем, видно тень в любой час и где больше солнца
//
// Сцена собирается из того же плана, что и чертёж (Core/Parcel.swift): x — восток, −z — север. Модели условные — вид постройки
// узнаётся, размеры и место настоящие. Солнце и часы света считает Core/ParcelSun.swift.

enum ParcelMode: String, CaseIterable, Hashable {
    case move, shade, sun
    /// Русский ключ.
    var title: String {
        switch self {
        case .move: return "Двигать"
        case .shade: return "Тень"
        case .sun: return "Солнце"
        }
    }
}

/// Геометрия одним телом: сотня штакетин или стены дома — одна отрисовка.
struct StageMesh {
    private var vertices: [SCNVector3] = []
    private var normals: [SCNVector3] = []
    private var marks: [CGPoint] = []
    private var indices: [Int32] = []

    /// Плоский многоугольник; `out` — куда смотрит лицо. Узор кладётся в метрах вдоль первой стороны.
    mutating func face(_ points: [SIMD3<Float>], out: SIMD3<Float>) {
        guard points.count >= 3 else { return }
        var points = points
        var normal = simd_cross(points[1] - points[0], points[2] - points[0])
        guard simd_length(normal) > 1e-7 else { return }
        normal = simd_normalize(normal)
        if simd_dot(normal, out) < 0 { points.reverse(); normal = -normal }
        let along = simd_normalize(points[1] - points[0]), across = simd_cross(normal, along)
        let first = Int32(vertices.count)
        for point in points {
            vertices.append(SCNVector3(point.x, point.y, point.z))
            normals.append(SCNVector3(normal.x, normal.y, normal.z))
            let d = point - points[0]
            marks.append(CGPoint(x: Double(simd_dot(d, along)), y: Double(simd_dot(d, across))))
        }
        for i in 1..<(points.count - 1) { indices += [first, first + Int32(i), first + Int32(i + 1)] }
    }

    /// Ящик: середина низа, размеры по осям, поворот вокруг вертикали (радианы).
    mutating func box(_ x: Double, _ y: Double, _ z: Double, _ width: Double, _ height: Double, _ depth: Double, turn: Double = 0) {
        let c = Float(cos(turn)), s = Float(sin(turn)), w = Float(width / 2), d = Float(depth / 2)
        func corner(_ a: Float, _ b: Float, _ up: Double) -> SIMD3<Float> {
            SIMD3(Float(x) + a * w * c + b * d * s, Float(y + up), Float(z) - a * w * s + b * d * c)
        }
        let low = [corner(-1, -1, 0), corner(1, -1, 0), corner(1, 1, 0), corner(-1, 1, 0)]
        let high = [corner(-1, -1, height), corner(1, -1, height), corner(1, 1, height), corner(-1, 1, height)]
        let middle = SIMD3(Float(x), Float(y), Float(z))
        for i in 0..<4 {
            let next = (i + 1) % 4
            face([low[i], low[next], high[next], high[i]], out: (low[i] + low[next]) / 2 - middle)
        }
        face(high, out: SIMD3(0, 1, 0))
    }

    func node(_ material: SCNMaterial) -> SCNNode {
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals), SCNGeometrySource(textureCoordinates: marks)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.castsShadow = true
        return node
    }
}

/// Модели построек: стены, крыша, приметы своего вида. Середина низа — в нуле, ширина — по x, длина — по z.
@MainActor enum ParcelModels {
    private static func paint(_ hex: UInt32, _ roughness: Double = 0.85, metal: Double = 0, alpha: Double = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
        m.roughness.contents = roughness
        m.metalness.contents = metal
        m.transparency = alpha
        m.isDoubleSided = true
        if alpha < 1 { m.writesToDepthBuffer = false }
        return m
    }

    private static func pattern(_ image: (UIImage, CGSize), _ roughness: Double, metal: Double = 0) -> SCNMaterial {
        let m = paint(0xFFFFFF, roughness, metal: metal)
        m.diffuse.contents = image.0
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(1 / image.1.width), Float(1 / image.1.height), 1)
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        return m
    }

    private static let wood = UIColor(red: 0.72, green: 0.52, blue: 0.31, alpha: 1)
    private static let graphite = UIColor(red: 0.29, green: 0.31, blue: 0.34, alpha: 1)
    static let grass = pattern((TwinTextures.terrain(), CGSize(width: 5, height: 5)), 1)
    static let soil = paint(0x4B3A2C, 1)
    static let picket = paint(0x6B5341, 0.95)
    static let paving = paint(0xB9B2A4, 1)
    static let flag = paint(0xFFC400, 0.6)
    private static let plaster = pattern(TwinTextures.facade(.plaster, UIColor(red: 0.93, green: 0.90, blue: 0.85, alpha: 1)), 0.9)
    private static let boards = pattern(TwinTextures.facade(.siding, wood), 0.85)
    private static let metalRoof = pattern(TwinTextures.roof(.seam, graphite), 0.55, metal: 0.15)
    private static let dark = paint(0x33363B, 0.7)
    private static let glass = paint(0x2F3A44, 0.15, metal: 0.35)
    private static let concrete = paint(0xA9A69E, 0.95)
    private static let brick = paint(0x8F4A34, 0.95)
    private static let water = paint(0x4FA5C6, 0.08, metal: 0.1)
    private static let film = paint(0xDFEEE6, 0.2, alpha: 0.4)
    private static let rib = paint(0xE8ECEE, 0.4, metal: 0.4)
    private static let green = paint(0x4B6B33, 1)
    private static let sand = paint(0xD9C08C, 1)
    private static let bark = paint(0x6D5138, 1)
    private static let leaves = [paint(0x55753C, 1), paint(0x64863F, 1), paint(0x4A6936, 1)]

    static func node(_ building: ParcelBuilding) -> SCNNode {
        let root = SCNNode()
        let body = SCNNode()
        root.addChildNode(body)
        // Конёк — вдоль длинной стороны: модель строим «лёжа» и при нужде поворачиваем.
        let turned = building.length > building.width
        let long = max(building.width, building.length), short = min(building.width, building.length)
        if turned { body.eulerAngles.y = .pi / 2 }
        switch building.kind {
        case .house:
            if let shape = building.shape, shape.count >= 3 {
                body.eulerAngles.y = 0
                contour(body, shape.map(\.v))
            } else { house(body, long, short) }
        case .bathhouse: cabin(body, long, short, walls: boards, height: 2.3, chimney: true)
        case .garage: garage(body, long, short)
        case .outbuilding: cabin(body, long, short, walls: boards, height: 2, chimney: false)
        case .animals: cabin(body, long, short, walls: plaster, height: 1.7, chimney: false)
        case .toilet: cabin(body, long, short, walls: boards, height: 2, chimney: false)
        case .greenhouse: greenhouse(body, long, short)
        case .septic:
            add(body, concrete) { $0.box(0, 0, 0, long, 0.12, short) }
            body.addChildNode(round(0.42, 0.24, y: 0.2, paint(0x3F6B46)))
        case .well:
            body.addChildNode(round(min(short, 1.2) * 0.42, 0.9, y: 0.45, paint(0x8FB0CF)))
            let cap = SCNPyramid(width: 1.2, height: 0.5, length: 1.2)
            cap.materials = [metalRoof]
            let node = SCNNode(geometry: cap)
            node.position.y = 1.4
            node.castsShadow = true
            body.addChildNode(node)
            add(body, bark) { $0.box(-0.42, 0, 0, 0.08, 1.45, 0.08); $0.box(0.42, 0, 0, 0.08, 1.45, 0.08) }
        case .gazebo:
            posts(body, long, short, 2.2)
            add(body, boards) { $0.box(0, 0, 0, long, 0.16, short) }
            let roof = SCNPyramid(width: long + 0.5, height: 1, length: short + 0.5)
            roof.materials = [metalRoof]
            let node = SCNNode(geometry: roof)
            node.position.y = 2.2
            node.castsShadow = true
            body.addChildNode(node)
            add(body, boards) { $0.box(0, 0.16, 0, long * 0.42, 0.72, short * 0.26) }
        case .carport:
            posts(body, long, short, 2.4)
            add(body, dark) { $0.box(0, 2.4, 0, long + 0.3, 0.14, short + 0.3) }
            add(body, paving) { $0.box(0, 0, 0, long, 0.05, short) }
        case .pool:
            add(body, concrete) { $0.box(0, 0, 0, long + 0.5, 0.1, short + 0.5) }
            add(body, water) { $0.box(0, 0.02, 0, long, 0.12, short) }
        case .playground:
            add(body, sand) { $0.box(0, 0, 0, long, 0.08, short) }
            add(body, boards) { mesh in
                for x in [-long * 0.3, long * 0.3] { for z in [-short * 0.18, short * 0.18] { mesh.box(x, 0, z, 0.1, 2.1, 0.1) } }
                mesh.box(0, 2.05, 0, long * 0.66, 0.1, 0.1)
            }
            add(body, flag) { $0.box(-long * 0.12, 0.45, 0, 0.5, 0.06, 0.24); $0.box(long * 0.12, 0.45, 0, 0.5, 0.06, 0.24) }
            add(body, dark) { mesh in
                for x in [-long * 0.12 - 0.22, -long * 0.12 + 0.22, long * 0.12 - 0.22, long * 0.12 + 0.22] { mesh.box(x, 0.5, 0, 0.025, 1.55, 0.025) }
            }
        case .compost:
            add(body, boards) { mesh in
                for z in [-short / 2, short / 2] { mesh.box(0, 0, z, long, 0.9, 0.06) }
                for x in [-long / 2, long / 2] { mesh.box(x, 0, 0, 0.06, 0.9, short) }
            }
            add(body, soil) { $0.box(0, 0, 0, long - 0.1, 0.66, short - 0.1) }
        case .tree: tree(body, long, short)
        }
        return root
    }

    private static func add(_ to: SCNNode, _ material: SCNMaterial, _ build: (inout StageMesh) -> Void) {
        var mesh = StageMesh()
        build(&mesh)
        to.addChildNode(mesh.node(material))
    }

    private static func round(_ radius: Double, _ height: Double, y: Double, _ material: SCNMaterial) -> SCNNode {
        let cylinder = SCNCylinder(radius: radius, height: height)
        cylinder.materials = [material]
        let node = SCNNode(geometry: cylinder)
        node.position.y = Float(y)
        node.castsShadow = true
        return node
    }

    private static func posts(_ body: SCNNode, _ long: Double, _ short: Double, _ height: Double) {
        add(body, boards) { mesh in
            for x in [-long / 2 + 0.1, long / 2 - 0.1] { for z in [-short / 2 + 0.1, short / 2 - 0.1] { mesh.box(x, 0, z, 0.14, height, 0.14) } }
        }
    }

    /// Двускатная крыша со свесом и фронтоны под ней.
    private static func gable(_ body: SCNNode, _ long: Double, _ short: Double, base: Double, rise: Double, over: Double, walls: SCNMaterial) {
        let l = Float(long / 2), s = Float(short / 2), b = Float(base), r = Float(rise), o = Float(over)
        let slope = r / s, low = b - o * slope, thick: Float = 0.2
        add(body, walls) { mesh in
            for x in [-l, l] { mesh.face([SIMD3(x, b, -s), SIMD3(x, b, s), SIMD3(x, b + r, 0)], out: SIMD3(x, 0, 0)) }
        }
        add(body, metalRoof) { mesh in
            for side in [Float(-1), 1] {
                let eave = side * (s + o), out = SIMD3<Float>(0, 1, side * slope)
                mesh.face([SIMD3(l + o, b + r + thick, 0), SIMD3(-l - o, b + r + thick, 0), SIMD3(-l - o, low + thick, eave), SIMD3(l + o, low + thick, eave)], out: out)
                mesh.face([SIMD3(l + o, b + r, 0), SIMD3(-l - o, b + r, 0), SIMD3(-l - o, low, eave), SIMD3(l + o, low, eave)], out: -out)
                mesh.face([SIMD3(-l - o, low, eave), SIMD3(l + o, low, eave), SIMD3(l + o, low + thick, eave), SIMD3(-l - o, low + thick, eave)], out: SIMD3(0, 0, side))
                for x in [-l - o, l + o] {
                    mesh.face([SIMD3(x, low, eave), SIMD3(x, low + thick, eave), SIMD3(x, b + r + thick, 0), SIMD3(x, b + r, 0)], out: SIMD3(x, 0, 0))
                }
            }
        }
    }

    /// Окно: рама и стекло на стене; `z` — со стороны длинной стены, `x` — торца.
    private static func windows(_ body: SCNNode, _ at: [(x: Double, z: Double, facing: Double)], y: Double, width: Double, height: Double) {
        add(body, dark) { mesh in for w in at { mesh.box(w.x, y - 0.08, w.z, width + 0.16, height + 0.16, 0.1, turn: w.facing) } }
        add(body, glass) { mesh in for w in at { mesh.box(w.x, y, w.z, width, height, 0.16, turn: w.facing) } }
    }

    private static func house(_ body: SCNNode, _ long: Double, _ short: Double) {
        let wall = 2.9, plinth = 0.4, rise = min(3.6, max(1.6, short * 0.4)), base = plinth + wall
        add(body, concrete) { $0.box(0, 0, 0, long + 0.24, plinth, short + 0.24) }
        add(body, plaster) { $0.box(0, plinth, 0, long, wall, short) }
        gable(body, long, short, base: base, rise: rise, over: 0.5, walls: boards)
        // Окна через равные промежутки; посередине главного фасада — дверь с крыльцом.
        let count = max(1, Int(((long / 2 - 1.2) / 2.6).rounded(.down)))
        var spots: [(x: Double, z: Double, facing: Double)] = []
        for i in 0..<count {
            let x = 1.2 + (long / 2 - 1.2) * (Double(i) + 0.5) / Double(count)
            for side in [-1.0, 1.0] { spots.append((side * x, short / 2, 0)); spots.append((side * x, -short / 2, 0)) }
        }
        for z in short > 5 ? [-short / 4, short / 4] : [0] { spots.append((long / 2, z, .pi / 2)); spots.append((-long / 2, z, .pi / 2)) }
        windows(body, spots, y: 1.35, width: 1.3, height: 1.4)
        if rise > 2.2 { windows(body, [(long / 2, 0, .pi / 2), (-long / 2, 0, .pi / 2)], y: base + rise * 0.22, width: 1, height: 1.1) }
        add(body, boards) { $0.box(0, plinth, short / 2 + 0.02, 1.9, wall - 0.05, 0.08) }
        add(body, dark) { $0.box(0, plinth, short / 2 + 0.05, 1, 2.1, 0.12); $0.box(0, base - 0.5, short / 2 + 0.6, 2, 0.08, 1.2) }
        add(body, concrete) { $0.box(0, 0, short / 2 + 0.75, 2.2, plinth - 0.05, 1.3) }
        add(body, brick) { $0.box(long * 0.24, base + rise * 0.3, -short * 0.14, 0.6, rise * 0.95, 0.6) }
    }

    /// Снятый дом: стены по настоящему контуру и ровная крыша — скаты на участке не меряли.
    private static func contour(_ body: SCNNode, _ points: [SIMD2<Double>]) {
        func at(_ p: SIMD2<Double>, _ y: Double) -> SIMD3<Float> { SIMD3(Float(p.x), Float(y), Float(-p.y)) }
        let middle = GeoMath.middle(points)
        func ring(_ mesh: inout StageMesh, _ points: [SIMD2<Double>], _ low: Double, _ high: Double) {
            for i in points.indices {
                let a = points[i], b = points[(i + 1) % points.count]
                let out = ParcelDrawing.outward(a, b, ccw: GeoMath.signedArea(points) > 0)
                mesh.face([at(a, low), at(b, low), at(b, high), at(a, high)], out: SIMD3(Float(out.x), 0, Float(-out.y)))
            }
            for t in RoomTriangles.ears(points) { mesh.face([at(points[t.x], high), at(points[t.y], high), at(points[t.z], high)], out: SIMD3(0, 1, 0)) }
        }
        add(body, concrete) { ring(&$0, points.map { middle + ($0 - middle) * 1.015 }, 0, 0.4) }
        add(body, plaster) { ring(&$0, points, 0.4, 5.4) }
        add(body, metalRoof) { ring(&$0, points.map { middle + ($0 - middle) * 1.06 }, 5.4, 5.7) }
        var spots: [(x: Double, z: Double, facing: Double)] = []
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count], long = GeoMath.length(a, b)
            let count = Int((long / 3.2).rounded(.down))
            guard count > 0 else { continue }
            for k in 0..<count {
                let p = a + (b - a) * ((Double(k) + 0.5) / Double(count))
                spots.append((p.x, -p.y, atan2(b.y - a.y, b.x - a.x)))
            }
        }
        for y in [1.3, 3.9] { windows(body, spots, y: y, width: 1.2, height: 1.2) }
    }

    private static func cabin(_ body: SCNNode, _ long: Double, _ short: Double, walls: SCNMaterial, height: Double, chimney: Bool) {
        let rise = min(1.8, max(0.5, short * 0.36))
        add(body, walls) { $0.box(0, 0, 0, long, height, short) }
        gable(body, long, short, base: height, rise: rise, over: min(0.35, short * 0.15), walls: walls)
        add(body, dark) { $0.box(long * 0.12, 0, short / 2 + 0.02, min(0.9, long * 0.5), height * 0.86, 0.08) }
        if chimney { add(body, brick) { $0.box(-long * 0.26, height + rise * 0.3, 0, 0.45, rise * 0.7 + 0.6, 0.45) } }
    }

    private static func garage(_ body: SCNNode, _ long: Double, _ short: Double) {
        add(body, plaster) { $0.box(0, 0, 0, long, 2.7, short) }
        add(body, dark) { $0.box(0, 2.7, 0, long + 0.4, 0.22, short + 0.4) }
        // Ворота — на торце: машина заезжает вдоль.
        add(body, paint(0x5C6067, 0.5)) { $0.box(long / 2 + 0.02, 0, 0, min(2.8, short * 0.76), 2.2, 0.08, turn: .pi / 2) }
    }

    private static func greenhouse(_ body: SCNNode, _ long: Double, _ short: Double) {
        let radius = short / 2, base = 0.5, l = Float(long / 2), parts = 14
        func arc(_ i: Int, _ r: Double) -> (y: Float, z: Float) {
            let a = Double(i) / Double(parts) * .pi
            return (Float(base + sin(a) * r), Float(cos(a) * r))
        }
        add(body, green) { mesh in for z in [-short * 0.27, short * 0.27] { mesh.box(0, 0, z, long - 0.5, 0.3, short * 0.28) } }
        add(body, rib) { mesh in
            let hoops = max(2, Int(long.rounded()))
            for h in 0...hoops {
                let x = -long / 2 + long * Double(h) / Double(hoops)
                for i in 0..<parts {
                    let a = arc(i, radius + 0.02), b = arc(i + 1, radius + 0.02)
                    mesh.face([SIMD3(Float(x) - 0.03, a.y, a.z), SIMD3(Float(x) + 0.03, a.y, a.z), SIMD3(Float(x) + 0.03, b.y, b.z), SIMD3(Float(x) - 0.03, b.y, b.z)],
                              out: SIMD3(0, a.y + b.y, a.z + b.z))
                }
                for z in [-radius, radius] { mesh.box(x, 0, z, 0.06, base, 0.06) }
            }
        }
        var shell = StageMesh()
        for i in 0..<parts {
            let a = arc(i, radius), b = arc(i + 1, radius)
            shell.face([SIMD3(-l, a.y, a.z), SIMD3(l, a.y, a.z), SIMD3(l, b.y, b.z), SIMD3(-l, b.y, b.z)], out: SIMD3(0, a.y + b.y, a.z + b.z))
        }
        for z in [Float(-radius), Float(radius)] { shell.face([SIMD3(-l, 0, z), SIMD3(l, 0, z), SIMD3(l, Float(base), z), SIMD3(-l, Float(base), z)], out: SIMD3(0, 0, z)) }
        let node = shell.node(film)
        // Плёнка пропускает свет: тени от неё нет и в расчёте.
        node.castsShadow = false
        node.renderingOrder = 5
        body.addChildNode(node)
    }

    private static func tree(_ body: SCNNode, _ long: Double, _ short: Double) {
        let crown = max(0.5, (long + short) / 4), trunk = 1.4
        body.addChildNode(round(max(0.07, crown * 0.09), trunk + crown, y: (trunk + crown) / 2, bark))
        for i in 0..<7 {
            let a = Double(i) * 2.4, sphere = SCNSphere(radius: crown * (0.5 + 0.12 * Double(i % 3)))
            sphere.segmentCount = 14
            sphere.materials = [leaves[i % 3]]
            let node = SCNNode(geometry: sphere)
            node.position = SCNVector3(Float(cos(a) * crown * 0.42), Float(trunk + crown * (0.7 + 0.3 * Double(i % 4))), Float(sin(a) * crown * 0.42))
            node.castsShadow = true
            body.addChildNode(node)
        }
    }
}

/// Контур на треугольники — для земли и крыш.
enum RoomTriangles {
    static func ears(_ points: [SIMD2<Double>]) -> [SIMD3<Int>] { RoomModelGeometry.triangulate(points.map { SIMD2(Float($0.x), Float($0.y)) }) }
}

// MARK: - Сцена

@MainActor final class ParcelStageModel: ObservableObject {
    let scene = SCNScene()
    fileprivate let camera = SCNNode()
    fileprivate weak var view: SCNView?
    private let ground = SCNNode(), objects = SCNNode(), sun = SCNNode(), sky = SCNNode(), heat = SCNNode(), flag = SCNNode()
    private var nodes: [UUID: (building: ParcelBuilding, node: SCNNode)] = [:]
    private var border: ParcelPlan?
    private var size = CGSize.zero
    /// Откуда смотрит камера и её оси.
    private var eyes: (at: SIMD3<Float>, back: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>)?
    private var yaw = Float(0.5), pitch = Float(0.78), zoom = Float(1)

    /// Камера или постройки сдвинулись: подписи поверх пересчитывают место.
    @Published private(set) var turn = 0

    init() {
        let lens = SCNCamera()
        lens.fieldOfView = 30
        lens.projectionDirection = .vertical
        lens.zNear = 1
        lens.zFar = 2000
        lens.wantsHDR = false
        camera.camera = lens
        let light = SCNLight()
        light.type = .directional
        light.castsShadow = true
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.shadowSampleCount = 8
        light.shadowRadius = 2.5
        light.shadowColor = UIColor.black.withAlphaComponent(0.5)
        light.automaticallyAdjustsShadowProjection = true
        light.maximumShadowDistance = 400
        sun.light = light
        let soft = SCNLight()
        soft.type = .ambient
        soft.intensity = 560
        soft.color = UIColor(red: 0.92, green: 0.95, blue: 1, alpha: 1)
        sky.light = soft
        for node in [ground, objects, sun, sky, heat, flag, camera] { scene.rootNode.addChildNode(node) }
        heat.isHidden = true
        flag.isHidden = true
        flag.addChildNode(Self.flagNode())
    }

    /// Снимок участка для карточки: та же сцена без пальцев.
    static func picture(_ plan: ParcelPlan, size: CGSize) -> UIImage? {
        let model = ParcelStageModel()
        model.zoom = 1.35
        model.size = size
        model.show(plan, dragging: nil)
        model.light((215, 38))
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = model.scene
        renderer.pointOfView = model.camera
        return renderer.snapshot(atTime: 0, with: CGSize(width: size.width * 2, height: size.height * 2), antialiasingMode: .multisampling4X)
    }

    // MARK: План

    func show(_ plan: ParcelPlan, dragging: UUID?) {
        if border?.corners != plan.corners || border?.sides != plan.sides {
            border = plan
            buildGround(plan)
            aim()
        }
        let ids = Set(plan.buildings.map(\.id))
        for (id, old) in nodes where !ids.contains(id) { old.node.removeFromParentNode(); nodes[id] = nil }
        for building in plan.buildings {
            var entry = nodes[building.id]
            let same = entry.map { $0.building.kind == building.kind && $0.building.width == building.width && $0.building.length == building.length && $0.building.shape == building.shape } ?? false
            if !same {
                entry?.node.removeFromParentNode()
                let node = ParcelModels.node(building)
                node.name = building.id.uuidString
                place(node, building, lifted: false)
                objects.addChildNode(node)
                entry = (building, node)
            }
            guard let node = entry?.node else { continue }
            if entry?.building != building || dragging != nil {
                SCNTransaction.begin()
                SCNTransaction.animationDuration = dragging == building.id || UIAccessibility.isReduceMotionEnabled ? 0 : 0.35
                place(node, building, lifted: dragging == building.id)
                SCNTransaction.commit()
            }
            nodes[building.id] = (building, node)
        }
    }

    private func place(_ node: SCNNode, _ building: ParcelBuilding, lifted: Bool) {
        node.position = SCNVector3(Float(building.x), lifted ? 0.35 : 0, Float(-building.y))
        node.eulerAngles.y = Float(building.angle * .pi / 180)
    }

    private func buildGround(_ plan: ParcelPlan) {
        ground.childNodes.forEach { $0.removeFromParentNode() }
        let polygon = plan.polygon
        guard polygon.count >= 3 else { return }
        let ccw = GeoMath.signedArea(polygon) > 0
        func at(_ p: SIMD2<Double>, _ y: Float) -> SIMD3<Float> { SIMD3(Float(p.x), y, Float(-p.y)) }
        // Кромка на полметра шире забора — участок лежит как макет.
        let wide = polygon.indices.map { i -> SIMD2<Double> in
            let n = polygon.count
            let one = ParcelDrawing.outward(polygon[(i + n - 1) % n], polygon[i], ccw: ccw), two = ParcelDrawing.outward(polygon[i], polygon[(i + 1) % n], ccw: ccw)
            let sum = one + two, long = max(0.6, (sum * sum).sum())
            return polygon[i] + sum * (0.6 * 2 / long)
        }
        var lawn = StageMesh(), skirt = StageMesh()
        for t in RoomTriangles.ears(wide) {
            // Узор травы у всех треугольников общий: первая сторона — с запада на восток.
            let p = [wide[t.x], wide[t.y], wide[t.z]]
            lawn.face(p.map { at($0, 0) }, out: SIMD3(0, 1, 0))
        }
        for i in wide.indices {
            let a = wide[i], b = wide[(i + 1) % wide.count]
            let out = ParcelDrawing.outward(a, b, ccw: ccw)
            skirt.face([at(a, 0), at(b, 0), at(b, -1.1), at(a, -1.1)], out: SIMD3(Float(out.x), 0, Float(-out.y)))
        }
        let grass = lawn.node(ParcelModels.grass), earth = skirt.node(ParcelModels.soil)
        grass.castsShadow = false
        earth.castsShadow = false
        ground.addChildNode(grass)
        ground.addChildNode(earth)
        // Забор: штакетник; со стороны улицы или проезда — проезд посередине.
        var fence = StageMesh(), gate = StageMesh()
        let step = max(0.5, plan.perimeter / 500)
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count], long = GeoMath.length(a, b)
            guard long > 0.5 else { continue }
            let along = (b - a) / long, turn = atan2(along.y, along.x), out = ParcelDrawing.outward(a, b, ccw: ccw)
            let opens = plan.side(i) != .neighbor && long > 9
            var s = step / 2
            while s < long {
                if !opens || abs(s - long / 2) > 2 {
                    let p = a + along * s
                    fence.box(p.x, 0, -p.y, step * 0.72, 1.3, 0.05, turn: turn)
                }
                s += step
            }
            if opens {
                let p = a + along * (long / 2) + out * 0.3
                gate.box(p.x, 0, -p.y, 3.8, 0.04, 1.8, turn: turn)
            }
        }
        ground.addChildNode(fence.node(ParcelModels.picket))
        ground.addChildNode(gate.node(ParcelModels.paving))
    }

    private static func flagNode() -> SCNNode {
        let node = SCNNode()
        var pole = StageMesh(), cloth = StageMesh()
        pole.box(0, 0, 0, 0.1, 3.4, 0.1)
        cloth.face([SIMD3(0.05, 3.4, 0), SIMD3(1.9, 2.9, 0), SIMD3(0.05, 2.4, 0)], out: SIMD3(0, 0, 1))
        node.addChildNode(pole.node(ParcelModels.picket))
        node.addChildNode(cloth.node(ParcelModels.flag))
        return node
    }

    // MARK: Солнце

    func light(_ position: (azimuth: Double, elevation: Double)) {
        let a = position.azimuth * .pi / 180, e = max(4, position.elevation) * .pi / 180
        let far = 200.0, center = middle
        sun.position = SCNVector3(center.x + Float(sin(a) * cos(e) * far), Float(sin(e) * far), center.z - Float(cos(a) * cos(e) * far))
        sun.aim(at: center)
        let up = max(0, min(1, position.elevation / 26)), day = position.elevation > 0
        sun.light?.intensity = day ? 500 + 700 * up : 0
        sun.light?.color = UIColor(red: 1, green: 0.74 + 0.25 * up, blue: 0.52 + 0.45 * up, alpha: 1)
        sky.light?.intensity = day ? 380 + 220 * up : 200
    }

    // MARK: Часы солнца

    func paint(_ map: ParcelSun.Map?) {
        guard let map, let picture = Self.picture(map) else { heat.isHidden = true; return }
        let width = Double(map.columns) * map.step, height = Double(map.rows) * map.step
        let plane = SCNPlane(width: width, height: height)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = picture
        material.diffuse.magnificationFilter = .linear
        material.writesToDepthBuffer = false
        material.transparency = 0.86
        plane.materials = [material]
        heat.geometry = plane
        heat.eulerAngles.x = -.pi / 2
        heat.position = SCNVector3(Float(map.origin.x + width / 2), 0.07, Float(-(map.origin.y + height / 2)))
        heat.castsShadow = false
        heat.isHidden = false
    }

    func mark(_ point: SIMD2<Double>?) {
        flag.isHidden = point == nil
        if let point { flag.position = SCNVector3(Float(point.x), 0, Float(-point.y)) }
    }

    /// Синий — тень, жёлтый — солнце весь день.
    static func color(_ share: Double) -> (Double, Double, Double) {
        let t = min(1, max(0, share))
        return t < 0.5 ? (40 + t * 120, 70 + t * 220, 150 - t * 100) : (100 + (t - 0.5) * 310, 180 + (t - 0.5) * 50, 100 - (t - 0.5) * 180)
    }

    private static func picture(_ map: ParcelSun.Map) -> UIImage? {
        var bytes = [UInt8](repeating: 0, count: map.columns * map.rows * 4)
        for j in 0..<map.rows {
            for i in 0..<map.columns {
                let value = Double(map.hours[j * map.columns + i])
                guard value >= 0 else { continue }
                let c = color(map.longest > 0 ? value / map.longest : 0), o = ((map.rows - 1 - j) * map.columns + i) * 4
                bytes[o] = UInt8(min(255, max(0, c.0))); bytes[o + 1] = UInt8(min(255, max(0, c.1))); bytes[o + 2] = UInt8(min(255, max(0, c.2))); bytes[o + 3] = 255
            }
        }
        guard let data = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: map.columns, height: map.rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: map.columns * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image)
    }

    // MARK: Камера

    private var middle: SCNVector3 {
        guard let points = border?.polygon, let left = points.map(\.x).min(), let right = points.map(\.x).max(), let low = points.map(\.y).min(), let high = points.map(\.y).max()
        else { return SCNVector3(0, 0, 0) }
        return SCNVector3(Float((left + right) / 2), 0, Float(-(low + high) / 2))
    }

    fileprivate func resized(_ new: CGSize) {
        guard new.width > 20, new.height > 20, new != size else { return }
        size = new
        aim()
    }

    fileprivate func spin(_ dx: CGFloat, _ dy: CGFloat) {
        yaw -= Float(dx) * 0.007
        pitch = min(1.45, max(0.2, pitch + Float(dy) * 0.006))
        aim()
    }

    fileprivate func pinch(_ scale: CGFloat) {
        zoom = min(3.2, max(0.8, zoom * Float(scale)))
        aim()
    }

    func reset() {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.4
        (yaw, pitch, zoom) = (0.5, 0.78, 1)
        aim()
        SCNTransaction.commit()
    }

    /// Весь участок в кадре с полями под подписи, как бы его ни повернули.
    private func aim() {
        guard let polygon = border?.polygon, polygon.count >= 3, size.height > 0 else { return }
        let back = SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw)), up = simd_cross(back, right)
        var points: [SIMD3<Float>] = []
        for corner in polygon {
            for height: Float in [-1, 5] { points.append(SIMD3<Float>(Float(corner.x), height, Float(-corner.y))) }
        }
        let tall: Float = tan(Float(15) * .pi / 180) * 0.88
        let wide: Float = tall * Float(size.width / size.height)
        var target = SIMD3<Float>(middle.x, 0, middle.z), far: Float = 10
        for _ in 0..<4 {
            var span = (left: -Float.infinity, right: -Float.infinity, top: -Float.infinity, bottom: -Float.infinity)
            for point in points {
                let d = point - target, x = simd_dot(d, right), y = simd_dot(d, up), depth = simd_dot(d, back)
                span.right = max(span.right, x / wide + depth); span.left = max(span.left, -x / wide + depth)
                span.top = max(span.top, y / tall + depth); span.bottom = max(span.bottom, -y / tall + depth)
            }
            far = max(span.left, span.right, span.top, span.bottom)
            let across: Float = (span.right - span.left) / 2 * wide
            let along: Float = (span.top - span.bottom) / 2 * tall
            target += right * across
            target += up * along
        }
        let eye: SIMD3<Float> = target + back * (far / zoom)
        eyes = (eye, back, right, up)
        camera.position = SCNVector3(eye.x, eye.y, eye.z)
        camera.look(at: SCNVector3(target.x, target.y, target.z), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        turn &+= 1
    }

    // MARK: Экран ↔ земля

    /// Где на экране точка участка на высоте `height`.
    func point(_ p: SIMD2<Double>, height: Double = 0) -> CGPoint? {
        // Считаем сами, а не `projectPoint`: до первого кадра сцена ещё не знает своего размера, и подписей не было бы.
        guard let eyes, size.width > 0, size.height > 0 else { return nil }
        let at = SIMD3<Float>(Float(p.x), Float(height), Float(-p.y))
        let d: SIMD3<Float> = at - eyes.at
        let depth: Float = -simd_dot(d, eyes.back)
        guard depth > 0.1 else { return nil }
        let half: Float = depth * tan(Float(15) * .pi / 180)
        let x: Float = simd_dot(d, eyes.right) / (half * Float(size.width / size.height))
        let y: Float = simd_dot(d, eyes.up) / half
        return CGPoint(x: size.width / 2 * CGFloat(1 + x), y: size.height / 2 * CGFloat(1 - y))
    }

    /// Точка земли под пальцем.
    fileprivate func ground(under point: CGPoint) -> SIMD2<Double>? {
        guard let view else { return nil }
        let near = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 0)), far = view.unprojectPoint(SCNVector3(Float(point.x), Float(point.y), 1))
        let dy = far.y - near.y
        guard abs(dy) > 1e-5 else { return nil }
        let t = -near.y / dy
        guard t > 0 else { return nil }
        return SIMD2(Double(near.x + (far.x - near.x) * t), Double(-(near.z + (far.z - near.z) * t)))
    }

    fileprivate func building(under point: CGPoint) -> UUID? {
        guard let view else { return nil }
        let hits = view.hitTest(point, options: [.rootNode: objects, .searchMode: SCNHitTestSearchMode.closest.rawValue, .boundingBoxOnly: false])
        for hit in hits {
            var node: SCNNode? = hit.node
            while let now = node {
                if let id = now.name.flatMap(UUID.init(uuidString:)) { return id }
                node = now.parent
            }
        }
        // Колодец и септик маленькие: палец рядом — тоже они.
        let near = nodes.compactMap { id, entry -> (UUID, CGFloat)? in
            guard let at = self.point(entry.building.center, height: 0.6) else { return nil }
            return (id, hypot(at.x - point.x, at.y - point.y))
        }.min { $0.1 < $1.1 }
        return near.flatMap { $0.1 < 30 ? $0.0 : nil }
    }
}

// MARK: - Вид с пальцами

struct ParcelStageView: UIViewRepresentable {
    @ObservedObject var model: ParcelStageModel
    let canMove: Bool
    let picked: (UUID?) -> Void
    /// Постройку ведут: на сколько метров от места, где взяли.
    let moved: (UUID, SIMD2<Double>) -> Void
    let dropped: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SCNView {
        let view = StageView()
        view.scene = model.scene
        view.pointOfView = model.camera
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false
        view.resized = { [weak model] in model?.resized($0) }
        model.view = view
        let c = context.coordinator
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        let twice = UITapGestureRecognizer(target: c, action: #selector(Coordinator.reset(_:)))
        twice.numberOfTapsRequired = 2
        tap.require(toFail: twice)
        [pan, pinch, tap, twice].forEach(view.addGestureRecognizer)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) { context.coordinator.parent = self }

    final class StageView: SCNView {
        var resized: (CGSize) -> Void = { _ in }
        override func layoutSubviews() {
            super.layoutSubviews()
            let size = bounds.size
            DispatchQueue.main.async { [weak self] in self?.resized(size) }
        }
    }

    @MainActor final class Coordinator: NSObject {
        var parent: ParcelStageView
        private var held: (id: UUID, from: SIMD2<Double>)?
        init(_ parent: ParcelStageView) { self.parent = parent }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view = g.view else { return }
            let model = parent.model, now = g.location(in: view), shift = g.translation(in: view)
            switch g.state {
            case .began:
                let start = CGPoint(x: now.x - shift.x, y: now.y - shift.y)
                if parent.canMove, let id = model.building(under: start), let from = model.ground(under: start) { held = (id, from) }
            case .changed:
                if let held {
                    if let to = model.ground(under: now) { parent.moved(held.id, to - held.from) }
                } else {
                    model.spin(shift.x, shift.y)
                    g.setTranslation(.zero, in: view)
                }
            case .ended, .cancelled, .failed:
                if held != nil { held = nil; parent.dropped() }
            default: break
            }
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            parent.model.pinch(g.scale)
            g.scale = 1
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let view = g.view else { return }
            parent.picked(parent.model.building(under: g.location(in: view)))
        }

        @objc func reset(_ g: UITapGestureRecognizer) { parent.model.reset() }
    }
}

// MARK: - Сцена с подписями

struct ParcelStage: View {
    let plan: ParcelPlan
    @Binding var selected: UUID?
    let mode: ParcelMode
    let sun: (azimuth: Double, elevation: Double)
    var map: ParcelSun.Map?
    /// Самое солнечное место.
    var best: SIMD2<Double>?
    /// Место, которое советуют для постройки: флажок и её пятно.
    var offer: ParcelBuilding?
    /// Постройку подвинули: отпустили палец.
    let commit: (ParcelBuilding) -> Void

    @StateObject private var model = ParcelStageModel()
    @State private var moving: ParcelBuilding?
    @State private var grabbed: ParcelBuilding?
    @State private var wasBad = false
    private let words = ParcelWords.app

    private var live: ParcelPlan {
        guard let moving, let index = plan.buildings.firstIndex(where: { $0.id == moving.id }) else { return plan }
        var plan = plan
        plan.buildings[index] = moving
        return plan
    }

    var body: some View {
        ParcelStageView(model: model, canMove: mode == .move, picked: pick, moved: drag, dropped: drop)
            .overlay { marks.allowsHitTesting(false) }
            .overlay(alignment: .top) { if let moving { verdict(moving).padding(.top, 76).padding(.horizontal, 20).allowsHitTesting(false) } }
            .onAppear { refresh() }
            .onChange(of: live) { _, _ in refresh() }
            .onChange(of: mode) { _, _ in refresh() }
            .onChange(of: sun.azimuth) { _, _ in model.light(sun) }
            .onChange(of: sun.elevation) { _, _ in model.light(sun) }
            .onChange(of: map) { _, _ in refresh() }
            .onChange(of: best) { _, _ in refresh() }
            .onChange(of: offer) { _, _ in refresh() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Участок в объёме"))
            .accessibilityValue(Text(verbatim: live.buildings.map { words.tr($0.kind.title) + ": " + words.status($0, in: live).text }.joined(separator: ". ")))
    }

    private func refresh() {
        model.show(live, dragging: moving?.id)
        model.light(sun)
        model.paint(mode == .sun ? map : nil)
        model.mark(mode == .sun ? best : offer?.center)
    }

    /// Пока ведут пальцем: можно или нельзя — цветом, рядом одно правило словами.
    private func verdict(_ building: ParcelBuilding) -> some View {
        let plan = live, status = words.status(building, in: plan)
        let close = ParcelRules.clashes(plan).filter { $0.firstID == building.id || $0.secondID == building.id }
        let near = close.first { $0.need == 0 } ?? close.first
        let stops = !status.ok || near?.need == 0
        let text = status.ok ? near.map { words.clash($0) } ?? status.text : status.text
        return HStack(spacing: 10) {
            Image(systemName: stops ? "xmark" : near == nil ? "checkmark" : "exclamationmark").font(.headline.weight(.bold)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(stops ? "Сюда нельзя" : near == nil ? "Сюда можно" : "Можно, но тесно").font(.headline.weight(.semibold))
                Text(verbatim: text.held).font(.subheadline)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Theme.onScene)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(stops ? Theme.Day.danger : near == nil ? Theme.Day.success : Theme.Day.warning, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .transition(.opacity)
    }

    // MARK: Подписи

    /// Имена над постройками и расстояния выбранной: места берём у камеры, поэтому следим за `model.turn`.
    private var marks: some View {
        let plan = live, turn = model.turn
        return Canvas { context, _ in
            _ = turn
            guard mode == .move else { return }
            if let offer { patch(offer, Theme.sceneAccent, context) }
            if let moving { patch(moving, ParcelRules.fits(moving, in: plan) && !clashes(moving, plan) ? Theme.success : Theme.sceneDanger, context) }
            // Подписи не налезают друг на друга: первыми — расстояния и выбранная, потом те, что стоят не там, дальше крупные.
            var taken: [CGRect] = []
            if let building = plan.buildings.first(where: { $0.id == selected }) { taken = gaps(building, plan, context) }
            for mark in ordered(plan) { name(mark, &taken, context) }
        }
        .accessibilityHidden(true)
    }

    /// Пятно под постройкой: зелёное — можно, красное — нельзя, жёлтое — советуем сюда.
    private func patch(_ building: ParcelBuilding, _ color: Color, _ context: GraphicsContext) {
        let points = building.footprint.compactMap { model.point($0, height: 0.05) }
        guard points.count >= 3 else { return }
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        context.fill(path, with: .color(color.opacity(0.42)))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
    }

    /// Подпись постройки: выбрана ли и стоит ли не там.
    private struct Mark {
        let building: ParcelBuilding
        let on: Bool
        let bad: Bool
        var rank: Int { on ? 2 : bad ? 1 : 0 }
        var area: Double { building.width * building.length }
    }

    /// Дерево узнают и без подписи — подписываем, только если его выбрали или оно мешает.
    private func ordered(_ plan: ParcelPlan) -> [Mark] {
        var marks: [Mark] = []
        for building in plan.buildings {
            let on = building.id == selected
            let bad = !ParcelRules.fits(building, in: plan) || clashes(building, plan)
            if building.kind == .tree && !on && !bad { continue }
            marks.append(Mark(building: building, on: on, bad: bad))
        }
        return marks.sorted { a, b in a.rank == b.rank ? a.area > b.area : a.rank > b.rank }
    }

    private func name(_ mark: Mark, _ taken: inout [CGRect], _ context: GraphicsContext) {
        let kind = mark.building.kind, title = words.tr(kind.title)
        guard let at = model.point(mark.building.center, height: ParcelModelsHeight.top(kind)) else { return }
        let place = plateFrame(title, at, context)
        guard mark.on || !taken.contains(where: { $0.intersects(place) }) else { return }
        taken.append(place)
        let fill: Color = mark.bad ? Theme.sceneDanger : mark.on ? Theme.sceneAccent : Theme.photoTag.opacity(0.82)
        let ink: Color = mark.on && !mark.bad ? Theme.onAccent : Theme.onScene
        plate(title, at, context, fill: fill, ink: ink)
    }

    private func clashes(_ building: ParcelBuilding, _ plan: ParcelPlan) -> Bool {
        plan.buildings.contains { other in
            guard other.id != building.id else { return false }
            let gap = GeoMath.distance(between: ParcelRules.body(building.footprint, building.kind), and: ParcelRules.body(other.footprint, other.kind))
            return gap < 0.01
        }
    }

    /// Два ближайших расстояния до границ и все нарушенные. Возвращает места плашек.
    private func gaps(_ building: ParcelBuilding, _ plan: ParcelPlan, _ context: GraphicsContext) -> [CGRect] {
        guard ParcelRules.isInside(building, plan) else { return [] }
        var taken: [CGRect] = []
        let body = ParcelRules.body(building.footprint, building.kind), polygon = plan.polygon
        let list = ParcelRules.gaps(building, in: plan).sorted { $0.distance - $0.need < $1.distance - $1.need }
        for (index, gap) in list.enumerated() where index < 2 || !gap.ok {
            guard gap.distance > 0.05 else { continue }
            let (from, to) = ParcelDrawing.nearest(body, polygon[gap.side], polygon[(gap.side + 1) % polygon.count])
            guard let a = model.point(from, height: 0.2), let b = model.point(to, height: 0.2) else { continue }
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            context.stroke(path, with: .color(gap.ok ? Theme.sceneAccent : Theme.sceneDanger), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            let text = words.length(gap.distance), middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            taken.append(plateFrame(text, middle, context))
            plate(text, middle, context, fill: gap.ok ? Theme.onScene : Theme.sceneDanger, ink: gap.ok ? Theme.onAccent : Theme.onScene)
        }
        return taken
    }

    private func plateFrame(_ text: String, _ at: CGPoint, _ context: GraphicsContext) -> CGRect {
        let box = context.resolve(Text(verbatim: text).font(.system(size: 14, weight: .semibold))).measure(in: CGSize(width: 260, height: 60))
        return CGRect(x: at.x - box.width / 2 - 11, y: at.y - box.height / 2 - 6, width: box.width + 22, height: box.height + 12)
    }

    private func plate(_ text: String, _ at: CGPoint, _ context: GraphicsContext, fill: Color, ink: Color) {
        let label = context.resolve(Text(verbatim: text).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink))
        let back = plateFrame(text, at, context)
        context.fill(Path(roundedRect: back, cornerRadius: back.height / 2), with: .color(fill))
        context.draw(label, at: at, anchor: .center)
    }

    // MARK: Пальцы

    private func pick(_ id: UUID?) {
        guard mode == .move else { return }
        Haptics.selection()
        withAnimation(.snappy) { selected = id }
    }

    private func drag(_ id: UUID, _ shift: SIMD2<Double>) {
        guard let building = plan.buildings.first(where: { $0.id == id }) else { return }
        let start = grabbed ?? building
        if grabbed == nil { grabbed = building; selected = id; wasBad = !ParcelRules.fits(building, in: plan) }
        var next = start
        // Шаг 10 см: цифры не мельтешат, а мельче пальцем и не поставить.
        next.x = ((start.x + shift.x) * 10).rounded() / 10
        next.y = ((start.y + shift.y) * 10).rounded() / 10
        next = ParcelShape.held(next, in: plan)
        moving = next
        let bad = !ParcelRules.fits(next, in: plan)
        if bad != wasBad {
            wasBad = bad
            if bad { Haptics.warning() } else { Haptics.selection() }
        }
    }

    private func drop() {
        if let moving { commit(moving) }
        moving = nil
        grabbed = nil
    }
}

/// На какой высоте подпись над постройкой.
enum ParcelModelsHeight {
    static func top(_ kind: SiteBuilding.Kind) -> Double {
        switch kind {
        case .house: return 6.6
        case .bathhouse, .tree: return 4.2
        case .garage, .gazebo, .carport: return 3.3
        case .outbuilding, .animals, .toilet, .playground, .greenhouse: return 2.7
        case .well, .compost: return 1.8
        case .septic, .pool: return 0.6
        }
    }
}
