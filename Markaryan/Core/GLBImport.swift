import Foundation
import SceneKit
import UIKit
import simd

/// glTF 2.0 → SceneKit: GLB и .gltf (данные внутри файла или рядом с ним). Сетки (треугольники, полосы, веера), иерархия
/// узлов, PBR‑материалы с текстурами (цвет, металл и шероховатость, нормали, затенение, свечение), прозрачность, цвет
/// вершин, разреженные данные. Сжатые Draco или meshopt сетки iPhone не читает — понятная ошибка вместо пустоты.
enum GLBImport {
    enum Failure: LocalizedError {
        case notGLTF
        case compressed(String)
        case missing(String)
        case broken(String)
        case empty

        var errorDescription: String? {
            switch self {
            case .notGLTF: return "Это не модель glTF/GLB.".tr
            case .compressed(let what): return String(format: "Модель сжата (%@) — так её не открыть. Выгрузите GLB без сжатия, USDZ или OBJ.".tr, what)
            case .missing(let file): return String(format: "Модель ссылается на файл «%@», которого нет рядом. Выгрузите её одним файлом — GLB или USDZ.".tr, file)
            case .broken(let what): return String(format: "Файл модели повреждён (%@).".tr, what)
            case .empty: return "В файле нет ни одной сетки — только пустая сцена.".tr
            }
        }
    }

    static func scene(url: URL) throws -> SCNScene {
        let data = try Data(contentsOf: url)
        return try GLTFReader(data: data, base: url.deletingLastPathComponent()).scene()
    }

    static func scene(data: Data) throws -> SCNScene {
        try GLTFReader(data: data, base: nil).scene()
    }
}

private final class GLTFReader {
    let json: [String: Any]
    let bin: Data?
    let base: URL?
    private var buffers: [Int: Data] = [:]
    private var images: [Int: UIImage] = [:]
    private var opaqueImages: [Int: UIImage] = [:]
    private var materials: [Int: SCNMaterial] = [:]
    private var meshes: [Int: [SCNGeometry]] = [:]
    private var triangles = 0

    init(data: Data, base: URL?) throws {
        self.base = base
        if data.count >= 20, data.prefix(4) == Data("glTF".utf8) {
            var offset = 12
            var jsonChunk: Data?
            var binChunk: Data?
            while offset + 8 <= data.count {
                let length = Int(Self.u32(data, offset)), type = Self.u32(data, offset + 4)
                let start = offset + 8
                guard length >= 0, start + length <= data.count else { throw GLBImport.Failure.broken("chunk") }
                let chunk = data.subdata(in: start..<(start + length))
                if type == 0x4E4F534A, jsonChunk == nil { jsonChunk = chunk } else if type == 0x004E4942, binChunk == nil { binChunk = chunk }
                offset = start + length
                offset += (4 - offset % 4) % 4
            }
            guard var text = jsonChunk else { throw GLBImport.Failure.broken("JSON") }
            while let last = text.last, last == 0 { text.removeLast() }
            json = try Self.object(text)
            bin = binChunk
        } else {
            json = try Self.object(data)
            bin = nil
        }
        guard json["asset"] != nil || json["meshes"] != nil else { throw GLBImport.Failure.notGLTF }
        let required = (json["extensionsRequired"] as? [String]) ?? []
        if required.contains("KHR_draco_mesh_compression") { throw GLBImport.Failure.compressed("Draco") }
        if required.contains(where: { $0.contains("meshopt") }) { throw GLBImport.Failure.compressed("meshopt") }
    }

    // MARK: Сцена

