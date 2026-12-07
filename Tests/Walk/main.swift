import Foundation

// 3D‑прогулка: стены и двери, скольжение вдоль стен, порядок и кадры тура. Run: sh Tests/run.sh

var passed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) { if !c() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ tol: Double, _ name: String) { check(abs(a - b) <= tol, "\(name): \(a) ≠ \(b)") }

func segment(_ kind: PlanSegment.Kind, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> PlanSegment {
    PlanSegment(kind: kind, start: PlanPoint(x: x1, y: y1), end: PlanPoint(x: x2, y: y2), height: kind == .window ? 1.5 : 2.05)
}
/// Как в скане: стены целиком по контуру, двери и окна — поверх стен.
func room(_ name: String, _ outline: [(Double, Double)], extra: [PlanSegment]) -> WalkRoom {
    let points = outline.map { PlanPoint(x: $0.0, y: $0.1) }
    let walls = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % points.count], height: 2.7) }
    let plan = FloorPlan(name: name, source: .lidar, segments: walls + extra, objects: [], floorPolygon: points, ceilingHeight: 2.7, modelFilename: nil)
    let xs = points.map(\.x), ys = points.map(\.y)
    return WalkRoom(id: UUID(), name: name, plan: plan, label: PlanPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2))
}

// Квартира: гостиная 4 × 3 (вход снизу) и спальня 4 × 3 за перегородкой 0,1 м, дверь между ними.
let living = room("Гостиная", [(0, 0), (4, 0), (4, 3), (0, 3)], extra: [segment(.door, 4, 1.1, 4, 1.9), segment(.door, 1, 3, 1.8, 3), segment(.window, 1, 0, 3, 0)])
let bedroom = room("Спальня", [(4.1, 0), (8.1, 0), (8.1, 3), (4.1, 3)], extra: [segment(.door, 4.1, 1.1, 4.1, 1.9), segment(.window, 5, 0, 7, 0)])
let map = WalkMap(rooms: [living, bedroom])

// Проёмы вырезаны из стен.
check(map.blockers.count >= 10, "walls split at doors: \(map.blockers.count)")
check(map.clearance(PlanPoint(x: 4.05, y: 1.5)) > 0.35, "doorway is free")

// Стена держит: в глухую часть не пройти, и ближе радиуса не подойти.
var p = PlanPoint(x: 3.5, y: 0.5)
for _ in 0..<20 { p = map.move(from: p, by: PlanPoint(x: 0.05, y: 0)) }
check(p.x <= 4 - WalkMap.radius + 1e-6 && p.x > 3.7, "stopped at the wall: \(p.x)")

// Через дверь — проходим в спальню.
p = PlanPoint(x: 3.5, y: 1.5)
for _ in 0..<30 { p = map.move(from: p, by: PlanPoint(x: 0.05, y: 0)) }
check(p.x > 4.8 && map.room(at: p) == 1, "walked through the door into the bedroom: \(p)")

// Наискосок в стену — скользим вдоль неё.
p = PlanPoint(x: 2.2, y: 2.6)
let slid = map.move(from: p, by: PlanPoint(x: 0.2, y: 0.2))
check(slid.x > 2.3 && slid.y <= 3 - WalkMap.radius + 1e-6, "slides along the wall: \(slid)")
// От стены отойти можно, даже если стоим слишком близко.
check(map.move(from: PlanPoint(x: 2.5, y: 2.9), by: PlanPoint(x: 0, y: -0.1)).y < 2.9, "can step away from a wall")

// Соседи и вход.
check(map.neighbours(of: 0).map(\.room) == [1] && map.neighbours(of: 1).map(\.room) == [0], "rooms connected by the door")
check(map.entrance(of: 0) != nil && map.entrance(of: 1) == nil, "entrance is in the living room")

