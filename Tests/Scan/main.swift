import Foundation

// Скан → точный план: углы ровно 90°, стены сходятся в углах, колонны и пилоны (PlanCleanup, ColumnFinder),
// детали помещения по сетке лидара (ScanFeatureFinder) и список деталей (PlanFeatures). Run: sh Tests/run.sh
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
// Лицевая сторона пилона встаёт вместо полосы стены за ним: стены под отделку и плинтус — как у контура с уступом.
near(pilastered.netWallArea, notchPlan.netWallArea, 1e-9, "notch: net wall area unchanged")
near(pilastered.perimeter + pilastered.columnsPerimeter, notchPlan.perimeter, 1e-9, "notch: skirting run unchanged")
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


// MARK: - ScanFeatureFinder: детали помещения по сетке лидара

FeatureText.decimalComma = true

/// Сетка для тестов в координатах комнаты: x, y — план, z — высота над полом. Прямоугольники клетками по два
/// треугольника, нормали ARKit — в сторону комнаты; вершины дрожат по нормали до ±2 мм, как шум лидара.
struct TestMesh {
    var vertices: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var faces: [UInt32] = []
    var seed: UInt64 = 11

    mutating func jitter() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return (Double(seed >> 11) / Double(UInt64(1) << 53) - 0.5) * 0.004
    }

    /// Прямоугольник o + a·u + b·v (u, v от 0 до 1) клетками около `step`; `skip` (центр клетки) — дыра.
    mutating func quad(_ o: SIMD3<Double>, _ a: SIMD3<Double>, _ b: SIMD3<Double>, normal n: SIMD3<Double>, step: Double = 0.05,
                       skip: (SIMD3<Double>) -> Bool = { _ in false }) {
        let na = max(1, Int(((a * a).sum().squareRoot() / step).rounded(.up))), nb = max(1, Int(((b * b).sum().squareRoot() / step).rounded(.up)))
        let da = a / Double(na), db = b / Double(nb)
        for i in 0..<na {
            for j in 0..<nb {
                let p00 = o + da * Double(i) + db * Double(j)
                if skip(p00 + da * 0.5 + db * 0.5) { continue }
                let base = UInt32(vertices.count)
                for corner in [p00, p00 + da, p00 + db, p00 + da + db] {
                    let q = corner + n * jitter()
                    vertices.append(SIMD3<Float>(Float(q.x), Float(q.z), Float(q.y)))
                    normals.append(SIMD3<Float>(Float(n.x), Float(n.z), Float(n.y)))
                }
                faces += [base, base + 1, base + 2, base + 1, base + 3, base + 2]
            }
        }
    }

    /// Грани бруска x0…x1, y0…y1, h0…h1: "-x", "+x", "-y", "+y" — боковые (по нормали), "+h" — верх, "-h" — низ.
    mutating func block(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ h0: Double, _ h1: Double, _ sides: [String], step: Double = 0.05) {
        for side in sides {
            switch side {
            case "-x": quad(v3(x0, y0, h0), v3(0, y1 - y0, 0), v3(0, 0, h1 - h0), normal: v3(-1, 0, 0), step: step)
            case "+x": quad(v3(x1, y0, h0), v3(0, y1 - y0, 0), v3(0, 0, h1 - h0), normal: v3(1, 0, 0), step: step)
            case "-y": quad(v3(x0, y0, h0), v3(x1 - x0, 0, 0), v3(0, 0, h1 - h0), normal: v3(0, -1, 0), step: step)
            case "+y": quad(v3(x0, y1, h0), v3(x1 - x0, 0, 0), v3(0, 0, h1 - h0), normal: v3(0, 1, 0), step: step)
            case "+h": quad(v3(x0, y0, h1), v3(x1 - x0, 0, 0), v3(0, y1 - y0, 0), normal: v3(0, 0, 1), step: step)
            case "-h": quad(v3(x0, y0, h0), v3(x1 - x0, 0, 0), v3(0, y1 - y0, 0), normal: v3(0, 0, -1), step: step)
            default: break
            }
        }
    }

    /// Прямоугольная комната W × D высотой C: стены, пол, потолок; `hole(поверхность, точка)` — что сетка не видит.
    mutating func shell(_ w: Double, _ d: Double, _ c: Double, wallStep: Double = 0.05, hole: @escaping (String, SIMD3<Double>) -> Bool) {
        quad(v3(0, 0, 0), v3(w, 0, 0), v3(0, 0, c), normal: v3(0, 1, 0), step: wallStep) { hole("top", $0) }
        quad(v3(0, d, 0), v3(w, 0, 0), v3(0, 0, c), normal: v3(0, -1, 0), step: wallStep) { hole("bottom", $0) }
        quad(v3(0, 0, 0), v3(0, d, 0), v3(0, 0, c), normal: v3(1, 0, 0), step: wallStep) { hole("left", $0) }
        quad(v3(w, 0, 0), v3(0, d, 0), v3(0, 0, c), normal: v3(-1, 0, 0), step: wallStep) { hole("right", $0) }
        quad(v3(0, 0, 0), v3(w, 0, 0), v3(0, d, 0), normal: v3(0, 0, 1)) { hole("floor", $0) }
        quad(v3(0, 0, c), v3(w, 0, 0), v3(0, d, 0), normal: v3(0, 0, -1)) { hole("ceiling", $0) }
    }

    /// Кусок сетки в координатах скана: комната повёрнута и сдвинута `placement`, пол на высоте `floorY`.
    func chunk(placement: PlanPlacement? = nil, floorY: Float = 0) -> LidarChunk {
        let p = placement ?? PlanPlacement(x: 0, y: 0, rotation: 0)
        let c = Float(cos(p.rotation)), s = Float(sin(p.rotation))
        return LidarChunk(vertices: vertices, normals: normals, faces: faces,
                          transform: [c, 0, s, 0, 0, 1, 0, 0, -s, 0, c, 0, Float(p.x), floorY, Float(p.y), 1])
    }
}
func v3(_ x: Double, _ y: Double, _ h: Double) -> SIMD3<Double> { SIMD3(x, y, h) }
func within(_ v: Double, _ a: Double, _ b: Double) -> Bool { v >= a && v <= b }
func kinds(_ list: [PlanFeature]) -> String { list.map(\.kind.rawValue).joined(separator: ", ") }
func nearFeature(_ list: [PlanFeature], _ kind: PlanFeature.Kind, _ x: Double, _ y: Double, _ radius: Double = 0.4) -> PlanFeature? {
    list.first { $0.kind == kind && ($0.center.map { $0.distance(to: pt(x, y)) < radius } ?? false) }
}
func wallNumberAt(_ plan: FloorPlan, _ x: Double, _ y: Double) -> Int? {
    PlanWalls.numbered(plan).min { PlanMath.distance(pt(x, y), toSegment: $0.start, $0.end) < PlanMath.distance(pt(x, y), toSegment: $1.start, $1.end) }?.number
}

// 1. Пустая комната 4 × 3: дверь, окно с откосами и стеклом в глубине, стол (предмет скана) — ни одной детали.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var entry = PlanSegment(kind: .door, start: pt(1.9, 3), end: pt(1.0, 3), height: 2.05)
    entry.elevation = 0
    var window = PlanSegment(kind: .window, start: pt(1.5, 0), end: pt(2.7, 0), height: 1.4)
    window.elevation = 0.9
    let table = PlanObject(name: "Стол", center: pt(2.6, 1.6), width: 1.2, depth: 0.8, rotation: 0, height: 0.75)
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, p in
        switch surface {
        case "bottom": return within(p.x, 1.0, 1.9) && p.z < 2.05
        case "top": return within(p.x, 1.5, 2.7) && within(p.z, 0.9, 2.3)
        case "floor": return within(p.x, 2.0, 3.2) && within(p.y, 1.2, 2.0)
        default: return false
        }
    }
    mesh.quad(v3(1.5, -0.2, 0.9), v3(1.2, 0, 0), v3(0, 0, 1.4), normal: v3(0, 1, 0))     // стекло
    mesh.quad(v3(1.5, -0.2, 0.9), v3(1.2, 0, 0), v3(0, 0.2, 0), normal: v3(0, 0, 1))     // подоконник
    mesh.quad(v3(1.5, -0.2, 2.3), v3(1.2, 0, 0), v3(0, 0.2, 0), normal: v3(0, 0, -1))    // верхний откос
    mesh.quad(v3(1.5, -0.2, 0.9), v3(0, 0.2, 0), v3(0, 0, 1.4), normal: v3(1, 0, 0))
    mesh.quad(v3(2.7, -0.2, 0.9), v3(0, 0.2, 0), v3(0, 0, 1.4), normal: v3(-1, 0, 0))
    mesh.block(2.0, 1.2, 3.2, 2.0, 0, 0.75, ["-x", "+x", "-y", "+y", "+h"])
    let plain = room(outline, walls(outline) + [entry, window], objects: [table])
    let found = ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: plain, floorY: 0)
    check(found.isEmpty, "plain room: no details, got [\(kinds(found))]")
}

// 2. Комната 6 × 5: короб 30 × 25 в углу, уступ 150 × 20 × 80 у стены, поперечина через всю комнату, балка, подиум,
// арка в проёме левой стены, обычная дверь (не арка).
let archCurve = { (y: Double) -> Double in 1.8 + 0.3 * max(0, 1 - pow((y - 1.45) / 0.45, 2)).squareRoot() }
let detailHall = [pt(0, 0), pt(6, 0), pt(6, 5), pt(0, 5)]
var detailDoor = PlanSegment(kind: .door, start: pt(1.3, 5), end: pt(0.5, 5), height: 2.05)
detailDoor.elevation = 0
var archOpening = PlanSegment(kind: .opening, start: pt(0, 1.9), end: pt(0, 1.0), height: 2.1)
archOpening.elevation = 0
let detailPlan = room(detailHall, walls(detailHall) + [detailDoor, archOpening])
var hallMesh = TestMesh()
hallMesh.shell(6, 5, 2.7, wallStep: 0.025) { surface, p in
    let corner = p.x > 5.7 && p.y < 0.25
    switch surface {
    case "top": return p.x > 5.7
    case "right": return p.y < 0.25 || (within(p.y, 2.0, 2.25) && p.z > 2.45)
    case "left": return (within(p.y, 2.0, 2.25) && p.z > 2.45) || (within(p.y, 1.0, 1.9) && p.z < archCurve(p.y))
    case "bottom": return (within(p.x, 0.5, 1.3) && p.z < 2.05) || (within(p.x, 2.0, 3.5) && p.z < 0.8)
    case "floor": return corner || (within(p.x, 2.0, 3.5) && p.y > 4.8) || (within(p.x, 4.0, 5.5) && within(p.y, 3.0, 4.5))
    case "ceiling": return corner || within(p.y, 2.0, 2.25) || (within(p.x, 1.0, 3.0) && within(p.y, 3.5, 3.7))
    default: return false
    }
}
hallMesh.block(5.7, 0, 6, 0.25, 0, 2.7, ["+y", "-x"])                               // короб в углу
hallMesh.block(2.0, 4.8, 3.5, 5, 0, 0.8, ["-y", "-x", "+x", "+h"])                  // уступ
hallMesh.block(0, 2.0, 6, 2.25, 2.45, 2.7, ["-y", "+y", "-h"])                      // поперечина
hallMesh.block(1.0, 3.5, 3.0, 3.7, 2.55, 2.7, ["-y", "+y", "-x", "+x", "-h"])       // балка
hallMesh.block(4.0, 3.0, 5.5, 4.5, 0, 0.15, ["-x", "+x", "-y", "+y", "+h"])         // подиум

func checkHall(_ found: [PlanFeature], _ plan: FloorPlan, _ name: String) {
    check(found.count == 6, "\(name): six details, got [\(kinds(found))]")
    let box = found.first { $0.kind == .box }
    check(box != nil, "\(name): corner box found")
    if let box, let c = box.center {
        near(box.width ?? 0, 0.30, 0.03, "\(name): box width")
        near(box.depth ?? 0, 0.25, 0.025, "\(name): box depth")
        near(box.height ?? 0, 2.7, 0.03, "\(name): box height")
        near(c.x, 5.85, 0.03, "\(name): box centre x")
        near(c.y, 0.125, 0.03, "\(name): box centre y")
        near(abs(remainder(box.rotation, 2 * Double.pi)), 0, 1e-6, "\(name): box turned with its wall")
        check(box.wall == wallNumberAt(plan, 3, 0), "\(name): box on the top wall")
        check(box.source == .lidar, "\(name): source lidar")
    }
    let ledge = found.first { $0.kind == .ledge }
    check(ledge != nil, "\(name): ledge found")
    if let ledge, let c = ledge.center {
        near(ledge.width ?? 0, 1.5, 0.03, "\(name): ledge width")
        near(ledge.depth ?? 0, 0.2, 0.02, "\(name): ledge depth")
        near(ledge.height ?? 0, 0.8, 0.03, "\(name): ledge height")
        near(ledge.bottom ?? -1, 0, 1e-9, "\(name): ledge stands on the floor")
        near(c.x, 2.75, 0.03, "\(name): ledge centre x")
        near(c.y, 4.9, 0.03, "\(name): ledge centre y")
        check(ledge.wall == wallNumberAt(plan, 3, 5), "\(name): ledge on the bottom wall")
        near(abs(remainder(ledge.rotation - Double.pi, 2 * Double.pi)), 0, 1e-6, "\(name): ledge faces the room (+y local = −y plan)")
    }
    let crossbar = found.first { $0.kind == .crossbar }
    check(crossbar != nil, "\(name): crossbar found")
    if let crossbar, let c = crossbar.center {
        near(crossbar.length ?? 0, 6, 0.05, "\(name): crossbar length")
        near(crossbar.depth ?? 0, 0.25, 0.03, "\(name): crossbar width across")
        near(crossbar.height ?? 0, 0.25, 0.02, "\(name): crossbar drop")
        near(crossbar.bottom ?? 0, 2.45, 0.02, "\(name): crossbar underside")
        near(c.y, 2.125, 0.03, "\(name): crossbar centre y")
        near(abs(sin(crossbar.rotation)), 0, 1e-6, "\(name): crossbar along x")
    }
    let beam = found.first { $0.kind == .beam }
    check(beam != nil, "\(name): beam found")
    if let beam, let c = beam.center {
        near(beam.length ?? 0, 2, 0.04, "\(name): beam length")
        near(beam.depth ?? 0, 0.2, 0.03, "\(name): beam width")
        near(beam.height ?? 0, 0.15, 0.02, "\(name): beam drop")
        near(c.x, 2, 0.03, "\(name): beam centre x")
        near(c.y, 3.6, 0.03, "\(name): beam centre y")
        check(beam.wall == nil, "\(name): beam is not at a wall")
    }
    let podium = found.first { $0.kind == .podium }
    check(podium != nil, "\(name): podium found")
    if let podium, let c = podium.center {
        near(podium.width ?? 0, 1.5, 0.03, "\(name): podium width")
        near(podium.depth ?? 0, 1.5, 0.03, "\(name): podium depth")
        near(podium.height ?? 0, 0.15, 0.02, "\(name): podium height")
        near(c.x, 4.75, 0.03, "\(name): podium centre x")
        near(c.y, 3.75, 0.03, "\(name): podium centre y")
    }
    let arch = found.first { $0.kind == .arch }
    check(arch != nil, "\(name): arch found")
    if let arch, let c = arch.center {
        check(arch.opening == archOpening.id, "\(name): arch belongs to its opening")
        near(arch.width ?? 0, 0.9, 1e-6, "\(name): arch span = opening")
        near(arch.height ?? 0, 0.3, 0.06, "\(name): arch rise")
        near(arch.bottom ?? 0, 1.8, 0.06, "\(name): arch spring")
        near(c.x, 0, 1e-6, "\(name): arch centre on the wall line")
        near(c.y, 1.45, 1e-6, "\(name): arch centre in the middle of the opening")
        check(arch.wall == wallNumberAt(plan, 0, 2.5), "\(name): arch on the left wall")
    }
    check(found.allSatisfy { $0.center != nil }, "\(name): every detail has a place")
}

let hallStart = Date()
let hallFound = ScanFeatureFinder.find(chunks: [hallMesh.chunk()], plan: detailPlan, floorY: 0)
let hallSeconds = Date().timeIntervalSince(hallStart)
checkHall(hallFound, detailPlan, "details")
var placedDetails = detailPlan
placedDetails.placement = PlanPlacement(x: 2.5, y: -1.0, rotation: 0.6)
checkHall(ScanFeatureFinder.find(chunks: [hallMesh.chunk(placement: placedDetails.placement, floorY: -1.4)], plan: placedDetails, floorY: -1.4), placedDetails, "placed details")
let hallPoints = ScanFeatureFinder.meshPoints([hallMesh.chunk()]).count
print(String(format: "ScanFeatureFinder: %d points in %.2f s", hallPoints, hallSeconds))

// Уже известная колонна на месте короба и предмет на подиуме — их не повторяем.
var knownPlan = detailPlan
knownPlan.columns = [PlanColumn(center: pt(5.85, 0.125), width: 0.3, depth: 0.25, attached: true)]
knownPlan.objects = [PlanObject(name: "Кровать", center: pt(4.75, 3.75), width: 1.6, depth: 1.6, rotation: 0, height: 0.5)]
let knownFound = ScanFeatureFinder.find(chunks: [hallMesh.chunk()], plan: knownPlan, floorY: 0)
check(!knownFound.contains { $0.kind == .box } && !knownFound.contains { $0.kind == .podium }, "known column and object are not details: [\(kinds(knownFound))]")
check(knownFound.contains { $0.kind == .ledge } && knownFound.contains { $0.kind == .beam }, "other details still found")

// Точки сетки: крупный треугольник делится на части, площадь сохраняется; прореживание — площадь растёт.
do {
    let big = LidarChunk(vertices: [SIMD3(0, 0, 0), SIMD3(0.4, 0, 0), SIMD3(0, 0.4, 0)], normals: [SIMD3<Float>](repeating: SIMD3(0, 0, 1), count: 3),
                         faces: [0, 2, 1], transform: LidarMesher.identity)
    let parts = ScanFeatureFinder.meshPoints([big])
    check(parts.count == 64, "mesh points: a triangle with a 57 cm side in 8 × 8 parts, got \(parts.count)")
    near(Double(parts.reduce(0) { $0 + $1.area }), 0.08, 1e-5, "mesh points: area kept")
    check(parts.allSatisfy { abs($0.nz - 1) < 1e-5 && $0.x > 0 && $0.y > 0 && $0.x + $0.y < 0.4 }, "mesh points: inside, ARKit normal side")
    let thin = ScanFeatureFinder.meshPoints([big], limit: 5)
    check(thin.count == 5, "mesh points: thinned to the limit")
    near(Double(thin.reduce(0) { $0 + $1.area }), 0.08, 1e-5, "mesh points: thinned area kept")
}

