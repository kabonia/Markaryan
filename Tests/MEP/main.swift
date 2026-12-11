import Foundation
// Инженерные сети (MEP): трассы электрики по зонам, обход стен, цепочки групп; вода и канализация от стояка;
// проверки «как правильно» по нормам РФ (ПУЭ, СП 30, СП 54, ПП № 47).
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
check(MEPElectric.routes(plan: piped, electric: electric).issues.contains { $0.code == "pipeCrossing" && $0.severity == .warning }, "Cable crosses the riser closer than 5 cm")
// Газ: пересечение — не ближе 10 см (ПУЭ, п. 2.1.56), вдоль — 40 см (п. 2.1.57).
var gassed = plan
gassed.features = [PlanFeature(kind: .pipe, title: "Газ", center: pt(3.0, 0.1), width: 0.03)]
let gasIssues = MEPElectric.routes(plan: gassed, electric: electric).issues
check(gasIssues.contains { $0.code == "gasCrossing" && $0.severity == .error }, "Cable crossing gas within 10 cm is an error")
check(gasIssues.first?.severity == .error, "Errors first")
var gasCrossOk = plan
gasCrossOk.features = [PlanFeature(kind: .pipe, title: "Газ", center: pt(3.0, 0.2), width: 0.03)]
let crossOk = MEPElectric.routes(plan: gasCrossOk, electric: electric).issues
check(!crossOk.contains { $0.severity == .error }, "Crossing gas 18 cm away is allowed: \(crossOk.map(\.code))")
check(crossOk.contains { $0.code == "cableProtection" && $0.severity == .note }, "Closer than 25 cm: protect the cable")
var gasAlong = plan
gasAlong.features = [PlanFeature(kind: .pipe, title: "Газ", center: pt(3.8, 1.5), width: 0.03)]
check(MEPElectric.routes(plan: gasAlong, electric: electric).issues.contains { $0.code == "gasClearance" && $0.severity == .error }, "Drop along gas within 40 cm is an error")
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

// MARK: - Вода и канализация

// Выводы приборов: типовые высоты и диаметры.
func spec(_ model: String, _ name: String, _ room: RoomKind? = .bathroom) -> (kind: MEPFixture.Kind, cold: Double?, hot: Double?, drain: Double?, diameter: Int)? {
    MEPPlumbing.spec(model: model, name: name, room: room)
}
let hung = spec("toilet", "Унитаз подвесной на инсталляции")!
check(hung.kind == .toilet && hung.cold == 0.75 && hung.hot == nil && hung.drain == 0.23 && hung.diameter == 110, "Wall-hung toilet")
check(spec("toilet", "Унитаз напольный")!.drain == 0.18 && spec("toilet", "Унитаз-компакт")!.cold == 0.2, "Floor toilet outlets are low")
let bidet = spec("toilet", "Биде подвесное")!
check(bidet.kind == .bidet && bidet.hot == 0.25 && bidet.diameter == 50, "Bidet: cold, hot, Ø50")
check(spec("sink", "Раковина с тумбой")!.kind == .washbasin && spec("sink", "Мойка", .kitchen)!.drain == 0.45, "Washbasin vs kitchen sink")
check(spec("kitchen", "Кухонный остров") == nil && spec("kitchen", "Верхние шкафы") == nil && spec("kitchen", "Остров с мойкой")?.kind == .kitchenSink, "Kitchen units: sink only where it is")
check(spec("shower", "Душевая зона 800×800 с трапом")!.drain == -0.07 && spec("shower", "Душевая кабина")!.drain == 0.1, "Floor trap is below the floor")
check(spec("washer", "Сушильная машина") == nil && spec("washer", "Стиральная машина")!.cold == 0.6, "Dryer needs no water")
check(spec("appliance", "Посудомоечная машина")!.kind == .dishwasher && spec("appliance", "Холодильник") == nil, "Dishwasher")
check(spec("towel", "Полотенцесушитель") == nil && spec("mirror", "Зеркало") == nil, "No outlets for a towel rail or mirror")
check(MEPNorms.slope(50) == 0.03 && MEPNorms.slope(110) == 0.02, "Slopes by diameter (SP 30 17.3)")
check(MEPNorms.diameterLabel(50, imperial: false) == "Ø50 мм" && MEPNorms.diameterLabel(110, imperial: true, mm: "mm") == "Ø110 mm (4″)", "Diameter label with inches")

