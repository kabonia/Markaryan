import Foundation

// 2D‑план студии: перетаскивание стены, проём по касанию, зазоры, выравнивание (StudioPlanMath). Run: sh Tests/run.sh
var failures = 0
var passed = 0
func check(_ ok: Bool, _ message: String) {
    if ok { passed += 1 } else { failures += 1; print("FAIL:", message) }
}
func near(_ a: Double, _ b: Double, _ tolerance: Double, _ message: String) { check(abs(a - b) <= tolerance, "\(message): \(a) ≠ \(b)") }
func pt(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }

func rectangle(_ width: Double, _ depth: Double) -> FloorPlan {
    let outline = [pt(0, 0), pt(width, 0), pt(width, depth), pt(0, depth)]
    let segments = outline.indices.map { PlanSegment(kind: .wall, start: outline[$0], end: outline[($0 + 1) % outline.count], height: 2.7) }
    return FloorPlan(name: "Комната", source: .lidar, segments: segments, objects: [], floorPolygon: outline, ceilingHeight: 2.7, modelFilename: nil)
}

let room = rectangle(4, 3)
let sides = PlanWalls.numbered(room)
check(sides.count == 4, "four walls")

// Правая стена (x = 4) тянется на +0,5 м: верхняя/нижняя стена становится 4,5 м, комната — 4,5 × 3.
if let right = sides.first(where: { abs(($0.start.x + $0.end.x) / 2 - 4) < 0.01 }) {
    if let drag = StudioPlanMath.wallDrag(plan: room, wall: right.number, by: pt(0.5, 0)) {
        near(drag.length, 4.5, 1e-6, "dragged wall length")
        if let edited = try? PlanEditor.setWallLength(room, wall: drag.previous, to: drag.length) {
            near(edited.width, 4.5, 1e-6, "room width after drag")
            near(edited.depth, 3, 1e-6, "room depth after drag")
        } else {
            check(false, "setWallLength after drag")
        }
    } else {
        check(false, "wallDrag returned nil")
    }
    // Тянут вдоль стены — длина не меняется (c = 0 у предыдущей стены не бывает в прямоугольнике, но сдвиг вдоль — ноль).
    if let along = StudioPlanMath.wallDrag(plan: room, wall: right.number, by: pt(0, 0.7)) {
        near(along.length, 4, 1e-6, "drag along the wall keeps the length")
    }
} else {
    check(false, "right wall found")
}

// Окно, касание в 1,0 м от начала 3‑метровой стены: from = 0,4 (ширина 1,2).
if let side = sides.first(where: { abs($0.length - 3) < 0.01 }) {
    let tap = side.point(1.0, offset: 0.1)
    if let spec = StudioPlanMath.openingSpec(template: .window(wall: 0, from: 0), at: tap, in: room, tolerance: 0.35) {
        check(spec.wall == side.number, "opening on the tapped wall")
        near(spec.from, 0.4, 1e-6, "window from")
        near(spec.width, 1.2, 1e-6, "window width")
        check((try? PlanEditor.addOpening(room, spec)) != nil, "window can be added")
    } else {
        check(false, "openingSpec returned nil")
    }
    check(StudioPlanMath.openingSpec(template: .door(wall: 0, from: 0), at: pt(2, 1.5), in: room, tolerance: 0.35) == nil, "middle of the room is no wall")
}

// Зазоры предмета 1 × 1 в центре комнаты 4 × 3: 1,5 и 1,0.
let item = DesignFurniture(name: "Стол", kind: "table", x: 2, y: 1.5, width: 1, depth: 1, rotation: 0)
let gaps = StudioPlanMath.gaps(item, in: room).map(\.length).sorted()
check(gaps.count == 4, "four gaps")
if gaps.count == 4 {
    near(gaps[0], 1.0, 1e-6, "gap y")
    near(gaps[1], 1.0, 1e-6, "gap y'")
    near(gaps[2], 1.5, 1e-6, "gap x")
    near(gaps[3], 1.5, 1e-6, "gap x'")
}

// Выравнивание: край в 4 см от края соседа прилипает; повёрнутый на 30° — нет.
let neighbour = DesignFurniture(name: "Тумба", kind: "storage", x: 1, y: 0.5, width: 1, depth: 0.5, rotation: 0)
let moving = DesignFurniture(name: "Тумба", kind: "storage", x: 1.04, y: 2, width: 1, depth: 0.5, rotation: 0)
let aligned = StudioPlanMath.align(moving, to: [neighbour], tolerance: 0.06)
near(aligned.item.x, 1, 1e-9, "aligned x")
check(!aligned.guides.isEmpty, "alignment guide")
var tilted = moving; tilted.rotation = 30
check(StudioPlanMath.align(tilted, to: [neighbour], tolerance: 0.06).guides.isEmpty, "no alignment when tilted")

// Угол: 5° шаги, у 90° прилипает.
near(StudioPlanMath.snappedAngle(86), 90, 1e-9, "snap to 90")
near(StudioPlanMath.snappedAngle(47), 45, 1e-9, "5° steps")

// Ручка угла: правый нижний угол 1 × 1 тянут к (3, 2.5) — противоположный (1,5; 1) на месте.
let resized = StudioPlanMath.resized(item, corner: (1, 1), to: pt(3, 2.5))
near(resized.width, 1.5, 1e-9, "resized width")
near(resized.depth, 1.5, 1e-9, "resized depth")
near(resized.x - resized.width / 2, 1.5, 1e-9, "fixed corner x")

// Рулетка: точка у угла прилипает к углу.
let snapped = StudioPlanMath.snapPoint(pt(3.95, 0.06), in: room, tolerance: 0.1)
near(snapped.x, 4, 1e-9, "snap x"); near(snapped.y, 0, 1e-9, "snap y")

print("StudioPlan: \(passed) passed, \(failures) failed")
if failures > 0 { exit(1) }