// 3. Комната 5 × 4 без двери: ниша, стояк ⌀ 11 см у стены, ступень через всю комнату, галтель 8 см под потолком
// на трёх стенах, короб на потолке вдоль нижней стены.
do {
    let outline = [pt(0, 0), pt(5, 0), pt(5, 4), pt(0, 4)]
    let plan = room(outline, walls(outline))
    var mesh = TestMesh()
    mesh.shell(5, 4, 2.7) { surface, p in
        switch surface {
        case "top": return (within(p.x, 1.0, 1.6) && within(p.z, 1.0, 1.5)) || p.z > 2.62
        case "left", "right": return (p.y < 3.6 && p.z > 2.62) || (p.y > 3.1 && p.z < 0.12) || (p.y > 3.6 && p.z > 2.4)
        case "bottom": return p.z > 2.4 || p.z < 0.12
        case "floor": return p.y > 3.1
        case "ceiling": return p.y > 3.6 || p.y < 0.08 || p.x < 0.08 || p.x > 4.92
        default: return false
        }
    }
    mesh.quad(v3(1.0, -0.2, 1.0), v3(0.6, 0, 0), v3(0, 0, 0.5), normal: v3(0, 1, 0))      // дно ниши
    mesh.quad(v3(1.0, -0.2, 1.0), v3(0.6, 0, 0), v3(0, 0.2, 0), normal: v3(0, 0, 1))
    mesh.quad(v3(1.0, -0.2, 1.5), v3(0.6, 0, 0), v3(0, 0.2, 0), normal: v3(0, 0, -1))
    mesh.quad(v3(1.0, -0.2, 1.0), v3(0, 0.2, 0), v3(0, 0, 0.5), normal: v3(1, 0, 0))
    mesh.quad(v3(1.6, -0.2, 1.0), v3(0, 0.2, 0), v3(0, 0, 0.5), normal: v3(-1, 0, 0))
    for k in 0..<24 {                                                                         // стояк
        let a0 = Double(k) * Double.pi / 12, a1 = Double(k + 1) * Double.pi / 12, am = (a0 + a1) / 2
        mesh.quad(v3(4.88 + 0.055 * cos(a0), 1.5 + 0.055 * sin(a0), 0), v3(0.055 * (cos(a1) - cos(a0)), 0.055 * (sin(a1) - sin(a0)), 0),
                  v3(0, 0, 2.7), normal: v3(cos(am), sin(am), 0))
    }
    mesh.block(0, 3.1, 5, 4.0, 0, 0.12, ["-y", "+h"])                                         // ступень
    mesh.block(0, 3.6, 5, 4.0, 2.4, 2.7, ["-y", "-h"])                                        // короб на потолке
    let h = 1 / 2.0.squareRoot()
    mesh.quad(v3(0, 0, 2.62), v3(5, 0, 0), v3(0, 0.08, 0.08), normal: v3(0, h, -h), step: 0.02)       // галтель
    mesh.quad(v3(0, 0, 2.62), v3(0, 3.6, 0), v3(0.08, 0, 0.08), normal: v3(h, 0, -h), step: 0.02)
    mesh.quad(v3(5, 0, 2.62), v3(0, 3.6, 0), v3(-0.08, 0, 0.08), normal: v3(-h, 0, -h), step: 0.02)
    let found = ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: plan, floorY: 0)
    check(found.count == 7, "room 3: seven details, got [\(kinds(found))]")
    if let niche = found.first(where: { $0.kind == .niche }), let c = niche.center {
        near(niche.width ?? 0, 0.6, 0.03, "niche width")
        near(niche.height ?? 0, 0.5, 0.03, "niche height")
        near(niche.depth ?? 0, 0.2, 0.02, "niche depth")
        near(niche.bottom ?? 0, 1.0, 0.03, "niche bottom")
        near(c.x, 1.3, 0.03, "niche centre x")
        near(c.y, -0.1, 0.03, "niche centre behind the wall line")
        check(niche.wall == wallNumberAt(plan, 2.5, 0), "niche on the top wall")
        check(!niche.needsCheck, "small clear niche needs no check")
    } else { check(false, "niche found") }
    if let riser = found.first(where: { $0.kind == .riser }), let c = riser.center {
        near(riser.width ?? 0, 0.11, 0.03, "riser diameter")
        near(c.x, 4.88, 0.04, "riser centre x")
        near(c.y, 1.5, 0.03, "riser centre y")
        near(riser.height ?? 0, 2.7, 0.03, "riser floor to ceiling")
        check(riser.wall == wallNumberAt(plan, 5, 2), "riser at the right wall")
    } else { check(false, "riser found") }
    if let step = found.first(where: { $0.kind == .step }), let c = step.center {
        near(step.height ?? 0, 0.12, 0.02, "step height")
        near(min(step.width ?? 0, step.depth ?? 0), 0.9, 0.03, "step depth")
        near(max(step.width ?? 0, step.depth ?? 0), 5, 0.03, "step runs across the room")
        near(c.y, 3.55, 0.03, "step centre y")
    } else { check(false, "step found") }
    let cornices = found.filter { $0.kind == .cornice }
    check(cornices.count == 3 && Set(cornices.compactMap(\.wall)).count == 3, "cornice: one per wall run on three walls, got \(cornices.count)")
    for cornice in cornices {
        near(cornice.height ?? 0, 0.08, 0.03, "cornice profile height")
        near(cornice.depth ?? 0, 0.08, 0.03, "cornice profile depth")
        check(cornice.needsCheck && cornice.center != nil, "cornice: placed, size to check")
        let expected = cornice.wall == wallNumberAt(plan, 2.5, 0) ? 5.0 : 3.6
        near(cornice.length ?? 0, expected, 0.15, "cornice run length on wall \(cornice.wall ?? 0)")
        near(cornice.bottom ?? 0, 2.62, 0.04, "cornice bottom")
    }
    if let box = found.first(where: { $0.kind == .ceilingBox }), let c = box.center {
        near(box.length ?? 0, 5, 0.05, "ceiling box length")
        near(box.depth ?? 0, 0.4, 0.03, "ceiling box width")
        near(box.height ?? 0, 0.3, 0.02, "ceiling box drop")
        near(c.y, 3.8, 0.03, "ceiling box centre y")
        check(box.wall == wallNumberAt(plan, 2.5, 4), "ceiling box along the bottom wall")
    } else { check(false, "ceiling box found") }
}

// 4. Высокая комната 6 × 5 × 7,5 м: лидар достаёт до 5 м — стены видны до 5 м, потолка нет; балка на 6,8 м видна
// только посередине и только низом. Короб в углу и стояк видны до 5 м, уступ — целиком, колонна посреди — до 5 м.
do {
    let outline = [pt(0, 0), pt(6, 0), pt(6, 5), pt(0, 5)]
    let tallWalls = outline.indices.map { PlanSegment(kind: .wall, start: outline[$0], end: outline[($0 + 1) % 4], height: 7.5) }
    let plan = FloorPlan(name: "Атриум", source: .lidar, segments: tallWalls, objects: [], floorPolygon: outline, ceilingHeight: 7.5, modelFilename: nil)
    var mesh = TestMesh()
    mesh.shell(6, 5, 5.0) { surface, p in
        let corner = p.x > 5.7 && p.y < 0.25
        switch surface {
        case "top": return p.x > 5.7
        case "right": return p.y < 0.25
        case "bottom": return within(p.x, 2.0, 3.5) && p.z < 0.8
        case "floor": return corner || (within(p.x, 2.0, 3.5) && p.y > 4.8) || (within(p.x, 2.8, 3.2) && within(p.y, 1.0, 1.4))
        case "ceiling": return true
        default: return false
        }
    }
    mesh.block(5.7, 0, 6, 0.25, 0, 5.0, ["+y", "-x"])                                // короб в углу, виден до 5 м
    mesh.block(2.0, 4.8, 3.5, 5, 0, 0.8, ["-y", "-x", "+x", "+h"])                   // уступ
    mesh.block(2.0, 2.35, 4.0, 2.65, 6.8, 7.0, ["-y", "+y", "-h"])                   // балка 6,8 м: видна середина, низ
    mesh.block(2.8, 1.0, 3.2, 1.4, 0, 5.0, ["-x", "+x", "-y", "+y"])                 // колонна, видна до 5 м
    for k in 0..<24 {                                                                  // стояк, виден до 5 м
        let a0 = Double(k) * Double.pi / 12, a1 = Double(k + 1) * Double.pi / 12, am = (a0 + a1) / 2
        mesh.quad(v3(5.88 + 0.055 * cos(a0), 3.5 + 0.055 * sin(a0), 0), v3(0.055 * (cos(a1) - cos(a0)), 0.055 * (sin(a1) - sin(a0)), 0),
                  v3(0, 0, 5.0), normal: v3(cos(am), sin(am), 0))
    }
    let chunk = mesh.chunk(placement: PlanPlacement(x: 1.5, y: -2, rotation: 0.4), floorY: -1.2)
    var placed = plan
    placed.placement = PlanPlacement(x: 1.5, y: -2, rotation: 0.4)
    // Верх колонны выше дальности лидара: верхний пояс — под верхом видимых стен. Короб в углу и стояк — тоже сплошные
    // тела от пола, но не колонны: их меряет ScanFeatureFinder.
    let columns = ColumnFinder.find(in: ColumnFinder.surfacePoints([chunk]), plan: placed, floorY: -1.2)
    let column = columns.first { $0.center.distance(to: pt(3, 1.2)) < 0.05 }
    check(column != nil, "tall room: the column seen up to 5 m is found, got \(columns.map(\.center))")
    check(columns.count == 1, "tall room: the corner box and the riser are not columns, got \(columns.map(\.center))")
    placed.columns = column.map { [$0] } ?? []
    let found = ScanFeatureFinder.find(chunks: [chunk], plan: placed, floorY: -1.2)
    check(found.count == 4, "tall room: box, ledge, beam, riser — no guesses, got [\(kinds(found))]")
    check(!found.contains { [.cornice, .ceilingLevel, .crossbar, .step, .podium, .protrusion].contains($0.kind) }, "tall room: nothing from the unseen ceiling")
    let note = ScanFeatureFinder.beyondReachNote
    if let box = found.first(where: { $0.kind == .box }), let c = box.center {
        near(box.height ?? 0, 7.5, 1e-9, "tall room: the box goes up to the ceiling")
        near(box.width ?? 0, 0.3, 0.03, "tall room: box width")
        near(box.depth ?? 0, 0.25, 0.03, "tall room: box depth")
        near(c.x, 5.85, 0.03, "tall room: box centre x")
        check(box.needsCheck && box.note == note, "tall room: box above the lidar reach — check, size by camera")
    } else { check(false, "tall room: corner box found") }
    if let ledge = found.first(where: { $0.kind == .ledge }) {
        near(ledge.height ?? 0, 0.8, 0.03, "tall room: ledge height as seen")
        check(ledge.note == nil, "tall room: a low ledge has no reach note")
    } else { check(false, "tall room: ledge found") }
    if let beam = found.first(where: { $0.kind == .beam }), let c = beam.center {
        near(beam.bottom ?? 0, 6.8, 0.03, "tall room: beam underside where the mesh saw it")
        near(beam.height ?? 0, 0.7, 0.03, "tall room: beam drop down from the plan ceiling")
        near(beam.width ?? 0, 2.0, 0.05, "tall room: only the seen part of the beam")
        near(beam.depth ?? 0, 0.3, 0.03, "tall room: beam width across")
        near(c.y, 2.5, 0.03, "tall room: beam centre y")
        check(beam.needsCheck && beam.note == note, "tall room: beam — check, size by camera")
    } else { check(false, "tall room: beam found") }
    if let riser = found.first(where: { $0.kind == .riser }), let c = riser.center {
        near(riser.height ?? 0, 7.5, 1e-9, "tall room: riser floor to ceiling")
        near(c.y, 3.5, 0.03, "tall room: riser centre y")
        check(riser.needsCheck && riser.note == note, "tall room: riser — check, size by camera")
    } else { check(false, "tall room: riser found") }

    // Пустая высокая комната: стены до 5 м, ни потолка, ни деталей.
    var empty = TestMesh()
    empty.shell(6, 5, 5.0) { surface, _ in surface == "ceiling" }
    let nothing = ScanFeatureFinder.find(chunks: [empty.chunk()], plan: plan, floorY: 0)
    check(nothing.isEmpty, "tall empty room: no details, got [\(kinds(nothing))]")
}

// Во время скана: каждые 2,5 с по живой сетке (до 80 000 точек) и неполной комнате — быстро и без выдумок.
do {
    let started = Date()
    let live = ScanFeatureFinder.find(chunks: [hallMesh.chunk()], plan: detailPlan, floorY: 0, pointLimit: 80_000)
    let seconds = Date().timeIntervalSince(started)
    check(ScanFeatureFinder.meshPoints([hallMesh.chunk()], limit: 80_000).count <= 80_000, "live: at most 80 000 points")
    check(seconds < 1, "live: 80k points in \(seconds) s")
    check(live.allSatisfy { [.box, .ledge, .crossbar, .beam, .podium, .arch].contains($0.kind) }, "live: only real details, got [\(kinds(live))]")
    check(live.count >= 4, "live: most details already seen, got [\(kinds(live))]")
    print(String(format: "ScanFeatureFinder: live call on 80k points in %.3f s", seconds))

    // Скан только начался: видна одна стена до 1,6 м и пол, потолка нет — деталей нет.
    var start = TestMesh()
    start.quad(v3(0, 0, 0), v3(6, 0, 0), v3(0, 0, 1.6), normal: v3(0, 1, 0))
    start.quad(v3(0, 0, 0), v3(6, 0, 0), v3(0, 2, 0), normal: v3(0, 0, 1))
    start.block(5.7, 0, 6, 0.25, 0, 1.6, ["+y", "-x"])
    let early = ScanFeatureFinder.find(chunks: [start.chunk()], plan: detailPlan, floorY: 0, pointLimit: 80_000)
    check(early.isEmpty, "live: a scan that just started gives no details yet, got [\(kinds(early))]")

    // Предварительный план без контура пола и без одной стены.
    var partial = detailPlan
    partial.floorPolygon = []
    partial.segments.removeAll { $0.kind == .wall && abs($0.start.x - 6) < 1e-9 && abs($0.end.x - 6) < 1e-9 }
    let rough = ScanFeatureFinder.find(chunks: [hallMesh.chunk()], plan: partial, floorY: 0, pointLimit: 80_000)
    check(rough.allSatisfy { [.box, .ledge, .crossbar, .beam, .podium, .arch].contains($0.kind) }, "live: incomplete room — only real details, got [\(kinds(rough))]")
}

// MARK: - Список деталей: слияние, сводка, размеры

do {
    let ledge = PlanFeature(kind: .ledge, wall: 2, center: pt(2.75, 4.9), rotation: .pi, width: 1.5, depth: 0.2, height: 0.8, bottom: 0, source: .lidar, confidence: 0.8)
    let photoBox = PlanFeature(kind: .radiatorBox, wall: 2, center: pt(2.9, 4.85), rotation: .pi, width: 1.3, source: .photo, confidence: 0.6, needsCheck: true)
    var list = PlanFeatures.merge([ledge], adding: [photoBox])
    check(list.count == 1 && list[0].id == ledge.id, "merge: photo of the same ledge is not a second detail")
    check(list[0].kind == .radiatorBox, "merge: the photo tells it is a radiator box")
    near(list[0].width ?? 0, 1.5, 1e-9, "merge: lidar size wins")
    check(list[0].center == ledge.center && list[0].wall == 2, "merge: lidar place wins")

    // Находки лидара показали до ответа ИИ: нетронутая уточняется, исправленная человеком остаётся, убранная не возвращается.
    let pipe = PlanFeature(kind: .box, wall: 1, center: pt(0.2, 0.2), width: 0.3, depth: 0.3, source: .lidar)
    let gone = PlanFeature(kind: .beam, center: pt(4, 2), width: 0.4, depth: 0.4, source: .lidar)
    var judged = ledge, fixed = pipe
    judged.kind = .podium
    fixed.kind = .niche
    let socket = PlanFeature(kind: .socket, wall: 3, center: pt(5.9, 1), source: .photo)
    let fresh = PlanFeatures.updated([ledge, fixed], shown: [ledge, pipe, gone], by: [judged, pipe, gone, socket])
    check(fresh.count == 3 && fresh.contains(fixed) && fresh.contains(judged) && fresh.contains(socket), "updated: the AI answer refines what was shown, edits and removals stay, got [\(kinds(fresh))]")

    // Фото со своим местом и стеной (проекция на план) — место сохраняется.
    let photoRail = PlanFeature(kind: .skirting, wall: 1, center: pt(3, 0.01), height: 0.08, length: 5.6, source: .photo, confidence: 0.7)
    let spots = PlanFeature(kind: .spotlight, center: pt(2, 2), count: 6, source: .photo)
    list = PlanFeatures.merge(list, adding: [photoRail, spots])
    check(list.count == 3, "merge: new kinds are added")
    check(list.contains { $0.kind == .skirting && $0.center == pt(3, 0.01) && $0.wall == 1 }, "merge: photo item keeps its centre and wall")
    list = PlanFeatures.merge(list, adding: [PlanFeature(kind: .spotlight, center: pt(2.4, 2.1), count: 4, source: .photo)])
    check(list.count == 3 && list.first { $0.kind == .spotlight }?.count == 6, "merge: the same spotlights from another photo — one group, more of the two")

    // Лидар вместо фото: размеры и место лидара, id прежний.
    let photoOnly = PlanFeature(kind: .box, wall: 1, center: pt(5.8, 0.2), width: 0.35, source: .photo)
    let lidarBox = PlanFeature(kind: .box, wall: 1, center: pt(5.85, 0.125), width: 0.3, depth: 0.25, height: 2.7, bottom: 0, source: .lidar)
    let replaced = PlanFeatures.merge([photoOnly], adding: [lidarBox])
    check(replaced.count == 1 && replaced[0].id == photoOnly.id && replaced[0].source == .lidar && replaced[0].depth == 0.25 && replaced[0].center == lidarBox.center,
          "merge: lidar replaces the photo guess, id kept")

    // Своё не трогаем: добавленное человеком и подтверждённое.
    let manual = PlanFeature(kind: .box, wall: 1, center: pt(5.85, 0.125), width: 0.32, depth: 0.26, source: .manual)
    check(PlanFeatures.merge([manual], adding: [lidarBox]).first?.width == 0.32, "merge: manual detail stays")

    // Метка человека на балке (точка касания, без размеров) + балка лидара: метка остаётся, размеры и место — лидара.
    let beamMark = PlanFeature(kind: .beam, title: "Балка над диваном", center: pt(2.1, 2.45), source: .manual, needsCheck: true, note: "проверить высоту")
    let lidarBeam = PlanFeature(kind: .beam, center: pt(2.0, 2.5), rotation: 0.02, width: 2.4, depth: 0.3, height: 0.25, length: 2.4, bottom: 2.45,
                                source: .lidar, confidence: 0.8)
    let marked = PlanFeatures.merge([beamMark], adding: [lidarBeam])
    check(marked.count == 1 && marked[0].id == beamMark.id, "merge: the mark and the lidar beam are one detail")
    check(marked[0].kind == .beam && marked[0].title == "Балка над диваном" && marked[0].note == "проверить высоту" && marked[0].source == .manual,
          "merge: the mark keeps its kind, title, note and source")
    check(marked[0].width == 2.4 && marked[0].depth == 0.3 && marked[0].height == 0.25 && marked[0].length == 2.4 && marked[0].bottom == 2.45,
          "merge: sizes the mark lacks come from the lidar")
    check(marked[0].center == lidarBeam.center && marked[0].rotation == 0.02 && !marked[0].needsCheck, "merge: lidar place, measured — no check")
    // Метка со своими размерами: размеры человека; выше дальности лидара — «проверить» остаётся.
    var highMark = PlanFeature(kind: .beam, center: pt(2.1, 2.45), width: 3, source: .photo, needsCheck: true)
    highMark.confirmed = true
    var highBeam = lidarBeam
    highBeam.bottom = 6.8
    highBeam.needsCheck = true
    highBeam.note = ScanFeatureFinder.beyondReachNote
    let high = PlanFeatures.merge([highMark], adding: [highBeam])
    check(high.count == 1 && high[0].width == 3 && high[0].bottom == 6.8 && high[0].confirmed && high[0].source == .photo, "merge: a confirmed mark keeps its size, gets the rest")
    check(high[0].needsCheck && high[0].note == ScanFeatureFinder.beyondReachNote, "merge: above the lidar reach — still to check")
    // Фото не двигает метку человека и не снимает «проверить».
    let photoBeam = PlanFeature(kind: .beam, center: pt(2.3, 2.4), width: 2.2, source: .photo)
    let byPhoto = PlanFeatures.merge([beamMark], adding: [photoBeam])
    check(byPhoto.count == 1 && byPhoto[0].center == beamMark.center && byPhoto[0].width == 2.2 && byPhoto[0].needsCheck, "merge: a photo find only fills sizes")

    // Арки — по проёму.
    let doorA = UUID(), doorB = UUID()
    let archA = PlanFeature(kind: .arch, wall: 4, width: 0.9, source: .photo, opening: doorA)
    let archLidar = PlanFeature(kind: .arch, wall: 4, center: pt(0, 1.45), rotation: -.pi / 2, width: 0.9, height: 0.3, bottom: 1.8, source: .lidar, opening: doorA)
    let archOther = PlanFeature(kind: .arch, wall: 4, center: pt(0, 3.45), rotation: -.pi / 2, width: 0.8, height: 0.25, bottom: 1.85, source: .lidar, opening: doorB)
    let arches = PlanFeatures.merge([archA], adding: [archLidar, archOther])
    check(arches.count == 2 && arches[0].id == archA.id && arches[0].height == 0.3 && arches[0].opening == doorA, "merge: arch matched by its opening")

    // Сводка и размеры.
    let summaryList = [
        PlanFeature(kind: .box, width: 0.3, depth: 0.25), PlanFeature(kind: .box, width: 0.3, depth: 0.25),
        PlanFeature(kind: .beam, width: 2, depth: 0.2, height: 0.15, length: 2), PlanFeature(kind: .arch, width: 0.9, height: 0.3),
        PlanFeature(kind: .step, height: 0.12), PlanFeature(kind: .skirting, wall: 1, length: 6), PlanFeature(kind: .skirting, wall: 2, length: 8),
        PlanFeature(kind: .spotlight, count: 6),
    ]
    let text = PlanFeatures.summary(summaryList)
    check(text == "2 короба 30×25 см, балка 20 см, арка, ступень 12 см, плинтус 14 м, 6 точечных светильников", "summary: \(text)")
    check(PlanFeatures.summary([]).isEmpty, "summary: empty list")
    check(PlanFeatures.summary([PlanFeature(kind: .riser, width: 0.11), PlanFeature(kind: .riser, width: 0.11), PlanFeature(kind: .riser, width: 0.11),
                                PlanFeature(kind: .riser, width: 0.11), PlanFeature(kind: .riser, width: 0.11)]) == "5 стояков 11 см", "summary: many")
    check(summaryList[2].sizeText == "20×15 см, 2 м", "size: beam \(summaryList[2].sizeText)")
    check(summaryList[3].sizeText == "90 см, подъём 30 см", "size: arch \(summaryList[3].sizeText)")
    check(PlanFeature(kind: .niche, width: 0.6, depth: 0.2, height: 0.5).sizeText == "60×50 см, глубина 20 см", "size: niche")
    check(PlanFeature(kind: .cornice, height: 0.08, length: 3.6).sizeText == "3,6 м, высота 8 см", "size: cornice")
    check(PlanFeature(kind: .box).displayTitle == "Короб" && PlanFeature(kind: .box, title: "Короб под стояк").displayTitle == "Короб под стояк", "title")
    check(PlanFeature(kind: .beam).group == .ceiling && PlanFeature(kind: .riser).group == .engineering, "groups")

    // Номер стены по месту и направлению.
    let numbered = PlanWalls.numbered(detailPlan)
    let top = numbered.first { abs($0.start.y) < 1e-9 && abs($0.end.y) < 1e-9 }?.number
    check(PlanFeatures.wallNumber(at: pt(5.85, 0.125), in: detailPlan) == top, "wall number at a point")
    check(PlanFeatures.wallNumber(at: pt(3, 2.5), in: detailPlan) == nil, "wall number: far from walls — none")
    // Короб в углу смотрит от верхней стены — его стена верхняя, хотя правая тоже рядом.
    check(PlanFeatures.wallNumber(at: pt(5.9, 0.1), facing: pt(0, 1), walls: numbered) == top, "wall number: by facing")
}

