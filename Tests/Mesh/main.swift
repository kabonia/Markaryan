import Foundation
var passed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) { if !c() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ tol: Double, _ name: String) { check(abs(a - b) <= tol, "\(name): \(a) ≠ \(b)") }

// 1. Замкнутый брус 2 × 3 (высота) × 1 на земле y = 0 → 6 м³.
let box: [P3] = [P3(x: 0, y: 0, z: 0), P3(x: 2, y: 0, z: 0), P3(x: 2, y: 0, z: 1), P3(x: 0, y: 0, z: 1),
                 P3(x: 0, y: 3, z: 0), P3(x: 2, y: 3, z: 0), P3(x: 2, y: 3, z: 1), P3(x: 0, y: 3, z: 1)]
let boxTris = [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4), (1, 2, 6), (1, 6, 5), (2, 3, 7), (2, 7, 6), (3, 0, 4), (3, 4, 7)]
near(MeshMeasure.volumeAbove(box, triangles: boxTris, ground: 0), 6, 1e-9, "closed box volume")

// 2. Открытая пирамида (куча) основание 4 × 4, вершина 2 м → 4·4·2/3.
let pyr: [P3] = [P3(x: -2, y: 0, z: -2), P3(x: 2, y: 0, z: -2), P3(x: 2, y: 0, z: 2), P3(x: -2, y: 0, z: 2), P3(x: 0, y: 2, z: 0)]
let pyrTris = [(0, 4, 1), (1, 4, 2), (2, 4, 3), (3, 4, 0)]
near(MeshMeasure.volumeAbove(pyr, triangles: pyrTris, ground: 0), 32.0 / 3, 1e-9, "open pyramid pile")
// Обратный порядок вершин треугольников — тот же объём.
near(MeshMeasure.volumeAbove(pyr, triangles: pyrTris.map { ($0.0, $0.2, $0.1) }, ground: 0), 32.0 / 3, 1e-9, "winding independent")

// 3. Конус радиус 3, высота 1,5 (мелкая сетка, земля вокруг) → π·9·1,5/3 ≈ 14,14; земля определяется сама.
var cone: [P3] = [], coneTris: [(Int, Int, Int)] = []
let n = 160
for j in 0...n { for i in 0...n {
    let x = -5 + 10 * Double(i) / Double(n), z = -5 + 10 * Double(j) / Double(n)
    cone.append(P3(x: x, y: 0.2 + max(0, 1.5 * (1 - (x * x + z * z).squareRoot() / 3)), z: z))
} }
for j in 0..<n { for i in 0..<n {
    let a = j * (n + 1) + i, b = a + 1, c = a + n + 2, d = a + n + 1
    coneTris += [(a, d, c), (a, c, b)]
} }
let g = MeshMeasure.groundLevel(cone)
near(g, 0.2, 1e-9, "ground level from border")
near(MeshMeasure.volumeAbove(cone, triangles: coneTris, ground: g), Double.pi * 9 * 1.5 / 3, 0.15, "cone pile volume")
// Только область радиусом 3,5 м вокруг кучи — тот же объём; область без кучи — ноль.
near(MeshMeasure.volumeAbove(cone, triangles: coneTris, ground: g, inside: { $0.length < 3.5 }), Double.pi * 9 * 1.5 / 3, 0.15, "region")
near(MeshMeasure.volumeAbove(cone, triangles: coneTris, ground: g, inside: { $0.x > 3.5 }), 0, 1e-9, "empty region")
check(MeshMeasure.trucks(14.14, body: 10) == 2 && MeshMeasure.trucks(0, body: 10) == 0, "trucks with 10 % slack")
near(MeshMeasure.surfaceArea(pyr, triangles: pyrTris), 4 * (0.5 * 4 * 8.0.squareRoot()), 1e-6, "pyramid lateral area: 4 грани × ½ · 4 · √8")

