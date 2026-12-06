import Foundation

// Вид из окна квартиры: точки у окон, балкон/лоджия, план фона (вид по этажу, высота, поворот, солнце).
// Run: sh Tests/run.sh

var passed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) { if !c() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ tol: Double, _ name: String) { check(abs(a - b) <= tol, "\(name): \(a) ≠ \(b)") }

func segment(_ kind: PlanSegment.Kind, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, elevation: Double? = nil) -> PlanSegment {
    PlanSegment(kind: kind, start: PlanPoint(x: x1, y: y1), end: PlanPoint(x: x2, y: y2), height: kind == .window ? 1.5 : 2.05, elevation: elevation)
}
func plan(_ name: String, _ outline: [(Double, Double)], extra: [PlanSegment]) -> FloorPlan {
    let points = outline.map { PlanPoint(x: $0.0, y: $0.1) }
    let walls = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % points.count], height: 2.7) }
    return FloorPlan(name: name, source: .lidar, segments: walls + extra, objects: [], floorPolygon: points, ceilingHeight: 2.7, modelFilename: nil)
}
func room(_ p: FloorPlan) -> WalkRoom {
    let xs = p.floorPolygon.map(\.x), ys = p.floorPolygon.map(\.y)
    return WalkRoom(id: p.id, name: p.name, plan: p, label: PlanPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2))
}

// Гостиная 4 × 3: окно на северной стене (y = 0) и маленькое на восточной; спальня без окон; кухня с окном
// в лоджию; лоджия 3,2 × 1,2 перед кухней (y от −1,3 до −0,1) с остеклением во всю длину.
let living = plan("Гостиная", [(0, 0), (4, 0), (4, 3), (0, 3)], extra: [segment(.window, 1, 0, 3, 0), segment(.window, 4, 1, 4, 1.8), segment(.door, 1, 3, 1.8, 3)])
let bedroom = plan("Спальня", [(0, 3.1), (4, 3.1), (4, 6), (0, 6)], extra: [segment(.door, 1, 3.1, 1.8, 3.1)])
let kitchen = plan("Кухня", [(5, 0), (8.2, 0), (8.2, 3), (5, 3)], extra: [segment(.window, 6, 0, 7.5, 0)])
let loggia = plan("Комната 4", [(5, -1.3), (8.2, -1.3), (8.2, -0.1), (5, -0.1)], extra: [segment(.window, 5.1, -1.3, 8.1, -1.3, elevation: 0.1), segment(.door, 5.3, -0.1, 6, -0.1)])
let map = WalkMap(rooms: [room(living), room(bedroom), room(kitchen), room(loggia)])

let spots = WindowViews.spots(map: map)
// Окно на северной стене: точка внутри гостиной, 0,7 м от окна, взгляд на север, чуть вниз.
let north = spots.first { $0.room == 0 && $0.side == .north }
check(north != nil, "north window spot")
if let north {
    check(living.contains(north.pose.point), "spot inside the room: \(north.pose.point)")
    near(north.pose.y, 0.7, 1e-6, "0.7 m from the window")
    near(north.pose.x, 2, 1e-6, "in front of the middle")
    near(north.pose.direction.x, 0, 1e-6, "looks north x")
    near(north.pose.direction.y, -1, 1e-6, "looks north y")
    check(north.pose.pitch < 0, "looks slightly down")
    check(!north.balcony, "living room is not a balcony")
}
check(spots.contains { $0.room == 0 && $0.side == .east }, "east window of the living room")
// Без окон — нет точек; окно кухни в лоджию — не вид наружу.
check(!spots.contains { $0.room == 1 }, "no windows — no spots")
check(!spots.contains { $0.room == 2 }, "kitchen window opens into the loggia — skipped")
// Лоджия: по форме (3,2 × 1,2, остекление во всю длину), первой в списке, вид на север.
check(Balcony.isBalcony(loggia), "loggia 3.2 × 1.2 by shape")
check(spots.first?.room == 3 && spots.first?.balcony == true && spots.first?.side == .north, "balcony first: \(spots.map(\.room))")
check(Balcony.needsParapet(loggia.windows[0]), "floor-to-ceiling glazing needs a parapet")
check(!Balcony.needsParapet(living.windows[0]), "ordinary sill — no parapet")
// По названию; кухня 3 × 4 — не балкон.
check(Balcony.isBalcony(plan("Лоджия", [(0, 0), (3, 0), (3, 3), (0, 3)], extra: [])), "loggia by name")
check(Balcony.isBalcony(plan("Балкон", [(0, 0), (2, 0), (2, 1), (0, 1)], extra: [])), "balcony by name")
check(!Balcony.isBalcony(plan("Кухня", [(0, 0), (3, 0), (3, 4), (0, 4)], extra: [segment(.window, 0.5, 0, 2.5, 0)])), "kitchen 3 × 4 is not a balcony")
check(!Balcony.isBalcony(plan("Коридор", [(0, 0), (5, 0), (5, 1.2), (0, 1.2)], extra: [])), "corridor without windows is not a balcony")