// Переводы координат: комната повёрнута и сдвинута (normalize), PlanCleanup — детали едут со стенами, номера стен новые.
do {
    let skew = [pt(0.02, 0), pt(6, 0.03), pt(6.01, 5), pt(0, 4.98)]
    var plan = room(skew, walls(skew))
    plan.features = [PlanFeature(kind: .box, wall: 1, center: pt(5.85, 0.14), rotation: 0, width: 0.3, depth: 0.25, height: 2.7, bottom: 0, source: .lidar)]
    let (clean, _) = PlanCleanup.clean(plan)
    if let box = clean.features.first, let c = box.center {
        check(clean.features.count == 1, "cleanup keeps details")
        check(clean.contains(c), "cleanup: box inside the clean room")
        near(box.width ?? 0, 0.3, 1e-9, "cleanup: sizes untouched")
        check(box.wall != nil, "cleanup: wall number kept")
    } else { check(false, "cleanup keeps the box with its place") }
}

// MARK: - Скаты, скошенные короба, формы арок, перепад пола у двери, геометрия помещения, объёмы

extension TestMesh {
    /// Прямоугольник, сдвинутый по нормали на `bump(точка)`, м (горб или яма пола, завал стены, стена не по линии плана).
    mutating func warped(_ o: SIMD3<Double>, _ a: SIMD3<Double>, _ b: SIMD3<Double>, normal n: SIMD3<Double>, step: Double = 0.05,
                         skip: (SIMD3<Double>) -> Bool = { _ in false }, bump: (SIMD3<Double>) -> Double) {
        let na = max(1, Int(((a * a).sum().squareRoot() / step).rounded(.up))), nb = max(1, Int(((b * b).sum().squareRoot() / step).rounded(.up)))
        let da = a / Double(na), db = b / Double(nb)
        for i in 0..<na {
            for j in 0..<nb {
                let p00 = o + da * Double(i) + db * Double(j)
                if skip(p00 + da * 0.5 + db * 0.5) { continue }
                let base = UInt32(vertices.count)
                for corner in [p00, p00 + da, p00 + db, p00 + da + db] {
                    let q = corner + n * (jitter() + bump(corner))
                    vertices.append(SIMD3<Float>(Float(q.x), Float(q.z), Float(q.y)))
                    normals.append(SIMD3<Float>(Float(n.x), Float(n.z), Float(n.y)))
                }
                faces += [base, base + 1, base + 2, base + 1, base + 3, base + 2]
            }
        }
    }
}

// Мансарда 5 × 4, потолок 2,7: у верхней стены (y = 0) колено 1,2 м, от него скат под 45° до потолка (заложение 1,5 м).
do {
    let outline = [pt(0, 0), pt(5, 0), pt(5, 4), pt(0, 4)]
    let plan = room(outline, walls(outline))
    var mesh = TestMesh()
    let roofLine = { (y: Double) -> Double in min(2.7, 1.2 + y) }
    mesh.shell(5, 4, 2.7) { surface, p in
        switch surface {
        case "top": return p.z > 1.2
        case "left", "right": return p.z > roofLine(p.y)
        case "ceiling": return p.y < 1.5
        default: return false
        }
    }
    let n = 1 / 2.0.squareRoot()
    mesh.quad(v3(0, 0, 1.2), v3(5, 0, 0), v3(0, 1.5, 1.5), normal: v3(0, n, -n))
    let analysis = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plan, floorY: 0)
    let found = analysis.features
    let slopes = found.filter { $0.kind == .slopedCeiling }
    check(slopes.count == 1, "attic: one slope, got [\(kinds(found))]")
    check(!found.contains { [.beam, .crossbar, .ceilingBox, .ceilingLevel, .cornice].contains($0.kind) }, "attic: slope is not a beam or a box: [\(kinds(found))]")
    if let slope = slopes.first, let c = slope.center {
        near(slope.width ?? 0, 5, 0.06, "attic: slope width along the eave")
        near(slope.depth ?? 0, 1.5, 0.05, "attic: slope run")
        near(slope.height ?? 0, 1.5, 0.05, "attic: slope rise")
        near(slope.bottom ?? 0, 1.2, 0.03, "attic: eave (knee wall) height")
        near(slope.slopeAngle ?? 0, 45, 1.5, "attic: slope angle")
        near(c.y, 0.75, 0.04, "attic: slope centre y")
        check(slope.wall == wallNumberAt(plan, 2.5, 0), "attic: the slope sits on the knee wall")
        // +y детали — вверх по скату: от колена (y = 0) в комнату.
        let up = PlanPoint(x: -sin(slope.rotation), y: cos(slope.rotation))
        near(up.y, 1, 0.02, "attic: +y of the slope points up the slope")
        check(slope.sizeText.contains("45°"), "attic: size text shows the angle — \(slope.sizeText)")
        var withSlope = plan
        withSlope.features = [slope]
        // Над скатом не воздух: 5 · 1,5 · (2,7 − 1,2 − 0,75) = 5,625 м³.
        near(slope.volume(ceiling: 2.7) ?? 0, 5.625, 0.35, "attic: volume above the slope")
        near(withSlope.airVolume, 5 * 4 * 2.7 - 5.625, 0.4, "attic: air volume without the space above the slope")
        let x = PlanFeatures.extras(withSlope)
        // Потолок: скат длиннее своего заложения (√2 · 1,5 − 1,5) · 5 ≈ 3,1 м² отделки сверх плоского потолка.
        near(x.ceilingArea, 5 * (1.5 * 2.0.squareRoot() - 1.5), 0.25, "attic: sloped ceiling adds its own area")
        check(x.wallArea < 0, "attic: knee wall and gables are lower than the room — less wall: \(x.wallArea)")
    }
    if let survey = analysis.survey {
        near(survey.height ?? 0, 2.7, 0.02, "attic: room height under the flat ceiling")
        check(survey.ceiling != nil, "attic: flat part of the ceiling measured")
    } else { check(false, "attic: survey") }
}

// Скошенный короб в углу (стояк): грань наискосок от (3,65; 0) до (4; 0,25), от пола до потолка.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    let plan = room(outline, walls(outline))
    func inBevel(_ p: SIMD3<Double>) -> Bool {
        let along: Double = (p.x - 3.65) / 0.35, across: Double = p.y / 0.25
        return along > across
    }
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, p in
        switch surface {
        case "top": return p.x > 3.65
        case "right": return p.y < 0.25
        case "floor", "ceiling": return inBevel(p)
        default: return false
        }
    }
    let face = v3(-0.25, 0.35, 0) / (0.25 * 0.25 + 0.35 * 0.35).squareRoot()
    mesh.quad(v3(3.65, 0, 0), v3(0.35, 0.25, 0), v3(0, 0, 2.7), normal: face, step: 0.025)
    let found = ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: plan, floorY: 0)
    let boxes = found.filter { $0.kind == .box }
    check(boxes.count == 1 && found.count == 1, "bevel: one corner box, got [\(kinds(found))]")
    if let box = boxes.first, let rect = box.planRect {
        check(box.shape?.isBevel == true, "bevel: box is bevelled, shape \(String(describing: box.shape))")
        near(box.width ?? 0, 0.35, 0.03, "bevel: leg along the top wall")
        near(box.depth ?? 0, 0.25, 0.03, "bevel: leg along the right wall")
        near(box.height ?? 0, 2.7, 0.03, "bevel: floor to ceiling")
        check(box.wall == wallNumberAt(plan, 2, 0), "bevel: on the wall with the longer leg")
        let triangle = PlanFeatureShape.bevelTriangle(rect, shape: box.shape)
        near(triangle[0].distance(to: pt(4, 0)), 0, 0.03, "bevel: right angle in the room corner")
        near(triangle[1].distance(to: triangle[2]), (0.35 * 0.35 + 0.25 * 0.25).squareRoot(), 0.04, "bevel: the face across the corner")
        near(box.volume(ceiling: 2.7) ?? 0, 0.35 * 0.25 / 2 * 2.7, 0.03, "bevel: half the box volume")
        var withBox = plan
        withBox.features = [box]
        let x = PlanFeatures.extras(withBox)
        near(x.floorTaken, 0.35 * 0.25 / 2, 0.01, "bevel: floor under the triangle")
        // Отделывается гипотенуза вместо двух катетов: 2,7 · (0,43 − 0,35 − 0,25).
        near(x.wallArea, 2.7 * ((0.35 * 0.35 + 0.25 * 0.25).squareRoot() - 0.6), 0.1, "bevel: wall area — face instead of two legs")
        check(box.sizeText.hasPrefix("скошенный"), "bevel: size text — \(box.sizeText)")
    }
}

// Угол, скруглённый сеткой (полоса наискосок с катетами 7 см от пола до потолка, как у ARKit), — не короб.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    let plan = room(outline, walls(outline))
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, p in
        switch surface {
        case "top": return p.x > 3.93
        case "right": return p.y < 0.07
        default: return false
        }
    }
    let face = v3(-1, 1, 0) / 2.0.squareRoot()
    mesh.quad(v3(3.93, 0, 0), v3(0.07, 0.07, 0), v3(0, 0, 2.7), normal: face, step: 0.025)
    let found = ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: plan, floorY: 0)
    check(found.isEmpty, "rounded corner: no box, got [\(kinds(found))]")
}

// Формы арок по профилю свода: полукруг, эллипс, лучковая, «романтика», трапеция, полуарка.
do {
    var seed: UInt64 = 5
    func noise() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return (Double(seed >> 11) / Double(UInt64(1) << 53) - 0.5) * 0.004
    }
    func profile(_ shape: PlanFeature.Shape, a: Double, rise: Double, radius: Double? = nil, spring: Double = 2.0) -> ([Double], [Double]) {
        var xs: [Double] = [], ps: [Double] = []
        var x = -a + 0.04
        while x <= a - 0.04 {
            xs.append(x)
            ps.append(spring + ArchProfile.lift(x, shape: shape, halfWidth: a, rise: rise, radius: radius) + noise())
            x += 0.025
        }
        return (xs, ps)
    }
    let cases: [(PlanFeature.Shape, Double, Double, Double?, Set<PlanFeature.Shape>)] = [
        (.semicircle, 0.45, 0.45, nil, [.semicircle]),
        (.ellipse, 0.6, 0.35, nil, [.ellipse]),
        (.segmental, 0.6, 0.2, nil, [.segmental]),
        (.romance, 0.7, 0.3, 0.3, [.romance]),
        (.trapezoid, 0.6, 0.25, 0.25, [.trapezoid]),
        (.halfArchStart, 0.45, 0.4, 0.9, [.halfArchStart]),
        (.halfArchEnd, 0.45, 0.4, 0.9, [.halfArchEnd]),
    ]
    for (shape, a, rise, radius, accepted) in cases {
        let (xs, ps) = profile(shape, a: a, rise: rise, radius: radius)
        guard let fit = FeatureScan.fitArch(xs, ps, half: a) else { check(false, "arch \(shape): fitted"); continue }
        check(accepted.contains(fit.shape), "arch \(shape): recognised, got \(fit.shape)")
        near(fit.rise, rise, 0.03, "arch \(shape): rise")
        near(fit.spring, 2.0, 0.03, "arch \(shape): spring")
        if let radius, accepted.contains(fit.shape) { near(fit.radius ?? 0, radius, 0.06, "arch \(shape): corner size") }
    }
    near(ArchProfile.length(shape: .semicircle, halfWidth: 0.5, rise: 0.5, radius: nil), Double.pi * 0.5, 0.002, "arch: semicircle length")
    near(ArchProfile.area(shape: .semicircle, halfWidth: 0.5, rise: 0.5, radius: nil), Double.pi * 0.25 / 2, 0.002, "arch: semicircle area")
    near(ArchProfile.length(shape: .trapezoid, halfWidth: 0.6, rise: 0.2, radius: 0.2), 0.8 + 2 * (0.08).squareRoot(), 0.003, "arch: trapezoid length")
    near(ArchProfile.area(shape: .trapezoid, halfWidth: 0.6, rise: 0.2, radius: 0.2), 0.2 * 1.2 - 0.2 * 0.2, 0.002, "arch: trapezoid area")
    // Из профиля: точки от +a до −a, пята и замок на своих местах.
    let curve = ArchProfile.curve(shape: .romance, halfWidth: 0.6, spring: 2.0, rise: 0.3, radius: 0.25, steps: 24)
    check(curve.count == 25 && abs(curve[0].x - 0.6) < 1e-9 && abs(curve[24].x + 0.6) < 1e-9, "arch: curve from +a to −a")
    near(curve[0].y, 2.0, 1e-9, "arch: curve starts at the spring")
    near(curve[12].y, 2.3, 1e-9, "arch: curve reaches the crown")
    // Без записанной формы — как раньше: высокая — эллипс, низкая — лучковая.
    check(ArchProfile.resolved(nil, halfWidth: 0.5, rise: 0.5) == .ellipse && ArchProfile.resolved(nil, halfWidth: 0.5, rise: 0.2) == .segmental, "arch: legacy shape")
}

// Арка в проёме комнаты: «романтика» в стене толщиной 25 см — форма и толщина свода (откос под отделку).
do {
    let outline = [pt(0, 0), pt(5, 0), pt(5, 4), pt(0, 4)]
    var opening = PlanSegment(kind: .opening, start: pt(0, 2.6), end: pt(0, 1.2), height: 2.1)
    opening.elevation = 0
    let plan = room(outline, walls(outline) + [opening])
    let crown = { (y: Double) -> Double in 2.1 + ArchProfile.lift(y - 1.9, shape: .romance, halfWidth: 0.7, rise: 0.3, radius: 0.3) }
    var mesh = TestMesh()
    mesh.shell(5, 4, 2.7, wallStep: 0.025) { surface, p in
        surface == "left" && within(p.y, 1.2, 2.6) && p.z < crown(p.y)
    }
    // Свод в толще стены: полоски по 2,5 см лицом вниз от x = 0 до x = −0,25.
    var y = 1.2
    while y < 2.6 - 1e-9 {
        mesh.quad(v3(0, y, crown(y + 0.0125)), v3(-0.25, 0, 0), v3(0, 0.025, 0), normal: v3(0, 0, -1), step: 0.025)
        y += 0.025
    }
    let found = ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: plan, floorY: 0)
    let arch = found.first { $0.kind == .arch }
    check(arch != nil, "romance arch: found [\(kinds(found))]")
    if let arch {
        check(arch.shape == .romance, "romance arch: shape \(String(describing: arch.shape))")
        near(arch.height ?? 0, 0.3, 0.04, "romance arch: rise")
        near(arch.bottom ?? 0, 2.1, 0.04, "romance arch: spring")
        near(arch.radius ?? 0, 0.3, 0.08, "romance arch: corner")
        near(arch.depth ?? 0, 0.25, 0.04, "romance arch: soffit depth = wall thickness")
        var withArch = plan
        withArch.features = [arch]
        let x = PlanFeatures.extras(withArch)
        let edge = ArchProfile.length(shape: .romance, halfWidth: 0.7, rise: arch.height ?? 0.3, radius: arch.radius)
        near(x.archEdge, 2 * edge, 0.15, "romance arch: arch corner profile on both faces along the curve")
        check(arch.sizeText.hasPrefix("романтика"), "romance arch: size text — \(arch.sizeText)")
    }
}

// Перепад пола в двери: за дверью пол на 4 см выше (плитка коридора и ламинат комнаты); в углу комнаты пол ниже на 5 см.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var door = PlanSegment(kind: .door, start: pt(1.9, 3), end: pt(1.0, 3), height: 2.05)
    door.elevation = 0
    let plan = room(outline, walls(outline) + [door])
    var mesh = TestMesh()
    let sunken = { (p: SIMD3<Double>) -> Bool in within(p.x, 2.8, 3.9) && within(p.y, 0.1, 1.2) }
    mesh.shell(4, 3, 2.7) { surface, p in
        switch surface {
        case "bottom": return within(p.x, 1.0, 1.9) && p.z < 2.05
        case "floor": return sunken(p)
        default: return false
        }
    }
    mesh.quad(v3(0.8, 3.0, 0.04), v3(1.3, 0, 0), v3(0, 1.3, 0), normal: v3(0, 0, 1))      // пол за дверью
    mesh.quad(v3(2.8, 0.1, -0.05), v3(1.1, 0, 0), v3(0, 1.1, 0), normal: v3(0, 0, 1))     // утопленная зона
    mesh.quad(v3(2.8, 0.1, -0.05), v3(1.1, 0, 0), v3(0, 0, 0.05), normal: v3(0, 1, 0))
    mesh.quad(v3(2.8, 1.2, -0.05), v3(1.1, 0, 0), v3(0, 0, 0.05), normal: v3(0, -1, 0))
    let found = ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: plan, floorY: 0)
    let threshold = found.first { $0.kind == .threshold }
    check(threshold != nil, "door level: found [\(kinds(found))]")
    if let threshold, let c = threshold.center {
        near(threshold.height ?? 0, 0.04, 0.006, "door level: 4 cm")
        check(threshold.note == "за проёмом пол выше", "door level: higher beyond — \(threshold.note ?? "—")")
        check(threshold.opening == door.id, "door level: belongs to the door")
        near(c.x, 1.45, 0.02, "door level: in the doorway")
        check(threshold.sizeText.contains("перепад 4 см"), "door level: size text — \(threshold.sizeText)")
    }
    let low = found.first { $0.kind == .step && ($0.bottom ?? 0) < 0 }
    check(low != nil, "sunken floor: found [\(kinds(found))]")
    if let low {
        near(low.height ?? 0, 0.05, 0.01, "sunken floor: 5 cm lower")
        near(low.width ?? 0, 1.1, 0.06, "sunken floor: width")
        var withLow = plan
        withLow.features = [low]
        near(PlanFeatures.extras(withLow).volumeAdded, 1.1 * 1.1 * 0.05, 0.015, "sunken floor: adds air volume")
        check(low.sizeText.contains("ниже пола"), "sunken floor: size text — \(low.sizeText)")
    }
}

