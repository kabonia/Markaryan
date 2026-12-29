import SceneKit
import UIKit
import simd

// MARK: - Подробные модели мебели в сцене: выбор сборщика и сборка «одним куском»
//
// `Room3DBuilder.furniture` спрашивает модель здесь. Мягкую мебель строит `FurnitureSoft`, корпусную, столы, кухню и
// технику, растения — `FurnitureCase`. Для остального (сантехника, свет, ковры, лестницы) ответ nil, и предмет рисуется
// прежней моделью.
//
// Скорость. Сборщики складывают предмет из десятков деталей; так отдавать его сцене нельзя — каждая деталь стоила бы
// отдельной команды рисования. Поэтому детали сливаются: вершины общие, на каждый материал — один элемент, непрозрачное —
// один узел, стекло — отдельный (Live 360 и эскиз узнают стекло по узлу). Слитая модель запоминается по описанию
// предмета: шесть одинаковых стульев и пересборка комнаты после смены отделки берут готовые вершины, новые только
// материалы (их сцена меняет на месте).

enum FurnitureModels {
    /// Готовая модель предмета или nil — у вида нет новой модели, рисуйте прежнюю.
    static func node(_ spec: FurnitureSpec) -> SCNNode? {
        guard has(spec) else { return nil }
        let key = self.key(spec) as NSString
        if let ready = cache.object(forKey: key) { return ready.node() }
        guard let model = build(spec), let baked = Baked(model, width: spec.width, depth: spec.depth) else { return nil }
        cache.setObject(baked, forKey: key, cost: baked.bytes)
        return baked.node()
    }

    /// Виды, которые умеют новые сборщики ("mirror" — шкаф с зеркалом и туалетный столик; просто зеркало — прежнее).
    private static func has(_ spec: FurnitureSpec) -> Bool {
        ["sofa", "chair", "bed", "storage", "table", "desk", "tv", "kitchen", "appliance", "mirror", "plant"].contains(spec.model)
    }

    /// Модель деталями, как её сложил сборщик (для проверок; сцене — `node`).
    static func build(_ spec: FurnitureSpec) -> SCNNode? {
        guard spec.width.isFinite, spec.depth.isFinite, spec.width >= 0.03, spec.depth >= 0.03 || spec.model == "storage" else { return nil }
        return FurnitureSoft.build(spec) ?? FurnitureCase.build(spec)
    }

    // MARK: Память

    private static let cache: NSCache<NSString, Baked> = {
        let cache = NSCache<NSString, Baked>()
        cache.totalCostLimit = 40 << 20
        cache.countLimit = 400
        return cache
    }()

    /// Всё, от чего зависит модель: вид, название, размеры и потолок до миллиметра, цвета.
    private static func key(_ spec: FurnitureSpec) -> String {
        func mm(_ value: CGFloat) -> Int { value.isFinite ? Int((max(-1e6, min(1e6, value)) * 1000).rounded()) : 0 }
        func rgba(_ color: UIColor) -> String {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return "\(mm(r)),\(mm(g)),\(mm(b)),\(mm(a))"
        }
        return "\(spec.kind)|\(spec.name)|\(mm(spec.width))x\(mm(spec.depth))x\(spec.given.map { mm($0) } ?? -1)|\(mm(spec.ceiling))|"
            + "\(rgba(spec.color))|\(rgba(spec.accent))"
    }

    // MARK: Слитая модель

    /// Узлы модели без лишних команд рисования. Хранит вершины и образцы материалов; сцене отдаёт новые геометрии на
    /// общих вершинах и отдельные копии материалов — через `detachedCopy`: `copy()` в фоне ронял приложение.
    private final class Baked: @unchecked Sendable {
        private struct Part {
            let sources: [SCNGeometrySource]
            let elements: [SCNGeometryElement]
            let materials: [SCNMaterial]
            let glass: Bool
        }
        private let parts: [Part]
        let bytes: Int

