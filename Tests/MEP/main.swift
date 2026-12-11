import Foundation
// Инженерные сети (MEP): трассы электрики по зонам, обход стен, цепочки групп, проверки «как правильно».
var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ eps: Double = 1e-6) { check(abs(a - b) < eps, "\(name): \(a) vs \(b)") }
func pt(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }
func same(_ a: [MEPNode], _ b: [MEPNode]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0.x - $1.x) < 1e-6 && abs($0.y - $1.y) < 1e-6 && abs($0.z - $1.z) < 1e-6 }
}
func length(_ path: [PlanPoint]) -> Double { zip(path, path.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } }

func room(_ w: Double, _ d: Double, height: Double = 2.7, doors: [PlanSegment] = []) -> FloorPlan {
    let points = [pt(0, 0), pt(w, 0), pt(w, d), pt(0, d)]
    let walls = points.indices.map { PlanSegment(kind: .wall, start: points[$0], end: points[($0 + 1) % 4], height: height) }
    return FloorPlan(name: "Комната", source: .lidar, segments: walls + doors, objects: [], floorPolygon: points, ceilingHeight: height, modelFilename: nil)
}
let door = PlanSegment(kind: .door, start: pt(0.5, 0), end: pt(1.4, 0), height: 2.1)
let plan = room(4, 3, doors: [door])
let lighting = ElectricCircuit(number: 1, title: "Освещение", breaker: "C10", cable: "ВВГнг(А)‑LS 3×1,5")
let sockets = ElectricCircuit(number: 2, title: "Розетки", breaker: "C16 + УЗО 30 мА", cable: "ВВГнг(А)‑LS 3×2,5")
func point(_ kind: ElectricPoint.Kind, _ x: Double, _ y: Double, _ h: Double, circuit: Int, wall: Int?) -> ElectricPoint {
    ElectricPoint(kind: kind, position: pt(x, y), facing: pt(0, 1), height: h, purpose: kind.title, circuit: circuit, wall: wall)
}

// MARK: Путь вдоль стен
let outline = plan.outline
check(MEPGeometry.alongWalls(from: pt(1, 0), to: pt(3, 0), outline: outline) == [pt(1, 0), pt(3, 0)], "Same wall: straight")
check(MEPGeometry.alongWalls(from: pt(3, 0), to: pt(1, 0), outline: outline) == [pt(3, 0), pt(1, 0)], "Same wall backwards: straight, not around the room")
check(MEPGeometry.alongWalls(from: pt(1, 0), to: pt(4, 2), outline: outline) == [pt(1, 0), pt(4, 0), pt(4, 2)], "Around one corner")
let opposite = MEPGeometry.alongWalls(from: pt(0.5, 0), to: pt(0.5, 3), outline: outline)
check(opposite == [pt(0.5, 0), pt(0, 0), pt(0, 3), pt(0.5, 3)], "Opposite wall the short way: \(opposite)")
near(length(MEPGeometry.alongWalls(from: pt(3.5, 0), to: pt(3.5, 3), outline: outline)), 4, "Short way on the other side")
// Г‑образная комната: путь не срезает внутренний угол.
let lShape = [pt(0, 0), pt(6, 0), pt(6, 2), pt(3, 2), pt(3, 4), pt(0, 4)]
check(MEPGeometry.alongWalls(from: pt(5, 2), to: pt(3, 3), outline: lShape) == [pt(5, 2), pt(3, 2), pt(3, 3)], "L-room inner corner")

// MARK: Трассы
let socket = point(.socket, 4, 1.5, 0.3, circuit: 2, wall: 2)
let lamp = point(.ceilingLight, 2, 1.5, 2.7, circuit: 1, wall: nil)
let toggle = point(.switchOne, 1.6, 0, 0.9, circuit: 1, wall: 1)
let electric = ElectricPlan(points: [socket, lamp, toggle], circuits: [lighting, sockets], notes: [])
let mep = MEPElectric.routes(plan: plan, electric: electric)
check(mep.runs.count == 3, "One run per point")
let panel = MEPElectric.panel(for: plan)
check(panel.assumed && panel.point == pt(0.2, 0), "Panel assumed next to the door: \(panel.point)")
check(mep.assumptions.map(\.code) == ["panelAssumed"], "Assumption shown, not silent")
let socketRun = mep.runs.first { $0.target == socket.purpose }!
check(same(socketRun.nodes, [MEPNode(0.2, 0, 1.6), MEPNode(0.2, 0, 2.55), MEPNode(4, 0, 2.55), MEPNode(4, 1.5, 2.55), MEPNode(4, 1.5, 0.3)]), "Socket route: up, along walls under the ceiling, straight down: \(socketRun.nodes)")
near(socketRun.length, 0.95 + 3.8 + 1.5 + 2.25, "Socket cable length")
check(socketRun.size == "ВВГнг(А)‑LS 3×2,5" && socketRun.system == .power && socketRun.circuit == 2, "Socket cable from the circuit")
// Освещение — цепочкой: сначала ближний выключатель, потом светильник от него.
let light = mep.runs.filter { $0.circuit == 1 }
check(light.map(\.target) == [toggle.purpose, lamp.purpose], "Lighting chain ordered from the panel")
check(same([light[1].nodes[0]], [MEPNode(1.6, 0, 2.55)]), "Second point of the chain starts in the zone above the first")
check(same(Array(light[1].nodes.suffix(2)), [MEPNode(2, 0, 2.7), MEPNode(2, 1.5, 2.7)]), "Ceiling light reached across the ceiling, square to the wall")
check(mep.issues.isEmpty, "Clean room has no issues: \(mep.issues.map(\.code))")
near(mep.lengthBySize["ВВГнг(А)‑LS 3×2,5"]!, socketRun.length, "Length by cable")
// Свой щит (перетащили) — без допущения.
check(MEPElectric.routes(plan: plan, electric: electric, panel: pt(4, 3)).assumptions.isEmpty, "Custom panel: no assumption")
// Отмеченный на плане щит — тоже.
var marked = plan
marked.features = [PlanFeature(kind: .other, title: "Щит", wall: 3, center: pt(2, 3))]
check(!MEPElectric.panel(for: marked).assumed && MEPElectric.panel(for: marked).point == pt(2, 3), "Panel from the plan")