    func scene() throws -> SCNScene {
        let scene = SCNScene()
        let nodes = list("nodes")
        var roots: [Int] = []
        let scenes = list("scenes")
        let chosen = Self.int(json["scene"]) ?? 0
        if scenes.indices.contains(chosen), let ids = Self.ints(scenes[chosen]["nodes"]) {
            roots = ids
        } else {
            // Сцены нет — корни: узлы, которые не дети других узлов.
            let children = Set(nodes.flatMap { Self.ints($0["children"]) ?? [] })
            roots = nodes.indices.filter { !children.contains($0) }
        }
        var visited = Set<Int>()
        for index in roots {
            if let child = try self.node(index, visited: &visited) { scene.rootNode.addChildNode(child) }
        }
        // Файл без узлов, но с сетками — показываем сетки как есть.
        if scene.rootNode.childNodes.isEmpty {
            for index in list("meshes").indices {
                let holder = SCNNode()
                for geometry in try mesh(index) { holder.addChildNode(SCNNode(geometry: geometry)) }
                scene.rootNode.addChildNode(holder)
            }
        }
        guard triangles > 0 else { throw GLBImport.Failure.empty }
        return scene
    }

    private func node(_ index: Int, visited: inout Set<Int>) throws -> SCNNode? {
        let nodes = list("nodes")
        guard nodes.indices.contains(index), !visited.contains(index) else { return nil }
        visited.insert(index)
        let def = nodes[index]
        let node = SCNNode()
        node.name = def["name"] as? String
        if let m = Self.numbers(def["matrix"]), m.count == 16 {
            node.simdTransform = simd_float4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                                         SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
        } else {
            if let t = Self.numbers(def["translation"]), t.count == 3 { node.simdPosition = SIMD3(t[0], t[1], t[2]) }
            if let r = Self.numbers(def["rotation"]), r.count == 4 { node.simdOrientation = simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3]) }
            if let s = Self.numbers(def["scale"]), s.count == 3 { node.simdScale = SIMD3(s[0], s[1], s[2]) }
        }
        if let meshIndex = Self.int(def["mesh"]) {
            let geometries = try mesh(meshIndex)
            if geometries.count == 1 { node.geometry = geometries[0] } else { for g in geometries { node.addChildNode(SCNNode(geometry: g)) } }
        }
        for child in Self.ints(def["children"]) ?? [] {
            if let childNode = try self.node(child, visited: &visited) { node.addChildNode(childNode) }
        }
        return node
    }

    // MARK: Сетки

    private func mesh(_ index: Int) throws -> [SCNGeometry] {
        if let cached = meshes[index] { return cached }
        let all = list("meshes")
        guard all.indices.contains(index) else { throw GLBImport.Failure.broken("mesh \(index)") }
        var result: [SCNGeometry] = []
        for primitive in (all[index]["primitives"] as? [[String: Any]]) ?? [] {
            if let geometry = try self.primitive(primitive) { result.append(geometry) }
        }
        meshes[index] = result
        return result
    }

    private func primitive(_ p: [String: Any]) throws -> SCNGeometry? {
        let mode = Self.int(p["mode"]) ?? 4
        guard [4, 5, 6].contains(mode), let attributes = p["attributes"] as? [String: Any],
              let positionIndex = Self.int(attributes["POSITION"]) else { return nil }
        let positions = try floats(positionIndex)
        guard positions.components == 3 else { return nil }
        let count = positions.values.count / 3
        guard count > 0 else { return nil }
        var order: [UInt32]
        if let indicesIndex = Self.int(p["indices"]) { order = try indices(indicesIndex) } else { order = (0..<UInt32(count)).map { $0 } }
        order = Self.triangulate(order, mode: mode).filter { Int($0) < count }
        order = Array(order.prefix(order.count - order.count % 3))
        guard !order.isEmpty else { return nil }
        triangles += order.count / 3

        var sources: [SCNGeometrySource] = []
        let points = positions.values
        sources.append(Self.source(points, semantic: .vertex, components: 3))
        var normals: [Float]?
        if let n = Self.int(attributes["NORMAL"]), let read = try? floats(n), read.components == 3, read.values.count == count * 3 { normals = read.values }
        sources.append(Self.source(normals ?? Self.smoothNormals(points, order), semantic: .normal, components: 3))
        for channel in 0..<2 {
            guard let t = Self.int(attributes["TEXCOORD_\(channel)"]), let read = try? floats(t), read.components == 2, read.values.count == count * 2 else { continue }
            sources.append(Self.source(read.values, semantic: .texcoord, components: 2))
        }
        if let c = Self.int(attributes["COLOR_0"]), let read = try? floats(c), read.components >= 3, read.values.count == count * read.components {
            var rgba = [Float](repeating: 1, count: count * 4)
            for i in 0..<count {
                for k in 0..<3 { rgba[i * 4 + k] = read.values[i * read.components + k] }
                if read.components == 4 { rgba[i * 4 + 3] = read.values[i * 4 + 3] }
            }
            sources.append(Self.source(rgba, semantic: .color, components: 4))
        }
        let element = SCNGeometryElement(indices: order, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: sources, elements: [element])
        geometry.materials = [material(Self.int(p["material"]))]
        return geometry
    }

    private static func triangulate(_ order: [UInt32], mode: Int) -> [UInt32] {
        guard order.count >= 3 else { return [] }
        switch mode {
        case 5:
            var out: [UInt32] = []
            out.reserveCapacity((order.count - 2) * 3)
            for i in 0..<(order.count - 2) {
                if i % 2 == 0 { out += [order[i], order[i + 1], order[i + 2]] } else { out += [order[i + 1], order[i], order[i + 2]] }
            }
            return out
        case 6:
            var out: [UInt32] = []
            out.reserveCapacity((order.count - 2) * 3)
            for i in 1..<(order.count - 1) { out += [order[0], order[i], order[i + 1]] }
            return out
        default:
            return order
        }
    }

    /// Нормалей в файле нет — гладкие по треугольникам (иначе PBR рисует модель чёрной).
    private static func smoothNormals(_ points: [Float], _ order: [UInt32]) -> [Float] {
        var normals = [Float](repeating: 0, count: points.count)
        func p(_ i: Int) -> SIMD3<Float> { SIMD3(points[i * 3], points[i * 3 + 1], points[i * 3 + 2]) }
        var t = 0
        while t + 2 < order.count {
            let a = Int(order[t]), b = Int(order[t + 1]), c = Int(order[t + 2])
            let n = simd_cross(p(b) - p(a), p(c) - p(a))
            for v in [a, b, c] { normals[v * 3] += n.x; normals[v * 3 + 1] += n.y; normals[v * 3 + 2] += n.z }
            t += 3
        }
        for v in 0..<(normals.count / 3) {
            let n = SIMD3(normals[v * 3], normals[v * 3 + 1], normals[v * 3 + 2])
            let l = simd_length(n)
            let u = l > 1e-12 ? n / l : SIMD3<Float>(0, 1, 0)
            normals[v * 3] = u.x; normals[v * 3 + 1] = u.y; normals[v * 3 + 2] = u.z
        }
        return normals
    }

    private static func source(_ values: [Float], semantic: SCNGeometrySource.Semantic, components: Int) -> SCNGeometrySource {
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: semantic, vectorCount: values.count / components, usesFloatComponents: true,
                                 componentsPerVector: components, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                 dataStride: MemoryLayout<Float>.size * components)
    }

    // MARK: Материалы

    private func material(_ index: Int?) -> SCNMaterial {
        if let index, let cached = materials[index] { return cached }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        let all = list("materials")
        guard let index, all.indices.contains(index) else {
            m.diffuse.contents = UIColor(white: 0.8, alpha: 1)
            m.metalness.contents = NSNumber(value: 0)
            m.roughness.contents = NSNumber(value: 0.6)
            return m
        }
        let def = all[index]
        m.name = def["name"] as? String
        let pbr = def["pbrMetallicRoughness"] as? [String: Any] ?? [:]
        var base = Self.doubles(pbr["baseColorFactor"]) ?? [1, 1, 1, 1]
        var baseTexture: Any? = pbr["baseColorTexture"]
        var metallic = Self.double(pbr["metallicFactor"]) ?? 1
        var roughness = Self.double(pbr["roughnessFactor"]) ?? 1
        var metalRoughTexture: Any? = pbr["metallicRoughnessTexture"]
        // Старые модели (spec/gloss): цвет и текстура диффуза, металл — 0.
        if let sg = (def["extensions"] as? [String: Any])?["KHR_materials_pbrSpecularGlossiness"] as? [String: Any] {
            base = Self.doubles(sg["diffuseFactor"]) ?? base
            baseTexture = sg["diffuseTexture"] ?? baseTexture
            metallic = 0
            roughness = 1 - (Self.double(sg["glossinessFactor"]) ?? 1)
            metalRoughTexture = nil
        }
        while base.count < 4 { base.append(1) }
        let alphaMode = def["alphaMode"] as? String ?? "OPAQUE"
        let tinted = base[0] < 0.995 || base[1] < 0.995 || base[2] < 0.995
        let factor = UIColor(red: CGFloat(Self.srgb(base[0])), green: CGFloat(Self.srgb(base[1])), blue: CGFloat(Self.srgb(base[2])), alpha: 1)
        if let found = texture(baseTexture, opaque: alphaMode == "OPAQUE") {
            Self.assign(found, to: m.diffuse)
            if tinted { m.multiply.contents = factor }
        } else {
            m.diffuse.contents = factor
        }
        if let found = texture(metalRoughTexture, opaque: true), let split = Self.channels(found.image) {
            m.roughness.contents = split.green
            m.roughness.intensity = CGFloat(roughness)
            m.metalness.contents = split.blue
            m.metalness.intensity = CGFloat(metallic)
            m.roughness.mappingChannel = found.channel
            m.metalness.mappingChannel = found.channel
        } else {
            m.roughness.contents = NSNumber(value: roughness)
            m.metalness.contents = NSNumber(value: metallic)
        }
        if let found = texture(def["normalTexture"], opaque: true) {
            Self.assign(found, to: m.normal)
            if let scale = Self.double((def["normalTexture"] as? [String: Any])?["scale"]) { m.normal.intensity = CGFloat(max(0, min(1, scale))) }
        }
        if let found = texture(def["occlusionTexture"], opaque: true), let split = Self.channels(found.image) {
            m.ambientOcclusion.contents = split.red
            m.ambientOcclusion.mappingChannel = found.channel
        }
        let emissive = Self.doubles(def["emissiveFactor"]) ?? [0, 0, 0]
        if let found = texture(def["emissiveTexture"], opaque: true) {
            Self.assign(found, to: m.emission)
            m.emission.intensity = CGFloat(max(emissive.max() ?? 1, 0))
        } else if emissive.count >= 3, emissive.contains(where: { $0 > 0.001 }) {
            m.emission.contents = UIColor(red: CGFloat(Self.srgb(emissive[0])), green: CGFloat(Self.srgb(emissive[1])), blue: CGFloat(Self.srgb(emissive[2])), alpha: 1)
        }
        switch alphaMode {
        case "BLEND":
            m.blendMode = .alpha
            m.transparency = CGFloat(max(0, min(1, base[3])))
        case "MASK":
            let cutoff = Self.double(def["alphaCutoff"]) ?? 0.5
            m.shaderModifiers = [.fragment: "#pragma body\nif (_output.color.a < \(Float(cutoff))) { discard_fragment(); }\n_output.color.a = 1.0;\n"]
        default:
            break
        }
        m.isDoubleSided = def["doubleSided"] as? Bool ?? false
        // Без света (фотоскан с запечённым светом): цвет как есть.
        if (def["extensions"] as? [String: Any])?["KHR_materials_unlit"] != nil { m.lightingModel = .constant }
        materials[index] = m
        return m
    }

    private struct Texture { let image: UIImage; let wrapS: SCNWrapMode; let wrapT: SCNWrapMode; let channel: Int }

    private static func assign(_ texture: Texture, to property: SCNMaterialProperty) {
        property.contents = texture.image
        property.wrapS = texture.wrapS
        property.wrapT = texture.wrapT
        property.mappingChannel = texture.channel
        property.mipFilter = .linear
        property.maxAnisotropy = 8
    }

    private func texture(_ info: Any?, opaque: Bool) -> Texture? {
        guard let info = info as? [String: Any], let t = Self.int(info["index"]) else { return nil }
        let textures = list("textures")
        guard textures.indices.contains(t) else { return nil }
        let def = textures[t]
        var candidates: [Int] = []
        if let s = Self.int(def["source"]) { candidates.append(s) }
        for (_, value) in (def["extensions"] as? [String: Any]) ?? [:] {
            if let s = Self.int((value as? [String: Any])?["source"]) { candidates.append(s) }
        }
        guard let picture = candidates.lazy.compactMap({ self.image($0, opaque: opaque) }).first else { return nil }
        var wrapS = SCNWrapMode.repeat, wrapT = SCNWrapMode.repeat
        let samplers = list("samplers")
        if let s = Self.int(def["sampler"]), samplers.indices.contains(s) {
            wrapS = Self.wrap(Self.int(samplers[s]["wrapS"]))
            wrapT = Self.wrap(Self.int(samplers[s]["wrapT"]))
        }
        return Texture(image: picture, wrapS: wrapS, wrapT: wrapT, channel: Self.int(info["texCoord"]) ?? 0)
    }

    /// Картинка из файла; для непрозрачных материалов — без альфа‑канала (иначе SceneKit сделает предмет полупрозрачным).
    private func image(_ index: Int, opaque: Bool) -> UIImage? {
        if opaque, let cached = opaqueImages[index] { return cached }
        let picture: UIImage
        if let cached = images[index] {
            picture = cached
        } else {
            let all = list("images")
            guard all.indices.contains(index) else { return nil }
            let def = all[index]
            var data: Data?
            if let viewIndex = Self.int(def["bufferView"]), let view = try? bufferView(viewIndex) {
                data = view.data.subdata(in: view.offset..<(view.offset + view.length))
            } else if let uri = def["uri"] as? String {
                data = try? load(uri: uri)
            }
            guard let data, let decoded = UIImage(data: data) else { return nil }
            images[index] = decoded
            picture = decoded
        }
        guard opaque else { return picture }
        let alpha = picture.cgImage?.alphaInfo ?? CGImageAlphaInfo.none
        guard ![CGImageAlphaInfo.none, .noneSkipLast, .noneSkipFirst].contains(alpha) else { opaqueImages[index] = picture; return picture }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let flat = UIGraphicsImageRenderer(size: CGSize(width: picture.size.width * picture.scale, height: picture.size.height * picture.scale), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: ctx.format.bounds.size))
            picture.draw(in: CGRect(origin: .zero, size: ctx.format.bounds.size))
        }
        opaqueImages[index] = flat
        return flat
    }

    /// Каналы R, G, B картинки — отдельными серыми картинками (в glTF металл и шероховатость лежат в одной текстуре).
    private static func channels(_ image: UIImage) -> (red: UIImage, green: UIImage, blue: UIImage)? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width, height = cg.height
        guard width > 0, height > 0, width * height <= 4096 * 4096 else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = rgba.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        func plane(_ k: Int) -> UIImage? {
            var gray = [UInt8](repeating: 0, count: width * height)
            for i in 0..<(width * height) { gray[i] = rgba[i * 4 + k] }
            guard let provider = CGDataProvider(data: Data(gray) as CFData),
                  let out = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
            return UIImage(cgImage: out)
        }
        guard let r = plane(0), let g = plane(1), let b = plane(2) else { return nil }
        return (r, g, b)
    }

    // MARK: Данные

    private func list(_ key: String) -> [[String: Any]] { json[key] as? [[String: Any]] ?? [] }

    private func buffer(_ index: Int) throws -> Data {
        if let cached = buffers[index] { return cached }
        let all = list("buffers")
        guard all.indices.contains(index) else { throw GLBImport.Failure.broken("buffer \(index)") }
        let data: Data
        if let uri = all[index]["uri"] as? String { data = try load(uri: uri) } else if let bin { data = bin } else { throw GLBImport.Failure.broken("BIN") }
        buffers[index] = data
        return data
    }

    private func load(uri: String) throws -> Data {
        if uri.hasPrefix("data:") {
            guard let comma = uri.firstIndex(of: ","),
                  let data = Data(base64Encoded: String(uri[uri.index(after: comma)...]), options: .ignoreUnknownCharacters) else {
                throw GLBImport.Failure.broken("data URI")
            }
            return data
        }
        let name = uri.removingPercentEncoding ?? uri
        guard let base, let data = try? Data(contentsOf: base.appendingPathComponent(name)) else { throw GLBImport.Failure.missing(name) }
        return data
    }

    private func bufferView(_ index: Int) throws -> (data: Data, offset: Int, length: Int, stride: Int?) {
        let views = list("bufferViews")
        guard views.indices.contains(index), let b = Self.int(views[index]["buffer"]) else { throw GLBImport.Failure.broken("bufferView \(index)") }
        let data = try buffer(b)
        let offset = Self.int(views[index]["byteOffset"]) ?? 0
        let length = Self.int(views[index]["byteLength"]) ?? 0
        guard offset >= 0, length >= 0, offset + length <= data.count else { throw GLBImport.Failure.broken("bufferView \(index)") }
        let stride = Self.int(views[index]["byteStride"]).flatMap { $0 > 0 ? $0 : nil }
        return (data, offset, length, stride)
    }

    private static func components(_ type: String) -> Int {
        switch type {
        case "SCALAR": return 1
        case "VEC2": return 2
        case "VEC3": return 3
        case "VEC4", "MAT2": return 4
        case "MAT3": return 9
        case "MAT4": return 16
        default: return 0
        }
    }

    private static func size(_ componentType: Int) -> Int {
        switch componentType {
        case 5120, 5121: return 1
        case 5122, 5123: return 2
        case 5125, 5126: return 4
        default: return 0
        }
    }

    /// Значения аксессора числами (нормализованные целые → 0…1 или −1…1), `components` на элемент.
    private func floats(_ index: Int) throws -> (values: [Float], components: Int) {
        let accessors = list("accessors")
        guard accessors.indices.contains(index) else { throw GLBImport.Failure.broken("accessor \(index)") }
        let a = accessors[index]
        let count = Self.int(a["count"]) ?? 0
        let n = Self.components(a["type"] as? String ?? "SCALAR")
        let componentType = Self.int(a["componentType"]) ?? 5126
        let normalized = a["normalized"] as? Bool ?? false
        let size = Self.size(componentType)
        guard n > 0, size > 0, count >= 0, count < 50_000_000 else { throw GLBImport.Failure.broken("accessor \(index)") }
        var out = [Float](repeating: 0, count: count * n)
        if let viewIndex = Self.int(a["bufferView"]), count > 0 {
            let view = try bufferView(viewIndex)
            let stride = view.stride ?? n * size
            let start = view.offset + (Self.int(a["byteOffset"]) ?? 0)
            guard start + (count - 1) * stride + n * size <= view.data.count else { throw GLBImport.Failure.broken("accessor \(index)") }
            view.data.withUnsafeBytes { raw in
                for i in 0..<count {
                    let at = start + i * stride
                    for c in 0..<n { out[i * n + c] = Self.component(raw, at + c * size, componentType, normalized) }
                }
            }
        }
        if let sparse = a["sparse"] as? [String: Any] {
            try applySparse(sparse, to: &out, components: n, componentType: componentType, normalized: normalized)
        }
        return (out, n)
    }

    private func indices(_ index: Int) throws -> [UInt32] {
        let accessors = list("accessors")
        guard accessors.indices.contains(index) else { throw GLBImport.Failure.broken("indices \(index)") }
        let a = accessors[index]
        let count = Self.int(a["count"]) ?? 0
        let componentType = Self.int(a["componentType"]) ?? 5125
        let size = Self.size(componentType)
        guard let viewIndex = Self.int(a["bufferView"]), size > 0, count > 0, count < 150_000_000 else { return [] }
        let view = try bufferView(viewIndex)
        let stride = view.stride ?? size
        let start = view.offset + (Self.int(a["byteOffset"]) ?? 0)
        guard start + (count - 1) * stride + size <= view.data.count else { throw GLBImport.Failure.broken("indices \(index)") }
        var out = [UInt32](repeating: 0, count: count)
        view.data.withUnsafeBytes { raw in
            for i in 0..<count { out[i] = Self.index(raw, start + i * stride, componentType) }
        }
        return out
    }

    private func applySparse(_ sparse: [String: Any], to out: inout [Float], components n: Int, componentType: Int, normalized: Bool) throws {
        guard let count = Self.int(sparse["count"]), count > 0, let idx = sparse["indices"] as? [String: Any], let vals = sparse["values"] as? [String: Any],
              let iv = Self.int(idx["bufferView"]), let vv = Self.int(vals["bufferView"]) else { return }
        let iType = Self.int(idx["componentType"]) ?? 5125
        let iView = try bufferView(iv), vView = try bufferView(vv)
        let iStart = iView.offset + (Self.int(idx["byteOffset"]) ?? 0)
        let vStart = vView.offset + (Self.int(vals["byteOffset"]) ?? 0)
        let size = Self.size(componentType), iSize = Self.size(iType)
        guard iSize > 0, iStart + count * iSize <= iView.data.count, vStart + count * n * size <= vView.data.count else {
            throw GLBImport.Failure.broken("sparse")
        }
        var targets = [Int](repeating: 0, count: count)
        iView.data.withUnsafeBytes { raw in
            for k in 0..<count { targets[k] = Int(Self.index(raw, iStart + k * iSize, iType)) }
        }
        vView.data.withUnsafeBytes { raw in
            for k in 0..<count where targets[k] * n + n <= out.count {
                for c in 0..<n { out[targets[k] * n + c] = Self.component(raw, vStart + (k * n + c) * size, componentType, normalized) }
            }
        }
    }

    private static func component(_ raw: UnsafeRawBufferPointer, _ offset: Int, _ type: Int, _ normalized: Bool) -> Float {
        switch type {
        case 5126: return raw.loadUnaligned(fromByteOffset: offset, as: Float.self)
        case 5121: let v = Float(raw[offset]); return normalized ? v / 255 : v
        case 5120: let v = Float(Int8(bitPattern: raw[offset])); return normalized ? max(v / 127, -1) : v
        case 5123: let v = Float(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self)); return normalized ? v / 65535 : v
        case 5122: let v = Float(raw.loadUnaligned(fromByteOffset: offset, as: Int16.self)); return normalized ? max(v / 32767, -1) : v
        case 5125: return Float(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
        default: return 0
        }
    }

    private static func index(_ raw: UnsafeRawBufferPointer, _ offset: Int, _ type: Int) -> UInt32 {
        switch type {
        case 5121: return UInt32(raw[offset])
        case 5123: return UInt32(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
        default: return raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
        }
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw GLBImport.Failure.notGLTF }
        return object
    }

    private static func int(_ any: Any?) -> Int? { (any as? NSNumber)?.intValue }
    private static func double(_ any: Any?) -> Double? { (any as? NSNumber)?.doubleValue }
    private static func doubles(_ any: Any?) -> [Double]? { (any as? [NSNumber])?.map(\.doubleValue) }
    private static func numbers(_ any: Any?) -> [Float]? { (any as? [NSNumber])?.map(\.floatValue) }
    private static func ints(_ any: Any?) -> [Int]? { (any as? [NSNumber])?.map(\.intValue) }

    private static func wrap(_ value: Int?) -> SCNWrapMode {
        switch value {
        case 33071: return .clamp
        case 33648: return .mirror
        default: return .repeat
        }
    }

    /// Цвет в glTF линейный, UIColor — sRGB.
    private static func srgb(_ linear: Double) -> Double {
        let x = max(0, min(1, linear))
        return x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055
    }
}
