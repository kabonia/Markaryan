import Foundation
// Деталь помещения: «От угла», палец ведёт её вдоль стены, «Остальное верно» (PlanFeaturePlacing).

func placingTests() {
    // Комната 4 × 3 м; стены по номерам, как на экране.
    let outline = [pt(0, 0), pt(4, 0), pt(4, 3), pt(0, 3)]
    let plan = room(outline, walls(outline))
    let sides = PlanWalls.numbered(plan)
    let top = sides.first { abs($0.start.y) < 1e-9 && abs($0.end.y) < 1e-9 }!
    let right = sides.first { abs($0.start.x - 4) < 1e-9 && abs($0.end.x - 4) < 1e-9 }!

    // Новая деталь встаёт посередине стены — поле «От угла» показывает, где она.
    let riser = PlanFeatureShape.make(.riser, plan: plan, wall: top)
    let middle = PlanFeatureShape.spot(riser, on: top)!
    near(middle.fromCorner, 2, 1e-9, "new riser: the middle of the wall")
    check(middle.toCenter && middle.title == "От угла до центра" && middle.corner == top.start, "a riser is measured to its centre, the corner is marked")
    let moved = PlanFeatureShape.place(riser, on: top, fromCorner: 0.15)
    near(PlanFeatureShape.spot(moved, on: top)!.fromCorner, 0.15, 1e-9, "the riser is 15 cm from the corner")
    near(top.project(moved.center!).along, 0.15, 1e-9, "and it is there on the plan")
    check(moved.wall == top.number && abs(top.project(moved.center!).offset - 0.055) < 1e-9, "it keeps its back to the wall")

    // Короб меряют до края; за угол он не выходит.
    let box = PlanFeatureShape.make(.box, plan: plan, wall: top)
    let edge = PlanFeatureShape.spot(box, on: top)!
    check(!edge.toCenter && edge.title == "От угла" && abs(edge.fromCorner - 1.8) < 1e-9, "a box is measured to its edge: \(edge.fromCorner)")
    near(edge.range.lowerBound, 0, 1e-9, "a box can stand in the corner")
    near(edge.range.upperBound, 3.6, 1e-9, "and at the other end")
    near(PlanFeatureShape.spot(PlanFeatureShape.place(box, on: top, fromCorner: 9), on: top)!.fromCorner, 3.6, 1e-9, "a wrong number stops at the end of the wall")
    near(PlanFeatureShape.spot(PlanFeatureShape.place(box, on: top, fromCorner: -1), on: top)!.fromCorner, 0, 1e-9, "and at its beginning")
    near(PlanFeatureShape.spot(PlanFeatureShape.place(box, on: top, fromCorner: 0.35), on: top)!.fromCorner, 0.35, 1e-9, "what was typed is what is shown")

    // Блок из трёх розеток: крайняя не вылезает за стену.
    var block = PlanFeatureShape.make(.socket, plan: plan, wall: top)
    block.count = 3
    near(PlanFeatureShape.spot(block, on: top)!.range.lowerBound, 0.115, 1e-9, "a block of three sockets needs room at the corner")
    // Размер поправили — «От угла» то же: короб в 0,35 м от угла остаётся в 0,35 м, каким бы широким ни стал.
    let placed = PlanFeatureShape.place(box, on: top, fromCorner: 0.35)
    let wider = PlanFeatureShape.resize(placed, on: top) { $0.width = 0.9 }
    near(PlanFeatureShape.spot(wider, on: top)!.fromCorner, 0.35, 1e-9, "a wider box keeps its distance from the corner")
    near(top.project(wider.center!).along, 0.8, 1e-9, "it grows away from the corner")
    near(PlanFeatureShape.spot(PlanFeatureShape.resize(placed, on: top) { $0.width = 3.8 }, on: top)!.fromCorner, 0.2, 1e-9, "no room — it moves just enough")
    near(top.project(PlanFeatureShape.resize(placed, on: top) { $0.width = 5 }.center!).along, 2, 1e-9, "longer than the wall — in the middle")
    let one = PlanFeatureShape.place(PlanFeatureShape.make(.socket, plan: plan, wall: top), on: top, fromCorner: 0.05)
    near(PlanFeatureShape.spot(PlanFeatureShape.resize(one, on: top) { $0.count = 3 }, on: top)!.fromCorner, 0.115, 1e-9, "a block of three does not go behind the corner")
    let skirting = PlanFeatureShape.make(.skirting, plan: plan, wall: top)
    check(PlanFeatureShape.spot(PlanFeatureShape.resize(skirting, on: top) { $0.length = 2 }, on: top) != nil, "a shortened skirting can be moved")
    check(PlanFeatureShape.resize(PlanFeature(kind: .socket), on: top) { $0.width = 0.1 }.center == nil, "a detail without a place gets none by itself")

    // Плинтус на всю стену двигать некуда; деталь без места — тоже.
    check(PlanFeatureShape.spot(PlanFeatureShape.make(.skirting, plan: plan, wall: top), on: top) == nil, "a skirting along the whole wall does not move")
    check(PlanFeatureShape.spot(PlanFeature(kind: .socket), on: top) == nil, "a detail without a place")

    // Палец: вдоль стены, а у другой стены — на неё.
    let dragged = PlanFeatureShape.drag(riser, to: pt(3.1, 0.6), walls: sides)
    check(dragged.wall == top.number && abs(top.project(dragged.center!).along - 3.1) < 1e-9, "the finger leads it along the wall")
    let turned = PlanFeatureShape.drag(riser, to: pt(3.95, 1.4), walls: sides)
    check(turned.wall == right.number && abs(turned.center!.x - 3.945) < 1e-9 && abs(turned.center!.y - 1.4) < 1e-9, "the other wall takes it over")
    let corner = PlanFeatureShape.drag(riser, to: pt(3.9, 0.12), walls: sides)
    check(corner.wall == top.number, "near the corner it does not jump between the walls")
    check(PlanFeatureShape.drag(riser, to: pt(2, 1.5), walls: sides).wall == top.number, "the middle of the room: still on its wall")
    let podium = PlanFeatureShape.make(.podium, plan: plan, wall: nil)
    check(PlanFeatureShape.drag(podium, to: pt(1, 1), walls: sides) == podium, "a podium is not on a wall")
    check(PlanFeatureShape.drag(PlanFeature(kind: .socket), to: pt(2, 1.5), walls: sides).center == nil, "nothing near — nothing changes")

    // Имя стояка, которое дало приложение, переводится; своё — остаётся как набрано.
    let usual = FeatureText.localize
    FeatureText.localize = { $0 == "Газовый стояк" ? "Gas riser" : $0 }
    check(PlanFeature(kind: .riser, title: "Газовый стояк").displayTitle == "Gas riser" && PlanFeature(kind: .riser, title: " У окна ").displayTitle == "У окна", "names of risers")
    FeatureText.localize = usual

    // «Остальное верно».
    var checkedOne = PlanFeature(kind: .riser, needsCheck: true), sure = PlanFeature(kind: .box), open = PlanFeature(kind: .pipe, needsCheck: true)
    checkedOne.confirmed = true
    sure.note = "по лидару"
    open.note = "размер по камере"
    let list = [checkedOne, sure, open, PlanFeature(kind: .socket, needsCheck: true)]
    check(PlanFeatures.unchecked(list) == 2, "two details wait for «Верно»")
    let done = PlanFeatures.confirmRest(list)
    check(PlanFeatures.unchecked(done) == 0 && done.allSatisfy { !$0.needsCheck || $0.confirmed }, "one tap confirms the rest")
    check(done[0] == checkedOne && done[1] == sure && done[2].note == "размер по камере" && done.map(\.id) == list.map(\.id), "what was checked before is not touched")
}