// Тур: от входа в гостиную, потом спальня; кадры внутри комнат.
let order = map.tourOrder()
check(order.map(\.room) == [0, 1], "tour order from the entrance")
let shots = map.tour()
check(shots.count == 2 && shots[0].room == 0 && shots[1].room == 1, "one shot per room")
for s in shots {
    check(map.rooms[s.room].plan.contains(s.from.point) && map.rooms[s.room].plan.contains(s.to.point), "shot stays inside its room")
    check(s.duration >= 5 && s.duration <= 9, "shot duration")
    check(map.clearance(s.from.point) >= WalkMap.radius * 0.9, "shot starts away from walls")
}
near(shots[0].from.y, 2.4, 0.01, "first shot starts just inside the entrance")
near(shots[1].from.x, 4.6, 0.01, "bedroom shot starts just past the door")

// Плавность: начало и конец кадра, затемнение на стыке.
let s0 = shots[0]
check(WalkMap.pose(s0, at: 0) == s0.from, "pose at start")
let end = WalkMap.pose(s0, at: s0.duration)
near(end.x, s0.to.x, 1e-9, "pose at end x"); near(end.yaw, s0.to.yaw, 1e-9, "pose at end yaw")
let mid = WalkMap.pose(s0, at: s0.duration / 2)
near(mid.yaw, (s0.from.yaw + s0.to.yaw) / 2, 1e-9, "pan halfway")
check(WalkMap.tourFrame(shots, at: s0.duration + 0.1)?.shot == 1, "second shot after the first")
check((WalkMap.tourFrame(shots, at: s0.duration - 0.05)?.dark ?? 0) > 0.5, "fade to dark before the cut")
check((WalkMap.tourFrame(shots, at: s0.duration / 2)?.dark ?? 1) == 0, "no fade mid-shot")
near(WalkMap.duration(shots), shots[0].duration + shots[1].duration, 1e-9, "tour duration")

// Одна комната — два ракурса из разных углов.
let single = WalkMap(rooms: [room("Кухня", [(0, 0), (3.5, 0), (3.5, 3), (0, 3)], extra: [segment(.window, 1, 0, 2.5, 0)])])
let two = single.tour()
check(two.count == 2 && two[0].from.point.distance(to: two[1].from.point) > 1.5, "single room: two corners")

// Г‑образная комната: кадр не проходит сквозь внутренний угол.
let lRoom = WalkMap(rooms: [room("Г‑комната", [(0, 0), (6, 0), (6, 2), (2, 2), (2, 6), (0, 6)], extra: [segment(.door, 5, 0, 5.8, 0)])])
for s in lRoom.tour() { check(lRoom.clearPath(s.from.point, s.to.point), "L-room shot path is clear") }

// Колонна 0,4 × 0,4 посреди холла и пилон у верхней стены: сквозь них не пройти, как сквозь стену.
let hall = room("Холл", [(0, 0), (4, 0), (4, 3), (0, 3)], extra: [segment(.door, 1, 3, 1.8, 3)])
var hallPlan = hall.plan
hallPlan.columns = [PlanColumn(center: PlanPoint(x: 2, y: 1.5), width: 0.4, depth: 0.4),
                    PlanColumn(center: PlanPoint(x: 3, y: 0.15), width: 0.6, depth: 0.3, attached: true)]
