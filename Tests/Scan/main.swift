import Foundation

// Скан → точный план: углы ровно 90°, стены сходятся в углах, колонны и пилоны (PlanCleanup, ColumnFinder). Run: sh Tests/run.sh
var failures = 0
var passed = 0
func check(_ ok: Bool, _ message: String) {
    if ok { passed += 1 } else { failures += 1; print("FAIL:", message) }
}
func near(_ a: Double, _ b: Double, _ tolerance: Double, _ message: String) { check(abs(a - b) <= tolerance, "\(message): \(a) ≠ \(b)") }

func pt(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }
func wall(_ a: PlanPoint, _ b: PlanPoint) -> PlanSegment { PlanSegment(kind: .wall, start: a, end: b, height: 2.7) }
/// Стены по контуру, как в скане: каждая — отдельный кусок.
func walls(_ outline: [PlanPoint]) -> [PlanSegment] { outline.indices.map { wall(outline[$0], outline[($0 + 1) % outline.count]) } }
func room(_ outline: [PlanPoint], _ segments: [PlanSegment], objects: [PlanObject] = []) -> FloorPlan {
    FloorPlan(name: "Тест", source: .lidar, segments: segments, objects: objects, floorPolygon: outline, ceilingHeight: 2.7, modelFilename: nil)
}
func unit(_ p: PlanPoint) -> PlanPoint { p * (1 / p.length) }
func rotated(_ p: PlanPoint, degrees: Double) -> PlanPoint {
    let a = degrees * Double.pi / 180
    return PlanPoint(x: p.x * cos(a) - p.y * sin(a), y: p.x * sin(a) + p.y * cos(a))
}
func intersect(_ p: PlanPoint, _ d: PlanPoint, _ q: PlanPoint, _ e: PlanPoint) -> PlanPoint { p + d * ((q - p).cross(e) / d.cross(e)) }
func distanceToLine(_ p: PlanPoint, _ a: PlanPoint, _ b: PlanPoint) -> Double { abs((b - a).cross(p - a)) / (b - a).length }
/// Косинус угла между соседними сторонами в вершине k (0 — ровно 90°).
func cornerCos(_ polygon: [PlanPoint], _ k: Int) -> Double {
    let n = polygon.count
    let a = polygon[k] - polygon[(k + n - 1) % n], b = polygon[(k + 1) % n] - polygon[k]
    return a.dot(b) / (a.length * b.length)
}
/// Те же точки (с точностью до 1e-9 м).
func same(_ a: [PlanPoint], _ b: [PlanPoint]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0.distance(to: $1) < 1e-9 } }

// MARK: - PlanCleanup

// 1. Комната 4 × 3: углы кривые на 1,5°, стены не доходят до углов 4 см, дверь на верхней стене, шкаф у неё.
let corners = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
let tilts = [0.75, -0.75, 0.75, -0.75]
var lines: [(point: PlanPoint, dir: PlanPoint)] = []
for i in 0..<4 {
    let a = corners[i], b = corners[(i + 1) % 4]
    lines.append(((a + b) * 0.5, rotated(unit(b - a), degrees: tilts[i])))
}
var skewed: [PlanPoint] = []
for i in 0..<4 {
    let previous = lines[(i + 3) % 4], line = lines[i]
    skewed.append(intersect(previous.point, previous.dir, line.point, line.dir))
}
var scanWalls: [PlanSegment] = []
for i in 0..<4 {
    let a = skewed[i], b = skewed[(i + 1) % 4], d = unit(b - a)
    scanWalls.append(wall(a + d * 0.04, b - d * 0.04))
}
let top = lines[0]
var door = PlanSegment(kind: .door, start: top.point - top.dir * 1.0, end: top.point - top.dir * 0.2, height: 2.05)
door.elevation = 0
let inward = PlanPoint(x: -top.dir.y, y: top.dir.x)
let wardrobe = PlanObject(name: "Шкаф", center: top.point + top.dir * 1.0 + inward * 0.35, width: 1.0, depth: 0.6,
                          rotation: atan2(top.dir.y, top.dir.x), height: 2.0)
