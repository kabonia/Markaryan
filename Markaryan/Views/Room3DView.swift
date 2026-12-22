import SwiftUI
import SceneKit
import SceneKit.ModelIO
import ModelIO
import Metal
#if canImport(ImagePlayground)
import ImagePlayground
#endif

// MARK: - On-device 3D visualisation of a plan and its AI concept (no server, no paid image AI)

enum Room3DViewMode: String, CaseIterable, Identifiable {
    case interior, top, overhead
    var id: String { rawValue }
    var title: String {
        switch self { case .interior: return "Интерьер"; case .top: return "Изометрия"; case .overhead: return "План 3D" }
    }
    var icon: String {
        switch self { case .interior: return "figure.stand"; case .top: return "cube"; case .overhead: return "square.grid.3x3" }
    }
}

/// A camera shot inside the room: where the eye stands and where it looks (plan coordinates).
struct InteriorShot {
    let title: String
    let eye: PlanPoint
    let target: PlanPoint
}

extension SCNMaterial {
    /// Копия через обычные свойства, без `copy()`. `copy()` читает внутреннее состояние SceneKit, а пока сцена
    /// собирается в фоне, SceneKit дописывает его в другом потоке — такая копия роняла приложение.
    /// Переносится всё, что задают сборщики сцен: картинки и цвета слотов, их повтор и фильтры, режимы материала.
    func detachedCopy() -> SCNMaterial {
        let copy = SCNMaterial()
        copy.name = name
        copy.lightingModel = lightingModel
        copy.isDoubleSided = isDoubleSided
        copy.cullMode = cullMode
        copy.fillMode = fillMode
        copy.transparency = transparency
        copy.transparencyMode = transparencyMode
        copy.blendMode = blendMode
        copy.writesToDepthBuffer = writesToDepthBuffer
        copy.readsFromDepthBuffer = readsFromDepthBuffer
        copy.colorBufferWriteMask = colorBufferWriteMask
        copy.isLitPerPixel = isLitPerPixel
        copy.locksAmbientWithDiffuse = locksAmbientWithDiffuse
        copy.shininess = shininess
        copy.fresnelExponent = fresnelExponent
        copy.shaderModifiers = shaderModifiers
        let slots: [(SCNMaterialProperty, SCNMaterialProperty)] = [
            (diffuse, copy.diffuse), (ambient, copy.ambient), (specular, copy.specular), (emission, copy.emission),
            (transparent, copy.transparent), (reflective, copy.reflective), (multiply, copy.multiply), (normal, copy.normal),
            (displacement, copy.displacement), (ambientOcclusion, copy.ambientOcclusion), (selfIllumination, copy.selfIllumination),
            (metalness, copy.metalness), (roughness, copy.roughness),
            (clearCoat, copy.clearCoat), (clearCoatRoughness, copy.clearCoatRoughness), (clearCoatNormal, copy.clearCoatNormal),
        ]
        for (from, to) in slots {
            to.contents = from.contents
            to.intensity = from.intensity
            to.contentsTransform = from.contentsTransform
            to.wrapS = from.wrapS
            to.wrapT = from.wrapT
            to.minificationFilter = from.minificationFilter
            to.magnificationFilter = from.magnificationFilter
            to.mipFilter = from.mipFilter
            to.maxAnisotropy = from.maxAnisotropy
            to.mappingChannel = from.mappingChannel
            to.textureComponents = from.textureComponents
        }
        return copy
    }
}

/// Builds a furnished interior (walls, ceiling, skirting, wooden floor, doors, windows and real furniture shapes)
/// from a plan and the AI concept. Two cameras: eye level inside the room, or a dollhouse view from above.
enum Room3DBuilder {
    /// «Отразить»: зеркало по ширине предмета (локальная ось X). При отрицательном масштабе грани разворачиваются —
    /// материалы (копии, чтобы не задеть другие предметы) рисуются с двух сторон.
    static func mirror(_ node: SCNNode) {
        node.scale.x = -abs(node.scale.x == 0 ? 1 : node.scale.x)
        node.enumerateHierarchy { child, _ in
            guard let geometry = child.geometry?.copy() as? SCNGeometry else { return }
            geometry.materials = geometry.materials.map { material in
                let copy = material.detachedCopy()
                copy.isDoubleSided = true
                return copy
            }
            child.geometry = geometry
        }
    }

    // MARK: Materials

