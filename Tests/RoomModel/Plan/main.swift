import Foundation

// План комнаты → вход для «3D‑модели как есть»: стены, проёмы, предметы по слоям, колонны; модель остаётся на месте,
// когда план поворачивают и сдвигают.
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }

let corners = [PlanPoint(x: 0, y: 0), PlanPoint(x: 4, y: 0), PlanPoint(x: 4, y: 3), PlanPoint(x: 0, y: 3)]
var segments = corners.indices.map { PlanSegment(kind: .wall, start: corners[$0], end: corners[($0 + 1) % 4], height: 2.6) }
var door = PlanSegment(kind: .door, start: PlanPoint(x: 1, y: 0), end: PlanPoint(x: 1.9, y: 0), height: 2.05)
door.elevation = 0
var window = PlanSegment(kind: .window, start: PlanPoint(x: 4, y: 1), end: PlanPoint(x: 4, y: 2.2), height: 1.4)
window.elevation = 0.9
segments += [door, window, PlanSegment(kind: .opening, start: PlanPoint(x: 2.5, y: 3), end: PlanPoint(x: 3.4, y: 3), height: 2.1)]
var plan = FloorPlan(name: "Кухня", source: .lidar, segments: segments,
                     objects: [PlanObject(name: "Холодильник", center: PlanPoint(x: 3.6, y: 0.4), width: 0.6, depth: 0.65, rotation: 0, height: 1.9),
                               PlanObject(name: "Стол", center: PlanPoint(x: 2, y: 1.5), width: 1.2, depth: 0.8, rotation: 0.3, height: 0.75),
                               PlanObject(name: "Раковина", center: PlanPoint(x: 0.4, y: 2.6), width: 0.6, depth: 0.5, rotation: 0)],
                     floorPolygon: corners, ceilingHeight: 2.6, modelFilename: nil)
plan.columns = [PlanColumn(center: PlanPoint(x: 2, y: 2.8), width: 0.4, depth: 0.4)]
plan.placement = PlanPlacement(x: 1.5, y: -2, rotation: 0.4)

let room = RoomModelRoom(plan: plan, worldToRoom: RoomModelRoom.worldToRoom(plan: plan, floor: -1.2))
check(room.walls.count == 4 && room.polygon.count == 4 && abs(room.height - 2.6) < 1e-5, "стены \(room.walls.count), контур \(room.polygon.count)")
check(room.openings.count == 3, "проёмов \(room.openings.count)")
check(room.openings.contains { $0.kind == .window && abs($0.bottom - 0.9) < 1e-5 && abs($0.top - 2.3) < 1e-5 }, "окно: низ и верх")
check(room.openings.contains { $0.kind == .opening && $0.bottom == 0 && abs($0.top - 2.1) < 1e-5 }, "проём без двери")
check(room.boxes.count == 4, "коробок \(room.boxes.count)")
check(room.boxes.first { $0.name == "Холодильник" }?.layer == .appliance, "холодильник — техника")
check(room.boxes.first { $0.name == "Стол" }?.layer == .furniture, "стол — мебель")
check(room.boxes.first { $0.name == "Раковина" }?.layer == .plumbing, "раковина — сантехника")
check(room.boxes.contains { $0.layer == .structure && abs($0.size.y - 2.6) < 1e-5 }, "колонна — часть здания во всю высоту")
if let fridge = room.boxes.first(where: { $0.name == "Холодильник" }) { check(abs(fridge.center.y - 0.95) < 1e-5 && abs(fridge.size.y - 1.9) < 1e-5, "высота холодильника") }

// Точка скана (мир) попадает в ту же точку плана, что и через placement.
let scanPoint = plan.placement!.apply(PlanPoint(x: 3, y: 1))
let inRoom = LidarMesher.apply(room.worldToRoom, SIMD3(Float(scanPoint.x), -1.2 + 0.7, Float(scanPoint.y)))
check(abs(inRoom.x - 3) < 1e-4 && abs(inRoom.y - 0.7) < 1e-4 && abs(inRoom.z - 1) < 1e-4, "мир → комната по placement: \(inRoom)")