// Геометрия помещения 1: пол с уклоном 3 мм на метр (к −x), левая стена завалена верхом в комнату на 2 см, верхняя стена
// идёт не по линии плана (3 см на 4 м) — углы 89,6° и 90,4°.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    let plan = room(outline, walls(outline))
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, _ in surface == "floor" || surface == "left" || surface == "top" }
    mesh.warped(v3(0, 0, 0), v3(4, 0, 0), v3(0, 3, 0), normal: v3(0, 0, 1)) { 0.003 * $0.x }
    mesh.warped(v3(0, 0, 0), v3(0, 3, 0), v3(0, 0, 2.7), normal: v3(1, 0, 0)) { 0.02 * $0.z / 2.7 }
    mesh.warped(v3(0, 0, 0), v3(4, 0, 0), v3(0, 0, 2.7), normal: v3(0, 1, 0)) { 0.03 * $0.x / 4 }
    let analysis = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plan, floorY: 0)
    check(!analysis.features.contains { $0.kind == .step || $0.kind == .podium }, "survey: a sloping floor is not a step [\(kinds(analysis.features))]")
    guard let survey = analysis.survey, let floor = survey.floor else { check(false, "survey: measured"); fatalError() }
    near(floor.slope, 0.003, 0.0006, "survey: floor slope")
    near(cos(floor.direction), -1, 0.02, "survey: floor goes down towards −x")
    near(floor.range, 0.003 * 3.6, 0.003, "survey: floor height range")
    check(floor.flatness <= 0.002, "survey: a plane floor is flat under the straightedge — \(floor.flatness)")
    near(floor.fillMean, 0.003 * 1.8, 0.002, "survey: mean layer to level")
    check(floor.coverage > 0.8, "survey: floor coverage \(floor.coverage)")
    near(survey.height ?? 0, 2.7 - 0.006, 0.01, "survey: room height")
    let numbers = PlanWalls.numbered(plan)
    func wallAt(_ x: Double, _ y: Double) -> RoomSurvey.Wall? {
        let number = wallNumberAt(plan, x, y)
        return survey.walls.first { $0.number == number }
    }
    check(survey.walls.count == numbers.count, "survey: every wall measured (\(survey.walls.count))")
    if let left = wallAt(0, 1.5) {
        near(left.plumb, 0.02, 0.004, "survey: left wall leans in by 2 cm")
        near(left.fillMean, 0.01, 0.003, "survey: left wall — mean plaster to plumb")
        check(left.flatness <= 0.003, "survey: left wall is flat, only leaning — \(left.flatness)")
        check(RoomSurvey.grade(wall: left) == .poor, "survey: 2 cm lean is poor")
    } else { check(false, "survey: left wall") }
    if let right = wallAt(4, 1.5) {
        near(right.plumb, 0, 0.003, "survey: right wall plumb")
        check(RoomSurvey.grade(wall: right) == .good, "survey: right wall is good (\(right.plumb), \(right.range))")
    }
    let topNumber = wallNumberAt(plan, 2, 0), leftNumber = wallNumberAt(plan, 0, 1.5), rightNumber = wallNumberAt(plan, 4, 1.5)
    let leftCorner = survey.corners.first { Set($0.walls) == Set([topNumber, leftNumber].compactMap { $0 }) }
    let rightCorner = survey.corners.first { Set($0.walls) == Set([topNumber, rightNumber].compactMap { $0 }) }
    check(survey.corners.count == 4, "survey: four corners, got \(survey.corners.count)")
    near(leftCorner?.angle ?? 0, 90 - atan(0.0075) * 180 / Double.pi, 0.15, "survey: corner at (0, 0)")
    near(rightCorner?.angle ?? 0, 90 + atan(0.0075) * 180 / Double.pi, 0.15, "survey: corner at (4, 0)")
    let lines = survey.lines()
    check(lines.contains { $0.id == "floor" } && lines.contains { $0.id == "corners" } && lines.contains { $0.id == "height" }, "survey: summary lines")
    check(lines.first { $0.id == "wall\(leftNumber ?? 0)" }?.value.contains("верх в комнату") == true, "survey: left wall line — lean in")
    check(survey.floorLayer(minimum: 0.03).map { abs($0 - 0.0354) < 0.003 } == true, "survey: screed layer")
    // Сохраняется в плане и едет с ним (нормализация и поворот).
    var saved = plan
    saved.survey = survey
    let data = try! JSONEncoder().encode(saved)
    let back = try! JSONDecoder().decode(FloorPlan.self, from: data)
    check(back.survey == survey, "survey: saved with the plan")
    let turned = survey.mapped({ PlanPoint(x: -$0.y, y: $0.x) }, turn: Double.pi / 2)
    near(sin(turned.floor?.direction ?? 0), -1, 0.02, "survey: slope direction turns with the plan")
    if let grid = turned.floor?.grid, let original = survey.floor?.grid {
        let a = original.center(2, 3), b = grid.center(2, 3)
        near(b.distance(to: PlanPoint(x: -a.y, y: a.x)), 0, 1e-9, "survey: floor map turns with the plan")
    }
    // План повернули на 180°: номера стен у геометрии — по месту, завал остаётся у той же (теперь правой) стены.
    let half = { (p: PlanPoint) -> PlanPoint in PlanPoint(x: 4 - p.x, y: 3 - p.y) }
    let flipped = room(outline.map(half), walls(outline).map { PlanSegment(kind: .wall, start: half($0.start), end: half($0.end), height: 2.7) })
    let moved = survey.mapped(half, turn: Double.pi).renumbered(in: flipped)
    let leaning = moved.walls.first { $0.number == wallNumberAt(flipped, 4, 1.5) }
    near(leaning?.plumb ?? 0, 0.02, 0.004, "survey: the leaning wall keeps its lean under its new number")
    check(Set(moved.walls.map(\.number)) == Set(survey.walls.map(\.number)), "survey: renumbered walls are still all walls")
    check(survey.renumbered(in: plan) == survey, "survey: renumbering in place changes nothing")
}

// Геометрия помещения 2: горб пола 10 мм у (1,2; 1,5), яма 8 мм у (3; 1,5) — не ступени, место и перепад.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    let plan = room(outline, walls(outline))
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, _ in surface == "floor" }
    mesh.warped(v3(0, 0, 0), v3(4, 0, 0), v3(0, 3, 0), normal: v3(0, 0, 1)) { p in
        let bump = max(0, 1 - (pow(p.x - 1.2, 2) + pow(p.y - 1.5, 2)) / 0.25), dip = max(0, 1 - (pow(p.x - 3, 2) + pow(p.y - 1.5, 2)) / 0.25)
        return 0.01 * bump - 0.008 * dip
    }
    mesh.block(2.0, 0.6, 2.12, 0.72, 0, 0.03, ["+h", "-x", "+x", "-y", "+y"])   // тапок 12 × 12 × 3 см — не горб
    let analysis = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plan, floorY: 0)
    check(analysis.features.isEmpty, "bumpy floor: no details [\(kinds(analysis.features))]")
    if let floor = analysis.survey?.floor {
        check(within(floor.range, 0.012, 0.02), "bumpy floor: range \(floor.range)")
        check(floor.flatness >= 0.006, "bumpy floor: gap under the straightedge \(floor.flatness)")
        check((floor.bump?.distance(to: pt(1.2, 1.5)) ?? 9) < 0.3, "bumpy floor: hump place \(String(describing: floor.bump))")
        check((floor.dip?.distance(to: pt(3, 1.5)) ?? 9) < 0.3, "bumpy floor: pit place \(String(describing: floor.dip))")
        check(floor.slope < 0.001, "bumpy floor: no slope \(floor.slope)")
        check(RoomSurvey.grade(floor: floor) == .fair, "bumpy floor: grade fair")
        if let grid = floor.grid {
            let hump = (0..<grid.rows).flatMap { j in (0..<grid.columns).compactMap { i in grid.value(i, j).map { (grid.center(i, j), $0) } } }
                .max { $0.1 < $1.1 }
            check((hump?.0.distance(to: pt(1.2, 1.5)) ?? 9) < 0.3, "bumpy floor: map shows the hump")
        }
    } else { check(false, "bumpy floor: survey") }
}

// Геометрия помещения 3: Г‑образная комната — внутренний угол 270° прямой, не «сильно кривой»; эркер 135° — задуманный.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 2), pt(2, 2), pt(2, 4), pt(0, 4)]
    let plan = room(outline, walls(outline))
    let c = 2.7
    var mesh = TestMesh()
    mesh.quad(v3(0, 0, 0), v3(4, 0, 0), v3(0, 0, c), normal: v3(0, 1, 0))
    mesh.quad(v3(4, 0, 0), v3(0, 2, 0), v3(0, 0, c), normal: v3(-1, 0, 0))
    mesh.quad(v3(2, 2, 0), v3(2, 0, 0), v3(0, 0, c), normal: v3(0, -1, 0))
    mesh.quad(v3(2, 2, 0), v3(0, 2, 0), v3(0, 0, c), normal: v3(-1, 0, 0))
    mesh.quad(v3(0, 4, 0), v3(2, 0, 0), v3(0, 0, c), normal: v3(0, -1, 0))
    mesh.quad(v3(0, 0, 0), v3(0, 4, 0), v3(0, 0, c), normal: v3(1, 0, 0))
    for (h, n) in [(0.0, 1.0), (c, -1.0)] {
        mesh.quad(v3(0, 0, h), v3(4, 0, 0), v3(0, 2, 0), normal: v3(0, 0, n))
        mesh.quad(v3(0, 2, h), v3(2, 0, 0), v3(0, 2, 0), normal: v3(0, 0, n))
    }
    let analysis = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plan, floorY: 0)
    check(analysis.features.isEmpty, "L room: no details [\(kinds(analysis.features))]")
    if let survey = analysis.survey {
        check(survey.corners.count == 6, "L room: six corners, got \(survey.corners.count)")
        let inner = survey.corners.min { $0.point.distance(to: pt(2, 2)) < $1.point.distance(to: pt(2, 2)) }
        near(inner?.angle ?? 0, 270, 0.3, "L room: the inner corner is 270°")
        check(survey.corners.allSatisfy { RoomSurvey.grade(corner: $0) == .good }, "L room: all corners square — \(survey.corners.map(\.angle))")
        check(survey.lines().first { $0.id == "corners" }?.value == "все прямые", "L room: corners line")
    } else { check(false, "L room: survey") }
    let bay = RoomSurvey.Corner(walls: [1, 2], point: pt(0, 0), angle: 135.8)
    check(bay.nominal == 135 && RoomSurvey.grade(corner: bay) == .fair, "bay corner: 135° is the intended angle, 0.8° off")
    let skew = RoomSurvey.Corner(walls: [2, 3], point: pt(0, 0), angle: 92.1)
    check(RoomSurvey.grade(corner: skew) == .poor, "corner 2.1° off is poor")
    let bayLines = RoomSurvey(corners: [RoomSurvey.Corner(walls: [1, 2], point: pt(0, 0), angle: 135.2),
                                        RoomSurvey.Corner(walls: [2, 3], point: pt(1, 0), angle: 89.8)]).lines()
    check(bayLines.first { $0.id == "corners" }?.value == "без отклонений", "bay room: corners line")
}

// Объёмы деталей.
do {
    near(PlanFeature(kind: .box, width: 0.3, depth: 0.25, height: 2.7, bottom: 0).volume(ceiling: 2.7) ?? 0, 0.2025, 1e-9, "volume: box")
    near(PlanFeature(kind: .box, width: 0.3, depth: 0.25, bottom: 0).volume(ceiling: 2.5) ?? 0, 0.1875, 1e-9, "volume: box to the ceiling")
    near(PlanFeature(kind: .beam, depth: 0.2, height: 0.15, length: 2).volume(ceiling: 2.7) ?? 0, 0.06, 1e-9, "volume: beam")
    near(PlanFeature(kind: .riser, width: 0.11, bottom: 0).volume(ceiling: 2.7) ?? 0, Double.pi * 0.0121 / 4 * 2.7, 1e-9, "volume: riser")
    check(PlanFeature(kind: .socket).volume(ceiling: 2.7) == nil, "volume: socket has none")
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var plan = room(outline, walls(outline))
    near(plan.airVolume, 4 * 3 * 2.7, 1e-9, "air volume: empty room")
    plan.features = [PlanFeature(kind: .box, wall: 1, center: pt(3.85, 0.125), width: 0.3, depth: 0.25, height: 2.7, bottom: 0),
                     PlanFeature(kind: .niche, wall: 1, center: pt(2, -0.1), width: 0.6, depth: 0.2, height: 0.5, bottom: 1)]
    near(plan.airVolume, 4 * 3 * 2.7 - 0.2025 + 0.06, 1e-6, "air volume: box taken, niche added")
}

// Геометрия помещения 4: тот же скан в повёрнутой и сдвинутой системе скана — те же цифры в координатах плана.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var plan = room(outline, walls(outline))
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, _ in surface == "floor" || surface == "left" }
    mesh.warped(v3(0, 0, 0), v3(4, 0, 0), v3(0, 3, 0), normal: v3(0, 0, 1)) { 0.003 * $0.x }
    mesh.warped(v3(0, 0, 0), v3(0, 3, 0), v3(0, 0, 2.7), normal: v3(1, 0, 0)) { 0.02 * $0.z / 2.7 }
    let straight = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plan, floorY: 0).survey
    plan.placement = PlanPlacement(x: 2.5, y: -1.0, rotation: 0.6)
    let placed = ScanFeatureFinder.analyze(chunks: [mesh.chunk(placement: plan.placement, floorY: -1.4)], plan: plan, floorY: -1.4).survey
    near(placed?.floor?.slope ?? 0, straight?.floor?.slope ?? 1, 0.0004, "placed survey: floor slope")
    near(cos((placed?.floor?.direction ?? 0) - (straight?.floor?.direction ?? 1)), 1, 0.01, "placed survey: slope direction in the plan frame")
    let leftNumber = wallNumberAt(plan, 0, 1.5)
    near(placed?.walls.first { $0.number == leftNumber }?.plumb ?? 0, 0.02, 0.004, "placed survey: left wall lean")
    near(placed?.height ?? 0, straight?.height ?? 1, 0.01, "placed survey: height")
    if let a = placed?.floor?.grid, let b = straight?.floor?.grid {
        check(a.columns == b.columns && a.rows == b.rows, "placed survey: same floor map \(a.columns)×\(a.rows) vs \(b.columns)×\(b.rows)")
        near(a.center(0, 0).distance(to: b.center(0, 0)), 0, 0.05, "placed survey: same map origin on the plan")
    } else { check(false, "placed survey: floor maps") }
}

// Геометрия помещения 5: потолок не виден — ни потолка, ни высоты; пол и стены измерены.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    let plan = room(outline, walls(outline))
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, _ in surface == "ceiling" }
    let survey = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plan, floorY: 0).survey
    check(survey != nil && survey?.ceiling == nil && survey?.height == nil, "no ceiling: ceiling and height unknown")
    check(survey?.floor != nil && survey?.walls.count == 4, "no ceiling: floor and four walls measured")
    check(!(survey?.lines().contains { $0.id == "ceiling" || $0.id == "height" } ?? true), "no ceiling: no ceiling lines")
}

// Геометрия помещения 6: колонна посреди комнаты — не горб пола и не провис потолка; кладовка 1 × 0,9 м и пустой план — без падений.
do {
    let outline = [pt(0, 0), pt(5, 0), pt(5, 4), pt(0, 4)]
    var plan = room(outline, walls(outline))
    plan.columns = [PlanColumn(center: pt(2.5, 2), width: 0.4, depth: 0.4)]
    var mesh = TestMesh()
    mesh.shell(5, 4, 2.7) { surface, p in (surface == "floor" || surface == "ceiling") && abs(p.x - 2.5) < 0.2 && abs(p.y - 2) < 0.2 }
    mesh.block(2.3, 1.8, 2.7, 2.2, 0, 2.7, ["-x", "+x", "-y", "+y"])
    let survey = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plan, floorY: 0).survey
    check((survey?.floor?.range ?? 1) < 0.006 && (survey?.ceiling?.range ?? 1) < 0.006,
          "column: floor and ceiling even — \(survey?.floor?.range ?? -1), \(survey?.ceiling?.range ?? -1)")
    check(survey.map { $0.walls.allSatisfy { $0.range < 0.008 } && $0.corners.allSatisfy { RoomSurvey.grade(corner: $0) == .good } } ?? false,
          "column: walls even, corners square")
    let closet = [pt(0, 0), pt(1, 0), pt(1, 0.9), pt(0, 0.9)]
    var small = TestMesh()
    small.shell(1, 0.9, 2.5) { _, _ in false }
    check(ScanFeatureFinder.analyze(chunks: [small.chunk()], plan: room(closet, walls(closet)), floorY: 0).survey != nil, "closet: measured")
    let empty = ScanFeatureFinder.analyze(chunks: [TestMesh().chunk()], plan: room(closet, []), floorY: 0)
    check(empty.features.isEmpty && empty.survey == nil, "empty plan and mesh: nothing found, nothing measured")
}

// Геометрия помещения 7: дверь, окно с откосами и стол — стены с проёмами ровные и вертикальные, стол не горб пола.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var entry = PlanSegment(kind: .door, start: pt(1.9, 3), end: pt(1.0, 3), height: 2.05)
    entry.elevation = 0
    var window = PlanSegment(kind: .window, start: pt(1.5, 0), end: pt(2.7, 0), height: 1.4)
    window.elevation = 0.9
    let table = PlanObject(name: "Стол", center: pt(2.6, 1.6), width: 1.2, depth: 0.8, rotation: 0, height: 0.75)
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, p in
        switch surface {
        case "bottom": return within(p.x, 1.0, 1.9) && p.z < 2.05
        case "top": return within(p.x, 1.5, 2.7) && within(p.z, 0.9, 2.3)
        case "floor": return within(p.x, 2.0, 3.2) && within(p.y, 1.2, 2.0)
        default: return false
        }
    }
    mesh.quad(v3(1.5, -0.2, 0.9), v3(1.2, 0, 0), v3(0, 0, 1.4), normal: v3(0, 1, 0))
    mesh.quad(v3(1.5, -0.2, 0.9), v3(1.2, 0, 0), v3(0, 0.2, 0), normal: v3(0, 0, 1))
    mesh.quad(v3(1.5, -0.2, 2.3), v3(1.2, 0, 0), v3(0, 0.2, 0), normal: v3(0, 0, -1))
    mesh.quad(v3(1.5, -0.2, 0.9), v3(0, 0.2, 0), v3(0, 0, 1.4), normal: v3(1, 0, 0))
    mesh.quad(v3(2.7, -0.2, 0.9), v3(0, 0.2, 0), v3(0, 0, 1.4), normal: v3(-1, 0, 0))
    mesh.block(2.0, 1.2, 3.2, 2.0, 0, 0.75, ["-x", "+x", "-y", "+y", "+h"])
    let plain = room(outline, walls(outline) + [entry, window], objects: [table])
    let survey = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plain, floorY: 0).survey
    check((survey?.floor?.range ?? 1) < 0.006, "openings: floor even — \(survey?.floor?.range ?? -1)")
    check(survey.map { $0.walls.count == 4 && $0.walls.allSatisfy { $0.range < 0.008 && abs($0.plumb) < 0.004 } } ?? false,
          "openings: walls even and plumb — \(survey?.walls.map { ($0.number, $0.range, $0.plumb) } ?? [])")
}