    static func material(_ color: UIColor, roughness: CGFloat = 0.8, metalness: CGFloat = 0) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.roughness.contents = roughness
        material.metalness.contents = metalness
        return material
    }

    /// Procedural wooden planks for the floor.
    static func woodTexture(base: UIColor, scale: CGFloat? = nil) -> UIImage {
        let size = CGSize(width: 512, height: 512)
        let format = UIGraphicsImageRendererFormat.preferred(); if let scale { format.scale = scale }
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
            base.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
            let plankHeight: CGFloat = 64
            var row = 0
            var y: CGFloat = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : -160
                while x < size.width {
                    let shade = CGFloat((row * 7 + Int(x) / 37) % 5) * 0.025
                    UIColor(hue: hue, saturation: sat, brightness: max(0, min(1, bri - 0.05 + shade)), alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 318, height: plankHeight - 2))
                    UIColor(hue: hue, saturation: sat, brightness: max(0, bri - 0.25), alpha: 0.18).setFill()
                    for line in stride(from: y + 9, to: y + plankHeight - 4, by: 11) { context.fill(CGRect(x: x, y: line, width: 318, height: 1)) }
                    x += 320
                }
                row += 1
                y += plankHeight
            }
        }
    }

    /// Procedural porcelain tiles for the floor: 4 × 4 tiles with grout lines and a slight shade per tile.
    static func tileTexture(base: UIColor, scale: CGFloat? = nil) -> UIImage {
        let size = CGSize(width: 512, height: 512)
        let format = UIGraphicsImageRendererFormat.preferred(); if let scale { format.scale = scale }
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
            base.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
            UIColor(hue: hue, saturation: sat * 0.6, brightness: max(0, min(1, bri * 0.82)), alpha: 1).setFill() // grout
            context.fill(CGRect(origin: .zero, size: size))
            let tile: CGFloat = 128, joint: CGFloat = 3
            for row in 0..<4 {
                for column in 0..<4 {
                    let shade = CGFloat((row * 3 + column * 5) % 4) * 0.012
                    UIColor(hue: hue, saturation: sat, brightness: max(0, min(1, bri - 0.02 + shade)), alpha: 1).setFill()
                    context.fill(CGRect(x: CGFloat(column) * tile + joint / 2, y: CGFloat(row) * tile + joint / 2, width: tile - joint, height: tile - joint))
                }
            }
        }
    }

    private static func box(_ w: CGFloat, _ h: CGFloat, _ d: CGFloat, _ m: SCNMaterial, at position: SCNVector3, chamfer: CGFloat = 0.01) -> SCNNode {
        let geometry = SCNBox(width: max(0.01, w), height: max(0.01, h), length: max(0.01, d), chamferRadius: min(chamfer, min(w, h, d) / 2))
        geometry.materials = [m]
        let node = SCNNode(geometry: geometry)
        node.position = position
        return node
    }

    private static func cylinder(_ radius: CGFloat, _ height: CGFloat, _ m: SCNMaterial, at position: SCNVector3) -> SCNNode {
        let geometry = SCNCylinder(radius: radius, height: height)
        geometry.materials = [m]
        let node = SCNNode(geometry: geometry)
        node.position = position
        return node
    }

    /// Fine plaster relief (normal map) for walls.
    static let plasterNormal: UIImage = {
        let size = CGSize(width: 256, height: 256)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.5, green: 0.5, blue: 1, alpha: 1).setFill(); context.fill(CGRect(origin: .zero, size: size))
            var seed: UInt64 = 42
            func random() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 33) / CGFloat(UInt32.max >> 1) }
            for _ in 0..<1800 {
                let r = 1 + random() * 5
                UIColor(red: 0.5 + (random() - 0.5) * 0.12, green: 0.5 + (random() - 0.5) * 0.12, blue: 1, alpha: 0.5).setFill()
                context.cgContext.fillEllipse(in: CGRect(x: random() * size.width, y: random() * size.height, width: r, height: r))
            }
        }
    }()

    /// Карта нормалей из поля высот (1 — верх, 0 — шов): фаска досок, затирка плитки, плетение ткани. Бесшовно по краям.
    static func normalMap(size: Int, strength: Double, height: (Int, Int) -> Double) -> UIImage {
        var field = [Double](repeating: 0, count: size * size)
        for y in 0..<size { for x in 0..<size { field[y * size + x] = height(x, y) } }
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let left = field[y * size + (x + size - 1) % size], right = field[y * size + (x + 1) % size]
                let up = field[((y + size - 1) % size) * size + x], down = field[((y + 1) % size) * size + x]
                var nx = (left - right) * strength, ny = (up - down) * strength, nz = 1.0
                let length = (nx * nx + ny * ny + nz * nz).squareRoot()
                nx /= length; ny /= length; nz /= length
                let i = (y * size + x) * 4
                pixels[i] = UInt8(max(0, min(255, (nx * 0.5 + 0.5) * 255)))
                pixels[i + 1] = UInt8(max(0, min(255, (ny * 0.5 + 0.5) * 255)))
                pixels[i + 2] = UInt8(max(0, min(255, (nz * 0.5 + 0.5) * 255)))
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return UIImage() }
        return UIImage(cgImage: image)
    }

    /// Фаска и стыки досок — ровно по раскладке `woodTexture` (доска 320 × 64 точки, ряды со сдвигом на 160).
    static let plankNormal: UIImage = normalMap(size: 512, strength: 1.6) { x, y in
        let row = y / 64, yy = y % 64
        guard yy < 62 else { return 0 }
        let offset = row % 2 == 0 ? 0 : 160
        let xx = (x + offset) % 320
        guard xx < 318 else { return 0 }
        let edge = Double(min(min(yy, 61 - yy), min(xx, 317 - xx)))
        return min(1, edge / 3)
    }

    /// Швы плитки — ровно по раскладке `tileTexture` (4 × 4 плитки по 128 точек, шов 3 точки).
    static let groutNormal: UIImage = normalMap(size: 512, strength: 1.4) { x, y in
        let xx = Double(x % 128) - 1.5, yy = Double(y % 128) - 1.5
        guard xx >= 0, yy >= 0, xx <= 125, yy <= 125 else { return 0 }
        return min(1, min(min(xx, 125 - xx), min(yy, 125 - yy)) / 2.5)
    }

    /// Мелкое плетение ткани: диван, кресло, кровать, подушки, плед, шторы.
    static let weaveNormal: UIImage = normalMap(size: 256, strength: 0.9) { x, y in
        var seed = UInt64(truncatingIfNeeded: (x &* 73856093) ^ (y &* 19349663)) &+ 0x9E3779B97F4A7C15
        seed = (seed ^ (seed >> 31)) &* 0xBF58476D1CE4E5B9
        let noise = Double(seed >> 40) / Double(1 << 24)
        let warp = sin(Double(x) * .pi / 2) * (((y / 4) % 2 == 0) ? 1 : -1)
        let weft = sin(Double(y) * .pi / 2) * (((x / 4) % 2 == 0) ? -1 : 1)
        return 0.5 + 0.22 * warp + 0.22 * weft + 0.12 * noise
    }

    /// Ткань: матовая, с мелким плетением.
    static func fabric(_ color: UIColor) -> SCNMaterial {
        let fabric = material(color, roughness: 0.95)
        fabric.normal.contents = weaveNormal
        fabric.normal.intensity = 0.45
        fabric.normal.wrapS = .repeat; fabric.normal.wrapT = .repeat
        fabric.normal.contentsTransform = SCNMatrix4MakeScale(6, 6, 1)
        return fabric
    }

    /// Мягко светящийся рассеиватель светильника: тёплый белый, яркость `intensity` (≤ 0,3 — без белых пятен).
    static func glowMaterial(_ intensity: CGFloat) -> SCNMaterial {
        let glow = material(UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1), roughness: 0.9)
        glow.emission.contents = UIColor(red: 1, green: 0.88, blue: 0.72, alpha: 1)
        glow.emission.intensity = intensity
        return glow
    }

    // MARK: Furniture models (local x = width, z = depth, y = up, origin at the floor centre)

    /// `height` — высота из концепции или скана (м); нет — по названию («тумба» ниже «шкафа», журнальный столик ниже обеденного).
    /// `rise` — подъём лестницы до пола этажа выше (м); `openLeft` / `openRight` — сторона марша не у стены: тетива и перила.
    static func furniture(kind: String, name: String, width w: CGFloat, depth d: CGFloat, color: UIColor, accent: UIColor, ceiling: CGFloat = 2.7, withMirror: Bool = true, height given: CGFloat? = nil,
                          rise: CGFloat? = nil, openLeft: Bool = true, openRight: Bool = true) -> SCNNode {
        // Подробная модель (мягкая и корпусная мебель, столы, кухня, техника); нет её у вида — прежняя, ниже.
        let spec = FurnitureSpec(kind: kind, name: name, width: w, depth: d, color: color, accent: accent, ceiling: ceiling,
                                 withMirror: withMirror, height: given, rise: rise, openLeft: openLeft, openRight: openRight)
        if let detailed = FurnitureModels.node(spec) { return detailed }
        let node = SCNNode()
        let fabric = Self.fabric(color)
        let wood = material(UIColor(red: 0.55, green: 0.40, blue: 0.27, alpha: 1), roughness: 0.6)
        let dark = material(UIColor(white: 0.12, alpha: 1), roughness: 0.45, metalness: 0.3)
        let white = material(UIColor(white: 0.95, alpha: 1), roughness: 0.9)
        let ceramic = material(UIColor(white: 0.97, alpha: 1), roughness: 0.2)
        // Металл — матовый (0,3): без бликов‑звёзд на смесителях и ручках.
        let chrome = material(UIColor(white: 0.86, alpha: 1), roughness: 0.3, metalness: 0.85)
        let mirror = material(UIColor(red: 0.80, green: 0.84, blue: 0.86, alpha: 1), roughness: 0.04, metalness: 1)
        let lower = name.lowercased()
        func add(_ child: SCNNode) { node.addChildNode(child) }
        func light(_ intensity: CGFloat, at position: SCNVector3, reach: CGFloat) {
            let bulb = SCNNode(); bulb.light = SCNLight(); bulb.light?.type = .omni; bulb.light?.intensity = intensity
            bulb.light?.color = UIColor(red: 1, green: 0.88, blue: 0.72, alpha: 1)
            bulb.light?.attenuationStartDistance = 0.3; bulb.light?.attenuationEndDistance = reach
            bulb.position = position; add(bulb)
        }

        switch FixtureModel.resolve(kind: kind, name: name) {
        case "sofa":
            add(box(w, 0.42, d, fabric, at: SCNVector3(0, 0.21, 0), chamfer: 0.04))
            add(box(w, 0.45, 0.2, fabric, at: SCNVector3(0, 0.62, Float(-d / 2 + 0.1)), chamfer: 0.06))
            add(box(0.18, 0.22, d, fabric, at: SCNVector3(Float(-w / 2 + 0.09), 0.53, 0), chamfer: 0.06))
            add(box(0.18, 0.22, d, fabric, at: SCNVector3(Float(w / 2 - 0.09), 0.53, 0), chamfer: 0.06))
            let seats = max(1, Int((w - 0.36) / 0.7))
            let seatWidth = (w - 0.36) / CGFloat(seats)
            for index in 0..<seats {
                let x = -w / 2 + 0.18 + seatWidth * (CGFloat(index) + 0.5)
                add(box(seatWidth - 0.02, 0.12, d - 0.24, fabric, at: SCNVector3(Float(x), 0.48, 0.06), chamfer: 0.05))
            }
            add(box(0.4, 0.3, 0.12, Self.fabric(accent), at: SCNVector3(Float(-w / 2 + 0.45), 0.66, Float(-d / 2 + 0.28)), chamfer: 0.05))
        case "bed":
            add(box(w, 0.3, d, wood, at: SCNVector3(0, 0.15, 0), chamfer: 0.02))
            add(box(w - 0.06, 0.22, d - 0.08, white, at: SCNVector3(0, 0.41, 0.02), chamfer: 0.06))
            add(box(w, 0.9, 0.08, fabric, at: SCNVector3(0, 0.75, Float(-d / 2 + 0.04)), chamfer: 0.04))
            add(box(w - 0.1, 0.06, d * 0.55, fabric, at: SCNVector3(0, 0.55, Float(d * 0.2)), chamfer: 0.03))
            for x in [-w / 4, w / 4] { add(box(w / 2 - 0.15, 0.12, 0.35, white, at: SCNVector3(Float(x), 0.58, Float(-d / 2 + 0.3)), chamfer: 0.05)) }
        case "table", "desk":
            let top = material(color, roughness: 0.5)
            // Журнальный столик — 45 см, барная стойка — 1,05 м, остальное — как сказано в концепции или 74 см.
            let surface: CGFloat = {
                if lower.contains("журнальн") || lower.contains("кофейн") || lower.contains("coffee") { return 0.45 }
                if lower.contains("барн") { return 1.05 }
                if let given, given >= 0.3, given <= 1.15 { return given }
                return 0.74
            }()
            add(box(w, 0.04, d, top, at: SCNVector3(0, Float(surface), 0), chamfer: 0.01))
            for sx in [-1.0, 1.0] { for sz in [-1.0, 1.0] {
                add(box(0.05, surface - 0.02, 0.05, wood, at: SCNVector3(Float(sx * Double(w / 2 - 0.06)), Float((surface - 0.02) / 2), Float(sz * Double(d / 2 - 0.06)))))
            } }
        case "chair" where lower.contains("кресл") && !lower.contains("офисн") && !lower.contains("компьютерн") && !lower.contains("рабоч"):
            // Кресло — мягкое, с подлокотниками (а не обеденный стул).
            add(box(w, 0.4, d, fabric, at: SCNVector3(0, 0.2, 0), chamfer: 0.04))
            add(box(w, 0.42, 0.18, fabric, at: SCNVector3(0, 0.6, Float(-d / 2 + 0.09)), chamfer: 0.06))
            add(box(0.14, 0.2, d, fabric, at: SCNVector3(Float(-w / 2 + 0.07), 0.5, 0), chamfer: 0.05))
            add(box(0.14, 0.2, d, fabric, at: SCNVector3(Float(w / 2 - 0.07), 0.5, 0), chamfer: 0.05))
            add(box(w - 0.3, 0.1, d - 0.22, fabric, at: SCNVector3(0, 0.45, 0.05), chamfer: 0.04))
        case "chair":
            add(box(w, 0.05, d, fabric, at: SCNVector3(0, 0.45, 0), chamfer: 0.02))
            add(box(w, 0.42, 0.05, fabric, at: SCNVector3(0, 0.68, Float(-d / 2 + 0.03)), chamfer: 0.02))
            for sx in [-1.0, 1.0] { for sz in [-1.0, 1.0] {
                add(box(0.035, 0.44, 0.035, wood, at: SCNVector3(Float(sx * Double(w / 2 - 0.04)), 0.22, Float(sz * Double(d / 2 - 0.04)))))
            } }
        case "storage":
            let wallHung = lower.contains("навесн") || lower.contains("подвесн")
            // Высота: из концепции или скана, иначе по названию — тумба, комод, обувница и консоль не превращаются в шкаф до потолка.
            let byName: CGFloat = lower.contains("прикроват") ? 0.55 : (lower.contains("тумб") || lower.contains("комод") ? 0.85
                : (lower.contains("обувниц") ? 1.0 : (lower.contains("консол") ? 0.8 : (lower.contains("банкетк") || lower.contains("пуф") ? 0.45
                : (lower.contains("полк") ? 0.4 : (lower.contains("пенал") ? 1.6 : (lower.contains("стеллаж") ? 2.0 : 2.2)))))))
            let height = given.map { min(max($0, 0.2), max(0.4, ceiling - 0.1)) } ?? byName
            let base: CGFloat = wallHung || lower.contains("полк") ? 1.3 : (lower.contains("пенал") ? 0.25 : 0)
            let body = material(color, roughness: 0.55)
            if LivedIn.isOpenShelving(name), height >= 1.0, base < 0.05 {
                // Открытый стеллаж: боковины, задняя стенка и полки (те же отметки, что у `LivedIn.shelves`) — на полках книги.
                let side: CGFloat = 0.022
                add(box(w, height, 0.015, body, at: SCNVector3(0, Float(height / 2), Float(-d / 2 + 0.0075)), chamfer: 0.002))
                for x in [-w / 2 + side / 2, w / 2 - side / 2] {
                    add(box(side, height, d, body, at: SCNVector3(Float(x), Float(height / 2), 0), chamfer: 0.003))
                }
                for level in LivedIn.shelves(height: Double(height)) {
                    add(box(w - side * 2 + 0.002, 0.025, d - 0.015, body, at: SCNVector3(0, Float(CGFloat(level) - 0.0125), 0.0075), chamfer: 0.003))
                }
                break
            }
            add(box(w, height, d, body, at: SCNVector3(0, Float(base + height / 2), 0), chamfer: 0.01))
            let doors = max(1, Int(w / 0.5))
            for index in 1..<doors {
                let x = -w / 2 + w * CGFloat(index) / CGFloat(doors)
                add(box(0.006, height - 0.06, 0.01, dark, at: SCNVector3(Float(x), Float(base + height / 2), Float(d / 2 + 0.003))))
            }
            if !lower.contains("полк") {
                for index in 0..<doors {
                    let x = -w / 2 + w * (CGFloat(index) + 0.5) / CGFloat(doors) + 0.18
                    add(box(0.015, 0.18, 0.02, dark, at: SCNVector3(Float(min(w / 2 - 0.05, x)), Float(base + min(1.0, height / 2)), Float(d / 2 + 0.015))))
                }
            }
        case "kitchen":
            let fronts = material(color, roughness: 0.5)
            let stone = material(UIColor(white: 0.88, alpha: 1), roughness: 0.25)
            add(box(w, 0.1, d - 0.05, dark, at: SCNVector3(0, 0.05, -0.02)))
            add(box(w, 0.76, d, fronts, at: SCNVector3(0, 0.48, 0), chamfer: 0.005))
            add(box(w + 0.02, 0.04, d + 0.03, stone, at: SCNVector3(0, 0.88, 0.01), chamfer: 0.005))
            add(box(w, 0.7, 0.35, fronts, at: SCNVector3(0, 1.85, Float(-d / 2 + 0.175)), chamfer: 0.005))
            let modules = max(1, Int(w / 0.6))
            for index in 1..<modules {
                let x = -w / 2 + w * CGFloat(index) / CGFloat(modules)
                add(box(0.006, 0.7, 0.01, dark, at: SCNVector3(Float(x), 0.48, Float(d / 2 + 0.003))))
            }
            if lower.contains("мойк") { add(box(min(0.5, w * 0.6), 0.02, 0.4, chrome, at: SCNVector3(0, 0.905, 0))) }
            if lower.contains("плит") || lower.contains("вароч") { add(box(min(0.58, w * 0.8), 0.01, 0.5, dark, at: SCNVector3(0, 0.905, 0))) }
        case "appliance":
            let steel = material(UIColor(white: 0.78, alpha: 1), roughness: 0.3, metalness: 0.85)
            let tall = lower.contains("холод") || lower.contains("колонн") || lower.contains("духов")
            let height: CGFloat = given.map { min(max($0, 0.3), 2.3) } ?? (tall ? 2.0 : 0.85)
            add(box(w, height, d, steel, at: SCNVector3(0, Float(height / 2), 0), chamfer: 0.02))
            add(box(0.02, min(0.6, height * 0.4), 0.03, dark, at: SCNVector3(Float(w / 2 - 0.08), Float(height * 0.6), Float(d / 2 + 0.015))))

        // Bathroom: real fixtures instead of boxes (back of the item = local -z, against the wall)
        case "toilet":
            let back = min(0.14, d * 0.25)
            add(box(min(w, 0.5), 0.82, back, ceramic, at: SCNVector3(0, 0.41, Float(-d / 2 + back / 2)), chamfer: 0.01))
            add(box(0.24, 0.15, 0.012, chrome, at: SCNVector3(0, 0.66, Float(-d / 2 + back + 0.006)), chamfer: 0.004))
            let bowlDepth = max(0.3, d - back)
            let bowl = SCNNode(geometry: SCNSphere(radius: 0.5)); bowl.geometry?.materials = [ceramic]
            bowl.scale = SCNVector3(Float(min(w, 0.42) * 0.92), 0.32, Float(bowlDepth * 0.95))
            bowl.position = SCNVector3(0, 0.27, Float(-d / 2 + back + bowlDepth / 2))
            add(bowl)
            add(box(min(w, 0.42) * 0.9, 0.025, bowlDepth * 0.88, ceramic, at: SCNVector3(0, 0.43, Float(-d / 2 + back + bowlDepth / 2)), chamfer: 0.012))
        case "sink":
            let fronts = material(color, roughness: 0.55)
            add(box(w, 0.5, max(0.2, d - 0.03), fronts, at: SCNVector3(0, 0.55, -0.015), chamfer: 0.006))
            add(box(w * 0.5, 0.012, 0.012, dark, at: SCNVector3(0, 0.72, Float(d / 2 - 0.02))))
            add(box(w + 0.01, 0.06, d, ceramic, at: SCNVector3(0, 0.83, 0), chamfer: 0.02))
            add(box(min(w * 0.62, 0.55), 0.01, d * 0.55, material(UIColor(white: 0.86, alpha: 1), roughness: 0.1), at: SCNVector3(0, 0.862, 0.03), chamfer: 0.004))
            add(cylinder(0.016, 0.2, chrome, at: SCNVector3(0, 0.96, Float(-d / 2 + 0.07))))
            add(box(0.03, 0.025, 0.15, chrome, at: SCNVector3(0, 1.06, Float(-d / 2 + 0.13)), chamfer: 0.008))
            if withMirror { add(box(min(max(0.5, w * 0.85), 1.2), 0.8, 0.025, mirror, at: SCNVector3(0, 1.5, Float(-d / 2 + 0.0125)), chamfer: 0.005)) }
        case "shower":
            // Душевое стекло — то же чистое стекло (ClearGlass): без бликов ламп и молочной пелены, чуть заметный тон.
            let glass = ClearGlass.material(opacity: 0.14, tint: UIColor(red: 0.62, green: 0.70, blue: 0.70, alpha: 1))
            add(box(w, 0.04, d, ceramic, at: SCNVector3(0, 0.02, 0), chamfer: 0.01))
            add(box(min(0.6, w * 0.7), 0.005, 0.06, chrome, at: SCNVector3(0, 0.043, Float(-d / 2 + 0.1))))
            add(box(w, 1.95, 0.008, glass, at: SCNVector3(0, 1.015, Float(d / 2 - 0.004))))
            add(box(w, 0.025, 0.025, dark, at: SCNVector3(0, 2.0, Float(d / 2 - 0.004))))
            for side in [-1.0, 1.0] { add(box(0.022, 1.96, 0.022, dark, at: SCNVector3(Float(side * Double(w / 2 - 0.011)), 1.02, Float(d / 2 - 0.004)))) }
            let headY = Float(min(2.12, ceiling - 0.15))
            add(cylinder(0.12, 0.012, chrome, at: SCNVector3(0, headY, Float(-d / 2 + 0.28))))
            add(box(0.02, 0.02, 0.28, chrome, at: SCNVector3(0, headY + 0.015, Float(-d / 2 + 0.14))))
            add(box(0.1, 0.13, 0.05, chrome, at: SCNVector3(0, 1.1, Float(-d / 2 + 0.025)), chamfer: 0.01))
        case "bathtub":
            add(box(w, 0.56, d, ceramic, at: SCNVector3(0, 0.28, 0), chamfer: 0.04))
            add(box(w - 0.14, 0.03, d - 0.14, material(UIColor(red: 0.86, green: 0.93, blue: 0.97, alpha: 1), roughness: 0.08), at: SCNVector3(0, 0.55, 0), chamfer: 0.04))
            add(cylinder(0.018, 0.2, chrome, at: SCNVector3(Float(w / 2 - 0.15), 0.66, Float(-d / 2 + 0.05))))
            add(box(0.03, 0.025, 0.14, chrome, at: SCNVector3(Float(w / 2 - 0.15), 0.76, Float(-d / 2 + 0.11))))
        case "washer":
            let height: CGFloat = 0.85
            add(box(w, height, d, material(UIColor(white: 0.96, alpha: 1), roughness: 0.3), at: SCNVector3(0, Float(height / 2), 0), chamfer: 0.02))
            let radius = min(w, height) * 0.3
            let ring = cylinder(radius, 0.03, chrome, at: SCNVector3(0, Float(height * 0.44), Float(d / 2 + 0.012)))
            ring.eulerAngles.x = .pi / 2; add(ring)
            let door = cylinder(radius * 0.76, 0.036, material(UIColor(white: 0.18, alpha: 1), roughness: 0.08, metalness: 0.2), at: SCNVector3(0, Float(height * 0.44), Float(d / 2 + 0.014)))
            door.eulerAngles.x = .pi / 2; add(door)
            add(box(w * 0.9, 0.07, 0.01, material(UIColor(white: 0.9, alpha: 1), roughness: 0.4), at: SCNVector3(0, Float(height - 0.07), Float(d / 2 + 0.005))))
        case "mirror":
            let thickness = max(0.02, min(d, 0.04))
            add(box(w, w > 1 ? 0.9 : 0.8, thickness, mirror, at: SCNVector3(0, 1.48, 0), chamfer: 0.005))
        case "towel":
            for side in [-1.0, 1.0] { add(cylinder(0.012, 0.75, chrome, at: SCNVector3(Float(side * Double(w / 2 - 0.02)), 1.22, 0))) }
            for index in 0..<6 { add(box(w, 0.016, 0.016, chrome, at: SCNVector3(0, Float(0.9 + Double(index) * 0.12), 0), chamfer: 0.008)) }
        case "boiler":
            add(cylinder(max(0.15, min(w, d) / 2), 0.8, ceramic, at: SCNVector3(0, Float(min(1.75, ceiling - 0.45)), 0)))
        case "accessory":
            add(box(0.08, 0.14, 0.06, chrome, at: SCNVector3(0, 0.75, 0), chamfer: 0.01))

        case "tv":
            add(box(max(w, 1.2), 0.45, 0.4, material(color, roughness: 0.6), at: SCNVector3(0, 0.225, 0), chamfer: 0.01))
            add(box(min(max(w, 1.0), 1.6), 0.75, 0.04, dark, at: SCNVector3(0, 0.95, Float(-d / 2 + 0.05)), chamfer: 0.01))
        case "plant":
            let pot = material(UIColor(red: 0.85, green: 0.82, blue: 0.76, alpha: 1), roughness: 0.8)
            let size = min(max(min(w, d), 0.3), 0.6)
            add(cylinder(size * 0.3, 0.4, pot, at: SCNVector3(0, 0.2, 0)))
            let leaves = material(UIColor(red: 0.27, green: 0.47, blue: 0.27, alpha: 1), roughness: 0.9)
            for (index, offset) in [(0.0, 0.0), (0.12, 0.08), (-0.1, -0.06)].enumerated() {
                let sphere = SCNSphere(radius: size * 0.42 - CGFloat(index) * 0.04)
                sphere.materials = [leaves]
                let leaf = SCNNode(geometry: sphere)
                leaf.position = SCNVector3(Float(offset.0), Float(0.75 + Double(index) * 0.2), Float(offset.1))
                add(leaf)
            }

        // Lights: where they really hang — never a 1.5 m lamp in the middle of a bathroom
        case "pendant":
            let drop = min(0.7, max(0.3, ceiling - 2.05))
            add(cylinder(0.004, drop, dark, at: SCNVector3(0, Float(ceiling - drop / 2), 0)))
            let shade = SCNCone(topRadius: 0.05, bottomRadius: 0.16, height: 0.2)
            shade.materials = [dark]
            let shadeNode = SCNNode(geometry: shade); shadeNode.position = SCNVector3(0, Float(ceiling - drop - 0.1), 0)
            shadeNode.name = "lamp"
            // Тёплый рассеиватель внутри абажура: светится мягко (≤ 0,3), без белого пятна.
            let diffuser = cylinder(0.13, 0.006, glowMaterial(0.28), at: SCNVector3(0, -0.085, 0))
            diffuser.name = "lamp"
            shadeNode.addChildNode(diffuser)
            add(shadeNode)
            light(70, at: SCNVector3(0, Float(ceiling - drop - 0.18), 0), reach: 3)
        case "sconce":
            add(box(0.1, 0.16, 0.04, dark, at: SCNVector3(0, 1.85, 0), chamfer: 0.01))
            let glow = cylinder(0.05, 0.12, glowMaterial(0.3), at: SCNVector3(0, 1.85, 0.06))
            glow.name = "lamp"
            add(glow)
            light(35, at: SCNVector3(0, 1.85, 0.15), reach: 2.2)
        case "floorlamp":
            add(cylinder(0.15, 0.03, dark, at: SCNVector3(0, 0.015, 0)))
            add(cylinder(0.012, 1.5, dark, at: SCNVector3(0, 0.75, 0)))
            let shade = SCNCone(topRadius: 0.12, bottomRadius: 0.22, height: 0.3)
            let shadeMaterial = Self.fabric(UIColor(red: 1, green: 0.95, blue: 0.85, alpha: 1))
            shadeMaterial.emission.contents = UIColor(red: 1, green: 0.86, blue: 0.66, alpha: 1)
            shadeMaterial.emission.intensity = 0.12
            shade.materials = [shadeMaterial]
            let shadeNode = SCNNode(geometry: shade); shadeNode.position = SCNVector3(0, 1.55, 0)
            shadeNode.name = "lamp"
            add(shadeNode)
            light(55, at: SCNVector3(0, 1.45, 0), reach: 2.6)
        case "hiddenlight":
            break // LED strips and spots: the ceiling spot grid already lights the room
        case "stairs":
            // Прямой марш: низ спереди (+z), верх — у задней кромки. Высота — подъём до пола этажа выше (или из концепции,
            // иначе потолок); ступеней — по 17,5 см, верхняя проступь вровень с полом наверху (а не «в потолок»).
            let total = max(0.5, rise ?? given ?? ceiling)
            let steps = HouseStack.steps(rise: Double(total))
            let riser = total / CGFloat(steps)
            let tread = d / CGFloat(steps)
            for i in 0..<steps {
                let top = CGFloat(i + 1) * riser
                let z = Float(d / 2 - tread * (CGFloat(i) + 0.5))
                add(box(w, top - 0.04, tread, white, at: SCNVector3(0, Float((top - 0.04) / 2), z), chamfer: 0.002))
                add(box(w + 0.02, 0.04, tread + 0.02, wood, at: SCNVector3(0, Float(top - 0.02), z), chamfer: 0.006))
            }
            let slope = (d * d + total * total).squareRoot()
            let angle = Float(atan2(total, d))
            let rails = SCNNode()
            rails.name = "stairRail"
            // Открытая сторона: тетива, стойки на каждой ступени и поручень на 0,9 м над линией ступеней.
            for (open, sign) in [(openLeft, CGFloat(-1)), (openRight, CGFloat(1))] where open {
                let x = sign * (w / 2 + 0.02)
                let stringer = box(0.04, 0.3, slope, white, at: SCNVector3(Float(x), Float(total / 2 - 0.08), 0), chamfer: 0.004)
                stringer.eulerAngles.x = angle
                rails.addChildNode(stringer)
                let handrail = box(0.05, 0.05, slope + 0.1, wood, at: SCNVector3(Float(x), Float(total / 2 + 0.9), 0), chamfer: 0.02)
                handrail.eulerAngles.x = angle
                rails.addChildNode(handrail)
                for i in 0..<steps {
                    let top = CGFloat(i + 1) * riser
                    let zc = d / 2 - tread * (CGFloat(i) + 0.5)
                    let pitch = (d / 2 - zc) / d * total
                    let length = max(0.3, pitch + 0.9 - top)
                    rails.addChildNode(cylinder(0.012, length, dark, at: SCNVector3(Float(x), Float(top + length / 2), Float(zc))))
                }
            }
            if !openLeft && !openRight {
                // Марш между стенами: поручень на стене справа.
                let handrail = box(0.05, 0.05, slope, dark, at: SCNVector3(Float(w / 2 - 0.04), Float(total / 2 + 0.9), 0), chamfer: 0.02)
                handrail.eulerAngles.x = angle
                rails.addChildNode(handrail)
            }
            add(rails)
        default: // decor, rug, anything else
            if lower.contains("ковёр") || lower.contains("ковер") || lower.contains("коврик") || kind == "decor" {
                // Ковёр — своим цветом (а не акцентным), ворс — как ткань.
                add(box(w, 0.015, d, Self.fabric(color), at: SCNVector3(0, 0.0075, 0), chamfer: 0.005))
            } else {
                let h = given.map { min(max($0, 0.1), 2.5) } ?? 0.5
                add(box(w, h, d, material(color, roughness: 0.7), at: SCNVector3(0, Float(h / 2), 0), chamfer: 0.03))
            }
        }
        return node
    }

    // MARK: Разрезы перекрытий

    /// Контур с отверстиями (проём лестницы в полу или потолке). Каждое отверстие обрезано контуром комнаты и обходится
    /// навстречу ему, заливка чётно‑нечётная — SCNShape делает настоящую дыру, а не перекрытие поверх.
    static func holedPath(_ outline: [PlanPoint], holes: [[PlanPoint]]) -> UIBezierPath {
        let path = UIBezierPath()
        guard outline.count >= 3 else { return path }
        func add(_ polygon: [PlanPoint]) {
            path.move(to: CGPoint(x: polygon[0].x, y: polygon[0].y))
            for point in polygon.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
            path.close()
        }
        add(outline)
        let outer = PlanMath.signedArea2(outline)
        for hole in holes {
            var cut = HouseStack.clip(outline, to: hole)
            let area = PlanMath.signedArea2(cut)
            // Пустое пересечение или дыра во всю комнату — перекрытие остаётся как есть.
            guard cut.count >= 3, abs(area) > 1e-4, abs(area) < abs(outer) - 1e-4 else { continue }
            if (area > 0) == (outer > 0) { cut.reverse() }
            add(cut)
        }
        path.usesEvenOddFillRule = true
        path.flatness = 0.01
        return path
    }

    /// Разрезы комнаты без дома (рендер, презентация, 3D комнаты): над своей лестницей — проём в потолке
    /// с запасом по высоте (`HouseStack.well`); пол над комнатой — на этаж выше.
    static func autoCuts(plan: FloorPlan, proposal: DesignProposal?, ceiling: Double) -> RoomCuts {
        var cuts = RoomCuts()
        guard let proposal else { return cuts }
        for item in proposal.furniture where (item.kind == "stairs" || item.model == "stairs") && item.asset == nil && !item.name.hasPrefix("Проём лестниц") {
            let storey = max(item.height ?? 0, ceiling + HouseStack.slab)
            let stair = HouseStack.stair(item, lower: 0, upper: 1)
            let hole = HouseStack.well(stair, ceiling: ceiling, storey: storey)
            guard hole.count >= 3, !HouseStack.clip(plan.floorPolygon.count >= 3 ? plan.floorPolygon : hole, to: hole).isEmpty else { continue }
            cuts.ceilingHoles.append(hole)
            cuts.storey = max(cuts.storey ?? 0, storey)
        }
        return cuts
    }

    /// Центр тяжести вершин многоугольника.
    static func centroid(_ polygon: [PlanPoint]) -> PlanPoint {
        guard !polygon.isEmpty else { return PlanPoint(x: 0, y: 0) }
        return polygon.reduce(PlanPoint(x: 0, y: 0)) { $0 + $1 } * (1 / Double(polygon.count))
    }

    // MARK: Мелочи «обжитого» дома (`LivedIn`)

    /// Повторяемое число 0…1 по месту предмета: оттенки книг, наклон подушки — одни и те же при каждой сборке.
    private static func jitter(_ item: LivedInItem, _ k: Int) -> CGFloat {
        let px = Int64((item.x * 1000).rounded()) &* 73_856_093
        let py = Int64((item.y * 1000).rounded()) &* 19_349_663
        var dice = LivedIn.Dice(UInt64(bitPattern: px ^ py ^ Int64(k)))
        return CGFloat(dice.next())
    }

    /// Одна мелочь на мебели примитивами (центр низа — в точке предмета, ширина по x, глубина по z, «лицо» к +z).
    static func decor(_ item: LivedInItem) -> SCNNode {
        let node = SCNNode()
        let w = CGFloat(max(0.02, item.width)), d = CGFloat(max(0.02, item.depth)), h = CGFloat(max(0.01, item.height))
        let color = UIColor(hexString: item.color) ?? UIColor(white: 0.8, alpha: 1)
        let ceramic = material(color, roughness: 0.35)
        let green = material(UIColor(red: 0.29, green: 0.40, blue: 0.23, alpha: 1), roughness: 0.8)
        let darkGreen = material(UIColor(red: 0.20, green: 0.31, blue: 0.18, alpha: 1), roughness: 0.8)
        let paper = material(UIColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1), roughness: 0.9)
        let spines: [UIColor] = [color, UIColor(red: 0.48, green: 0.31, blue: 0.23, alpha: 1), UIColor(red: 0.25, green: 0.35, blue: 0.42, alpha: 1),
                                 UIColor(red: 0.79, green: 0.72, blue: 0.61, alpha: 1), UIColor(red: 0.37, green: 0.42, blue: 0.31, alpha: 1),
                                 UIColor(red: 0.89, green: 0.86, blue: 0.81, alpha: 1), UIColor(red: 0.61, green: 0.24, blue: 0.20, alpha: 1)]
        switch item.kind {
        case .books:
            if h < 0.12 {
                // Стопка: книги лежат, каждая чуть сдвинута и повёрнута.
                var y: CGFloat = 0
                var k = 0
                while y < h - 0.01 {
                    let t = min(h - y, 0.025 + 0.02 * jitter(item, k))
                    let book = SCNNode()
                    book.position = SCNVector3(Float((jitter(item, k + 10) - 0.5) * 0.03), Float(y + t / 2), 0)
                    book.eulerAngles.y = Float((jitter(item, k + 20) - 0.5) * 0.3)
                    let bw = w * (0.8 + 0.2 * jitter(item, k + 30)), bd = d * (0.8 + 0.2 * jitter(item, k + 40))
                    book.addChildNode(box(bw, t, bd, material(spines[(k + Int(jitter(item, 99) * 7)) % spines.count], roughness: 0.75), at: SCNVector3(0, 0, 0), chamfer: 0.003))
                    book.addChildNode(box(bw - 0.012, t * 0.8, bd + 0.001, paper, at: SCNVector3(0.006, 0, 0), chamfer: 0.001))
                    node.addChildNode(book)
                    y += t
                    k += 1
                }
            } else {
                // Ряд: корешки разной высоты и толщины, последняя книга иногда наклонена.
                var x = -w / 2
                var k = 0
                while x < w / 2 - 0.015 {
                    let t = min(w / 2 - x, 0.018 + 0.026 * jitter(item, k))
                    let bh = h * (0.72 + 0.28 * jitter(item, k + 50))
                    let bd = d * (0.82 + 0.18 * jitter(item, k + 60))
                    let book = box(t, bh, bd, material(spines[(k + Int(jitter(item, 98) * 7)) % spines.count], roughness: 0.75),
                                   at: SCNVector3(Float(x + t / 2), Float(bh / 2), Float((d - bd) / 2)), chamfer: 0.002)
                    node.addChildNode(book)
                    x += t + 0.002
                    k += 1
                }
            }
        case .cushion:
            // Подушка: мягкий брусок, слегка завален к спинке.
            let cushion = SCNBox(width: w, height: h, length: d, chamferRadius: min(d, h) * 0.45)
            cushion.chamferSegmentCount = 6
            cushion.materials = [fabric(color)]
            let pillow = SCNNode(geometry: cushion)
            pillow.position = SCNVector3(0, Float(h / 2), 0)
            pillow.eulerAngles.x = -0.18 - Float(jitter(item, 1) * 0.12)
            pillow.eulerAngles.z = Float((jitter(item, 2) - 0.5) * 0.12)
            node.addChildNode(pillow)
        case .blanket:
            // Плед: сложенное полотно и скругление сгиба по краю.
            let cloth = fabric(color)
            node.addChildNode(box(w, h * 0.7, d, cloth, at: SCNVector3(0, Float(h * 0.35), 0), chamfer: min(h * 0.3, 0.012)))
            let fold = SCNCylinder(radius: h / 2, height: w)
            fold.materials = [cloth]
            let foldNode = SCNNode(geometry: fold)
            foldNode.eulerAngles.z = .pi / 2
            foldNode.position = SCNVector3(0, Float(h / 2), Float(d / 2 - h / 2))
            node.addChildNode(foldNode)
        case .vase:
            // Ваза: тело, горлышко и несколько веток.
            let r = min(w, d) / 2
            let body = SCNCylinder(radius: r * 0.9, height: h * 0.55)
            body.materials = [ceramic]
            node.addChildNode({ let n = SCNNode(geometry: body); n.position = SCNVector3(0, Float(h * 0.275), 0); return n }())
            let shoulder = SCNSphere(radius: r * 0.9)
            shoulder.segmentCount = 24
            shoulder.materials = [ceramic]
            let shoulderNode = SCNNode(geometry: shoulder)
            shoulderNode.scale = SCNVector3(1, 0.45, 1)
            shoulderNode.position = SCNVector3(0, Float(h * 0.55), 0)
            node.addChildNode(shoulderNode)
            node.addChildNode(cylinder(r * 0.35, h * 0.2, ceramic, at: SCNVector3(0, Float(h * 0.68), 0)))
            let twig = material(UIColor(red: 0.36, green: 0.27, blue: 0.19, alpha: 1), roughness: 0.85)
            for k in 0..<3 {
                let length = h * (0.5 + 0.35 * jitter(item, k))
                let stem = SCNCylinder(radius: 0.003, height: length)
                stem.materials = [twig]
                let stemNode = SCNNode(geometry: stem)
                stemNode.pivot = SCNMatrix4MakeTranslation(0, -Float(length / 2), 0)
                stemNode.position = SCNVector3(0, Float(h * 0.7), 0)
                stemNode.eulerAngles = SCNVector3(Float((jitter(item, k + 5) - 0.5) * 0.7), 0, Float((CGFloat(k) - 1) * 0.3))
                node.addChildNode(stemNode)
                let leaf = SCNSphere(radius: 0.02)
                leaf.materials = [green]
                let leafNode = SCNNode(geometry: leaf)
                leafNode.scale = SCNVector3(1, 0.5, 1.6)
                leafNode.position = SCNVector3(0, Float(length * 0.8), 0)
                stemNode.addChildNode(leafNode)
            }
        case .bowl:
            // Миска: низкая чаша и фрукты в ней.
            let r = min(w, d) / 2
            let bowl = SCNTube(innerRadius: r * 0.88, outerRadius: r, height: h * 0.8)
            bowl.materials = [ceramic]
            node.addChildNode({ let n = SCNNode(geometry: bowl); n.position = SCNVector3(0, Float(h * 0.4), 0); return n }())
            node.addChildNode(cylinder(r * 0.88, 0.008, ceramic, at: SCNVector3(0, 0.006, 0)))
            let fruits: [UIColor] = [UIColor(red: 0.85, green: 0.55, blue: 0.18, alpha: 1), UIColor(red: 0.62, green: 0.70, blue: 0.25, alpha: 1), UIColor(red: 0.72, green: 0.20, blue: 0.16, alpha: 1)]
            for k in 0..<3 {
                let fr = r * 0.32
                let fruit = SCNSphere(radius: fr)
                fruit.materials = [material(fruits[k], roughness: 0.45)]
                let angle = Float(k) * 2.1 + Float(jitter(item, k) * 0.6)
                let fruitNode = SCNNode(geometry: fruit)
                fruitNode.position = SCNVector3(cos(angle) * Float(r * 0.4), Float(fr + 0.01), sin(angle) * Float(r * 0.4))
                node.addChildNode(fruitNode)
            }
        case .plant:
            // Растение: кашпо, земля и крона из нескольких «облаков» листвы.
            let r = min(w, d) / 2
            let potHeight = h * 0.38
            let pot = SCNCylinder(radius: r * 0.72, height: potHeight)
            pot.materials = [ceramic]
            node.addChildNode({ let n = SCNNode(geometry: pot); n.position = SCNVector3(0, Float(potHeight / 2), 0); return n }())
            node.addChildNode(cylinder(r * 0.66, 0.01, material(UIColor(red: 0.22, green: 0.17, blue: 0.13, alpha: 1), roughness: 0.95), at: SCNVector3(0, Float(potHeight - 0.01), 0)))
            for k in 0..<5 {
                let lr = r * (0.45 + 0.25 * jitter(item, k))
                let leaf = SCNSphere(radius: lr)
                leaf.segmentCount = 16
                leaf.materials = [k % 2 == 0 ? green : darkGreen]
                let angle = Float(k) * 1.3 + Float(jitter(item, k + 7))
                let spread: Float = k == 0 ? 0 : Float(r * 0.4)
                let leafNode = SCNNode(geometry: leaf)
                leafNode.scale = SCNVector3(1, 0.8, 1)
                let rise: CGFloat = k == 0 ? 0.6 : 0.35 + 0.2 * jitter(item, k + 3)
                leafNode.position = SCNVector3(cos(angle) * spread, Float(potHeight + (h - potHeight) * rise), sin(angle) * spread)
                node.addChildNode(leafNode)
            }
        case .towel:
            // Полотенце: сложено пополам — полотно и мягкий сгиб сверху.
            let cloth = fabric(color)
            node.addChildNode(box(w, h, d, cloth, at: SCNVector3(0, Float(h / 2), 0), chamfer: min(d * 0.45, 0.02)))
            let fold = SCNCylinder(radius: d / 2, height: w)
            fold.materials = [cloth]
            let foldNode = SCNNode(geometry: fold)
            foldNode.eulerAngles.z = .pi / 2
            foldNode.position = SCNVector3(0, Float(h - d / 2), 0)
            node.addChildNode(foldNode)
        case .frame:
            // Картина: рама, паспарту и принт, «лицом» в комнату (+z).
            let frameMaterial = material(color, roughness: 0.55)
            node.addChildNode(box(w, h, d, frameMaterial, at: SCNVector3(0, Float(h / 2), 0), chamfer: 0.004))
            let mat = SCNPlane(width: w - 0.05, height: h - 0.05)
            mat.materials = [material(UIColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1), roughness: 0.9)]
            let matNode = SCNNode(geometry: mat)
            matNode.position = SCNVector3(0, Float(h / 2), Float(d / 2 + 0.001))
            node.addChildNode(matNode)
            let art = SCNPlane(width: max(0.05, w - 0.16), height: max(0.05, h - 0.16))
            let printMaterial = material(.white, roughness: 0.85)
            printMaterial.diffuse.contents = artPrints[Int(jitter(item, 3) * CGFloat(artPrints.count)) % artPrints.count]
            art.materials = [printMaterial]
            let artNode = SCNNode(geometry: art)
            artNode.position = SCNVector3(0, Float(h / 2), Float(d / 2 + 0.002))
            node.addChildNode(artNode)
        case .lamp:
            // Настольная лампа: основание, ножка и тканевый абажур с мягким тёплым свечением.
            let r = min(w, d) / 2
            let metal = material(UIColor(red: 0.72, green: 0.60, blue: 0.42, alpha: 1), roughness: 0.3, metalness: 0.85)
            node.addChildNode(cylinder(r * 0.55, 0.02, metal, at: SCNVector3(0, 0.01, 0)))
            node.addChildNode(cylinder(0.008, h * 0.62, metal, at: SCNVector3(0, Float(h * 0.31), 0)))
            let shade = SCNCone(topRadius: r * 0.62, bottomRadius: r, height: h * 0.4)
            let cloth = fabric(UIColor(red: 0.95, green: 0.92, blue: 0.86, alpha: 1))
            cloth.emission.contents = UIColor(red: 1, green: 0.86, blue: 0.66, alpha: 1)
            cloth.emission.intensity = 0.15
            cloth.isDoubleSided = true
            shade.materials = [cloth]
            let shadeNode = SCNNode(geometry: shade)
            shadeNode.position = SCNVector3(0, Float(h * 0.8), 0)
            node.addChildNode(shadeNode)
        case .tray:
            // Поднос: дно и низкий бортик.
            var luma: CGFloat = 0
            color.getWhite(&luma, alpha: nil)
            let tray = material(color, roughness: 0.45, metalness: luma < 0.35 ? 0 : 0.3)
            node.addChildNode(box(w, 0.008, d, tray, at: SCNVector3(0, 0.004, 0), chamfer: 0.003))
            let rim = max(0.012, h)
            node.addChildNode(box(w, rim, 0.008, tray, at: SCNVector3(0, Float(rim / 2), Float(d / 2 - 0.004)), chamfer: 0.002))
            node.addChildNode(box(w, rim, 0.008, tray, at: SCNVector3(0, Float(rim / 2), -Float(d / 2 - 0.004)), chamfer: 0.002))
            node.addChildNode(box(0.008, rim, d, tray, at: SCNVector3(Float(w / 2 - 0.004), Float(rim / 2), 0), chamfer: 0.002))
            node.addChildNode(box(0.008, rim, d, tray, at: SCNVector3(-Float(w / 2 - 0.004), Float(rim / 2), 0), chamfer: 0.002))
        }
        let placed = node.flattenedClone()
        placed.position = SCNVector3(Float(item.x), Float(item.base), Float(item.y))
        placed.eulerAngles.y = -Float(item.rotation * .pi / 180)
        placed.castsShadow = true
        return placed
    }

    /// Принты для картин: спокойная абстракция (пятна, линия горизонта) в приглушённых тонах — не текст и не лица.
    static let artPrints: [UIImage] = {
        let schemes: [[UIColor]] = [
            [UIColor(red: 0.91, green: 0.87, blue: 0.80, alpha: 1), UIColor(red: 0.76, green: 0.55, blue: 0.40, alpha: 1), UIColor(red: 0.33, green: 0.38, blue: 0.36, alpha: 1)],
            [UIColor(red: 0.86, green: 0.88, blue: 0.86, alpha: 1), UIColor(red: 0.47, green: 0.56, blue: 0.58, alpha: 1), UIColor(red: 0.80, green: 0.70, blue: 0.52, alpha: 1)],
            [UIColor(red: 0.93, green: 0.90, blue: 0.85, alpha: 1), UIColor(red: 0.21, green: 0.22, blue: 0.24, alpha: 1), UIColor(red: 0.69, green: 0.40, blue: 0.31, alpha: 1)],
        ]
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return schemes.enumerated().map { index, colors in
            UIGraphicsImageRenderer(size: CGSize(width: 256, height: 320), format: format).image { context in
                let c = context.cgContext
                colors[0].setFill(); c.fill(CGRect(x: 0, y: 0, width: 256, height: 320))
                switch index {
                case 0:
                    colors[1].withAlphaComponent(0.9).setFill(); c.fillEllipse(in: CGRect(x: 40, y: 60, width: 150, height: 150))
                    colors[2].withAlphaComponent(0.85).setFill(); c.fill(CGRect(x: 0, y: 230, width: 256, height: 90))
                case 1:
                    colors[1].setFill(); c.fill(CGRect(x: 0, y: 170, width: 256, height: 150))
                    colors[2].withAlphaComponent(0.8).setFill(); c.fillEllipse(in: CGRect(x: 150, y: 50, width: 70, height: 70))
                default:
                    colors[1].setStroke(); c.setLineWidth(6)
                    c.move(to: CGPoint(x: 30, y: 250)); c.addCurve(to: CGPoint(x: 226, y: 90), control1: CGPoint(x: 90, y: 60), control2: CGPoint(x: 160, y: 300)); c.strokePath()
                    colors[2].withAlphaComponent(0.85).setFill(); c.fillEllipse(in: CGRect(x: 60, y: 70, width: 60, height: 60))
                }
            }
        }
    }()

    /// Вид за окном комнаты отдельно: мягкое небо, дымка у горизонта и размытая зелень — светло, но не «выбито».
    static let daylightImage: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image { context in
            let c = context.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let colors = [UIColor(red: 0.72, green: 0.80, blue: 0.88, alpha: 1).cgColor, UIColor(red: 0.86, green: 0.89, blue: 0.91, alpha: 1).cgColor,
                          UIColor(red: 0.80, green: 0.83, blue: 0.80, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.55, 1]) {
                c.drawLinearGradient(gradient, start: CGPoint(x: 128, y: 0), end: CGPoint(x: 128, y: 256), options: [])
            }
            // Размытая полоса деревьев и газон.
            for k in 0..<14 {
                let x = CGFloat(k) * 20 - 10, r = 26 + CGFloat((k * 37) % 17)
                UIColor(red: 0.42, green: 0.52, blue: 0.40, alpha: 0.35).setFill()
                c.fillEllipse(in: CGRect(x: x, y: 150 - r * 0.6, width: r * 1.6, height: r * 1.4))
            }
            UIColor(red: 0.58, green: 0.66, blue: 0.50, alpha: 0.75).setFill()
            c.fill(CGRect(x: 0, y: 196, width: 256, height: 60))
        }
    }()

    // MARK: Scene

    private static func pointInPolygon(_ point: PlanPoint, _ polygon: [PlanPoint]) -> Bool {
        guard polygon.count >= 3 else { return true }
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > point.y) != (b.y > point.y), point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// `walk` — для 3D‑прогулки: стекло прозрачное (за окном — улица сцены), двери распахнуты к стене, свет без теней и
    /// с именами — прогулка включает его по комнатам. `body` — стены с учётом соседних комнат квартиры.
    /// `cuts` — разрезы перекрытий дома (проём над лестницей, ограждение, подъём этажа); nil — по лестнице в самой комнате.
    /// `livedIn` — мелочи на мебели (`LivedIn`): книги, подушки, плед, ваза, полотенца, картина.
    /// Имена узлов — классы точного эскиза для ИИ (`RenderSketch.semantic`): floor, threshold, walkSlab, ceiling, wellLiner,
    /// wall, trim, glass, frame, door, lamp, furniture-<i>, decor-<i>, stairRail, terrain.
    static func scene(plan: FloorPlan, proposal original: DesignProposal?, mode: Room3DViewMode = .interior, viewpoint: Int = 0, shot: InteriorShot? = nil,
                      walk: Bool = false, body bodyOverride: WallBody? = nil, cuts: RoomCuts? = nil, livedIn: Bool = false) -> SCNScene {
        let scene = SCNScene()
        // Items are always placed inside the scanned outline (no furniture behind a wall).
        let proposal = original?.placed(in: plan)
        // Interior: dark neutral background — seen only through an opening into a room that is not built (a bright
        // "sky" there makes the image AI invent windows). Windows of a room on its own look into a daylight box
        // (`daylightBox` below), so neither the sketch nor its exact-3D fallback ever shows a grey or black window.
        scene.background.contents = mode == .interior ? UIColor(white: 0.18, alpha: 1) : UIColor(red: 0.90, green: 0.90, blue: 0.89, alpha: 1)
        // Свет окружения в комнате — нейтральный «зонд» (тёплый верх, серый пол), а не ровная заливка: без оливковых пятен.
        scene.lightingEnvironment.contents = mode == .interior ? interiorProbe(evening: false) : UIColor(white: 0.6, alpha: 1)
        scene.lightingEnvironment.intensity = mode == .interior ? 0.55 : 0.8
        let palette = proposal?.palette.compactMap { Color(hex: $0) }.map { UIColor($0) } ?? []
        let wallColor = UIColor(hexString: proposal?.walls.color ?? "") ?? palette.first ?? UIColor(red: 0.93, green: 0.91, blue: 0.87, alpha: 1)
        let floorBase = UIColor(hexString: proposal?.floor.color ?? "") ?? (palette.count > 1 ? palette[1] : UIColor(red: 0.74, green: 0.60, blue: 0.45, alpha: 1))
        let ceilingColor = UIColor(hexString: proposal?.ceiling.color ?? "") ?? UIColor(white: 0.97, alpha: 1)
        let accent = palette.count > 3 ? palette[3] : UIColor(Theme.Day.orange)
        let wallHeight = CGFloat(max(2.2, min(plan.ceilingHeight, 8)))  // до 8 м: второй свет, гараж, мастерская
        // Разрезы перекрытий: из дома (прогулка) или по своей лестнице (комната отдельно — проём и «шахта» над маршем).
        // Комната отдельно — без стен квартиры и не прогулка (рендер, презентация, 3D комнаты). Этаж дома в студии
        // и прогулка без дома передают стены: у них ни своего проёма с шахтой, ни картинок за окнами — как раньше.
        let standalone = bodyOverride == nil && !walk
        let ownCuts = cuts == nil && standalone
        let cut = cuts ?? (standalone ? autoCuts(plan: plan, proposal: proposal, ceiling: Double(wallHeight)) : RoomCuts())

        @discardableResult func put(_ node: SCNNode, _ name: String) -> SCNNode {
            node.name = name
            // Стекло окон и дверей (ClearGlass) — после всего непрозрачного, перед стеклом фасада (1001): прозрачные слои
            // всегда в одном порядке, стекло только тонирует то, что за ним.
            if name == "glass" { node.renderingOrder = 1000 }
            scene.rootNode.addChildNode(node)
            return node
        }

        // Floor with wooden planks (or tiles); the stairwell from below is a real hole.
        let b = plan.bounds
        let outline = plan.floorPolygon.count >= 3 ? plan.floorPolygon : [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
        let floorShape = SCNShape(path: holedPath(outline, holes: cut.floorHoles), extrusionDepth: 0.04)
        let floorMaterial = material(.white, roughness: 0.5)
        // The floor of the concept: porcelain tiles (bathroom, kitchen, stone) or wooden planks — the photo AI keeps what it sees.
        let tiledFloor = DrawingsPDF.isTiledFloor(RoomKind.detect(plan: plan, proposal: proposal), proposal?.floor)
        // Прогулка снимается и в 4K: пол — 1536 точек на текстуру на любом iPhone (иначе — как у экрана).
        let textureScale: CGFloat? = walk ? 3 : nil
        // Картинки пола запоминаем: пороги (`floorStrip`) собирают из них свой материал.
        var floorPicture: UIImage = tiledFloor ? tileTexture(base: floorBase, scale: textureScale) : woodTexture(base: floorBase, scale: textureScale)
        var floorRelief: UIImage? = tiledFloor ? groutNormal : plankNormal
        floorMaterial.diffuse.contents = floorPicture
        floorMaterial.diffuse.wrapS = .repeat; floorMaterial.diffuse.wrapT = .repeat
        // SCNShape maps the texture once over the floor's box: repeat it by metres on each axis (no stretched planks):
        // one texture ≈ 1.6 m of planks (≈ 20 cm wide) or 2.4 m of tiles (4 × 600 mm).
        let span = tiledFloor ? 2.4 : 1.6
        let floorRepeat = SCNMatrix4MakeScale(Float(max(0.3, (b.maxX - b.minX) / span)), Float(max(0.3, (b.maxY - b.minY) / span)), 1)
        floorMaterial.diffuse.contentsTransform = floorRepeat
        // Фаска досок или швы плитки — рельефом, по той же раскладке, что и рисунок.
        floorMaterial.normal.contents = floorRelief
        floorMaterial.normal.intensity = tiledFloor ? 0.6 : 0.5
        floorMaterial.normal.wrapS = .repeat; floorMaterial.normal.wrapT = .repeat
        floorMaterial.normal.contentsTransform = floorRepeat
        floorMaterial.roughness.contents = tiledFloor ? 0.42 : 0.52
        // Пол, выбранный в «Отделке» (фото пола или свой материал): картинка образца, повтор — по его размеру.
        if let pattern = proposal?.floor.pattern, !pattern.isEmpty, let photo = UserMaterialFiles.image(pattern) ?? SurfaceArt.photoImage(pattern) {
            let span = UserMaterialFiles.material(pattern)?.sizeMeters ?? CGSize(width: 2, height: 2)
            floorPicture = photo
            floorRelief = nil
            floorMaterial.diffuse.contents = photo
            floorMaterial.diffuse.contentsTransform = SCNMatrix4MakeScale(Float((b.maxX - b.minX) / span.width), Float((b.maxY - b.minY) / span.height), 1)
            floorMaterial.normal.contents = nil
        }
        floorShape.materials = [floorMaterial]
        let floor = SCNNode(geometry: floorShape)
        floor.eulerAngles.x = .pi / 2
        put(floor, "floor")

        // Ceiling (interior view only); над лестницей — проём.
        let ceilingMaterial = material(ceilingColor, roughness: 0.95)
        if mode == .interior {
            let ceilingShape = SCNShape(path: holedPath(outline, holes: cut.ceilingHoles), extrusionDepth: 0.02)
            ceilingShape.materials = [ceilingMaterial]
            let ceiling = SCNNode(geometry: ceilingShape)
            ceiling.eulerAngles.x = .pi / 2
            ceiling.position.y = Float(wallHeight + 0.02)
            put(ceiling, "ceiling")
        }

        // Walls, skirting, doors, windows
        let height = mode == .interior ? wallHeight : wallHeight * (mode == .overhead ? 0.4 : 0.45)
        let wallMaterial = material(wallColor, roughness: 0.92)
        wallMaterial.normal.contents = plasterNormal // subtle plaster relief, visible in raking light
        wallMaterial.normal.intensity = 0.25
        wallMaterial.normal.wrapS = .repeat; wallMaterial.normal.wrapT = .repeat
        wallMaterial.normal.contentsTransform = SCNMatrix4MakeScale(4, 4, 1)
        // Отделка с рисунком (обои, плитка, рейки, кирпич, камень) вместо краски: стены — с текстурой в метрах.
        let wallFinish = WallFinishCatalog.finish(proposal?.walls.pattern)
        if let wallFinish {
            // Обои, белёный кирпич и мрамор — цветом стены (фото мрамора серое: без цвета белая плитка выходила тёмной).
            let tinted = wallFinish.kind == .wallpaper || ["brick-white", "tile-marble", "marble"].contains(wallFinish.id)
            WallFinishCatalog.apply(wallFinish, base: tinted ? UIColor(hexString: proposal?.walls.color ?? "") : nil, to: wallMaterial)
        }
        let skirting = material(proposal?.skirting.flatMap { UIColor(hexString: $0) } ?? UIColor(white: 0.96, alpha: 1), roughness: 0.6)
        // The scanned line is the inner face of the wall: the wall goes outward with mitred corners (`WallBody`), the same
        // as on the drawings, so furniture stands against the wall and not inside it. Doors and windows are real
        // openings with reveals; the glass and the door leaf sit inside the wall.
        let body = bodyOverride ?? WallBody(plan: plan)
        /// `underside` — своя отделка нижнего торца (с поворотом на π/2 передний торец SCNShape смотрит вниз).
        @discardableResult func prism(_ polygon: [PlanPoint], from bottom: CGFloat, to top: CGFloat, _ materialValue: SCNMaterial, name: String = "wall",
                                      underside: SCNMaterial? = nil) -> SCNNode? {
            guard top - bottom > 0.005, polygon.count >= 3 else { return nil }
            if wallFinish != nil, materialValue === wallMaterial {
                guard let node = meterPrism(polygon, from: bottom, to: top, material: materialValue) else { return nil }
                return put(node, name)
            }
            let path = UIBezierPath()
            path.move(to: CGPoint(x: polygon[0].x, y: polygon[0].y))
            for point in polygon.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
            path.close()
            let shape = SCNShape(path: path, extrusionDepth: top - bottom)
            shape.materials = underside.map { [$0, materialValue, materialValue] } ?? [materialValue]
            let node = SCNNode(geometry: shape)
            node.eulerAngles.x = .pi / 2
            node.position.y = Float((bottom + top) / 2)
            return put(node, name)
        }
        /// A band along the inner face of a wall, `depth` metres into the room.
        func band(_ a: PlanPoint, _ b: PlanPoint, outward: PlanPoint, depth: Double, from bottom: CGFloat, to top: CGFloat, _ materialValue: SCNMaterial, name: String = "trim") {
            let inward = outward * -depth
            prism([a, b, b + inward, a + inward], from: bottom, to: top, materialValue, name: name)
        }
        /// A slab inside the wall thickness, between `near` and `far` (0 — inner face, 1 — outer face; negative — into the room).
        @discardableResult func slab(_ gap: WallBody.Gap, near: Double, far: Double, from bottom: CGFloat, to top: CGFloat, _ materialValue: SCNMaterial, name: String) -> SCNNode? {
            let a = gap.outward * (gap.thickness * near), b = gap.outward * (gap.thickness * far)
            return prism([gap.innerStart + a, gap.innerEnd + a, gap.innerEnd + b, gap.innerStart + b], from: bottom, to: top, materialValue, name: name)
        }
        /// Брусок в проёме: от `s0` до `s1` м вдоль проёма (от его начала), между `near` и `far` долями толщины стены.
        func bar(_ gap: WallBody.Gap, _ s0: Double, _ s1: Double, near: Double, far: Double, from bottom: CGFloat, to top: CGFloat, _ materialValue: SCNMaterial, name: String) {
            let width = gap.innerStart.distance(to: gap.innerEnd)
            guard width > 1e-6, s1 - s0 > 0.002 else { return }
            let u = (gap.innerEnd - gap.innerStart) * (1 / width)
            let a = gap.innerStart + u * s0, c = gap.innerStart + u * s1
            let n = gap.outward * (gap.thickness * near), f = gap.outward * (gap.thickness * far)
            prism([a + n, c + n, c + f, a + f], from: bottom, to: top, materialValue, name: name)
        }

        // Дверь между двумя комнатами есть в обеих — полотно рисует одна (та, чья стена смотрит на +x, иначе на +y).
        func owns(_ gap: WallBody.Gap) -> Bool { gap.outward.x > 1e-6 || (abs(gap.outward.x) <= 1e-6 && gap.outward.y > 0) }
        /// Наружная стена (а не половина перегородки с соседней комнатой). Дверь‑пенал — всегда внутренняя (дубовый
        /// порог), даже если сосед примыкает к стене лишь частью и стена получила полную толщину. «Межкомнатной» и
        /// «раздвижной» не верим: «Посчитать типовые» ставит межкомнатный тип и входной двери, а раздвижной бывает
        /// выход на террасу — у такой двери снаружи своё полотно и каменный порог (WalkExterior).
        func exterior(_ gap: WallBody.Gap) -> Bool {
            if gap.opening.door?.kind == .pocket { return false }
            return gap.thickness >= body.thickness - 1e-6
        }
        /// Полоса проёма шире самого проёма: на `side` м в откосы, на `inner` м в комнату (под пол) и на `outer` м за
        /// наружную грань стены. Порог и плита заходят под соседние детали, а не стыкуются с ними по одной линии: на
        /// общей кромке (пол — порог — плита — кладка) остаётся щель в волос, и в ней видна трава (frames:walkgeo «a»).
        func gapStrip(_ gap: WallBody.Gap, side: Double, inner: Double, outer: Double) -> [PlanPoint] {
            let width = gap.innerStart.distance(to: gap.innerEnd)
            let u = width > 1e-6 ? (gap.innerEnd - gap.innerStart) * (1 / width) : PlanPoint(x: 0, y: 0)
            let s = gap.innerStart - u * side, e = gap.innerEnd + u * side
            let i = gap.outward * -inner, o = gap.outward * (gap.thickness + outer)
            return [s + i, e + i, e + o, s + o]
        }
        /// Порог проёма: дальше в комнату (на 3 см под пол — он на 2 мм выше порога), в откосы на 1 см (под кладку).
        /// Наружу: у наружной стены — капельник на 3 см за фасад (полотно входной двери на петле в 4 см не задевает);
        /// у перегородки ту же дверь видят обе комнаты — та, что не рисует полотно, заводит порог на 1 см под порог
        /// соседа и на 1 мм ниже его (без мерцания совпадающих граней).
        func threshold(_ gap: WallBody.Gap) -> (polygon: [PlanPoint], top: CGFloat) {
            if exterior(gap) { return (polygon: gapStrip(gap, side: 0.01, inner: 0.03, outer: 0.03), top: 0.018) }
            if owns(gap) { return (polygon: gapStrip(gap, side: 0.01, inner: 0.03, outer: 0), top: 0.018) }
            return (polygon: gapStrip(gap, side: 0.01, inner: 0.03, outer: 0.01), top: 0.017)
        }
        // Плита под комнатой (и под стенами, и под порогами): ниже пола — бетон, а не трава. Над лестницей — проём.
        let concrete = material(UIColor(red: 0.30, green: 0.30, blue: 0.31, alpha: 1), roughness: 0.92)
        // Низ плиты −0,24: выше верха потолка этажа ниже (−0,27) и кровли‑перекрытия фасада (−0,25) — без совпадающих
        // граней; трава (−0,05) и земля (−0,08) всё равно под плитой.
        // Низ плиты — светлая штукатурка: снаружи он виден там, где под комнатой нет этажа (консоль над входной террасой,
        // навес) — светлый потолок‑софит, а не чёрная бетонная пещера. Изнутри дома его закрывает потолок этажа ниже.
        // Торцы и верх — бетон (под полом и в кладке их не видно).
        let soffit = material(UIColor(red: 0.86, green: 0.82, blue: 0.75, alpha: 1), roughness: 0.85)
        let slabShape = SCNShape(path: holedPath(outline, holes: cut.floorHoles), extrusionDepth: 0.205)
        slabShape.materials = [soffit, concrete, concrete]
        let slabNode = SCNNode(geometry: slabShape)
        slabNode.eulerAngles.x = .pi / 2
        slabNode.position.y = -0.1375
        put(slabNode, "walkSlab")
        for piece in body.pieces { prism(piece.polygon, from: -0.24, to: -0.035, concrete, name: "walkSlab", underside: soffit) }
        // Под проёмом — тоже под пол комнаты и в откосы; у перегородки — внахлёст под плиту соседа (на 1 мм ниже).
        for gap in body.gaps {
            let lap = !exterior(gap) && !owns(gap)
            prism(gapStrip(gap, side: 0.01, inner: 0.03, outer: lap ? 0.01 : 0), from: -0.24, to: lap ? -0.036 : -0.035, concrete, name: "walkSlab", underside: soffit)
        }

        // Карниз и облицовка проёма лестницы — цветом потолка, но не ярче 0,87: их верхние кромки смотрят в небо и на
        // солнце и без запаса уходили в чистый белый (пересвеченные линии по краю проёма).
        let cornice = material(Self.capped(ceilingColor, limit: 0.87), roughness: 0.9)
        // Плинтус и потолочный плинтус — как на скане или фото (высота, вынос); нет в деталях — 8 и 6 см.
        let skirtingSize = PlanFeatureNodes.skirting(plan), corniceSize = PlanFeatureNodes.cornice(plan)
        let skirtingTop = CGFloat(skirtingSize?.height ?? 0.08), skirtingDepth = skirtingSize?.depth ?? 0.015
        let corniceHeight = CGFloat(corniceSize?.height ?? 0.06), corniceDepth = corniceSize?.depth ?? 0.03
        // Ниши со скана — настоящие углубления в стене (кусок стены с нишей — из блоков).
        var builtFeatures = Set<UUID>()
        for piece in body.pieces {
            if let niche = PlanFeatureNodes.wallBlocks(piece, plan: plan, cut: Double(height)) {
                for block in niche.blocks { prism(block.polygon, from: CGFloat(block.bottom), to: CGFloat(block.top), wallMaterial) }
                for (a, b) in niche.skirting where a.distance(to: b) > 0.01 {
                    band(a, b, outward: piece.outward, depth: skirtingDepth, from: 0, to: skirtingTop, skirting)
                }
                builtFeatures.formUnion(niche.niches)
            } else {
                prism(piece.polygon, from: 0, to: height, wallMaterial)
                band(piece.innerStart, piece.innerEnd, outward: piece.outward, depth: skirtingDepth, from: 0, to: skirtingTop, skirting)
            }
            if mode == .interior { band(piece.innerStart, piece.innerEnd, outward: piece.outward, depth: corniceDepth, from: height - corniceHeight, to: height, cornice) }
            if piece.inner {
                // Перегородка стоит в комнате: плинтус и карниз — и на второй её стороне.
                band(piece.outerStart, piece.outerEnd, outward: piece.outward * -1, depth: skirtingDepth, from: 0, to: skirtingTop, skirting)
                if mode == .interior { band(piece.outerStart, piece.outerEnd, outward: piece.outward * -1, depth: corniceDepth, from: height - corniceHeight, to: height, cornice) }
            }
        }
        // Стекло — прозрачное, без свечения и без бликов: общее для всего приложения (ClearGlass, внизу файла).
        let glass = ClearGlass.material()
        // Белая отделка (подоконник, откосы коробки, наличники) — 0,86, а не 0,98: грани, обращённые вверх, под светом
        // неба и солнца не уходят в чистый белый (у HDR‑камеры прогулки whitePoint 1,6) — без пересвеченных полос.
        let frame = material(UIColor(white: 0.86, alpha: 1), roughness: 0.6)
        // Рамы окон без указанного типа — графитовый алюминий, как наличники фасада (тип окна — `windowLook`).
        let windowFrame = material(UIColor(red: 0.2, green: 0.2, blue: 0.21, alpha: 1), roughness: 0.45, metalness: 0.3)
        let doorMaterial = material(UIColor(red: 0.62, green: 0.48, blue: 0.34, alpha: 1), roughness: 0.55)
        let oak = material(UIColor(red: 0.6, green: 0.45, blue: 0.3, alpha: 1), roughness: 0.5)
        let stone = material(UIColor(red: 0.62, green: 0.6, blue: 0.57, alpha: 1), roughness: 0.85)
        let handle = material(UIColor(white: 0.2, alpha: 1), roughness: 0.35, metalness: 0.8)
        // Материалы по типам окон и дверей — по одному на вид (одинаковые рамы сливаются в одну геометрию).
        var looks: [String: SCNMaterial] = [:]
        func look(_ key: String, _ make: () -> SCNMaterial) -> SCNMaterial {
            if let known = looks[key] { return known }
            let made = make()
            looks[key] = made
            return made
        }
        func paint(_ color: UIColor, roughness: CGFloat, metalness: CGFloat) -> SCNMaterial {
            look("paint-\(SurfaceArt.hex(color))-\(roughness)-\(metalness)") { material(color, roughness: roughness, metalness: metalness) }
        }
        /// Полотно двери по типу: цвет и фактура материала; стекло — то же чистое стекло, что в окнах.
        func leafMaterial(_ spec: DoorSpec?) -> SCNMaterial {
            guard let spec else { return doorMaterial }
            if spec.material == .glass {
                return look("door-glass") { ClearGlass.material(opacity: 0.2, tint: UIColor(red: 0.80, green: 0.85, blue: 0.84, alpha: 1)) }
            }
            let leaf = Self.doorLeafLook(spec)
            return paint(leaf.color, roughness: leaf.roughness, metalness: leaf.metalness)
        }
        // Порог проёма — тем же полом, что в комнате (рисунок в метрах). Свой материал из тех же картинок, а не
        // `floorMaterial.copy()`: копия читает внутреннее состояние SceneKit, а при сборке в фоне его в это время
        // дописывает другой поток — так падали прогулка и дом в студии.
        func floorStrip(_ polygon: [PlanPoint]) -> SCNMaterial {
            let xs = polygon.map(\.x), ys = polygon.map(\.y)
            let w = (xs.max() ?? 0) - (xs.min() ?? 0), h = (ys.max() ?? 0) - (ys.min() ?? 0)
            let repeatStrip = SCNMatrix4MakeScale(Float(max(0.01, w / span)), Float(max(0.01, h / span)), 1)
            let strip = material(.white, roughness: 0.5)
            strip.diffuse.contents = floorPicture
            strip.diffuse.wrapS = .repeat; strip.diffuse.wrapT = .repeat
            strip.diffuse.contentsTransform = repeatStrip
            strip.normal.contents = floorRelief
            strip.normal.intensity = tiledFloor ? 0.6 : 0.5
            strip.normal.wrapS = .repeat; strip.normal.wrapT = .repeat
            strip.normal.contentsTransform = repeatStrip
            strip.roughness.contents = tiledFloor ? 0.42 : 0.52
            return strip
        }
        // Предметы на полу (контур в плане) — распахнутое полотно двери в них не ставим: не «сквозь» тумбу с раковиной.
        // Ковры и подсветка не мешают; не рисуемая кухня вне кухни — тоже.
        let leafKitchenHere = proposal.map { RoomKind.kitchenAllowed(RoomKind.detect(plan: plan, proposal: $0), text: [$0.roomPurpose, $0.title, plan.name].joined(separator: " ")) } ?? true
        let footprints: [[PlanPoint]] = (proposal?.furniture ?? []).compactMap { item in
            let lower = item.name.lowercased()
            if item.name.hasPrefix("Проём лестниц") || item.kind == "decor" || lower.contains("ковёр") || lower.contains("ковер") || lower.contains("коврик") { return nil }
            if FixtureModel.resolve(kind: item.kind, name: item.name) == "hiddenlight" { return nil }
            if item.asset == nil, !leafKitchenHere, RoomKind.isKitchenItem(model: item.model, name: item.name) { return nil }
            if (item.elevation ?? 0) > 2.0 { return nil }
            let r = item.rotation * .pi / 180
            let back = PlanPoint(x: sin(r), y: -cos(r)), side = PlanPoint(x: cos(r), y: sin(r))
            let center = PlanPoint(x: item.x, y: item.y), hw = max(0.03, item.width) / 2, hd = max(0.03, item.depth) / 2
            return [center - side * hw - back * hd, center + side * hw - back * hd, center + side * hw + back * hd, center - side * hw + back * hd]
        }
        /// Полотно (или пара полотен) между точками `a` и `c`, толщина — вектор `thickness`; стеклянное — без тени,
        /// алюминиевое — рама 7 см со стеклом. Ручка — у края `c` (если `handleAt`), на стороне `thickness`.
        func leafPanel(_ a: PlanPoint, _ c: PlanPoint, thickness: PlanPoint, from bottom: CGFloat, to top: CGFloat, spec: DoorSpec?, handleAt: Bool = true) {
            let length = a.distance(to: c)
            guard length > 0.05 else { return }
            let along = (c - a) * (1 / length)
            let leaf = leafMaterial(spec)
            if let spec, spec.material == .aluminium {
                // Рама из профиля и стекло между стойками.
                let rim = min(0.07, length / 4)
                let profile = paint(Self.doorLeafLook(spec).color, roughness: 0.45, metalness: 0.35)
                prism([a, a + along * rim, a + along * rim + thickness, a + thickness], from: bottom, to: top, profile, name: "door")
                prism([c - along * rim, c, c + thickness, c - along * rim + thickness], from: bottom, to: top, profile, name: "door")
                prism([a + along * rim, c - along * rim, c - along * rim + thickness, a + along * rim + thickness], from: bottom, to: bottom + 0.12, profile, name: "door")
                prism([a + along * rim, c - along * rim, c - along * rim + thickness, a + along * rim + thickness], from: top - 0.07, to: top, profile, name: "door")
                let pane = look("door-glass") { ClearGlass.material(opacity: 0.2, tint: UIColor(red: 0.80, green: 0.85, blue: 0.84, alpha: 1)) }
                let inset = thickness * 0.375, depth = thickness * 0.25
                prism([a + along * rim + inset, c - along * rim + inset, c - along * rim + inset + depth, a + along * rim + inset + depth],
                      from: bottom + 0.12, to: top - 0.07, pane, name: "glass")?.castsShadow = false
            } else {
                let node = prism([a, c, c + thickness, a + thickness], from: bottom, to: top, leaf, name: spec?.material == .glass ? "glass" : "door")
                if spec?.material == .glass { node?.castsShadow = false }
            }
            guard handleAt, length > 0.3 else { return }
            // Ручка у свободного края, на высоте 1 м.
            let width = thickness.length
            guard width > 1e-6 else { return }
            let out = thickness * (1 / width)
            let h0 = c - along * 0.05, h1 = c - along * 0.17
            prism([h0 + out * width, h1 + out * width, h1 + out * (width + 0.035), h0 + out * (width + 0.035)], from: 1.0, to: 1.025, handle, name: "door")
        }
        /// Открытое полотно (прогулка). Распашная: вдоль стены у петли (на 180°, проход свободен); места у стены нет —
        /// на 90° или насколько пускает мебель. Петля — с той стороны, где полотно не упирается ни в угол комнаты,
        /// ни в мебель (тумба с раковиной, шкаф), ни в соседний проём; полотно поворачивается, не проходя сквозь
        /// предметы. Двустворчатая — каждая створка у своей петли. Наружу (`opensOut`) — на 90° в соседнюю комнату.
        /// Лидар видел открытое полотно (`scanOpensOut`) — петли у начала двери и открывание, как на скане.
        func openLeaf(_ gap: WallBody.Gap, top: CGFloat, spec: DoorSpec?) {
            let width = gap.innerStart.distance(to: gap.innerEnd)
            guard width > 0.3 else { return }
            let u = (gap.innerEnd - gap.innerStart) * (1 / width)
            let others = body.gaps.filter { $0.innerStart.distance(to: gap.innerStart) > 1e-6 || $0.innerEnd.distance(to: gap.innerEnd) > 1e-6 }
                .map { gapStrip($0, side: 0.02, inner: 0.15, outer: 0) }
            let obstacles = footprints + others
            let pair = (spec?.leaves ?? 1) >= 2
            let leaf = pair ? (width - 0.03) / 2 - 0.0015 : width - 0.03
            // Наружу: от дальней грани перегородки (половина соседа — такая же) или наружной стены.
            let outward = spec?.opensOut ?? (gap.opening.scanOpensOut == true)
            let into = outward ? gap.outward : gap.outward * -1
            let face = outward ? gap.outward * (exterior(gap) ? gap.thickness : gap.thickness * 2) : PlanPoint(x: 0, y: 0)
            /// Полотно с петлёй у `jamb`, закрытое — вдоль `closed`; открыто на `angle` градусов.
            func pose(_ jamb: PlanPoint, _ closed: PlanPoint, _ angle: Double) -> (a: PlanPoint, d: PlanPoint, t: PlanPoint) {
                if angle >= 179.5 { return (a: jamb + face + into * 0.025, d: closed * -1, t: into) }
                let phi = angle * .pi / 180
                return (a: jamb + face + closed * 0.03, d: closed * cos(phi) + into * sin(phi), t: closed * sin(phi) - into * cos(phi))
            }
            func unobstructed(_ jamb: PlanPoint, _ closed: PlanPoint, _ angle: Double) -> Bool {
                let p = pose(jamb, closed, angle)
                let reach = leaf + 0.05
                let rect = [p.a + p.t * -0.04, p.a + p.d * reach + p.t * -0.04, p.a + p.d * reach + p.t * 0.08, p.a + p.t * 0.08]
                return !obstacles.contains { PlanMath.convexOverlap(rect, $0) }
            }
            func inside(_ jamb: PlanPoint, _ closed: PlanPoint, _ angle: Double) -> Bool {
                let p = pose(jamb, closed, angle)
                return stride(from: 0.1, through: leaf + 0.05, by: 0.1).allSatisfy { plan.contains(p.a + p.d * $0 + p.t * (angle >= 179.5 ? 0.12 : 0.02)) }
            }
            /// Насколько открывается полотно у этой петли: 180, иначе 90 или меньше (до 30°); nil — никак.
            func swing(_ jamb: PlanPoint, _ closed: PlanPoint) -> Double? {
                var reach = 0.0
                for angle in stride(from: 20.0, through: 180, by: 10) {
                    guard unobstructed(jamb, closed, angle) else { break }
                    reach = angle
                }
                if reach >= 180, inside(jamb, closed, 180) { return 180 }
                for angle in stride(from: min(reach, 90), through: 30, by: -10) where inside(jamb, closed, angle) { return angle }
                return nil
            }
            func draw(_ jamb: PlanPoint, _ closed: PlanPoint, _ angle: Double) {
                let p = pose(jamb, closed, angle)
                leafPanel(p.a, p.a + p.d * leaf, thickness: p.t * 0.04, from: 0.01, to: top - 0.01, spec: spec)
            }
            let start = (jamb: gap.innerStart, closed: u), end = (jamb: gap.innerEnd, closed: u * -1)
            // Петли со скана — у начала двери (`PlanSegment.start`): у того края проёма, что ближе к нему.
            let seen = gap.opening.scanOpensOut != nil
            let hinge = gap.innerStart.distance(to: gap.opening.start) <= gap.innerEnd.distance(to: gap.opening.start) ? start : end
            if outward {
                // Соседняя комната не видна этой сцене: створки — на 90°.
                for side in pair ? [start, end] : [seen ? hinge : start] { draw(side.jamb, side.closed, 90) }
                return
            }
            if pair {
                for side in [start, end] { draw(side.jamb, side.closed, swing(side.jamb, side.closed) ?? 90) }
                return
            }
            if seen {
                draw(hinge.jamb, hinge.closed, swing(hinge.jamb, hinge.closed) ?? 90)
                return
            }
            /// Просторно ли у полотна: в 25–30 см вокруг него нет мебели (при равном угле — петля подальше от мебели).
            func roomy(_ jamb: PlanPoint, _ closed: PlanPoint, _ angle: Double) -> Bool {
                let p = pose(jamb, closed, angle)
                let reach = leaf + 0.3
                let rect = [p.a + p.t * -0.25, p.a + p.d * reach + p.t * -0.25, p.a + p.d * reach + p.t * 0.3, p.a + p.t * 0.3]
                return !footprints.contains { PlanMath.convexOverlap(rect, $0) }
            }
            let options = [start, end].compactMap { side in
                swing(side.jamb, side.closed).map { (side: side, angle: $0, score: $0 + (roomy(side.jamb, side.closed, $0) ? 5 : 0)) }
            }
            if let best = options.max(by: { $0.score < $1.score }) {
                draw(best.side.jamb, best.side.closed, best.angle)
            } else {
                draw(start.jamb, start.closed, 90)
            }
        }
        /// Раздвижное полотно: на рейке над проёмом со стороны комнаты; открытое (прогулка) — отъехало вдоль стены туда,
        /// где стена свободна, закрытое — перекрывает проём с нахлёстом 5 см. Двустворчатое — створки в обе стороны.
        func slidingLeaf(_ gap: WallBody.Gap, top: CGFloat, spec: DoorSpec, open: Bool) {
            let width = gap.innerStart.distance(to: gap.innerEnd)
            guard width > 0.3 else { return }
            let u = (gap.innerEnd - gap.innerStart) * (1 / width)
            let into = gap.outward * -1
            let pair = spec.leaves >= 2
            let leaf = pair ? width / 2 + 0.05 : width + 0.1
            let others = body.gaps.filter { $0.innerStart.distance(to: gap.innerStart) > 1e-6 || $0.innerEnd.distance(to: gap.innerEnd) > 1e-6 }
                .map { gapStrip($0, side: 0.02, inner: 0.15, outer: 0) }
            /// Створка у края `jamb`, уезжает вдоль `away` (от проёма): свободна ли стена за краем.
            func parked(_ jamb: PlanPoint, _ away: PlanPoint) -> (PlanPoint, PlanPoint) {
                let a = jamb - away * 0.05 + into * 0.03
                return (a, a + away * leaf)
            }
            func fits(_ jamb: PlanPoint, _ away: PlanPoint) -> Bool {
                let (a, c) = parked(jamb, away)
                let rect = [a, c, c + into * 0.12, a + into * 0.12]
                return !(footprints + others).contains { PlanMath.convexOverlap(rect, $0) }
                    && stride(from: 0.1, through: leaf, by: 0.1).allSatisfy { plan.contains(a + away * $0 + into * 0.08) }
            }
            // Одна створка уезжает туда, где стена свободна (сначала — к началу проёма).
            let parkAtStart = pair || fits(gap.innerStart, u * -1) || !fits(gap.innerEnd, u)
            var spans: [(PlanPoint, PlanPoint)] = []
            if !open {
                if pair {
                    let middle = (gap.innerStart + gap.innerEnd) * 0.5
                    spans = [(gap.innerStart - u * 0.05 + into * 0.03, middle - u * 0.0015 + into * 0.03),
                             (gap.innerEnd + u * 0.05 + into * 0.03, middle + u * 0.0015 + into * 0.03)]
                } else if parkAtStart {
                    spans = [(gap.innerStart - u * 0.05 + into * 0.03, gap.innerEnd + u * 0.05 + into * 0.03)]
                } else {
                    spans = [(gap.innerEnd + u * 0.05 + into * 0.03, gap.innerStart - u * 0.05 + into * 0.03)]
                }
            } else if pair {
                spans = [parked(gap.innerStart, u * -1), parked(gap.innerEnd, u)].map { ($0.1, $0.0) }
            } else {
                let (a, c) = parkAtStart ? parked(gap.innerStart, u * -1) : parked(gap.innerEnd, u)
                spans = [(c, a)]
            }
            // Ручка‑скоба — у переднего края створки (второй точки пары: им створка закрывает проём).
            for (far, near) in spans { leafPanel(far, near, thickness: into * 0.04, from: 0.01, to: min(top + 0.03, height - 0.09), spec: spec) }
            // Рейка: над проёмом и над местом, куда уезжают створки.
            let reach = open || pair ? leaf + 0.05 : 0.1
            let r0 = gap.innerStart - u * reach, r1 = gap.innerEnd + u * reach
            let railTop = min(top + 0.1, height - 0.02)
            if railTop - top > 0.04 {
                prism([r0 + into * 0.005, r1 + into * 0.005, r1 + into * 0.08, r0 + into * 0.08], from: railTop - 0.06, to: railTop,
                      paint(UIColor(white: 0.24, alpha: 1), roughness: 0.5, metalness: 0.4), name: "door")
            }
        }
        let outsideCard = mode == .interior && standalone
        /// Комната отдельно (рендер, презентация, их запасной кадр): за окнами — «световой короб» с мягким небом и
        /// размытой природой: задник, две боковины, небо сверху и газон снизу. Любой луч сквозь окно (и наискось, мимо
        /// края задника) упирается в дневной вид, а не в тёмный фон сцены — ни серых и чёрных окон, ни разных видов в
        /// разных кадрах одной презентации (короб один и тот же). Окна одной стены рядом — в общем коробе. Короб не
        /// заходит в саму комнату (Г‑ и П‑образные комнаты): мельче и уже там, где за стеной снова комната.
        var daylightWindows: [(gap: WallBody.Gap, sill: CGFloat, top: CGFloat)] = []
        func daylightBox(_ group: [(gap: WallBody.Gap, sill: CGFloat, top: CGFloat)]) {
            guard let first = group.first else { return }
            let origin = first.gap.innerStart
            let length = first.gap.innerStart.distance(to: first.gap.innerEnd)
            guard length > 1e-6 else { return }
            let u = (first.gap.innerEnd - first.gap.innerStart) * (1 / length), o = first.gap.outward
            let lats = group.flatMap { [($0.gap.innerStart - origin).dot(u), ($0.gap.innerEnd - origin).dot(u)] }
            guard let lo = lats.min(), let hi = lats.max() else { return }
            let t = group.map { $0.gap.thickness }.max() ?? first.gap.thickness
            let low = Double(min(group.map { $0.sill }.min() ?? 0, 0)) - 0.8, high = Double(group.map { $0.top }.max() ?? 2.2) + 1.4
            func point(_ lateral: Double, _ out: Double) -> PlanPoint { origin + u * lateral + o * (t + out) }
            /// Полоса от наружной грани стены на `depth` м наружу против `lateral` — вне комнаты, с запасом 5 см (короб
            /// не ложится в плоскость внутренней грани соседнего крыла — без мерцания картинки и стены).
            func clear(_ lateral: Double, through depth: Double) -> Bool {
                (stride(from: 0.05, to: depth, by: 0.15).map { $0 } + [depth + 0.05]).allSatisfy { !pointInPolygon(point(lateral, $0), outline) }
            }
            var depth = 1.6
            while depth > 0.3, !(stride(from: lo, to: hi, by: 0.2).map { $0 } + [hi]).allSatisfy({ clear($0, through: depth) }) { depth -= 0.1 }
            var left = 0.0, right = 0.0
            while left < 1.7, clear(lo - left - 0.15, through: depth) { left += 0.1 }
            while right < 1.7, clear(hi + right + 0.15, through: depth) { right += 0.1 }
            let x0 = lo - left, x1 = hi + right
            func card(_ contents: Any, width: Double, height: Double) -> SCNNode {
                let plane = SCNPlane(width: CGFloat(max(0.05, width)), height: CGFloat(max(0.05, height)))
                let paint = SCNMaterial()
                paint.lightingModel = .constant
                paint.diffuse.contents = contents
                paint.isDoubleSided = true
                plane.materials = [paint]
                let node = SCNNode(geometry: plane)
                node.castsShadow = false
                return node
            }
            let middle = Float((low + high) / 2)
            let back = card(daylightImage, width: x1 - x0, height: high - low)
            let backAt = point((x0 + x1) / 2, depth)
            back.position = SCNVector3(Float(backAt.x), middle, Float(backAt.y))
            back.eulerAngles.y = Float(atan2(-u.y, u.x))
            put(back, "terrain")
            // Боковины: тот же вид той же высоты — линия деревьев и газона продолжается за угол короба.
            for lateral in [x0, x1] {
                let side = card(daylightImage, width: depth, height: high - low)
                let at = point(lateral, depth / 2)
                side.position = SCNVector3(Float(at.x), middle, Float(at.y))
                side.eulerAngles.y = Float(atan2(-o.y, o.x))
                put(side, "terrain")
            }
            // Небо сверху и газон снизу — цветами верха и низа картинки.
            let sky = UIColor(red: 0.72, green: 0.80, blue: 0.88, alpha: 1), lawn = UIColor(red: 0.64, green: 0.70, blue: 0.58, alpha: 1)
            for (y, colour) in [(high, sky), (low, lawn)] {
                let pivot = SCNNode()
                let at = point((x0 + x1) / 2, depth / 2)
                pivot.position = SCNVector3(Float(at.x), Float(y), Float(at.y))
                pivot.eulerAngles.y = Float(atan2(-u.y, u.x))
                let lid = card(colour, width: x1 - x0, height: depth)
                lid.eulerAngles.x = -.pi / 2
                pivot.addChildNode(lid)
                put(pivot, "terrain")
            }
        }
        for gap in body.gaps {
            let opening = gap.opening
            let width = gap.innerStart.distance(to: gap.innerEnd)
            let u = width > 1e-6 ? (gap.innerEnd - gap.innerStart) * (1 / width) : PlanPoint(x: 1, y: 0)
            let inward = gap.outward * -1
            let top: CGFloat
            switch opening.kind {
            case .window:
                // Sill height as scanned (French windows start low), 0.85 m when the scan did not say.
                let sill = min(CGFloat(max(0, opening.elevation ?? 0.85)), height - 0.15)
                top = min(opening.height > 0.3 ? sill + CGFloat(opening.height) : 2.2, height - 0.1)
                prism(gap.polygon, from: 0, to: sill, wallMaterial)
                // Французское окно до пола: в проёме — порог (камень у наружной стены), а не провал до плиты.
                if sill < 0.02 {
                    let step = threshold(gap)
                    prism(step.polygon, from: -0.035, to: step.top, exterior(gap) ? stone : floorStrip(step.polygon), name: "threshold")
                }
                // Окно по типу (профиль, цвет снаружи, створки, стеклопакет); без типа — графитовый алюминий 6 см.
                let spec = opening.window
                let style = Self.windowLook(spec)
                let pane = spec.map { window in look("glass-\(window.glazing.rawValue)") { Self.windowGlass(window.glazing) } } ?? glass
                // Стекло тени не отбрасывает: солнце входит в окна и ложится пятнами на пол.
                slab(gap, near: 0.45, far: 0.55, from: sill, to: top, pane, name: "glass")?.castsShadow = false
                let innerFrame = spec == nil ? windowFrame : paint(style.inside, roughness: style.roughness, metalness: style.metalness)
                let outerFrame: SCNMaterial? = spec == nil || SurfaceArt.same(style.inside, style.outside) ? nil
                    : paint(style.outside, roughness: style.outsideRoughness, metalness: style.outsideMetalness)
                /// Брусок рамы: комнатная половина — цветом изнутри, уличная — цветом снаружи (ламинация, дерево‑алюминий).
                func frameBar(_ s0: Double, _ s1: Double, from bottom: CGFloat, to upper: CGFloat, near: Double, far: Double) {
                    if let outerFrame, near < 0.5, far > 0.5 {
                        bar(gap, s0, s1, near: near, far: 0.5, from: bottom, to: upper, innerFrame, name: "frame")
                        bar(gap, s0, s1, near: 0.5, far: far, from: bottom, to: upper, outerFrame, name: "frame")
                    } else {
                        bar(gap, s0, s1, near: near, far: far, from: bottom, to: upper, near >= 0.5 ? (outerFrame ?? innerFrame) : innerFrame, name: "frame")
                    }
                }
                // Рама вокруг стекла и импосты между створками.
                let profile = style.face
                let bottomBar = sill + (sill > 0.1 ? CGFloat(profile) : 0.04)
                frameBar(0, profile, from: sill, to: top, near: 0.36, far: 0.64)
                frameBar(width - profile, width, from: sill, to: top, near: 0.36, far: 0.64)
                frameBar(0, width, from: top - CGFloat(profile), to: top, near: 0.36, far: 0.64)
                frameBar(0, width, from: sill, to: bottomBar, near: 0.36, far: 0.64)
                let sashes = spec.map { Self.paneSashes($0.sashes, width: width) }
                    ?? Array(repeating: WindowSash.fixed, count: width > 1.8 ? max(2, Int((width / 1.5).rounded())) : 1)
                let paneWidth = (width - 2 * profile) / Double(sashes.count)
                for k in sashes.indices.dropFirst() {
                    let c = profile + paneWidth * Double(k)
                    frameBar(c - profile / 2, c + profile / 2, from: sill, to: top, near: 0.38, far: 0.62)
                }
                // Открывающиеся створки: своя рамка со стороны комнаты (раздвижные — на двух полозьях) и ручка.
                if spec != nil {
                    let sashFace = max(0.035, profile * 0.75)
                    let lever = spec?.profile == .pvc ? paint(UIColor(white: 0.86, alpha: 1), roughness: 0.4, metalness: 0) : handle
                    for (k, sash) in sashes.enumerated() where sash != .fixed {
                        let p0 = profile + paneWidth * Double(k) + (k > 0 ? profile / 2 : 0) + 0.002
                        let p1 = profile + paneWidth * Double(k + 1) - (k < sashes.count - 1 ? profile / 2 : 0) - 0.002
                        let b0 = bottomBar + 0.002, b1 = top - CGFloat(profile) - 0.002
                        guard p1 - p0 > 2 * sashFace + 0.05, b1 - b0 > CGFloat(2 * sashFace + 0.05) else { continue }
                        let depth: (near: Double, far: Double) = sash == .slide ? (k % 2 == 0 ? (0.30, 0.42) : (0.58, 0.70)) : (0.28, 0.40)
                        frameBar(p0, p0 + sashFace, from: b0, to: b1, near: depth.near, far: depth.far)
                        frameBar(p1 - sashFace, p1, from: b0, to: b1, near: depth.near, far: depth.far)
                        frameBar(p0 + sashFace, p1 - sashFace, from: b0, to: b0 + CGFloat(sashFace), near: depth.near, far: depth.far)
                        frameBar(p0 + sashFace, p1 - sashFace, from: b1 - CGFloat(sashFace), to: b1, near: depth.near, far: depth.far)
                        // Ручка: у поворотной — со стороны без петель (петли — у ближнего края окна), у фрамуги — сверху
                        // посередине, у раздвижной — на комнатной створке у стыка.
                        guard depth.near < 0.5 else { continue }
                        let lateral: Double, level: CGFloat
                        switch sash {
                        case .tilt:
                            lateral = (p0 + p1) / 2; level = b1 - CGFloat(sashFace) - 0.06
                        case .slide:
                            lateral = k < sashes.count - 1 ? p1 - sashFace / 2 : p0 + sashFace / 2; level = min((b0 + b1) / 2, b0 + 1.1)
                        default:
                            lateral = (p0 + p1) / 2 <= width / 2 ? p1 - sashFace / 2 : p0 + sashFace / 2; level = min((b0 + b1) / 2, b0 + 1.2)
                        }
                        let face = gap.outward * (gap.thickness * depth.near)
                        let at = gap.innerStart + u * lateral
                        let horizontal = sash == .tilt
                        let across = horizontal ? u * 0.06 : u * 0.011
                        let quad = [at - across + face + inward * 0.045, at + across + face + inward * 0.045, at + across + face, at - across + face]
                        prism(quad, from: level - (horizontal ? 0.011 : 0.08), to: level + (horizontal ? 0.011 : 0.03), lever, name: "frame")
                    }
                }
                // Window board in front of the glass; a French window down to the floor has none.
                if sill > 0.1, spec?.sill ?? true {
                    if let board = PlanFeatureNodes.sill(at: gap, in: plan), gap.thickness > 0.01 {
                        // Подоконник со скана или фото: вынос в комнату, длина с «ушами» в откосы и толщина — как есть.
                        let reach = min(0.6, max(0.02, board.depth.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0.05))
                        let ears = min(0.15, max(0, ((board.width ?? width) - width) / 2))
                        let thick = CGFloat(min(0.06, max(0.015, board.height.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0.03)))
                        bar(gap, -ears, width + ears, near: -reach / gap.thickness, far: 0.45, from: sill - thick, to: sill, frame, name: "frame")
                        builtFeatures.insert(board.id)
                    } else {
                        slab(gap, near: -0.35, far: 0.45, from: sill - 0.03, to: sill, frame, name: "frame")
                    }
                }
                band(gap.innerStart, gap.innerEnd, outward: gap.outward, depth: skirtingDepth, from: 0, to: skirtingTop, skirting)
                if outsideCard { daylightWindows.append((gap: gap, sill: sill, top: top)) }
            case .door:
                top = min(opening.height > 1.5 ? CGFloat(opening.height) : 2.05, height - 0.05)
                let spec = opening.door
                // Порог: камень у входа; между комнатами — дуб, а у двери, где порога нет по типу, — тот же пол.
                let step = threshold(gap)
                let stepMaterial = exterior(gap) ? stone : (spec?.threshold == false ? floorStrip(step.polygon) : oak)
                prism(step.polygon, from: -0.035, to: step.top, stepMaterial, name: "threshold")
                let pair = (spec?.leaves ?? 1) >= 2
                switch spec?.kind {
                case .sliding?:
                    // Раздвижная — на рейке со стороны комнаты; у двери между комнатами её рисует одна из них. В прогулке
                    // наружную дверь не рисуем: её полотно (распахнутое наружу) строит фасад, WalkExterior.
                    if let spec, walk ? !exterior(gap) && owns(gap) : standalone || exterior(gap) || owns(gap) {
                        slidingLeaf(gap, top: top, spec: spec, open: walk)
                    }
                case .pocket? where walk:
                    break // Пенал: открытое полотно спрятано в стене.
                default:
                    if !walk {
                        // Закрытое полотно в проёме (двустворчатое — со стыком посередине); ручка — со стороны комнаты.
                        let near = gap.outward * (gap.thickness * 0.05), thick = gap.outward * (gap.thickness * 0.25)
                        let spans = pair ? [(gap.innerStart, gap.innerStart + u * (width / 2 - 0.0015)), (gap.innerEnd, gap.innerEnd - u * (width / 2 - 0.0015))]
                            : [(gap.innerStart, gap.innerEnd)]
                        for (a, c) in spans {
                            leafPanel(a + near + thick, c + near + thick, thickness: thick * -1, from: 0, to: top, spec: spec, handleAt: spec != nil)
                        }
                    } else if !exterior(gap), owns(gap) {
                        openLeaf(gap, top: top, spec: spec)
                    }
                }
                // Откосы коробки и наличники 7 × 2 см на лицевой стороне стены: у деревянных полотен — в цвет полотна.
                let casing = spec.flatMap { Self.doorLeafLook($0).woodTrim ? leafMaterial($0) : nil } ?? frame
                let lining: Double = 0.02
                bar(gap, 0, lining, near: 0, far: 1, from: 0.018, to: top, casing, name: "frame")
                bar(gap, width - lining, width, near: 0, far: 1, from: 0.018, to: top, casing, name: "frame")
                bar(gap, 0, width, near: 0, far: 1, from: top - lining, to: top, casing, name: "frame")
                let casingTop = min(top + 0.07, height - 0.065)
                let c0 = gap.innerStart - u * 0.07, c1 = gap.innerEnd + u * 0.07
                prism([c0, gap.innerStart, gap.innerStart + inward * 0.02, c0 + inward * 0.02], from: 0, to: casingTop, casing, name: "frame")
                prism([gap.innerEnd, c1, c1 + inward * 0.02, gap.innerEnd + inward * 0.02], from: 0, to: casingTop, casing, name: "frame")
                if casingTop > top + 0.01 {
                    prism([c0, c1, c1 + inward * 0.02, c0 + inward * 0.02], from: top, to: casingTop, casing, name: "frame")
                }
            case .opening:
                top = min(opening.height > 1.5 ? CGFloat(opening.height) : 2.1, height - 0.05)
                // Проём без двери: пол продолжается — порог тем же полом.
                let step = threshold(gap)
                prism(step.polygon, from: -0.035, to: step.top, floorStrip(step.polygon), name: "threshold")
                // Арка: скруглённый верх проёма (верх не срезан плоскостью разреза).
                if let arch = PlanFeatureNodes.arch(at: gap, in: plan), (opening.height > 1.5 ? CGFloat(opening.height) : 2.1) <= height - 0.05,
                   let node = PlanFeatureNodes.archInfill(arch, gap: gap, top: Double(top), material: wallMaterial) {
                    put(node, "wall")
                    builtFeatures.insert(arch.id)
                }
            case .wall:
                continue
            }
            prism(gap.polygon, from: top, to: height, wallMaterial)
            if mode == .interior { band(gap.innerStart, gap.innerEnd, outward: gap.outward, depth: corniceDepth, from: height - corniceHeight, to: height, cornice) }
        }
        // Окна одной стены ближе 3,4 м друг к другу — один короб (боковина одного не режет вид из соседнего).
        var daylightGroups: [[(gap: WallBody.Gap, sill: CGFloat, top: CGFloat)]] = []
        for window in daylightWindows where window.gap.innerStart.distance(to: window.gap.innerEnd) > 0.1 {
            let g = window.gap
            func near(_ group: [(gap: WallBody.Gap, sill: CGFloat, top: CGFloat)]) -> Bool {
                let h = group[0].gap
                let length = h.innerStart.distance(to: h.innerEnd)
                guard length > 1e-6, g.outward.dot(h.outward) > 0.999, abs((g.innerStart - h.innerStart).dot(h.outward)) < 0.02 else { return false }
                let hu = (h.innerEnd - h.innerStart) * (1 / length)
                let lats = group.flatMap { [($0.gap.innerStart - h.innerStart).dot(hu), ($0.gap.innerEnd - h.innerStart).dot(hu)] }
                let a = (g.innerStart - h.innerStart).dot(hu), b = (g.innerEnd - h.innerStart).dot(hu)
                return min(a, b) < (lats.max() ?? 0) + 3.4 && max(a, b) > (lats.min() ?? 0) - 3.4
            }
            // Окно между двумя уже собранными коробами (окна стены идут не по порядку) сливает их в один.
            let matches = daylightGroups.indices.filter { near(daylightGroups[$0]) }
            var merged = matches.flatMap { daylightGroups[$0] }
            merged.append(window)
            for k in matches.reversed() { daylightGroups.remove(at: k) }
            daylightGroups.append(merged)
        }
        for group in daylightGroups { daylightBox(group) }

        // Проём в потолке: торцы перекрытия оштукатурены до пола этажа выше (снизу — сплошная плита, а не щель).
        // Комната отдельно (без дома) — над проёмом «шахта» второго света с потолком.
        if mode == .interior {
            let storey = CGFloat(cut.storey ?? Double(wallHeight) + HouseStack.slab)
            // До низа пола этажа выше (−0,02): без щели между плитой и полом в торце проёма.
            let linerTop = ownCuts ? storey + 2.5 : storey - 0.021
            for hole in cut.ceilingHoles {
                let clipped = HouseStack.clip(outline, to: hole)
                guard clipped.count >= 3 else { continue }
                let center = clipped.reduce(PlanPoint(x: 0, y: 0)) { $0 + $1 } * (1 / Double(clipped.count))
                for k in clipped.indices {
                    let a = clipped[k], c = clipped[(k + 1) % clipped.count]
                    let length = a.distance(to: c)
                    guard length > 0.02 else { continue }
                    // Сторона по стене комнаты — это стена, облицовка не нужна.
                    let onWall = outline.indices.contains { i in
                        PlanMath.distance(a, toSegment: outline[i], outline[(i + 1) % outline.count]) < 0.03
                            && PlanMath.distance(c, toSegment: outline[i], outline[(i + 1) % outline.count]) < 0.03
                    }
                    guard !onWall else { continue }
                    var n = PlanPoint(x: -(c.y - a.y) / length, y: (c.x - a.x) / length)
                    if n.dot((a + c) * 0.5 - center) < 0 { n = n * -1 }
                    // На 3 мм внутрь проёма: не в плоскости торцов плиты и перекрытия (без мерцания бетона и штукатурки).
                    prism([a - n * 0.003, c - n * 0.003, c + n * 0.017, a + n * 0.017], from: wallHeight + 0.005, to: linerTop, cornice, name: "wellLiner")
                }
                if ownCuts {
                    let capShape = SCNShape(path: holedPath(clipped, holes: []), extrusionDepth: 0.02)
                    capShape.materials = [ceilingMaterial]
                    let cap = SCNNode(geometry: capShape)
                    cap.eulerAngles.x = .pi / 2
                    cap.position.y = Float(linerTop + 0.01)
                    put(cap, "ceiling")
                }
            }
        }

        // Ограждение проёма на этом этаже: стойки 4 × 4 см через 12 см, поручень на 0,95 м и нижний брус.
        if !cut.rails.isEmpty {
            let railWood = material(UIColor(red: 0.55, green: 0.40, blue: 0.27, alpha: 1), roughness: 0.5)
            let railMetal = material(UIColor(white: 0.16, alpha: 1), roughness: 0.35, metalness: 0.85)
            for line in cut.rails where line.count >= 2 {
                for k in 0..<(line.count - 1) {
                    var a = line[k], c = line[k + 1]
                    let length = a.distance(to: c)
                    guard length > 0.05 else { continue }
                    let dir = (c - a) * (1 / length)
                    // На 3 см от края проёма — на пол, а не над пустотой.
                    var n = PlanPoint(x: -dir.y, y: dir.x)
                    let mid = (a + c) * 0.5
                    if let hole = cut.floorHoles.min(by: { Self.centroid($0).distance(to: mid) < Self.centroid($1).distance(to: mid) }),
                       n.dot(mid - Self.centroid(hole)) < 0 { n = n * -1 }
                    a = a + n * 0.03; c = c + n * 0.03
                    let rail = SCNNode()
                    let m = (a + c) * 0.5
                    rail.position = SCNVector3(Float(m.x), 0.02, Float(m.y))
                    rail.eulerAngles.y = Float(atan2(-dir.y, dir.x))
                    let span = CGFloat(length)
                    rail.addChildNode(box(span + 0.04, 0.05, 0.06, railWood, at: SCNVector3(0, 0.95, 0), chamfer: 0.012))
                    rail.addChildNode(box(span, 0.04, 0.04, railMetal, at: SCNVector3(0, 0.08, 0), chamfer: 0.004))
                    let count = max(2, Int((length / 0.12).rounded()) + 1)
                    for j in 0..<count {
                        let x = -span / 2 + span * CGFloat(j) / CGFloat(count - 1)
                        rail.addChildNode(box(0.04, 0.9, 0.04, railMetal, at: SCNVector3(Float(x), 0.475, 0), chamfer: 0.004))
                    }
                    put(rail.flattenedClone(), "stairRail")
                }
            }
        }

        // Furniture
        var drawn: [DesignFurniture] = []
        if let proposal {
            let separateMirror = proposal.furniture.contains { $0.model == "mirror" }
            /// Окно прямо за предметом на высоте зеркала (1,1–1,9 м): зеркало над раковиной тогда не вешаем —
            /// оно закрыло бы стекло и вид из окна.
            func windowBehind(_ item: DesignFurniture) -> Bool {
                let r = item.rotation * .pi / 180
                let back = PlanPoint(x: sin(r), y: -cos(r)), side = PlanPoint(x: cos(r), y: sin(r))
                let center = PlanPoint(x: item.x, y: item.y), wallPoint = center + back * (item.depth / 2)
                let half = min(max(0.5, item.width * 0.85), 1.2) / 2
                return plan.windows.contains { window in
                    // Как рисуется окно ниже: подоконник не ниже пола, высота неизвестна (≤ 0,3 м) — верх на 2,2 м.
                    let sill = max(0, window.elevation ?? 0.85)
                    let top = window.height > 0.3 ? sill + window.height : 2.2
                    guard sill < 1.9, top > 1.1,
                          PlanMath.distance(wallPoint, toSegment: window.start, window.end) < 0.35 else { return false }
                    let a = (window.start - center).dot(side), b = (window.end - center).dot(side)
                    return max(a, b) > -half + 0.02 && min(a, b) < half - 0.02
                }
            }
            // Холодильник и кухня — только на кухне или в кухне‑гостиной (старые концепции могли поставить их в гостиную).
            let kitchenHere = RoomKind.kitchenAllowed(RoomKind.detect(plan: plan, proposal: proposal), text: [proposal.roomPurpose, proposal.title, plan.name].joined(separator: " "))
            for (index, item) in proposal.furniture.enumerated() {
                if item.asset == nil, !kitchenHere, RoomKind.isKitchenItem(model: item.model, name: item.name) { continue }
                // Старые проекты: «Проём лестницы» ковром — не рисуем, проём — настоящая дыра в перекрытии.
                if item.name.hasPrefix("Проём лестниц") { continue }
                let paletteColor = palette.count > 2 ? palette[2 + index % max(1, palette.count - 2)] : UIColor(FurnitureStyle.color(item.model))
                let baseColor = item.color.flatMap { UIColor(hexString: $0) } ?? (item.model == "appliance" ? FurnitureCase.steel : paletteColor)
                // Лестница: до пола этажа выше; тетива и перила — с открытой стороны (не у стены).
                var rise: CGFloat?
                var openLeft = true, openRight = true
                if item.model == "stairs" {
                    rise = cut.storey.map { CGFloat($0) } ?? item.height.map { CGFloat($0) }
                    let angle = item.rotation * .pi / 180
                    let axis = PlanPoint(x: cos(angle), y: sin(angle))
                    let center = PlanPoint(x: item.x, y: item.y)
                    func againstWall(_ p: PlanPoint) -> Bool {
                        outline.indices.contains { PlanMath.distance(p, toSegment: outline[$0], outline[($0 + 1) % outline.count]) < 0.2 }
                    }
                    openLeft = !againstWall(center - axis * (item.width / 2))
                    openRight = !againstWall(center + axis * (item.width / 2))
                }
                // Своя модель из файла — она сама, растянутая под размер предмета; файла нет — модель по виду.
                let imported = item.asset.flatMap { ImportedModels.node($0, width: max(0.03, item.width), depth: max(0.03, item.depth), height: item.height) }
                let node = imported ?? furniture(kind: item.kind, name: item.name, width: CGFloat(max(0.03, item.width)), depth: CGFloat(max(0.03, item.depth)), color: baseColor, accent: accent, ceiling: wallHeight, withMirror: !separateMirror && !windowBehind(item), height: item.height.map { CGFloat($0) },
                                                 rise: rise, openLeft: openLeft, openRight: openRight)
                node.position = SCNVector3(Float(item.x), Float(item.elevation ?? 0) + (imported != nil ? 0.005 : 0.02), Float(item.y))
                node.eulerAngles.y = -Float(item.rotation * .pi / 180)
                if let id = item.material {
                    FurnitureMaterialCatalog.apply(id, to: node, baseColor: baseColor, tint: item.color.flatMap { UIColor(hexString: $0) })
                }
                if item.mirrored == true { mirror(node) }
                // Имя — номер предмета: в режиме «Дуо» по нему выбирают и двигают мебель прямо в 3D.
                node.name = "furniture-\(index)"
                scene.rootNode.addChildNode(node)
                if imported == nil { drawn.append(item) }
            }
        } else {
            // Предметы из скана — своими моделями (кровать — кроватью, диван — диваном), а не шкафами до потолка.
            // LiDAR часто видит один предмет дважды и называет «шкафом» комод, коробку или батарею: дубли убираем,
            // а «шкаф» без высоты из скана — 0,9 м, как комод, а не шкаф до потолка.
            var shown: [PlanObject] = []
            for object in plan.objects {
                let reach = max(0.25, min(object.width, object.depth) * 0.5)
                if shown.contains(where: { $0.name == object.name && hypot($0.center.x - object.center.x, $0.center.y - object.center.y) < reach }) { continue }
                shown.append(object)
                let kind = FixtureModel.scanned(object.name)
                let height = object.height.map { CGFloat($0) } ?? (kind == "storage" ? 0.9 : nil)
                let node = furniture(kind: kind, name: object.name, width: CGFloat(max(0.2, object.width)), depth: CGFloat(max(0.2, object.depth)), color: UIColor(white: 0.78, alpha: 1), accent: accent, ceiling: wallHeight, height: height)
                node.position = SCNVector3(Float(object.center.x), 0.02, Float(object.center.y))
                node.eulerAngles.y = -Float(object.rotation)
                // Скан — серый и матовый: без бликов, ИИ видит форму, а не материал.
                node.enumerateHierarchy { child, _ in
                    for surface in child.geometry?.materials ?? [] {
                        surface.roughness.contents = 0.9
                        surface.metalness.contents = 0.0
                    }
                }
                node.name = "scan-\(shown.count - 1)"
                scene.rootNode.addChildNode(node)
            }
        }

        // Обжитой дом: книги, подушки, плед, ваза, полотенца — на мебели, по зерну комнаты (одинаково при каждой сборке).
        if livedIn, proposal != nil {
            let items = LivedIn.items(plan: plan, furniture: drawn, seed: LivedIn.seed(for: plan))
            for (index, item) in items.enumerated() {
                put(decor(item), "decor-\(index)")
            }
        }

        // Детали помещения со скана, фото или добавленные вручную: короба, балки, ступени, трубы, радиаторы, розетки…
        if !plan.features.isEmpty {
            let featureLooks = PlanFeatureNodes.looks(wall: wallMaterial, ceiling: ceilingMaterial, trim: frame, skirting: skirting, wood: oak,
                                                      wallColor: wallColor)
            let featureLook: (PlanFeatureNodes.Surface) -> SCNMaterial = { featureLooks[$0] ?? frame }
            for part in PlanFeatureNodes.parts(plan: plan, ceiling: Double(wallHeight), cut: Double(height), skip: builtFeatures,
                                                skirting: (Double(skirtingTop), skirtingDepth)) {
                if case let .prism(polygon, bottom, top, surface, name) = part {
                    prism(polygon, from: CGFloat(bottom), to: CGFloat(top), surface == .floor ? floorStrip(polygon) : featureLook(surface), name: name)
                } else if let node = PlanFeatureNodes.node(part, look: featureLook) {
                    node.castsShadow = part.name != "lamp"
                    put(node, part.name)
                }
            }
        }

        // Lights: soft ambient, sun through the windows, warm ceiling lights
        let ambient = SCNNode(); ambient.name = "ambient"; ambient.light = SCNLight(); ambient.light?.type = .ambient; ambient.light?.intensity = mode == .interior ? 150 : 300
        ambient.light?.color = UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 1)
        scene.rootNode.addChildNode(ambient)
        let sun = SCNNode(); sun.name = "sun"; sun.light = SCNLight(); sun.light?.type = .directional; sun.light?.intensity = mode == .interior ? 500 : 650
        sun.light?.castsShadow = true; sun.light?.shadowRadius = 8; sun.light?.shadowSampleCount = 8
        sun.light?.shadowColor = UIColor.black.withAlphaComponent(0.3)
        sun.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 5, 0)
        scene.rootNode.addChildNode(sun)
        let centerX = (b.minX + b.maxX) / 2, centerZ = (b.minY + b.maxY) / 2
        if mode == .interior {
            // Same grid of ceiling spotlights as on the ceiling drawing: soft shadows from every fixture.
            // Total light depends on the room size, so a small bathroom is not burnt out. Над проёмом лестницы спотов нет.
            let spacing = 1.2
            let holes = cut.ceilingHoles.map { HouseStack.clip(outline, to: $0) }.filter { $0.count >= 3 }
            func spotAt(_ p: PlanPoint) -> Bool {
                pointInPolygon(p, outline) && !holes.contains { hole in
                    PlanMath.contains(hole, p) || hole.indices.contains { PlanMath.distance(p, toSegment: hole[$0], hole[($0 + 1) % hole.count]) < 0.15 }
                }
            }
            var points: [PlanPoint] = []
            do {
                var x = b.minX + spacing / 2
                while x < b.maxX { var z = b.minY + spacing / 2; while z < b.maxY { if spotAt(PlanPoint(x: x, y: z)) { points.append(PlanPoint(x: x, y: z)) }; z += spacing }; x += spacing }
            }
            // Точечные светильники, найденные сканом или на фото, — на их настоящих местах вместо сетки.
            let found = PlanFeatureNodes.spots(plan).filter(spotAt)
            if !found.isEmpty { points = found }
            let spots = points.count
            let spotIntensity = CGFloat(min(120, max(50, plan.area * 22 / Double(max(1, spots)))))
            // Светят не больше 36 из найденных (тени дорогие); светильники видны все.
            let lightEvery = found.isEmpty ? 1 : max(1, Int((Double(spots) / 36).rounded(.up)))
            // Встроенный светильник: кольцо‑рамка и утопленный тёплый рассеиватель (не белый диск, не блик).
            let bezel = material(UIColor(white: 0.93, alpha: 1), roughness: 0.35, metalness: 0.8)
            let diffuser = glowMaterial(0.25)
            for (index, point) in points.enumerated() {
                let x = point.x, z = point.y
                // Под балкой или коробом потолка — на их низу (рамка чуть ниже, как у потолка).
                let under = plan.features.isEmpty ? Double(wallHeight) : PlanFeatureNodes.ceilingUnderside(at: point, plan: plan, ceiling: Double(wallHeight))
                let mount = under < Double(wallHeight) - 0.001 ? CGFloat(under - 0.012) : wallHeight
                if index % lightEvery == 0 {
                    let lamp = SCNNode(); lamp.light = SCNLight(); lamp.light?.type = .spot; lamp.light?.intensity = spotIntensity * CGFloat(lightEvery)
                    lamp.light?.spotInnerAngle = 30; lamp.light?.spotOuterAngle = 80
                    lamp.light?.color = UIColor(red: 1, green: 0.93, blue: 0.82, alpha: 1)
                    lamp.light?.attenuationStartDistance = 0.1; lamp.light?.attenuationEndDistance = 5
                    lamp.name = "roomLight"
                    lamp.light?.castsShadow = !walk; lamp.light?.shadowRadius = 10; lamp.light?.shadowSampleCount = 6
                    lamp.light?.shadowColor = UIColor.black.withAlphaComponent(0.28)
                    lamp.position = SCNVector3(Float(x), Float(mount - 0.05), Float(z))
                    lamp.eulerAngles.x = -.pi / 2
                    scene.rootNode.addChildNode(lamp)
                }
                let fixture = SCNNode()
                fixture.position = SCNVector3(Float(x), Float(mount), Float(z))
                let ring = SCNTube(innerRadius: 0.04, outerRadius: 0.055, height: 0.008)
                ring.materials = [bezel]
                let ringNode = SCNNode(geometry: ring)
                ringNode.position.y = 0.008
                fixture.addChildNode(ringNode)
                let glow = SCNCylinder(radius: 0.04, height: 0.004)
                glow.materials = [diffuser]
                let glowNode = SCNNode(geometry: glow)
                glowNode.position.y = 0.01
                fixture.addChildNode(glowNode)
                fixture.castsShadow = false
                put(fixture, "lamp")
            }
            sun.light?.intensity = plan.windows.isEmpty ? 60 : 450 // no daylight in a room without windows
            ambient.light?.intensity = 165 // мягкая заливка: углы не проваливаются, когда споты стали уже
        }

        // Camera
        let camera = SCNNode()
        camera.name = "camera"
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.05
        camera.camera?.zFar = 200
        camera.camera?.wantsHDR = true
        camera.camera?.bloomIntensity = mode == .interior ? 0 : 0.1 // bloom made small rooms milky white
        camera.camera?.wantsExposureAdaptation = false
        camera.camera?.exposureOffset = 0
        camera.camera?.screenSpaceAmbientOcclusionIntensity = 1.1 // contact shadows in corners and under furniture
        camera.camera?.screenSpaceAmbientOcclusionRadius = 0.35
        camera.camera?.vignettingIntensity = mode == .interior ? 0.25 : 0
        if mode == .interior {
            camera.camera?.whitePoint = 2.6
            camera.camera?.exposureOffset = -0.25
        } else {
            camera.camera?.whitePoint = 2.0
        }
        if mode == .interior, let shot {
            // Exact shot computed from the real plan and furniture.
            camera.camera?.fieldOfView = plan.area < 8 ? 78 : (plan.area < 16 ? 70 : 64)
            camera.position = SCNVector3(Float(shot.eye.x), 1.45, Float(shot.eye.y))
            camera.look(at: SCNVector3(Float(shot.target.x), 1.0, Float(shot.target.y)))
        } else if mode == .interior {
            // Eye level, in the corner from which most of the room is visible.
            camera.camera?.fieldOfView = 72
            let corners = [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
            let candidates = corners.map { PlanPoint(x: $0.x + (centerX - $0.x) * 0.18, y: $0.y + (centerZ - $0.y) * 0.18) }
                .filter { pointInPolygon($0, outline) }
            let ordered = candidates.sorted { hypot($0.x - centerX, $0.y - centerZ) > hypot($1.x - centerX, $1.y - centerZ) }
            let eye = ordered.isEmpty ? PlanPoint(x: centerX, y: centerZ + 0.5) : ordered[abs(viewpoint) % ordered.count]
            let target = PlanPoint(x: centerX + (centerX - eye.x) * 0.6, y: centerZ + (centerZ - eye.y) * 0.6)
            camera.position = SCNVector3(Float(eye.x), 1.55, Float(eye.y))
            camera.look(at: SCNVector3(Float(target.x), 1.1, Float(target.y)))
        } else if mode == .overhead {
            // Straight top view, like a furnished 3D floor plan.
            camera.camera?.fieldOfView = 40
            let size = Float(max(b.maxX - b.minX, b.maxY - b.minY, 2))
            camera.position = SCNVector3(Float(centerX), size * 1.45 + 2, Float(centerZ) + 0.001)
            camera.look(at: SCNVector3(Float(centerX), 0, Float(centerZ)))
        } else {
            camera.camera?.fieldOfView = 50
            // Не ближе полутора высот стены: в маленькой комнате (санузел, кладовая, гардероб) камера иначе стоит ниже
            // края стен, и вместо комнаты видны стены снаружи.
            let size = Float(max(b.maxX - b.minX, b.maxY - b.minY, Double(wallHeight) * 1.5, 2))
            camera.position = SCNVector3(Float(centerX) + size * 0.55, size * 1.05, Float(centerZ) + size * 0.95)
            camera.look(at: SCNVector3(Float(centerX), 0, Float(centerZ)))
        }
        scene.rootNode.addChildNode(camera)
        return scene
    }
}