let skewedPlan = room(skewed, scanWalls + [door], objects: [wardrobe])
let (square, squareReport) = PlanCleanup.clean(skewedPlan)
let o = square.floorPolygon
check(o.count == 4, "rectangle: 4 corners, got \(o.count)")
if o.count == 4 {
    for k in 0..<4 { check(abs(cornerCos(o, k)) < 1e-12, "rectangle: corner \(k) is exactly 90° (cos \(cornerCos(o, k)))") }
    near(o[0].distance(to: o[1]), 4, 0.001, "rectangle: top side")
    near(o[1].distance(to: o[2]), 3, 0.001, "rectangle: right side")
    near(o[2].distance(to: o[3]), o[0].distance(to: o[1]), 1e-9, "rectangle: opposite sides equal")
    near(o[3].distance(to: o[0]), o[1].distance(to: o[2]), 1e-9, "rectangle: opposite sides equal (2)")
    near(square.area, 12, 0.005, "rectangle: area")
    // Стены точно в углах: в каждом углу — концы двух стен.
    let cleanWalls = square.walls
    check(cleanWalls.count == 4, "rectangle: four walls, got \(cleanWalls.count)")
    for k in 0..<4 {
        let ends = cleanWalls.flatMap { [$0.start, $0.end] }.filter { $0.distance(to: o[k]) < 1e-9 }.count
        check(ends == 2, "rectangle: two walls meet exactly in corner \(k), got \(ends)")
    }
    // Дверь — на линии верхней стены, длина та же.
    if let movedDoor = square.segments.first(where: { $0.kind == .door }) {
        check(distanceToLine(movedDoor.start, o[0], o[1]) < 1e-9 && distanceToLine(movedDoor.end, o[0], o[1]) < 1e-9, "rectangle: door on the wall line")
        near(movedDoor.length, 0.8, 1e-9, "rectangle: door keeps its length")
        near(movedDoor.elevation ?? -1, 0, 1e-12, "rectangle: door keeps its elevation")
        near((movedDoor.start + movedDoor.end).x * 0.5, ((door.start + door.end) * 0.5).x, 0.003, "rectangle: door keeps its place")
    } else {
        check(false, "rectangle: door kept")
    }
    // Шкаф уехал вместе со стеной: от стены — столько же, сколько было.
    let before = distanceToLine(wardrobe.center, skewed[0], skewed[1])
    let after = distanceToLine(square.objects[0].center, o[0], o[1])
    near(after, before, 0.002, "rectangle: wardrobe keeps its distance to the wall")
}
check(squareReport.squaredCorners == 4, "rectangle: 4 squared corners, got \(squareReport.squaredCorners)")
check(squareReport.joinedCorners == 4, "rectangle: 4 joined corners, got \(squareReport.joinedCorners)")
check(squareReport.removedJitter == 0 && squareReport.columnsFromWalls == 0, "rectangle: nothing else changed")
check(squareReport.maxShift > 0.005 && squareReport.maxShift < 0.12, "rectangle: max shift \(squareReport.maxShift)")
check(squareReport.rawOutline == skewed, "rectangle: raw outline kept")
check(square.placement == skewedPlan.placement && square.ceilingHeight == skewedPlan.ceilingHeight, "rectangle: placement and height untouched")
// Повторная чистка ничего не меняет.
let (again, againReport) = PlanCleanup.clean(square)
check(againReport.isEmpty && same(again.floorPolygon, square.floorPolygon), "clean plan stays the same: \(againReport)")

// 2. Настоящая косая стена (15°) остаётся, остальные углы — прямые.
let slant = [pt(0, 0), pt(4, 0.03), pt(4 + 3 * tan(15 * Double.pi / 180), 3), pt(0.04, 3)]
let (slanted, slantReport) = PlanCleanup.clean(room(slant, walls(slant)))
let s = slanted.floorPolygon
check(s.count == 4, "15° wall: 4 corners, got \(s.count)")
if s.count == 4 {
    let before = slant[2] - slant[1], after = s[2] - s[1]
    check(abs(unit(before).cross(unit(after))) < 1e-9, "15° wall keeps its direction")
    let vertical = rotated(unit(s[0] - s[3]), degrees: 0)
    let tilt = acos(abs(unit(after).dot(vertical))) * 180 / Double.pi
    near(tilt, 15, 0.6, "15° wall is still 15° off the room axes")
    check(abs(cornerCos(s, 0)) < 1e-12 && abs(cornerCos(s, 3)) < 1e-12, "15° room: the other corners are exactly 90°")
}
check(slantReport.squaredCorners == 2, "15° room: two squared corners, got \(slantReport.squaredCorners)")

