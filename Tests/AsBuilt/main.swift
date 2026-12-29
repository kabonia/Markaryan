import Foundation

// Приёмка по LiDAR: скан готовой комнаты против проекта — совмещение, отклонения, допуски, итог (AsBuiltCheck). Run: sh Tests/run.sh
var failures = 0
var passed = 0
func check(_ ok: Bool, _ message: String) {
    if ok { passed += 1 } else { failures += 1; print("FAIL:", message) }
}
func near(_ a: Double, _ b: Double, _ tolerance: Double, _ message: String) { check(abs(a - b) <= tolerance, "\(message): \(a) ≠ \(b)") }
func pt(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }

/// Комната по контуру: стены по сторонам, дверь на левой стене, окно на верхней, колонна в комнате, потолок 2,7.
func room(_ outline: [PlanPoint], door: Bool = true, window: Bool = true, column: Bool = true) -> FloorPlan {
    var segments = outline.indices.map { PlanSegment(kind: .wall, start: outline[$0], end: outline[($0 + 1) % outline.count], height: 2.7) }
    if door {
        var d = PlanSegment(kind: .door, start: pt(0, 1.0), end: pt(0, 1.9), height: 2.1)
        d.elevation = 0
        segments.append(d)
    }
    if window {
        var w = PlanSegment(kind: .window, start: pt(1.2, 0), end: pt(2.7, 0), height: 1.5)
        w.elevation = 0.85
        segments.append(w)
    }
    var plan = FloorPlan(name: "Проект", source: .lidar, segments: segments, objects: [], floorPolygon: outline, ceilingHeight: 2.7, modelFilename: nil)
    if column { plan.columns = [PlanColumn(center: pt(2.2, 2.0), width: 0.4, depth: 0.4)] }
    return plan
}
let rectangle = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
let design = room(rectangle)

/// Свои координаты скана: поворот на `degrees` вокруг начала и сдвиг (независимо от AsBuiltCheck.transformed).
func scanFrame(_ plan: FloorPlan, degrees: Double, shift: PlanPoint) -> FloorPlan {
    let a = degrees * Double.pi / 180, c = cos(a), s = sin(a)
    func move(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * c - p.y * s + shift.x, y: p.x * s + p.y * c + shift.y) }
    var out = plan
    out.id = UUID()
    out.segments = plan.segments.map { var m = $0; m.start = move($0.start); m.end = move($0.end); return m }
    out.floorPolygon = plan.floorPolygon.map(move)
    out.columns = plan.columns.map { var m = $0; m.center = move($0.center); m.rotation += a; return m }
    return out
}
/// Каждая точка плана с x == from (стены, контур, проёмы на этой линии) переезжает на x == to.
func movingX(_ plan: FloorPlan, from: Double, to: Double) -> FloorPlan {
    func move(_ p: PlanPoint) -> PlanPoint { abs(p.x - from) < 1e-9 ? PlanPoint(x: to, y: p.y) : p }
    var out = plan
    out.segments = plan.segments.map { var m = $0; m.start = move($0.start); m.end = move($0.end); return m }
    out.floorPolygon = plan.floorPolygon.map(move)
    return out
}
func issues(_ report: AsBuiltReport) -> [AsBuiltFinding] { report.findings.filter { $0.status != .ok } }
/// Стена проекта, обе точки которой лежат на x == value.
func wallAt(x value: Double, _ report: AsBuiltReport) -> AsBuiltFinding? {
    report.findings.first { $0.group == .walls && $0.designShape.count == 2 && $0.designShape.allSatisfy { abs($0.x - value) < 1e-6 } }
}
func wallAt(y value: Double, _ report: AsBuiltReport) -> AsBuiltFinding? {
    report.findings.first { $0.group == .walls && $0.designShape.count == 2 && $0.designShape.allSatisfy { abs($0.y - value) < 1e-6 } }
}
func describe(_ list: [AsBuiltFinding]) -> String { list.map { "\($0.id) \($0.status) \(String(format: "%.2f", $0.value))" }.joined(separator: ", ") }

// MARK: - 1. Тот же план — всё в допуске