extension Room3DBuilder {
    /// Off-screen render of any view (used as the base for FLUX and for the presentation).
    /// Auto-exposure: the frame is measured and re-exposed until it is neither burnt out nor too dark.
    static func snapshot(plan: FloorPlan, proposal: DesignProposal?, mode: Room3DViewMode, viewpoint: Int = 0, shot: InteriorShot? = nil, size: CGSize = CGSize(width: 1536, height: 1152), autoExposure: Bool = true) -> UIImage? {
        let built = Self.scene(plan: plan, proposal: proposal, mode: mode, viewpoint: viewpoint, shot: shot)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = built
        let cameraNode = built.rootNode.childNode(withName: "camera", recursively: false)
        renderer.pointOfView = cameraNode
        renderer.autoenablesDefaultLighting = false
        if autoExposure, let camera = cameraNode?.camera {
            var offset = Double(camera.exposureOffset)
            let interior = mode == .interior
            for _ in 0..<5 {
                let probe = renderer.snapshot(atTime: 0, with: CGSize(width: 320, height: 240), antialiasingMode: .none)
                guard let stats = RenderQuality.stats(probe, central: !interior) else { break }
                var delta = 0.0
                if stats.clipped > (interior ? 0.03 : 0.04) || stats.mean > (interior ? 0.66 : 0.72) {
                    // Display values ≈ linear^(1/2.2): convert the brightness ratio into exposure stops.
                    delta = -max(0.6, 2.2 * log2(max(stats.mean, 0.5) / 0.46))
                } else if interior && stats.mean < 0.3 {
                    delta = min(2, 2.2 * log2(0.44 / max(0.04, stats.mean)))
                }
                if abs(delta) < 0.1 { break }
                offset = min(3, max(-7, offset + delta))
                camera.exposureOffset = CGFloat(offset)
            }
        }
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }

    /// Real camera shots of THIS room, chosen by its type: from the entrance, at the main zones and from the far corner.
    /// The camera never stands inside furniture or a wall.
    static func interiorShots(plan: FloorPlan, proposal original: DesignProposal?) -> [InteriorShot] {
        let proposal = original?.placed(in: plan)
        let room = RoomKind.detect(plan: plan, proposal: proposal)
        let b = plan.bounds
        let center = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        let items = (proposal?.furniture ?? []).filter { !$0.isMounted }
        let clearance = plan.area < 8 ? 0.2 : 0.35
        func free(_ p: PlanPoint, relaxed: Bool = false) -> Bool {
            let probes = [p, PlanPoint(x: p.x + clearance, y: p.y), PlanPoint(x: p.x - clearance, y: p.y), PlanPoint(x: p.x, y: p.y + clearance), PlanPoint(x: p.x, y: p.y - clearance)]
            guard probes.allSatisfy({ plan.contains($0) }) else { return false }
            return relaxed || !items.contains { $0.covers(p, margin: 0.25) }
        }
        /// Nearest free standing point to the wished one.
        func place(_ wish: PlanPoint) -> PlanPoint {
            if free(wish) { return wish }
            var best: PlanPoint?
            var bestDistance = Double.infinity
            for relaxed in [false, true] {
                var x = b.minX
                while x <= b.maxX {
                    var y = b.minY
                    while y <= b.maxY {
                        let p = PlanPoint(x: x, y: y)
                        let d = p.distance(to: wish)
                        if d < bestDistance, free(p, relaxed: relaxed) { best = p; bestDistance = d }
                        y += 0.1
                    }
                    x += 0.1
                }
                if best != nil { break }
            }
            return best ?? center
        }
        func centroid(_ list: [DesignFurniture]) -> PlanPoint? {
            guard !list.isEmpty else { return nil }
            return PlanPoint(x: list.map(\.x).reduce(0, +) / Double(list.count), y: list.map(\.y).reduce(0, +) / Double(list.count))
        }
        let size = max(b.maxX - b.minX, b.maxY - b.minY)
        /// Camera standing opposite the target, far enough to frame it.
        func facing(_ target: PlanPoint, distance: Double) -> PlanPoint {
            var dx = center.x - target.x, dy = center.y - target.y
            let length = hypot(dx, dy)
            if length < 0.2 { dx = 0; dy = 1 } else { dx /= length; dy /= length }
            return place(PlanPoint(x: target.x + dx * distance, y: target.y + dy * distance))
        }
        var shots: [InteriorShot] = []
        func add(_ title: String, eye: PlanPoint, target: PlanPoint) {
            // Skip a shot that repeats one we already have (same place, same direction).
            let direction = atan2(target.y - eye.y, target.x - eye.x)
            let duplicate = shots.contains { other in
                let otherDirection = atan2(other.target.y - other.eye.y, other.target.x - other.eye.x)
                var delta = abs(direction - otherDirection); if delta > .pi { delta = 2 * .pi - delta }
                return other.eye.distance(to: eye) < 0.5 && delta < 0.5
            }
            if !duplicate && eye.distance(to: target) > 0.4 { shots.append(InteriorShot(title: title, eye: eye, target: target)) }
        }

        if let door = plan.doors.first(where: { $0.kind == .door }) ?? plan.doors.first {
            let doorMid = PlanPoint(x: (door.start.x + door.end.x) / 2, y: (door.start.y + door.end.y) / 2)
            let dx = center.x - doorMid.x, dy = center.y - doorMid.y, length = max(0.001, hypot(dx, dy))
            let eye = place(PlanPoint(x: doorMid.x + dx / length * 0.45, y: doorMid.y + dy / length * 0.45))
            add("Вид от входа", eye: eye, target: PlanPoint(x: center.x + (center.x - eye.x) * 0.6, y: center.y + (center.y - eye.y) * 0.6))
        }
        let all = proposal?.furniture ?? []
        let near = min(2.6, max(1.2, size * 0.45))
        switch room {
        case .bathroom:
            if let wet = centroid(all.filter { $0.model == "shower" || $0.model == "bathtub" }) {
                add(all.contains { $0.model == "bathtub" } ? "Зона ванны" : "Душевая зона", eye: facing(wet, distance: near), target: wet)
            }
            if let sink = centroid(all.filter { $0.model == "sink" }) { add("Зона умывальника", eye: facing(sink, distance: near), target: sink) }
        case .kitchen, .living:
            if let kitchen = centroid(all.filter { $0.model == "kitchen" }) { add("Кухня", eye: facing(kitchen, distance: min(3.2, max(2.0, size * 0.45))), target: kitchen) }
            if let seating = centroid(all.filter { $0.model == "sofa" || $0.model == "tv" }) { add("Гостиная зона", eye: facing(seating, distance: min(3.5, max(2.2, size * 0.5))), target: seating) }
        case .bedroom, .kids:
            if let bed = centroid(all.filter { $0.model == "bed" }) { add("Спальная зона", eye: facing(bed, distance: min(3.5, max(2.2, size * 0.5))), target: bed) }
        case .hall, .office, .garage, .shop, .cafe, .warehouse, .other:
            if let main = centroid(all.filter { ["storage", "desk", "table"].contains($0.model) }) { add(room == .office ? "Рабочая зона" : "Системы хранения", eye: facing(main, distance: min(3, max(1.8, size * 0.45))), target: main) }
        }
        // Far corner view as a general shot.
        let corners = [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
            .map { place(PlanPoint(x: $0.x + (center.x - $0.x) * 0.12, y: $0.y + (center.y - $0.y) * 0.12)) }
        if let corner = corners.max(by: { a, c in (shots.map { a.distance(to: $0.eye) }.min() ?? 0) < (shots.map { c.distance(to: $0.eye) }.min() ?? 0) }) {
            add("Общий вид", eye: corner, target: PlanPoint(x: center.x + (center.x - corner.x) * 0.5, y: center.y + (center.y - corner.y) * 0.5))
        }
        // A studio set has four views: one more from the corner farthest from the others.
        if shots.count < 4, let corner = corners.max(by: { a, c in (shots.map { a.distance(to: $0.eye) }.min() ?? 0) < (shots.map { c.distance(to: $0.eye) }.min() ?? 0) }) {
            add("Вид из угла", eye: corner, target: PlanPoint(x: center.x + (center.x - corner.x) * 0.5, y: center.y + (center.y - corner.y) * 0.5))
        }
        return shots
    }

    /// Prompt that turns the exact 3D render of the room into a photo WITHOUT changing the layout.
    /// `setting` — тип объекта (nil — по комнате: пример «Дом в соснах» — дом, иначе активный объект): у квартиры за окнами вид с этажа.
    static func photoPrompt(proposal: DesignProposal?, itemsEnglish: String, plan: FloorPlan? = nil, setting: ObjectSetting? = nil) -> String {
        let furniture = proposal?.furniture ?? []
        let room = RoomKind.detect(plan: plan, proposal: proposal)
        let hasKitchen = furniture.contains { $0.model == "kitchen" }
        var parts = ["Turn THIS exact 3D render of a \(room.english) into a high-end architectural interior visualisation, the quality a top interior design and architecture studio delivers to its client (Corona Renderer / V-Ray, magazine cover level). The reference is a 1:1 model of a laser-scanned real room: its geometry is ground truth and must not change."]
        parts.append(room.rulesEnglish)
        parts.append("GEOMETRY — keep pixel-accurate: the camera position, height, angle and focal length; every wall, corner, edge, wall length, ceiling height and ceiling line; every window and door opening with its exact size and place; the position, size, shape and orientation of every piece of furniture and equipment. Do not add, remove, move, resize, bend or straighten anything; no extra walls, niches, columns, beams, windows, doors or furniture. Vertical lines stay perfectly vertical (two-point perspective), no wide-angle or fisheye distortion, no crop or zoom.")
        parts.append("RENDER QUALITY: physically based materials with real detail — wood grain and plank joints, stone and tile veining with thin grout lines, fabric weave and soft folds, brushed and polished metal, clear glass; physically correct global illumination; soft natural daylight only through the existing windows plus warm 2700–3000 K practical lights (pendants, wall lights, hidden LED lines) where the fittings are; soft contact shadows and ambient occlusion in every corner and under every object; balanced exposure with detail in highlights and shadows, nothing burnt out or crushed; neutral white balance, true-to-life colours; tack-sharp focus across the room.")
        if let plan {
            if plan.windows.isEmpty {
                parts.append("IMPORTANT: this room has NO windows. Do not add any window, glazing, balcony door, curtains or view outside. All walls without openings stay solid walls. Light comes only from ceiling spotlights, wall lights and LED strips.")
            } else {
                parts.append("The room has exactly \(plan.windows.count) window(s), only where they are in the render; do not add more.")
                let object = setting ?? ObjectSetting.forRooms([plan])
                if object.kind.inBuilding { parts.append(object.interiorContextEnglish) }
            }
            parts.append("Exactly \(plan.doors.count) door opening(s) as shown; do not add doors. Ceiling height \(String(format: "%.2f", plan.ceilingHeight)) m.")
        }
        if !itemsEnglish.isEmpty { parts.append("Only upgrade realism: replace each simplified object with the real detailed object it represents (\(itemsEnglish)), same size and place, with real materials, textures, seams and soft realistic shadows.") }
        if hasKitchen { parts.append("Kitchen units stay exactly where they are; give them real fronts with handles, a stone countertop, cooktop and sink within the same footprint.") }
        if let proposal {
            if !proposal.finishesEnglish.isEmpty { parts.append(proposal.finishesEnglish) }
            if !proposal.palette.isEmpty { parts.append("Colour palette: \(proposal.palette.joined(separator: ", ")).") }
            if !proposal.style.isEmpty { parts.append("Style: \(proposal.style).") }
        }
        parts.append("Styled and finished like a professional architectural photo shoot: everything clean, straight and complete, tasteful styling, no clutter. Ultra detailed, no text, no watermark, no people, no CGI look.")
        return parts.joined(separator: " ")
    }
}

// MARK: - Свет окружения комнаты и факты сцены для ИИ

extension Room3DBuilder {
    /// Нейтральный «зонд» освещения в комнате (равнопромежуточная развёртка 512 × 256): тёплый белый верх (~0,85),
    /// нейтральный горизонт (0,6) и серый пол (0,35). Вечером — темнее и теплее. Не зависит от главного потока,
    /// строится один раз (статические константы): ровный свет без оливковых пятен от цветной заливки.
    static func interiorProbe(evening: Bool) -> UIImage { evening ? eveningProbe : dayProbe }