// 3. Г‑образная комната: вырез 1 × 1 м остаётся (дребезг ±2 см).
let lShape = [pt(0.01, -0.01), pt(5.02, 0.01), pt(4.99, 3.02), pt(4.01, 2.99), pt(3.98, 4.01), pt(-0.01, 3.99)]
let (lRoom, lReport) = PlanCleanup.clean(room(lShape, walls(lShape)))
let l = lRoom.floorPolygon
check(l.count == 6, "L-room: 6 corners, got \(l.count)")
if l.count == 6 {
    for k in 0..<6 { check(abs(cornerCos(l, k)) < 1e-12, "L-room: corner \(k) exactly 90°") }
    near(l[2].distance(to: l[3]), 1, 0.05, "L-room: notch width")
    near(l[3].distance(to: l[4]), 1, 0.05, "L-room: notch depth")
}
check(lReport.columnsFromWalls == 0 && lRoom.columns.isEmpty, "L-room: the notch is not a pilaster")
near(lRoom.area, 19, 0.15, "L-room: area")

// 4. Уступ 40 × 20 см на стене → пилон, контур прямой, площадь пола без пилона не меняется.
let notched = [pt(0, 0), pt(1.8, 0), pt(1.8, 0.2), pt(2.2, 0.2), pt(2.2, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
var notchWindow = PlanSegment(kind: .window, start: pt(0.4, 0), end: pt(1.2, 0), height: 1.4)
notchWindow.elevation = 0.85
let notchPlan = room(notched, walls(notched) + [notchWindow])
let (pilastered, pilasterReport) = PlanCleanup.clean(notchPlan)
check(pilastered.columns.count == 1, "notch: one pilaster, got \(pilastered.columns.count)")
if let column = pilastered.columns.first {
    check(column.attached && column.shape == .box && column.source == .scan && !column.needsCheck, "notch: attached box from the scan")
    near(column.width, 0.40, 1e-9, "notch: pilaster width")
    near(column.depth, 0.20, 1e-9, "notch: pilaster depth")
    near(column.center.x, 2.0, 1e-9, "notch: pilaster x")
    near(column.center.y, 0.1, 1e-9, "notch: pilaster y")
    // Задняя сторона (−y колонны) — на линии стены, +y — в комнату.
    near(column.rect.axisY.y, 1, 1e-9, "notch: +y points into the room")
    near(column.rect.corners[0].y, 0, 1e-9, "notch: back side on the wall line")
}
check(same(pilastered.floorPolygon, [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]), "notch: straight outline \(pilastered.floorPolygon)")
near(pilastered.netFloorArea, notchPlan.netFloorArea, 0.001, "notch: net floor area unchanged")
check(pilasterReport.columnsFromWalls == 1 && pilasterReport.squaredCorners == 0, "notch: report")
let topWalls = pilastered.walls.filter { abs($0.start.y) < 1e-9 && abs($0.end.y) < 1e-9 }
check(pilastered.walls.count == 4 && topWalls.count == 1, "notch: notch walls removed, wall joined behind the pilaster (\(pilastered.walls.count) walls)")
if let joined = topWalls.first { near(joined.length, 4, 1e-9, "notch: joined wall spans the whole side") }
check(pilastered.windows.count == 1 && same([pilastered.windows[0].start, pilastered.windows[0].end], [notchWindow.start, notchWindow.end]), "notch: window kept")

// 4b. Пилон на левой стене, контур против часовой, дребезг ±1 см.
let leftOutline = [pt(0, 0), pt(0, 1.3), pt(0.25, 1.3), pt(0.25, 1.81), pt(-0.01, 1.8), pt(0.01, 3), pt(4, 3.01), pt(4, 0)]
check(PlanMath.signedArea2(leftOutline) < 0, "left notch: outline goes counter-clockwise")
let (leftPilaster, _) = PlanCleanup.clean(room(leftOutline, walls(leftOutline)))
check(leftPilaster.columns.count == 1, "left notch: one pilaster, got \(leftPilaster.columns.count)")
if let column = leftPilaster.columns.first {
    near(column.width, 0.5, 0.02, "left notch: width along the wall")
    near(column.depth, 0.25, 0.02, "left notch: depth")
    near(column.rect.axisY.x, 1, 0.001, "left notch: +y points into the room")
    near(column.rect.corners[0].x, 0, 0.02, "left notch: back side on the wall")
    check(column.attached, "left notch: attached")
}
check(leftPilaster.floorPolygon.count == 4, "left notch: straight outline, got \(leftPilaster.floorPolygon.count) corners")

// 5. Ниша НАРУЖУ (40 × 20) — остаётся в контуре, это не пилон.
let niche = [pt(0, 0), pt(1.8, 0), pt(1.8, -0.2), pt(2.2, -0.2), pt(2.2, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
let (nicheRoom, nicheReport) = PlanCleanup.clean(room(niche, walls(niche)))
check(same(nicheRoom.floorPolygon, niche) && nicheRoom.columns.isEmpty && nicheReport.columnsFromWalls == 0, "niche outward stays in the outline: \(nicheRoom.floorPolygon)")
check(nicheRoom.walls.count == 8, "niche: walls kept")

// 5b. Уступ с дверью вплотную — не пилон.
var notchDoor = PlanSegment(kind: .door, start: pt(2.2, 0), end: pt(3.0, 0), height: 2.05)
notchDoor.elevation = 0
let (doorNotch, _) = PlanCleanup.clean(room(notched, walls(notched) + [notchDoor]))
check(doorNotch.columns.isEmpty && doorNotch.floorPolygon.count == 8, "notch touching a door stays")

// 6. Четыре куска стен вокруг коробки 0,4 × 0,4 посреди комнаты → одна колонна, куски убраны.
let box = [pt(0, 0), pt(5, 0), pt(5, 4), pt(0, 4)]
let pieces = [wall(pt(2.28, 1.80), pt(2.71, 1.80)), wall(pt(2.70, 1.79), pt(2.70, 2.22)),
              wall(pt(2.72, 2.20), pt(2.31, 2.20)), wall(pt(2.30, 2.21), pt(2.30, 1.78))]
let (pillarRoom, pillarReport) = PlanCleanup.clean(room(box, walls(box) + pieces))
check(pillarRoom.columns.count == 1 && pillarReport.columnsFromWalls == 1, "pieces: one column, got \(pillarRoom.columns.count)")
if let column = pillarRoom.columns.first {
    near(column.width, 0.40, 0.01, "pieces: width")
    near(column.depth, 0.40, 0.01, "pieces: depth")
    near(column.center.x, 2.5, 0.01, "pieces: x")
    near(column.center.y, 2.0, 0.01, "pieces: y")
    check(!column.attached && !column.needsCheck && column.source == .scan && column.shape == .box, "pieces: free-standing, all faces seen")
}
check(pillarRoom.walls.count == 4, "pieces: removed from the walls, \(pillarRoom.walls.count) left")

// 6b. Видны две грани (угол колонны) — колонна с «?».
let (cornerRoom, _) = PlanCleanup.clean(room(box, walls(box) + [wall(pt(2.3, 1.8), pt(2.7, 1.8)), wall(pt(2.3, 1.8), pt(2.3, 2.2))]))
check(cornerRoom.columns.count == 1 && (cornerRoom.columns.first?.needsCheck ?? false), "two faces: column to check")
if let column = cornerRoom.columns.first { near(column.width, 0.4, 0.01, "two faces: width"); near(column.depth, 0.4, 0.01, "two faces: depth") }

// 6c. Одна грань — глубина как ширина, тело — дальше от середины комнаты.
let (faceRoom, _) = PlanCleanup.clean(room(box, walls(box) + [wall(pt(3.3, 1.0), pt(3.7, 1.0))]))
check(faceRoom.columns.count == 1 && (faceRoom.columns.first?.needsCheck ?? false), "one face: column to check")
if let column = faceRoom.columns.first {
    near(column.depth, 0.4, 1e-9, "one face: depth = width")
    near(column.center.y, 0.8, 1e-9, "one face: body away from the middle of the room")
}

// 7. Перегородка 3 м посреди комнаты остаётся стеной.
let partition = wall(pt(1.0, 2.0), pt(4.0, 2.0))
let (partitionRoom, partitionReport) = PlanCleanup.clean(room(box, walls(box) + [partition]))
check(partitionRoom.columns.isEmpty && partitionReport.columnsFromWalls == 0 && partitionRoom.walls.count == 5, "3 m partition stays a wall")

// 8. Сломанный контур (самопересечение) — план не трогаем, отчёт пустой, исходный контур в отчёте.
let bowTie = [pt(0, 0), pt(4, 0), pt(0, 3), pt(4, 3)]
let brokenPlan = room(bowTie, walls(bowTie) + pieces)
let (broken, brokenReport) = PlanCleanup.clean(brokenPlan)
check(same(broken.floorPolygon, bowTie) && broken.segments.count == brokenPlan.segments.count && broken.columns.isEmpty, "broken input returns the original plan")
check(brokenReport.isEmpty && brokenReport.maxShift == 0 && brokenReport.rawOutline == bowTie, "broken input: empty report with the raw outline")

// 9. Дребезг: точка в 1 см от угла и излом посреди стены — убраны.
let jittery = [pt(0, 0), pt(2, 0.01), pt(4, 0), pt(4.01, 0.005), pt(4, 3), pt(0, 3)]
let (smooth, smoothReport) = PlanCleanup.clean(room(jittery, walls(jittery)))
check(smoothReport.removedJitter == 2 && smooth.floorPolygon.count == 4, "jitter removed: \(smoothReport.removedJitter), corners \(smooth.floorPolygon.count)")

// 10. Без контура пола — только колонны из кусков стен.
var noFloor = room(box, walls(box) + pieces)
noFloor.floorPolygon = []
let (noFloorClean, noFloorReport) = PlanCleanup.clean(noFloor)
check(noFloorClean.columns.count == 1 && noFloorReport.columnsFromWalls == 1 && noFloorReport.rawOutline.isEmpty, "no floor outline: column from pieces")

// MARK: - ColumnFinder

// Точки сетки: вертикальная стена и пол — нужны только стены; нормаль — по нормалям ARKit; положение куска учтено.
var anchor = LidarMesher.identity
anchor[12] = 1
anchor[14] = 2
let quad = LidarChunk(vertices: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0),
                                 SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 1)],
                      normals: [SIMD3<Float>](repeating: SIMD3(0, 0, -1), count: 4) + [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: 4),
                      faces: [0, 1, 2, 1, 3, 2, 4, 6, 5, 5, 6, 7], transform: anchor)
let surface = ColumnFinder.surfacePoints([quad])
check(surface.count == 2, "surface points: only the wall, got \(surface.count)")
check(surface.allSatisfy { abs($0.z - 2) < 1e-5 && $0.x > 1 && $0.x < 2 && abs($0.nz + 1) < 1e-5 && abs($0.nx) < 1e-5 }, "surface points: world positions, ARKit normal side")
let bare = LidarChunk(vertices: Array(quad.vertices.prefix(4)), faces: [0, 1, 2, 1, 3, 2], transform: LidarMesher.identity)
check(ColumnFinder.surfacePoints([bare]).allSatisfy { abs($0.nz - 1) < 1e-5 }, "surface points: winding normal without ARKit normals")
check(ColumnFinder.surfacePoints([quad, bare], limit: 3).count == 3, "surface points: thinned to the limit")

/// Точки вертикальной грани от (x0, y0) до (x1, y1) плана через ~3 см вдоль и по высоте, нормаль наружу.
func face(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ nx: Double, _ ny: Double,
          bottom: Double = 0.02, top: Double = 2.68, step: Double = 0.03) -> [(PlanPoint, Double, PlanPoint)] {
    var out: [(PlanPoint, Double, PlanPoint)] = []
    let along = max(1, Int((hypot(x1 - x0, y1 - y0) / step).rounded()))
    let rows = max(1, Int(((top - bottom) / step).rounded()))
    for j in 0...rows {
        let h = bottom + (top - bottom) * Double(j) / Double(rows)
        for i in 0...along {
            let t = Double(i) / Double(along)
            out.append((pt(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t), h, pt(nx, ny)))
        }
    }
    return out
}
func ring(_ cx: Double, _ cy: Double, _ r: Double) -> [(PlanPoint, Double, PlanPoint)] {
    var out: [(PlanPoint, Double, PlanPoint)] = []
    for j in 0...89 {
        for k in 0..<36 {
            let a = Double(k) * 10 * Double.pi / 180
            out.append((pt(cx + r * cos(a), cy + r * sin(a)), 0.02 + Double(j) * 0.03, pt(cos(a), sin(a))))
        }
    }
    return out
}
/// В координаты скана: комната → скан через placement, высота от пола floorY.
func scanPoints(_ items: [(PlanPoint, Double, PlanPoint)], placement: PlanPlacement?, floorY: Double) -> [ScanSurfacePoint] {
    items.map { item in
        let p = placement?.apply(item.0) ?? item.0
        let turn = placement?.rotation ?? 0
        let n = PlanPoint(x: item.2.x * cos(turn) - item.2.y * sin(turn), y: item.2.x * sin(turn) + item.2.y * cos(turn))
        return ScanSurfacePoint(x: Float(p.x), y: Float(item.1 + floorY), z: Float(p.y), nx: Float(n.x), nz: Float(n.y))
    }
}

// Комната 6 × 5: колонна 40 × 40, круглая ⌀ 30, пилон 30 × 15 у верхней стены, шкаф (предмет скана), открытая дверь
// до 2 м, колонна, видная с одной стороны.
let hall = [pt(0, 0), pt(6, 0), pt(6, 5), pt(0, 5)]
var hallDoor = PlanSegment(kind: .door, start: pt(0.5, 5), end: pt(1.3, 5), height: 2.05)
hallDoor.elevation = 0
let closet = PlanObject(name: "Шкаф", center: pt(5.7, 3.0), width: 0.6, depth: 1.2, rotation: 0, height: 2.6)
var hallPlan = room(hall, walls(hall) + [hallDoor], objects: [closet])
var scene: [(PlanPoint, Double, PlanPoint)] = []
scene += face(0, 0, 3, 0, 0, 1, step: 0.05) + face(3.3, 0, 6, 0, 0, 1, step: 0.05)   // верхняя стена (за пилоном не видно)
scene += face(6, 0, 6, 5, -1, 0, step: 0.05) + face(6, 5, 0, 5, 0, -1, step: 0.05) + face(0, 5, 0, 0, 1, 0, step: 0.05)
scene += face(1.8, 1.8, 2.2, 1.8, 0, -1) + face(1.8, 2.2, 2.2, 2.2, 0, 1) + face(1.8, 1.8, 1.8, 2.2, -1, 0) + face(2.2, 1.8, 2.2, 2.2, 1, 0)
scene += ring(4.2, 1.6, 0.15)
scene += face(3.0, 0.15, 3.3, 0.15, 0, 1) + face(3.0, 0, 3.0, 0.15, -1, 0) + face(3.3, 0, 3.3, 0.15, 1, 0)
scene += face(5.4, 2.4, 5.4, 3.6, -1, 0) + face(5.4, 2.4, 6, 2.4, 0, -1) + face(5.4, 3.6, 6, 3.6, 0, 1)
scene += face(0.48, 4.2, 0.48, 5, -1, 0, top: 2.0) + face(0.52, 4.2, 0.52, 5, 1, 0, top: 2.0) + face(0.48, 4.2, 0.52, 4.2, 0, -1, top: 2.0)
scene += face(1.8, 3.6, 2.2, 3.6, 0, -1)
// Не колонны: штора в складках у левой стены и кусок правой стены, снятый сеткой на 7 см ближе, чем стена плана.
for j in 0...89 {
    for i in 0...40 {
        let y = 1.0 + Double(i) * 0.015, wave = 2 * Double.pi * y / 0.15
        let slope = 0.04 * 2 * Double.pi / 0.15 * cos(wave)
        scene.append((pt(0.08 + 0.04 * sin(wave), y), 0.02 + Double(j) * 0.03, unit(pt(1, -slope))))
    }
}
scene += face(5.93, 0.8, 5.93, 1.4, -1, 0)

func columnNear(_ columns: [PlanColumn], _ x: Double, _ y: Double) -> PlanColumn? { columns.first { $0.center.distance(to: pt(x, y)) < 0.1 } }
func checkScene(_ found: [PlanColumn], _ name: String) {
    check(found.count == 4, "\(name): 4 columns, got \(found.count): \(found.map { "\($0.shape) \($0.center) \($0.width)×\($0.depth)" })")
    if let column = columnNear(found, 2.0, 2.0) {
        check(column.shape == .box && !column.attached && !column.needsCheck && column.source == .scan, "\(name): free box column")
        near(column.width, 0.40, 0.02, "\(name): box width")
        near(column.depth, 0.40, 0.02, "\(name): box depth")
        near(column.center.x, 2.0, 0.02, "\(name): box x")
        near(column.center.y, 2.0, 0.02, "\(name): box y")
    } else { check(false, "\(name): free box column found") }
    if let column = columnNear(found, 4.2, 1.6) {
        check(column.shape == .round && !column.needsCheck, "\(name): round column")
        near(column.width, 0.30, 0.03, "\(name): round diameter")
    } else { check(false, "\(name): round column found") }
    if let column = columnNear(found, 3.15, 0.075) {
        check(column.attached && column.shape == .box && !column.needsCheck, "\(name): pilaster against the wall")
        near(column.depth, 0.15, 0.02, "\(name): pilaster depth")
        near(column.width, 0.30, 0.02, "\(name): pilaster width")
        near(column.rect.axisY.y, 1, 0.001, "\(name): pilaster faces into the room")
        near(column.rect.corners[0].y, 0, 0.02, "\(name): pilaster back on the wall")
    } else { check(false, "\(name): pilaster found") }
    if let column = columnNear(found, 2.0, 3.8) {
        check(column.needsCheck && !column.attached, "\(name): one face seen — to check")
        near(column.width, 0.40, 0.02, "\(name): one face width")
        near(column.depth, 0.40, 0.02, "\(name): one face depth = width")
    } else { check(false, "\(name): column seen from one face found") }
    check(!found.contains { $0.center.distance(to: closet.center) < 1 }, "\(name): the wardrobe is not a column")
    check(!found.contains { $0.center.distance(to: pt(0.5, 4.5)) < 0.6 }, "\(name): the open door leaf is not a column")
}
let started = Date()
let found = ColumnFinder.find(in: scanPoints(scene, placement: nil, floorY: 0), plan: hallPlan, floorY: 0)
checkScene(found, "scene")

// Комната повёрнута и сдвинута в координатах скана, пол — на −1,4 м.
var placedPlan = hallPlan
placedPlan.placement = PlanPlacement(x: 2.5, y: -1.0, rotation: 0.6)
checkScene(ColumnFinder.find(in: scanPoints(scene, placement: placedPlan.placement, floorY: -1.4), plan: placedPlan, floorY: -1.4), "placed scene")

// Уже известная колонна не находится второй раз.
hallPlan.columns = [PlanColumn(center: pt(2.0, 2.0), width: 0.4, depth: 0.4)]
let again2 = ColumnFinder.find(in: scanPoints(scene, placement: nil, floorY: 0), plan: hallPlan, floorY: 0)
check(again2.count == 3 && columnNear(again2, 2.0, 2.0) == nil, "known column is not found again, got \(again2.count)")

// 400 000 точек — быстро: стены (точки в 0–2 см от плоскости) и диван посреди комнаты (только низ).
var big = scanPoints(scene, placement: nil, floorY: 0)
var seed: UInt64 = 7
func noise() -> Double {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Double(seed >> 11) / Double(UInt64(1) << 53)
}
while big.count < 300_000 {
    let side = Int(noise() * 4), t = noise(), h = noise() * 2.7, off = noise() * 0.02
    let a = hall[side], b = hall[(side + 1) % 4]
    let n = PlanPoint(x: -(b - a).y, y: (b - a).x) * (1 / (b - a).length)
    let p = a + (b - a) * t + n * off
    big.append(ScanSurfacePoint(x: Float(p.x), y: Float(h), z: Float(p.y), nx: Float(n.x), nz: Float(n.y)))
}
while big.count < 400_000 {
    let a = noise() * 2 * Double.pi
    big.append(ScanSurfacePoint(x: Float(3.5 + noise() * 1.5), y: Float(noise() * 0.8), z: Float(3.8 + noise() * 0.8), nx: Float(cos(a)), nz: Float(sin(a))))
}
let bigStart = Date()
let bigFound = ColumnFinder.find(in: big, plan: room(hall, walls(hall) + [hallDoor], objects: [closet]), floorY: 0)
let seconds = Date().timeIntervalSince(bigStart)
check(bigFound.count == 4, "400k points: same 4 columns, got \(bigFound.count)")
check(seconds < 5, "400k points in \(seconds) s")
print(String(format: "ColumnFinder: 400k points in %.2f s (scene %.2f s)", seconds, bigStart.timeIntervalSince(started)))

print(failures == 0 ? "Scan cleanup and column tests passed: \(passed)" : "Scan cleanup and column tests: \(failures) problems")
if failures > 0 { exit(1) }