let same = AsBuiltCheck.compare(design: design, asBuilt: design)
check(issues(same).isEmpty, "same plan: no issues, got \(describe(issues(same)))")
check(same.verdict == .accepted, "same plan: accepted, got \(same.verdict)")
check(same.score == 100, "same plan: score 100, got \(same.score)")
check(same.findings(in: .walls).count == 4, "same plan: 4 walls, got \(same.findings(in: .walls).count)")
check(same.findings(in: .corners).count == 4, "same plan: 4 corners, got \(same.findings(in: .corners).count)")
check(same.findings(in: .openings).count == 2, "same plan: door and window, got \(same.findings(in: .openings).count)")
check(same.findings(in: .columns).count == 1, "same plan: one column")
check(same.findings(in: .height).count == 1 && same.findings(in: .area).count == 1, "same plan: height and area")
near(same.alignment.rotation, 0, 1e-9, "same plan: no rotation")
near(same.alignment.translation.length, 0, 1e-9, "same plan: no shift")
check(same.alignment.reliable && same.alignment.matchedWalls > 0.99, "same plan: every wall matched")
for corner in same.findings(in: .corners) { near(corner.design ?? 0, 90, 1e-9, "same plan: \(corner.id) is 90°") }
check(same.findings.first { $0.id == "door-1" }?.isDoor == true, "same plan: door-1 is a door")
check(same.worst.isEmpty && same.okCount == same.findings.count, "same plan: nothing worst")

// MARK: - 2. Сдвинутая и повёрнутая копия — после совмещения всё в допуске

for (degrees, shift) in [(37.0, pt(5.2, -3.1)), (90.0, pt(-2, 7)), (200.0, pt(10, 10)), (-63.5, pt(0.3, 0.1)), (180.0, pt(0, 0)), (1.3, pt(-0.42, 0.18))] {
    let copy = scanFrame(design, degrees: degrees, shift: shift)
    let report = AsBuiltCheck.compare(design: design, asBuilt: copy)
    check(issues(report).isEmpty, "copy \(degrees)°: no issues, got \(describe(issues(report)))")
    check(report.verdict == .accepted && report.score >= 99, "copy \(degrees)°: accepted 99+, got \(report.verdict) \(report.score)")
    let expected = -degrees * Double.pi / 180
    let turn = atan2(sin(report.alignment.rotation - expected), cos(report.alignment.rotation - expected))
    near(turn, 0, 1e-6, "copy \(degrees)°: rotation found")
    // Точка скана ложится на свою точку проекта.
    if let corner = copy.floorPolygon.first { near(report.alignment.apply(corner).distance(to: design.floorPolygon[0]), 0, 1e-6, "copy \(degrees)°: corner lands home") }
    for wall in report.findings(in: .walls) { near(wall.value, 0, 0.01, "copy \(degrees)°: \(wall.id) offset") }
}

// Стены скана в другом порядке и в обратную сторону — то же.
var reversed = scanFrame(design, degrees: 15, shift: pt(1, 1))
reversed.segments = reversed.segments.reversed().map { var m = $0; let s = m.start; m.start = m.end; m.end = s; return m }
reversed.floorPolygon = reversed.floorPolygon.reversed()
let reversedReport = AsBuiltCheck.compare(design: design, asBuilt: reversed)
check(issues(reversedReport).isEmpty, "reversed walls: no issues, got \(describe(issues(reversedReport)))")

// MARK: - 3. Одна стена построена на 35 мм дальше — замечание только у неё

let wider = scanFrame(movingX(design, from: 4, to: 4.035), degrees: 12, shift: pt(1, 2))
let widerReport = AsBuiltCheck.compare(design: design, asBuilt: wider)
let widerIssues = issues(widerReport)
check(widerIssues.count == 1, "wall +35: exactly one issue, got \(describe(widerIssues))")
if let right = wallAt(x: 4, widerReport) {
    check(right.status == .fail, "wall +35: right wall fails, got \(right.status)")
    near(right.value, 35, 0.5, "wall +35: right wall is 35 mm out (+ = outward)")
    near(right.tolerance, 15, 1e-9, "wall +35: tolerance of a 3 m wall is ±15 mm")
    check(widerIssues.first?.id == right.id, "wall +35: the issue is the right wall")
    near(right.lengthDelta ?? 99, 0, 0.5, "wall +35: right wall keeps its length")
    check(right.offsets.count == 2 && right.offsets.allSatisfy { abs($0 - 35) < 0.5 }, "wall +35: parallel shift, got \(right.offsets)")
} else { check(false, "wall +35: right wall finding") }
if let left = wallAt(x: 0, widerReport) { near(left.value, 0, 0.5, "wall +35: left wall stays") }
if let top = wallAt(y: 0, widerReport) {
    check(top.status == .ok, "wall +35: top wall ok")
    near(top.lengthDelta ?? 0, 35, 0.5, "wall +35: top wall 35 mm longer (consequence, not an issue)")
}
for corner in widerReport.findings(in: .corners) { near(corner.value, 0, 0.01, "wall +35: \(corner.id) still square") }
if let area = widerReport.findings(in: .area).first {
    check(area.status == .ok, "wall +35: area within 1 %")
    near(area.value, 0.105 / 11.84 * 100, 0.01, "wall +35: net area +0.89 % (column excluded)")
}
check(widerReport.verdict == .rework && widerReport.score <= 69, "wall +35: needs rework, got \(widerReport.verdict) \(widerReport.score)")
check(widerReport.worst.first?.id == wallAt(x: 4, widerReport)?.id, "wall +35: worst is the right wall")
for item in widerReport.findings(in: .openings) + widerReport.findings(in: .columns) { near(item.value, 0, 0.5, "wall +35: \(item.id) in place") }