let pillars = WalkMap(rooms: [WalkRoom(id: hall.id, name: hall.name, plan: hallPlan, label: hall.label)])
let openHall = WalkMap(rooms: [hall])
check(pillars.blockers.count == openHall.blockers.count + 8, "column and pilaster sides block: \(pillars.blockers.count)")
// В колонну упёрлись — стоим перед ней, не ближе радиуса; без колонны тот же путь идёт дальше.
p = PlanPoint(x: 0.8, y: 1.5)
for _ in 0..<40 { p = pillars.move(from: p, by: PlanPoint(x: 0.05, y: 0)) }
check(p.x <= 1.8 - WalkMap.radius + 1e-6 && p.x > 1.5, "stopped at the column: \(p)")
var q = PlanPoint(x: 0.8, y: 1.5)
for _ in 0..<40 { q = openHall.move(from: q, by: PlanPoint(x: 0.05, y: 0)) }
check(q.x > 2.5, "without the column the same walk goes on: \(q)")
check(!pillars.clearPath(PlanPoint(x: 1, y: 1.5), PlanPoint(x: 3, y: 1.5)), "no straight path through the column")
check(openHall.clearPath(PlanPoint(x: 1, y: 1.5), PlanPoint(x: 3, y: 1.5)), "the same path without the column is clear")
check(pillars.clearPath(PlanPoint(x: 1, y: 0.8), PlanPoint(x: 3, y: 0.8)), "the way past the column is clear")
// Наискосок на колонну — скользим мимо, ближе радиуса к ней не подходим.
p = PlanPoint(x: 1.2, y: 1.0)
for _ in 0..<60 {
    p = pillars.move(from: p, by: PlanPoint(x: 0.04, y: 0.025))
    check(hallPlan.columns[0].distance(to: p) >= WalkMap.radius - 1e-6, "never walks into the column: \(p)")
}
// Пилон держит так же: к стене за ним не подойти, сквозь него не пройти.
p = PlanPoint(x: 3, y: 1.5)
for _ in 0..<40 { p = pillars.move(from: p, by: PlanPoint(x: 0, y: -0.05)) }
check(p.y >= 0.3 + WalkMap.radius - 1e-6 && p.y < 0.6, "stopped at the pilaster: \(p)")
q = PlanPoint(x: 3, y: 1.5)
for _ in 0..<40 { q = openHall.move(from: q, by: PlanPoint(x: 0, y: -0.05)) }
check(q.y < 0.3, "without the pilaster only the wall stops the walk: \(q)")
check(!pillars.clearPath(PlanPoint(x: 3, y: 1), PlanPoint(x: 3, y: 0.1)), "no straight path through the pilaster")
check(openHall.clearPath(PlanPoint(x: 3, y: 1), PlanPoint(x: 3, y: 0.1)), "the same path without the pilaster is clear")

// Улица: участок, терраса у входа, выход через входную дверь и маршрут «изнутри — наружу».
guard let site = WalkSite(map: map) else { fatalError("FAIL: the house has a site") }
check(site.room == 0 && site.door != nil, "exit is the living room entrance")
near(site.out.x, 0, 1e-9, "exit looks down the plan (x)")
near(site.out.y, 1, 1e-9, "exit looks down the plan (y)")
check(site.terrace.count == 4 && site.terrace.allSatisfy { map.room(at: $0) == nil }, "terrace is outside the rooms")
check(site.contains(site.pose(.facade, map: map).point) && site.contains(site.pose(.yard, map: map).point), "stops are on the plot")
check(map.room(at: site.pose(.door, map: map).point) == 0, "door stop is inside the living room")
// Через дверь — на террасу и дальше до забора.
p = PlanPoint(x: 1.4, y: 2.2)
for _ in 0..<400 { p = site.move(in: map, from: p, by: PlanPoint(x: 0, y: 0.05)) }
check(map.room(at: p) == nil && p.y > 10, "walked out through the entrance to the fence: \(p)")
check(p.y <= site.plot.maxY - WalkSite.fenceInset + 1e-6, "the fence stops the walk: \(p)")
// Снаружи к стене дома — не ближе её толщины.
p = PlanPoint(x: 3, y: 5)
for _ in 0..<100 { p = site.move(in: map, from: p, by: PlanPoint(x: 0, y: -0.05)) }
check(p.y >= 3 + WalkSite.standoff - 1e-6 && p.y < 3.7, "outside, the wall keeps its distance: \(p)")
// И обратно в дом через дверь.
p = PlanPoint(x: 1.4, y: 5)
for _ in 0..<100 { p = site.move(in: map, from: p, by: PlanPoint(x: 0, y: -0.05)) }
check(map.room(at: p) == 0, "walked back in through the entrance: \(p)")
// Шаги маршрута.
check(!WalkGoal.reached(.exit, pose: site.pose(.door, map: map), site: site, map: map, turned: 0, walked: 0), "at the door — not out yet")
check(WalkGoal.reached(.exit, pose: site.pose(.terrace, map: map), site: site, map: map, turned: 0, walked: 0), "on the terrace — out")
check(WalkGoal.reached(.exit, pose: site.pose(.porch, map: map), site: site, map: map, turned: 0, walked: 0), "on the porch — out")
check(!WalkGoal.reached(.terrace, pose: site.pose(.porch, map: map), site: site, map: map, turned: 0, walked: 0), "porch looks away from the house — terrace not done")
check(WalkGoal.reached(.terrace, pose: site.pose(.terrace, map: map), site: site, map: map, turned: 0, walked: 0), "terrace stop looks back at the house")
check(WalkGoal.reached(.facade, pose: site.pose(.facade, map: map), site: site, map: map, turned: 0, walked: 0), "facade stop faces the house")
check(WalkGoal.reached(.yard, pose: site.pose(.yard, map: map), site: site, map: map, turned: 0, walked: 0), "yard stop is beside the house")
check(site.renderSpots(map: map).count >= 2, "street render spots")
// Дом без двери наружу: участок всё равно есть, выход — переходом.
check(WalkSite(map: single)?.door == nil && WalkSite(map: single) != nil, "no entrance door — still a site")

