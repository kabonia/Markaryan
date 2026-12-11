import Foundation

// «Живой рендер 360°» v2: точки съёмки в комнатах и снаружи, граф переходов, тур, склейка куба из граней ИИ.
// Run: sh Tests/run.sh

var passed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) { if !c() { fatalError("FAIL: \(name)") }; passed += 1 }

func segment(_ kind: PlanSegment.Kind, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> PlanSegment {
    PlanSegment(kind: kind, start: PlanPoint(x: x1, y: y1), end: PlanPoint(x: x2, y: y2), height: kind == .window ? 1.5 : 2.05)
}
func room(_ name: String, _ outline: [(Double, Double)], extra: [PlanSegment] = [], label: PlanPoint? = nil) -> WalkRoom {
    let points = outline.map { PlanPoint(x: $0.0, y: $0.1) }
    let walls = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % points.count], height: 2.7) }
    let plan = FloorPlan(name: name, source: .lidar, segments: walls + extra, objects: [], floorPolygon: points, ceilingHeight: 2.7, modelFilename: nil)
    let xs = points.map(\.x), ys = points.map(\.y)
    return WalkRoom(id: UUID(), name: name, plan: plan, label: label ?? PlanPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2))
}
func clearance(_ p: PlanPoint, _ plan: FloorPlan) -> Double {
    let o = plan.outline
    return o.indices.map { PlanMath.distance(p, toSegment: o[$0], o[($0 + 1) % o.count]) }.min() ?? 0
}

// MARK: Точки в комнатах

let small = WalkMap(rooms: [room("Спальня", [(0, 0), (4, 0), (4, 3), (0, 3)])])
let smallPoints = CapturePoints.rooms(map: small)
check(smallPoints.count == 1, "4 × 3 → 1 point: \(smallPoints.count)")
check(smallPoints[0].id == "r0-0" && smallPoints[0].room == 0 && !smallPoints[0].exterior, "room point id and room")
check(smallPoints[0].point.distance(to: PlanPoint(x: 2, y: 1.5)) < 0.3, "single point near the label: \(smallPoints[0].point)")

let hall = WalkMap(rooms: [room("Гостиная", [(0, 0), (9, 0), (9, 6), (0, 6)])])
let hallPoints = CapturePoints.rooms(map: hall)
check(hallPoints.count == 3, "9 × 6 → 3 points: \(hallPoints.count)")
for a in hallPoints.indices { for b in hallPoints.indices where b > a {
    check(hallPoints[a].point.distance(to: hallPoints[b].point) >= CapturePoints.spacing - 1e-9, "points at least 1.6 m apart")
} }

let corridor = WalkMap(rooms: [room("Коридор", [(0, 0), (1.4, 0), (1.4, 9), (0, 9)])])
let corridorPoints = CapturePoints.rooms(map: corridor)
check(corridorPoints.count >= 2, "1.4 × 9 corridor → at least 2 points: \(corridorPoints.count)")
check(corridorPoints.allSatisfy { clearance($0.point, corridor.rooms[0].plan) >= CapturePoints.wallClearance - 1e-9 }, "corridor points keep off the walls")
let ys = corridorPoints.map(\.y).sorted()
check(ys.first! < 3.5 && ys.last! > 5.5, "corridor points spread along it: \(ys)")

let lShape = room("Г‑образная", [(0, 0), (6, 0), (6, 3), (3, 3), (3, 6), (0, 6)])
let lMap = WalkMap(rooms: [lShape])
let lPoints = CapturePoints.rooms(map: lMap)
check(!lPoints.isEmpty, "L shape has points")
for p in lPoints {
    check(lShape.plan.contains(p.point), "L point inside: \(p.point)")
    check(clearance(p.point, lShape.plan) >= 0.45 - 1e-9, "L point clearance >= 0.45: \(clearance(p.point, lShape.plan))")
}
check(CapturePoints.rooms(map: lMap) == lPoints && CapturePoints.rooms(map: hall) == hallPoints, "points are deterministic")
check(hallPoints.map(\.id) == ["r0-0", "r0-1", "r0-2"], "ids r<room>-<j>: \(hallPoints.map(\.id))")

// Мебель: точка не встаёт в шкаф и рядом с ним.
var furnished = room("Кабинет", [(0, 0), (5, 0), (5, 4), (0, 4)]).plan
let proposalJSON = #"{"title":"t","furniture":[{"name":"Шкаф","kind":"storage","x":2.5,"y":2,"width":1.4,"depth":0.8,"rotation":0,"height":2.2}],"layoutVersion":2}"#
let proposal = try! JSONDecoder().decode(DesignProposal.self, from: Data(proposalJSON.utf8))
check(proposal.furniture.count == 1 && proposal.furniture[0].estimatedHeight > CapturePoints.tallFurniture, "wardrobe decoded")
furnished.proposals = [proposal]
let furnishedRoom = WalkRoom(id: UUID(), name: "Кабинет", plan: furnished, label: PlanPoint(x: 2.5, y: 2))
let furnishedPoints = CapturePoints.points(in: furnishedRoom)
check(!furnishedPoints.isEmpty, "furnished room has points")
for p in furnishedPoints {
    check(!proposal.furniture[0].covers(p, margin: CapturePoints.furnitureMargin), "point not in or next to the wardrobe: \(p)")
}