// Внутрь на 35 мм — знак минус.
let narrower = AsBuiltCheck.compare(design: design, asBuilt: scanFrame(movingX(design, from: 4, to: 3.965), degrees: -20, shift: pt(3, 0)))
if let right = wallAt(x: 4, narrower) {
    near(right.value, -35, 0.5, "wall −35: right wall 35 mm in")
    check(right.status == .fail, "wall −35: fails")
}
check(issues(narrower).count == 1, "wall −35: one issue, got \(describe(issues(narrower)))")

// Левая стена (с дверью) на 35 мм дальше: дверь едет вместе со стеной — это отклонение стены, а не двери.
let leftOut = AsBuiltCheck.compare(design: design, asBuilt: scanFrame(movingX(design, from: 0, to: -0.035), degrees: 50, shift: pt(-1, 4)))
check(issues(leftOut).map(\.id) == [wallAt(x: 0, leftOut)?.id ?? "?"], "left wall +35: only that wall, got \(describe(issues(leftOut)))")

// MARK: - 4. Допуски

var generous = AsBuiltTolerances.standard
generous.wallPer2m = 25
generous.wallMax = 40
let generousReport = AsBuiltCheck.compare(design: design, asBuilt: wider, tolerances: generous)
check(issues(generousReport).isEmpty, "tolerances ±25/2 m: 35 mm on 3 m ok, got \(describe(issues(generousReport)))")
check(generousReport.verdict == .accepted, "tolerances ±25/2 m: accepted")
near(wallAt(x: 4, generousReport)?.tolerance ?? 0, 37.5, 1e-9, "tolerances ±25/2 m: 37.5 mm on 3 m")
var softer = AsBuiltTolerances.standard
softer.remarkFactor = 2.5
check(wallAt(x: 4, AsBuiltCheck.compare(design: design, asBuilt: wider, tolerances: softer))?.status == .warn, "remark factor 2.5: 35 mm is a remark")
near(AsBuiltTolerances.standard.wall(1.2), 10, 1e-9, "wall tolerance: short wall ±10")
near(AsBuiltTolerances.standard.wall(3), 15, 1e-9, "wall tolerance: 3 m ±15")
near(AsBuiltTolerances.standard.wall(6.5), 20, 1e-9, "wall tolerance: long wall capped at ±20")
check(AsBuiltTolerances.standard.status(ratio: 1) == .ok, "status: exactly the tolerance is ok")
check(AsBuiltTolerances.standard.status(ratio: 1.2) == .warn && AsBuiltTolerances.standard.status(ratio: 1.6) == .fail, "status bands")
// Сохранение: старое (пустое) сохранение читается по умолчанию, круг туда‑обратно — без потерь.
if let empty = try? JSONDecoder().decode(AsBuiltTolerances.self, from: Data("{}".utf8)) { check(empty == .standard, "tolerances: lenient decoding") }
else { check(false, "tolerances: decode {}") }
if let data = try? JSONEncoder().encode(generous), let back = try? JSONDecoder().decode(AsBuiltTolerances.self, from: data) { check(back == generous, "tolerances: round trip") }
var broken = AsBuiltTolerances.standard
broken.angle = -3
broken.area = .nan
check(broken.sanitized.angle > 0 && broken.sanitized.area == 1, "tolerances: sanitized")

// MARK: - 5. Дверь сдвинута

