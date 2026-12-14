import Foundation

// MARK: - Быстрый LiDAR‑скан: куски сетки ARKit → одна модель, цвет — из кадров камеры.
// Только стандартная библиотека (без simd/ARKit): считается и проверяется тестом где угодно.
// Матрицы — 16 чисел по столбцам (как simd_float4x4); камера смотрит в −z, y вверх (как в ARKit).

/// Кусок сетки (ARMeshAnchor): вершины и нормали в своих координатах, треугольники, положение в мире.
struct LidarChunk {
    var vertices: [SIMD3<Float>]
    var normals: [SIMD3<Float>] = []
    /// По три номера вершин на треугольник.
    var faces: [UInt32]
    var transform: [Float]
    /// Класс каждого треугольника по ARKit (ARMeshClassification: 4 — стол, 5 — сиденье…); пусто — классов нет.
    var classes: [UInt8] = []
}

/// Кадр для цвета: картинка RGBA (сверху вниз), глубина лидара (м; 0 — нет данных) и камера.
struct LidarKeyframe {
    var width: Int
    var height: Int
    var rgba: [UInt8]
    var depthWidth: Int = 0
    var depthHeight: Int = 0
    var depth: [Float] = []
    /// Оптика для картинки width × height, в пикселях.
    var fx: Float
    var fy: Float
    var cx: Float
    var cy: Float
    var cameraToWorld: [Float]
}

struct LidarMesh {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    /// 0…1, как в картинке (sRGB).
    var colors: [SIMD3<Float>] = []
    var indices: [UInt32] = []
    var triangleCount: Int { indices.count / 3 }
    /// Текстура по треугольникам: у каждого — клетка cell × cell точек RGB (0…255) из лучшего кадра (0 — нет, только цвета вершин).
    var cell = 0
    var texels: [UInt8] = []
}

