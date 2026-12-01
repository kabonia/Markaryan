import Foundation

// LiDAR‑скан: стена из кусков сетки, цвет из кадров. Закрытый кадр (глубина ближе стены) цвет не даёт.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }

// Стена 2 × 1,5 м на расстоянии 2 м перед камерой (z = −2), сетка 21 × 16 точек.
var vertices: [SIMD3<Float>] = []
var faces: [UInt32] = []
let nx = 21, ny = 16
for j in 0..<ny { for i in 0..<nx {
    vertices.append(SIMD3(-1 + 2 * Float(i) / Float(nx - 1), -0.75 + 1.5 * Float(j) / Float(ny - 1), -2))
} }
for j in 0..<(ny - 1) { for i in 0..<(nx - 1) {
    let a = UInt32(j * nx + i), b = a + 1, c = a + UInt32(nx), d = c + 1
    faces += [a, c, b, b, c, d]
} }
// Кусок сдвинут на 0,5 м вправо положением якоря — проверка матрицы.
var shifted = LidarMesher.identity
shifted[12] = 0.5
let chunk = LidarChunk(vertices: vertices.map { $0 - SIMD3(0.5, 0, 0) }, faces: faces, transform: shifted)

func image(_ w: Int, _ h: Int, _ paint: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
    var out = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h { for x in 0..<w { let c = paint(x, y); let i = (y * w + x) * 4; out[i] = c.0; out[i + 1] = c.1; out[i + 2] = c.2 } }
    return out
}
// Кадр 1: камера в начале координат, левая половина картинки красная, правая — синяя; лидар видит стену в 2 м.
let red: (UInt8, UInt8, UInt8) = (255, 0, 0), blue: (UInt8, UInt8, UInt8) = (0, 0, 255), green: (UInt8, UInt8, UInt8) = (0, 255, 0)
let a = LidarKeyframe(width: 200, height: 150, rgba: image(200, 150) { x, _ in x < 100 ? red : blue },
                      depthWidth: 20, depthHeight: 15, depth: [Float](repeating: 2, count: 300),
                      fx: 100, fy: 100, cx: 100, cy: 75, cameraToWorld: LidarMesher.identity)
// Кадр 2: ближе к стене (в 1 м), весь зелёный, но перед ним что‑то в 0,5 м — стену не видно, цвет не брать.
var closer = LidarMesher.identity
closer[14] = -1
let b = LidarKeyframe(width: 200, height: 150, rgba: image(200, 150) { _, _ in green },
                      depthWidth: 20, depthHeight: 15, depth: [Float](repeating: 0.5, count: 300),
                      fx: 100, fy: 100, cx: 100, cy: 75, cameraToWorld: closer)
let mesh = LidarMesher.build(chunks: [chunk], keyframes: [a, b])
check(mesh.positions.count == nx * ny, "вершин \(mesh.positions.count)")
check(mesh.triangleCount == (nx - 1) * (ny - 1) * 2, "треугольников \(mesh.triangleCount)")
check(mesh.colors.count == mesh.positions.count, "цветов \(mesh.colors.count)")
check(abs((mesh.positions.map(\.x).min() ?? 0) + 1) < 1e-4 && abs((mesh.positions.map(\.x).max() ?? 0) - 1) < 1e-4, "сдвиг куска не учтён")
check(mesh.normals.allSatisfy { abs(abs($0.z) - 1) < 1e-3 }, "нормали стены не по оси z")
var wrong = 0, greens = 0
for (p, c) in zip(mesh.positions, mesh.colors) where abs(p.x) > 0.05 {
    if c.y > 0.5 { greens += 1 }
    if p.x < 0 ? !(c.x > 0.9 && c.z < 0.1) : !(c.z > 0.9 && c.x < 0.1) { wrong += 1 }
}
check(greens == 0, "закрытый кадр дал цвет \(greens) вершинам")
check(wrong == 0, "не тот цвет у \(wrong) вершин")
// Без кадров — серый, без падений.
let gray = LidarMesher.build(chunks: [chunk], keyframes: [])
check(gray.colors.allSatisfy { abs($0.x - 0.72) < 1e-4 }, "без кадров не серый")
// Мусор: оторванный клочок в стороне (2 треугольника) убирается, стена остаётся целиком.
let junk = LidarChunk(vertices: [SIMD3(3, 0, -2), SIMD3(3.1, 0, -2), SIMD3(3, 0.1, -2), SIMD3(3.1, 0.1, -2)], faces: [0, 2, 1, 1, 2, 3], transform: LidarMesher.identity)
let clean = LidarMesher.build(chunks: [chunk, junk], keyframes: [a], minIsland: 50)
check(clean.triangleCount == (nx - 1) * (ny - 1) * 2, "мусор не убран: \(clean.triangleCount)")
check(clean.positions.count == nx * ny, "лишние вершины: \(clean.positions.count)")
// Стена из двух кусков, соприкасающихся краем, — один кусок (склейка по месту), оба остаются.
let left = LidarChunk(vertices: vertices.map { $0 - SIMD3(1, 0, 0) }, faces: faces, transform: LidarMesher.identity)
let both = LidarMesher.build(chunks: [chunk, left], keyframes: [], minIsland: 10_000)
check(both.triangleCount == 2 * (nx - 1) * (ny - 1) * 2, "соседний кусок потерян: \(both.triangleCount)")
// Текстура по треугольникам: клетки 4 × 4, цвет каждой точки — из кадра (красная и синяя половины).
let textured = LidarMesher.build(chunks: [chunk], keyframes: [a, b], cell: 4)
check(textured.cell == 4 && textured.texels.count == textured.triangleCount * 16 * 3, "клеток текстуры \(textured.texels.count)")
var badTexels = 0
for t in 0..<textured.triangleCount {
    let p = (0..<3).map { textured.positions[Int(textured.indices[t * 3 + $0])] }
    let xs = p.map(\.x)
    guard (xs.max() ?? 0) < -0.1 || (xs.min() ?? 0) > 0.1 else { continue }
    for k in 0..<16 {
        let o = (t * 16 + k) * 3
        let r = textured.texels[o], g = textured.texels[o + 1], bl = textured.texels[o + 2]
        if g > 60 { badTexels += 1 }
        if (xs.max() ?? 0) < -0.1 ? !(r > 200 && bl < 60) : !(bl > 200 && r < 60) { badTexels += 1 }
    }
}
check(badTexels == 0, "не тот цвет в \(badTexels) точках текстуры")
print(failures == 0 ? "LiDAR mesher tests passed" : "LiDAR mesher: \(failures) problems")
if failures > 0 { exit(1) }
