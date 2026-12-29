import SceneKit
import UIKit
import simd

// MARK: - Правка 3D‑модели скана руками: стереть лишнее кистью, замазать дыры, срезать низ (стол, землю),
// убрать мелкий мусор. Фототекстура и размеры остаются как у исходной модели; каждый шаг можно отменить.

/// Направленное ребро между точками модели.
private struct MeshEdge: Hashable { let a: Int32; let b: Int32 }

final class EditableMesh {
    /// Кусок модели со своим материалом (фототекстурой). Координаты — мировые (как у касаний в 3D).
    struct Part {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var uvs: [SIMD2<Float>]
        var triangles: [SIMD3<Int32>]
        var alive: [Bool]
        let material: SCNMaterial
        /// Вершины для SceneKit: «Стереть» их не меняет, поэтому собираются один раз.
        var sources: [SCNGeometrySource]? = nil
    }

    private enum Step {
        case removed([(part: Int, triangle: Int)])
        case added([(part: Int, triangle: Int)])
    }

    private(set) var parts: [Part] = []
    private var history: [Step] = []
    /// Ячейки поиска по пространству: центры треугольников.
    private var grid: [SIMD3<Int32>: [(part: Int, triangle: Int)]] = [:]
    private var cell: Float = 0.05
    private(set) var lower = SIMD3<Float>(repeating: 0)
    private(set) var upper = SIMD3<Float>(repeating: 0)

    var canUndo: Bool { !history.isEmpty }
    var size: Float { simd_length(upper - lower) }
    var aliveTriangles: Int { parts.reduce(0) { $0 + $1.alive.filter { $0 }.count } }