// Геометрия помещения 8: мансарда — колено 1,2 м завалено верхом в комнату на 10 мм. Завал — на высоту колена, не
// пересчитан на 2,7 м до потолка; полные стены — на всю высоту.
do {
    let outline = [pt(0, 0), pt(5, 0), pt(5, 4), pt(0, 4)]
    let plan = room(outline, walls(outline))
    var mesh = TestMesh()
    let roofLine = { (y: Double) -> Double in min(2.7, 1.2 + y) }
    mesh.shell(5, 4, 2.7) { surface, p in
        switch surface {
        case "top": return true
        case "left", "right": return p.z > roofLine(p.y)
        case "ceiling": return p.y < 1.5
        default: return false
        }
    }
    mesh.warped(v3(0, 0, 0), v3(5, 0, 0), v3(0, 0, 1.2), normal: v3(0, 1, 0)) { 0.01 * $0.z / 1.2 }
    let n = 1 / 2.0.squareRoot()
    mesh.quad(v3(0, 0.01, 1.2), v3(5, 0, 0), v3(0, 1.5, 1.5), normal: v3(0, n, -n))
    let survey = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plan, floorY: 0).survey
    let kneeNumber = wallNumberAt(plan, 2.5, 0)
    if let knee = survey?.walls.first(where: { $0.number == kneeNumber }) {
        near(knee.plumb, 0.01, 0.003, "knee wall: lean over its own height")
        near(knee.height, 1.2, 0.21, "knee wall: measured height")
        check(RoomSurvey.grade(wall: knee) == .fair, "knee wall: 10 mm is noticeable, not severe — \(knee.plumb)")
        let line = survey?.lines().first { $0.id == "wall\(kneeNumber ?? 0)" }
        check(line?.value.contains("на высоту") == true, "knee wall: the line says over what height — \(line?.value ?? "")")
    } else { check(false, "knee wall: measured") }
    let full = survey?.walls.filter { $0.number != kneeNumber } ?? []
    check(!full.isEmpty && full.allSatisfy { abs($0.height - 2.7) < 0.03 }, "attic: full-height walls over the room height — \(full.map(\.height))")
    check(survey?.lines().filter { $0.value.contains("на высоту") }.count == 1, "attic: only the knee wall line names its height")
}

// Геометрия помещения 9: потолок провис посередине на 15 мм, левая стена — «бочка» в комнату на 12 мм, правая —
// вогнута на 12 мм. Правило 2 м видит и впадину, и горб (на горбе правило качается — просвет у концов).
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    let plan = room(outline, walls(outline))
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, _ in surface == "ceiling" || surface == "left" || surface == "right" }
    func dome(_ u: Double, _ v: Double) -> Double { max(0, 1 - u * u) * max(0, 1 - v * v) }
    mesh.warped(v3(0, 0, 2.7), v3(4, 0, 0), v3(0, 3, 0), normal: v3(0, 0, -1)) { 0.015 * dome(($0.x - 2) / 2, ($0.y - 1.5) / 1.5) }
    mesh.warped(v3(0, 0, 0), v3(0, 3, 0), v3(0, 0, 2.7), normal: v3(1, 0, 0)) { 0.012 * dome(($0.y - 1.5) / 1.5, ($0.z - 1.35) / 1.35) }
    mesh.warped(v3(4, 0, 0), v3(0, 3, 0), v3(0, 0, 2.7), normal: v3(-1, 0, 0)) { -0.012 * dome(($0.y - 1.5) / 1.5, ($0.z - 1.35) / 1.35) }
    let survey = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plan, floorY: 0).survey
    if let ceiling = survey?.ceiling {
        check(ceiling.flatness >= 0.004, "sagging ceiling: gap under the straightedge — \(ceiling.flatness)")
    } else { check(false, "sagging ceiling: measured") }
    let barrel = survey?.walls.first { $0.number == wallNumberAt(plan, 0, 1.5) }
    let hollow = survey?.walls.first { $0.number == wallNumberAt(plan, 4, 1.5) }
    check((barrel?.flatness ?? 0) >= 0.004, "barrel wall: gap under the straightedge — \(barrel?.flatness ?? -1)")
    check((hollow?.flatness ?? 0) >= 0.004, "hollow wall: gap under the straightedge — \(hollow?.flatness ?? -1)")
    check(abs((barrel?.flatness ?? 0) - (hollow?.flatness ?? 9)) < 0.003, "barrel and hollow walls: the same gap — \(barrel?.flatness ?? -1), \(hollow?.flatness ?? -1)")
    let flat = survey?.walls.filter { $0.number != barrel?.number && $0.number != hollow?.number } ?? []
    check(!flat.isEmpty && flat.allSatisfy { $0.flatness <= 0.002 }, "flat walls stay flat — \(flat.map(\.flatness))")
    // Прямо по сетке: горб 5 мм на одной клетке и выпуклая дуга — просвет как у впадины той же глубины.
    let bump: [Double?] = [0, 0, 0, 0, 0, 0.005, 0, 0, 0, 0, 0]
    near(FeatureScan.straightedge(bump, columns: 11, rows: 1, cell: 0.2), 0.005, 1e-9, "straightedge: a single bump")
    let arc: [Double?] = (0...10).map { 0.008 * (1 - pow((Double($0) - 5) / 5, 2)) }
    let pit: [Double?] = arc.map { $0.map { -$0 } }
    near(FeatureScan.straightedge(arc, columns: 11, rows: 1, cell: 0.2), 0.008, 1e-9, "straightedge: a convex arc rocks on its top")
    near(FeatureScan.straightedge(pit, columns: 11, rows: 1, cell: 0.2), 0.008, 1e-9, "straightedge: a hollow of the same depth")
}

// Средний слой штукатурки — по видимой площади стен: две короткие кривые стенки короба (0,7 м) не задают слой всей комнате.
do {
    func grid(_ cells: Int) -> RoomSurvey.Grid {
        RoomSurvey.Grid(x0: 0, y0: 0, cell: 0.2, columns: cells, rows: 13, mm: [Int16](repeating: 0, count: cells * 13))
    }
    func wall(_ number: Int, length: Double, fill: Double) -> RoomSurvey.Wall {
        RoomSurvey.Wall(number: number, plumb: 0, height: 2.7, range: 0, flatness: 0, fillMean: fill, fillMax: 2 * fill, coverage: 0.9,
                        grid: grid(Int((length / 0.2).rounded())))
    }
    var survey = RoomSurvey()
    survey.walls = [wall(1, length: 5, fill: 0.003), wall(2, length: 4, fill: 0.003), wall(3, length: 4.3, fill: 0.003),
                    wall(4, length: 0.8, fill: 0.022), wall(5, length: 0.8, fill: 0.022), wall(6, length: 3.4, fill: 0.003)]
    let layer = survey.plasterLayer(minimum: 0) ?? 0
    near(layer, (0.003 * 16.7 + 0.022 * 1.6) / 18.3, 0.0003, "plaster layer: weighted by the visible area of each wall")
    check(layer < 0.006, "plaster layer: short crooked box walls do not set the whole room — \(layer)")
}

// Геометрия помещения 9 (второе ревью): чего лидар не должен выдумывать и что должен видеть точнее.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    let plain = room(outline, walls(outline))
    // Наклонный пол (лоджия, гараж, старый пол) — не ступени: уклон в сводке лидара.
    for slope in [0.01, 0.02] {
        var mesh = TestMesh()
        mesh.shell(4, 3, 2.7) { surface, _ in surface == "floor" }
        mesh.warped(v3(0, 0, 0), v3(4, 0, 0), v3(0, 3, 0), normal: v3(0, 0, 1)) { slope * $0.x }
        let analysis = ScanFeatureFinder.analyze(chunks: [mesh.chunk()], plan: plain, floorY: 0)
        check(!analysis.features.contains { $0.kind == .step || $0.kind == .podium }, "floor sloped \(slope): no steps, got [\(kinds(analysis.features))]")
        near(analysis.survey?.floor?.slope ?? 0, slope, 0.004, "floor sloped \(slope): survey slope")
    }
    // Плавная яма 6 см — не ступень вниз (ступень вырезала бы яму из сводки, и пол вышел бы ровным).
    var pit = TestMesh()
    pit.shell(4, 3, 2.7) { surface, _ in surface == "floor" }
    pit.warped(v3(0, 0, 0), v3(4, 0, 0), v3(0, 3, 0), normal: v3(0, 0, 1)) { p in
        -0.06 * max(0, 1 - (pow(p.x - 2.5, 2) + pow(p.y - 1.5, 2)) / 0.81)
    }
    let dip = ScanFeatureFinder.analyze(chunks: [pit.chunk()], plan: plain, floorY: 0)
    check(!dip.features.contains { $0.kind == .step || $0.kind == .podium }, "smooth 6 cm pit: not a step, got [\(kinds(dip.features))]")
    check((dip.survey?.floor?.range ?? 0) > 0.03, "smooth 6 cm pit: the survey sees it, range \(dip.survey?.floor?.range ?? 0)")
    check(dip.survey?.floor.map { RoomSurvey.grade(floor: $0) } != .good, "smooth 6 cm pit: the floor is not graded flat")

    // Обычная дверь: сканер не снял откос чуть выше полосы поиска свода — не арка (был «романтика» с углом 8 × 80 см).
    var door = PlanSegment(kind: .door, start: pt(1.9, 3), end: pt(1.0, 3), height: 2.05)
    door.elevation = 0
    let doorPlan = room(outline, walls(outline) + [door])
    for gapTop in [1.25, 1.6] {
        for both in [false, true] {
            var mesh = TestMesh()
            mesh.shell(4, 3, 2.7, wallStep: 0.0125) { surface, p in
                guard surface == "bottom" else { return false }
                if within(p.x, 1.0, 1.9) && p.z < 2.05 { return true }
                return within(p.z, 1.15, gapTop) && (within(p.x, 0.96, 1.0) || (both && within(p.x, 1.9, 1.94)))
            }
            let found = ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: doorPlan, floorY: 0)
            check(!found.contains { $0.kind == .arch }, "plain door, jamb unseen up to \(gapTop)\(both ? " both sides" : ""): no arch, got [\(kinds(found))]")
        }
    }
    // Скос сеткой в одном верхнем углу двери (20 × 10 см) — не полуарка.
    var corner = TestMesh()
    corner.shell(4, 3, 2.7, wallStep: 0.0125) { surface, p in
        guard surface == "bottom", within(p.x, 1.0, 1.9), p.z < 2.05 else { return false }
        let dx = p.x - 1.0
        return !(dx < 0.2 && p.z > 2.05 - 0.1 * (1 - dx / 0.2))
    }
    let cornerFound = ScanFeatureFinder.find(chunks: [corner.chunk()], plan: doorPlan, floorY: 0)
    check(!cornerFound.contains { $0.kind == .arch }, "door with one chamfered head corner: no half arch, got [\(kinds(cornerFound))]")

    // Полукруглая арка 0,9 м, края RoomPlan на 2 см шире и на 2 см уже настоящих: края — по простенкам, форма — полукруг
    // (было: при уже — лучковая, при шире — высокий эллипс).
    let wide = [pt(0, 0), pt(5, 0), pt(5, 4), pt(0, 4)]
    for wider in [0.0, 0.02, -0.02] {
        var opening = PlanSegment(kind: .opening, start: pt(0, 2.45 + wider), end: pt(0, 1.55 - wider), height: 2.45)
        opening.elevation = 0
        let plan = room(wide, walls(wide) + [opening])
        var mesh = TestMesh()
        mesh.shell(5, 4, 2.7, wallStep: 0.0125) { surface, p in
            surface == "left" && abs(p.y - 2) < 0.45
                && p.z < 2 + ArchProfile.lift(p.y - 2, shape: .semicircle, halfWidth: 0.45, rise: 0.45, radius: nil)
        }
        let arch = ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: plan, floorY: 0).first { $0.kind == .arch }
        check(arch?.shape == .semicircle, "semicircle, RoomPlan \(wider): shape \(arch?.shape?.rawValue ?? "none")")
        near(arch?.height ?? 0, 0.45, 0.015, "semicircle, RoomPlan \(wider): rise")
        near(arch?.bottom ?? 0, 2.0, 0.015, "semicircle, RoomPlan \(wider): spring")
        check(arch?.needsCheck == false, "semicircle, RoomPlan \(wider): no check needed")
        near(arch?.width ?? 0, 0.9 + 2 * wider, 1e-6, "semicircle, RoomPlan \(wider): width stays the opening's")
    }

    // Угол кухни: под потолочным коробом (низ 2,4 м) — вертикальный короб в углу, прямоугольный и скошенный, до низа
    // потолочного короба (было: только потолочный короб).
    for bevel in [false, true] {
        var mesh = TestMesh()
        func inBevel(_ p: SIMD3<Double>) -> Bool { (p.x - 3.65) / 0.35 > p.y / 0.25 }
        mesh.shell(4, 3, 2.7) { surface, p in
            switch surface {
            case "top": return p.z > 2.4 || p.x > (bevel ? 3.65 : 3.7)
            case "right": return (p.y < 0.35 && p.z > 2.4) || p.y < 0.25
            case "left": return p.y < 0.35 && p.z > 2.4
            case "floor": return bevel ? inBevel(p) : (p.x > 3.7 && p.y < 0.25)
            case "ceiling": return p.y < 0.35
            default: return false
            }
        }
        mesh.block(0, 0, 4, 0.35, 2.4, 2.7, ["+y", "-h"])                                  // короб под потолком
        if bevel {
            let face = v3(-0.25, 0.35, 0) / (0.25 * 0.25 + 0.35 * 0.35).squareRoot()
            mesh.quad(v3(3.65, 0, 0), v3(0.35, 0.25, 0), v3(0, 0, 2.4), normal: face, step: 0.025)
        } else {
            mesh.block(3.7, 0, 4, 0.25, 0, 2.4, ["+y", "-x"])
        }
        let found = ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: plain, floorY: 0)
        let box = found.first { $0.kind == .box }
        check(found.contains { $0.kind == .ceilingBox }, "kitchen corner\(bevel ? " (bevel)" : ""): ceiling box found, got [\(kinds(found))]")
        check(box != nil, "kitchen corner\(bevel ? " (bevel)" : ""): corner box found under the ceiling box, got [\(kinds(found))]")
        near(box?.height ?? 0, 2.4, 0.04, "kitchen corner\(bevel ? " (bevel)" : ""): box up to the ceiling box")
        check((box?.shape?.isBevel ?? false) == bevel, "kitchen corner: bevel shape \(bevel)")
    }

    // Окно-раздача на кухню (низ 0,9 м), пол кухни за ним на 2 см выше — не порог.
    var hatch = PlanSegment(kind: .opening, start: pt(2.6, 3), end: pt(1.4, 3), height: 0.6)
    hatch.elevation = 0.9
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, p in surface == "bottom" && within(p.x, 1.4, 2.6) && within(p.z, 0.9, 1.5) }
    mesh.quad(v3(1.2, 3.1, 0.02), v3(1.6, 0, 0), v3(0, 1.3, 0), normal: v3(0, 0, 1))
    let hatchFound = ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: room(outline, walls(outline) + [hatch]), floorY: 0)
    check(!hatchFound.contains { $0.kind == .threshold }, "pass-through hatch: no threshold, got [\(kinds(hatchFound))]")
}

// Скат по фото (ScanDetailsProjection): у `hit` скатов нет — луч из середины рамки уходит сквозь скат в стену за ним.
do {
    /// Кадр камеры в `eye`, смотрящей на `target` (координаты скана: x, вверх, z; на плане — (x, z)), и рамка (0…1) видимой
    /// части точек `samples` — как её присылает ИИ.
    func photo(_ id: String, eye: SIMD3<Double>, target: SIMD3<Double>, samples: [SIMD3<Double>]) -> (ScanKeyframe, [Double])? {
        let w = 1440.0, h = 1920.0, fx = 1450.0
        func unit(_ a: SIMD3<Double>) -> SIMD3<Double> { a / (a * a).sum().squareRoot() }
        func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
        }
        let f = unit(target - eye), r = unit(cross(f, SIMD3(0, 1, 0))), u = cross(r, f)
        var box = [2.0, 2.0, -1.0, -1.0], seen = 0
        for p in samples {
            let d = p - eye, z = (d * f).sum()
            guard z > 0.05 else { continue }
            let x = (w / 2 + fx * (d * r).sum() / z) / w, y = (h / 2 - fx * (d * u).sum() / z) / h
            guard x >= 0, x <= 1, y >= 0, y <= 1 else { continue }
            seen += 1
            box = [min(box[0], x), min(box[1], y), max(box[2], x), max(box[3], y)]
        }
        guard seen >= 20 else { return nil }
        let frame = ScanKeyframe(id: id, jpeg: Data([1]), cameraToWorld: [r.x, r.y, r.z, 0, u.x, u.y, u.z, 0, -f.x, -f.y, -f.z, 0, eye.x, eye.y, eye.z, 1],
                                 fx: fx, fy: fx, cx: w / 2, cy: h / 2, imageWidth: w, imageHeight: h, turn: 0, look: .wall)
        return (frame, box)
    }
    /// Скат: нижний край x0…x1 на высоте 1,2 м у z = zLow, верхний — у потолка 2,7 м у z = zHigh.
    func slope(_ x0: Double, _ x1: Double, zLow: Double, zHigh: Double) -> [SIMD3<Double>] {
        (0...40).flatMap { i in
            (0...40).map { j in
                let a = Double(i) / 40, b = Double(j) / 40
                return SIMD3(x0 + (x1 - x0) * a, 1.2 + 1.5 * b, zLow + (zHigh - zLow) * b)
            }
        }
    }
    func item(_ frame: String, _ box: [Double], length: Double) -> ScanDetailItem {
        ScanDetailItem(frame: frame, kind: .slopedCeiling, title: "Скат", lengthM: length, heightM: 1.5, depthM: 2, box: box, confidence: 0.7)
    }
    // Снято в сторону колена (у y = 0): середина рамки — на стене выше ската; низ был на 0,6 м выше, длина — по рамке.
    let outline = [pt(0, 0), pt(4, 0), pt(4, 5), pt(0, 5)]
    let plan = room(outline, walls(outline))
    let sides = PlanWalls.numbered(plan)
    if let (frame, box) = photo("knee", eye: SIMD3(2, 1.45, 4), target: SIMD3(2, 1.45 + 4 * tan(10 * Double.pi / 180), 0),
                                samples: slope(0.5, 3.5, zLow: 0, zHigh: 2)) {
        let centre = ScanDetailsProjection.hit(frame, u: (box[0] + box[2]) / 2, v: (box[1] + box[3]) / 2, plan: plan, walls: sides, floorY: 0)
        var throughSlope = false
        if case .wall? = centre?.surface { throughSlope = true }
        check(throughSlope, "photo slope: the box centre ray goes through the slope to the knee wall")
        let f = ScanDetailsProjection.feature(item(frame.id, box, length: 3), frame: frame, plan: plan, walls: sides, floorY: 0)
        near(f.bottom ?? 0, 1.2, 0.05, "photo slope seen towards its knee wall: low edge")
        near(f.width ?? 0, 3, 1e-9, "photo slope seen towards its knee wall: length as the AI gave it")
        near(f.center?.y ?? 0, 1, 0.05, "photo slope seen towards its knee wall: middle half the run off the wall")
        check(f.wall == wallNumberAt(plan, 2, 0), "photo slope seen towards its knee wall: on that wall")
    } else { check(false, "photo slope: the knee-wall view sees the slope") }
    // Двускатная мансарда 6 × 4, конёк над y = 2: каждый скат снят из другой половины — два ската, а не один над коньком.
    let attic = [pt(0, 0), pt(6, 0), pt(6, 4), pt(0, 4)]
    let atticPlan = room(attic, walls(attic))
    if let (a, boxA) = photo("A", eye: SIMD3(3, 1.5, 3), target: SIMD3(3, 1.95, 1), samples: slope(0, 6, zLow: 0, zHigh: 2)),
       let (b, boxB) = photo("B", eye: SIMD3(3, 1.5, 1), target: SIMD3(3, 1.95, 3), samples: slope(0, 6, zLow: 4, zHigh: 2)) {
        let found = ScanDetailsProjection.features([item(a.id, boxA, length: 6), item(b.id, boxB, length: 6)], frames: [a, b],
                                                   plan: atticPlan, floorY: 0).filter { $0.kind == .slopedCeiling }
        check(found.count == 2, "photo gable: two slopes stay two, got \(found.count)")
        check(Set(found.compactMap(\.wall)) == Set([wallNumberAt(atticPlan, 3, 0), wallNumberAt(atticPlan, 3, 4)].compactMap { $0 }),
              "photo gable: each slope at its own knee wall")
        for f in found { near(f.bottom ?? 0, 1.2, 0.05, "photo gable: low edge") }
    } else { check(false, "photo gable: both views see their slope") }
}