// Главная сторона окон — север (лоджия 3 м + гостиная 2 м против 0,8 м на восток).
check(WindowViews.mainSide(map: map) == .north, "main window side")
check(WindowViews.mainSide(map: WalkMap(rooms: [room(bedroom)])) == nil, "no windows — no side")

// Вид по этажам: 2 — двор, 7 — город (крупный город) / парк, 12 — город, 20 — панорама.
func setting(_ floor: Int, city: String = "Казань", big: Bool = true) -> ObjectSetting {
    ObjectSetting(kind: .apartment, floor: floor, floors: 25, outlook: nil, city: city, bigCity: big)
}
check(BackdropPlan.make(setting: setting(2), map: map).key == "courtyard", "floor 2 → courtyard")
check(BackdropPlan.make(setting: setting(7), map: map).key == "city", "floor 7 big city → city")
check(BackdropPlan.make(setting: setting(7, big: false), map: map).key == "park", "floor 7 small town → park")
check(BackdropPlan.make(setting: setting(12), map: map).key == "city", "floor 12 → city")
check(BackdropPlan.make(setting: setting(20), map: map).key == "skyline", "floor 20 → skyline")
check(BackdropPlan.make(setting: setting(9, city: "Сочи"), map: map).key == "sea", "Sochi 9th floor → sea")
check(BackdropPlan.make(setting: setting(2, city: "Сочи"), map: map).key == "courtyard", "Sochi 2nd floor → courtyard")
var chosen = setting(20, city: "Сочи"); chosen.outlook = .park
check(BackdropPlan.make(setting: chosen, map: map).key == "park", "chosen outlook wins")
// Высота глаза и уровень двухуровневой квартиры.
near(BackdropPlan.make(setting: setting(7), map: map).eyeHeight, 20.75, 1e-9, "eye on the 7th floor")
let upper = BackdropPlan.make(setting: setting(7), map: map, levelIndex: 1)
check(upper.floor == 8, "second level is one floor higher")
near(upper.eyeHeight, 23.75, 1e-9, "eye on the 8th floor")
check(BackdropPlan.make(setting: setting(1), map: map).groundPlane, "first floor — courtyard plane under the windows")
check(!BackdropPlan.make(setting: setting(3), map: map).groundPlane, "third floor — no plane")
// Детерминированно: тот же объект — тот же фон.
check(BackdropPlan.make(setting: setting(7), map: map) == BackdropPlan.make(setting: setting(7), map: map), "deterministic")

// Панорама ↔ направления: середина — север, восток — 0,75; поворот ставит середину против главной стены.
near(BackdropPlan.u(of: PlanPoint(x: 0, y: -1)), 0.5, 1e-9, "north is the middle")
near(BackdropPlan.u(of: PlanPoint(x: 1, y: 0)), 0.75, 1e-9, "east is 0.75")
near(BackdropPlan.u(of: PlanPoint(x: 0, y: 1)), 0, 1e-9, "south is the seam")
for u in [0.1, 0.37, 0.5, 0.81] {
    near(BackdropPlan.u(of: BackdropPlan.direction(u: u)), u, 1e-9, "round trip \(u)")
}
let plan7 = BackdropPlan.make(setting: setting(7), map: map)
near(plan7.roll, 0, 1e-9, "north windows — no roll")
let eastMap = WalkMap(rooms: [room(plan("Комната", [(0, 0), (3, 0), (3, 3), (0, 3)], extra: [segment(.window, 3, 0.5, 3, 2.5)]))])
near(BackdropPlan.make(setting: setting(7), map: eastMap).roll, 0.25, 1e-9, "east windows — quarter turn")
let sun = plan7.sunDirection
near(sun.x * sun.x + sun.up * sun.up + sun.y * sun.y, 1, 1e-9, "sun direction is a unit vector")
check(sun.up > 0.5 && sun.up < 0.7, "sun 34–42° high: \(sun.up)")
near(BackdropPlan.elevation(z: 20.75, distance: 40, eye: 20.75), 0, 1e-12, "eye level is the horizon")
check(BackdropPlan.elevation(z: 0, distance: 40, eye: 20.75) < -0.4, "ground 40 m away is well below the horizon from the 7th floor")

var random = SeededRandom(seed: 42), again = SeededRandom(seed: 42)
check((0..<5).map { _ in random.next() } == (0..<5).map { _ in again.next() }, "seeded random repeats")
check((0..<1000).allSatisfy { _ in let v = random.next(); return v >= 0 && v < 1 }, "seeded random in 0…1")

print("Window tests passed: \(passed)")