    private static let dayProbe: UIImage = makeProbe(upper: (0.87, 0.85, 0.81), horizon: (0.6, 0.6, 0.6), lower: (0.35, 0.35, 0.35))
    private static let eveningProbe: UIImage = makeProbe(upper: (0.60, 0.50, 0.38), horizon: (0.42, 0.37, 0.31), lower: (0.24, 0.21, 0.18))

    private static func makeProbe(upper: (Double, Double, Double), horizon: (Double, Double, Double), lower: (Double, Double, Double)) -> UIImage {
        let width = 512, height = 256
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            // Высота над горизонтом: +π/2 — зенит (верх картинки), −π/2 — надир.
            let elevation = (0.5 - (Double(row) + 0.5) / Double(height)) * .pi
            let s = sin(elevation)
            let k = min(1, abs(s) * 1.6)
            let t = k * k * (3 - 2 * k)
            let to = s >= 0 ? upper : lower
            let r = horizon.0 + (to.0 - horizon.0) * t
            let g = horizon.1 + (to.1 - horizon.1) * t
            let b = horizon.2 + (to.2 - horizon.2) * t
            let rgb = [r, g, b].map { UInt8(max(0, min(255, ($0 * 255).rounded()))) }
            for column in 0..<width {
                let i = (row * width + column) * 4
                pixels[i] = rgb[0]; pixels[i + 1] = rgb[1]; pixels[i + 2] = rgb[2]; pixels[i + 3] = 255
            }
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let image: CGImage? = pixels.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        guard let image else { return UIImage() }
        return UIImage(cgImage: image)
    }