enum LidarMesher {
    static let identity: [Float] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]

    static func apply(_ m: [Float], _ p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(m[0] * p.x + m[4] * p.y + m[8] * p.z + m[12],
              m[1] * p.x + m[5] * p.y + m[9] * p.z + m[13],
              m[2] * p.x + m[6] * p.y + m[10] * p.z + m[14])
    }

    static func rotate(_ m: [Float], _ v: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(m[0] * v.x + m[4] * v.y + m[8] * v.z, m[1] * v.x + m[5] * v.y + m[9] * v.z, m[2] * v.x + m[6] * v.y + m[10] * v.z)
    }

    /// Обратная к повороту со сдвигом (положение камеры): Rᵀ и −Rᵀ·t.
    static func rigidInverse(_ m: [Float]) -> [Float] {
        var r = [Float](repeating: 0, count: 16)
        r[0] = m[0]; r[1] = m[4]; r[2] = m[8]
        r[4] = m[1]; r[5] = m[5]; r[6] = m[9]
        r[8] = m[2]; r[9] = m[6]; r[10] = m[10]
        r[12] = -(r[0] * m[12] + r[4] * m[13] + r[8] * m[14])
        r[13] = -(r[1] * m[12] + r[5] * m[13] + r[9] * m[14])
        r[14] = -(r[2] * m[12] + r[6] * m[13] + r[10] * m[14])
        r[15] = 1
        return r
    }

    static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { a.x * b.x + a.y * b.y + a.z * b.z }
    static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
    static func length(_ a: SIMD3<Float>) -> Float { dot(a, a).squareRoot() }

    /// Одна модель из всех кусков; у каждой вершины — цвет из лучшего кадра, где она видна и не закрыта.
    /// `minIsland` — убрать оторванные клочки меньше стольких треугольников (мусор от рук, отражений, людей);
    /// `cell` — текстура по треугольникам (точки цвета внутри треугольника, а не только в вершинах): nil — по размеру сетки, 0 — без неё.
    static func build(chunks: [LidarChunk], keyframes: [LidarKeyframe], minIsland: Int = 0, cell: Int? = 0) -> LidarMesh {
        var mesh = LidarMesh()
        for chunk in chunks where chunk.transform.count == 16 {
            let base = UInt32(mesh.positions.count)
            let world = chunk.vertices.map { apply(chunk.transform, $0) }
            var normals: [SIMD3<Float>]
            if chunk.normals.count == world.count {
                normals = chunk.normals.map { rotate(chunk.transform, $0) }
            } else {
                // Нормали по треугольникам (с весом площади).
                normals = [SIMD3<Float>](repeating: .zero, count: world.count)
                var k = 0
                while k + 2 < chunk.faces.count {
                    let a = Int(chunk.faces[k]), b = Int(chunk.faces[k + 1]), c = Int(chunk.faces[k + 2])
                    k += 3
                    guard a < world.count, b < world.count, c < world.count else { continue }
                    let n = cross(world[b] - world[a], world[c] - world[a])
                    normals[a] += n; normals[b] += n; normals[c] += n
                }
            }
            var k = 0
            while k + 2 < chunk.faces.count {
                let a = chunk.faces[k], b = chunk.faces[k + 1], c = chunk.faces[k + 2]
                k += 3
                guard Int(a) < world.count, Int(b) < world.count, Int(c) < world.count else { continue }
                mesh.indices.append(base + a); mesh.indices.append(base + b); mesh.indices.append(base + c)
            }
            mesh.positions.append(contentsOf: world)
            mesh.normals.append(contentsOf: normals.map { n in
                let l = length(n)
                return l > 1e-12 ? n / l : SIMD3(0, 1, 0)
            })
        }
        if minIsland > 0 { removeIslands(&mesh, minTriangles: minIsland) }
        let views = keyframes.filter { $0.cameraToWorld.count == 16 && $0.rgba.count >= $0.width * $0.height * 4 }.map { frame in
            Camera(frame: frame, toCamera: rigidInverse(frame.cameraToWorld),
                 position: SIMD3(frame.cameraToWorld[12], frame.cameraToWorld[13], frame.cameraToWorld[14]))
        }
        mesh.colors = mesh.positions.indices.map { color(of: mesh.positions[$0], normal: mesh.normals[$0], views: views) }
        let n = cell ?? (mesh.triangleCount <= 110_000 ? 6 : 4)
        if n >= 2, !views.isEmpty {
            mesh.cell = n
            mesh.texels = bake(mesh, views: views, cell: n)
        }
        return mesh
    }

    /// Убрать оторванные куски: вершины кусков ARKit склеиваются по месту (2 см), куски меньше `minTriangles`
    /// (и меньше 1 % модели) выбрасываются; самый большой остаётся всегда. Лишние вершины тоже убираются.
    static func removeIslands(_ mesh: inout LidarMesh, minTriangles: Int) {
        let count = mesh.triangleCount
        guard count > 0 else { return }
        var weld: [SIMD3<Int32>: Int] = [:]
        var key = [Int](repeating: 0, count: mesh.positions.count)
        for (i, p) in mesh.positions.enumerated() {
            let k = SIMD3<Int32>(Int32((p.x / 0.02).rounded()), Int32((p.y / 0.02).rounded()), Int32((p.z / 0.02).rounded()))
            if let found = weld[k] { key[i] = found } else { key[i] = weld.count; weld[k] = key[i] }
        }
        var parent = Array(0..<weld.count)
        func root(_ x: Int) -> Int {
            var x = x
            while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
            return x
        }
        for t in 0..<count {
            let a = root(key[Int(mesh.indices[t * 3])])
            for k in 1...2 {
                let b = root(key[Int(mesh.indices[t * 3 + k])])
                if a != b { parent[b] = a }
            }
        }
        var size: [Int: Int] = [:]
        for t in 0..<count { size[root(key[Int(mesh.indices[t * 3])]), default: 0] += 1 }
        let largest = size.max { $0.value < $1.value }?.key
        let floor = max(minTriangles, count / 100)
        var remap = [Int](repeating: -1, count: mesh.positions.count)
        var result = LidarMesh()
        for t in 0..<count {
            let component = root(key[Int(mesh.indices[t * 3])])
            guard component == largest || (size[component] ?? 0) >= floor else { continue }
            for k in 0..<3 {
                let old = Int(mesh.indices[t * 3 + k])
                if remap[old] < 0 {
                    remap[old] = result.positions.count
                    result.positions.append(mesh.positions[old])
                    result.normals.append(mesh.normals.indices.contains(old) ? mesh.normals[old] : SIMD3(0, 1, 0))
                }
                result.indices.append(UInt32(remap[old]))
            }
        }
        mesh = result
    }

    /// Клетки текстуры: для каждого треугольника — лучший кадр по его середине, затем цвет каждой точки клетки из этого кадра.
    private static func bake(_ mesh: LidarMesh, views: [Camera], cell n: Int) -> [UInt8] {
        let count = mesh.triangleCount
        var out = [UInt8](repeating: 0, count: count * n * n * 3)
        for t in 0..<count {
            let ia = Int(mesh.indices[t * 3]), ib = Int(mesh.indices[t * 3 + 1]), ic = Int(mesh.indices[t * 3 + 2])
            let pa = mesh.positions[ia], pb = mesh.positions[ib], pc = mesh.positions[ic]
            let ca = mesh.colors[ia], cb = mesh.colors[ib], cc = mesh.colors[ic]
            var normal = cross(pb - pa, pc - pa)
            let l = length(normal)
            normal = l > 1e-12 ? normal / l : mesh.normals[ia]
            let view = best((pa + pb + pc) / 3, normal: normal, views: views)?.view
            for j in 0..<n {
                for i in 0..<n {
                    var u = Float(i) / Float(n - 1), v = Float(j) / Float(n - 1)
                    if u + v > 1 { let sum = u + v; u /= sum; v /= sum }
                    var color = ca * (1 - u - v) + cb * u + cc * v
                    if let view, let sampled = sample(view, pa + (pb - pa) * u + (pc - pa) * v) { color = sampled }
                    let o = ((t * n + j) * n + i) * 3
                    out[o] = UInt8(max(0, min(255, color.x * 255 + 0.5)))
                    out[o + 1] = UInt8(max(0, min(255, color.y * 255 + 0.5)))
                    out[o + 2] = UInt8(max(0, min(255, color.z * 255 + 0.5)))
                }
            }
        }
        return out
    }

    /// Цвет точки в кадре (плавно между соседними точками картинки), nil — точка вне кадра.
    private static func sample(_ view: Camera, _ p: SIMD3<Float>) -> SIMD3<Float>? {
        let f = view.frame
        let c = apply(view.toCamera, p)
        let z = -c.z
        guard z > 0.05 else { return nil }
        let u = f.fx * c.x / z + f.cx, v = f.fy * -c.y / z + f.cy
        guard u >= 0, v >= 0, u < Float(f.width - 1), v < Float(f.height - 1) else { return nil }
        let x0 = Int(u), y0 = Int(v), fx = u - Float(x0), fy = v - Float(y0)
        func at(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let i = (y * f.width + x) * 4
            return SIMD3(Float(f.rgba[i]), Float(f.rgba[i + 1]), Float(f.rgba[i + 2]))
        }
        let top = at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx
        let bottom = at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx
        return (top * (1 - fy) + bottom * fy) / 255
    }

    private struct Camera {
        let frame: LidarKeyframe
        let toCamera: [Float]
        let position: SIMD3<Float>
    }

    /// Лучший кадр для точки: где она ближе, прямее к камере и дальше от края; закрытые (глубина ближе) — не берём.
    private static func best(_ p: SIMD3<Float>, normal: SIMD3<Float>, views: [Camera]) -> (view: Camera, u: Float, v: Float)? {
        var found: (view: Camera, u: Float, v: Float)?
        var bestScore: Float = 0
        for view in views {
            let f = view.frame
            let c = apply(view.toCamera, p)
            let z = -c.z
            guard z > 0.1, z < 8 else { continue }
            let u = f.fx * c.x / z + f.cx
            let v = f.fy * -c.y / z + f.cy
            guard u >= 1, v >= 1, u < Float(f.width - 1), v < Float(f.height - 1) else { continue }
            if f.depthWidth > 0, f.depthHeight > 0, f.depth.count >= f.depthWidth * f.depthHeight {
                let du = min(f.depthWidth - 1, max(0, Int(u * Float(f.depthWidth) / Float(f.width))))
                let dv = min(f.depthHeight - 1, max(0, Int(v * Float(f.depthHeight) / Float(f.height))))
                let d = f.depth[dv * f.depthWidth + du]
                if d > 0, z > d + 0.06 + 0.03 * d { continue }
            }
            let toCamera = view.position - p
            let distance = max(length(toCamera), 1e-4)
            // Нормаль лидара может смотреть в любую сторону: берём «насколько прямо», без знака.
            let facing = abs(dot(normal, toCamera)) / distance
            guard facing > 0.15 else { continue }
            let edge = min(u, v, Float(f.width) - u, Float(f.height) - v) / Float(min(f.width, f.height))
            let score = facing / max(0.3, distance) * min(1, edge * 8)
            guard score > bestScore else { continue }
            bestScore = score
            found = (view, u, v)
        }
        return found
    }

    /// Цвет вершины из лучшего кадра; не видна ни в одном — серый.
    private static func color(of p: SIMD3<Float>, normal: SIMD3<Float>, views: [Camera]) -> SIMD3<Float> {
        guard let hit = best(p, normal: normal, views: views) else { return SIMD3(0.72, 0.72, 0.72) }
        let f = hit.view.frame
        let i = (Int(hit.v) * f.width + Int(hit.u)) * 4
        return SIMD3(Float(f.rgba[i]), Float(f.rgba[i + 1]), Float(f.rgba[i + 2])) / 255
    }
}