// Проём лестницы в полу (верхний этаж дома): над колодцем и у его края точек нет, ограждение держит как стена.
let well = [PlanPoint(x: 3.4, y: 0.9), PlanPoint(x: 5.6, y: 0.9), PlanPoint(x: 5.6, y: 2.3), PlanPoint(x: 3.4, y: 2.3)]
var upper = WalkMap(rooms: [room("Холл 2 этажа", [(0, 0), (6, 0), (6, 5), (0, 5)], label: PlanPoint(x: 4.5, y: 1.6))])
let rails = [(well[0], well[3]), (well[3], well[2]), (well[2], well[1])]
upper.addBlockers(rails)
let upperPoints = CapturePoints.rooms(map: upper, holes: [well])
check(!upperPoints.isEmpty, "hall with a stairwell has points")
for p in upperPoints {
    check(!PlanMath.contains(well, p.point), "point not over the stairwell: \(p.point)")
    let edge = CapturePoints.edges(of: well).map { PlanMath.distance(p.point, toSegment: $0.0, $0.1) }.min() ?? 0
    check(edge >= CapturePoints.wallClearance - 1e-9, "point keeps off the well edge and rails: \(edge)")
}
// Без проёма подпись над колодцем тянет точку к нему: проём её отодвигает (иначе проверка выше ничего бы не значила).
let plainPoints = CapturePoints.rooms(map: WalkMap(rooms: upper.rooms))
check(plainPoints.contains { p in
    PlanMath.contains(well, p.point) || CapturePoints.edges(of: well).contains { PlanMath.distance(p.point, toSegment: $0.0, $0.1) < CapturePoints.wallClearance }
}, "without the hole a point would stand at or over the well")

// MARK: Граф и тур

// Гостиная 4 × 3 (вход снизу) и спальня 4 × 3 за перегородкой, дверь между ними.
let living = room("Гостиная", [(0, 0), (4, 0), (4, 3), (0, 3)], extra: [segment(.door, 4, 1.1, 4, 1.9), segment(.door, 1, 3, 1.8, 3), segment(.window, 1, 0, 3, 0)])
let bedroom = room("Спальня", [(4.1, 0), (8.1, 0), (8.1, 3), (4.1, 3)], extra: [segment(.door, 4.1, 1.1, 4.1, 1.9), segment(.window, 5, 0, 7, 0)])
let flat = WalkMap(rooms: [living, bedroom])
let flatPoints = CapturePoints.rooms(map: flat)
check(flatPoints.count == 2, "two rooms, a point each: \(flatPoints.count)")
let flatGraph = CapturePoints.graph(map: flat, points: flatPoints)
check(flatGraph.edges.count == flatPoints.count, "edges per point")
check(flatGraph.edges[0].contains(1) && flatGraph.edges[1].contains(0), "rooms are connected through the door")
for (i, list) in flatGraph.edges.enumerated() { for j in list { check(flatGraph.edges[j].contains(i), "edges are symmetric") } }
check(CapturePoints.tour(map: flat, graph: flatGraph) == [0, 1], "tour follows the walk order")
// Вперёд — к соседу; спиной к нему — никого.
let toBedroom = atan2(flatPoints[1].y - flatPoints[0].y, flatPoints[1].x - flatPoints[0].x)
check(CapturePoints.next(from: 0, yaw: toBedroom, graph: flatGraph) == 1, "next picks the forward neighbour")
check(CapturePoints.next(from: 0, yaw: toBedroom + .pi, graph: flatGraph) == nil, "nothing behind")
check(CapturePoints.next(from: 0, yaw: toBedroom + 0.5, graph: flatGraph) == 1, "within the cone")
check(CapturePoints.nearest(PlanPoint(x: 7, y: 1), graph: flatGraph) == 1, "nearest point")

// Длинная гостиная: точки одной комнаты видят друг друга — связаны.
let hallGraph = CapturePoints.graph(map: hall, points: hallPoints)
check(hallGraph.edges.allSatisfy { $0.count == 2 }, "open room: every point sees the others")
let hallTour = CapturePoints.tour(map: hall, graph: hallGraph)
check(Set(hallTour) == Set(hallPoints.indices) && hallTour.count == hallPoints.count, "tour visits every point once")

