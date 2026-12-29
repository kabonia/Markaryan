import Foundation

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ tol: Double, _ name: String) { check(abs(a - b) <= tol, "\(name): \(a) ≠ \(b)") }
typealias V = HouseOutline.V

// Дом 10 × 8 м, стены 3 м, земля на −1,4. Каждая длинная стена снята двумя кусками.
let ground: Float = -1.4
func wall(_ x: Float, _ z: Float, _ along: V, _ width: Float, kind: HouseOutline.Kind = .wall, bottom: Float = -1.1, top: Float = 1.6) -> HouseOutline.Plane {
    HouseOutline.Plane(kind: kind, center: V(x, 0, z), along: along, width: width, bottom: bottom, top: top)
}
let ex = V(1, 0, 0), ez = V(0, 0, 1)
var planes = [wall(-2.6, 4, ex, 4.8), wall(2.4, 4.05, ex, 5.2), wall(0, -4, ex, 10), wall(5, 0, ez, 8), wall(-5, 0, ez, 8)]
planes.append(wall(1, 4, ex, 1.4, kind: .window, bottom: -0.4, top: 1))
planes.append(wall(30, 4, ex, 12))                                 // соседний дом
planes.append(wall(0, 9, ex, 14, bottom: -1.4, top: 0.1))          // низкий забор
planes.append(wall(20, 20, ex, 1.2, kind: .window))                // окно не на нашей стене
let outline = HouseOutline(planes: planes, ground: ground, center: V(0, 0, 0))
check(outline.walls.count == 4, "two halves of a wall are one, fence and neighbour are out: \(outline.walls.count)")
check(outline.openings.count == 1, "only the window on our wall")
check(outline.walls.allSatisfy { $0.bottom == ground }, "walls go down to the ground")
check(outline.lines.count == 5 * 4, "a contour for every wall and window")
let draft = outline.draft(ground: ground)!
near(draft.length, 10.1, 0.15, "length"); near(draft.width, 8.1, 0.15, "width"); near(draft.eave, 3, 0.05, "eave")
check(HouseOutline(planes: [wall(0, 4, ex, 10)], ground: ground, center: nil).draft(ground: ground) == nil, "one wall says nothing about the size")
check(HouseOutline(planes: [wall(0, 4, ex, 10), wall(0, -4, ex, 9)], ground: ground, center: nil).draft(ground: ground) != nil, "two opposite walls are enough")
check(HouseOutline().isEmpty, "empty at the start")

// Ступенька фасада 60 см — две стены, а не одна.
check(HouseOutline.merged([wall(-2, 4, ex, 4), wall(2, 4.6, ex, 4)]).count == 2, "a step in the wall stays")
// Окно от двери далеко: стены с проездом 2 м не склеиваются.
check(HouseOutline.merged([wall(-4, 4, ex, 4), wall(4, 4, ex, 2)]).count == 2, "a passage splits walls")

// Плоскость ARKit: точки границы и нормаль.
let ring = [V(-3, -1, 2), V(3, -1, 2), V(3, 2, 2), V(-3, 2, 2)]
let plane = HouseOutline.Plane(kind: .wall, boundary: ring, normal: V(0, 0, 1))!
near(Double(plane.width), 6, 1e-4, "plane width"); near(Double(plane.top), 2, 1e-4, "plane top")
check(HouseOutline.Plane(kind: .wall, boundary: ring, normal: V(0, 1, 0)) == nil, "floor is not a wall")

// Скаты: южный 35° из кусочков с шумом, плюс листва (нормали куда попало).
var patches: [HouseOutline.Patch] = []
let a = Float(35) * .pi / 180, n = V(0, cos(a), sin(a))
var seed: UInt64 = 7
func random() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
for i in 0..<200 {
    let x = -5 + 10 * Float(i % 20) / 19, t = 4 * Float(i / 20) / 9
    patches.append(.init(point: V(x, 3 + sin(a) * (4 - t) + (random() - 0.5) * 0.04, cos(a) * t), normal: HouseOutline.unit(n + V(random() - 0.5, 0, random() - 0.5) * 0.12)))
}
for _ in 0..<10 { patches.append(.init(point: V(random() * 5, 3, random() * 5), normal: HouseOutline.unit(V(random() - 0.5, 0.7, random() - 0.5)))) }
let slopes = HouseOutline.slopes(patches, ground: ground)
check(slopes.count == 1, "one slope: \(slopes.count)")
let c = slopes[0].corners
near(Double((c[1].x - c[0].x).magnitude), 10, 0.6, "slope length along the eave")
check(c[2].y > c[1].y + 1.5, "slope goes up")
check(HouseOutline.slopes(Array(patches.prefix(10)), ground: ground).isEmpty, "ten pieces are not a roof yet")
check(HouseOutline.slopes(patches, ground: 5).isEmpty, "low slope is not a roof")

print("House outline tests passed: \(passed)")