// Санузел 2 × 2: стояк в левом верхнем углу, дверь в нижней стене; унитаз и раковина у верхней стены, стиралка у правой.
let bathDoor = PlanSegment(kind: .door, start: pt(1.2, 2), end: pt(1.9, 2), height: 2.0)
var bath = room(2, 2, doors: [bathDoor])
bath.features = [PlanFeature(kind: .riser, title: "Стояк канализации", center: pt(0.08, 0.06), width: 0.11)]
let wc = DesignFurniture(name: "Унитаз подвесной", kind: "toilet", x: 0.5, y: 0.29, width: 0.36, depth: 0.52, rotation: 0)
let basin = DesignFurniture(name: "Раковина", kind: "sink", x: 1.3, y: 0.265, width: 0.6, depth: 0.47, rotation: 0)
let washer = DesignFurniture(name: "Стиральная машина", kind: "washer", x: 1.67, y: 0.8, width: 0.6, depth: 0.6, rotation: 90)
let wet = MEPPlumbing.routes(plan: bath, furniture: [wc, basin, washer], room: .bathroom, kind: .apartment)
check(wet.assumptions.map(\.code) == ["riserInlet"], "Only the inlet height is assumed: \(wet.assumptions.map(\.code))")
near(wet.assumptions[0].value!, 0.05, "Typical inlet height")
check(wet.issues.isEmpty, "Clean bathroom has no issues: \(wet.issues.map { "\($0.code) \($0.message)" })")
// Общая труба: Ø110 от стояка до унитаза (2 %), дальше Ø50 (3 %); узлы по ходу стока.
let mainPipe = wet.runs.filter { $0.target == MEPPlumbing.mainTitle }
check(mainPipe.map(\.size) == ["Ø110", "Ø50"], "Ø110 to the toilet, Ø50 beyond: \(mainPipe.map(\.size))")
check(same(mainPipe[0].nodes, [MEPNode(0.5, 0, 0.0584), MEPNode(0.08, 0, 0.05)]), "Ø110 at 2 % into the riser: \(mainPipe[0].nodes)")
check(same(mainPipe[1].nodes, [MEPNode(2, 0.8, 0.1274), MEPNode(2, 0, 0.1034), MEPNode(0.5, 0, 0.0584)]), "Ø50 at 3 % round the corner: \(mainPipe[1].nodes)")
check(mainPipe[0].slope == 0.02 && mainPipe[1].slope == 0.03 && mainPipe[0].diameter == 110, "Slope and diameter on the runs")
// Приборы сливают сверху: отвод от выпуска вниз до трубы.
let toiletDrain = wet.runs.first { $0.system == .sewer && $0.target == wc.name }!
check(same(toiletDrain.nodes, [MEPNode(0.5, 0, 0.23), MEPNode(0.5, 0, 0.0584)]) && toiletDrain.size == "Ø110", "Toilet drops into the pipe")
check(wet.outlets.filter { $0.system == .sewer }.count == 3, "Three drain outlets")
near(wet.lengthBySize["Ø110"]!, 0.42 + (0.23 - 0.0584), "Ø110 length: main and toilet branch", 1e-3)
// Вода: каждый вывод своей трубой от стояка, холодная ниже горячей, горячая слева.
let cold = wet.runs.filter { $0.system == .coldWater }, hot = wet.runs.filter { $0.system == .hotWater }
check(cold.count == 3 && hot.count == 1, "Cold to all three, hot to the basin only")
check(same(cold.first { $0.target == wc.name }!.nodes, [MEPNode(0.08, 0, 0.3), MEPNode(0.5, 0, 0.3), MEPNode(0.5, 0, 0.75)]), "Toilet cold: along the wall, up to 75 cm")
check(cold.allSatisfy { $0.nodes.dropLast().allSatisfy { $0.z == MEPNorms.coldBand } } && hot.allSatisfy { $0.nodes.dropLast().allSatisfy { $0.z == MEPNorms.hotBand } }, "Cold runs below hot")
let basinCold = wet.outlets.first { $0.system == .coldWater && $0.target == basin.name }!, basinHot = wet.outlets.first { $0.system == .hotWater }!
check(basinHot.at.x < basinCold.at.x, "Hot on the left facing the top wall: hot \(basinHot.at.x), cold \(basinCold.at.x)")
near(basinCold.at.x - basinHot.at.x, MEPNorms.outletSpacing, "Outlets 150 mm apart")
check(wet.lengthBySize["Ø20"]! > 0 && wet.runs.filter { $0.system != .sewer }.allSatisfy { $0.diameter == 20 }, "Water in Ø20")
// Стиралка у правой стены: путь по верхней стене, не через дверь.
check(same(cold.first { $0.target == washer.name }!.nodes, [MEPNode(0.08, 0, 0.3), MEPNode(2, 0, 0.3), MEPNode(2, 0.95, 0.3), MEPNode(2, 0.95, 0.6)]), "Washer cold avoids the door side, 15 cm off the drain")
// Раковина у левой стены, смотрит вправо: горячая слева — ниже на плане (к югу).
let leftBasin = DesignFurniture(name: "Раковина", kind: "sink", x: 0.265, y: 1.0, width: 0.6, depth: 0.47, rotation: -90)
let side = MEPPlumbing.routes(plan: bath, furniture: [leftBasin], room: .bathroom, kind: .apartment).outlets
check(side.first { $0.system == .hotWater }!.at.y > side.first { $0.system == .coldWater }!.at.y, "Hot on the left on the left wall")