// Г‑образная с точками в обоих крыльях: за углом — не сосед.
let wide = room("Студия", [(0, 0), (12, 0), (12, 3), (3, 3), (3, 12), (0, 12)])
let wideMap = WalkMap(rooms: [wide])
let widePoints = CapturePoints.rooms(map: wideMap)
let wideGraph = CapturePoints.graph(map: wideMap, points: widePoints)
for (i, list) in wideGraph.edges.enumerated() {
    for j in list { check(wideMap.clearPath(widePoints[i].point, widePoints[j].point), "neighbours see each other") }
}

// MARK: Снаружи

if let site = WalkSite(map: flat) {
    let outside = CapturePoints.exterior(map: flat, site: site)
    let ring = outside.filter { !["xL", "xR"].contains($0.id) }
    check(ring.count >= 6 && ring.count <= 7, "6–7 ring points around the house: \(ring.count)")
    check(ring.enumerated().allSatisfy { $0.element.id == "x\($0.offset)" && $0.element.exterior && $0.element.room == nil }, "ring ids x<j> (already rendered points keep their ids)")
    check(outside.count >= ring.count + 1 && outside.count <= ring.count + 2, "side points xL/xR beside the house: \(outside.count - ring.count)")
    for p in outside {
        check(flat.room(at: p.point) == nil && site.contains(p.point), "exterior point on the plot, not in a room")
    }
    let all = flatPoints + outside
    let g = CapturePoints.graph(map: flat, points: all)
    let ext = all.indices.filter { all[$0].exterior }
    check(ext.allSatisfy { g.edges[$0].filter { all[$0].exterior }.count >= 3 }, "street: 3+ neighbours from every point")
    check(g.edges[0].contains { all[$0].exterior }, "entrance links the living room to the street")
    let t = CapturePoints.tour(map: flat, graph: g)
    check(t.count == all.count && Set(t).count == all.count, "tour covers inside and outside")
    check(!all[t[0]].exterior && all[t.last!].exterior, "tour goes from inside to outside")
} else {
    check(false, "site for the flat")
}

// MARK: Склейка куба