func movingDoor(_ plan: FloorPlan, by delta: Double) -> FloorPlan {
    var out = plan
    out.segments = plan.segments.map { segment in
        guard segment.kind == .door else { return segment }
        var m = segment
        m.start = segment.start + pt(0, delta)
        m.end = segment.end + pt(0, delta)
        return m
    }
    return out
}
let doorFar = AsBuiltCheck.compare(design: design, asBuilt: scanFrame(movingDoor(design, by: 0.04), degrees: 33, shift: pt(2, -1)))
check(issues(doorFar).map(\.id) == ["door-1"], "door +40: only the door, got \(describe(issues(doorFar)))")
if let door = doorFar.finding("door-1") {
    check(door.status == .fail, "door +40: fails")
    near(abs(door.alongShift ?? 0), 40, 0.5, "door +40: 40 mm along the wall")
    near(door.widthDelta ?? 99, 0, 0.5, "door +40: same width")
    near(abs(door.value), 40, 0.5, "door +40: main value")
    check(door.wall == wallAt(x: 0, doorFar)?.number, "door +40: on the left wall")
}
let doorNear = AsBuiltCheck.compare(design: design, asBuilt: scanFrame(movingDoor(design, by: -0.02), degrees: -71, shift: pt(0, 0)))
check(doorNear.finding("door-1")?.status == .warn, "door −20: a remark, got \(String(describing: doorNear.finding("door-1")?.status))")
check(doorNear.verdict == .remarks && (70...89).contains(doorNear.score), "door −20: accepted with remarks, got \(doorNear.verdict) \(doorNear.score)")
check(issues(doorNear).count == 1, "door −20: one issue, got \(describe(issues(doorNear)))")

// Окно уже на 20 мм (по 10 с каждой стороны) — замечание; шире на 40 — доработка.
func resizingWindow(_ plan: FloorPlan, by delta: Double) -> FloorPlan {
    var out = plan
    out.segments = plan.segments.map { segment in
        guard segment.kind == .window else { return segment }
        var m = segment
        m.start = segment.start - pt(delta / 2, 0)
        m.end = segment.end + pt(delta / 2, 0)
        return m
    }
    return out
}
let narrowWindow = AsBuiltCheck.compare(design: design, asBuilt: scanFrame(resizingWindow(design, by: -0.02), degrees: 8, shift: pt(1, 1)))
if let window = narrowWindow.finding("window-1") {
    check(window.status == .warn, "window −20: remark, got \(window.status)")
    near(window.widthDelta ?? 0, -20, 0.5, "window −20: width delta")
    near(window.alongShift ?? 99, 0, 0.5, "window −20: still centred")
} else { check(false, "window −20: finding") }
check(AsBuiltCheck.compare(design: design, asBuilt: resizingWindow(design, by: 0.04)).finding("window-1")?.status == .fail, "window +40: fails")
// Подоконник выше на 30 мм.
var sillUp = design
sillUp.segments = design.segments.map { var m = $0; if m.kind == .window { m.elevation = 0.88 }; return m }
let sillReport = AsBuiltCheck.compare(design: design, asBuilt: sillUp)
near(sillReport.finding("window-1")?.sillDelta ?? 0, 30, 1e-6, "sill +30: delta")
check(sillReport.finding("window-1")?.status == .fail, "sill +30: fails (±15)")

// Двери нет — доработка; лишний проём — замечание.
let noDoor = AsBuiltCheck.compare(design: design, asBuilt: room(rectangle, door: false))
check(noDoor.finding("door-1")?.kind == .openingMissing && noDoor.finding("door-1")?.status == .fail, "no door: missing, fails")
check(noDoor.verdict == .rework, "no door: rework")
var extraOpening = design
var arch = PlanSegment(kind: .opening, start: pt(4, 1.0), end: pt(4, 1.8), height: 2.1)
arch.elevation = 0
extraOpening.segments.append(arch)
let extraOpeningReport = AsBuiltCheck.compare(design: design, asBuilt: extraOpening)
check(extraOpeningReport.findings.contains { $0.kind == .openingExtra && $0.status == .warn }, "extra opening: remark")
// Окно на месте двери — другой вид проёма.
var swapped = design
swapped.segments = design.segments.map { var m = $0; if m.kind == .door { m.kind = .window; m.elevation = 0.85 }; return m }
check(AsBuiltCheck.compare(design: design, asBuilt: swapped).finding("door-1")?.kind == .openingKind, "door built as window: kind mismatch")

// MARK: - 6. Колонны