// Стояк у двери: короткий путь — через проём, трубы идут в обход.
var doorSide = room(2, 2, doors: [bathDoor])
doorSide.features = [PlanFeature(kind: .riser, title: "Стояк", center: pt(0.1, 1.95), width: 0.11)]
let roundabout = MEPPlumbing.routes(plan: doorSide, furniture: [DesignFurniture(name: "Стиральная машина", kind: "washer", x: 1.67, y: 1.5, width: 0.6, depth: 0.6, rotation: 90)], room: .bathroom, kind: .apartment)
check(!roundabout.issues.contains { $0.code == "pipeDoor" }, "No pipe through the doorway: \(roundabout.issues.map(\.code))")
near(length(roundabout.runs.first { $0.system == .coldWater }!.nodes.dropLast().map(\.plan)), 0.1 + 2 + 2 + 1.65, "Round the room the long way")
// Две двери — обойти нельзя: предупреждение.
let twoDoors = room(2, 2, doors: [bathDoor, PlanSegment(kind: .door, start: pt(0, 0.6), end: pt(0, 1.4), height: 2.0)])
var blocked = twoDoors
blocked.features = doorSide.features
check(MEPPlumbing.routes(plan: blocked, furniture: [DesignFurniture(name: "Стиральная машина", kind: "washer", x: 1.67, y: 1.5, width: 0.6, depth: 0.6, rotation: 90)], room: .bathroom, kind: .apartment)
    .issues.contains { $0.code == "pipeDoor" && $0.severity == .warning }, "Both ways through a door: warning")

// Трап в полу ниже врезки в стояк — подиум с высотой.
let trap = DesignFurniture(name: "Душевая зона 800×800 с трапом", kind: "shower", x: 1.5, y: 0.43, width: 0.8, depth: 0.8, rotation: 0)
let showerPlan = MEPPlumbing.routes(plan: bath, furniture: [wc, trap], room: .bathroom, kind: .apartment)
let podium = showerPlan.issues.first { $0.code == "podium" }
check(podium?.severity == .warning, "Floor trap needs a podium: \(showerPlan.issues.map(\.code))")
near(podium!.value!, 0.05 + 0.02 * 0.42 + 0.03 * (1.42 - 0.42) + 0.07, "Podium height = pipe height at the tee + trap depth")
check(showerPlan.outlets.first { $0.system == .sewer && $0.target == trap.name }!.at.z > 0, "Raised trap outlet sits on the pipe")
check(showerPlan.errors.isEmpty && !showerPlan.issues.contains { $0.code == "uphill" }, "Podium is not an uphill error")
// Своя высота врезки — без допущения.
check(MEPPlumbing.routes(plan: bath, furniture: [wc], room: .bathroom, kind: .apartment, inlet: 0.08).assumptions.isEmpty, "Measured inlet: no assumption")

