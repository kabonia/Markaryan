import Foundation

// «Пронесём?»: вещь, двери, поворот.
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
func door(_ w: Double, _ h: Double = 2.05, _ room: String = "") -> CarryDoor { CarryDoor(id: room + "\(w)", room: room, width: w, height: h) }
func item(_ id: String) -> CarryItem { CarryItem.all.first { $0.id == id }! }
func way(_ name: String, _ w: Double, _ h: Double = 2.05) -> CarryCheck.Way { CarryCheck(item(name), doors: [door(w, h)]).lines[0].way }

check(way("washer", 0.7) == .upright, "стиральная в дверь 70 — как стоит")
check(way("washer", 0.6) != .upright, "впритык без запаса — не «пройдёт»")
check(way("sofa", 0.9) == .side, "диван 95 см глубиной — на боку: \(way("sofa", 0.9))")
check(way("sofa", 0.8) == .noLegs, "диван в 80 — без ножек: \(way("sofa", 0.8))")
if case .no(let short) = way("sofa", 0.7) { check(abs(short - 0.08) < 0.001, "диван в 70 не войдёт: не хватает 8 см, вышло \(short)") } else { check(false, "диван в 70 не войдёт") }
check(way("fridge", 0.7) == .upright, "холодильник стоя")
check(!way("fridge", 0.7, 1.95).passes, "холодильник не кладут: низкая дверь")
check(way("mattress", 0.6) == .side, "матрас — на ребре")
check(way("wardrobe", 0.7) == .side, "шкаф 2,2 м — лёжа")
let all = CarryCheck(item("sofa"), doors: [door(0.9, 2.05, "Гостиная"), door(0.7, 2.05, "Санузел"), door(1.2, 2.05, "Кухня")])
check(!all.passes && all.worst?.door.room == "Санузел" && all.lines.first?.door.room == "Санузел", "узкая первой, она и мешает")
check(CarryCheck(item("washer"), doors: [door(0.9), door(0.8)]).worst?.door.width == 0.8, "самое тесное место, если проходит везде")
check(CarryCheck(item("washer"), doors: []).passes, "дверей нет — мешать нечему")
let turn = CarryCheck(item("sofa"), doors: []).turn
check(turn > 1.4 && turn < 1.5, "дивану нужен коридор около 1,45: \(turn)")
check(CarryCheck(item("fridge"), doors: []).turn < 0.75, "холодильник поворачивают стоя: \(CarryCheck(item("fridge"), doors: []).turn)")
check(Set(CarryItem.all.map(\.id)).count == CarryItem.all.count, "вещи разные")

print(failures == 0 ? "carry tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