// Лидар и ИИ в паре (ScanPairing): находка лидара → рамка на кадре для ИИ, ответ ИИ по номеру подсказки → вид
// и название, решения — на готовый план, вопросы человеку.
do {
    func unit3(_ a: SIMD3<Double>) -> SIMD3<Double> { a / (a * a).sum().squareRoot() }
    func cross3(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
    /// Кадр камеры в `eye`, смотрящей на `target` (скан: x, вверх, z). `portrait` — телефон вертикально: ось x датчика
    /// смотрит вниз, картинка для ИИ повёрнута (turn 1), как у ARKit.
    func camera(_ id: String, eye: SIMD3<Double>, target: SIMD3<Double>, portrait: Bool = false) -> ScanKeyframe {
        let f = unit3(target - eye)
        let back = -f
        let x: SIMD3<Double>, y: SIMD3<Double>
        if portrait {
            x = unit3(SIMD3(0, -1, 0) - f * (SIMD3(0, -1, 0) * f).sum())
            y = cross3(back, x)
        } else {
            x = unit3(cross3(f, SIMD3(0, 1, 0)))
            y = cross3(x, f)
        }
        let w = portrait ? 1920.0 : 1440.0, h = portrait ? 1440.0 : 1920.0
        return ScanKeyframe(id: id, jpeg: Data([1]), cameraToWorld: [x.x, x.y, x.z, 0, y.x, y.y, y.z, 0, back.x, back.y, back.z, 0, eye.x, eye.y, eye.z, 1],
                            fx: 1450, fy: 1450, cx: w / 2, cy: h / 2, imageWidth: w, imageHeight: h, turn: portrait ? 1 : 0, look: .wall)
    }
    /// Своя проекция точки (скан) на картинку для ИИ — независимо от ScanPairing: по осям камеры кадра и повороту.
    func project(_ p: SIMD3<Double>, _ frame: ScanKeyframe) -> (u: Double, v: Double) {
        let m = frame.cameraToWorld
        let x = SIMD3(m[0], m[1], m[2]), y = SIMD3(m[4], m[5], m[6]), back = SIMD3(m[8], m[9], m[10]), eye = SIMD3(m[12], m[13], m[14])
        let d = p - eye, depth = -(d * back).sum()
        let sx = (frame.cx + frame.fx * (d * x).sum() / depth) / frame.imageWidth
        let sy = (frame.cy - frame.fy * (d * y).sum() / depth) / frame.imageHeight
        // turn 1: картинка — кадр датчика, повёрнутый на 90° по часовой.
        return frame.turn == 1 ? (1 - sy, sx) : (sx, sy)
    }
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    let plan = room(outline, walls(outline))
    let sides = PlanWalls.numbered(plan)
    guard let south = sides.first(where: { abs($0.start.y) < 1e-9 && abs($0.end.y) < 1e-9 }) else { fatalError("no wall at y = 0") }
    let boxAlong = south.project(pt(1, 0)).along
    let box = PlanFeatureShape.place(PlanFeature(kind: .box, width: 0.32, depth: 0.28, height: 2.7, bottom: 0, source: .lidar, confidence: 0.5,
                                                 needsCheck: true), on: south, along: boxAlong)
    var beam = PlanFeature(kind: .beam, center: pt(2.5, 1.5), rotation: .pi / 2, width: 3, depth: 0.25, height: 0.2, length: 3, source: .lidar, confidence: 0.8)
    beam.bottom = 2.5
    let front = camera("front", eye: SIMD3(1.2, 1.4, 2.6), target: SIMD3(1.1, 1.3, 0))

    // Рамка на кадре — как по своей проекции восьми углов.
    if let seen = ScanPairing.frameBox(box, in: front, floorY: 0, ceiling: 2.7), let rect = box.planRect {
        let corners = rect.corners.flatMap { c in [SIMD3(c.x, 0, c.y), SIMD3(c.x, 2.7, c.y)] }.map { project($0, front) }
        let expected = [corners.map(\.u).min()!, corners.map(\.v).min()!, corners.map(\.u).max()!, corners.map(\.v).max()!]
            .map { min(1, max(0, $0)) }
        check(zip(seen.box, expected).allSatisfy { abs($0 - $1) < 0.002 }, "pair: box frame \(seen.box) ≈ \(expected)")
        check(seen.share > 0.5 && seen.share <= 1, "pair: box mostly in the frame (\(seen.share))")
        // Луч через середину рамки упирается в стену короба, у его места (место — по той же оптике, что ставит находки ИИ).
        let hit = ScanDetailsProjection.hit(front, u: (seen.box[0] + seen.box[2]) / 2, v: (seen.box[1] + seen.box[3]) / 2,
                                            plan: plan, walls: sides, floorY: 0)
        check(hit?.surface == .wall(south.number), "pair: box frame centre ray hits its wall")
        near(hit?.along ?? -9, boxAlong, 0.3, "pair: box frame centre ray near the box")
    } else { check(false, "pair: box seen from the front") }
    // Телефон вертикально: картинка повёрнута — рамка та же по своей проекции.
    let tall = camera("tall", eye: SIMD3(1.0, 1.45, 2.9), target: SIMD3(1.0, 1.35, 0), portrait: true)
    check(tall.turn == 1, "pair: portrait camera turned")
    if let seen = ScanPairing.frameBox(box, in: tall, floorY: 0, ceiling: 2.7), let rect = box.planRect {
        let corners = rect.corners.flatMap { c in [SIMD3(c.x, 0, c.y), SIMD3(c.x, 2.7, c.y)] }.map { project($0, tall) }
        let expected = [corners.map(\.u).min()!, corners.map(\.v).min()!, corners.map(\.u).max()!, corners.map(\.v).max()!]
            .map { min(1, max(0, $0)) }
        check(zip(seen.box, expected).allSatisfy { abs($0 - $1) < 0.002 }, "pair portrait: box frame \(seen.box) ≈ \(expected)")
        check(seen.box[3] - seen.box[1] > seen.box[2] - seen.box[0], "pair portrait: a tall box is tall on the picture")
        let hit = ScanDetailsProjection.hit(tall, u: (seen.box[0] + seen.box[2]) / 2, v: (seen.box[1] + seen.box[3]) / 2, plan: plan, walls: sides, floorY: 0)
        near(hit?.along ?? -9, boxAlong, 0.3, "pair portrait: frame centre ray near the box")
    } else { check(false, "pair portrait: box seen") }
    for turn in 0..<4 {
        for (u, v) in [(0.1, 0.2), (0.7, 0.4), (0.95, 0.9)] {
            let s = ScanDetailsProjection.sensorPoint(u: u, v: v, turn: turn)
            let back = ScanPairing.imagePoint(sx: s.x, sy: s.y, turn: turn)
            check(abs(back.u - u) < 1e-12 && abs(back.v - v) < 1e-12, "pair: imagePoint undoes sensorPoint (turn \(turn))")
        }
    }
    // Позади камеры, вплотную или почти за кадром — без рамки.
    let away = camera("away", eye: SIMD3(1.2, 1.4, 2.6), target: SIMD3(1.2, 1.4, 5))
    check(ScanPairing.frameBox(box, in: away, floorY: 0, ceiling: 2.7) == nil, "pair: box behind the camera — no frame")
    let side = camera("side", eye: SIMD3(1.2, 1.4, 2.6), target: SIMD3(-1.5, 1.4, 1.9))
    check(ScanPairing.frameBox(box, in: side, floorY: 0, ceiling: 2.7) == nil, "pair: box mostly out of the frame — no frame")

    // Подсказки: L1 — то, в чём лидар не уверен; находка — не больше чем на двух кадрах; своё и подтверждённое — нет.
    let ceilingView = camera("up", eye: SIMD3(2.5, 1.4, 2.8), target: SIMD3(2.5, 2.6, 1.2))
    let mine = PlanFeature(kind: .niche, wall: south.number, center: pt(3, -0.05), width: 0.6, depth: 0.1, height: 1, bottom: 0.8, source: .manual)
    var sure = box
    sure.id = UUID()
    sure.center = pt(3.2, 0.14)
    sure.confirmed = true
    let hints = ScanPairing.hints([beam, box, mine, sure], frames: [front, tall, ceilingView, away], floorY: 0, ceiling: 2.7)
    let all = hints.values.flatMap { $0 }
    check(Set(all.map(\.feature)) == Set([box.id, beam.id]), "pair hints: only lidar finds not confirmed (\(all.map(\.kind)))")
    check(all.first { $0.feature == box.id }?.id == "L1", "pair hints: the unsure box first")
    check(all.filter { $0.feature == box.id }.count <= 2, "pair hints: one find on two frames at most")
    check(hints["away"] == nil, "pair hints: nothing behind the camera")
    check(all.allSatisfy { h in all.filter { $0.id == h.id }.allSatisfy { $0.feature == h.feature } }, "pair hints: one number — one find")
    check(all.first { $0.feature == box.id }?.unsure == true && all.first { $0.feature == beam.id }?.unsure == false, "pair hints: unsure flag")
    let crowd = (0..<9).map { i -> PlanFeature in
        PlanFeatureShape.place(PlanFeature(kind: .box, width: 0.2, depth: 0.2, height: 2.7, bottom: 0, source: .lidar), on: south, along: 0.4 + Double(i) * 0.35)
    }
    let wide = camera("wide", eye: SIMD3(2, 1.4, 3.0), target: SIMD3(2, 1.3, 0))
    let crowded = ScanPairing.hints(crowd, frames: [wide], floorY: 0, ceiling: 2.7, perFrame: 6, most: 30)
    check(crowded["wide"]?.count == 6, "pair hints: six on a frame at most (\(crowded["wide"]?.count ?? 0))")
    check(ScanPairing.hints(crowd, frames: [wide], floorY: 0, ceiling: 2.7, perFrame: 6, most: 4)["wide"]?.count == 4, "pair hints: most finds")
    check(ScanPairing.size(box) == "ширина 0,32 м, глубина 0,28 м, высота 2,70 м", "pair size: box \(ScanPairing.size(box))")
    check(ScanPairing.size(beam) == "длина 3,00 м, ширина 0,25 м, опущена на 0,20 м", "pair size: beam \(ScanPairing.size(beam))")
    let arch = PlanFeature(kind: .arch, width: 0.9, height: 0.45, bottom: 2.0, source: .lidar)
    check(ScanPairing.size(arch) == "ширина 0,90 м, подъём 0,45 м, пята на высоте 2,00 м", "pair size: arch \(ScanPairing.size(arch))")

    // Запрос: подсказки — у своих кадров.
    let body = ScanDetailsRequest.body(frames: [front, ceilingView], room: ScanDetailsRoom(name: "Тест", ceilingHeight: 2.7, walls: 4), floorY: 0,
                                       language: "ru", hints: hints)
    let sent = (body["frames"] as? [[String: Any]]) ?? []
    let frontHints = sent.first { $0["id"] as? String == "front" }?["lidar"] as? [[String: Any]]
    check(frontHints?.first?["id"] as? String == "L1" && frontHints?.first?["kind"] as? String == "box", "pair request: hint id and kind")
    check((frontHints?.first?["box"] as? [Double])?.count == 4 && frontHints?.first?["unsure"] as? Bool == true, "pair request: hint box and unsure")
    check(frontHints?.first?["size"] as? String == ScanPairing.size(box), "pair request: hint size")
    let plain = ScanDetailsRequest.body(frames: [front], room: ScanDetailsRoom(name: "Тест", ceilingHeight: 2.7, walls: 4), floorY: 0, language: "ru")
    check(((plain["frames"] as? [[String: Any]])?.first?["lidar"]) == nil, "pair request: no hints — no lidar key")

    // Ответ: по номеру — решение, повтор о той же находке и чужой номер — по рамке; старый сервер — без решений.
    let json = """
    {"items": [
      {"frame": "front", "kind": "riser", "title": "Стояк в коробе", "lidar": "L1", "confidence": 0.9},
      {"frame": "front", "kind": "box", "title": "Короб", "lidar": "L1", "confidence": 0.6},
      {"frame": "up", "kind": "ceilingBox", "title": "Короб на потолке", "lidar": "L2", "confidence": 0.8},
      {"frame": "front", "kind": "socket", "title": "Розетка", "lidar": "", "count": 2, "confidence": 0.7},
      {"frame": "front", "kind": "beam", "title": "Балка", "lidar": "L77", "confidence": 0.7}
    ], "rejected": ["L3"]}
    """
    if let reply = try? ScanDetailsAnswer.reply(Data(json.utf8)) {
        check(reply.rejected == ["L3"] && reply.items.count == 5 && reply.items[0].lidar == "L1" && reply.items[3].lidar == nil,
              "pair answer: decoded")
        let third = PlanFeature(kind: .box, center: pt(3.5, 0.2), width: 0.4, depth: 0.4, height: 2.7, bottom: 0, source: .lidar)
        let fake: [String: [ScanLidarHint]] = [
            "front": [ScanLidarHint(id: "L1", feature: box.id, kind: .box, size: "", box: [0.1, 0.1, 0.3, 0.9], unsure: true),
                      ScanLidarHint(id: "L3", feature: third.id, kind: .box, size: "", box: [0.6, 0.1, 0.8, 0.9], unsure: false)],
            "up": [ScanLidarHint(id: "L2", feature: beam.id, kind: .beam, size: "", box: [0.2, 0.2, 0.8, 0.5], unsure: false)],
        ]
        let result = ScanPairing.verdicts(reply, hints: fake)
        check(result.verdicts[box.id] == ScanPairVerdict(answer: .other(.riser), title: "Стояк в коробе", note: nil, confidence: 0.9),
              "pair answer: the most sure line is the verdict")
        check(result.verdicts[beam.id]?.answer == .other(.ceilingBox), "pair answer: beam → ceiling box")
        check(result.verdicts[third.id]?.answer == .rejected, "pair answer: rejected")
        check(result.unpaired.map(\.title) == ["Короб", "Розетка", "Балка"], "pair answer: the rest by frame (\(result.unpaired.map(\.title)))")
        let old = ScanPairing.verdicts(ScanDetailsReply(items: reply.items, rejected: nil), hints: fake)
        check(old.verdicts.isEmpty && old.unpaired.count == 5, "pair answer: a server without hints — all by frame")

        // Решения → находки: место и размер — лидара.
        let applied = ScanPairing.applied([box, beam, third, sure, mine], verdicts: result.verdicts)
        let a0 = applied[0], a1 = applied[1], a2 = applied[2]
        check(a0.kind == .box && a0.title == "Стояк в коробе" && a0.center == box.center && a0.width == box.width,
              "pair applied: riser in a box keeps the box, AI title")
        check(a1.kind == .ceilingBox && a1.title == "Короб на потолке" && a1.length == beam.length && a1.center == beam.center,
              "pair applied: beam → ceiling box with lidar size")
        check(a2.kind == .box && a2.needsCheck && a2.note == ScanPairing.furnitureNote, "pair applied: rejected → check, furniture note")
        check(applied[3] == sure && applied[4] == mine, "pair applied: confirmed and own untouched")
    } else { check(false, "pair answer: decodes") }
    let plainAnswer = try? ScanDetailsAnswer.reply(Data(#"{"items": [{"frame": "a", "kind": "box", "title": "Короб"}]}"#.utf8))
    check(plainAnswer?.rejected == nil && plainAnswer?.items.first?.lidar == nil, "pair answer: old server — no rejected")

    func verdict(_ answer: ScanPairVerdict.Answer, _ confidence: Double = 0.8, title: String? = nil) -> ScanPairVerdict {
        ScanPairVerdict(answer: answer, title: title, note: nil, confidence: confidence)
    }
    check(ScanPairing.reading(.box, verdict(.same)) == .agree, "pair reading: same")
    check(ScanPairing.reading(.box, verdict(.other(.protrusion))) == .adopt(.protrusion), "pair reading: box → protrusion")
    check(ScanPairing.reading(.box, verdict(.other(.protrusion), 0.4)) == .disagree, "pair reading: unsure AI — ask")
    check(ScanPairing.reading(.box, verdict(.other(.pipe))) == .keep, "pair reading: pipe in a box")
    check(ScanPairing.reading(.box, verdict(.other(.beam))) == .disagree, "pair reading: other body — ask")
    check(ScanPairing.reading(.box, verdict(.other(.other))) == .disagree, "pair reading: something else — ask")
    check(ScanPairing.reading(.ledge, verdict(.other(.radiatorBox))) == .adopt(.radiatorBox), "pair reading: ledge → radiator box")
    check(ScanPairing.reading(.step, verdict(.other(.podium))) == .adopt(.podium), "pair reading: step → podium")
    check(ScanPairing.reading(.arch, verdict(.rejected)) == .furniture, "pair reading: rejected")
    let agreed = ScanPairing.applied(box, verdict(.same, 0.95, title: "Короб под стояк"))
    check(agreed.kind == .box && agreed.confidence == 0.95 && agreed.title == "Короб под стояк" && agreed.needsCheck, "pair applied: agree keeps the size check")
    let argued = ScanPairing.applied(box, verdict(.other(.other), 0.9, title: "Встроенный шкаф"))
    check(argued.kind == .box && argued.needsCheck && argued.note == "Встроенный шкаф", "pair applied: disagree — check, AI name in the note")

    // После скана поиск по полной сетке находит те же детали с новыми id: решения переходят по месту.
    var again = box
    again.id = UUID()
    again.center = box.center.map { $0 + pt(0.04, 0.01) }
    var beamAgain = beam
    beamAgain.id = UUID()
    var elsewhere = box
    elsewhere.id = UUID()
    elsewhere.center = pt(3.3, 0.14)
    let moved = ScanPairing.carried([box.id: verdict(.other(.protrusion)), beam.id: verdict(.same)], from: [box, beam], to: [again, beamAgain, elsewhere])
    check(moved[again.id]?.answer == .other(.protrusion) && moved[beamAgain.id]?.answer == .same && moved[elsewhere.id] == nil,
          "pair carried: by place, not elsewhere")
    var level = beam
    level.id = UUID()
    level.kind = .ceilingLevel
    check(ScanPairing.carried([beam.id: verdict(.same)], from: [beam], to: [level])[level.id] != nil, "pair carried: same body, other kind")
    var stepThere = beam
    stepThere.id = UUID()
    stepThere.kind = .step
    stepThere.bottom = 0
    check(ScanPairing.carried([beam.id: verdict(.same)], from: [beam], to: [stepThere]).isEmpty, "pair carried: other body — not carried")
    // Два ската у конька: решение — только своему скату.
    var slopeA = PlanFeature(kind: .slopedCeiling, wall: south.number, width: 4, depth: 1.5, height: 1.2, bottom: 1.2, source: .lidar)
    slopeA = PlanFeatureShape.place(slopeA, on: south, along: 2)
    guard let north = sides.first(where: { abs($0.start.y - 3) < 1e-9 && abs($0.end.y - 3) < 1e-9 }) else { fatalError("no wall at y = 3") }
    var slopeB = PlanFeature(kind: .slopedCeiling, wall: north.number, width: 4, depth: 1.5, height: 1.2, bottom: 1.2, source: .lidar)
    slopeB = PlanFeatureShape.place(slopeB, on: north, along: 2)
    var slopeA2 = slopeA, slopeB2 = slopeB
    slopeA2.id = UUID()
    slopeB2.id = UUID()
    let slopes = ScanPairing.carried([slopeA.id: verdict(.same)], from: [slopeA, slopeB], to: [slopeA2, slopeB2])
    check(slopes[slopeA2.id] != nil && slopes[slopeB2.id] == nil, "pair carried: ridge slopes keep their own verdicts")

    // Вопросы: мебель, несогласие, «не уверен»; о решённом и подтверждённом ИИ — не спрашивать.
    var archUnsure = PlanFeature(kind: .arch, width: 0.9, height: 0.4, bottom: 2, source: .lidar, confidence: 0.4, needsCheck: true)
    archUnsure.center = pt(2, 3)
    var high = box
    high.id = UUID()
    high.note = ScanFeatureFinder.beyondReachNote
    var socketCheck = box
    socketCheck.id = UUID()
    socketCheck.kind = .socket
    let thirdID = UUID()
    let thirdFind = PlanFeature(id: thirdID, kind: .box, center: pt(3.5, 0.2), width: 0.4, depth: 0.4, height: 2.7, bottom: 0, source: .lidar)
    let lidarNow = [box, beam, thirdFind, archUnsure, high, socketCheck]
    let verdicts: [UUID: ScanPairVerdict] = [beam.id: verdict(.other(.crossbar), 0.3, title: "Ригель"), thirdID: verdict(.rejected)]
    let questions = ScanQuestions.candidates(lidarNow, verdicts: verdicts, decided: [])
    check(questions.map(\.reason) == [.furniture, .disagree, .unsure, .unsure], "questions: order \(questions.map(\.reason))")
    check(questions.map(\.feature) == [thirdID, beam.id, archUnsure.id, box.id], "questions: arch before box among unsure")
    check(questions[1].alternative == .crossbar && questions[1].aiTitle == "Ригель", "questions: the AI view in a disagreement")
    check(!questions.contains { $0.feature == high.id || $0.feature == socketCheck.id }, "questions: beyond reach and small things — not asked")
    check(ScanQuestions.candidates(lidarNow, verdicts: [box.id: verdict(.same)], decided: [archUnsure.id]).map(\.feature) == [],
          "questions: AI agreed or decided — nothing to ask")
    let visible: Set<UUID> = [box.id, archUnsure.id]
    let since: [UUID: Double] = [box.id: 0, archUnsure.id: 5, beam.id: 0, thirdID: 0]
    check(ScanQuestions.next(lidarNow, verdicts: verdicts, decided: [], visible: visible, asked: [], since: since, now: 10)?.feature == box.id,
          "questions next: visible and settled (the arch is too fresh)")
    check(ScanQuestions.next(lidarNow, verdicts: verdicts, decided: [], visible: visible, asked: [box.id], since: since, now: 14)?.feature == archUnsure.id,
          "questions next: not asked twice")
    check(ScanQuestions.next(lidarNow, verdicts: verdicts, decided: [], visible: [], asked: [], since: since, now: 60) == nil,
          "questions next: only about what is on the camera")
}

// MARK: - Проёмы по откосам и зеркала (ScanOpenings, ScanMirrors)

/// Отрезок проёма на плане по id: начало и конец вдоль оси x (для проёмов на стенах y = const) или y.
func openingSpan(_ plan: FloorPlan, _ id: UUID, alongX: Bool) -> (from: Double, to: Double)? {
    guard let segment = plan.segments.first(where: { $0.id == id }) else { return nil }
    let a = alongX ? segment.start.x : segment.start.y, b = alongX ? segment.end.x : segment.end.y
    return (min(a, b), max(a, b))
}

// 1. Окно 1,2 × 1,4 м (x 1,5…2,7, низ 0,9) с откосами 20 см: RoomPlan поставил его на 12 см уже слева, на 8 см шире
// справа, низ на 10 см ниже, верх на 20 см ниже. По откосам — точный размер; дверь не трогается.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var entry = PlanSegment(kind: .door, start: pt(1.9, 3), end: pt(1.0, 3), height: 2.05)
    entry.elevation = 0
    var window = PlanSegment(kind: .window, start: pt(2.78, 0), end: pt(1.62, 0), height: 1.3)
    window.elevation = 0.8
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, p in
        switch surface {
        case "bottom": return within(p.x, 1.0, 1.9) && p.z < 2.05
        case "top": return within(p.x, 1.5, 2.7) && within(p.z, 0.9, 2.3)
        default: return false
        }
    }
    mesh.quad(v3(1.5, -0.2, 0.9), v3(1.2, 0, 0), v3(0, 0, 1.4), normal: v3(0, 1, 0))     // стекло
    mesh.quad(v3(1.5, -0.2, 0.9), v3(1.2, 0, 0), v3(0, 0.45, 0), normal: v3(0, 0, 1))    // подоконник и доска в комнату
    mesh.quad(v3(1.5, -0.2, 2.3), v3(1.2, 0, 0), v3(0, 0.2, 0), normal: v3(0, 0, -1))    // верхний откос
    mesh.quad(v3(1.5, -0.2, 0.9), v3(0, 0.2, 0), v3(0, 0, 1.4), normal: v3(1, 0, 0))     // левый откос
    mesh.quad(v3(2.7, -0.2, 0.9), v3(0, 0.2, 0), v3(0, 0, 1.4), normal: v3(-1, 0, 0))    // правый откос
    mesh.block(1.3, 0.05, 2.9, 0.15, 0.15, 0.65, ["+y", "+h"])                           // батарея под окном
    let plan = room(outline, walls(outline) + [entry, window])
    let refined = ScanOpenings.refine(plan, mesh: ScanFeatureFinder.meshPoints([mesh.chunk()]), floorY: 0)
    check(refined.report.resized == 1 && refined.report.mirrors == 0, "window: one resized, no mirrors \(refined.report)")
    if let span = openingSpan(refined.plan, window.id, alongX: true), let fixed = refined.plan.segments.first(where: { $0.id == window.id }) {
        near(span.from, 1.5, 0.015, "window: left edge by the reveal")
        near(span.to, 2.7, 0.015, "window: right edge by the reveal")
        near(fixed.elevation ?? 0, 0.9, 0.015, "window: sill by the sill board")
        near((fixed.elevation ?? 0) + fixed.height, 2.3, 0.015, "window: top by the head")
        check(fixed.start.x > fixed.end.x, "window: direction kept")
        near(refined.report.largest, 0.2, 0.02, "window: largest change")
    } else {
        check(false, "window: lost")
    }
    check(refined.plan.segments.first { $0.id == entry.id }.map { $0.start == entry.start && $0.end == entry.end } == true, "door: not touched")
    check(refined.updated.map(\.id) == [window.id] && refined.removed.isEmpty, "window: one update")
    // Поправка переносится на план, который успели поменять: проёмы — по id.
    var later = plan
    later.name = "Кухня"
    let carried = refined.applied(to: later)
    check(carried.name == "Кухня" && openingSpan(carried, window.id, alongX: true).map { abs($0.from - 1.5) < 0.015 } == true, "window: carried to a later plan")
    // Без сетки и без проёмов — ничего.
    check(ScanOpenings.refine(plan, mesh: [], floorY: 0).report.isEmpty, "no mesh: nothing")
    // Сетка в координатах скана (комната повёрнута и сдвинута, пол на −1,2 м) — то же самое.
    var placed = plan
    placed.placement = PlanPlacement(x: 2.5, y: -1.0, rotation: 0.6)
    let moved = ScanOpenings.refine(placed, mesh: ScanFeatureFinder.meshPoints([mesh.chunk(placement: placed.placement, floorY: -1.2)]), floorY: -1.2)
    check(openingSpan(moved.plan, window.id, alongX: true).map { abs($0.from - 1.5) < 0.015 && abs($0.to - 2.7) < 0.015 } == true,
          "window: placement and floor level \(String(describing: openingSpan(moved.plan, window.id, alongX: true)))")

    // Окно уже точно по откосам — поправлять нечего.
    var wide = PlanSegment(kind: .window, start: pt(1.5, 0), end: pt(2.7, 0), height: 1.4)
    wide.elevation = 0.9
    let exact = ScanOpenings.refine(room(outline, walls(outline) + [entry, wide]), mesh: ScanFeatureFinder.meshPoints([mesh.chunk()]), floorY: 0)
    check(exact.report.isEmpty, "exact window: nothing to change \(exact.report)")
}

// 2. Зеркало на правой стене (x = 4; y 0,8…2,0, высота 0,9…2,0): RoomPlan принял его за окно. Сетка на месте зеркала
// пуста, за стеной — отражение комнаты: левая стена (x = 8), фасад шкафа (x = 7,4), пол; и отражение человека
// со сканом в руках (x 4,3…4,7) — его самого в сетке нет. Зеркало уходит из плана, в нём нет ниши.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var entry = PlanSegment(kind: .door, start: pt(1.9, 3), end: pt(1.0, 3), height: 2.05)
    entry.elevation = 0
    var mirror = PlanSegment(kind: .window, start: pt(4, 0.8), end: pt(4, 2.0), height: 1.1)
    mirror.elevation = 0.9
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, p in
        switch surface {
        case "bottom": return within(p.x, 1.0, 1.9) && p.z < 2.05
        case "right": return within(p.y, 0.8, 2.0) && within(p.z, 0.9, 2.0)
        default: return false
        }
    }
    mesh.block(0, 1.0, 0.6, 2.0, 0, 2.0, ["+x", "-y", "+y", "+h"])                                        // шкаф у левой стены
    mesh.quad(v3(8, 0.2, 0.2), v3(0, 2.6, 0), v3(0, 0, 2.3), normal: v3(-1, 0, 0)) { within($0.y, 1.0, 2.0) && $0.z < 2.0 }  // отражение левой стены
    mesh.quad(v3(7.4, 1.0, 0), v3(0, 1.0, 0), v3(0, 0, 2.0), normal: v3(-1, 0, 0))                    // отражение шкафа
    mesh.quad(v3(4, 0.5, 0), v3(3.4, 0, 0), v3(0, 2.0, 0), normal: v3(0, 0, 1))                       // отражение пола
    mesh.quad(v3(4.3, 1.1, 1.0), v3(0, 0.6, 0), v3(0, 0, 0.8), normal: v3(-1, 0, 0))                  // отражение человека: плоское
    mesh.block(4.3, 1.1, 4.7, 1.7, 0, 1.0, ["-y", "+y"])
    let points = ScanFeatureFinder.meshPoints([mesh.chunk()])
    let plan = room(outline, walls(outline) + [entry, mirror])
    let refined = ScanOpenings.refine(plan, mesh: points, floorY: 0)
    check(refined.report.mirrors == 1 && refined.removed == [mirror.id], "mirror: removed from the plan \(refined.report)")
    check(!refined.plan.segments.contains { $0.id == mirror.id } && refined.plan.segments.contains { $0.id == entry.id }, "mirror: door stays")
    // Без проёма на плане отражение человека за стеной — плоская грань на глубине 30 см, «ниша»; в зеркале ниши нет.
    let found = ScanFeatureFinder.find(in: points, plan: refined.plan, floorY: 0)
    check(!found.contains { $0.kind == .niche }, "mirror: no niche in the reflection, got [\(kinds(found))]")
    // Прямая проверка: за зеркалом — отражение комнаты.
    let side = PlanWalls.numbered(refined.plan).first { abs($0.start.x - 4) < 0.01 && abs($0.end.x - 4) < 0.01 }
    if let side {
        let plane = ScanMirrors.Plane(origin: SIMD3(side.start.x, side.start.y, 0), along: SIMD3(side.direction.x, side.direction.y, 0),
                                      normal: SIMD3(side.normal.x, side.normal.y, 0))
        let all = points.map { SurfacePoint(p: SIMD3(Double($0.x), Double($0.z), Double($0.y)), n: SIMD3(Double($0.nx), Double($0.nz), Double($0.ny)), a: Double($0.area)) }
        let inRoom = all.filter { $0.p.x > 0 && $0.p.x < 4 && $0.p.y > 0 && $0.p.y < 3 && abs($0.n.z) < 0.85 }
        let outside = all.filter { $0.p.x > 4.01 }
        let s0 = side.project(pt(4, 0.8)).along, s1 = side.project(pt(4, 2.0)).along
        let verdict = ScanMirrors.reflection(outside, plane: plane, s0: min(s0, s1), s1: max(s0, s1), h0: 0.9, h1: 2.0, room: ScanMirrors.Room(inRoom))
        check(verdict.mirror(share: ScanMirrors.windowShare, matched: ScanMirrors.windowMatched), "mirror verdict: \(verdict) share \(verdict.share)")
        near(verdict.offset, 0, 0.021, "mirror: on the wall")
        // Зеркало на раме в 10 см от стены: отражение сдвинуто — плоскость зеркала находится.
        let framed = outside.map { SurfacePoint(p: $0.p + SIMD3(-0.2, 0, 0), n: $0.n, a: $0.a) }
        let hanging = ScanMirrors.reflection(framed, plane: plane, s0: min(s0, s1), s1: max(s0, s1), h0: 0.9, h1: 2.0, room: ScanMirrors.Room(inRoom))
        check(hanging.mirror(share: ScanMirrors.windowShare, matched: ScanMirrors.windowMatched), "framed mirror: \(hanging)")
        near(hanging.offset, 0.1, 0.021, "framed mirror: 10 cm from the wall")
    } else {
        check(false, "mirror: wall x = 4 not found")
    }
}

