import Foundation

// Башня сметы и линейка‑ползунок.
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
typealias P = CostTower.Spot
func square(_ x: Double, _ y: Double, _ side: Double) -> [P] { [P(x: x, y: y), P(x: x + side, y: y), P(x: x + side, y: y + side), P(x: x, y: y + side)] }

let a = UUID(), b = UUID(), c = UUID()
let tower = CostTower(rooms: [(a, square(0, 0, 4), P(x: 2, y: 2)), (b, square(4, 0, 4), P(x: 6, y: 2)), (c, square(4, 4, 4), P(x: 6, y: 6))], sums: [a: 100, b: 400])
check(tower.blocks.count == 3 && !tower.isEmpty, "все комнаты")
check(tower.blocks.first?.id == a && tower.blocks.last?.id == c, "дальние раньше ближних")
func tall(_ id: UUID) -> Double { let block = tower.blocks.first { $0.id == id }!; let wall = block.walls[0].points; return wall[0].y - wall[3].y }
check(abs(tall(b) / tall(a) - 4) < 0.001, "вчетверо дороже — вчетверо выше: \(tall(b) / tall(a))")
check(tall(c) > 0 && tall(c) < tall(a), "без суммы — низкая плита")
check(tower.blocks.allSatisfy { $0.walls.count == 2 }, "видны две стороны: \(tower.blocks.map(\.walls.count))")
check(Set(tower.blocks[0].walls.map { ($0.light * 100).rounded() }).count == 2, "стороны разной яркости")
let all = tower.blocks.flatMap { $0.roof + $0.walls.flatMap(\.points) }
check(all.allSatisfy { $0.x >= -0.001 && $0.y >= -0.001 && $0.x <= tower.width + 0.001 && $0.y <= tower.height + 0.001 }, "всё внутри габарита")
check(tower.block(at: tower.blocks.first { $0.id == b }!.label) == b, "нажали на крышу — эта комната")
check(tower.block(at: P(x: -5, y: -5)) == nil, "мимо")
// Обход по часовой стрелке даёт те же стороны.
let back = CostTower(rooms: [(a, square(0, 0, 4).reversed(), P(x: 2, y: 2))], sums: [a: 1])
check(back.blocks[0].walls.count == 2, "контур в другую сторону")
check(CostTower(rooms: [], sums: [:]).isEmpty && CostTower(rooms: [(a, [P(x: 0, y: 0)], P(x: 0, y: 0))], sums: [:]).isEmpty, "нет комнат — пусто")

let scale = RulerScale(low: 2, high: 12, step: 0.1)
check(scale.count == 100, "делений сто: \(scale.count)")
check(scale.snapped(2.7000001) == 2.7 && scale.snapped(99) == 12 && scale.snapped(-1) == 2, "встаёт на деление и не выходит за края")
check(abs(scale.moved(from: 5, by: -90) - 6) < 0.0001 && scale.moved(from: 5, by: 9_000) == 2, "тянем влево — больше")
let ticks = scale.ticks(at: 5, width: 180)
check(ticks.contains { $0.index == 30 && abs($0.x) < 0.001 } && ticks.count == 21, "видимые деления: \(ticks.count)")
check(scale.value(30) == 5 && scale.isMajor(30) && !scale.isMajor(31), "числа у крупных делений")
let odd = RulerScale(low: 0.1, high: 20, step: 0.1)
check((0...odd.count).filter(odd.isMajor).prefix(3).map(odd.value) == [1, 2, 3] && RulerScale(low: 1, high: 300, step: 1).isMajor(99), "крупные деления — на круглых числах, а не через десять от края")
check(scale.ticks(at: 2, width: 180).first?.index == 0, "у края пусто слева")

print(failures == 0 ? "cost tower tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