let noColumn = AsBuiltCheck.compare(design: design, asBuilt: scanFrame(room(rectangle, column: false), degrees: 27, shift: pt(-4, 2)))
check(noColumn.finding("column-1")?.kind == .columnMissing && noColumn.finding("column-1")?.status == .fail, "missing column: fails")
check(issues(noColumn).filter { $0.status == .fail }.map(\.id) == ["column-1"], "missing column: the only failure, got \(describe(issues(noColumn)))")
// Пол без колонны больше на её площадь (0,16 м² из 11,84) — площадь честно показывает это.
near(noColumn.finding("area")?.value ?? 0, 0.16 / 11.84 * 100, 0.01, "missing column: net floor area +1.35 %")
check(noColumn.verdict == .rework, "missing column: rework")
var shiftedColumn = design
shiftedColumn.columns[0].center = pt(2.22, 2.0)
let shiftedColumnReport = AsBuiltCheck.compare(design: design, asBuilt: scanFrame(shiftedColumn, degrees: 140, shift: pt(1, -3)))
if let column = shiftedColumnReport.finding("column-1") {
    near(column.shift ?? 0, 20, 0.5, "column +20: shift")
    check(column.status == .warn, "column +20: remark")
}
var extraColumn = design
extraColumn.columns.append(PlanColumn(center: pt(1.0, 2.4), width: 0.3, depth: 0.3))
let extraColumnReport = AsBuiltCheck.compare(design: design, asBuilt: extraColumn)
check(extraColumnReport.findings.contains { $0.kind == .columnExtra && $0.status == .warn }, "extra column: remark")
check(extraColumnReport.verdict == .remarks, "extra column: accepted with remarks")
var biggerColumn = design
biggerColumn.columns[0].width = 0.43
check(AsBuiltCheck.compare(design: design, asBuilt: biggerColumn).finding("column-1")?.status == .fail, "column 30 mm wider: fails")
var turnedColumn = design
turnedColumn.columns[0] = PlanColumn(center: pt(2.2, 2.0), width: 0.4, depth: 0.4, rotation: Double.pi / 2)
check(AsBuiltCheck.compare(design: design, asBuilt: turnedColumn).finding("column-1")?.status == .ok, "square column turned 90°: same")

// MARK: - 7. Высота потолка

var lower = design
lower.ceilingHeight = 2.675
check(AsBuiltCheck.compare(design: design, asBuilt: lower).finding("ceiling")?.status == .warn, "ceiling −25: remark")
lower.ceilingHeight = 2.665
let lowerReport = AsBuiltCheck.compare(design: design, asBuilt: lower)
check(lowerReport.finding("ceiling")?.status == .fail, "ceiling −35: fails")
near(lowerReport.finding("ceiling")?.value ?? 0, -35, 1e-6, "ceiling −35: value")

// MARK: - 8. Кривой угол: правая стена повёрнута на 1°

let tilt = tan(1 * Double.pi / 180) * 3
var crooked = movingX(design, from: 4, to: 4)
crooked.floorPolygon = [pt(0, 0), pt(4, 0), pt(4 + tilt, 3), pt(0, 3)]
crooked.segments = crooked.segments.map { segment in
    var m = segment
    if segment.kind == .wall, abs(segment.start.x - 4) < 1e-9, abs(segment.start.y - 3) < 1e-9 { m.start = pt(4 + tilt, 3) }
    if segment.kind == .wall, abs(segment.end.x - 4) < 1e-9, abs(segment.end.y - 3) < 1e-9 { m.end = pt(4 + tilt, 3) }
    return m
}
let crookedReport = AsBuiltCheck.compare(design: design, asBuilt: scanFrame(crooked, degrees: -45, shift: pt(2, 2)))
let badCorners = crookedReport.findings(in: .corners).filter { $0.status != .ok }
check(badCorners.count == 2, "tilted wall: two corners off, got \(describe(badCorners))")
for corner in badCorners {
    near(abs(corner.value), 1, 0.02, "tilted wall: \(corner.id) off by 1°")
    check(corner.status == .fail, "tilted wall: \(corner.id) fails (±0.5°)")
    check(corner.actualShape.count == 1, "tilted wall: \(corner.id) has its point")
}
if let right = wallAt(x: 4, crookedReport) {
    check(right.status == .fail, "tilted wall: the wall fails")
    near(right.offsets.map(abs).max() ?? 0, tilt * 1000, 1, "tilted wall: 52 mm at the far end")
    near(right.offsets.map(abs).min() ?? 99, 0, 1, "tilted wall: 0 at the near end")
}
check(wallAt(x: 0, crookedReport)?.status == .ok && wallAt(y: 0, crookedReport)?.status == .ok, "tilted wall: others ok")