// 4. Куча по касанию: подошва находится сама. Параболоид R = 2,5, H = 1,6 → V = π·R²·H/2 ≈ 15,71 м³, основание π·R² ≈ 19,63 м².
func grid(_ size: Double, _ n: Int, _ y: (Double, Double) -> Double) -> ([P3], [(Int, Int, Int)]) {
    var v: [P3] = [], t: [(Int, Int, Int)] = []
    for j in 0...n { for i in 0...n {
        let x = -size / 2 + size * Double(i) / Double(n), z = -size / 2 + size * Double(j) / Double(n)
        v.append(P3(x: x, y: y(x, z), z: z))
    } }
    for j in 0..<n { for i in 0..<n {
        let a = j * (n + 1) + i, b = a + 1, c = a + n + 2, d = a + n + 1
        t += [(a, d, c), (a, c, b)]
    } }
    return (v, t)
}
func mound(_ x: Double, _ z: Double, cx: Double = 0, r: Double = 2.5, h: Double = 1.6) -> Double {
    let q = ((x - cx) * (x - cx) + z * z) / (r * r)
    return q < 1 ? h * (1 - q) : 0
}
let flatPile = grid(12, 240) { x, z in 0.2 + mound(x, z) }
let h1 = MeshMeasure.heap(flatPile.0, triangles: flatPile.1, seed: P2(x: 0.3, z: -0.2))!
near(h1.volume, Double.pi * 6.25 * 1.6 / 2, 15.71 * 0.04, "heap volume on flat ground")
near(h1.footprint, Double.pi * 6.25, 19.63 * 0.08, "heap footprint")
near(h1.height, 1.6, 0.08, "heap height")
check(h1.slopePct < 1, "flat ground slope \(h1.slopePct)")
// На участке с уклоном 8 % — тот же объём (основание — наклонная плоскость по подошве).
let slopedPile = grid(12, 240) { x, z in 0.2 + 0.08 * x + mound(x, z) }
let h2 = MeshMeasure.heap(slopedPile.0, triangles: slopedPile.1, seed: P2(x: -0.4, z: 0.3))!
near(h2.volume, Double.pi * 6.25 * 1.6 / 2, 15.71 * 0.05, "heap volume on 8 % slope")
near(h2.slopePct, 8, 1.5, "ground slope under heap")
// Две кучи рядом: считаем только ту, которой коснулись.
let twoPiles = grid(14, 280) { x, z in 0.1 + mound(x, z, cx: -3, r: 2.4, h: 1.6) + mound(x, z, cx: 3.2, r: 2.4, h: 1.0) }
let left = MeshMeasure.heap(twoPiles.0, triangles: twoPiles.1, seed: P2(x: -3, z: 0.2))!
near(left.volume, Double.pi * 5.76 * 1.6 / 2, 14.48 * 0.05, "left heap only")
let right = MeshMeasure.heap(twoPiles.0, triangles: twoPiles.1, seed: P2(x: 3.0, z: 0))!
near(right.volume, Double.pi * 5.76 * 1.0 / 2, 9.05 * 0.06, "right heap only")
// Конус из п. 3 касанием — π·9·1,5/3.
let h3 = MeshMeasure.heap(cone, triangles: coneTris, seed: P2(x: 0.5, z: 0.4))!
near(h3.volume, Double.pi * 9 * 1.5 / 3, 14.14 * 0.05, "cone heap by tap")
// Касание на склоне кучи, а не у вершины — та же куча.
let h4 = MeshMeasure.heap(flatPile.0, triangles: flatPile.1, seed: P2(x: -1.6, z: 1.1))!
near(h4.volume, h1.volume, 15.71 * 0.03, "tap on the heap side")
// Шум реального скана ±1,5 см и неровная земля — объём в пределах 5 %.
let noisy = grid(12, 240) { x, z in 0.2 + 0.015 * sin(x * 37.1 + z * 11.3) * cos(z * 23.7 - x * 5.1) + 0.03 * sin(x * 0.9) * cos(z * 1.3) + mound(x, z) }
let h5 = MeshMeasure.heap(noisy.0, triangles: noisy.1, seed: P2(x: 0.6, z: 0.9))!
near(h5.volume, Double.pi * 6.25 * 1.6 / 2, 15.71 * 0.05, "noisy scan heap")
// Яма (котлован) той же формы вниз — касание на дне, объём выемки и глубина.
let hole = grid(12, 240) { x, z in 0.2 - mound(x, z) }
let p1 = MeshMeasure.heapOrPit(hole.0, triangles: hole.1, seed: P2(x: 0.2, z: 0.1))!
check(p1.pit, "pit detected")
near(p1.heap.volume, Double.pi * 6.25 * 1.6 / 2, 15.71 * 0.04, "pit volume")
near(p1.heap.height, 1.6, 0.08, "pit depth")
near(p1.heap.toe[0].y, 0.2, 0.02, "pit rim back at real height")
// Куча — это куча, не яма.
check(MeshMeasure.heapOrPit(flatPile.0, triangles: flatPile.1, seed: P2(x: 0.3, z: -0.2))?.pit == false, "heap is not a pit")
// Ровная земля — ни кучи, ни ямы.
let plain = grid(8, 80) { x, z in 0.2 + 0.005 * sin(x * 9) }
check(MeshMeasure.heapOrPit(plain.0, triangles: plain.1, seed: P2(x: 0, z: 0)) == nil, "flat ground: nothing")
// Площадь стены по 4 углам в 3D: 4 × 2,5 = 10 м²; наклонный скат 5 × 3 под углом.
near(MeshMeasure.polygonArea([P3(x: 0, y: 0, z: 0), P3(x: 4, y: 0, z: 0), P3(x: 4, y: 2.5, z: 0), P3(x: 0, y: 2.5, z: 0)]), 10, 1e-9, "wall area by corners")
near(MeshMeasure.polygonArea([P3(x: 0, y: 3, z: 0), P3(x: 5, y: 3, z: 0), P3(x: 5, y: 5.4, z: 1.8), P3(x: 0, y: 5.4, z: 1.8)]), 15, 1e-9, "sloped roof plane area")

print("Mesh measure tests passed: \(passed)")
