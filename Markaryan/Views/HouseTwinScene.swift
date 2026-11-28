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

@MainActor final class TwinSceneController: ObservableObject {
    let scene = SCNScene()
    let twin: HouseTwin
    let cameraNode = SCNNode()
    private let houseNode = SCNNode()
    private let panelsNode = SCNNode()
    private let sunNode = SCNNode()
    private let ambient = SCNNode()
    @Published var look: TwinLook { didSet { if look != oldValue { buildHouse() } } }
    @Published var showPanels = false { didSet { panelsNode.isHidden = !showPanels } }
    @Published private(set) var sun: (azimuth: Double, elevation: Double) = (180, 45)

    init(twin: HouseTwin, look: TwinLook) {
        self.twin = twin
        self.look = look
        scene.background.contents = TwinTextures.sky
        // Земля — принимает тени.
        let floor = SCNFloor()
        floor.reflectivity = 0
        let grass = SCNMaterial()
        grass.diffuse.contents = UIColor(red: 0.47, green: 0.58, blue: 0.36, alpha: 1)
        grass.lightingModel = .lambert
        floor.materials = [grass]
        scene.rootNode.addChildNode(SCNNode(geometry: floor))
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
        let a = SCNLight(); a.type = .ambient; a.intensity = 380; ambient.light = a
        scene.rootNode.addChildNode(ambient)
        // Камера: с юго‑востока, чуть сверху.
        let camera = SCNCamera()
        camera.fieldOfView = 48
        camera.zNear = 0.1
        camera.zFar = 600
        cameraNode.camera = camera
        let d = Float(max(8, twin.size * 1.25))
        cameraNode.position = SCNVector3(d * 0.85, d * 0.55, d * 1.05)
        cameraNode.look(at: SCNVector3(0, Float(twin.eave * 0.6), 0))
        scene.rootNode.addChildNode(cameraNode)
        scene.rootNode.addChildNode(northArrow())
        buildHouse()
        buildPanels()
        setSun(Date())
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
        ambient.light?.intensity = day ? 380 : 160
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
            houseNode.addChildNode(polygon(f.points, u: u, v: v, material: roofMaterial))
        }
        // Конёк, желоба и водосточные трубы.
        let metal = color(look.roof, roughness: 0.35, metalness: 0.5)
        let gutterMetal = color(UIColor(white: 0.85, alpha: 1), roughness: 0.3, metalness: 0.6)
        let tops = twin.facets.flatMap(\.points).filter { $0.y > twin.ridge - 0.02 }
        if let a = tops.min(by: { $0.x + $0.z < $1.x + $1.z }), let b = tops.max(by: { $0.x + $0.z < $1.x + $1.z }), (b - a).length > 0.3, twin.roofKind == .gable {
            houseNode.addChildNode(bar(a + up * 0.05, b + up * 0.05, radius: 0.09, material: metal))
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
        let s = max(1.2, twin.size * 0.08)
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
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = controller.scene
        view.pointOfView = controller.cameraNode
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = SCNVector3(0, Float(controller.twin.eave * 0.6), 0)
        view.defaultCameraController.maximumVerticalAngle = 85
        view.defaultCameraController.minimumVerticalAngle = 2
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) {}
}