        /// `width`, `depth` — размер предмета на плане. У сильно уменьшенного предмета детали со своим наименьшим размером
        /// (база кресла, стойка вешалки) вылезли бы в проход и в стену — такая модель сжимается ровно до размера плана.
        init?(_ model: SCNNode, width: CGFloat, depth: CGFloat) {
            var groups: [Group] = []
            var broken = false
            Self.collect(model, matrix_identity_float4x4) { geometry, transform in
                guard geometry.elements.count == 1, let material = geometry.materials.first else { broken = true; return }
                let glass = material.transparency < 0.99
                let index = groups.firstIndex {
                    $0.glass == glass && $0.doubleSided == material.isDoubleSided && $0.cull == material.cullMode
                } ?? {
                    groups.append(Group(glass: glass, doubleSided: material.isDoubleSided, cull: material.cullMode))
                    return groups.count - 1
                }()
                if !groups[index].append(geometry, material, transform) { broken = true }
            }
            // Незнакомый вид геометрии: лучше прежняя модель, чем предмет без части.
            guard !broken, !groups.isEmpty else { return nil }
            let reach = groups.reduce(SIMD2<Float>(0, 0)) { SIMD2(max($0.x, $1.reach.x), max($0.y, $1.reach.y)) }
            let half = SIMD2<Float>(Float(width) / 2, Float(depth) / 2)
            let kx: Float = reach.x > half.x + 0.012 ? half.x / reach.x : 1, kz: Float = reach.y > half.y + 0.012 ? half.y / reach.y : 1
            if kx < 1 || kz < 1 { for i in groups.indices { groups[i].squeeze(kx, kz) } }
            var total = 0
            parts = groups.map { group in
                total += group.bytes
                return Part(sources: group.sources(), elements: group.elements(), materials: group.materials, glass: group.glass)
            }
            bytes = total
        }

        func node() -> SCNNode {
            let root = SCNNode()
            for part in parts {
                let geometry = SCNGeometry(sources: part.sources, elements: part.elements)
                geometry.materials = part.materials.map { $0.detachedCopy() }
                let child = SCNNode(geometry: geometry)
                // Стекло витрины или аквариума не отбрасывает сплошную тень.
                if part.glass { child.castsShadow = false }
                root.addChildNode(child)
            }
            return root
        }

        private static func collect(_ node: SCNNode, _ parent: simd_float4x4, _ body: (SCNGeometry, simd_float4x4) -> Void) {
            let world = parent * node.simdTransform
            if let geometry = node.geometry, !geometry.elements.isEmpty { body(geometry, world) }
            for child in node.childNodes { collect(child, world, body) }
        }
    }

    /// Детали одного узла: общие вершины и треугольники по материалам.
    private struct Group {
        let glass: Bool
        let doubleSided: Bool
        let cull: SCNCullMode
        private(set) var materials: [SCNMaterial] = []
        private var indices: [[UInt32]] = []
        private var slots: [ObjectIdentifier: Int] = [:]
        private var positions: [Float] = []
        private var normals: [Float] = []
        private var coords: [Float] = []

        init(glass: Bool, doubleSided: Bool, cull: SCNCullMode) {
            self.glass = glass
            self.doubleSided = doubleSided
            self.cull = cull
        }

        var bytes: Int { (positions.count + normals.count + coords.count) * 4 + indices.reduce(0) { $0 + $1.count } * 4 + 512 }

        /// Самая дальняя точка от середины предмета: по ширине и по глубине.
        var reach: SIMD2<Float> {
            var out = SIMD2<Float>(0, 0)
            for i in 0..<(positions.count / 3) {
                out.x = max(out.x, abs(positions[i * 3]))
                out.y = max(out.y, abs(positions[i * 3 + 2]))
            }
            return out
        }

        /// Сжать по ширине и глубине (высота прежняя); нормали — обратным масштабом.
        mutating func squeeze(_ kx: Float, _ kz: Float) {
            for i in 0..<(positions.count / 3) {
                positions[i * 3] *= kx
                positions[i * 3 + 2] *= kz
                let nx = normals[i * 3] / kx, ny = normals[i * 3 + 1], nz = normals[i * 3 + 2] / kz
                let length = (nx * nx + ny * ny + nz * nz).squareRoot()
                guard length > 1e-9 else { continue }
                normals[i * 3] = nx / length
                normals[i * 3 + 1] = ny / length
                normals[i * 3 + 2] = nz / length
            }
        }