// 2б. Зеркало от угла (y 0…1,2) до шкафа (y 1,2…1,7): отражение соседней стены уходит за зеркало вглубь, а боковина
// шкафа отражается как «откос» 35 см — но она же есть и перед стеной. Откосов у зеркала нет — оно уходит из плана.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var mirror = PlanSegment(kind: .window, start: pt(4, 0), end: pt(4, 1.2), height: 1.1)
    mirror.elevation = 0.9
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, p in surface == "right" && p.y < 1.2 && within(p.z, 0.9, 2.0) }
    mesh.block(3.65, 1.2, 4.0, 1.7, 0, 2.2, ["-x", "-y", "+y", "+h"])                                 // шкаф
    mesh.quad(v3(8, 0, 0.2), v3(0, 3, 0), v3(0, 0, 2.3), normal: v3(-1, 0, 0))                      // отражение левой стены
    mesh.quad(v3(4, 0, 0), v3(4, 0, 0), v3(0, 0, 2.7), normal: v3(0, 1, 0))                         // отражение верхней стены
    mesh.quad(v3(4, 1.2, 0), v3(0.35, 0, 0), v3(0, 0, 2.2), normal: v3(0, -1, 0))                   // отражение боковины шкафа
    let refined = ScanOpenings.refine(room(outline, walls(outline) + [mirror]), mesh: ScanFeatureFinder.meshPoints([mesh.chunk()]), floorY: 0)
    check(refined.report.mirrors == 1, "mirror from the corner to a cabinet: removed \(refined.report)")
}

// 3. Проход без двери в такую же комнату (стена 15 см): её дальняя стена отражается точно на нашу — но у прохода
// есть откосы, это не зеркало. RoomPlan сдвинул проход на 6 см — края по откосам.
do {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var passage = PlanSegment(kind: .opening, start: pt(1.06, 3), end: pt(1.96, 3), height: 2.1)
    passage.elevation = 0
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, p in surface == "bottom" && within(p.x, 1.0, 1.9) && p.z < 2.1 }
    mesh.quad(v3(1.0, 3, 0), v3(0, 0.15, 0), v3(0, 0, 2.1), normal: v3(1, 0, 0))       // откосы прохода
    mesh.quad(v3(1.9, 3, 0), v3(0, 0.15, 0), v3(0, 0, 2.1), normal: v3(-1, 0, 0))
    mesh.quad(v3(1.0, 3, 2.1), v3(0.9, 0, 0), v3(0, 0.15, 0), normal: v3(0, 0, -1))
    mesh.quad(v3(0, 6, 0), v3(4, 0, 0), v3(0, 0, 2.7), normal: v3(0, -1, 0))            // дальняя стена соседней комнаты
    let plan = room(outline, walls(outline) + [passage])
    let refined = ScanOpenings.refine(plan, mesh: ScanFeatureFinder.meshPoints([mesh.chunk()]), floorY: 0)
    check(refined.report.mirrors == 0 && refined.plan.segments.contains { $0.id == passage.id }, "passage: not a mirror \(refined.report)")
    if let span = openingSpan(refined.plan, passage.id, alongX: true), let fixed = refined.plan.segments.first(where: { $0.id == passage.id }) {
        near(span.from, 1.0, 0.015, "passage: left edge")
        near(span.to, 1.9, 0.015, "passage: right edge")
        near(fixed.height, 2.1, 0.015, "passage: height kept")
        check(fixed.elevation == 0, "passage: on the floor")
    }
    // Тот же проход без откосов (проём во всю толщину не виден) — проверка отражением его бы убрала: откосы спасают.
    var bare = TestMesh()
    bare.shell(4, 3, 2.7) { surface, p in surface == "bottom" && within(p.x, 1.0, 1.9) && p.z < 2.1 }
    bare.quad(v3(0, 6, 0), v3(4, 0, 0), v3(0, 0, 2.7), normal: v3(0, -1, 0))
    let guess = ScanOpenings.refine(plan, mesh: ScanFeatureFinder.meshPoints([bare.chunk()]), floorY: 0)
    check(guess.report.mirrors == 1, "passage without reveals and a matching room behind: taken for a mirror \(guess.report)")
}

// MARK: - Радиаторы: висят над полом (ScanFeatureFinder)

/// Комната 4 × 3 с окном 1,2 × 1,4 (x 1,5…2,7, подоконник 0,9) в стене y = 0; `extra` — что стоит у этой стены,
/// `floorHole` — где пола не видно.
func radiatorRoom(objects: [PlanObject] = [], floorHole: @escaping (SIMD3<Double>) -> Bool = { _ in false },
                  _ extra: (inout TestMesh) -> Void) -> (found: [PlanFeature], plan: FloorPlan) {
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var entry = PlanSegment(kind: .door, start: pt(1.9, 3), end: pt(1.0, 3), height: 2.05)
    entry.elevation = 0
    var window = PlanSegment(kind: .window, start: pt(1.5, 0), end: pt(2.7, 0), height: 1.4)
    window.elevation = 0.9
    var mesh = TestMesh()
    mesh.shell(4, 3, 2.7) { surface, p in
        switch surface {
        case "bottom": return within(p.x, 1.0, 1.9) && p.z < 2.05
        case "top": return within(p.x, 1.5, 2.7) && within(p.z, 0.9, 2.3)
        case "floor": return floorHole(p)
        default: return false
        }
    }
    mesh.quad(v3(1.5, -0.2, 0.9), v3(1.2, 0, 0), v3(0, 0, 1.4), normal: v3(0, 1, 0))     // стекло
    mesh.quad(v3(1.5, -0.2, 0.9), v3(1.2, 0, 0), v3(0, 0.2, 0), normal: v3(0, 0, 1))     // подоконник
    mesh.quad(v3(1.5, -0.2, 2.3), v3(1.2, 0, 0), v3(0, 0.2, 0), normal: v3(0, 0, -1))    // верхний откос
    mesh.quad(v3(1.5, -0.2, 0.9), v3(0, 0.2, 0), v3(0, 0, 1.4), normal: v3(1, 0, 0))
    mesh.quad(v3(2.7, -0.2, 0.9), v3(0, 0.2, 0), v3(0, 0, 1.4), normal: v3(-1, 0, 0))
    extra(&mesh)
    let plan = room(outline, walls(outline) + [entry, window], objects: objects)
    return (ScanFeatureFinder.find(chunks: [mesh.chunk()], plan: plan, floorY: 0), plan)
}