/// Окружение: плавный цвет по направлению (0…255, без обрезки даже ×1,25).
func environment(_ d: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(110 + 55 * d.x + 12 * d.y * d.z, 110 + 55 * d.y, 110 + 55 * d.z - 10 * d.x * d.y)
}
func render(face: Int, fov: Double, size: Int, scale: Double = 1) -> RGBAImage {
    var pixels = [UInt8](repeating: 255, count: size * size * 4)
    for j in 0..<size {
        for i in 0..<size {
            let d = CubeStitch.direction(face: face, u: (Double(i) + 0.5) / Double(size), v: (Double(j) + 0.5) / Double(size), fov: fov)
            let c = environment(d) * scale
            let o = (j * size + i) * 4
            pixels[o] = CubeStitch.clamp8(c.x); pixels[o + 1] = CubeStitch.clamp8(c.y); pixels[o + 2] = CubeStitch.clamp8(c.z)
        }
    }
    return RGBAImage(width: size, height: size, pixels: pixels)
}
var rng = SystemRandomNumberGenerator()
func randomDirection() -> SIMD3<Double> {
    while true {
        let d = SIMD3(Double.random(in: -1...1, using: &rng), Double.random(in: -1...1, using: &rng), Double.random(in: -1...1, using: &rng))
        let l = (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot()
        if l > 0.1 && l <= 1 { return d / l }
    }
}
func maxError(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { max(abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z)) }

// Оси: правая = вперёд × верх, центр грани — вперёд, верх кадра — «верх».
for f in 0..<6 {
    let b = CubeStitch.basis(f)
    let r = CubeStitch.cross(b.forward, b.up)
    check(maxError(r, b.right) < 1e-12, "right = forward × up")
    check(maxError(CubeStitch.direction(face: f, u: 0.5, v: 0.5, fov: 100), b.forward) < 1e-12, "face centre looks forward")
    check(CubeStitch.dot(CubeStitch.direction(face: f, u: 0.5, v: 0, fov: 90), b.up) > 0.7, "top of the image is up")
    check(CubeStitch.dot(CubeStitch.direction(face: f, u: 1, v: 0.5, fov: 90), b.right) > 0.7, "right of the image is right")
    check(CubeStitch.face(of: b.forward) == f, "face of its own forward")
}

let aiFaces = (0..<6).map { render(face: $0, fov: 100, size: 192) }
let gains = CubeStitch.gains(aiFaces, fov: 100)
check(gains.allSatisfy { maxError($0, SIMD3(1, 1, 1)) < 0.01 }, "equal faces need no gain: \(gains)")
let cube = CubeStitch.stitch(aiFaces, fov: 100, size: 160)
check(cube.count == 6 && cube.allSatisfy { $0.width == 160 && $0.height == 160 }, "six 90° faces")
var worst = 0.0
for _ in 0..<200 {
    let d = randomDirection()
    worst = max(worst, maxError(CubeStitch.sample(cube, d), environment(d)))
}
check(worst <= 3, "stitched cube matches the environment within 3/255: \(worst)")

// Панорама и обратно.
let pano = CubeStitch.equirect(cube, width: 640)
check(pano.width == 640 && pano.height == 320, "equirect is 2:1")
var panoWorst = 0.0
for _ in 0..<200 {
    let d = randomDirection()
    let uv = CubeStitch.equirectUV(d)
    check(maxError(CubeStitch.equirectDirection(u: uv.u, v: uv.v), d) < 1e-9, "equirect uv round trip")
    // У полюсов панорама сжимает много направлений в строку — проверяем без самых полюсов.
    if abs(d.y) < 0.97 { panoWorst = max(panoWorst, maxError(CubeStitch.sampleEquirect(pano, d), environment(d))) }
}
check(panoWorst <= 4, "equirect matches the environment: \(panoWorst)")
let back = CubeStitch.faces(fromEquirect: pano, size: 96)
var backWorst = 0.0
for _ in 0..<200 {
    let d = randomDirection()
    if abs(d.y) < 0.97 { backWorst = max(backWorst, maxError(CubeStitch.sample(back, d), environment(d))) }
}
check(backWorst <= 5, "equirect → cube round trip: \(backWorst)")

// Грань ИИ светлее на 25 % — яркость выравнивается, шва нет.
var bright = aiFaces
bright[0] = render(face: 0, fov: 100, size: 192, scale: 1.25)
let brightGains = CubeStitch.gains(bright, fov: 100)
check(brightGains[0].x < brightGains[2].x * 0.85, "bright face gets a smaller gain: \(brightGains[0]) vs \(brightGains[2])")
let even = CubeStitch.stitch(bright, fov: 100, size: 160)
var seam = 0.0
for n in [2, 3, 4, 5] {
    // Середина общего ребра грани +X и соседней, по полградуса в обе стороны.
    let a = CubeStitch.basis(0).forward, b = CubeStitch.basis(n).forward
    let edge = CubeStitch.normalized(a + b)
    let side = CubeStitch.normalized(a - b) * 0.004
    for t in stride(from: -0.3, through: 0.3, by: 0.15) {
        let along = CubeStitch.normalized(CubeStitch.cross(a, b)) * t
        let p = CubeStitch.normalized(edge + along + side), q = CubeStitch.normalized(edge + along - side)
        seam = max(seam, maxError(CubeStitch.sample(even, p), CubeStitch.sample(even, q)))
    }
}
check(seam < 2, "seam after equalising < 2/255: \(seam)")

// Карта расстояний граней → панорама: ближайший пиксель, без смешивания.
let depthFaces: [[Float]] = (0..<6).map { f in [Float](repeating: Float(f + 1), count: 16 * 16) }
let depthPano = CubeStitch.equirectNearest(depthFaces, faceSize: 16, fov: 100, width: 64)
check(depthPano.count == 64 * 32, "depth pano size")
check(Set(depthPano).isSubset(of: Set((1...6).map { Float($0) })), "depth values are copied, not blended")
let downIndex = (31) * 64 + 10
check(depthPano[downIndex] == 4, "bottom row comes from the −Y face")

// Глубина эскиза — половинного размера, тексель i = пиксель 2i полного кадра (центр (i + 0,25)/N): берётся
// тексель, чей центр ближе всего к направлению, — без сдвига на четверть текселя.
let columnFaces: [[Float]] = (0..<6).map { _ in (0..<(16 * 16)).map { Float($0 % 16) } }
let shiftedPano = CubeStitch.equirectNearest(columnFaces, faceSize: 16, fov: 100, width: 64, sampleOffset: 0.25)
var nearestOK = true
for j in 0..<32 {
    for i in 0..<64 {
        let d = CubeStitch.equirectDirection(u: (Double(i) + 0.5) / 64, v: (Double(j) + 0.5) / 32)
        guard let p = CubeStitch.project(d, face: CubeStitch.face(of: d), fov: 100) else { continue }
        let best = (0..<16).min { abs(p.u - (Double($0) + 0.25) / 16) < abs(p.u - (Double($1) + 0.25) / 16) }!
        if shiftedPano[j * 64 + i] != Float(best) { nearestOK = false }
    }
}
check(nearestOK, "depth texel whose centre (i + 0.25)/N is nearest")
check(CubeStitch.equirectNearest(columnFaces, faceSize: 16, fov: 100, width: 64) == CubeStitch.equirectNearest(columnFaces, faceSize: 16, fov: 100, width: 64, sampleOffset: 0.5),
      "default offset is the texel centre")

print("Capture tests passed: \(passed)")