// MARK: - 9. Г‑образная комната: угол 270° тоже угол

let lShape = [pt(0, 0), pt(5, 0), pt(5, 2), pt(3, 2), pt(3, 4), pt(0, 4)]
let lDesign = room(lShape, column: false)
let lReport = AsBuiltCheck.compare(design: lDesign, asBuilt: scanFrame(lDesign, degrees: 63, shift: pt(-7, 3)))
check(issues(lReport).isEmpty, "L room copy: no issues, got \(describe(issues(lReport)))")
check(lReport.findings(in: .corners).count == 6, "L room: 6 corners, got \(lReport.findings(in: .corners).count)")
check(lReport.findings(in: .corners).contains { abs(($0.design ?? 0) - 270) < 1e-6 }, "L room: one corner is 270°")
// Внутренняя стена уступа на 30 мм в комнату (x 3 → 2.97): только она.
let lMoved = AsBuiltCheck.compare(design: lDesign, asBuilt: scanFrame(movingX(lDesign, from: 3, to: 2.97), degrees: 10, shift: pt(1, 1)))
check(issues(lMoved).count == 1 && issues(lMoved).first?.group == .walls, "L room: notch wall 30 mm, got \(describe(issues(lMoved)))")

// MARK: - 10. Шум скана ±5 мм — всё в допуске

var seed: UInt64 = 0x2545F4914F6CDD1D
func noise(_ amplitude: Double) -> Double {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return (Double(seed >> 11) / Double(1 << 53) * 2 - 1) * amplitude
}
var noisy = design
var jitter: [String: PlanPoint] = [:]
func jittered(_ p: PlanPoint) -> PlanPoint {
    let key = String(format: "%.4f,%.4f", p.x, p.y)
    if let j = jitter[key] { return p + j }
    let j = pt(noise(0.005), noise(0.005))
    jitter[key] = j
    return p + j
}
noisy.segments = design.segments.map { var m = $0; m.start = jittered($0.start); m.end = jittered($0.end); return m }
noisy.floorPolygon = design.floorPolygon.map(jittered)
noisy.columns = design.columns.map { var m = $0; m.center = $0.center + pt(noise(0.005), noise(0.005)); return m }
noisy.ceilingHeight = 2.7 + noise(0.008)
let noisyReport = AsBuiltCheck.compare(design: design, asBuilt: scanFrame(noisy, degrees: 77, shift: pt(9, -2)))
check(noisyReport.verdict == .accepted, "noise ±5 mm: accepted, got \(noisyReport.verdict) \(describe(issues(noisyReport)))")
check(noisyReport.alignment.rms < 0.01, "noise ±5 mm: fit within 1 cm, got \(noisyReport.alignment.rms)")
check(noisyReport.score >= 90 && noisyReport.score < 100, "noise ±5 mm: score 90–99, got \(noisyReport.score)")

// MARK: - 11. Не та комната

let otherRoom = room([pt(0, 0), pt(7, 0), pt(7, 2.5), pt(0, 2.5)], column: false)
let otherReport = AsBuiltCheck.compare(design: design, asBuilt: scanFrame(otherRoom, degrees: 5, shift: pt(1, 1)))
check(!otherReport.alignment.reliable, "other room: not reliable, matched \(otherReport.alignment.matchedWalls)")
check(otherReport.verdict == .rework, "other room: rework")

// MARK: - 12. Оценка: чем больше отклонений, тем ниже

check(same.score > doorNear.score && doorNear.score > widerReport.score, "score: \(same.score) > \(doorNear.score) > \(widerReport.score)")
check(noColumn.score <= 69 && noColumn.score >= 0, "score: missing column within the rework band")
check(AsBuiltVerdict.remarks.title == "Принято с замечаниями", "verdict title")

// MARK: - 13. Скан без стен (только контур) и план без контура

var outlineOnly = scanFrame(design, degrees: 22, shift: pt(1, 1))
outlineOnly.segments = outlineOnly.segments.filter { $0.kind != .wall }
let outlineReport = AsBuiltCheck.compare(design: design, asBuilt: outlineOnly)
check(issues(outlineReport).isEmpty, "outline-only scan: walls from the floor outline, got \(describe(issues(outlineReport)))")
var wallsOnly = design
wallsOnly.floorPolygon = []
check(issues(AsBuiltCheck.compare(design: wallsOnly, asBuilt: scanFrame(wallsOnly, degrees: 30, shift: pt(0, 5)))).isEmpty, "walls-only plans: ok")

