import Foundation

// Студия: живая смета (ориентир), подбор материала по слову, «поставь у окна».
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL:", message) } }

guard var room = FloorPlanBuilder.manual(name: "Гостиная", width: 4, depth: 3) else { fatalError("комната не построилась") }
let json = #"{"title":"Тест","style":"","summary":"","roomPurpose":""}"#
guard var proposal = try? JSONDecoder().decode(DesignProposal.self, from: Data(json.utf8)) else { fatalError("концепция") }
proposal.floor.pattern = "oak"
proposal.walls.pattern = ""
proposal.furniture = [DesignFurniture(name: "Диван", kind: "sofa", x: 2, y: 2, width: 2.2, depth: 0.95, rotation: 0, height: 0.85)]
room.proposals = [proposal]

// Диван эталонного размера — 54 900 ₽.
check(StudioPriceBook.furniture(proposal.furniture[0]) == 54_900, "диван \(StudioPriceBook.furniture(proposal.furniture[0]))")

let estimate = StudioEstimate.make([(plan: room, proposal: proposal)])
let s = RoomMaterials.surfaces(room)
let floorLine = estimate.lines.first { $0.group == "Полы" }
check(abs((floorLine?.material ?? 0) - s.floor * 1.1 * 3_600) < 0.5, "пол, материал \(floorLine?.material ?? 0)")
check(abs((floorLine?.labor ?? 0) - s.floor * 900) < 0.5, "пол, работа")
let walls = estimate.lines.first { $0.group == "Стены" }
check(abs((walls?.material ?? 0) - s.wallsNet * 1.1 * 350) < 0.5 && abs((walls?.labor ?? 0) - s.wallsNet * 450) < 0.5, "стены — покраска")
check(abs(estimate.furniture - 54_900) < 0.5, "мебель в смете")
check(abs(estimate.total - (estimate.materials + estimate.works + estimate.furniture)) < 0.01, "итог")
check(estimate.byRoom().count == 1 && estimate.byGroup().count == 5, "разбивка")

// Слово → материал.
let floors = [(id: "oak-light", name: "Дуб светлый"), (id: "oak", name: "Дуб натуральный"), (id: "walnut", name: "Орех")]
let oak = StudioMatch.best("дуб", in: floors)
check(oak == "oak-light" || oak == "oak", "дуб → \(oak ?? "nil")")
check(StudioMatch.best("орех", in: floors) == "walnut", "орех")
check(StudioMatch.best("кирпич", in: floors) == nil, "нет кирпича")

// «У окна»: предмет встаёт спиной к стене с окном.
// Комната-заготовка уже может иметь окно — ставим новое туда, где есть место.
let freshWindow: (plan: FloorPlan, id: UUID)? = PlanWalls.numbered(room).filter { $0.length > 3.5 }.lazy
    .flatMap { side in [1.4, 0.3, 2.5].lazy.compactMap { try? PlanEditor.addOpening(room, .window(wall: side.number, from: $0)) } }
    .first
if let withWindow = freshWindow {
    let plan = withWindow.plan
    let table = DesignFurniture(name: "Стол", kind: "desk", x: 0, y: 0, width: 1.2, depth: 0.6, rotation: 0, height: 0.75)
    let placed = StudioPlacement.place(table, near: "window", plan: plan, furniture: [])
    if let target = PlanWalls.numbered(plan).first(where: { !$0.windows.isEmpty }) {
        let gap = target.project(PlanPoint(x: placed.x, y: placed.y)).offset
        check(gap > 0.2 && gap < 0.5, "у окна: от стены \(gap)")
    } else {
        check(false, "окно не встало")
    }
} else {
    check(false, "окно не добавилось")
}

if failures == 0 { print("Studio: all checks passed") } else { print("Studio: \(failures) failed"); exit(1) }
