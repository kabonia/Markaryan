// Пробные картинки моделей: каталог плитками, вид три четверти, простой свет. Только для глаз, в проверках не участвует.
import Foundation

enum Pictures {
    static let tile = 260, columns = 6

    static func color(_ m: SCNMaterial) -> SIMD3<Float> {
        if let c = m.diffuse.contents as? UIColor { return SIMD3(Float(c.r), Float(c.g), Float(c.b)) }
        if let i = m.diffuse.contents as? UIImage { return i.mean }
        return SIMD3(repeating: 0.7)
    }

    static func tile(_ node: SCNNode) -> [SIMD3<Float>] {
        let shape = measure(node, faces: true), n = tile
        var pixels = [SIMD3<Float>](repeating: SIMD3(0.96, 0.95, 0.93), count: n * n)
        guard shape.triangles > 0 else { return pixels }
        let forward = simd_normalize(SIMD3<Float>(-0.62, -0.5, -1)), right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward), sun = simd_normalize(SIMD3<Float>(0.35, 0.9, 0.55))
        func flat(_ p: SIMD3<Float>) -> SIMD3<Float> { SIMD3(simd_dot(p, right), simd_dot(p, up), simd_dot(p, forward)) }
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        for f in shape.faces { for p in [f.0, f.1, f.2] { let q = flat(p); lo = pointwiseMin(lo, q); hi = pointwiseMax(hi, q) } }
        let scale = Float(n) * 0.9 / max(hi.x - lo.x, hi.y - lo.y), mid = (lo + hi) / 2
        var depth = [Float](repeating: .infinity, count: n * n)
        func draw(_ glass: Bool) {
            for f in shape.faces where (f.4.transparency < 0.99) == glass {
                // Отсечение обратных граней, как в SceneKit: вывернутый треугольник виден дырой.
                let face = simd_cross(f.1 - f.0, f.2 - f.0)
                if simd_dot(face, forward) >= 0, !f.4.isDoubleSided { continue }
                let s = [f.0, f.1, f.2].map { p -> SIMD3<Float> in let q = flat(p); return SIMD3((q.x - mid.x) * scale + Float(n) / 2, Float(n) / 2 - (q.y - mid.y) * scale, q.z) }
                let area = (s[1].x - s[0].x) * (s[2].y - s[0].y) - (s[2].x - s[0].x) * (s[1].y - s[0].y)
                guard abs(area) > 1e-6 else { continue }
                let light = 0.45 + 0.55 * max(0, simd_dot(simd_normalize(f.3), sun)), base = color(f.4) * light
                let x0 = max(0, Int(min(s[0].x, min(s[1].x, s[2].x)))), x1 = min(n - 1, Int(max(s[0].x, max(s[1].x, s[2].x))) + 1)
                let y0 = max(0, Int(min(s[0].y, min(s[1].y, s[2].y)))), y1 = min(n - 1, Int(max(s[0].y, max(s[1].y, s[2].y))) + 1)
                guard x0 <= x1, y0 <= y1 else { continue }
                for y in y0...y1 { for x in x0...x1 {
                    let px = Float(x) + 0.5, py = Float(y) + 0.5
                    let a = ((s[1].x - px) * (s[2].y - py) - (s[2].x - px) * (s[1].y - py)) / area
                    let b = ((s[2].x - px) * (s[0].y - py) - (s[0].x - px) * (s[2].y - py)) / area
                    let c = 1 - a - b
                    guard a >= 0, b >= 0, c >= 0 else { continue }
                    let z = a * s[0].z + b * s[1].z + c * s[2].z, k = y * n + x
                    guard z < depth[k] else { continue }
                    if glass { let t = Float(f.4.transparency); pixels[k] = pixels[k] * (1 - t) + base * t } else { depth[k] = z; pixels[k] = base }
                } }
            }
        }
        draw(false); draw(true)
        return pixels
    }

    static func write(to folder: String) {
        let list = FurnitureCatalog.all.filter { modern.contains($0.item.model) }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for page in 0..<((list.count + 23) / 24) {
            let part = list[(page * 24)..<min(list.count, page * 24 + 24)], rows = (part.count + columns - 1) / columns
            let w = tile * columns, h = tile * rows
            var image = [SIMD3<Float>](repeating: SIMD3(1, 1, 1), count: w * h)
            for (k, entry) in part.enumerated() {
                guard let node = FurnitureModels.node(spec(entry.item)) else { continue }
                let pixels = tile(node)
                for y in 0..<tile { for x in 0..<tile { image[(k / columns * tile + y) * w + k % columns * tile + x] = pixels[y * tile + x] } }
            }
            var data = Data("P6 \(w) \(h) 255\n".utf8)
            for p in image { for c in [p.x, p.y, p.z] { data.append(UInt8(max(0, min(255, c.squareRoot() * 255 * 0.98)))) } }
            try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("page\(page).ppm"))
            print("page\(page): " + part.map(\.name).joined(separator: " | "))
        }
    }
}