// Проверки труб, поправленных руками.
func pipeIssues(_ nodes: [MEPNode], _ d: Int = 50) -> [String] {
    MEPChecks.plumbing([MEPRun(id: "x", system: .sewer, size: "Ø\(d)", nodes: nodes, target: "test", diameter: d)], plan: bath).map(\.code)
}
check(pipeIssues([MEPNode(0.2, 0, 0.05), MEPNode(1, 0, 0.1)]) == ["uphill"], "Sewer uphill is an error")
check(pipeIssues([MEPNode(1, 0, 0.06), MEPNode(0.2, 0, 0.05)]) == ["slopeLow"], "Ø50 at 1.25 % is too flat")
check(pipeIssues([MEPNode(1, 0, 0.066), MEPNode(0.2, 0, 0.05)], 110).isEmpty, "Ø110 at 2 % is fine")
check(pipeIssues([MEPNode(1, 0, 0.6), MEPNode(1, 0, 0.1)]).isEmpty, "Vertical drop is fine")
check(pipeIssues([MEPNode(1.0, 2, 0.15), MEPNode(2, 2, 0.12)]).contains("pipeDoor"), "Sewer along the doorway")

// Стояк: не отмечен — в углу у унитаза (не у двери); перенесён — в квартире ошибка, в доме подсказка.
let bare = room(2, 2, doors: [bathDoor])
let assumed = MEPPlumbing.routes(plan: bare, furniture: [wc, basin], room: .bathroom, kind: .apartment)
check(assumed.assumptions.map(\.code).contains("riserAssumed"), "Riser assumed")
check(MEPPlumbing.riser(for: bare, fixtures: MEPPlumbing.fixtures([wc, basin], room: .bathroom)).point == pt(0, 0), "Assumed in the corner next to the toilet")
let moved = MEPPlumbing.routes(plan: bath, furniture: [wc, basin], room: .bathroom, kind: .apartment, riser: pt(0.08, 0.58))
check(moved.issues.contains { $0.code == "riserMoved" && $0.severity == .error && abs($0.value! - 0.52) < 1e-9 }, "Moving a riser in a flat is an error")
check(MEPPlumbing.routes(plan: bath, furniture: [wc, basin], room: .bathroom, kind: .house, riser: pt(0.08, 0.58)).issues.contains { $0.code == "riserMoved" && $0.severity == .note }, "In a house it is a note")
check(MEPPlumbing.routes(plan: bath, furniture: [wc], room: .bathroom).assumptions.map(\.code).contains("projectKindUnknown"), "Unknown project kind: ask")
// Газ, отопление и вода — не стояк канализации.
var mixed = room(2, 2, doors: [bathDoor])
mixed.features = [PlanFeature(kind: .riser, title: "Стояк отопления", center: pt(0.5, 0.08), width: 0.04),
                  PlanFeature(kind: .riser, title: "Стояк ГВС", center: pt(0.3, 0.06), width: 0.04),
                  PlanFeature(kind: .riser, title: "Стояк", center: pt(1.92, 0.08), width: 0.11)]
check(MEPPlumbing.riser(for: mixed, fixtures: MEPPlumbing.fixtures([wc], room: .bathroom)).point == pt(1.92, 0.08), "Heating and hot-water risers are not the drain stack")
check(same([MEPPlumbing.routes(plan: mixed, furniture: [wc], room: .bathroom, kind: .apartment).runs.first { $0.system == .coldWater }!.nodes[0]], [MEPNode(0.3, 0, 0.3)]), "Water starts at the water riser")
// Водяной полотенцесушитель в квартире — на стояке.
let towel = DesignFurniture(name: "Полотенцесушитель", kind: "towel", x: 1.0, y: 1.97, width: 0.5, depth: 0.06, rotation: 180)
check(MEPPlumbing.routes(plan: bath, furniture: [wc, towel], room: .bathroom, kind: .apartment).issues.contains { $0.code == "towelRiser" }, "Water towel rail note")
check(!MEPPlumbing.routes(plan: bath, furniture: [wc, DesignFurniture(name: "Электрический полотенцесушитель", kind: "towel", x: 1.0, y: 1.97, width: 0.5, depth: 0.06, rotation: 180)], room: .bathroom, kind: .apartment).issues.contains { $0.code == "towelRiser" }, "Electric towel rail: no note")