        /// Дописать деталь; false — не треугольники или нет нормалей и UV.
        mutating func append(_ geometry: SCNGeometry, _ material: SCNMaterial, _ m: simd_float4x4) -> Bool {
            guard let element = geometry.elements.first, element.primitiveType == .triangles,
                  let p = FurnitureModels.floats(geometry, .vertex, 3), let n = FurnitureModels.floats(geometry, .normal, 3),
                  let t = FurnitureModels.floats(geometry, .texcoord, 2), p.count == n.count, p.count / 3 == t.count / 2,
                  let list = FurnitureModels.indices(element) else { return false }
            let first = UInt32(positions.count / 3), count = p.count / 3
            guard list.allSatisfy({ Int($0) < count }) else { return false }
            // Детали только поворачиваются и сдвигаются (без растяжения), нормали крутит та же матрица.
            let x = m.columns.0, y = m.columns.1, z = m.columns.2, o = m.columns.3
            positions.reserveCapacity(positions.count + p.count)
            normals.reserveCapacity(normals.count + n.count)
            for i in 0..<count {
                let px = p[i * 3], py = p[i * 3 + 1], pz = p[i * 3 + 2]
                positions.append(x.x * px + y.x * py + z.x * pz + o.x)
                positions.append(x.y * px + y.y * py + z.y * pz + o.y)
                positions.append(x.z * px + y.z * py + z.z * pz + o.z)
                let nx = n[i * 3], ny = n[i * 3 + 1], nz = n[i * 3 + 2]
                normals.append(x.x * nx + y.x * ny + z.x * nz)
                normals.append(x.y * nx + y.y * ny + z.y * nz)
                normals.append(x.z * nx + y.z * ny + z.z * nz)
            }
            coords += t
            let id = ObjectIdentifier(material)
            let slot = slots[id] ?? materials.count
            if slot == materials.count {
                slots[id] = slot
                materials.append(material)
                indices.append([])
            }
            indices[slot] += list.map { $0 + first }
            return true
        }

        func sources() -> [SCNGeometrySource] {
            func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic, _ components: Int) -> SCNGeometrySource {
                SCNGeometrySource(data: values.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: semantic,
                                  vectorCount: values.count / components, usesFloatComponents: true, componentsPerVector: components,
                                  bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: MemoryLayout<Float>.size * components)
            }
            return [source(positions, .vertex, 3), source(normals, .normal, 3), source(coords, .texcoord, 2)]
        }

        func elements() -> [SCNGeometryElement] {
            let short = positions.count / 3 <= Int(UInt16.max)
            return indices.map { list in
                short ? SCNGeometryElement(indices: list.map { UInt16($0) }, primitiveType: .triangles)
                    : SCNGeometryElement(indices: list, primitiveType: .triangles)
            }
        }
    }

    // MARK: Чтение сеток

    private static func floats(_ geometry: SCNGeometry, _ semantic: SCNGeometrySource.Semantic, _ components: Int) -> [Float]? {
        guard let source = geometry.sources(for: semantic).first, source.usesFloatComponents, source.componentsPerVector >= components,
              source.bytesPerComponent == 4 || source.bytesPerComponent == 8 else { return nil }
        let count = source.vectorCount, stride = source.dataStride, offset = source.dataOffset, size = source.bytesPerComponent
        guard count > 0, offset + (count - 1) * stride + components * size <= source.data.count else { return nil }
        var out: [Float] = []
        out.reserveCapacity(count * components)
        source.data.withUnsafeBytes { raw in
            for i in 0..<count {
                for k in 0..<components {
                    let at = offset + i * stride + k * size
                    out.append(size == 4 ? raw.loadUnaligned(fromByteOffset: at, as: Float.self)
                               : Float(raw.loadUnaligned(fromByteOffset: at, as: Double.self)))
                }
            }
        }
        return out
    }

    private static func indices(_ element: SCNGeometryElement) -> [UInt32]? {
        let count = element.primitiveCount * 3, size = element.bytesPerIndex
        guard count > 0, size == 2 || size == 4, count * size <= element.data.count else { return nil }
        return element.data.withUnsafeBytes { raw in
            (0..<count).map { i in
                size == 2 ? UInt32(raw.loadUnaligned(fromByteOffset: i * 2, as: UInt16.self)) : raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
            }
        }
    }
}