    /// Факты сцены по‑английски для ИИ‑рендера: тип и размеры комнаты, высота потолка, отделка пола, стен и потолка,
    /// окна и двери, мебель с цветами и материалами. Только факты — без правил, без стиля и без «оценочных» слов.
    static func facts(plan: FloorPlan, proposal: DesignProposal?) -> String {
        let room = RoomKind.detect(plan: plan, proposal: proposal)
        let b = plan.bounds
        func metres(_ value: Double) -> String { String(format: "%.2f", value) }
        var parts: [String] = []
        parts.append("Room: \(room.english), \(String(format: "%.1f", plan.area)) m², about \(metres(b.maxX - b.minX)) × \(metres(b.maxY - b.minY)) m, ceiling height \(metres(plan.ceilingHeight)) m.")

        // Отделка: из концепции, иначе — как её рисует 3D.
        let tiled = DrawingsPDF.isTiledFloor(room, proposal?.floor)
        func given(_ finish: DesignFinish?) -> String? { finish.flatMap { $0.english.isEmpty ? nil : $0.english } }
        var floor = given(proposal?.floor) ?? (tiled ? "large-format porcelain tiles with thin grout lines" : "wooden plank floor")
        if let hex = proposal?.floor.color, let name = colorName(hex) { floor += ", \(name)" }
        parts.append("Floor: \(floor).")
        var walls: String
        if let finish = WallFinishCatalog.finish(proposal?.walls.pattern) {
            walls = finish.english
        } else {
            walls = given(proposal?.walls) ?? "smooth matte painted plaster"
        }
        if let hex = proposal?.walls.color, let name = colorName(hex) { walls += ", \(name)" }
        parts.append("Walls: \(walls).")
        var ceiling = given(proposal?.ceiling) ?? "flat matte painted ceiling"
        if let hex = proposal?.ceiling.color, let name = colorName(hex) { ceiling += ", \(name)" }
        parts.append("Ceiling: \(ceiling), recessed round downlights in a grid.")

        // Окна и двери.
        let windows = plan.windows
        if windows.isEmpty {
            parts.append("Windows: none.")
        } else {
            // Тип окна (профиль, створки, стеклопакет) — фразой из `WindowSpec`; без типа — как рисует 3D.
            let list = windows.map { window -> String in
                let sill = window.elevation ?? 0.85
                let size = sill < 0.1 ? "\(metres(window.length)) m wide floor-to-ceiling glazing" : "\(metres(window.length)) m wide, sill at \(metres(sill)) m"
                return "\(size), \(window.window?.renderPhrase ?? "graphite aluminium frame")"
            }
            parts.append("Windows: \(windows.count) (\(list.joined(separator: "; "))), clear glass.")
        }
        // `plan.doors` — двери и проёмы вместе: двери с полотном считаем отдельно, иначе ИИ дорисует полотно в проём.
        let doorSegments = plan.segments.filter { $0.kind == .door }
        let doors = doorSegments.count
        let openings = plan.segments.filter { $0.kind == .opening }.count
        var entries: [String] = []
        // Двери с типом — его фразой (одинаковые вместе), без типа — как рисует 3D.
        var typed: [(phrase: String, count: Int)] = []
        for phrase in doorSegments.compactMap({ $0.door?.renderPhrase }) where !phrase.isEmpty {
            if let k = typed.firstIndex(where: { $0.phrase == phrase }) { typed[k].count += 1 } else { typed.append((phrase: phrase, count: 1)) }
        }
        for entry in typed { entries.append("\(entry.count) door\(entry.count == 1 ? "" : "s"): \(entry.phrase)") }
        let plain = doors - typed.reduce(0) { $0 + $1.count }
        if plain > 0 { entries.append("\(plain) door\(plain == 1 ? "" : "s") with wooden leaves, white casings and thresholds") }
        if openings > 0 { entries.append("\(openings) open doorway\(openings == 1 ? "" : "s") without a door") }
        parts.append(entries.isEmpty ? "Doors: none." : "Doors: \(entries.joined(separator: ", ")).")

        // Мебель: что, размер, цвет, материал.
        if let proposal {
            let names: [String: String] = [
                "toilet": "wall-hung toilet", "sink": "vanity with washbasin", "shower": "walk-in shower with glass screen", "bathtub": "bathtub",
                "washer": "washing machine", "towel": "towel warmer", "mirror": "mirror", "boiler": "water heater", "sofa": "sofa", "bed": "bed",
                "table": "table", "desk": "desk", "chair": "chair", "storage": "cabinet", "kitchen": "kitchen units with sink and cooktop",
                "appliance": "fridge", "tv": "TV unit", "plant": "plant in a pot", "stairs": "staircase", "pendant": "pendant lamp",
                "sconce": "wall light", "hiddenlight": "hidden LED line", "armchair": "armchair", "decor": "rug",
            ]
            let palette = proposal.palette
            var items: [String] = []
            for (index, item) in proposal.furniture.enumerated() where !item.name.hasPrefix("Проём лестниц") {
                var text: String
                if item.asset != nil {
                    text = "custom piece (exactly the shape in the sketch)"
                } else if isOpenShelvingName(item.name) {
                    text = "open bookshelf"
                } else {
                    text = names[item.model] ?? (item.kind.allSatisfy(\.isASCII) && !item.kind.isEmpty ? item.kind : "furniture piece")
                }
                text += " \(metres(item.width)) × \(metres(item.depth)) m"
                if let h = item.height { text += ", \(metres(h)) m high" }
                let hex = item.color ?? (palette.count > 2 ? palette[2 + index % max(1, palette.count - 2)] : nil)
                if let hex, let name = colorName(hex) { text += ", \(name)" }
                if let id = item.material, let material = FurnitureMaterialNames.english[id] { text += ", \(material)" }
                items.append(text)
                if items.count >= 30 { break }
            }
            if !items.isEmpty { parts.append("Furniture: \(items.joined(separator: "; ")).") }
            if !palette.isEmpty { parts.append("Colour palette: \(palette.compactMap { colorName($0) }.joined(separator: ", ")).") }
            // Стиль сюда не пишем: факты — только геометрия и материалы, стиль передаёт `RenderRecipe.style`.
        }
        return parts.joined(separator: " ")
    }

    private static func isOpenShelvingName(_ name: String) -> Bool { LivedIn.isOpenShelving(name) }

    /// Название цвета по‑английски с кодом: «warm beige (#D8C3A5)». nil — не цвет.
    static func colorName(_ hex: String) -> String? {
        guard let color = UIColor(hexString: hex) else { return nil }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        guard color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else { return nil }
        let code = hex.hasPrefix("#") ? hex.uppercased() : "#" + hex.uppercased()
        let word: String
        if saturation < 0.12 {
            switch brightness {
            case 0.9...: word = "white"
            case 0.75..<0.9: word = "light grey"
            case 0.45..<0.75: word = "grey"
            case 0.2..<0.45: word = "charcoal"
            default: word = "black"
            }
        } else {
            let degrees = hue * 360
            var name: String
            switch degrees {
            case ..<15, 345...: name = "red"
            case 15..<40: name = saturation < 0.45 ? "beige" : "orange"
            case 40..<65: name = saturation < 0.45 ? "sand" : "yellow"
            case 65..<90: name = "olive"
            case 90..<160: name = "green"
            case 160..<200: name = "teal"
            case 200..<255: name = "blue"
            case 255..<290: name = "purple"
            default: name = "pink"
            }
            if (15..<65).contains(degrees), brightness < 0.55 { name = "brown" }
            let tone = brightness > 0.85 && saturation < 0.3 ? "pale " : (brightness < 0.4 ? "dark " : (saturation < 0.3 ? "muted " : ""))
            word = tone + name
        }
        return "\(word) (\(code))"
    }
}

final class Room3DController {
    weak var view: SCNView?
    func snapshot() -> UIImage? { view?.snapshot() }
}

struct Room3DSceneView: UIViewRepresentable {
    let scene: SCNScene
    let controller: Room3DController
    var mode: Room3DViewMode = .interior
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = scene
        view.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: false)
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = mode == .interior ? .fly : .orbitTurntable
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        controller.view = view
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) {
        if view.scene !== scene {
            view.scene = scene
            view.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: false)
            view.defaultCameraController.interactionMode = mode == .interior ? .fly : .orbitTurntable
        }
    }
}

struct Room3DView: View {
    @EnvironmentObject private var store: AppStore
    let plan: FloorPlan
    let proposal: DesignProposal?
    /// Вид при открытии (проверочные кадры); обычно — интерьер.
    var initialMode: Room3DViewMode = .interior
    @State private var scene: SCNScene?
    @State private var controller = Room3DController()
    @State private var shareFile: SharedFile?
    @State private var mode: Room3DViewMode = .interior
    @State private var linkFile: LinkItem?
    struct LinkItem: Identifiable { let id = UUID(); let url: URL }
    /// Подсказка о видах и жестах — один раз, при первом открытии 3D‑просмотра.
    @AppStorage("coach.room3d") private var coachSeen = false
    @State private var coachShown = false
    /// Файл модели готовится (не на главном потоке): кнопка показывает «Готовим…», второе нажатие не нужно.
    @State private var exporting = false
    /// Сцена вида перестраивается (не на главном потоке): чип выбранного вида подсвечивается сразу, сцена — следом.
    @State private var rebuild: Task<Void, Never>?
    /// Вид сцены, что сейчас на экране (nil — первая сцена ещё строится).
    @State private var sceneMode: Room3DViewMode?

    private var modeTabs: [StudioTab<Room3DViewMode>] {
        Room3DViewMode.allCases.map { StudioTab($0, $0.title, $0.icon) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let scene { Room3DSceneView(scene: scene, controller: controller, mode: mode).ignoresSafeArea(edges: .bottom) }
            else {
                VStack(spacing: 12) {
                    GradientIconTile("cube.fill", palette: .teal, size: 56).shimmer()
                    ProgressView().tint(Theme.accent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(spacing: 10) {
                presetChips
                Spacer()
                Text(mode == .interior ? "Смотрите по сторонам пальцем, шагайте двумя пальцами" : "Вращайте одним пальцем, двигайте двумя, приближайте щипком")
                    .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).padding(.vertical, 8).glassSurface(in: MaketPlate())
                    .id(mode)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                bottomBar
            }
            .padding(16)
            .padding(.bottom, 12)
            .padding(.top, 8)
            .animation(.spring(response: 0.4, dampingFraction: 0.86), value: mode)
            .frame(maxHeight: .infinity)
            coach
        }
        .background(Theme.background)
        .hidesFloatingTabBar()
        .navigationTitle(proposal?.title ?? plan.name).helperScreen(proposal?.title ?? plan.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(item: $linkFile) { link in ActivityShareSheet(items: [link.url]) }
        .task {
            // Первая сцена — не на главном потоке: экран выезжает сразу (с заставкой), анимация перехода не замирает.
            guard scene == nil else { return }
            if mode != initialMode { mode = initialMode }
            let built = await Self.buildScene(plan: plan, proposal: proposal, mode: initialMode)
            guard !Task.isCancelled, scene == nil else { return }
            scene = built
            sceneMode = initialMode
            store.track("room_3d_open")
            // Пока строилось, выбрали другой вид — строим его.
            if mode != initialMode { rebuildScene(mode) }
            if !coachSeen { withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { coachShown = true } }
        }
        .onChange(of: mode) { _, newMode in if newMode != sceneMode { rebuildScene(newMode) } }
        .onChange(of: coachShown) { _, visible in if !visible { coachSeen = true } }
    }

    /// Ракурсы камеры — стеклянные чипы поверх 3D, как в студии.
    private var presetChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(modeTabs) { item in
                    GlassChip(item.title, icon: item.icon, selected: mode == item.value) { mode = item.value }
                }
            }
            .padding(.horizontal, 2).padding(.vertical, 4)
        }
        .frame(maxWidth: 460)
    }

    /// Низ экрана: два коротких действия с видом и главное — выгрузка модели.
    private var bottomBar: some View {
        HStack(spacing: 10) {
            glassButton("arrow.counterclockwise", "Сброс", hint: "Сбросить вид") { rebuildScene(mode) }
            glassButton("camera", "Кадр", hint: "Отправить этот вид картинкой") { share() }
            // Модель комнаты для архитектора: USDZ (Blender, 3ds Max, AR), OBJ (SketchUp, ArchiCAD), STL.
            // Варианты по разделам: «кому отправить» видно до выбора формата. Бесплатно.
            Menu {
                Section("Заказчику — без приложения") {
                    Button { Task { await shareModelLink() } } label: { Label("Ссылка: открыть в AR без приложения", systemImage: "link") }
                }
                Section("Файл для программ · бесплатно") {
                    Button { exportModel("usdz") } label: { Label("USDZ — Blender, 3ds Max, AR", systemImage: "arkit") }
                    Button { exportModel("glb") } label: { Label("GLB — Blender, Unity, Sketchfab, сайты", systemImage: "cube") }
                    Button { exportModel("obj") } label: { Label("OBJ — SketchUp, ArchiCAD", systemImage: "shippingbox") }
                    Button { exportModel("stl") } label: { Label("STL — 3D‑печать макета", systemImage: "printer") }
                }
            } label: { SecondaryActionLabel(title: exporting ? "Готовим…" : "3D‑модель", icon: exporting ? "hourglass" : "square.and.arrow.up") }
            .disabled(exporting)
        }
        .buttonStyle(PremiumPressStyle())
    }