// Кухня 5 × 3: гарнитур у верхней стены — мойка у торца ближе к стояку; мойка у нижней стены — далеко от стояка.
var kitchen5 = room(5, 3)
kitchen5.features = [PlanFeature(kind: .riser, title: "Стояк", center: pt(0.1, 0.05), width: 0.11)]
let unit = DesignFurniture(name: "Кухонный гарнитур с мойкой и варочной панелью", kind: "kitchen", x: 1.5, y: 0.33, width: 2.8, depth: 0.6, rotation: 0)
let upper = DesignFurniture(name: "Верхние шкафы", kind: "kitchen", x: 1.5, y: 0.2, width: 2.8, depth: 0.35, rotation: 0)
let kitchenFixtures = MEPPlumbing.fixtures([unit, upper], room: .kitchen, toward: pt(0.1, 0.05))
check(kitchenFixtures.count == 1 && kitchenFixtures[0].name == MEPPlumbing.sinkTitle, "One sink in the units")
near(kitchenFixtures[0].water.x, 0.5, "Sink 0.4 m from the end nearer the riser")
let farSink = DesignFurniture(name: "Мойка", kind: "sink", x: 4.5, y: 2.67, width: 0.8, depth: 0.6, rotation: 180)
let farPlan = MEPPlumbing.routes(plan: kitchen5, furniture: [farSink], room: .kitchen, kind: .apartment)
check(farPlan.issues.contains { $0.code == "sinkFar" && $0.severity == .note && abs($0.value! - 7.6) < 1e-6 }, "Sink 7.6 m from the riser: \(farPlan.issues.map { "\($0.code) \($0.value ?? 0)" })")
check(farPlan.outlets.first { $0.system == .sewer }!.at.z == 0.45, "Kitchen sink drain stays at 45 cm: no podium")

// Кабель и трубы (ПУЭ, пп. 2.1.56–2.1.57).
let drop = MEPRun(id: "c", system: .power, size: "3×2,5", nodes: [MEPNode(1, 0, 2.55), MEPNode(1, 0, 0.3)], target: "Розетка")
func pipe(_ system: MEPSystem, _ nodes: [MEPNode]) -> MEPRun { MEPRun(id: "p", system: system, size: "Ø20", nodes: nodes, target: "test", diameter: 20) }
func cableIssues(_ p: MEPRun) -> [String] { MEPChecks.cables([drop], pipes: [p]).map(\.code).sorted() }
check(cableIssues(pipe(.coldWater, [MEPNode(0, 0, 0.4), MEPNode(2, 0, 0.4)])) == ["pipeCrossing"], "Cable crosses a pipe")
check(cableIssues(pipe(.hotWater, [MEPNode(0, 0, 0.4), MEPNode(2, 0, 0.4)])) == ["cableHeat", "pipeCrossing"], "Hot pipe: also heat protection")
check(cableIssues(pipe(.coldWater, [MEPNode(1.05, 0, 0.3), MEPNode(1.05, 0, 1.2)])) == ["pipeClearance"], "Cable along a pipe closer than 10 cm")
check(cableIssues(pipe(.coldWater, [MEPNode(1.2, 0, 0.3), MEPNode(1.2, 0, 1.2)])).isEmpty, "Along a pipe 20 cm away is fine")
check(cableIssues(pipe(.coldWater, [MEPNode(0, 0, 0.1), MEPNode(2, 0, 0.1)])) == ["cableProtection"], "Crossing 18 cm below: protect the cable")
check(cableIssues(pipe(.coldWater, [MEPNode(0, 0, 2.0), MEPNode(2, 0, 2.0)].map { MEPNode($0.x, 1, $0.z) })).isEmpty, "Pipe on another wall")