do {
    // 1. Радиатор 1,2 × 0,5 × 0,1 висит на 18 см под окном, верх виден, пол под ним и перед ним — тоже.
    let high = radiatorRoom { $0.block(1.5, 0.02, 2.7, 0.12, 0.18, 0.68, ["+y", "+h", "-x", "+x"]) }.found
    if let radiator = high.first(where: { $0.kind == .radiator }) {
        near(radiator.bottom ?? 0, 0.18, 0.03, "radiator at 18 cm: bottom")
        near(radiator.height ?? 0, 0.5, 0.04, "radiator at 18 cm: height")
        near(radiator.width ?? 0, 1.2, 0.04, "radiator at 18 cm: width")
        near(radiator.depth ?? 0, 0.12, 0.02, "radiator at 18 cm: depth")
        check(radiator.needsCheck, "radiator at 18 cm: to check")
    } else {
        check(false, "radiator at 18 cm: found, got [\(kinds(high))]")
    }
    check(!high.contains { $0.kind == .ledge || $0.kind == .radiatorBox || $0.kind == .box }, "radiator at 18 cm: not a box or a ledge, got [\(kinds(high))]")

    // 2. Тот же радиатор на 8 см с видимым верхом: пол под ним виден — радиатор, а не короб радиатора.
    let low = radiatorRoom { $0.block(1.5, 0.02, 2.7, 0.14, 0.08, 0.68, ["+y", "+h", "-x", "+x"]) }.found
    check(low.contains { $0.kind == .radiator && abs(($0.bottom ?? 0) - 0.08) <= 0.03 }, "radiator at 8 cm with its top seen: a radiator, got [\(kinds(low))]")

    // 3. Короб радиатора от пола до подоконника (пола под ним не видно) — по-прежнему короб радиатора.
    let boxed = radiatorRoom(floorHole: { within($0.x, 1.5, 2.7) && $0.y < 0.2 }) {
        $0.block(1.5, 0, 2.7, 0.2, 0, 0.8, ["+y", "+h", "-x", "+x"])
    }.found
    check(boxed.contains { $0.kind == .radiatorBox && ($0.bottom ?? -1) == 0 }, "radiator box from the floor: kept, got [\(kinds(boxed))]")
    check(!boxed.contains { $0.kind == .radiator }, "radiator box from the floor: not a radiator")

    // 4. Низ короба у стены спрятан за диваном (пола перед ним и под ним не видно) — не радиатор.
    let sofa = PlanObject(name: "Диван", center: pt(2.1, 0.6), width: 2.0, depth: 0.9, rotation: 0, height: 0.45)
    let hidden = radiatorRoom(objects: [sofa], floorHole: { within($0.x, 1.0, 3.2) && $0.y < 1.1 }) {
        $0.quad(v3(1.5, 0.1, 0.45), v3(1.2, 0, 0), v3(0, 0, 0.45), normal: v3(0, 1, 0))
    }.found
    check(!hidden.contains { $0.kind == .radiator }, "box hidden behind a sofa: not a radiator, got [\(kinds(hidden))]")
}

// MARK: - Петли и сторона открывания двери по открытому полотну (ScanDoors в ScanOpenings)

/// Комната `width` × 3 с дверью 0,9 × 2,05 в стене y = 3 (x от `x0`), стена 15 см, за ней коридор (дальняя стена
/// y = 4,6). `extra` дорисовывает то, что лидар видел у двери.
func doorScene(width: Double = 4, x0: Double = 1.0, _ extra: (inout TestMesh) -> Void) -> TestMesh {
    var mesh = TestMesh()
    mesh.shell(width, 3, 2.7) { surface, p in surface == "bottom" && within(p.x, x0, x0 + 0.9) && p.z < 2.05 }
    mesh.quad(v3(x0, 3, 0), v3(0, 0.15, 0), v3(0, 0, 2.05), normal: v3(1, 0, 0))            // коробка: левый откос
    mesh.quad(v3(x0 + 0.9, 3, 0), v3(0, 0.15, 0), v3(0, 0, 2.05), normal: v3(-1, 0, 0))     // правый
    mesh.quad(v3(x0, 3, 2.05), v3(0.9, 0, 0), v3(0, 0.15, 0), normal: v3(0, 0, -1))         // верх
    mesh.quad(v3(-1, 4.6, 0), v3(width + 2, 0, 0), v3(0, 0, 2.7), normal: v3(0, -1, 0))      // дальняя стена коридора
    extra(&mesh)
    return mesh
}

/// Полотно 4 см толщиной от петли (x, y) под углом `degrees` к оси +x, длиной `length`, высотой `h0`…`h1`.
func leafPanel(_ mesh: inout TestMesh, _ x: Double, _ y: Double, degrees: Double, length: Double = 0.86, h0: Double = 0.01, h1: Double = 2.03) {
    let a = degrees * .pi / 180
    let d = v3(cos(a), sin(a), 0), n = v3(-sin(a), cos(a), 0)
    let base = v3(x, y, h0)
    mesh.quad(base + n * 0.02, d * length, v3(0, 0, h1 - h0), normal: n)
    mesh.quad(base - n * 0.02, d * length, v3(0, 0, h1 - h0), normal: n * -1)
}

/// Дверь плана, какой её дал RoomPlan (начало — у x0 + 0,9: петли RoomPlan не знает), и разбор по сетке.
func doorRefined(_ mesh: TestMesh, width: Double = 4, x0: Double = 1.0, startAtRight: Bool = true,
                 objects: [PlanObject] = []) -> (door: PlanSegment?, report: ScanOpenings.Report, id: UUID) {
    let outline = [pt(0, 0), pt(width, 0), pt(width, 3), pt(0, 3)]
    var entry = PlanSegment(kind: .door, start: pt(startAtRight ? x0 + 0.9 : x0, 3), end: pt(startAtRight ? x0 : x0 + 0.9, 3), height: 2.05)
    entry.elevation = 0
    let plan = room(outline, walls(outline) + [entry], objects: objects)
    let refined = ScanOpenings.refine(plan, mesh: ScanFeatureFinder.meshPoints([mesh.chunk()]), floorY: 0)
    let applied = refined.applied(to: plan)
    return (applied.segments.first { $0.id == entry.id }, refined.report, entry.id)
}

do {
    // 1. Открыта внутрь на 90°, петли у x = 1,0: полотно уходит в комнату (y < 3) вдоль левого откоса.
    let inward = doorRefined(doorScene { leafPanel(&$0, 1.04, 3.0, degrees: -90) })
    check(inward.report.swings == 1 && inward.report.outward == 0 && inward.report.mirrors == 0, "door inward: one swing \(inward.report)")
    check(inward.door.map { abs($0.start.x - 1.0) < 1e-9 && abs($0.end.x - 1.9) < 1e-9 } == true, "door inward: hinge (start) at the left jamb")
    check(inward.door?.scanOpensOut == false && inward.door?.opensOutward == false, "door inward: opens into the room")

    // 2. Открыта наружу на 70°, петли у x = 1,9 на дальнем лице стены: полотно — в коридоре.
    let outward = doorRefined(doorScene { leafPanel(&$0, 1.88, 3.17, degrees: 110) }, startAtRight: false)
    check(outward.report.swings == 1 && outward.report.outward == 1, "door outward: one swing, outward \(outward.report)")
    check(outward.door.map { abs($0.start.x - 1.9) < 1e-9 && abs($0.end.x - 1.0) < 1e-9 } == true, "door outward: hinge (start) at the right jamb")
    check(outward.door?.scanOpensOut == true && outward.door?.opensOutward == true, "door outward: opens out of the room")

    // 3. Петли уже в начале (RoomPlan угадал) — меняется только сторона.
    let kept = doorRefined(doorScene { leafPanel(&$0, 1.86, 3.0, degrees: -120) })
    check(kept.door.map { abs($0.start.x - 1.9) < 1e-9 } == true && kept.door?.scanOpensOut == false, "door at 60°: start kept, inward")

    // 4. Дверь в середине стены 12 м — отступы прямой полотна от начала стены большие, находится так же.
    let far = doorRefined(doorScene(width: 12, x0: 5.5) { leafPanel(&$0, 5.54, 3.0, degrees: -90) }, width: 12, x0: 5.5)
    check(far.report.swings == 1 && far.door.map { abs($0.start.x - 5.5) < 1e-9 } == true && far.door?.scanOpensOut == false,
          "door far along a long wall: found \(far.report)")

    // 5. Закрытая дверь (полотно в плоскости стены) — петель не видно: дверь как была.
    let closed = doorRefined(doorScene { mesh in
        mesh.quad(v3(1.02, 3.04, 0.01), v3(0.86, 0, 0), v3(0, 0, 2.02), normal: v3(0, -1, 0))
        mesh.quad(v3(1.02, 3.08, 0.01), v3(0.86, 0, 0), v3(0, 0, 2.02), normal: v3(0, 1, 0))
    })
    check(closed.report.swings == 0 && closed.door.map { abs($0.start.x - 1.9) < 1e-9 && $0.scanOpensOut == nil } == true,
          "closed door: unchanged \(closed.report)")

    // 6. Не полотно: стена коридора продолжает откос (до потолка и дальше 1 м за стену).
    let corridor = doorRefined(doorScene { mesh in
        mesh.quad(v3(1.0, 3.15, 0), v3(0, 1.45, 0), v3(0, 0, 2.7), normal: v3(1, 0, 0))
    })
    check(corridor.report.swings == 0 && corridor.door?.scanOpensOut == nil, "corridor wall at the jamb: not a leaf \(corridor.report)")

    // 7. Не полотно: бок шкафа у двери — выше двери.
    let wardrobe = doorRefined(doorScene { mesh in
        mesh.quad(v3(0.98, 2.4, 0), v3(0, 0.6, 0), v3(0, 0, 2.4), normal: v3(1, 0, 0))
    })
    check(wardrobe.report.swings == 0, "wardrobe side by the door: not a leaf \(wardrobe.report)")

    // 8. Бок холодильника (ниже двери) у двери: RoomPlan видел предмет — не полотно; без предмета был бы похож на полотно.
    let fridgeMesh = doorScene { mesh in
        mesh.quad(v3(0.98, 2.35, 0), v3(0, 0.65, 0), v3(0, 0, 1.85), normal: v3(1, 0, 0))
        mesh.quad(v3(0.98, 2.35, 1.85), v3(-0.6, 0, 0), v3(0, 0.65, 0), normal: v3(0, 0, 1))
    }
    let fridge = PlanObject(name: "Холодильник", center: pt(0.68, 2.675), width: 0.6, depth: 0.65, rotation: 0, height: 1.85)
    check(doorRefined(fridgeMesh, objects: [fridge]).report.swings == 0, "fridge side by the door: an object, not a leaf")
    check(doorRefined(fridgeMesh).report.swings == 0, "fridge side by the door: lower than the door, not a leaf even unseen by RoomPlan")
    let cabinet = doorRefined(doorScene { mesh in mesh.quad(v3(0.98, 2.4, 0), v3(0, 0.6, 0), v3(0, 0, 1.88), normal: v3(1, 0, 0)) })
    check(cabinet.report.swings == 0, "cabinet side 1.88 m tall by the door: not a leaf \(cabinet.report)")

    // 9. Двустворчатая 1,2 м, обе створки открыты — какая петля «та», не сказать: как была.
    var doubleMesh = TestMesh()
    doubleMesh.shell(4, 3, 2.7) { surface, p in surface == "bottom" && within(p.x, 1.0, 2.2) && p.z < 2.05 }
    leafPanel(&doubleMesh, 1.04, 3.0, degrees: -90, length: 0.58)
    leafPanel(&doubleMesh, 2.16, 3.0, degrees: -90, length: 0.58)
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    var pair = PlanSegment(kind: .door, start: pt(2.2, 3), end: pt(1.0, 3), height: 2.05)
    pair.elevation = 0
    let pairRefined = ScanOpenings.refine(room(outline, walls(outline) + [pair]), mesh: ScanFeatureFinder.meshPoints([doubleMesh.chunk()]), floorY: 0)
    check(pairRefined.report.swings == 0, "double door, both leaves open: unchanged \(pairRefined.report)")

    // Сама находка: угол и длина полотна, петля у конца проёма (`to`).
    var samples: [WallSample] = []
    for (s0, r0, ds, dr) in [(1.9, 0.0, -cos(50 * Double.pi / 180), sin(50 * Double.pi / 180))] {
        for i in 0..<18 {
            for k in 0..<36 {
                let t = (Double(i) + 0.5) * 0.05, h = 0.25 + Double(k) * 0.05
                for side in [-1.0, 1.0] {
                    samples.append(WallSample(s: s0 + ds * t + dr * 0.02 * side, r: r0 + dr * t - ds * 0.02 * side, h: h,
                                              ns: dr * side, nr: -ds * side, nz: 0, a: 0.0025))
                }
            }
        }
    }
    if let swing = ScanDoors.swing(samples, from: 1.0, to: 1.9, top: 2.05) {
        check(!swing.hingeAtFrom && swing.inward, "leaf: hinge at the end of the opening, inward")
        near(swing.angle, 50, 3, "leaf: opened 50°")
        near(swing.length, 0.85, 0.05, "leaf: length")
    } else {
        check(false, "leaf at 50°: not found")
    }
    check(ScanDoors.swing(samples, from: 1.0, to: 1.9, top: 2.05, blocked: { s, r in s < 1.9 && r > 0.1 }) == nil, "leaf: blocked by an object")
    check(ScanDoors.swing([], from: 1.0, to: 1.9, top: 2.05) == nil && ScanDoors.swing(samples, from: 1.0, to: 3.5, top: 2.05) == nil,
          "leaf: no points or a too wide opening — nothing")
}

// MARK: - Колонны и пилоны: короб в углу и стояк — детали, а не колонны (ColumnFinder → ScanFeatureFinder)

// Комната 5 × 4 × 2,7: короб 40 × 30 в верхнем правом углу и 30 × 30 в нижнем левом (видны две грани), стояк ⌀ 11 см
// в 6,5 см от нижней стены, пилон 40 × 20 посреди левой стены (видны три грани). Как в приложении: сначала колонны,
// потом детали по плану с ними — тело берёт тот, кто меряет его точно.
do {
    let outline = [pt(0, 0), pt(5, 0), pt(5, 4), pt(0, 4)]
    var plan = room(outline, walls(outline))
    var mesh = TestMesh()
    mesh.shell(5, 4, 2.7) { surface, p in
        switch surface {
        case "top": return p.x > 4.6
        case "right": return p.y < 0.3
        case "left": return within(p.y, 1.8, 2.2) || p.y > 3.7
        case "bottom": return p.x < 0.3
        case "floor": return (p.x > 4.6 && p.y < 0.3) || (p.x < 0.2 && within(p.y, 1.8, 2.2)) || (p.x < 0.3 && p.y > 3.7)
        default: return false
        }
    }
    mesh.block(4.6, 0, 5, 0.3, 0, 2.7, ["-x", "+y"])
    mesh.block(0, 1.8, 0.2, 2.2, 0, 2.7, ["+x", "-y", "+y"])
    mesh.block(0, 3.7, 0.3, 4, 0, 2.7, ["+x", "-y"])
    for k in 0..<24 {
        let a0 = Double(k) * Double.pi / 12, a1 = Double(k + 1) * Double.pi / 12, am = (a0 + a1) / 2
        mesh.quad(v3(2.5 + 0.055 * cos(a0), 3.88 + 0.055 * sin(a0), 0), v3(0.055 * (cos(a1) - cos(a0)), 0.055 * (sin(a1) - sin(a0)), 0),
                  v3(0, 0, 2.7), normal: v3(cos(am), sin(am), 0))
    }
    let chunk = mesh.chunk()
    let columns = ColumnFinder.find(in: ColumnFinder.surfacePoints([chunk]), plan: plan, floorY: 0)
    check(columns.count == 1, "corners: only the pilaster is a column, got \(columns.map(\.center))")
    if let pilaster = columns.first {
        check(pilaster.attached && pilaster.shape == .box && !pilaster.needsCheck, "corners: the pilaster mid-wall")
        near(pilaster.center.x, 0.1, 0.01, "corners: pilaster x")
        near(pilaster.center.y, 2.0, 0.01, "corners: pilaster y")
        near(pilaster.width, 0.4, 0.02, "corners: pilaster width")
        near(pilaster.depth, 0.2, 0.01, "corners: pilaster depth")
    }
    plan.columns = columns
    let found = ScanFeatureFinder.find(chunks: [chunk], plan: plan, floorY: 0)
    check(found.count == 3, "corners: two corner boxes and the riser, got [\(kinds(found))]")
    if let box = nearFeature(found, .box, 4.8, 0.15, 0.1) {
        near(box.width ?? 0, 0.4, 0.03, "corners: right box along the wall")
        near(box.depth ?? 0, 0.3, 0.03, "corners: right box from the wall")
        near(box.height ?? 0, 2.7, 0.03, "corners: right box up to the ceiling")
    } else { check(false, "corners: the box in the right corner is found, got [\(kinds(found))]") }
    if let box = nearFeature(found, .box, 0.15, 3.85, 0.1) {
        near(box.width ?? 0, 0.3, 0.03, "corners: left box along the wall")
        near(box.depth ?? 0, 0.3, 0.03, "corners: left box from the wall")
    } else { check(false, "corners: the box in the left corner is found, got [\(kinds(found))]") }
    if let riser = nearFeature(found, .riser, 2.5, 3.88, 0.05) {
        near(riser.width ?? 0, 0.11, 0.03, "corners: riser diameter")
    } else { check(false, "corners: the riser is a riser, got [\(kinds(found))]") }
    // Пилон прибавляет к стенам только боковины: лицевая сторона — вместо полосы стены за ним.
    near(plan.columnsPerimeter, 0.4, 0.03, "corners: the pilaster adds its two sides")
}

// Посреди комнаты: тонкий столб ⌀ 10 см — круглая колонна, сверить; квадратная стойка 12 × 12 — квадратная.
do {
    let outline = [pt(0, 0), pt(5, 0), pt(5, 4), pt(0, 4)]
    let plan = room(outline, walls(outline))
    var mesh = TestMesh()
    mesh.shell(5, 4, 2.7) { surface, p in
        surface == "floor" && ((p.x - 2.5) * (p.x - 2.5) + (p.y - 2) * (p.y - 2) < 0.0025 || (within(p.x, 1.14, 1.26) && within(p.y, 0.94, 1.06)))
    }
    for k in 0..<24 {
        let a0 = Double(k) * Double.pi / 12, a1 = Double(k + 1) * Double.pi / 12, am = (a0 + a1) / 2
        mesh.quad(v3(2.5 + 0.05 * cos(a0), 2.0 + 0.05 * sin(a0), 0), v3(0.05 * (cos(a1) - cos(a0)), 0.05 * (sin(a1) - sin(a0)), 0),
                  v3(0, 0, 2.7), normal: v3(cos(am), sin(am), 0))
    }
    mesh.block(1.14, 0.94, 1.26, 1.06, 0, 2.7, ["-x", "+x", "-y", "+y"], step: 0.03)
    let columns = ColumnFinder.find(in: ColumnFinder.surfacePoints([mesh.chunk()]), plan: plan, floorY: 0)
    check(columns.count == 2, "posts: both found, got \(columns.map(\.center))")
    if let post = columns.first(where: { $0.center.distance(to: pt(2.5, 2)) < 0.02 }) {
        check(post.shape == .round && !post.attached && post.needsCheck, "posts: the thin post is round, check")
        near(post.width, 0.1, 0.01, "posts: diameter")
    } else { check(false, "posts: the thin post is found") }
    if let square = columns.first(where: { $0.center.distance(to: pt(1.2, 1)) < 0.02 }) {
        check(square.shape == .box && !square.attached, "posts: the small square post stays square")
        near(square.width, 0.12, 0.01, "posts: square width")
        near(square.depth, 0.12, 0.01, "posts: square depth")
    } else { check(false, "posts: the square post is found") }
}

placingTests()

print(failures == 0 ? "Scan cleanup, column and detail tests passed: \(passed)" : "Scan cleanup, column and detail tests: \(failures) problems")
if failures > 0 { exit(1) }