    /// Стеклянная кнопка поверх 3D: значок и короткая подпись.
    private func glassButton(_ icon: String, _ title: String, hint: String, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.subheadline.weight(.semibold))
                Text(title.tr).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(Theme.ink)
            .frame(width: 64, height: 54)
            .glassSurface(in: shape, interactive: true)
            .contentShape(shape)
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(Text(hint.tr))
    }

    /// Виды и жесты — один раз, пока человек не нажмёт «Понятно».
    private var coach: some View {
        StudioCoach(shown: $coachShown, title: "Как смотреть 3D", rows: [
            StudioCoachRow("figure.stand", "«Интерьер» — вы внутри комнаты: смотрите по сторонам одним пальцем, шагайте двумя."),
            StudioCoachRow("cube", "«Изометрия» и «План 3D» — вид снаружи: вращайте одним пальцем, двигайте двумя, приближайте щипком."),
            StudioCoachRow("camera", "«Кадр» — отправить этот вид картинкой."),
            StudioCoachRow("square.and.arrow.up", "«3D‑модель» — файл для Blender и SketchUp или ссылка для AR.")
        ])
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Ссылка на модель комнаты: заказчик откроет её в AR на своём iPhone.
    private func shareModelLink() async {
        guard !exporting else { return }
        exporting = true
        defer { exporting = false }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("room-\(UUID().uuidString).usdz")
        guard await Self.writeModel(plan: plan, proposal: proposal, ext: "usdz", to: file) else { return }
        defer { try? FileManager.default.removeItem(at: file) }
        if let url = try? await ModelShare.upload(model: file, title: proposal?.title ?? plan.name, poster: controller.snapshot()) {
            Haptics.success()
            linkFile = LinkItem(url: url)
            store.track("room_link_shared")
        }
    }

    /// Выгрузить модель комнаты с мебелью (вид «сверху», без потолка) в файл для других программ.
    /// Сцена и файл собираются не на главном потоке: меню закрывается сразу, кнопка показывает «Готовим…».
    private func exportModel(_ ext: String) {
        guard !exporting else { return }
        exporting = true
        let safe = (proposal?.title ?? plan.name).replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).\(ext)")
        Task {
            defer { exporting = false }
            guard await Self.writeModel(plan: plan, proposal: proposal, ext: ext, to: url) else { return }
            Haptics.success()
            shareFile = SharedFile(url: url)
            store.track("room_model_export_\(ext)")
        }
    }

    /// Модель комнаты с мебелью (вид «сверху», без потолка) в файл: USDZ, GLB или формат Model I/O.
    nonisolated private static func writeModel(plan: FloorPlan, proposal: DesignProposal?, ext: String, to url: URL) async -> Bool {
        let input = HouseBuildBox(value: (plan, proposal))
        return await Task.detached(priority: .userInitiated) { () -> Bool in
            let model = Room3DBuilder.scene(plan: input.value.0, proposal: input.value.1, mode: .top)
            try? FileManager.default.removeItem(at: url)
            if ext == "usdz" { return model.write(to: url, options: nil, delegate: nil, progressHandler: nil) }
            if ext == "glb" {
                guard let data = try? GLBExport.data(scene: model) else { return false }
                return (try? data.write(to: url, options: .atomic)) != nil
            }
            guard MDLAsset.canExportFileExtension(ext) else { return false }
            return (try? MDLAsset(scnScene: model).export(to: url)) != nil
        }.value
    }

    /// Новая сцена вида строится не на главном потоке: чип и кнопка откликаются сразу, жесты по 3D не замирают;
    /// быстрое переключение видов — ставится только последний.
    private func rebuildScene(_ newMode: Room3DViewMode) {
        // Первая сцена ещё строится — `.task` сам поставит выбранный вид.
        guard scene != nil else { return }
        rebuild?.cancel()
        rebuild = Task {
            let built = await Self.buildScene(plan: plan, proposal: proposal, mode: newMode)
            guard !Task.isCancelled, newMode == mode else { return }
            scene = built
            sceneMode = newMode
        }
    }

    /// Та же сцена, что `Room3DBuilder.scene`, — собирается в фоне (как дом в студии) и ставится на главном одним шагом.
    nonisolated private static func buildScene(plan: FloorPlan, proposal: DesignProposal?, mode: Room3DViewMode) async -> SCNScene {
        let input = HouseBuildBox(value: (plan, proposal, mode))
        return await Task.detached(priority: .userInitiated) {
            HouseBuildBox(value: Room3DBuilder.scene(plan: input.value.0, proposal: input.value.1, mode: input.value.2))
        }.value.value
    }

    /// Кадр снимается сразу (с экрана), подпись и сжатие — не на главном потоке.
    private func share() {
        guard let image = controller.snapshot() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("3D-\(plan.name)-\(Int(Date().timeIntervalSince1970)).jpg")
        let box = HouseBuildBox(value: image)
        Task {
            let saved = await Task.detached(priority: .userInitiated) { () -> Bool in
                guard let data = BrandGraphics.watermarked(box.value).jpegData(compressionQuality: 0.9) else { return false }
                return (try? data.write(to: url, options: .atomic)) != nil
            }.value
            if saved { shareFile = SharedFile(url: url) }
        }
    }
}

// MARK: - Free on-device illustration with Apple Image Playground (iOS 18.1+, Apple Intelligence iPhones)

struct ApplePlaygroundButton: View {
    let prompt: String
    let onImage: (UIImage) -> Void

    var body: some View {
        #if canImport(ImagePlayground)
        if #available(iOS 18.1, *) {
            PlaygroundButtonImpl(prompt: prompt, onImage: onImage)
        }
        #endif
    }
}

#if canImport(ImagePlayground)
@available(iOS 18.1, *)
private struct PlaygroundButtonImpl: View {
    @Environment(\.supportsImagePlayground) private var supportsImagePlayground
    let prompt: String
    let onImage: (UIImage) -> Void
    @State private var isPresented = false

    var body: some View {
        if supportsImagePlayground {
            Button { isPresented = true } label: { SecondaryActionLabel(title: "Иллюстрация от Apple (бесплатно)", icon: "paintpalette.fill") }
                .buttonStyle(PremiumPressStyle())
                .imagePlaygroundSheet(isPresented: $isPresented, concepts: [.text(String(prompt.prefix(300)))]) { url in
                    if let data = try? Data(contentsOf: url), let image = UIImage(data: data) { onImage(image) }
                }
        }
    }
}
#endif

/// Finished photorealistic render: view, share, keep in the project photo diary.
struct RenderResultView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    let title: String
    /// «Готово за 42 с» под заголовком; nil — строки нет.
    var done: String? = nil
    @State private var shareFile: SharedFile?
    @State private var saved = false

    private var shown: UIImage { image }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(uiImage: shown).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                    .overlay(alignment: .topLeading) { HeroTag(title: "Фотореализм").padding(12) }
                    .shadow(color: Theme.raisedShadowTight, radius: 4, y: 2)
                    .shadow(color: Theme.raisedShadow, radius: 20, y: 18)
                    .appearStagger(index: 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.tr).screenTitleStyle().lineLimit(2).minimumScaleFactor(0.7)
                    Text("Фото создано ИИ по 3D‑макету").captionStyle()
                    if let done { PerfDoneLabel(text: done) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .appearStagger(index: 1)
                PrimaryButton(title: "Поделиться", icon: "square.and.arrow.up") { share() }
                    .appearStagger(index: 2)
                Button {
                    if (try? store.addProjectPhoto(shown, caption: "Визуализация: \(title)")) != nil { saved = true; Haptics.success() }
                } label: { SecondaryActionLabel(title: saved ? "Сохранено в фото‑дневник" : "В фото‑дневник проекта", icon: saved ? "checkmark" : "folder.badge.plus") }
                .buttonStyle(PremiumPressStyle()).disabled(saved)
                .symbolEffect(.bounce, value: saved)
                .appearStagger(index: 3)
                InfoNote(text: "Фото создано ИИ по 3D‑макету. Материалы и детали — художественные; размеры и расстановка соответствуют плану.")
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Фотореализм").helperScreen("Фотореализм")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() } } }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
    }

    private func share() {
        guard let data = BrandGraphics.watermarked(shown).jpegData(compressionQuality: 0.92) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Визуализация-\(Brand.name)-\(Int(Date().timeIntervalSince1970)).jpg")
        if (try? data.write(to: url, options: .atomic)) != nil { shareFile = SharedFile(url: url) }
    }
}

// MARK: - Типы окон и дверей в 3D

extension Room3DBuilder {
    /// Вид рамы окна по типу: цвет изнутри и снаружи, видимая ширина профиля.
    struct WindowLook {
        let inside: UIColor
        let outside: UIColor
        /// Видимая ширина рамы, м.
        let face: Double
        let roughness: CGFloat
        let metalness: CGFloat
        let outsideRoughness: CGFloat
        let outsideMetalness: CGFloat
    }

    /// Рама по профилю: ПВХ — белая 7 см (снаружи — ламинация `colorOutside`), тёплый алюминий — графит 5 см,
    /// холодный — серебристый 4,5 см, дерево — тёплый коричневый 8 см, дерево‑алюминий — дерево внутри и графит
    /// снаружи, сталь — чёрная 3,5 см. nil — как раньше: графитовый алюминий 6 см. Белый — не ярче 0,86.
    static func windowLook(_ spec: WindowSpec?) -> WindowLook {
        let graphite = UIColor(red: 0.2, green: 0.2, blue: 0.21, alpha: 1)
        guard let spec else {
            return WindowLook(inside: graphite, outside: graphite, face: 0.06, roughness: 0.45, metalness: 0.3, outsideRoughness: 0.45, outsideMetalness: 0.3)
        }
        let paint = paintColor(spec.colorOutside).map { capped($0) }
        switch spec.profile {
        case .pvc:
            let white = UIColor(red: 0.86, green: 0.86, blue: 0.85, alpha: 1)
            return WindowLook(inside: white, outside: paint ?? white, face: 0.07, roughness: 0.45, metalness: 0, outsideRoughness: 0.5, outsideMetalness: 0)
        case .aluminiumWarm:
            let colour = paint ?? graphite
            return WindowLook(inside: colour, outside: colour, face: 0.05, roughness: 0.45, metalness: 0.3, outsideRoughness: 0.45, outsideMetalness: 0.3)
        case .aluminiumCold:
            let colour = paint ?? UIColor(red: 0.70, green: 0.71, blue: 0.72, alpha: 1)
            return WindowLook(inside: colour, outside: colour, face: 0.045, roughness: 0.5, metalness: 0.45, outsideRoughness: 0.5, outsideMetalness: 0.45)
        case .wood:
            let wood = UIColor(red: 0.55, green: 0.38, blue: 0.24, alpha: 1)
            return WindowLook(inside: wood, outside: paint ?? wood, face: 0.08, roughness: 0.55, metalness: 0, outsideRoughness: 0.6, outsideMetalness: 0)
        case .woodAluminium:
            let wood = UIColor(red: 0.55, green: 0.38, blue: 0.24, alpha: 1)
            return WindowLook(inside: wood, outside: paint ?? graphite, face: 0.08, roughness: 0.55, metalness: 0, outsideRoughness: 0.45, outsideMetalness: 0.3)
        case .steel:
            let colour = paint ?? UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
            return WindowLook(inside: colour, outside: colour, face: 0.035, roughness: 0.45, metalness: 0.4, outsideRoughness: 0.45, outsideMetalness: 0.4)
        }
    }

    /// Стеклопакет: чем больше стёкол, тем заметнее зелёно‑серый тон (то же чистое стекло ClearGlass, без бликов).
    static func windowGlass(_ glazing: WindowGlazing) -> SCNMaterial {
        switch glazing {
        case .single: return ClearGlass.material(opacity: 0.06)
        case .double: return ClearGlass.material()
        case .doubleEnergy: return ClearGlass.material(opacity: 0.09, tint: UIColor(red: 0.30, green: 0.36, blue: 0.37, alpha: 1))
        case .triple: return ClearGlass.material(opacity: 0.11)
        }
    }

    /// Створки по ширине окна: заданные створки, створка не уже 40 см; у широкого окна (полотно шире ~1,5 м)
    /// недостающие — глухие посередине, открывающиеся остаются по краям.
    static func paneSashes(_ sashes: [WindowSash], width: Double) -> [WindowSash] {
        let most = max(1, Int(width / 0.4))
        var list = Array((sashes.isEmpty ? [WindowSash.fixed] : sashes).prefix(most))
        let total = min(most, max(list.count, Int((width / 1.5).rounded())))
        if list.count < total {
            let head = (list.count + 1) / 2
            list = Array(list.prefix(head)) + Array(repeating: WindowSash.fixed, count: total - list.count) + Array(list.dropFirst(head))
        }
        return list
    }

    /// Полотно двери по материалу. `woodTrim` — наличники и коробка в цвет полотна (комплект из дерева и шпона).
    struct DoorLeafLook {
        let color: UIColor
        let roughness: CGFloat
        let metalness: CGFloat
        let woodTrim: Bool
    }

    static func doorLeafLook(_ spec: DoorSpec) -> DoorLeafLook {
        switch spec.material {
        case .laminate: return DoorLeafLook(color: UIColor(red: 0.78, green: 0.74, blue: 0.67, alpha: 1), roughness: 0.6, metalness: 0, woodTrim: true)
        case .ecoVeneer: return DoorLeafLook(color: UIColor(red: 0.72, green: 0.63, blue: 0.51, alpha: 1), roughness: 0.6, metalness: 0, woodTrim: true)
        case .veneer: return DoorLeafLook(color: UIColor(red: 0.62, green: 0.48, blue: 0.34, alpha: 1), roughness: 0.5, metalness: 0, woodTrim: true)
        case .solidWood: return DoorLeafLook(color: UIColor(red: 0.50, green: 0.35, blue: 0.22, alpha: 1), roughness: 0.5, metalness: 0, woodTrim: true)
        case .enamel: return DoorLeafLook(color: UIColor(red: 0.86, green: 0.86, blue: 0.84, alpha: 1), roughness: 0.4, metalness: 0, woodTrim: false)
        case .glass: return DoorLeafLook(color: UIColor(red: 0.80, green: 0.85, blue: 0.84, alpha: 1), roughness: 0.1, metalness: 0, woodTrim: false)
        case .steel: return DoorLeafLook(color: UIColor(red: 0.20, green: 0.19, blue: 0.19, alpha: 1), roughness: 0.5, metalness: 0.35, woodTrim: false)
        case .steelThermo: return DoorLeafLook(color: UIColor(red: 0.15, green: 0.15, blue: 0.16, alpha: 1), roughness: 0.55, metalness: 0.3, woodTrim: false)
        case .pvc: return DoorLeafLook(color: UIColor(red: 0.86, green: 0.86, blue: 0.85, alpha: 1), roughness: 0.45, metalness: 0, woodTrim: false)
        case .aluminium: return DoorLeafLook(color: UIColor(red: 0.22, green: 0.22, blue: 0.23, alpha: 1), roughness: 0.45, metalness: 0.35, woodTrim: false)
        }
    }

    /// Цвет рамы снаружи из свободного текста: #RRGGBB, код RAL («RAL 7016», «7016») или слово («антрацит»,
    /// «золотой дуб», «white»…). nil — не понять (тогда цвет профиля).
    static func paintColor(_ text: String?) -> UIColor? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasPrefix("#"), let hex = UIColor(hexString: raw) { return hex }
        let ral: [String: String] = [
            "9016": "#F1F0EA", "9010": "#F1ECE1", "9003": "#ECECE7", "9001": "#E9E0D2", "9005": "#0A0A0D", "9004": "#1E1E20",
            "9006": "#A1A1A0", "9007": "#878581", "9011": "#1C1F22", "7016": "#383E42", "7021": "#2E3234", "7024": "#474A50",
            "7035": "#C5C7C4", "7040": "#9DA3A6", "7039": "#6C6960", "7012": "#575D5E", "7015": "#4F5358", "7022": "#4B4D46",
            "7026": "#2F3A3D", "7030": "#939388", "7038": "#B0B0A9", "7044": "#BDBDB2", "7001": "#8F999F", "7004": "#9EA0A1",
            "8017": "#45322E", "8019": "#3D3635", "8014": "#4A3526", "8011": "#5A3826", "8016": "#4C2B20", "8003": "#80542F",
            "8007": "#6F4A2F", "3005": "#5E2028", "3004": "#6B1C23", "3009": "#6D342D", "5011": "#1A2B3C", "5004": "#18171C",
            "5014": "#637D96", "6005": "#114232", "6009": "#27352A", "6021": "#89AC8A", "1013": "#E3D9C6", "1015": "#E6D2B5",
            "1019": "#A48F7A", "1035": "#85734E",
        ]
        let digits = raw.split { !$0.isNumber }.map(String.init)
        if let code = digits.first(where: { $0.count == 4 && ral[$0] != nil }), let hex = ral[code] { return UIColor(hexString: hex) }
        let words: [(keys: [String], hex: String)] = [
            (["золотой дуб", "golden oak"], "#A0642E"), (["махагон", "mahogany"], "#5E2A1E"), (["орех", "walnut"], "#5C3B22"),
            (["шоколад", "chocolate"], "#45322E"), (["венге", "wenge"], "#3A2A22"), (["дуб", "oak"], "#946B44"),
            (["антрацит", "anthracite"], "#383E42"), (["графит", "graphite"], "#33373A"), (["бронз", "bronze"], "#5E4B33"),
            (["серебр", "silver"], "#A1A1A0"), (["чёрн", "черн", "black"], "#151517"), (["коричн", "brown"], "#45322E"),
            (["серо", "серый", "grey", "gray"], "#8F999F"), (["зелён", "зелен", "green"], "#27352A"), (["син", "blue"], "#1A2B3C"),
            (["бордо", "вишн", "красн", "red", "burgundy"], "#5E2028"), (["беж", "кремов", "cream", "beige"], "#E3D9C6"),
            (["бел", "white"], "#F1F0EA"),
        ]
        let lower = raw.lowercased()
        return words.first { entry in entry.keys.contains { lower.contains($0) } }.flatMap { UIColor(hexString: $0.hex) }
    }

    /// Белые и светлые краски — не ярче `limit` (запас под HDR: без пересвеченных рам на солнце).
    static func capped(_ color: UIColor, limit: CGFloat = 0.86) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let top = max(r, g, b)
        guard top > limit else { return color }
        let k = limit / top
        return UIColor(red: r * k, green: g * k, blue: b * k, alpha: 1)
    }
}

/// Стекло окон, дверей, фасада, душевых и ограждений — одно на всё приложение.
/// Постоянный цвет (`.constant`): лампы и окружение на нём не отражаются. Освещённое физическое стекло ловило
/// конусы света от споты у окна и отражение комнаты — окно выглядело молочным, с бликами, вид наружу тонул в пелене.
/// Режим .aOne: transparency — непрозрачность (0.08 → 92 % видно насквозь, лёгкий серо‑зелёный тон, как у стеклопакета).
/// Никогда не .dualLayer/.rgbZero (в них окна были чёрными). Непрозрачность ниже 0.5: по ней Live 360, эскиз ИИ
/// и кино‑прогулка узнают стекло. Слэб стекла замкнут — к глазу обращена одна лицевая грань, без isDoubleSided.
enum ClearGlass {
    static let tint = UIColor(red: 0.32, green: 0.38, blue: 0.37, alpha: 1)

    static func material(opacity: CGFloat = 0.08, tint: UIColor = ClearGlass.tint, doubleSided: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = tint
        m.emission.contents = UIColor.black
        m.transparency = opacity
        m.transparencyMode = .aOne
        m.blendMode = .alpha
        m.isDoubleSided = doubleSided
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = true
        return m
    }
}

// MARK: - Детали помещения в 3D

/// Детали помещения (`FloorPlan.features`) в 3D — такими, какие они есть: настоящего размера и на своих местах.
/// Короба, выступы и уступы — телом стены (с плинтусом по открытым сторонам), ниши — настоящим углублением в стене,
/// балки, поперечины, короба и перепады потолка — под потолком, арка — скруглённым верхом проёма, подоконник — по
/// размеру со скана, ступени и подиумы — из пола, порог — планкой, трубы и стояки — цилиндрами своего диаметра от пола
/// до потолка, радиатор — секциями, решётки, розетки и выключатели — накладками на своей высоте, светильники — там, где
/// они висят. Строит `Room3DBuilder.scene`, поэтому детали видны в 3D комнаты, студии, прогулке и в доме. Без деталей
/// не строится ничего (картинки прежних планов не меняются). Свет сцене не добавляется.
enum PlanFeatureNodes {
    /// Отделка детали: сцена подставляет свои материалы (стена, потолок, пол, белая отделка — те же, что у комнаты).
    enum Surface: Hashable { case wall, ceiling, floor, trim, skirting, tile, wood, metal, pipe, enamel, dark, shade, glass, glow }

    enum Part {
        /// Призма по многоугольнику плана от `bottom` до `top` (м от пола).
        case prism([PlanPoint], bottom: Double, top: Double, surface: Surface, name: String)
        /// Вертикальный цилиндр (труба, стояк, плафон, чашка светильника).
        case cylinder(PlanPoint, radius: Double, bottom: Double, top: Double, surface: Surface, name: String)
        /// Абажур: усечённый конус.
        case cone(PlanPoint, bottomRadius: Double, topRadius: Double, bottom: Double, top: Double, surface: Surface, name: String)
        /// Плоский кружок на стене лицом в комнату (гнёзда розетки).
        case puck(PlanPoint, facing: PlanPoint, radius: Double, y: Double, thickness: Double, surface: Surface, name: String)
        /// Тело под скатом: многоугольник плана, низ у каждой вершины свой (`bottoms`, наклонная плоскость), верх общий.
        case wedge([PlanPoint], bottoms: [Double], top: Double, surface: Surface, name: String)

        var name: String {
            switch self {
            case .prism(_, _, _, _, let name), .cylinder(_, _, _, _, _, let name), .cone(_, _, _, _, _, _, let name),
                 .puck(_, _, _, _, _, _, let name), .wedge(_, _, _, _, let name): return name
            }
        }
    }

    /// Материалы деталей из материалов комнаты.
    static func looks(wall: SCNMaterial, ceiling: SCNMaterial, trim: SCNMaterial, skirting: SCNMaterial, wood: SCNMaterial,
                      wallColor: UIColor) -> [Surface: SCNMaterial] {
        var r: CGFloat = 0.9, g: CGFloat = 0.9, b: CGFloat = 0.88, a: CGFloat = 1
        _ = wallColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [
            .wall: wall, .ceiling: ceiling, .trim: trim, .skirting: skirting, .wood: wood,
            .tile: Room3DBuilder.material(UIColor(white: 0.93, alpha: 1), roughness: 0.18),
            .metal: Room3DBuilder.material(UIColor(white: 0.74, alpha: 1), roughness: 0.3, metalness: 0.85),
            .pipe: Room3DBuilder.material(UIColor(white: 0.9, alpha: 1), roughness: 0.35, metalness: 0.15),
            .enamel: Room3DBuilder.material(UIColor(white: 0.95, alpha: 1), roughness: 0.3),
            .dark: Room3DBuilder.material(UIColor(white: 0.16, alpha: 1), roughness: 0.6),
            .shade: Room3DBuilder.material(UIColor(red: r * 0.62, green: g * 0.62, blue: b * 0.62, alpha: 1), roughness: 0.9),
            .glass: Room3DBuilder.material(UIColor(red: 0.5, green: 0.58, blue: 0.63, alpha: 1), roughness: 0.06, metalness: 0.45),
            .glow: Room3DBuilder.glowMaterial(0.25)
        ]
    }

    // MARK: Детали отдельными телами

    /// Все детали плана телами сцены. `ceiling` — высота стен сцены, `cut` — плоскость разреза (в интерьере = потолок);
    /// выше разреза ничего не строится. Плинтус, потолочный плинтус, арки, подоконники проёмов, ниши в стенах и точки
    /// света строит сама сцена (`skirting`, `cornice`, `arch`, `sill`, `wallBlocks`, `spots`); `skip` — уже построенные.
    static func parts(plan: FloorPlan, ceiling: Double, cut: Double, skip: Set<UUID> = [], spots: Bool = false,
                      skirting: (height: Double, depth: Double) = (0.08, 0.015)) -> [Part] {
        guard !plan.features.isEmpty else { return [] }
        let walls = plan.features.contains { $0.wall != nil } ? PlanWalls.numbered(plan) : []
        var out: [Part] = []
        for f in plan.features where !skip.contains(f.id) {
            out += parts(PlanFeatureShape.oriented(f, walls: walls), plan: plan, ceiling: ceiling, cut: cut, spots: spots, skirting: skirting)
        }
        return out
    }

    private static func ok(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }

    /// Низ и верх детали в сцене: высоты плана; что до потолка плана — до потолка сцены; потолочное с заданным низом
    /// сдвигается вместе с потолком (высота стен сцены 2,2…8 м).
    private static func span(_ f: PlanFeature, plan: FloorPlan, ceiling: Double) -> (bottom: Double, top: Double) {
        var (lo, hi) = PlanFeatureShape.span(f, ceiling: ceiling)
        let shift = ceiling - plan.ceilingHeight
        let spec = PlanFeatureShape.spec(f.kind)
        if spec.mount == .ceiling, f.bottom != nil, abs(shift) > 0.001 { lo += shift; hi += shift }
        if spec.mount != .ceiling, abs(hi - plan.ceilingHeight) < 0.03 { hi = ceiling }
        return (max(0, min(ceiling, lo)), max(0, min(ceiling, hi)))
    }