// Мокрые зоны над жилыми (ПП РФ № 47, п. 24; СП 54.13330.2022, пп. 7.20–7.21).
let flat = UUID()
func storey(_ name: String, _ level: Int?, _ x: Double, _ y: Double, _ w: Double, _ d: Double) -> FloorPlan {
    var r = room(w, d)
    r.name = name
    r.apartmentID = flat
    r.level = level
    r.placement = PlanPlacement(x: x, y: y, rotation: 0)
    return r
}
let bedroom = storey("Спальня", nil, 0, 0, 4, 3)
let kitchenBelow = storey("Кухня", nil, 4, 0, 3, 3)
let bathUp = storey("Ванная", 1, 1, 0.5, 2, 2)
let kitchenUp = storey("Кухня", 1, 4.5, 0.5, 2, 2)
let bathOverKitchen = storey("Санузел", 1, 4.5, 0.5, 2, 2)
let zones = MEPChecks.wetZones([bedroom, kitchenBelow, bathUp, kitchenUp], kind: .apartment)
check(zones[bathUp.id]?.map(\.code) == ["wetOverLiving"] && zones[bathUp.id]?.first?.severity == .error, "Bathroom over a bedroom: \(String(describing: zones[bathUp.id]?.map(\.code)))")
check(zones[kitchenUp.id] == nil, "Kitchen over a kitchen is fine")
check(zones[bedroom.id] == nil && zones[kitchenBelow.id] == nil, "Lowest level has nothing below in the flat")
let at = zones[bathUp.id]![0].at!
check(abs(at.x - 1) < 0.15 && abs(at.y - 1) < 0.15, "Marked in the upper room's own coordinates: \(at)")
check(MEPChecks.wetZones([kitchenBelow, bathOverKitchen], kind: .apartment)[bathOverKitchen.id] == nil, "Two-level flat: bathroom over own kitchen is allowed")
let kitchenOverBed = storey("Кухня", 1, 0.5, 0.5, 2, 2)
check(MEPChecks.wetZones([bedroom, kitchenOverBed], kind: .apartment)[kitchenOverBed.id]?.map(\.code) == ["kitchenOverLiving"], "Kitchen over a bedroom")
check(MEPChecks.wetZones([bedroom, bathUp], kind: .house)[bathUp.id]?.first?.severity == .note, "In a house only a note")
// Что под квартирой у соседей — по отметке человека.
let single = room(2, 2)
var singleBath = single
singleBath.name = "Санузел"
check(MEPChecks.wetZones([singleBath], kind: .apartment, below: [singleBath.id: .kitchen])[singleBath.id]?.map(\.code) == ["wetOverKitchen"], "Over the neighbours' kitchen is an error")
check(MEPChecks.wetZones([singleBath], kind: .apartment, below: [singleBath.id: .bathroom])[singleBath.id] == nil, "Over a bathroom is fine")
var hallway = single
hallway.name = "Коридор"
hallway.proposals = []
check(MEPChecks.wetZones([hallway], kind: .apartment, below: [hallway.id: .living])[hallway.id] == nil, "Dry room over a living room is fine")

// MARK: Поправки после проверки этапа 2.
check(spec("kitchen", "Кухня с колонной техники")?.kind == .kitchenSink && spec("kitchen", "Кухонный гарнитур с верхними шкафами")?.kind == .kitchenSink, "A unit with columns or upper cabinets has the sink")
check(spec("kitchen", "Плита") == nil && spec("kitchen", "Шкаф-пенал") == nil && spec("kitchen", "Kitchen island") == nil, "Stove, tall cabinet, island: no water")
let longTub = DesignFurniture(name: "Ванна", kind: "bathtub", x: 1.0, y: 0.35, width: 1.7, depth: 0.7, rotation: 0)
near(MEPPlumbing.routes(plan: bath, furniture: [longTub], room: .bathroom, kind: .apartment).outlets.first { $0.system == .sewer }!.at.x, 1.0 - 0.65, "Tub drain at the end nearer the riser")
check(!MEPPlumbing.routes(plan: bath, furniture: [wc, basin], room: .bathroom, kind: .apartment, riser: pt(0.08, 0)).issues.contains { $0.code == "riserMoved" }, "The riser's own wall point is not a move")
var risers4 = room(2, 2, doors: [bathDoor])
risers4.features = [PlanFeature(kind: .riser, title: "Стояк", center: pt(1.92, 0.08), width: 0.11),
                    PlanFeature(kind: .riser, title: "Стояк водяного отопления", center: pt(1.6, 0.06), width: 0.04),
                    PlanFeature(kind: .riser, title: "Стояк ХВС", center: pt(0.3, 0.06), width: 0.04),
                    PlanFeature(kind: .riser, title: "Стояк ГВС", center: pt(0.6, 0.06), width: 0.04)]
