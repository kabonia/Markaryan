import SceneKit
import UIKit
import simd

// MARK: - Выгрузка 3D в glTF Binary (.glb) — формат Blender, Unity, Unreal, Sketchfab, сайтов и Android.
// SceneKit и glTF считают одинаково: Y вверх, метры, текстурные координаты от левого верхнего угла картинки.
// Положение каждого узла «запекается» в вершины; у каждого куска своя отделка: цвет или фототекстура.

enum GLBExport {
    enum Failure: LocalizedError {
        case empty
        var errorDescription: String? { "В модели нет поверхностей для выгрузки.".tr }
    }

    /// Сцена целиком. package — USDZ, из которого сцена загружена: текстуры внутри пакета достаём сами.
    static func data(scene: SCNScene, package: URL? = nil) throws -> Data {
        let builder = GLBBuilder()
        let entries = package.map { USDZPackage.entries(in: $0) } ?? []
        scene.rootNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry, !(geometry is SCNFloor), !GLBBuilder.hidden(node) else { return }
            if let package {
                for material in geometry.materials {
                    USDZPackage.resolveTextures(material, package: package)
                    USDZPackage.resolveOpaque(material.diffuse, package: package, entries: entries)
                }
            }
            // Фигуры SceneKit (SCNBox, SCNCylinder, SCNShape…) отдают «единичную» заготовку, а размеры держат отдельно:
            // строим их сетку сами по настоящим размерам.
            if type(of: geometry) != SCNGeometry.self, let baked = FigureMesh.bake(geometry) {
                builder.add(baked, transform: node.simdWorldTransform, name: node.name)
            } else {
                builder.add(geometry, transform: node.simdWorldTransform, name: node.name)
            }
        }
        guard builder.hasMeshes else { throw Failure.empty }
        return try builder.glb()
    }

    /// Файл модели (USDZ, OBJ…) → GLB во временной папке.
    static func export(model url: URL, name: String) throws -> URL {
        let scene = try SCNScene(url: url, options: nil)
        let bytes = try Self.data(scene: scene, package: url.pathExtension.lowercased() == "usdz" ? url : nil)
        return try save(bytes, name: name)
    }

    /// Готовая сцена (комната, дом) → GLB во временной папке.
    static func export(scene: SCNScene, name: String) throws -> URL {
        try save(data(scene: scene), name: name)
    }

    private static func save(_ data: Data, name: String) throws -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let url = ExportFiles.url("\(safe.isEmpty ? "model" : safe).glb")
        try data.write(to: url, options: .atomic)
        return url
    }
}

/// Сборщик файла: двоичный буфер (вершины, индексы, картинки) + описание glTF в JSON.
final class GLBBuilder {
    private struct MaterialKey: Hashable { let id: ObjectIdentifier?; let textured: Bool }

    private var bin = Data()
    private var bufferViews: [[String: Any]] = []
    private var accessors: [[String: Any]] = []
    private var meshes: [[String: Any]] = []
    private var nodes: [[String: Any]] = []
    private var materials: [[String: Any]] = []
    private var textures: [[String: Any]] = []
    private var images: [[String: Any]] = []
    private var samplers: [[String: Any]] = []
    private var materialIndex: [MaterialKey: Int] = [:]
    private var imageIndex: [String: (index: Int, alpha: Bool)] = [:]
    /// Картинки живут до конца выгрузки: их адреса — ключи в imageIndex.
    private var retained: [AnyObject] = []
    private var unlit = false

    var hasMeshes: Bool { !meshes.isEmpty }

    /// Скрытый узел (или скрыт кто‑то из родителей) не выгружаем.
    static func hidden(_ node: SCNNode) -> Bool {
        var current: SCNNode? = node
        while let n = current {
            if n.isHidden || n.opacity < 0.01 { return true }
            current = n.parent
        }
        return false
    }