    init?(url: URL) {
        guard let scene = try? SCNScene(url: url, options: nil) else { return nil }
        scene.rootNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            self.read(geometry, transform: node.simdWorldTransform)
        }
        guard !parts.isEmpty else { return nil }
        // Фототекстура как картинка в памяти: так она точно попадёт в сохранённую модель.
        for part in parts { USDZPackage.resolveTextures(part.material, package: url) }
        updateBounds()
        rebuildIndex()
    }

    // MARK: Чтение модели

    private func read(_ geometry: SCNGeometry, transform: simd_float4x4) {
        guard let vertexSource = geometry.sources(for: .vertex).first else { return }
        let local = Self.floats(vertexSource, components: 3)
        guard !local.isEmpty else { return }
        let normalMatrix = simd_float3x3(SIMD3(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
                                         SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z),
                                         SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z))
        let positions = local.map { p -> SIMD3<Float> in
            let w = transform * SIMD4<Float>(p[0], p[1], p[2], 1)
            return SIMD3(w.x, w.y, w.z)
        }
        var normals = (geometry.sources(for: .normal).first.map { Self.floats($0, components: 3) } ?? []).map { n -> SIMD3<Float> in
            let v = normalMatrix * SIMD3<Float>(n[0], n[1], n[2])
            let length = simd_length(v)
            return length > 1e-8 ? v / length : SIMD3(0, 1, 0)
        }
        if normals.count != positions.count { normals = [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: positions.count) }
        var uvs = (geometry.sources(for: .texcoord).first.map { Self.floats($0, components: 2) } ?? []).map { SIMD2<Float>($0[0], $0[1]) }
        if uvs.count != positions.count { uvs = [] }
        for (index, element) in geometry.elements.enumerated() where element.primitiveType == .triangles {
            let triangles = Self.triangles(element, vertexCount: positions.count)
            guard !triangles.isEmpty else { continue }
            let material = geometry.materials.isEmpty ? SCNMaterial() : geometry.materials[index % geometry.materials.count]
            parts.append(Part(positions: positions, normals: normals, uvs: uvs, triangles: triangles,
                              alive: [Bool](repeating: true, count: triangles.count), material: material))
        }
    }

    static func floats(_ source: SCNGeometrySource, components: Int) -> [[Float]] {
        guard source.usesFloatComponents, source.componentsPerVector >= components else { return [] }
        let size = source.bytesPerComponent, stride = source.dataStride, offset = source.dataOffset
        var out: [[Float]] = []
        out.reserveCapacity(source.vectorCount)
        source.data.withUnsafeBytes { raw in
            for i in 0..<source.vectorCount {
                let base = offset + i * stride
                guard base + components * size <= raw.count else { break }
                out.append((0..<components).map { c in
                    size == 8 ? Float(raw.loadUnaligned(fromByteOffset: base + c * 8, as: Double.self))
                              : raw.loadUnaligned(fromByteOffset: base + c * 4, as: Float.self)
                })
            }
        }
        return out
    }

    static func triangles(_ element: SCNGeometryElement, vertexCount: Int) -> [SIMD3<Int32>] {
        let bytes = element.bytesPerIndex, count = element.primitiveCount * 3
        var out: [SIMD3<Int32>] = []
        out.reserveCapacity(element.primitiveCount)
        element.data.withUnsafeBytes { raw in
            guard raw.count >= count * bytes else { return }
            func index(_ k: Int) -> Int32 {
                switch bytes {
                case 1: return Int32(raw.load(fromByteOffset: k, as: UInt8.self))
                case 2: return Int32(raw.loadUnaligned(fromByteOffset: k * 2, as: UInt16.self))
                default: return Int32(bitPattern: raw.loadUnaligned(fromByteOffset: k * 4, as: UInt32.self))
                }
            }
            for k in Swift.stride(from: 0, to: count, by: 3) {
                let t = SIMD3<Int32>(index(k), index(k + 1), index(k + 2))
                guard t.x >= 0, t.y >= 0, t.z >= 0, Int(t.x) < vertexCount, Int(t.y) < vertexCount, Int(t.z) < vertexCount else { continue }
                out.append(t)
            }
        }
        return out
    }

    private func updateBounds() {
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for part in parts {
            for (t, alive) in zip(part.triangles, part.alive) where alive {
                for v in [t.x, t.y, t.z] { lo = simd_min(lo, part.positions[Int(v)]); hi = simd_max(hi, part.positions[Int(v)]) }
            }
        }
        if lo.x > hi.x { lo = .zero; hi = .zero }
        lower = lo
        upper = hi
    }

    private func centroid(_ part: Int, _ triangle: Int) -> SIMD3<Float> {
        let p = parts[part]
        let t = p.triangles[triangle]
        return (p.positions[Int(t.x)] + p.positions[Int(t.y)] + p.positions[Int(t.z)]) / 3
    }

    private func key(_ p: SIMD3<Float>) -> SIMD3<Int32> {
        SIMD3(Int32((p.x / cell).rounded(.down)), Int32((p.y / cell).rounded(.down)), Int32((p.z / cell).rounded(.down)))
    }

    private func rebuildIndex() {
        cell = max(0.005, size / 80)
        grid = [:]
        for (pi, part) in parts.enumerated() {
            for ti in part.triangles.indices { grid[key(centroid(pi, ti)), default: []].append((pi, ti)) }
        }
    }

    // MARK: Правки

    /// Стереть кистью: все живые треугольники, чей центр ближе `radius` к точке. Возвращает, сколько стёрто.
    @discardableResult func erase(at center: SIMD3<Float>, radius: Float, stroke: inout [(part: Int, triangle: Int)]) -> Int {
        guard radius.isFinite, radius > 0, center.x.isFinite, center.y.isFinite, center.z.isFinite else { return 0 }
        let reach = Int32(min(1000, (radius / cell).rounded(.up)))
        var removed = 0
        if reach > 12 {
            // Кисть больше сетки поиска — проходим все треугольники.
            for pi in parts.indices {
                for ti in parts[pi].triangles.indices where parts[pi].alive[ti] && simd_distance(centroid(pi, ti), center) <= radius {
                    parts[pi].alive[ti] = false
                    stroke.append((pi, ti))
                    removed += 1
                }
            }
            return removed
        }
        let c = key(center)
        for dx in -reach...reach {
            for dy in -reach...reach {
                for dz in -reach...reach {
                    guard let bucket = grid[c &+ SIMD3(dx, dy, dz)] else { continue }
                    for item in bucket where parts[item.part].alive[item.triangle] {
                        if simd_distance(centroid(item.part, item.triangle), center) <= radius {
                            parts[item.part].alive[item.triangle] = false
                            stroke.append(item)
                            removed += 1
                        }
                    }
                }
            }
        }
        return removed
    }

    /// Закончить мазок кистью — одним шагом для «Отменить».
    func commit(_ stroke: [(part: Int, triangle: Int)]) {
        guard !stroke.isEmpty else { return }
        history.append(.removed(stroke))
    }

    /// Срезать всё ниже уровня `height` над самой нижней точкой (стол, земля под предметом).
    @discardableResult func cut(below height: Float) -> Int {
        let level = lower.y + height
        var stroke: [(part: Int, triangle: Int)] = []
        for pi in parts.indices {
            for ti in parts[pi].triangles.indices where parts[pi].alive[ti] && centroid(pi, ti).y < level {
                parts[pi].alive[ti] = false
                stroke.append((pi, ti))
            }
        }
        commit(stroke)
        return stroke.count
    }

    /// Убрать мелкие отдельные куски (обрывки, «летающий» мусор): остаются куски от 1 % самого большого.
    @discardableResult func removeDebris() -> Int {
        // Вершины, совпадающие по месту (швы текстуры), — одна точка: иначе модель распадётся на «острова».
        let weld = max(1e-5, size * 1e-4)
        var ids: [SIMD3<Int32>: Int] = [:]
        var parent: [Int] = []
        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
            return x
        }
        func union(_ a: Int, _ b: Int) { let ra = find(a), rb = find(b); if ra != rb { parent[ra] = rb } }
        var welded: [[Int]] = []
        for part in parts {
            welded.append(part.positions.map { p -> Int in
                let k = SIMD3<Int32>(Int32((p.x / weld).rounded()), Int32((p.y / weld).rounded()), Int32((p.z / weld).rounded()))
                if let id = ids[k] { return id }
                let id = parent.count
                ids[k] = id
                parent.append(id)
                return id
            })
        }
        for (pi, part) in parts.enumerated() {
            for (ti, t) in part.triangles.enumerated() where part.alive[ti] {
                let a = welded[pi][Int(t.x)], b = welded[pi][Int(t.y)], c = welded[pi][Int(t.z)]
                union(a, b); union(b, c)
            }
        }
        var sizes: [Int: Int] = [:]
        for (pi, part) in parts.enumerated() {
            for (ti, t) in part.triangles.enumerated() where part.alive[ti] { sizes[find(welded[pi][Int(t.x)]), default: 0] += 1 }
        }
        guard let largest = sizes.values.max() else { return 0 }
        let keep = max(80, largest / 100)
        var stroke: [(part: Int, triangle: Int)] = []
        for (pi, part) in parts.enumerated() {
            for (ti, t) in part.triangles.enumerated() where part.alive[ti] && (sizes[find(welded[pi][Int(t.x)])] ?? 0) < keep {
                parts[pi].alive[ti] = false
                stroke.append((pi, ti))
            }
        }
        commit(stroke)
        return stroke.count
    }

    @discardableResult func fillHoles(near center: SIMD3<Float>?, radius: Float, maxEdges: Int = 400) -> Int {
        fillHoles(center.map { [($0, radius)] }, maxEdges: maxEdges)
    }

    /// Замазать дыры: края дыр рядом с точками мазка (или все дыры до `maxEdges` рёбер) затягиваются «заплаткой»
    /// с фототекстурой краёв. Возвращает, сколько дыр закрыто. Проходит всю модель — не на главном потоке.
    @discardableResult func fillHoles(_ spots: [(center: SIMD3<Float>, radius: Float)]?, maxEdges: Int = 400) -> Int {
        var added: [(part: Int, triangle: Int)] = []
        var filled = 0
        let weld = max(1e-5, size * 1e-4)
        for pi in parts.indices {
            let part = parts[pi]
            // Точки по месту: вершины на швах текстуры — одна точка.
            var ids: [SIMD3<Int32>: Int32] = [:]
            let welded: [Int32] = part.positions.enumerated().map { i, p -> Int32 in
                let k = SIMD3<Int32>(Int32((p.x / weld).rounded()), Int32((p.y / weld).rounded()), Int32((p.z / weld).rounded()))
                if let id = ids[k] { return id }
                ids[k] = Int32(i)
                return Int32(i)
            }
            // Направленные рёбра живых треугольников; край дыры — ребро без пары в обратную сторону.
            var edges: [MeshEdge: (Int32, Int32)] = [:]
            for (ti, t) in part.triangles.enumerated() where part.alive[ti] {
                for (u, v) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { edges[MeshEdge(a: welded[Int(u)], b: welded[Int(v)])] = (u, v) }
            }
            var next: [Int32: (to: Int32, from: (Int32, Int32))] = [:]
            for (edge, real) in edges where edges[MeshEdge(a: edge.b, b: edge.a)] == nil { next[edge.a] = (edge.b, real) }
            var visited = Set<Int32>()
            for start in next.keys where !visited.contains(start) {
                var loop: [(Int32, Int32)] = []
                var current = start
                var closed = false
                while let step = next[current], !visited.contains(current), loop.count <= maxEdges {
                    visited.insert(current)
                    loop.append(step.from)
                    current = step.to
                    if current == start { closed = true; break }
                }
                guard closed, loop.count >= 3, loop.count <= maxEdges else { continue }
                if let spots {
                    let near = loop.contains { edge in spots.contains { simd_distance(part.positions[Int(edge.0)], $0.center) <= $0.radius } }
                    guard near else { continue }
                }
                added += patch(pi, loop: loop)
                filled += 1
            }
        }
        if !added.isEmpty {
            history.append(.added(added))
            rebuildIndex()
        }
        return filled
    }

    /// Заплатка веером от середины дыры: текстура — та же, что у краёв (тянется от них).
    private func patch(_ pi: Int, loop: [(Int32, Int32)]) -> [(part: Int, triangle: Int)] {
        var part = parts[pi]
        let points = loop.map { part.positions[Int($0.0)] }
        let middle = points.reduce(SIMD3<Float>(repeating: 0), +) / Float(points.count)
        var normal = loop.map { part.normals[Int($0.0)] }.reduce(SIMD3<Float>(repeating: 0), +)
        normal = simd_length(normal) > 1e-6 ? simd_normalize(normal) : SIMD3(0, 1, 0)
        let hasUV = !part.uvs.isEmpty
        let centerUV: SIMD2<Float> = hasUV ? part.uvs[Int(loop[0].0)] : .zero
        let centerIndex = Int32(part.positions.count)
        part.positions.append(middle)
        part.normals.append(normal)
        if hasUV { part.uvs.append(centerUV) }
        var added: [(part: Int, triangle: Int)] = []
        for (a, b) in loop {
            // Свои копии вершин края: если текстура на шве «прыгает», вся заплатка берёт цвет одного края.
            let ia = Int32(part.positions.count)
            let ib = ia + 1
            part.positions.append(part.positions[Int(a)]); part.positions.append(part.positions[Int(b)])
            part.normals.append(normal); part.normals.append(normal)
            if hasUV {
                let ua = part.uvs[Int(a)], ub = part.uvs[Int(b)]
                let jump = simd_distance(ua, centerUV) > 0.08 || simd_distance(ub, centerUV) > 0.08
                part.uvs.append(jump ? centerUV : ua); part.uvs.append(jump ? centerUV : ub)
            }
            part.triangles.append(SIMD3(ib, ia, centerIndex))
            part.alive.append(true)
            added.append((pi, part.triangles.count - 1))
        }
        part.sources = nil
        parts[pi] = part
        return added
    }

    /// Отменить последний шаг.
    func undo() {
        guard let step = history.popLast() else { return }
        switch step {
        case .removed(let items): for item in items { parts[item.part].alive[item.triangle] = true }
        case .added(let items): for item in items { parts[item.part].alive[item.triangle] = false }
        }
    }

    // MARK: Показ и сохранение

    /// Модель как есть сейчас: только живые треугольники.
    func node() -> SCNNode {
        let root = SCNNode()
        for pi in parts.indices {
            if parts[pi].sources == nil { parts[pi].sources = Self.sources(parts[pi].positions, parts[pi].normals, parts[pi].uvs) }
            guard let geometry = Self.geometry(parts[pi], compact: false) else { continue }
            let child = SCNNode(geometry: geometry)
            child.name = "part-\(pi)"
            root.addChildNode(child)
        }
        return root
    }

    private static func sources(_ positions: [SIMD3<Float>], _ normals: [SIMD3<Float>], _ uvs: [SIMD2<Float>]) -> [SCNGeometrySource] {
        var sources = [SCNGeometrySource(vertices: positions.map { SCNVector3($0.x, $0.y, $0.z) }),
                       SCNGeometrySource(normals: normals.map { SCNVector3($0.x, $0.y, $0.z) })]
        if !uvs.isEmpty { sources.append(SCNGeometrySource(textureCoordinates: uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })) }
        return sources
    }

    private static func geometry(_ part: Part, compact: Bool) -> SCNGeometry? {
        var used: [Int32] = []
        used.reserveCapacity(part.triangles.count * 3)
        for (t, alive) in zip(part.triangles, part.alive) where alive { used += [t.x, t.y, t.z] }
        guard !used.isEmpty else { return nil }
        var sources = compact ? [] : part.sources ?? Self.sources(part.positions, part.normals, part.uvs)
        if compact {
            // Для сохранения — только нужные вершины.
            var map = [Int32](repeating: -1, count: part.positions.count)
            var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], u: [SIMD2<Float>] = []
            for i in used.indices {
                let old = Int(used[i])
                if map[old] < 0 {
                    map[old] = Int32(p.count)
                    p.append(part.positions[old]); n.append(part.normals[old])
                    if !part.uvs.isEmpty { u.append(part.uvs[old]) }
                }
                used[i] = map[old]
            }
            sources = Self.sources(p, n, u)
        }
        let geometry = SCNGeometry(sources: sources, elements: [SCNGeometryElement(indices: used, primitiveType: .triangles)])
        geometry.materials = [part.material]
        return geometry
    }

    /// Записать правленую модель (USDZ). false — не получилось (исходная модель не тронута).
    func write(to url: URL) -> Bool {
        let scene = SCNScene()
        for part in parts {
            guard let geometry = Self.geometry(part, compact: true) else { continue }
            scene.rootNode.addChildNode(SCNNode(geometry: geometry))
        }
        guard !scene.rootNode.childNodes.isEmpty else { return false }
        try? FileManager.default.removeItem(at: url)
        return scene.write(to: url, options: nil, delegate: nil, progressHandler: nil) && FileManager.default.fileExists(atPath: url.path)
    }
}