// Плоскости по плану: отверстие только у проёма без двери.
let model = RoomModelBuilder.build(chunks: [], room: room, views: [], image: { _ in nil })
check(model.surfaces.count == 6, "поверхностей \(model.surfaces.count)")
if model.surfaces.count == 6 {
    func solid(_ surface: RoomModelSurface) -> Float { surface.quads.reduce(0) { $0 + ($1.z - $1.x) * ($1.w - $1.y) } }
    check(abs(solid(model.surfaces[2]) - 4 * 2.6) < 0.01, "стена с дверью цела: \(solid(model.surfaces[2]))")
    check(abs(solid(model.surfaces[3]) - 3 * 2.6) < 0.01, "стена с окном цела: \(solid(model.surfaces[3]))")
    check(abs(solid(model.surfaces[4]) - (4 * 2.6 - 0.9 * 2.1)) < 0.25, "стена с проёмом: \(solid(model.surfaces[4]))")
}

// План повернули и сдвинули (выравнивание, сборка квартиры): модель остаётся на тех же стенах.
plan.scan3D = RoomScan3D(folder: "x.scan3d")
let modelPoint = SIMD3<Float>(3, 0.7, 1)           // точка модели = точка плана при сборке
let moved = plan.moved(turn: 0.7, shift: PlanPoint(x: 2, y: -1))
let c = cos(0.7), s = sin(0.7)
let expected = PlanPoint(x: 3 * c - 1 * s + 2, y: 3 * s + 1 * c - 1)
if let scan = moved.scan3D {
    let p = LidarMesher.apply(scan.matrix, modelPoint)
    check(abs(Double(p.x) - expected.x) < 1e-4 && abs(Double(p.z) - expected.y) < 1e-4 && abs(p.y - 0.7) < 1e-6, "после поворота плана: \(p) против \(expected)")
} else {
    check(false, "ссылка на модель потерялась при повороте")
}
let twice = moved.moved(turn: -0.2, shift: PlanPoint(x: 0.5, y: 0.25))
let c2 = cos(-0.2), s2 = sin(-0.2)
let expected2 = PlanPoint(x: expected.x * c2 - expected.y * s2 + 0.5, y: expected.x * s2 + expected.y * c2 + 0.25)
if let scan = twice.scan3D {
    let p = LidarMesher.apply(scan.matrix, modelPoint)
    check(abs(Double(p.x) - expected2.x) < 1e-4 && abs(Double(p.z) - expected2.y) < 1e-4, "после двух поворотов: \(p) против \(expected2)")
}
// Выравнивание плана (normalize) ведёт модель вместе со стенами: угол стены в модели и в плане совпадает.
var tilted = plan.moved(turn: 0.35, shift: PlanPoint(x: 5, y: 7))
tilted.scan3D = RoomScan3D(folder: "x.scan3d")
let cornerBefore = tilted.floorPolygon[2]
let normal = FloorPlanBuilder.normalize(tilted)
if let scan = normal.scan3D {
    let p = LidarMesher.apply(scan.matrix, SIMD3(Float(cornerBefore.x), 0, Float(cornerBefore.y)))
    let after = normal.floorPolygon[2]
    check(abs(Double(p.x) - after.x) < 1e-4 && abs(Double(p.z) - after.y) < 1e-4, "после выравнивания: \(p) против \(after)")
} else {
    check(false, "ссылка на модель потерялась при выравнивании")
}
// Чтение старых планов: поля нет — модели нет; с полем — читается.
let data = try JSONEncoder().encode(normal)
let again = try JSONDecoder().decode(FloorPlan.self, from: data)
check(again.scan3D == normal.scan3D, "ссылка на модель после сохранения")
plan.scan3D = nil
check((try JSONDecoder().decode(FloorPlan.self, from: JSONEncoder().encode(plan))).scan3D == nil, "план без модели")

print(failures == 0 ? "Room model plan tests passed" : "Room model plan: \(failures) problems")
if failures > 0 { exit(1) }