let split = MEPPlumbing.routes(plan: risers4, furniture: [basin], room: .bathroom, kind: .apartment).runs
check(same([split.first { $0.system == .coldWater }!.nodes[0], split.first { $0.system == .hotWater }!.nodes[0]], [MEPNode(0.3, 0, 0.3), MEPNode(0.6, 0, 0.4)]), "Cold from the cold riser, hot from the hot one, not from heating")
// Окно до пола — препятствие, как дверь; под подоконником трубы идут коротким путём.
let washerRight = DesignFurniture(name: "Стиральная машина", kind: "washer", x: 1.67, y: 1.5, width: 0.6, depth: 0.6, rotation: 90)
func coldLength(_ window: Double) -> Double {
    var r = room(2, 2, doors: [PlanSegment(kind: .window, start: bathDoor.start, end: bathDoor.end, height: 2.0, elevation: window)])
    r.features = doorSide.features
    return length(MEPPlumbing.routes(plan: r, furniture: [washerRight], room: .bathroom, kind: .apartment).runs.first { $0.system == .coldWater }!.nodes.dropLast().map(\.plan))
}
near(coldLength(0), 0.1 + 2 + 2 + 1.65, "Round a floor-length window")
check(coldLength(0.85) < 3, "Under a window sill: the short way")
// Газовый стояк — тоже газ; у стояка ГВС — защита кабеля от нагрева; замечание — там, где кабель у трубы.
var gasRiser = room(2, 2)
gasRiser.features = [PlanFeature(kind: .riser, title: "Газовый стояк", center: pt(1, 0.05), width: 0.04)]
check(MEPChecks.electric([drop], plan: gasRiser, furniture: [], points: []).contains { $0.code == "gasClearance" && $0.severity == .error }, "Cable drop along a gas riser")
var gasBath = bath
gasBath.features.append(PlanFeature(kind: .riser, title: "Газовый стояк", center: pt(1.9, 1.5), width: 0.04))
check(MEPRoom.plan(plan: gasBath, electric: nil, furniture: [wc], room: .bathroom, kind: .apartment).issues.contains { $0.code == "gasUntouched" }, "Gas riser: hands off")
var hotRiser = room(2, 2)
hotRiser.features = [PlanFeature(kind: .riser, title: "Стояк ГВС", center: pt(1, 0.1), width: 0.04)]
check(MEPChecks.electric([drop], plan: hotRiser, furniture: [], points: []).contains { $0.code == "cableHeat" }, "Cable by a hot-water riser: heat note")
let wallCable = MEPRun(id: "w", system: .power, size: "3×2,5", nodes: [MEPNode(0.2, 0, 2.6), MEPNode(1.8, 0, 2.6)], target: "Розетка")
check(MEPChecks.electric([wallCable], plan: hotRiser, furniture: [], points: []).contains { $0.code == "cableProtection" && abs($0.at!.x - 1) < 1e-9 }, "Marked where the cable passes the pipe")
check(same(Array(MEPElectric.route(from: MEPNode(1.6, -0.3, 2.55), to: socket, outline: outline, zone: 2.55, ceiling: 2.7).prefix(2)), [MEPNode(1.6, -0.3, 2.55), MEPNode(1.6, 0, 2.55)]), "From a switch outside the door: to the wall first")
// Труба в стяжке под дверью — можно; над полом — замечание у проёма.
check(pipeIssues([MEPNode(2, 2, -0.05), MEPNode(1.0, 2, -0.08)]).isEmpty, "In the screed under the doorway")
near(MEPChecks.plumbing([MEPRun(id: "x", system: .sewer, size: "Ø50", nodes: [MEPNode(1.0, 2, 0.15), MEPNode(2, 2, 0.12)], target: "test", diameter: 50)], plan: bath)
    .first { $0.code == "pipeDoor" }!.at!.x, 1.55, "Door issue marked mid-doorway")
// Нежилое помещение — нормы для жилья не сравниваем; постирочная — правило о стиральной машине; в доме над своей кухней — можно.
check(MEPChecks.wetZones([bedroom, bathUp], kind: .premises)[bathUp.id] == nil, "Premises: no housing rules between levels")
let laundryOverKitchen = storey("Постирочная", 1, 4.5, 0.5, 2, 2), laundryOverBed = storey("Постирочная", 1, 1, 0.5, 2, 2)
check(MEPChecks.wetZones([kitchenBelow, laundryOverKitchen], kind: .apartment)[laundryOverKitchen.id] == nil, "Laundry over a kitchen is fine")
check(MEPChecks.wetZones([bedroom, laundryOverBed], kind: .apartment)[laundryOverBed.id]?.map(\.code) == ["washerOverLiving"], "Laundry over a bedroom: washer rule")
check(MEPChecks.wetZones([bathOverKitchen], kind: .house, below: [bathOverKitchen.id: .kitchen])[bathOverKitchen.id] == nil, "House: bathroom over a kitchen is fine")
check(MEPChecks.wetZones([bedroom, bathUp], kind: .house)[bathUp.id]?.first?.message.contains("нежелательно") == true, "House note does not claim it is allowed")