// MARK: - 14. Пример для показа: «Принято с замечаниями»

let living = room([pt(0, 0), pt(6.5, 0), pt(6.5, 5), pt(0, 5)], door: false, window: false, column: false)
var livingWithOpenings = living
var bigWindow = PlanSegment(kind: .window, start: pt(0.8, 0), end: pt(5.6, 0), height: 2.3)
bigWindow.elevation = 0.25
livingWithOpenings.segments += [bigWindow, PlanSegment(kind: .door, start: pt(6.5, 1.5), end: pt(6.5, 2.5), height: 2.1),
                                PlanSegment(kind: .door, start: pt(1.2, 5), end: pt(2.1, 5), height: 2.1),
                                PlanSegment(kind: .door, start: pt(0, 3.6), end: pt(0, 4.5), height: 2.1)]
let demoDesign = AsBuiltCheck.demoDesign(from: livingWithOpenings)
check(demoDesign.columns.count == 1 && demoDesign.columns[0].attached, "demo: a pilaster is added")
if let pilaster = demoDesign.columns.first { check(demoDesign.contains(pilaster.center), "demo: pilaster inside the room") }
let demoBuilt = AsBuiltCheck.demoAsBuilt(from: demoDesign)
let demo = AsBuiltCheck.compare(design: demoDesign, asBuilt: demoBuilt)
check(demo.verdict == .remarks, "demo: accepted with remarks, got \(demo.verdict) \(describe(issues(demo)))")
check(demo.warnCount == 2 && demo.failCount == 0, "demo: two remarks, got \(describe(issues(demo)))")
check(issues(demo).contains { $0.group == .walls && abs($0.value - 26) < 0.5 }, "demo: the wall is 26 mm out")
check(issues(demo).contains { $0.id == "door-1" && abs(abs($0.alongShift ?? 0) - 19) < 0.5 }, "demo: the entrance door is 19 mm off")
check(demo.finding("column-1")?.status == .ok, "demo: the pilaster moved with its wall is fine")
near(demo.finding("ceiling")?.value ?? 0, -12, 1e-6, "demo: ceiling −12 mm")
check((70...89).contains(demo.score), "demo: score 70–89, got \(demo.score)")
check(!demoBuilt.floorPolygon.isEmpty && demoBuilt.floorPolygon[0].distance(to: demoDesign.floorPolygon[0]) > 0.1, "demo: the scan is in its own coordinates")

// MARK: - 15. Чистка скана приёмки: кривой на 2° угол остаётся, дребезг 0,2° — выпрямляется

let raw = room([pt(0, 0), pt(4, 0.0007 * 4), pt(4, 3), pt(0, 3)], column: false)
let prepared = AsBuiltCheck.prepareScan(raw)
near(prepared.area, raw.area, 0.05, "prepare: area kept")
let skew = tan(2 * Double.pi / 180) * 3
let crookedRaw = room([pt(0, 0), pt(4, 0), pt(4 + skew, 3), pt(0, 3)], column: false)
let crookedPrepared = AsBuiltCheck.prepareScan(crookedRaw)
let crookedPreparedReport = AsBuiltCheck.compare(design: room(rectangle, column: false), asBuilt: crookedPrepared)
check(crookedPreparedReport.findings(in: .corners).contains { abs(abs($0.value) - 2) < 0.1 }, "prepare: a 2° corner stays crooked")


// MARK: Что это меняет