    func add(_ geometry: SCNGeometry, transform: simd_float4x4, name: String?) {
        guard let vertexSource = geometry.sources(for: .vertex).first else { return }
        let local = EditableMesh.floats(vertexSource, components: 3)
        guard !local.isEmpty else { return }
        let linear = simd_float3x3(SIMD3(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
                                   SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z),
                                   SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z))
        let determinant = linear.determinant
        guard abs(determinant) > 1e-12 else { return }
        let normalMatrix = linear.inverse.transpose
        let positions = local.map { p -> SIMD3<Float> in
            let w = transform * SIMD4<Float>(p[0], p[1], p[2], 1)
            return SIMD3(w.x.isFinite ? w.x : 0, w.y.isFinite ? w.y : 0, w.z.isFinite ? w.z : 0)
        }
        let rawNormals = geometry.sources(for: .normal).first.map { EditableMesh.floats($0, components: 3) } ?? []
        let normals: [SIMD3<Float>] = rawNormals.count == positions.count ? rawNormals.map { n in
            let v = normalMatrix * SIMD3<Float>(n[0], n[1], n[2])
            let length = simd_length(v)
            return length > 1e-8 && length.isFinite ? v / length : SIMD3(0, 1, 0)
        } : []
        let rawUVs = geometry.sources(for: .texcoord).first.map { EditableMesh.floats($0, components: 2) } ?? []
        let uvs: [SIMD2<Float>] = rawUVs.count == positions.count ? rawUVs.map { SIMD2($0[0], $0[1]) } : []
        let rawColors = geometry.sources(for: .color).first.map { EditableMesh.floats($0, components: 3) } ?? []
        let colors: [SIMD3<Float>] = rawColors.count == positions.count ? rawColors.map { SIMD3($0[0], $0[1], $0[2]) } : []
        // Зеркальное положение узла выворачивает треугольники — возвращаем обход.
        let mirrored = determinant < 0
        var primitives: [[String: Any]] = []
        for (index, element) in geometry.elements.enumerated() {
            var triangles = Self.triangles(element, positions: positions).filter { t in
                simd_length_squared(simd_cross(positions[Int(t.y)] - positions[Int(t.x)], positions[Int(t.z)] - positions[Int(t.x)])) > 1e-18
            }
            guard !triangles.isEmpty else { continue }
            if mirrored { triangles = triangles.map { SIMD3($0.x, $0.z, $0.y) } }
            let material = geometry.materials.isEmpty ? nil : geometry.materials[index % geometry.materials.count]
            primitives.append(primitive(triangles, positions: positions, normals: normals, uvs: uvs, colors: colors, material: material))
        }
        guard !primitives.isEmpty else { return }
        var mesh: [String: Any] = ["primitives": primitives]
        var node: [String: Any] = ["mesh": meshes.count]
        if let name, !name.isEmpty { mesh["name"] = name; node["name"] = name }
        meshes.append(mesh)
        nodes.append(node)
    }

    // MARK: Треугольники из любых граней SceneKit

    /// Треугольники, полосы треугольников и многоугольники (так SceneKit хранит SCNShape: пол, стены). Линии и точки — пропускаем.
    static func triangles(_ element: SCNGeometryElement, positions: [SIMD3<Float>]) -> [SIMD3<Int32>] {
        switch element.primitiveType {
        case .triangles:
            return EditableMesh.triangles(element, vertexCount: positions.count)
        case .triangleStrip:
            let list = indices(element)
            guard list.count >= 3 else { return [] }
            var out: [SIMD3<Int32>] = []
            for k in 0..<(min(list.count, element.primitiveCount + 2) - 2) {
                let t = k % 2 == 0 ? SIMD3(list[k], list[k + 1], list[k + 2]) : SIMD3(list[k + 1], list[k], list[k + 2])
                if t.x != t.y, t.y != t.z, t.x != t.z, valid(t, positions.count) { out.append(t) }
            }
            return out
        case .polygon:
            // Сначала primitiveCount чисел — сколько углов у каждого многоугольника, затем сами номера вершин.
            let list = indices(element)
            let count = element.primitiveCount
            guard list.count > count else { return [] }
            var out: [SIMD3<Int32>] = []
            var cursor = count
            for p in 0..<count {
                let corners = Int(list[p])
                guard corners >= 3, cursor + corners <= list.count else { cursor += max(0, corners); continue }
                let polygon = Array(list[cursor..<(cursor + corners)])
                cursor += corners
                guard polygon.allSatisfy({ $0 >= 0 && Int($0) < positions.count }) else { continue }
                for (a, b, c) in earClip(polygon.map { positions[Int($0)] }) {
                    out.append(SIMD3(polygon[a], polygon[b], polygon[c]))
                }
            }
            return out
        default:
            return []
        }
    }

    private static func valid(_ t: SIMD3<Int32>, _ count: Int) -> Bool {
        t.x >= 0 && t.y >= 0 && t.z >= 0 && Int(t.x) < count && Int(t.y) < count && Int(t.z) < count
    }

    private static func indices(_ element: SCNGeometryElement) -> [Int32] {
        let bytes = max(1, element.bytesPerIndex)
        return element.data.withUnsafeBytes { raw in
            (0..<(raw.count / bytes)).map { k -> Int32 in
                switch bytes {
                case 1: return Int32(raw.load(fromByteOffset: k, as: UInt8.self))
                case 2: return Int32(raw.loadUnaligned(fromByteOffset: k * 2, as: UInt16.self))
                default: return Int32(bitPattern: raw.loadUnaligned(fromByteOffset: k * 4, as: UInt32.self))
                }
            }
        }
    }

    /// Многоугольник (в том числе невыпуклый — пол Г‑образной комнаты) → треугольники «отрезанием ушей».
    /// Обход сохраняется, поэтому лицевая сторона остаётся той же.
    static func earClip(_ corners: [SIMD3<Float>]) -> [(Int, Int, Int)] {
        let n = corners.count
        guard n >= 3 else { return [] }
        if n == 3 { return [(0, 1, 2)] }
        // Нормаль по Ньюэллу → проекция на плоскость без самой «длинной» оси.
        var normal = SIMD3<Float>(repeating: 0)
        for i in 0..<n {
            let a = corners[i], b = corners[(i + 1) % n]
            normal += SIMD3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
        }
        let m = simd_abs(normal)
        let flat: [SIMD2<Float>] = corners.map { p in
            m.x >= m.y && m.x >= m.z ? SIMD2(p.y, p.z) : (m.y >= m.z ? SIMD2(p.z, p.x) : SIMD2(p.x, p.y))
        }
        var area: Float = 0
        for i in 0..<n { let a = flat[i], b = flat[(i + 1) % n]; area += a.x * b.y - b.x * a.y }
        let ccw = area > 0
        func inside(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Bool {
            func side(_ u: SIMD2<Float>, _ v: SIMD2<Float>, _ w: SIMD2<Float>) -> Float { (v.x - u.x) * (w.y - u.y) - (v.y - u.y) * (w.x - u.x) }
            let d1 = side(a, b, p), d2 = side(b, c, p), d3 = side(c, a, p)
            let negative = d1 < 0 || d2 < 0 || d3 < 0, positive = d1 > 0 || d2 > 0 || d3 > 0
            return !(negative && positive)
        }
        var ring = Array(0..<n)
        var out: [(Int, Int, Int)] = []
        while ring.count > 3 {
            var clipped = false
            for i in ring.indices {
                let ip = ring[(i + ring.count - 1) % ring.count], ic = ring[i], inx = ring[(i + 1) % ring.count]
                let a = flat[ip], b = flat[ic], c = flat[inx]
                let cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
                guard abs(cross) > 1e-10, (cross > 0) == ccw else { continue }
                if ring.contains(where: { $0 != ip && $0 != ic && $0 != inx && inside(flat[$0], a, b, c) }) { continue }
                out.append((ip, ic, inx))
                ring.remove(at: i)
                clipped = true
                break
            }
            // Вырожденный остаток (точки на одной прямой) — веером.
            if !clipped { break }
        }
        for k in 1..<max(1, ring.count - 1) { out.append((ring[0], ring[k], ring[k + 1])) }
        return out
    }

    /// Кусок с одной отделкой: только его вершины, по порядку.
    private func primitive(_ triangles: [SIMD3<Int32>], positions: [SIMD3<Float>], normals: [SIMD3<Float>], uvs: [SIMD2<Float>],
                           colors: [SIMD3<Float>], material: SCNMaterial?) -> [String: Any] {
        var map = [Int32](repeating: -1, count: positions.count)
        var p: [Float] = [], n: [Float] = [], t: [Float] = [], c: [Float] = []
        p.reserveCapacity(triangles.count * 3)
        var indices: [UInt32] = []
        indices.reserveCapacity(triangles.count * 3)
        var lower = SIMD3<Float>(repeating: .greatestFiniteMagnitude), upper = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        let transform = material.map(\.diffuse.contentsTransform)
        let moveUV = transform.map { !SCNMatrix4IsIdentity($0) } ?? false
        for triangle in triangles {
            for k in 0..<3 {
                let old = Int(triangle[k])
                if map[old] < 0 {
                    map[old] = Int32(p.count / 3)
                    let v = positions[old]
                    p.append(v.x); p.append(v.y); p.append(v.z)
                    lower = simd_min(lower, v); upper = simd_max(upper, v)
                    if !normals.isEmpty { let m = normals[old]; n.append(m.x); n.append(m.y); n.append(m.z) }
                    if !uvs.isEmpty {
                        var u = uvs[old]
                        // Повтор плитки в SceneKit (contentsTransform) — сразу в координатах текстуры.
                        if moveUV, let m = transform {
                            u = SIMD2(m.m11 * u.x + m.m21 * u.y + m.m41, m.m12 * u.x + m.m22 * u.y + m.m42)
                        }
                        t.append(u.x); t.append(u.y)
                    }
                    if !colors.isEmpty { let q = colors[old]; c.append(q.x); c.append(q.y); c.append(q.z) }
                }
                indices.append(UInt32(map[old]))
            }
        }
        let count = p.count / 3
        var attributes: [String: Any] = [:]
        attributes["POSITION"] = accessor(view(floats: p), componentType: 5126, count: count, type: "VEC3", min: lower, max: upper)
        if !n.isEmpty { attributes["NORMAL"] = accessor(view(floats: n), componentType: 5126, count: count, type: "VEC3") }
        if !t.isEmpty { attributes["TEXCOORD_0"] = accessor(view(floats: t), componentType: 5126, count: count, type: "VEC2") }
        if !c.isEmpty { attributes["COLOR_0"] = accessor(view(floats: c), componentType: 5126, count: count, type: "VEC3") }
        let indexAccessor = accessor(view(indices.withUnsafeBufferPointer { Data(buffer: $0) }, target: 34963),
                                     componentType: 5125, count: indices.count, type: "SCALAR")
        return ["attributes": attributes, "indices": indexAccessor, "mode": 4,
                "material": materialIndex(material, textured: !t.isEmpty)]
    }

    // MARK: Отделка

    private func materialIndex(_ material: SCNMaterial?, textured: Bool) -> Int {
        let key = MaterialKey(id: material.map { ObjectIdentifier($0) }, textured: textured)
        if let index = materialIndex[key] { return index }
        var pbr: [String: Any] = [:]
        var entry: [String: Any] = [:]
        var color = SIMD4<Double>(1, 1, 1, 1)
        var metallic = 0.0, roughness = 0.85
        if let material {
            let contents = material.diffuse.contents
            if let rgba = Self.color(contents) {
                color = rgba
            } else if textured, let texture = texture(contents, property: material.diffuse) {
                pbr["baseColorTexture"] = ["index": texture.index]
                if texture.alpha { entry["alphaMode"] = "MASK" }
            }
            color.w *= Double(material.transparency)
            if let value = Self.number(material.metalness.contents) { metallic = min(1, max(0, value)) }
            if let value = Self.number(material.roughness.contents) ?? Self.tone(material.roughness.contents) { roughness = min(1, max(0, value)) }
            if material.isDoubleSided { entry["doubleSided"] = true }
            if material.lightingModel == .constant {
                entry["extensions"] = ["KHR_materials_unlit": [String: Any]()]
                unlit = true
            }
            if let name = material.name, !name.isEmpty { entry["name"] = name }
        }
        if color.w < 0.995 { entry["alphaMode"] = "BLEND" }
        pbr["baseColorFactor"] = [color.x, color.y, color.z, color.w]
        pbr["metallicFactor"] = metallic
        pbr["roughnessFactor"] = roughness
        entry["pbrMetallicRoughness"] = pbr
        materials.append(entry)
        materialIndex[key] = materials.count - 1
        return materials.count - 1
    }

    /// Матовость картинкой: в файл уходит её средний тон.
    private static func tone(_ contents: Any?) -> Double? {
        guard let image = (contents as? UIImage)?.cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn: Bool = pixel.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        return drawn ? Double(pixel[0]) / 255 : nil
    }

    private func texture(_ contents: Any?, property: SCNMaterialProperty) -> (index: Int, alpha: Bool)? {
        guard let contents, let found = Self.image(contents) else { return nil }
        let (key, image) = found
        let picture: (index: Int, alpha: Bool)
        if let cached = imageIndex[key] {
            picture = cached
        } else {
            guard let encoded = Self.encode(image) else { return nil }
            retained.append(image)
            images.append(["bufferView": view(encoded.data, target: nil), "mimeType": encoded.mime])
            picture = (images.count - 1, encoded.alpha)
            imageIndex[key] = picture
        }
        samplers.append(["magFilter": 9729, "minFilter": 9987, "wrapS": Self.wrap(property.wrapS), "wrapT": Self.wrap(property.wrapT)])
        textures.append(["source": picture.index, "sampler": samplers.count - 1])
        return (textures.count - 1, picture.alpha)
    }

    private static func image(_ contents: Any) -> (String, UIImage)? {
        if let image = contents as? UIImage { return ("object-\(ObjectIdentifier(image).hashValue)", image) }
        if CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
            let cg = contents as! CGImage
            return ("object-\(ObjectIdentifier(cg).hashValue)", UIImage(cgImage: cg))
        }
        if let url = contents as? URL, let image = UIImage(contentsOfFile: url.path) { return ("url-\(url.absoluteString)", image) }
        if let path = contents as? String, let image = UIImage(contentsOfFile: path) ?? UIImage(named: path) { return ("path-\(path)", image) }
        return nil
    }

    /// Непрозрачная картинка — JPEG (меньше файл), с прозрачностью — PNG. Поворот EXIF — сразу в пикселях.
    private static func encode(_ image: UIImage) -> (data: Data, mime: String, alpha: Bool)? {
        var picture = image
        if image.imageOrientation != .up || image.cgImage == nil {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            picture = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
        }
        guard let cg = picture.cgImage else { return nil }
        let alpha = ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(cg.alphaInfo)
        if alpha, let png = picture.pngData() { return (png, "image/png", true) }
        guard let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.9) else { return nil }
        return (jpeg, "image/jpeg", false)
    }

    private static func wrap(_ mode: SCNWrapMode) -> Int {
        switch mode {
        case .repeat: return 10497
        case .mirror: return 33648
        default: return 33071
        }
    }

    /// Цвет SceneKit (sRGB) → линейный, как требует glTF.
    private static func color(_ contents: Any?) -> SIMD4<Double>? {
        guard let contents else { return nil }
        let ui: UIColor
        if let color = contents as? UIColor {
            ui = color
        } else if CFGetTypeID(contents as CFTypeRef) == CGColor.typeID {
            ui = UIColor(cgColor: contents as! CGColor)
        } else {
            return nil
        }
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return SIMD4(Double(linear(Float(r))), Double(linear(Float(g))), Double(linear(Float(b))), Double(min(1, max(0, a))))
    }

    private static func linear(_ value: Float) -> Float {
        let x = min(1, max(0, value))
        return x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4)
    }

    private static func number(_ contents: Any?) -> Double? {
        if let number = contents as? NSNumber { return number.doubleValue }
        if let color = contents as? UIColor {
            var white: CGFloat = 0, alpha: CGFloat = 0
            if color.getWhite(&white, alpha: &alpha) { return Double(white) }
        }
        return nil
    }

    // MARK: Двоичный буфер и описание

    private func view(_ data: Data, target: Int?) -> Int {
        while bin.count % 4 != 0 { bin.append(0) }
        var entry: [String: Any] = ["buffer": 0, "byteOffset": bin.count, "byteLength": data.count]
        if let target { entry["target"] = target }
        bin.append(data)
        bufferViews.append(entry)
        return bufferViews.count - 1
    }

    private func view(floats: [Float]) -> Int {
        view(floats.withUnsafeBufferPointer { Data(buffer: $0) }, target: 34962)
    }

    private func accessor(_ view: Int, componentType: Int, count: Int, type: String,
                          min: SIMD3<Float>? = nil, max: SIMD3<Float>? = nil) -> Int {
        var entry: [String: Any] = ["bufferView": view, "componentType": componentType, "count": count, "type": type]
        if let min, let max {
            entry["min"] = [Double(min.x), Double(min.y), Double(min.z)]
            entry["max"] = [Double(max.x), Double(max.y), Double(max.z)]
        }
        accessors.append(entry)
        return accessors.count - 1
    }

    func glb() throws -> Data {
        while bin.count % 4 != 0 { bin.append(0) }
        var json: [String: Any] = [
            "asset": ["version": "2.0", "generator": "BuildPlan 3D"],
            "scene": 0,
            "scenes": [["nodes": Array(0..<nodes.count)]],
            "nodes": nodes,
            "meshes": meshes,
            "accessors": accessors,
            "bufferViews": bufferViews,
            "buffers": [["byteLength": bin.count]],
        ]
        if !materials.isEmpty { json["materials"] = materials }
        if !images.isEmpty { json["images"] = images }
        if !textures.isEmpty { json["textures"] = textures; json["samplers"] = samplers }
        if unlit { json["extensionsUsed"] = ["KHR_materials_unlit"] }
        var text = try JSONSerialization.data(withJSONObject: json, options: [.withoutEscapingSlashes])
        while text.count % 4 != 0 { text.append(0x20) }
        var out = Data()
        out.reserveCapacity(28 + text.count + bin.count)
        func word(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) } }
        word(0x4654_6C67)                                   // «glTF»
        word(2)
        word(UInt32(12 + 8 + text.count + 8 + bin.count))
        word(UInt32(text.count)); word(0x4E4F_534A)         // «JSON»
        out.append(text)
        word(UInt32(bin.count)); word(0x004E_4942)          // «BIN»
        out.append(bin)
        return out
    }
}