// MARK: Проверки
var piped = plan
piped.features = [PlanFeature(kind: .riser, title: "Стояк", center: pt(3.0, 0.06), width: 0.11)]
check(MEPElectric.routes(plan: piped, electric: electric).issues.contains { $0.code == "pipeClearance" && $0.severity == .warning }, "Cable too close to the riser")
var gassed = plan
gassed.features = [PlanFeature(kind: .pipe, title: "Газ", center: pt(3.0, 0.3), width: 0.03)]
let gasIssues = MEPElectric.routes(plan: gassed, electric: electric).issues
check(gasIssues.contains { $0.code == "gasClearance" && $0.severity == .error }, "Cable within 40 cm of gas is an error")
check(gasIssues.first?.severity == .error, "Errors first")
var farGas = plan
farGas.features = [PlanFeature(kind: .pipe, title: "Газ", center: pt(3.0, 1.5), width: 0.03)]
check(!MEPElectric.routes(plan: farGas, electric: electric).issues.contains { $0.code == "gasClearance" }, "Gas far away is fine")
let tub = DesignFurniture(name: "Ванна", kind: "bathtub", x: 3.6, y: 2.0, width: 0.7, depth: 1.7, rotation: 0)
check(tub.model == "bathtub", "Tub model")
check(MEPElectric.routes(plan: plan, electric: electric, furniture: [tub]).issues.contains { $0.code == "bathZone" }, "Socket next to a bathtub")
let farTub = DesignFurniture(name: "Ванна", kind: "bathtub", x: 1.0, y: 2.0, width: 1.7, depth: 0.7, rotation: 0)
check(!MEPElectric.routes(plan: plan, electric: electric, furniture: [farTub]).issues.contains { $0.code == "bathZone" }, "Tub far from socket")
func issues(_ nodes: [MEPNode]) -> [String] {
    MEPChecks.electric([MEPRun(id: "x", system: .power, size: "3×2,5", nodes: nodes, target: "test")], plan: plan, furniture: [], points: []).map(\.code)
}
check(issues([MEPNode(4, 0, 2.55), MEPNode(4, 1.5, 0.3)]) == ["diagonal"], "Diagonal cable")
check(issues([MEPNode(4, 0, 1.2), MEPNode(4, 1.5, 1.2)]) == ["notInZone"], "Horizontal run mid-wall")
check(issues([MEPNode(4, 0, 0.1), MEPNode(4, 1.5, 0.1)]).isEmpty, "Floor zone is allowed")
check(issues([MEPNode(1, 1, 2.55), MEPNode(3, 1, 2.55)]) == ["offWall"], "Under-ceiling run must follow a wall")
check(issues([MEPNode(1, 1, 2.7), MEPNode(3, 1, 2.7)]).isEmpty, "On the ceiling it can cross the room")
check(issues([MEPNode(1.0, 0, 2.55), MEPNode(1.0, 0, 0.3)]) == ["doorCrossing"], "Drop inside a doorway")
check(issues([MEPNode(0.2, 0, 0.1), MEPNode(2, 0, 0.1)]) == ["doorCrossing"], "Floor run across the doorway")
check(issues([MEPNode(0.2, 0, 2.55), MEPNode(2, 0, 2.55)]).isEmpty, "Above the door is fine")

// MARK: С настоящим планировщиком точек: каждая трасса без ошибок и доходит до точки.
for kind in [RoomKind.bedroom, .living, .kitchen, .bathroom] {
    let real = room(5, 4, doors: [PlanSegment(kind: .door, start: pt(0.6, 0), end: pt(1.5, 0), height: 2.1)])
    let points = ElectricPlanner.plan(for: real, proposal: nil, room: kind)
    let routed = MEPElectric.routes(plan: real, electric: points)
    check(routed.runs.count == points.points.count, "\(kind): every point routed")
    check(routed.errors.isEmpty, "\(kind): no errors: \(routed.errors.map { "\($0.code) \($0.message)" })")
    check(routed.runs.allSatisfy { $0.length > 0 }, "\(kind): every run has length")
    check(routed.runs.allSatisfy { r in
        points.points.contains { $0.purpose == r.target && (abs($0.height - r.nodes.last!.z) < 1e-6 || r.nodes.last!.z >= real.ceilingHeight - 1e-6) }
    }, "\(kind): runs end at their device height or on the ceiling")
}

print("MEP tests passed: \(passed)")