// MARK: - Файлы внутри USDZ (zip без сжатия): текстуры модели

enum USDZPackage {
    /// Файл пакета по имени (последняя часть пути).
    static func file(named name: String, in url: URL) -> Data? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        func u16(_ o: Int) -> Int { Int(data[o]) | Int(data[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        let wanted = (name as NSString).lastPathComponent
        var offset = 0
        while offset + 30 <= data.count, u32(offset) == 0x04034b50 {
            let method = u16(offset + 8)
            let packed = u32(offset + 18), size = u32(offset + 22)
            let nameLength = u16(offset + 26), extraLength = u16(offset + 28)
            let nameStart = offset + 30
            guard nameStart + nameLength <= data.count else { return nil }
            let entry = String(decoding: data[nameStart..<(nameStart + nameLength)], as: UTF8.self)
            let start = nameStart + nameLength + extraLength
            if method == 0, (entry as NSString).lastPathComponent == wanted, start + size <= data.count {
                return data.subdata(in: start..<(start + size))
            }
            offset = start + packed
        }
        return nil
    }

    /// Имена файлов в пакете (картинки текстур, сама сцена).
    static func entries(in url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        func u16(_ o: Int) -> Int { Int(data[o]) | Int(data[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        var names: [String] = []
        var offset = 0
        while offset + 30 <= data.count, u32(offset) == 0x04034b50 {
            let packed = u32(offset + 18), nameLength = u16(offset + 26), extraLength = u16(offset + 28)
            let nameStart = offset + 30
            guard nameStart + nameLength <= data.count else { break }
            names.append(String(decoding: data[nameStart..<(nameStart + nameLength)], as: UTF8.self))
            offset = nameStart + nameLength + extraLength + packed
        }
        return names
    }

    /// Текстура, которую SceneKit держит в своём виде (ссылка внутрь пакета и т. п.): ищем файл пакета,
    /// имя которого есть в её описании.
    static func resolveOpaque(_ property: SCNMaterialProperty, package: URL, entries: [String]) {
        guard let contents = property.contents, !(contents is UIImage), !(contents is UIColor) else { return }
        if CFGetTypeID(contents as CFTypeRef) == CGImage.typeID || CFGetTypeID(contents as CFTypeRef) == CGColor.typeID { return }
        let text = String(describing: contents)
        let images = entries.filter { ["png", "jpg", "jpeg"].contains(($0 as NSString).pathExtension.lowercased()) }
        guard let entry = images.first(where: { text.contains(($0 as NSString).lastPathComponent) }) ?? (images.count == 1 ? images.first : nil),
              let data = file(named: entry, in: package), let image = UIImage(data: data) else { return }
        property.contents = image
    }

    /// Ссылки на файлы текстур (в том числе внутри пакета) → картинки в памяти.
    static func resolveTextures(_ material: SCNMaterial, package: URL) {
        for property in [material.diffuse, material.normal, material.ambientOcclusion, material.roughness, material.metalness, material.emission] {
            var name: String?
            if let url = property.contents as? URL {
                if let image = UIImage(contentsOfFile: url.path) { property.contents = image; continue }
                name = url.lastPathComponent
            } else if let path = property.contents as? String {
                if let image = UIImage(contentsOfFile: path) { property.contents = image; continue }
                name = (path as NSString).lastPathComponent
            }
            guard let raw = name?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), !raw.isEmpty,
                  let data = file(named: raw, in: package), let image = UIImage(data: data) else { continue }
            property.contents = image
        }
    }
}