    private static func parts(_ f: PlanFeature, plan: FloorPlan, ceiling: Double, cut: Double, spots: Bool,
                              skirting: (height: Double, depth: Double)) -> [Part] {
        guard let rect = PlanFeatureShape.rect(f) else { return [] }
        if f.kind == .step, (f.bottom ?? 0) < -0.005 {
            // Пол ниже основного (утопленная зона): пол сцены плоский — по краю зоны профиль‑стык покрытий.
            let c = rect.corners
            return (0..<4).map { k -> Part in
                let a = c[k], b = c[(k + 1) % 4], toCentre = rect.center - (a + b) * 0.5
                let n = toCentre * (0.015 / max(1e-6, toCentre.length))
                // 8 мм: сцена не строит призмы ниже 5 мм (как у порога — `max(hi, 0.008)`).
                return .prism([a - n, b - n, b + n, a + n], bottom: 0, top: 0.008, surface: .metal, name: "threshold")
            }
        }
        let full = span(f, plan: plan, ceiling: ceiling)
        // До потолка — впритык к его плите (она на 1 см выше стен), без светлой щели над коробом или балкой.
        let lo = full.bottom, hi = cut >= ceiling - 0.001 && full.top >= ceiling - 0.001 ? ceiling + 0.012 : min(full.top, cut)
        guard hi - lo > 0.003 else { return [] }
        let ax = rect.axisX, ay = rect.axisY
        let size = PlanFeatureShape.extent(f)
        func box(_ center: PlanPoint, _ width: Double, _ depth: Double, _ bottom: Double, _ top: Double,
                 _ surface: Surface, _ name: String) -> Part? {
            let top = min(top, hi)
            guard top - bottom > 0.002, width > 0.001, depth > 0.001 else { return nil }
            let r = PlanRect(center: center, width: width, depth: depth, rotation: rect.rotation)
            return .prism(r.corners, bottom: bottom, top: top, surface: surface, name: name)
        }
        var out: [Part] = []
        switch f.kind {
        case .box, .protrusion, .ledge, .tileLedge, .pilasterTrim, .radiatorBox, .other:
            let surface: Surface = f.kind == .tileLedge ? .tile : (f.kind == .pilasterTrim || f.kind == .radiatorBox ? .trim : .wall)
            if f.kind == .box, f.shape?.isBevel == true {
                // Скошенный короб в углу: треугольная призма, плинтус — по грани наискосок.
                let triangle = PlanFeatureShape.bevelTriangle(rect, shape: f.shape)
                out.append(.prism(triangle, bottom: lo, top: hi, surface: .wall, name: "wall"))
                let a = triangle[1], b = triangle[2], edge = b - a
                if lo < 0.02, edge.length > 0.02 {
                    var n = PlanPoint(x: -edge.y, y: edge.x) * (1 / edge.length)
                    if n.dot(triangle[0] - a) > 0 { n = n * -1 }
                    let d = skirting.depth
                    out.append(.prism([a, b, b + n * d, a + n * d], bottom: 0, top: min(skirting.height, hi), surface: .skirting, name: "trim"))
                }
                break
            }
            out.append(.prism(rect.corners, bottom: lo, top: hi, surface: surface, name: surface == .wall || surface == .tile ? "wall" : "trim"))
            if f.kind == .radiatorBox {
                // Экран радиатора: тёмная решётка спереди, перекрытая белыми рейками.
                let face = rect.center + ay * (rect.depth / 2 + 0.002)
                let g0 = lo + min(0.1, (hi - lo) * 0.2), g1 = hi - min(0.06, (hi - lo) * 0.12)
                if let p = box(face, rect.width - 0.08, 0.004, g0, g1, .dark, "trim") { out.append(p) }
                var y = g0 + 0.015
                while y < g1 - 0.01 {
                    if let p = box(face + ay * 0.003, rect.width - 0.08, 0.004, y, y + 0.012, .trim, "trim") { out.append(p) }
                    y += 0.03
                }
            }
            // Плинтус по открытым сторонам короба, выступа и уступа на полу.
            if lo < 0.02, f.kind != .pilasterTrim, f.kind != .tileLedge {
                let c = rect.corners
                let h = min(skirting.height, hi), d = skirting.depth
                for (a, b, n) in [(c[1], c[2], ax), (c[2], c[3], ay), (c[3], c[0], ax * -1)] {
                    out.append(.prism([a, b, b + n * d, a + n * d], bottom: 0, top: h, surface: .skirting, name: "trim"))
                }
            }
        case .niche:
            // Ниша, которую не удалось вырезать в стене (стена тонкая, ниша не у стены): тень задней стенки на стене.
            let face = rect.center + ay * (rect.depth / 2 + 0.002)
            if let p = box(face, rect.width, 0.004, lo, hi, .shade, "wall") { out.append(p) }
        case .beam, .crossbar, .ceilingBox, .ceilingLevel:
            out.append(.prism(rect.corners, bottom: lo, top: hi, surface: .ceiling, name: "ceiling"))
        case .slopedCeiling:
            // Скат: тело от наклонной плоскости до потолка; нижний край — у −y детали, верх ската — у +y.
            let roof = cut >= ceiling - 0.001 ? ceiling + 0.012 : min(ceiling, cut)
            let low = min(roof, lo), high = min(roof, max(lo, full.top))
            guard roof - low > 0.003 else { break }
            // На 3 мм шире: грани у стен (колено, фронтоны) уходят в стену, без мерцания двух плоскостей.
            out.append(.wedge(rect.grown(by: 0.003).corners, bottoms: [low, low, high, high], top: roof, surface: .ceiling, name: "ceiling"))
        case .molding:
            out.append(.prism(rect.corners, bottom: lo, top: hi, surface: .trim, name: "trim"))
        case .curtainRail:
            // Карниз: профиль у потолка и два ряда бегунков.
            out.append(.prism(rect.corners, bottom: lo, top: hi, surface: .trim, name: "trim"))
        case .transom:
            // Фрамуга: белая рама 4 см и стекло.
            let frame = min(0.04, (hi - lo) / 4, rect.width / 4)
            if let p = box(rect.center, rect.width, rect.depth, lo, lo + frame, .trim, "frame") { out.append(p) }
            if let p = box(rect.center, rect.width, rect.depth, hi - frame, hi, .trim, "frame") { out.append(p) }
            for side in [-1.0, 1.0] {
                if let p = box(rect.center + ax * (side * (rect.width - frame) / 2), frame, rect.depth, lo + frame, hi - frame, .trim, "frame") { out.append(p) }
            }
            if let p = box(rect.center, rect.width - 2 * frame, rect.depth * 0.4, lo + frame, hi - frame, .glass, "glass") { out.append(p) }
        case .windowSill:
            out.append(.prism(rect.corners, bottom: lo, top: hi, surface: .trim, name: "frame"))
        case .step, .podium:
            out.append(.prism(rect.corners, bottom: 0, top: hi, surface: .floor, name: "floor"))
        case .threshold:
            // Перепад пола в проёме (по лидару до 25 см) — планкой не выше 5 см: сам перепад — уровень пола за проёмом.
            out.append(.prism(rect.corners, bottom: 0, top: min(0.05, max(hi, 0.008)), surface: .metal, name: "threshold"))
        case .rail, .cornerProfile, .panelJoint:
            let surface: Surface = f.kind == .rail ? .wood : (f.kind == .panelJoint ? .dark : .trim)
            for p in PlanFeatureShape.points(f) {
                if let part = box(p, size.along, size.across, lo, hi, surface, "trim") { out.append(part) }
            }
        case .pipe, .riser:
            for p in PlanFeatureShape.points(f) {
                out.append(.cylinder(p, radius: max(0.006, size.along / 2), bottom: lo, top: hi, surface: .pipe, name: "trim"))
            }
        case .radiator:
            // Секции по 8 см и коллекторы сверху и снизу.
            for p in PlanFeatureShape.points(f) {
                let n = max(3, Int((size.along / 0.08).rounded()))
                let pitch = size.along / Double(n)
                for i in 0..<n {
                    let c = p + ax * (-size.along / 2 + pitch * (Double(i) + 0.5))
                    if let part = box(c, pitch * 0.82, size.across, lo, hi, .enamel, "trim") { out.append(part) }
                }
                let k = min(0.04, (hi - lo) / 6)
                if let part = box(p, size.along, size.across * 0.45, lo + k, lo + 2 * k, .enamel, "trim") { out.append(part) }
                if let part = box(p, size.along, size.across * 0.45, hi - 2 * k, hi - k, .enamel, "trim") { out.append(part) }
            }
        case .vent:
            // Решётка: белая рамка, тёмный проём, жалюзи.
            for p in PlanFeatureShape.points(f) {
                if let part = box(p, size.along, size.across, lo, hi, .enamel, "trim") { out.append(part) }
                let face = p + ay * (size.across / 2 + 0.002)
                let inset = min(0.015, (hi - lo) / 5)
                if let part = box(face, size.along - 2 * inset, 0.004, lo + inset, hi - inset, .dark, "trim") { out.append(part) }
                let slats = max(2, Int(((hi - lo) - 2 * inset) / 0.035))
                for j in 1...slats {
                    let y = lo + inset + Double(j) * ((hi - lo) - 2 * inset) / Double(slats + 1)
                    if let part = box(face + ay * 0.003, size.along - 2 * inset, 0.004, y - 0.004, y + 0.004, .enamel, "trim") { out.append(part) }
                }
            }
        case .socket, .lightSwitch:
            for p in PlanFeatureShape.points(f) {
                if let part = box(p, size.along, size.across, lo, hi, .enamel, "trim") { out.append(part) }
                let face = p + ay * (size.across / 2)
                let mid = (lo + hi) / 2, side = min(size.along, hi - lo)
                if f.kind == .socket {
                    out.append(.puck(face, facing: ay, radius: side * 0.3, y: mid, thickness: 0.004, surface: .trim, name: "trim"))
                } else if let part = box(face + ay * 0.003, side * 0.6, 0.006, mid - side * 0.3, mid + side * 0.3, .trim, "trim") {
                    out.append(part)
                }
            }
        case .spotlight:
            // В сцене точки света ставит сетка светильников (`spots`); здесь — только для показа без сцены.
            guard spots else { break }
            for p in PlanFeatureShape.points(f) {
                out.append(.cylinder(p, radius: max(0.02, size.along / 2), bottom: hi - 0.006, top: hi, surface: .glow, name: "lamp"))
            }
        case .lamp:
            let wallMounted = f.wall != nil && lo < ceiling - 0.7
            for p in PlanFeatureShape.points(f) {
                if wallMounted {
                    // Бра: основание на стене и светящийся плафон.
                    let h = min(0.25, max(0.1, hi - lo))
                    let w = min(0.3, max(0.08, size.along))
                    if let part = box(p - ay * (rect.depth / 2 - 0.01), w * 0.6, 0.02, lo, lo + h, .metal, "lamp") { out.append(part) }
                    if let part = box(p, w, min(0.15, max(0.05, size.across)), lo + h * 0.15, lo + h * 0.85, .glow, "lamp") { out.append(part) }
                } else {
                    // Люстра: чашка на потолке, подвес и абажур со светящимся низом; плоская — светящийся диск.
                    let top = min(hi, cut), radius = max(0.05, size.along / 2)
                    guard top > lo + 0.005 else { continue }
                    out.append(.cylinder(p, radius: 0.06, bottom: top - 0.02, top: top, surface: .enamel, name: "lamp"))
                    if top - lo < 0.14 {
                        out.append(.cylinder(p, radius: radius, bottom: lo, top: top - 0.02, surface: .glow, name: "lamp"))
                    } else {
                        let shade = min(0.25, (top - lo) * 0.6)
                        out.append(.cylinder(p, radius: 0.004, bottom: lo + shade, top: top - 0.02, surface: .dark, name: "lamp"))
                        out.append(.cone(p, bottomRadius: radius, topRadius: radius * 0.35, bottom: lo, top: lo + shade, surface: .enamel, name: "lamp"))
                        out.append(.cylinder(p, radius: radius * 0.85, bottom: lo + 0.004, top: lo + 0.012, surface: .glow, name: "lamp"))
                    }
                }
            }
        case .skirting, .cornice, .arch:
            break // строит сама сцена: плинтус и карниз — по стенам, арку — в проёме
        }
        return out
    }

    /// Узел цилиндра, конуса или кружка (призмы сцена строит сама — с рисунком отделки в метрах).
    static func node(_ part: Part, look: (Surface) -> SCNMaterial) -> SCNNode? {
        switch part {
        case let .cylinder(p, radius, bottom, top, surface, _):
            guard top - bottom > 0.001 else { return nil }
            let shape = SCNCylinder(radius: CGFloat(radius), height: CGFloat(top - bottom))
            shape.radialSegmentCount = radius < 0.03 ? 16 : 32
            shape.materials = [look(surface)]
            let node = SCNNode(geometry: shape)
            node.position = SCNVector3(Float(p.x), Float((bottom + top) / 2), Float(p.y))
            return node
        case let .cone(p, bottomRadius, topRadius, bottom, top, surface, _):
            guard top - bottom > 0.001 else { return nil }
            let shape = SCNCone(topRadius: CGFloat(topRadius), bottomRadius: CGFloat(bottomRadius), height: CGFloat(top - bottom))
            shape.radialSegmentCount = 32
            shape.materials = [look(surface)]
            let node = SCNNode(geometry: shape)
            node.position = SCNVector3(Float(p.x), Float((bottom + top) / 2), Float(p.y))
            return node
        case let .puck(p, facing, radius, y, thickness, surface, _):
            let shape = SCNCylinder(radius: CGFloat(radius), height: CGFloat(thickness))
            shape.radialSegmentCount = 20
            shape.materials = [look(surface)]
            let node = SCNNode(geometry: shape)
            let axis = simd_normalize(SIMD3<Float>(Float(facing.x), 0, Float(facing.y)))
            node.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: axis)
            let c = p + facing * (thickness / 2)
            node.position = SCNVector3(Float(c.x), Float(y), Float(c.y))
            return node
        case let .wedge(polygon, bottoms, top, surface, _):
            return wedge(polygon, bottoms: bottoms, top: top, material: look(surface))
        case let .prism(polygon, bottom, top, surface, _):
            guard polygon.count >= 3, top - bottom > 0.002 else { return nil }
            let path = UIBezierPath()
            path.move(to: CGPoint(x: polygon[0].x, y: polygon[0].y))
            for point in polygon.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
            path.close()
            let shape = SCNShape(path: path, extrusionDepth: CGFloat(top - bottom))
            shape.materials = [look(surface)]
            let node = SCNNode(geometry: shape)
            node.eulerAngles.x = .pi / 2
            node.position.y = Float((bottom + top) / 2)
            return node
        }
    }

    /// Выпуклое тело с наклонным низом: грани с плоскими нормалями, обращёнными наружу (от середины тела).
    static func wedge(_ polygon: [PlanPoint], bottoms: [Double], top: Double, material: SCNMaterial) -> SCNNode? {
        guard polygon.count >= 3, bottoms.count == polygon.count, bottoms.contains(where: { top - $0 > 0.002 }) else { return nil }
        let low = polygon.indices.map { SIMD3<Float>(Float(polygon[$0].x), Float(min(top, bottoms[$0])), Float(polygon[$0].y)) }
        let high = polygon.map { SIMD3<Float>(Float($0.x), Float(top), Float($0.y)) }
        let middle = (low + high).reduce(SIMD3<Float>(repeating: 0), +) / Float(low.count + high.count)
        var vertices: [SCNVector3] = [], normals: [SCNVector3] = [], indices: [UInt32] = []
        func face(_ ring: [SIMD3<Float>]) {
            guard ring.count >= 3 else { return }
            var n = SIMD3<Float>(repeating: 0)
            for k in 1..<(ring.count - 1) { n += simd_cross(ring[k] - ring[0], ring[k + 1] - ring[0]) }
            guard simd_length(n) > 1e-7 else { return }
            let centre = ring.reduce(SIMD3<Float>(repeating: 0), +) / Float(ring.count)
            var ordered = ring
            if simd_dot(n, centre - middle) < 0 { ordered.reverse(); n = -n }
            n = simd_normalize(n)
            let base = UInt32(vertices.count)
            for v in ordered {
                vertices.append(SCNVector3(v.x, v.y, v.z))
                normals.append(SCNVector3(n.x, n.y, n.z))
            }
            for k in 1..<(ordered.count - 1) { indices += [base, base + UInt32(k), base + UInt32(k + 1)] }
        }
        face(low)
        face(high)
        for i in polygon.indices {
            let j = (i + 1) % polygon.count
            face([low[i], low[j], high[j], high[i]])
        }
        guard !indices.isEmpty else { return nil }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    // MARK: Что сцена строит сама

    /// Плинтус по скану или фото: высота и толщина; nil — плинтуса в деталях нет (обычный 8 см).
    static func skirting(_ plan: FloorPlan) -> (height: Double, depth: Double)? {
        guard let f = plan.features.first(where: { $0.kind == .skirting }) else { return nil }
        return (min(0.25, max(0.03, ok(f.height) ?? 0.08)), min(0.03, max(0.008, ok(f.depth) ?? 0.015)))
    }

    /// Потолочный плинтус (карниз, молдинг у потолка): высота и вынос; nil — обычный 6 × 3 см.
    static func cornice(_ plan: FloorPlan) -> (height: Double, depth: Double)? {
        guard let f = plan.features.first(where: { $0.kind == .cornice }) else { return nil }
        return (min(0.25, max(0.02, ok(f.height) ?? 0.06)), min(0.2, max(0.01, ok(f.depth) ?? 0.03)))
    }

    /// Деталь вида `kind` у проёма: связанная с ним (`opening`) или стоящая в нём (по месту на плане).
    private static func feature(_ kind: PlanFeature.Kind, at gap: WallBody.Gap, in plan: FloorPlan, along: Double, across: Double) -> PlanFeature? {
        let items = plan.features.filter { $0.kind == kind }
        guard !items.isEmpty else { return nil }
        if let linked = items.first(where: { $0.opening == gap.opening.id }) { return linked }
        let width = gap.innerStart.distance(to: gap.innerEnd)
        guard width > 1e-6 else { return nil }
        let u = (gap.innerEnd - gap.innerStart) * (1 / width)
        return items.first { f in
            // Привязанная к другому (существующему) проёму — не эта.
            if let other = f.opening, plan.segments.contains(where: { $0.id == other }) { return false }
            guard let c = f.center else { return false }
            let s = (c - gap.innerStart).dot(u), off = (c - gap.innerStart).dot(gap.outward)
            return s >= -along && s <= width + along && off >= -across && off <= gap.thickness + across
        }
    }

    /// Арка этого проёма (проём без двери).
    static func arch(at gap: WallBody.Gap, in plan: FloorPlan) -> PlanFeature? {
        feature(.arch, at: gap, in: plan, along: 0.2, across: 0.5)
    }

    /// Подоконник этого окна по скану или фото.
    static func sill(at gap: WallBody.Gap, in plan: FloorPlan) -> PlanFeature? {
        feature(.windowSill, at: gap, in: plan, along: 0.3, across: 0.6)
    }

    /// Скруглённый верх арки: стена между прямоугольным проёмом и дугой — на всю толщину стены в проёме (дуга — это и
    /// откос арки). `top` — верх проёма от пола; пята — `arch.bottom`, иначе верх минус подъём; подъём не известен —
    /// полукруг. Подъём не меньше половины ширины — полукруг (эллипс), меньше — лучковая арка (дуга окружности).
    static func archInfill(_ arch: PlanFeature, gap: WallBody.Gap, top: Double, material: SCNMaterial) -> SCNNode? {
        let width = gap.innerStart.distance(to: gap.innerEnd)
        guard width > 0.3, top > 0.8 else { return nil }
        let a = width / 2
        // Высота детали — подъём дуги над пятой (`bottom`). Арка из команды или с фото без пяты бывает записана высотой
        // всего проёма (от пола): подъём тогда не известен — полукруг.
        let whole = (arch.bottom ?? 0) < 0.3 && (ok(arch.height) ?? 0) > 1.2
        var rise = min((whole ? nil : ok(arch.height)) ?? a, top - 0.6, width)
        let spring = min((whole ? nil : ok(arch.bottom)).map { max(0.3, $0) } ?? top - rise, top - 0.02)
        rise = min(rise, top - spring - 0.002)
        guard rise > 0.02 else { return nil }
        let u = (gap.innerEnd - gap.innerStart) * (1 / width)
        // Форма по скану (полукруг, эллипс, лучковая, романтика, трапеция, полуарка); полуарка — скруглением у своего
        // конца: ось детали против хода проёма — зеркально.
        let mirrored = PlanPoint(x: cos(arch.rotation), y: sin(arch.rotation)).dot(u) < 0
        var points = ArchProfile.curve(shape: arch.shape, halfWidth: a, spring: spring, rise: rise, radius: arch.radius, steps: 48)
        if mirrored { points = points.reversed().map { PlanPoint(x: -$0.x, y: $0.y) } }
        let curve = points.map { CGPoint(x: $0.x, y: $0.y) }
        let path = UIBezierPath()
        path.move(to: CGPoint(x: -a, y: top))
        path.addLine(to: CGPoint(x: a, y: top))
        for point in curve { path.addLine(to: point) }
        path.close()
        let shape = SCNShape(path: path, extrusionDepth: CGFloat(gap.thickness))
        shape.materials = [material]
        let node = SCNNode(geometry: shape)
        node.eulerAngles.y = -Float(atan2(u.y, u.x))
        let c = gap.innerStart + u * a + gap.outward * (gap.thickness / 2)
        node.position = SCNVector3(Float(c.x), 0, Float(c.y))
        return node
    }

    /// Кусок стены с нишами: вокруг ниши стена на всю толщину, за нишей — тоньше на её глубину (настоящее углубление:
    /// откосы, низ, верх и задняя стенка). nil — ниш на этом куске нет. `cut` — высота стен сцены. `skirting` — отрезки
    /// лицевой линии под плинтус (ниша от пола его прерывает), `niches` — вырезанные ниши.
    static func wallBlocks(_ piece: WallBody.Piece, plan: FloorPlan, cut: Double)
        -> (blocks: [(polygon: [PlanPoint], bottom: Double, top: Double)], skirting: [(PlanPoint, PlanPoint)], niches: [UUID])? {
        let niches = plan.features.filter { $0.kind == .niche && $0.center != nil }
        guard !niches.isEmpty else { return nil }
        let s0 = piece.innerStart, s1 = piece.innerEnd
        let length = s0.distance(to: s1)
        guard length > 0.1 else { return nil }
        let d = (s1 - s0) * (1 / length), o = piece.outward
        let t = (piece.outerStart - s0).dot(o)
        guard t > 0.04 else { return nil }
        var cuts: [(a: Double, b: Double, lo: Double, hi: Double, depth: Double, id: UUID)] = []
        for f in niches {
            guard let c = f.center else { continue }
            let s = (c - s0).dot(d), off = (c - s0).dot(o)   // off > 0 — в толще стены
            guard s >= 0, s <= length, off > -0.25, off < t + 0.1 else { continue }
            let w = ok(f.width) ?? PlanFeatureShape.extent(f).along
            let a = max(0.02, s - w / 2), b = min(length - 0.02, s + w / 2)
            let vertical = PlanFeatureShape.span(f, ceiling: plan.ceilingHeight)
            let lo = max(0, vertical.bottom), hi = min(cut, vertical.top)
            let depth = min(ok(f.depth) ?? PlanFeatureShape.spec(.niche).across, t - 0.015)
            guard b - a > 0.05, hi - lo > 0.05, depth > 0.015, !cuts.contains(where: { $0.a < b && a < $0.b }) else { continue }
            cuts.append((a, b, lo, hi, depth, f.id))
        }
        guard !cuts.isEmpty else { return nil }
        cuts.sort { $0.a < $1.a }
        func inner(_ s: Double) -> PlanPoint { s <= 0 ? s0 : (s >= length ? s1 : s0 + d * s) }
        func outer(_ s: Double) -> PlanPoint { s <= 0 ? piece.outerStart : (s >= length ? piece.outerEnd : s0 + d * s + o * t) }
        var blocks: [(polygon: [PlanPoint], bottom: Double, top: Double)] = []
        var skirting: [(PlanPoint, PlanPoint)] = []
        var at = 0.0, skirtFrom = 0.0
        for n in cuts {
            if n.a > at + 0.001 { blocks.append(([inner(at), inner(n.a), outer(n.a), outer(at)], 0, cut)) }
            let middle = [inner(n.a), inner(n.b), outer(n.b), outer(n.a)]
            if n.lo > 0.003 { blocks.append((middle, 0, n.lo)) }
            if n.hi < cut - 0.003 { blocks.append((middle, n.hi, cut)) }
            blocks.append(([inner(n.a) + o * n.depth, inner(n.b) + o * n.depth, outer(n.b), outer(n.a)], n.lo, n.hi))
            if n.lo < 0.1 { skirting.append((inner(skirtFrom), inner(n.a))); skirtFrom = n.b }
            at = n.b
        }
        if at < length - 0.001 { blocks.append(([inner(at), inner(length), outer(length), outer(at)], 0, cut)) }
        skirting.append((inner(skirtFrom), inner(length)))
        return (blocks, skirting, cuts.map(\.id))
    }

    /// Точки света со скана или фото (места точечных светильников); пусто — сцена ставит сетку светильников.
    static func spots(_ plan: FloorPlan) -> [PlanPoint] {
        plan.features.filter { $0.kind == .spotlight }.flatMap { PlanFeatureShape.points($0) }
    }

    /// Низ потолка в точке: под балкой, коробом или перепадом потолка — их низ, иначе `ceiling`.
    static func ceilingUnderside(at p: PlanPoint, plan: FloorPlan, ceiling: Double) -> Double {
        var y = ceiling
        for f in plan.features where [.beam, .crossbar, .ceilingBox, .ceilingLevel, .slopedCeiling].contains(f.kind) {
            guard let rect = PlanFeatureShape.rect(f), rect.contains(p) else { continue }
            let range = span(f, plan: plan, ceiling: ceiling)
            if f.kind == .slopedCeiling {
                // Под скатом потолок наклонный: от низа у нижнего края (−y) до верха ската (+y).
                let t = min(1, max(0, ((p - rect.center).dot(rect.axisY) + rect.depth / 2) / max(0.01, rect.depth)))
                y = min(y, range.bottom + (range.top - range.bottom) * t)
            } else {
                y = min(y, range.bottom)
            }
        }
        return y
    }
}

// MARK: - Картинки каталога

extension Room3DBuilder {
    /// Узел предмета каталога — тот же, что студия ставит в комнату (картинки плиток каталога): цвет по виду предмета,
    /// материал и «Отразить» как в сцене. Начало координат — середина низа предмета, перед — к +z.
    static func catalogNode(for item: DesignFurniture) -> SCNNode {
        // Цвета самого предмета (корпус, обивка, подушки) — материалы сцены, не интерфейс: тема на них не влияет.
        let tint = item.color.flatMap { UIColor(hexString: $0) }
        let color = tint ?? (item.model == "appliance" ? FurnitureCase.steel : UIColor(FurnitureStyle.color(item.model)))
        let accent = UIColor(red: 0.84, green: 0.64, blue: 0.42, alpha: 1)
        let node = furniture(kind: item.kind, name: item.name, width: CGFloat(max(0.03, item.width)), depth: CGFloat(max(0.03, item.depth)),
                             color: color, accent: accent, height: item.height.map { CGFloat($0) })
        if let id = item.material {
            FurnitureMaterialCatalog.apply(id, to: node, baseColor: color, tint: tint)
        }
        if item.mirrored == true { mirror(node) }
        return node
    }
}