// MARK: Настоящие комнаты из дизайна: ванная, санузел, кухня — без ошибок, всё доходит до выводов.
let bathPlan = room(2.6, 2.4, doors: [PlanSegment(kind: .door, start: pt(1.7, 2.4), end: pt(2.45, 2.4), height: 2.0)])
let bathDesign = OfflineDesigner.propose(plan: bathPlan, style: "Современный", purpose: "Ванная", wishes: "ванна, стиральная машина")!
let wcPlan = room(2, 1.7, doors: [PlanSegment(kind: .door, start: pt(0.1, 1.7), end: pt(0.8, 1.7), height: 2.0)])
let wcDesign = OfflineDesigner.propose(plan: wcPlan, style: "Современный", purpose: "Санузел", wishes: "")!
let kitchenPlan = room(3, 3.5, doors: [PlanSegment(kind: .door, start: pt(2.0, 3.5), end: pt(2.8, 3.5), height: 2.05),
                                       PlanSegment(kind: .window, start: pt(0.9, 0), end: pt(2.1, 0), height: 1.5)])
let kitchenDesign = OfflineDesigner.propose(plan: kitchenPlan, style: "Современный", purpose: "Кухня", wishes: "")!
for (name, real, design, kind) in [("bath", bathPlan, bathDesign, RoomKind.bathroom), ("wc", wcPlan, wcDesign, .bathroom), ("kitchen", kitchenPlan, kitchenDesign, .kitchen)] {
    let points = ElectricPlanner.plan(for: real, proposal: design, room: kind)
    let all = MEPRoom.plan(plan: real, electric: points, furniture: design.furniture, room: kind, kind: .apartment)
    let fixtures = MEPPlumbing.fixtures(design.furniture, room: kind)
    check(!fixtures.isEmpty, "\(name): fixtures found: \(design.furniture.map(\.name))")
    check(all.errors.isEmpty, "\(name): no errors: \(all.errors.map { "\($0.code) \($0.message)" })")
    check(!all.issues.contains { ["uphill", "slopeLow", "pipeDoor"].contains($0.code) }, "\(name): pipes fall and avoid the door: \(all.issues.map(\.code))")
    check(all.outlets.filter { $0.system == .sewer }.count == fixtures.filter { $0.drain != nil }.count, "\(name): a drain outlet per fixture")
    check(all.outlets.filter { $0.system == .coldWater }.count == fixtures.filter { $0.cold != nil }.count, "\(name): a cold outlet per fixture")
    check(all.runs.filter { $0.system.layer == .electric }.count == points.points.count, "\(name): electric routed too")
    check(all.assumptions.map(\.code).contains("riserAssumed"), "\(name): riser assumed, not invented silently")
    for run in all.runs where run.system == .sewer {
        check(zip(run.nodes, run.nodes.dropFirst()).allSatisfy { $0.1.z <= $0.0.z + 1e-9 }, "\(name): \(run.id) falls all the way")
    }
    for target in Set(all.outlets.map(\.target)) {
        let pair = all.outlets.filter { $0.target == target && $0.system != .sewer }
        guard let c = pair.first(where: { $0.system == .coldWater }), let h = pair.first(where: { $0.system == .hotWater }),
              let f = fixtures.first(where: { $0.name == target }) else { continue }
        // Горячая слева от холодной, если стоять лицом к прибору: (h − c) смотрит туда же, что «лево» = (−front.y, front.x).
        let left = PlanPoint(x: -f.front.y, y: f.front.x)
        check((h.at.plan - c.at.plan).dot(left) > 0, "\(name): hot on the left at \(target)")
    }
    if name == "wc" { check(all.issues.contains { $0.code == "podium" }, "wc: floor trap needs a podium") }
    if name != "kitchen" { check(all.runs.contains { $0.system == .sewer && $0.size == "Ø110" }, "\(name): toilet on Ø110") }
}

print("MEP tests passed: \(passed)")