/// Комната 4 × 3 без колонны: кухня во всю нижнюю стену, шкаф под потолок у правой, стул посередине.
let bare = room(rectangle, column: false)
func piece(_ name: String, _ x: Double, _ y: Double, _ w: Double, _ d: Double, turn: Double, height: Double) -> DesignFurniture {
    DesignFurniture(name: name, kind: "storage", x: x, y: y, width: w, depth: d, rotation: turn, height: height)
}
let bottomTurn = PlanWalls.numbered(bare).first { $0.start.y > 2.9 && $0.end.y > 2.9 }!.itemRotation
let rightTurn = PlanWalls.numbered(bare).first { $0.start.x > 3.9 && $0.end.x > 3.9 }!.itemRotation
let kitchen = piece("Кухня", 2, 2.7, 3.98, 0.6, turn: bottomTurn, height: 0.9)
let closet = piece("Шкаф", 3.7, 0.8, 1.4, 0.6, turn: rightTurn, height: 2.69)
let chair = piece("Стул", 2, 1.5, 0.5, 0.5, turn: 0, height: 0.9)
let goods = [kitchen, closet, chair]
func impacts(_ built: FloorPlan) -> [BuiltImpact] {
    BuiltImpact.list(design: bare, report: AsBuiltCheck.compare(design: bare, asBuilt: built), furniture: goods)
}
check(impacts(bare).isEmpty, "impact: built as planned — nothing to say \(impacts(bare).map(\.text))")
var closer = impacts(movingX(bare, from: 4, to: 3.96))
let kitchenImpact = closer.first { $0.thing == .item("Кухня") }
check(kitchenImpact?.verdict == .wontFit && kitchenImpact?.size == "3,95 м", "impact: 4 cm shorter — the kitchen is ordered 3.95: \(closer.map { ($0.thing, $0.size ?? "", $0.text) })")
check(kitchenImpact?.text.contains("4 см") == true, "impact: says by how much: \(kitchenImpact?.text ?? "")")
check(!closer.contains { $0.thing == .item("Стул") }, "impact: things in the middle are not mentioned")
let roomier = impacts(movingX(bare, from: 4, to: 4.05))
check(roomier.first { $0.thing == .item("Кухня") }?.verdict == .order, "impact: longer wall — order wider: \(roomier.map(\.text))")
// Шкаф у боковой стены: она той же длины, а потолок ниже.
var low = bare; low.ceilingHeight = 2.66
let under = impacts(low)
check(under.first { $0.thing == .item("Шкаф") }?.verdict == .wontFit && under.first { $0.thing == .item("Шкаф") }?.size == "2,64 м", "impact: a lower ceiling: \(under.map(\.text))")
check(!under.contains { $0.thing == .item("Кухня") }, "impact: low things do not care about the ceiling")
/// Дверь 0,9 по плану (полотно 80) построили другой ширины.
func door(_ width: Double) -> FloorPlan {
    var plan = bare
    let i = plan.segments.firstIndex { $0.kind == .door }!
    plan.segments[i].start = pt(0, 1.45 - width / 2)
    plan.segments[i].end = pt(0, 1.45 + width / 2)
    return plan
}
let tight = impacts(door(0.86)).first { $0.thing == .door(1) }
check(tight?.verdict == .wontFit && tight?.size == "70 см", "impact: an 86 cm opening takes a 70 cm door: \(tight?.text ?? "nil")")
check(impacts(door(0.92)).allSatisfy { $0.verdict != .wontFit }, "impact: 2 cm wider still fits")
check(impacts(door(1.0)).first { $0.thing == .door(1) }?.size == "90 см", "impact: a metre takes a 90 cm door")
check(BuiltImpact.leaf(for: 0.89) == 0.8 && BuiltImpact.leaf(for: 0.65) == nil, "impact: leaf sizes")

// Кривая стена: сколько смеси и где бугор.
let flat = WallPlaster(area: 2, offs: Array(repeating: 0, count: 100))
check(flat?.layer == 3 && flat?.bags == 1, "plaster: a flat wall still takes the thinnest coat")
let wavy = WallPlaster(area: 6, offs: (0..<1000).map { Double($0 % 11) })
near(wavy?.layer ?? 0, 8, 0.2, "plaster: 0…10 mm waves — 8 mm on average")
check(wavy?.bags == 2, "plaster: 6 m² by 8 mm — two bags: \(wavy?.kilograms ?? 0)")
check(WallPlaster(area: 2, offs: [1, 2]) == nil, "plaster: too few points")
var field = [Float](repeating: 0, count: 120 * 90)
for y in 20..<40 { for x in 80..<100 { field[y * 120 + x] = 11 } }
for y in 60..<80 { for x in 10..<30 { field[y * 120 + x] = -6 } }
let bumps = BumpFinder.find(field, width: 120, height: 90, over: 2)
check(bumps.count == 2 && abs(bumps[0].mm - 11) < 0.1 && bumps[0].x > 0.65 && bumps[0].x < 0.85 && bumps[0].y < 0.45, "bump: found the hump \(bumps)")
check(bumps.last.map { $0.mm < -5 && $0.x < 0.3 } == true, "bump: and the pit")
check(BumpFinder.find([Float](repeating: .nan, count: 120 * 90), width: 120, height: 90, over: 2).isEmpty, "bump: no data — nothing")

print("AsBuilt tests: \(passed) passed, \(failures) failed")
if failures > 0 { exit(1) }
