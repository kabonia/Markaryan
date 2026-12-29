import Foundation

// Готовые комнаты: каждая строится, концепция читается, мебель в комнате, проверка расстановки чистая.
var failures = 0
func check(_ ok: Bool, _ message: String) {
    if !ok { failures += 1; print("FAIL:", message) }
}

for template in RoomTemplates.all {
    guard let plan = template.make(floorHex: "#9B7B5E", floorEnglish: "oak floor") else {
        check(false, "\(template.id): план не построился"); continue
    }
    guard let proposal = plan.proposals.first else { check(false, "\(template.id): нет концепции"); continue }
    check(proposal.furniture.count == template.items.count, "\(template.id): предметов \(proposal.furniture.count) из \(template.items.count)")
    check(proposal.walls.pattern == (template.wallPattern ?? ""), "\(template.id): отделка стен «\(proposal.walls.pattern)»")
    check(proposal.furniture.contains { $0.material != nil } == template.items.contains { $0.material != nil }, "\(template.id): материалы мебели не прочитались")
    let b = plan.bounds
    check(abs(b.maxX - b.minX - template.width) < 0.01 && abs(b.maxY - b.minY - template.depth) < 0.01,
          "\(template.id): размеры плана \(b.maxX - b.minX) × \(b.maxY - b.minY)")
    let issues = LayoutCheck.issues(plan: plan, furniture: proposal.furniture)
    for issue in issues {
        let names = issue.items.map { proposal.furniture[$0].name }.joined(separator: ", ")
        check(false, "\(template.id): \(issue.kind.rawValue) — \(issue.message) [\(names)]")
    }
}
// Свой размер: комната больше — мебель по‑прежнему с проходами, у стен и внутри; прежний размер — та же комната.
for template in RoomTemplates.all {
    check(template.resized(width: template.width, depth: template.depth).items.map(\.x) == template.items.map(\.x), "\(template.id): тот же размер")
    for (w, d) in [(1.1, 1.0), (1.0, 1.15), (1.25, 1.25), (1.4, 1.1)] {
        let big = template.resized(width: template.width * w, depth: template.depth * d)
        let plan = big.make(floorHex: "#9B7B5E", floorEnglish: "")
        let issues = plan.flatMap { plan in plan.proposals.first.map { LayoutCheck.issues(plan: plan, furniture: $0.furniture) } } ?? []
        check(plan != nil && issues.isEmpty && big.isRoomy, "\(template.id) × \(w), \(d): \(issues.map(\.message))")
        check(plan?.proposals.first?.title == template.purpose, "\(template.id): в дизайне размеры образца")
        // Кровать, шкаф и кухня остались у своей стены.
        for (old, new) in zip(template.items, big.items) where ["kitchen", "tv", "bath"].contains(old.kind) {
            let was = min(old.x, template.width - old.x, old.y, template.depth - old.y), now = min(new.x, big.width - new.x, new.y, big.depth - new.y)
            check(abs(was - now) < 0.02, "\(template.id): \(old.name) отошёл от стены \(was) → \(now)")
        }
    }
}
// Вытянули вглубь — комната легла на план боком: дверь осталась на короткой стороне от мебели, а не поверх неё.
if let office = RoomTemplates.all.first(where: { $0.id == "office" }), let long = office.resized(width: 3.2, depth: 4.2).make(floorHex: "#9B7B5E", floorEnglish: "") {
    let bounds = long.bounds
    check(abs(bounds.maxX - bounds.minX - 4.2) < 0.01 && abs(bounds.maxY - bounds.minY - 3.2) < 0.01, "вытянутая комната: план боком")
    let desk = long.proposals.first?.furniture.first { $0.kind == "desk" }
    check(abs((desk?.x ?? 0) - 0.35) < 0.01 && abs((desk?.y ?? 0) - 1.6) < 0.01 && desk?.rotation == 270, "стол у своей стены: \(String(describing: desk?.x)) \(String(describing: desk?.y)) \(String(describing: desk?.rotation))")
}
// Вырожденные сканы не роняют проверку и геометрию: план без стен, нулевой площади, пустые многоугольники.
let emptyPlan = FloorPlan(name: "Пусто", source: .contour, segments: [], objects: [], floorPolygon: [], ceilingHeight: 2.7, modelFilename: nil)
let lonely = [DesignFurniture(name: "Стул", kind: "chair", x: 0, y: 0, width: 0.5, depth: 0.5, rotation: 0)]
_ = LayoutCheck.issues(plan: emptyPlan, furniture: lonely)
_ = LayoutCheck.issues(plan: emptyPlan, furniture: [])
let flat = FloorPlan(name: "Ноль", source: .contour, segments: [PlanSegment(kind: .wall, start: PlanPoint(x: 0, y: 0), end: PlanPoint(x: 0, y: 0), height: 0)], objects: [], floorPolygon: [PlanPoint(x: 0, y: 0)], ceilingHeight: 0, modelFilename: nil)
_ = LayoutCheck.issues(plan: flat, furniture: lonely)
check(!PlanMath.convexOverlap([], lonely[0].footprint.corners), "пустой многоугольник ни с чем не пересекается")
check(!lonely[0].footprint.overlaps(DesignFurniture(name: "Стол", kind: "table", x: 5, y: 5, width: 1, depth: 1, rotation: 0).footprint), "далёкие предметы не пересекаются")
// Дверь шире 1,9 м (портал из скана) — не зона открывания на полкомнаты.
if let base = RoomTemplates.all.lazy.compactMap({ $0.make(floorHex: "#9B7B5E", floorEnglish: "oak floor") }).first(where: { !$0.doors.isEmpty }) {
    var wide = base
    if let index = wide.segments.firstIndex(where: { $0.kind == PlanSegment.Kind.door }) {
        let door = wide.segments[index]
        let direction = (door.end - door.start) * (1 / max(1e-9, door.length))
        wide.segments[index].end = door.start + direction * 3.0
        let far = DesignFurniture(name: "Диван", kind: "sofa", x: door.start.x + direction.x * 1.5 + 2.2 * (wide.contains(PlanPoint(x: door.start.x + direction.y, y: door.start.y - direction.x)) ? direction.y : -direction.y),
                                  y: door.start.y + direction.y * 1.5 + 2.2 * (wide.contains(PlanPoint(x: door.start.x + direction.y, y: door.start.y - direction.x)) ? -direction.x : direction.x),
                                  width: 0.8, depth: 0.8, rotation: 0)
        check(!LayoutCheck.issues(plan: wide, furniture: [far]).contains { $0.kind == .door }, "широкий портал не «мешает двери» в 2 м от него")
    }
}
print(failures == 0 ? "Room templates tests passed: \(RoomTemplates.all.count)" : "Room templates: \(failures) problems")
if failures > 0 { exit(1) }