// MARK: - Фигуры SceneKit → обычные сетки настоящего размера

/// Вершины, нормали и координаты текстуры фигуры; оси и центр — как у фигур SceneKit.
struct FigureMesh {
    var positions: [SCNVector3] = []
    var normals: [SCNVector3] = []
    var coords: [CGPoint] = []
    var indices: [Int32] = []

    private mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ u: Float, _ v: Float) -> Int32 {
        positions.append(SCNVector3(p.x, p.y, p.z))
        normals.append(SCNVector3(n.x, n.y, n.z))
        coords.append(CGPoint(x: CGFloat(u), y: CGFloat(v)))
        return Int32(positions.count - 1)
    }

    /// Четырёхугольник a‑b‑c‑d (против часовой, если смотреть с лица).
    private mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, _ n: SIMD3<Float>) {
        let i0 = vertex(a, n, 0, 1), i1 = vertex(b, n, 1, 1), i2 = vertex(c, n, 1, 0), i3 = vertex(d, n, 0, 0)
        indices += [i0, i1, i2, i0, i2, i3]
    }

    static func bake(_ geometry: SCNGeometry) -> SCNGeometry? {
        var mesh = FigureMesh()
        switch geometry {
        case let box as SCNBox: mesh.box(Float(box.width), Float(box.height), Float(box.length))
        case let plane as SCNPlane: mesh.plane(Float(plane.width), Float(plane.height))
        case let cylinder as SCNCylinder: mesh.frustum(bottom: Float(cylinder.radius), top: Float(cylinder.radius), height: Float(cylinder.height))
        case let cone as SCNCone: mesh.frustum(bottom: Float(cone.bottomRadius), top: Float(cone.topRadius), height: Float(cone.height))
        case let tube as SCNTube: mesh.tube(inner: Float(tube.innerRadius), outer: Float(tube.outerRadius), height: Float(tube.height))
        case let sphere as SCNSphere: mesh.sphere(Float(sphere.radius))
        case let capsule as SCNCapsule: mesh.capsule(radius: Float(capsule.capRadius), height: Float(capsule.height))
        case let pyramid as SCNPyramid: mesh.pyramid(Float(pyramid.width), Float(pyramid.height), Float(pyramid.length))
        case let torus as SCNTorus: mesh.torus(ring: Float(torus.ringRadius), pipe: Float(torus.pipeRadius))
        case let shape as SCNShape:
            guard let path = shape.path else { return nil }
            mesh.extrude(path, depth: Float(shape.extrusionDepth))
        default: return nil
        }
        guard !mesh.indices.isEmpty else { return nil }
        let baked = SCNGeometry(sources: [SCNGeometrySource(vertices: mesh.positions), SCNGeometrySource(normals: mesh.normals),
                                          SCNGeometrySource(textureCoordinates: mesh.coords)],
                                elements: [SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)])
        baked.materials = geometry.firstMaterial.map { [$0] } ?? []
        return baked
    }

    // Коробка по центру: ширина — x, высота — y, длина — z.
    mutating func box(_ w: Float, _ h: Float, _ l: Float) {
        let x = w / 2, y = h / 2, z = l / 2
        quad(SIMD3(-x, -y, z), SIMD3(x, -y, z), SIMD3(x, y, z), SIMD3(-x, y, z), SIMD3(0, 0, 1))
        quad(SIMD3(x, -y, -z), SIMD3(-x, -y, -z), SIMD3(-x, y, -z), SIMD3(x, y, -z), SIMD3(0, 0, -1))
        quad(SIMD3(x, -y, z), SIMD3(x, -y, -z), SIMD3(x, y, -z), SIMD3(x, y, z), SIMD3(1, 0, 0))
        quad(SIMD3(-x, -y, -z), SIMD3(-x, -y, z), SIMD3(-x, y, z), SIMD3(-x, y, -z), SIMD3(-1, 0, 0))
        quad(SIMD3(-x, y, z), SIMD3(x, y, z), SIMD3(x, y, -z), SIMD3(-x, y, -z), SIMD3(0, 1, 0))
        quad(SIMD3(-x, -y, -z), SIMD3(x, -y, -z), SIMD3(x, -y, z), SIMD3(-x, -y, z), SIMD3(0, -1, 0))
    }

    // Плоскость по центру в XY, лицом к +z.
    mutating func plane(_ w: Float, _ h: Float) {
        quad(SIMD3(-w / 2, -h / 2, 0), SIMD3(w / 2, -h / 2, 0), SIMD3(w / 2, h / 2, 0), SIMD3(-w / 2, h / 2, 0), SIMD3(0, 0, 1))
    }

    /// Цилиндр или усечённый конус по оси y, от −h/2 до h/2; с крышками.
    mutating func frustum(bottom: Float, top: Float, height: Float, segments: Int = 32) {
        let y0 = -height / 2, y1 = height / 2
        let slope = (bottom - top) / max(height, 1e-6)
        for k in 0..<segments {
            let a0 = Float(k) / Float(segments) * 2 * .pi, a1 = Float(k + 1) / Float(segments) * 2 * .pi
            let d0 = SIMD3(sinf(a0), 0, cosf(a0)), d1 = SIMD3(sinf(a1), 0, cosf(a1))
            let n0 = simd_normalize(SIMD3(d0.x, slope, d0.z)), n1 = simd_normalize(SIMD3(d1.x, slope, d1.z))
            let b0 = d0 * bottom + SIMD3(0, y0, 0), b1 = d1 * bottom + SIMD3(0, y0, 0)
            let t0 = d0 * top + SIMD3(0, y1, 0), t1 = d1 * top + SIMD3(0, y1, 0)
            let u0 = Float(k) / Float(segments), u1 = Float(k + 1) / Float(segments)
            let i0 = vertex(b0, n0, u0, 1), i1 = vertex(b1, n1, u1, 1), i2 = vertex(t1, n1, u1, 0), i3 = vertex(t0, n0, u0, 0)
            indices += [i0, i1, i2, i0, i2, i3]
            if top > 0 {
                let c = vertex(SIMD3(0, y1, 0), SIMD3(0, 1, 0), 0.5, 0.5)
                let p0 = vertex(t0, SIMD3(0, 1, 0), 0.5 + d0.x / 2, 0.5 - d0.z / 2), p1 = vertex(t1, SIMD3(0, 1, 0), 0.5 + d1.x / 2, 0.5 - d1.z / 2)
                indices += [c, p0, p1]
            }
            if bottom > 0 {
                let c = vertex(SIMD3(0, y0, 0), SIMD3(0, -1, 0), 0.5, 0.5)
                let p0 = vertex(b0, SIMD3(0, -1, 0), 0.5 + d0.x / 2, 0.5 + d0.z / 2), p1 = vertex(b1, SIMD3(0, -1, 0), 0.5 + d1.x / 2, 0.5 + d1.z / 2)
                indices += [c, p1, p0]
            }
        }
    }

    /// Труба: наружная и внутренняя стенки, кольца сверху и снизу.
    mutating func tube(inner: Float, outer: Float, height: Float, segments: Int = 32) {
        let y0 = -height / 2, y1 = height / 2
        for k in 0..<segments {
            let a0 = Float(k) / Float(segments) * 2 * .pi, a1 = Float(k + 1) / Float(segments) * 2 * .pi
            let d0 = SIMD3(sinf(a0), 0, cosf(a0)), d1 = SIMD3(sinf(a1), 0, cosf(a1))
            let up = SIMD3<Float>(0, y1, 0), down = SIMD3<Float>(0, y0, 0)
            quad(d0 * outer + down, d1 * outer + down, d1 * outer + up, d0 * outer + up, (d0 + d1) / 2)
            quad(d1 * inner + down, d0 * inner + down, d0 * inner + up, d1 * inner + up, -(d0 + d1) / 2)
            quad(d0 * outer + up, d1 * outer + up, d1 * inner + up, d0 * inner + up, SIMD3(0, 1, 0))
            quad(d1 * outer + down, d0 * outer + down, d0 * inner + down, d1 * inner + down, SIMD3(0, -1, 0))
        }
    }

    mutating func sphere(_ r: Float, rings: Int = 16, segments: Int = 32) {
        ellipsoidBand(r, center: .zero, from: -.pi / 2, to: .pi / 2, rings: rings, segments: segments)
    }

    /// Пояс сферы между широтами (для сферы и концов капсулы).
    private mutating func ellipsoidBand(_ r: Float, center: SIMD3<Float>, from lat0: Float, to lat1: Float, rings: Int, segments: Int) {
        for j in 0..<rings {
            let b0 = lat0 + (lat1 - lat0) * Float(j) / Float(rings), b1 = lat0 + (lat1 - lat0) * Float(j + 1) / Float(rings)
            for k in 0..<segments {
                let a0 = Float(k) / Float(segments) * 2 * .pi, a1 = Float(k + 1) / Float(segments) * 2 * .pi
                func dir(_ lat: Float, _ lon: Float) -> SIMD3<Float> { SIMD3(cosf(lat) * sinf(lon), sinf(lat), cosf(lat) * cosf(lon)) }
                let p00 = dir(b0, a0), p01 = dir(b0, a1), p11 = dir(b1, a1), p10 = dir(b1, a0)
                let i0 = vertex(center + p00 * r, p00, Float(k) / Float(segments), 0.5 - b0 / .pi)
                let i1 = vertex(center + p01 * r, p01, Float(k + 1) / Float(segments), 0.5 - b0 / .pi)
                let i2 = vertex(center + p11 * r, p11, Float(k + 1) / Float(segments), 0.5 - b1 / .pi)
                let i3 = vertex(center + p10 * r, p10, Float(k) / Float(segments), 0.5 - b1 / .pi)
                indices += [i0, i1, i2, i0, i2, i3]
            }
        }
    }

    mutating func capsule(radius: Float, height: Float) {
        let body = max(0, height - 2 * radius)
        if body > 0 { frustumSide(radius: radius, height: body) }
        ellipsoidBand(radius, center: SIMD3(0, body / 2, 0), from: 0, to: .pi / 2, rings: 8, segments: 32)
        ellipsoidBand(radius, center: SIMD3(0, -body / 2, 0), from: -.pi / 2, to: 0, rings: 8, segments: 32)
    }

    private mutating func frustumSide(radius: Float, height: Float, segments: Int = 32) {
        for k in 0..<segments {
            let a0 = Float(k) / Float(segments) * 2 * .pi, a1 = Float(k + 1) / Float(segments) * 2 * .pi
            let d0 = SIMD3(sinf(a0), 0, cosf(a0)), d1 = SIMD3(sinf(a1), 0, cosf(a1))
            let up = SIMD3<Float>(0, height / 2, 0), down = SIMD3<Float>(0, -height / 2, 0)
            let i0 = vertex(d0 * radius + down, d0, 0, 1), i1 = vertex(d1 * radius + down, d1, 1, 1)
            let i2 = vertex(d1 * radius + up, d1, 1, 0), i3 = vertex(d0 * radius + up, d0, 0, 0)
            indices += [i0, i1, i2, i0, i2, i3]
        }
    }

    /// Пирамида: основание w × l на y = 0, вершина — на высоте h.
    mutating func pyramid(_ w: Float, _ h: Float, _ l: Float) {
        let a = SIMD3(-w / 2, 0, l / 2), b = SIMD3(w / 2, 0, l / 2), c = SIMD3(w / 2, 0, -l / 2), d = SIMD3(-w / 2, 0, -l / 2)
        let apex = SIMD3<Float>(0, h, 0)
        for (p, q) in [(a, b), (b, c), (c, d), (d, a)] {
            let n = simd_normalize(simd_cross(q - p, apex - p))
            let i0 = vertex(p, n, 0, 1), i1 = vertex(q, n, 1, 1), i2 = vertex(apex, n, 0.5, 0)
            indices += [i0, i1, i2]
        }
        quad(d, c, b, a, SIMD3(0, -1, 0))
    }

    mutating func torus(ring: Float, pipe: Float, segments: Int = 32, sides: Int = 16) {
        for k in 0..<segments {
            for j in 0..<sides {
                func point(_ s: Int, _ t: Int) -> (SIMD3<Float>, SIMD3<Float>) {
                    let a = Float(s) / Float(segments) * 2 * .pi, b = Float(t) / Float(sides) * 2 * .pi
                    let center = SIMD3(sinf(a) * ring, 0, cosf(a) * ring)
                    let n = SIMD3(sinf(a) * cosf(b), sinf(b), cosf(a) * cosf(b))
                    return (center + n * pipe, n)
                }
                let p0 = point(k, j), p1 = point(k + 1, j), p2 = point(k + 1, j + 1), p3 = point(k, j + 1)
                let i0 = vertex(p0.0, p0.1, 0, 0), i1 = vertex(p1.0, p1.1, 1, 0), i2 = vertex(p2.0, p2.1, 1, 1), i3 = vertex(p3.0, p3.1, 0, 1)
                indices += [i0, i1, i2, i0, i2, i3]
            }
        }
    }

    /// Контур (в плоскости XY) с выдавливанием по z от −depth/2 до depth/2 — как SCNShape. Кривые — по отрезкам.
    mutating func extrude(_ path: UIBezierPath, depth: Float) {
        var loops: [[SIMD2<Float>]] = []
        var current: [SIMD2<Float>] = []
        path.cgPath.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                if current.count >= 3 { loops.append(current) }
                current = [SIMD2(Float(e.points[0].x), Float(e.points[0].y))]
            case .addLineToPoint:
                current.append(SIMD2(Float(e.points[0].x), Float(e.points[0].y)))
            case .addQuadCurveToPoint:
                current.append(SIMD2(Float(e.points[1].x), Float(e.points[1].y)))
            case .addCurveToPoint:
                current.append(SIMD2(Float(e.points[2].x), Float(e.points[2].y)))
            case .closeSubpath:
                if current.count >= 3 { loops.append(current) }
                current = []
            @unknown default:
                break
            }
        }
        if current.count >= 3 { loops.append(current) }
        let z0 = -depth / 2, z1 = depth / 2
        for var loop in loops {
            if let first = loop.first, let last = loop.last, simd_distance(first, last) < 1e-6 { loop.removeLast() }
            guard loop.count >= 3 else { continue }
            var area: Float = 0
            for i in loop.indices { let a = loop[i], b = loop[(i + 1) % loop.count]; area += a.x * b.y - b.x * a.y }
            let ccw = area > 0
            let minX = loop.map(\.x).min() ?? 0, maxX = loop.map(\.x).max() ?? 1
            let minY = loop.map(\.y).min() ?? 0, maxY = loop.map(\.y).max() ?? 1
            func uv(_ p: SIMD2<Float>) -> (Float, Float) { ((p.x - minX) / max(maxX - minX, 1e-6), (maxY - p.y) / max(maxY - minY, 1e-6)) }
            // Крышки: передняя (+z) и задняя (−z).
            let triangles = GLBBuilder.earClip(loop.map { SIMD3($0.x, $0.y, 0) })
            for (z, n) in [(z1, SIMD3<Float>(0, 0, 1)), (z0, SIMD3<Float>(0, 0, -1))] {
                let front = n.z > 0
                for (a, b, c) in triangles {
                    let ids = [a, b, c].map { i -> Int32 in let t = uv(loop[i]); return vertex(SIMD3(loop[i].x, loop[i].y, z), n, t.0, t.1) }
                    indices += front == ccw ? [ids[0], ids[1], ids[2]] : [ids[0], ids[2], ids[1]]
                }
            }
            // Бока: нормаль наружу от контура.
            var run: Float = 0
            let perimeter = loop.indices.reduce(Float(0)) { $0 + simd_distance(loop[$1], loop[($1 + 1) % loop.count]) }
            for i in loop.indices {
                let a = loop[i], b = loop[(i + 1) % loop.count]
                let length = simd_distance(a, b)
                guard length > 1e-6 else { continue }
                let d = (b - a) / length
                let out = ccw ? SIMD3(d.y, -d.x, 0) : SIMD3(-d.y, d.x, 0)
                let u0 = run / max(perimeter, 1e-6), u1 = (run + length) / max(perimeter, 1e-6)
                run += length
                let at = vertex(SIMD3(a.x, a.y, z1), out, u0, 0), ab = vertex(SIMD3(a.x, a.y, z0), out, u0, 1)
                let bb = vertex(SIMD3(b.x, b.y, z0), out, u1, 1), bt = vertex(SIMD3(b.x, b.y, z1), out, u1, 0)
                indices += ccw ? [at, ab, bb, at, bb, bt] : [at, bb, ab, at, bt, bb]
            }
        }
    }
}
