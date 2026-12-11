import Foundation

// Pro-экспорт (CAD): стены комнат → стены здания для plan.json (CADWalls). Run: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tolerance: Double = 0.001) { check(abs(a - b) < tolerance, "\(name): \(a) ≠ \(b)") }

func p(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }
/// Стены прямоугольной комнаты по внутренней грани (по часовой на экране, y вниз).
func box(_ room: Int, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [CADWalls.Piece] {
    let c = p((x0 + x1) / 2, (y0 + y1) / 2)
    let corners = [p(x0, y0), p(x1, y0), p(x1, y1), p(x0, y1)]
    return (0..<4).map { CADWalls.Piece(start: corners[$0], end: corners[($0 + 1) % 4], height: 2.7, room: room, inside: c) }
}
func sorted(_ walls: [CADWalls.Wall]) -> [String] {
    walls.map { w in
        let a = [w.start, w.end].sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        return String(format: "%.3f %.3f %.3f %.3f t%.3f ", a[0].x, a[0].y, a[1].x, a[1].y, w.thickness) + (w.shared ? "S" : "E")
    }.sorted()
}

// Две комнаты через перегородку 0,2 м: одна общая стена посередине, толщиной в зазор.
let a = box(0, 0, 0, 4, 3), b = box(1, 4.2, 0, 8, 3)
let walls = CADWalls.merge(a + b, standard: 0.15)
let shared = walls.filter(\.shared)
check(shared.count == 1, "one shared wall")
near(shared[0].start.x, 4.1, "shared wall in the middle of the gap")
near(shared[0].thickness, 0.2, "shared wall as thick as the gap")
// Наружная стена — наружу от комнаты на половину толщины: левая стена комнаты A по x = −0,075.
let leftWall = walls.first { !$0.shared && abs($0.start.x - $0.end.x) < 1e-9 && $0.start.x < 1 }
check(leftWall != nil, "left exterior wall exists")
near(leftWall!.start.x, -0.075, "exterior wall shifted outward")
check(walls.count == 7, "4 + 4 walls, the shared pair merged: \(walls.count)")

// Порядок комнат не важен.
check(sorted(CADWalls.merge(b + a, standard: 0.15)) == sorted(walls), "order independent")

// Частичное перекрытие: комната B (x 2…6) под комнатой A (x 0…4) — общий участок 2…4, остальное — наружные стены каждой.
let top = box(0, 0, 0, 4, 3), below = box(1, 2, 3.2, 6, 6)
let partial = CADWalls.merge(top + below, standard: 0.15)
let sharedPart = partial.filter(\.shared)
check(sharedPart.count == 1, "one shared piece")
near(min(sharedPart[0].start.x, sharedPart[0].end.x), 2, "shared from x=2")
// …и до оси правой стены верхней комнаты (x = 4,075), где с ней стыкуется.
let sharedEnd = max(sharedPart[0].start.x, sharedPart[0].end.x)
check(sharedEnd >= 4 - 1e-6 && sharedEnd <= 4.075 + 1e-6, "shared to x=4…4.075: \(sharedEnd)")
// Ни один кусок не потерян: по линии y≈3.1 вместе 0…6.
let onLine = partial.filter { abs($0.start.y - $0.end.y) < 1e-9 && abs($0.start.y - 3.1) < 0.2 }
let covered = onLine.reduce(0.0) { $0 + abs($1.end.x - $1.start.x) }
check(covered >= 6 - 0.01 && covered <= 6.2, "the whole line 0…6 is covered: \(covered)")

// Отдельная комната: 4 стены, все наружные, толщина стандартная.
let single = CADWalls.merge(box(0, 0, 0, 5, 4), standard: 0.15)
check(single.count == 4 && single.allSatisfy { !$0.shared && abs($0.thickness - 0.15) < 1e-9 }, "single room")

// Углы сходятся: у одной комнаты концы осей стен совпадают попарно во внешних углах осей (±0,075), без дыры t × t.
let ends = single.flatMap { [$0.start, $0.end] }
for corner in [p(-0.075, -0.075), p(5.075, -0.075), p(5.075, 4.075), p(-0.075, 4.075)] {
    check(ends.filter { $0.distance(to: corner) < 1e-6 }.count == 2, "corner \(corner) shared by two walls")
}
// Т-стык: общая стена двух комнат доходит до оси наружной стены (y = −0,075), а наружная стена не укорачивается.
let partition = walls.first(where: \.shared)!
near(min(partition.start.y, partition.end.y), -0.075, "partition reaches the exterior axis")
let topWall = walls.first { !$0.shared && abs($0.start.y - $0.end.y) < 1e-9 && $0.start.y < 0 && min($0.start.x, $0.end.x) < 1 }!
near(min(topWall.start.x, topWall.end.x), -0.075, "top wall of A starts at the outer corner")
near(max(topWall.start.x, topWall.end.x), 4.1, "top wall of A runs to the partition axis and meets B's top wall there")

// Г-образная комната (коридор с плечами 1,2 м): «снаружи» определяется у каждой стены; внутренний угол без дыры.
let lOutline = [p(0, 0), p(4, 0), p(4, 1.2), p(1.2, 1.2), p(1.2, 3), p(0, 3)]
let lPieces: [CADWalls.Piece] = lOutline.indices.map { k in
    let s = lOutline[k], e = lOutline[(k + 1) % lOutline.count]
    let mid = (s + e) * 0.5, d = e - s
    let n = PlanPoint(x: -d.y / d.length, y: d.x / d.length)
    let probe = mid + n * 0.05
    return CADWalls.Piece(start: s, end: e, height: 2.7, room: 0, inside: PlanMath.contains(lOutline, probe) ? probe : mid - n * 0.05)
}
let lWalls = CADWalls.merge(lPieces, standard: 0.15)
check(lWalls.count == 6, "L room: 6 walls")
let lEnds = lWalls.flatMap { [$0.start, $0.end] }
for corner in [p(-0.075, -0.075), p(4.075, -0.075), p(4.075, 1.275), p(1.275, 1.275), p(1.275, 3.075), p(-0.075, 3.075)] {
    check(lEnds.filter { $0.distance(to: corner) < 1e-6 }.count == 2, "L corner \(corner) shared by two walls")
}

print("CAD walls tests passed: \(passed)")