// Гараж с воротами 2,6 м: выход — через дверь дома, ворота закрыты (насквозь не пройти ни снаружи, ни изнутри).
let garage = room("Гараж", [(0, 0), (4, 0), (4, 5), (0, 5)], extra: [segment(.door, 0.8, 5, 3.4, 5), segment(.door, 4, 2, 4, 2.9)])
let home = room("Гостиная", [(4.1, 0), (8.1, 0), (8.1, 5), (4.1, 5)], extra: [segment(.door, 4.1, 2, 4.1, 2.9), segment(.door, 5.5, 5, 6.4, 5)])
let withGarage = WalkMap(rooms: [garage, home])
check(WalkSite.garageDoors(in: withGarage).count == 1, "one garage door")
check(WalkSite.isGarageDoor(segment(.door, 0, 0, 2.0, 0), room: garage) && !WalkSite.isGarageDoor(segment(.door, 0, 0, 2.0, 0), room: home), "2 m door is a gate only in a garage")
guard let garageSite = WalkSite(map: withGarage) else { fatalError("FAIL: the house with a garage has a site") }
check(garageSite.room == 1 && garageSite.door.map { abs($0.length - 0.9) < 1e-9 } == true, "exit is the house door, not the garage gate")
check(garageSite.garageDoors.count == 1, "the gate stays closed")
p = PlanPoint(x: 2.1, y: 8)
for _ in 0..<100 { p = garageSite.move(in: withGarage, from: p, by: PlanPoint(x: 0, y: -0.05)) }
check(withGarage.room(at: p) == nil && p.y >= 5 + WalkSite.standoff - 1e-6 && p.y < 5.6, "the closed gate stops the walk outside: \(p)")
p = PlanPoint(x: 2.1, y: 3)
for _ in 0..<100 { p = garageSite.move(in: withGarage, from: p, by: PlanPoint(x: 0, y: 0.05)) }
check(withGarage.room(at: p) == 0 && p.y <= 5 - WalkMap.radius + 1e-6, "the closed gate stops the walk inside: \(p)")
check(!garageSite.standable(PlanPoint(x: 2.1, y: 5.2), map: withGarage), "no standing in the closed gate")
p = PlanPoint(x: 5.95, y: 3)
for _ in 0..<200 { p = garageSite.move(in: withGarage, from: p, by: PlanPoint(x: 0, y: 0.05)) }
check(withGarage.room(at: p) == nil && p.y > 8, "out through the house door: \(p)")
// Наружу — только ворота: выходим через них, они открыты (не в списке закрытых).
let onlyGate = WalkMap(rooms: [room("Гараж", [(0, 0), (4, 0), (4, 5), (0, 5)], extra: [segment(.door, 0.8, 5, 3.4, 5)])])
check(WalkSite(map: onlyGate).map { $0.door != nil && $0.garageDoors.isEmpty } == true, "the only gate is the exit and stays open")

print("Walkthrough tests passed: \(passed)")
