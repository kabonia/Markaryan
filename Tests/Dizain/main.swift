import Foundation

// Дизайн: качество 3D по скорости кадров, место предмета под пальцем, стили с ценой, обивка стены плиткой на фото,
// сколько купить, правка фото без сдвига остального, ролик «Было и стало», музыка, прогулка вдвоём.
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("FAIL:", what) } }
func near(_ a: Double, _ b: Double, _ slack: Double, _ what: String) { check(abs(a - b) <= slack, "\(what): \(a), ждали \(b)") }

// 1. Качество картинки: у всех полное, слабый iPhone снижает сам и не дёргается от одного долгого кадра.
check(SceneQuality.start(memoryGB: 6, lowPower: false, hot: false) == .full, "новый iPhone — полное")
check(SceneQuality.start(memoryGB: 3, lowPower: false, hot: false) == .light, "мало памяти — без самого дорогого")
check(SceneQuality.start(memoryGB: 8, lowPower: true, hot: false) == .light && SceneQuality.start(memoryGB: 8, lowPower: false, hot: true) == .plain, "энергосбережение и перегрев")
func run(_ meter: inout SceneQualityMeter, _ frame: Double, seconds: Double, from start: Double) -> (drops: Int, end: Double) {
    var t = start, drops = 0
    while t < start + seconds { t += frame; if meter.frame(at: t) { drops += 1 } }
    return (drops, t)
}
var smooth = SceneQualityMeter(level: .full)
check(run(&smooth, 1.0 / 60, seconds: 20, from: 0).drops == 0 && smooth.level == .full, "60 кадров — ничего не снижаем")
var slow = SceneQualityMeter(level: .full)
let first = run(&slow, 1.0 / 18, seconds: 4.2, from: 0)
check(first.drops == 1 && slow.level == .light, "18 кадров — ступенью ниже: \(first.drops) \(slow.level)")
_ = run(&slow, 1.0 / 18, seconds: 5, from: first.end)
check(slow.level == .plain, "и ещё ниже, если не помогло")
_ = run(&slow, 1.0 / 10, seconds: 10, from: 100)
check(slow.level == .plain, "ниже некуда")
var hiccup = SceneQualityMeter(level: .full)
var clock = 0.0
for i in 0..<1200 { clock += i % 40 == 0 ? 0.2 : 1.0 / 60; _ = hiccup.frame(at: clock) }
check(hiccup.level == .full, "редкий долгий кадр — не повод")
var pause = SceneQualityMeter(level: .full)
_ = run(&pause, 1.0 / 60, seconds: 5, from: 0)
_ = pause.frame(at: 60)
check(run(&pause, 1.0 / 60, seconds: 5, from: 60).drops == 0, "пауза на минуту — не скорость")

// 2. Место предмета, пока его ведут.
let living = FloorPlanBuilder.manual(name: "Гостиная", width: 5, depth: 4)!
let space = LayoutSpace(plan: living)
func piece(_ name: String, _ x: Double, _ y: Double, _ w: Double, _ d: Double, turn: Double = 0, model: String) -> DesignFurniture {
    var item = FurnitureCatalog.all.first { $0.kind == model }!.item
    item.name = name; item.x = x; item.y = y; item.width = w; item.depth = d; item.rotation = turn
    return item
}
let b = living.bounds
let door = living.doors.first!
let doorway = (door.start + door.end) * 0.5
let atDoor = piece("Диван", doorway.x, doorway.y + (doorway.y < 2 ? 0.45 : -0.45), 1.6, 0.8, model: "sofa")
check(PlacementHint.of(0, space: space, furniture: [atDoor])?.key == "Дверь не откроется", "в дверях: \(String(describing: PlacementHint.of(0, space: space, furniture: [atDoor])))")
let outside = piece("Диван", b.minX, 2, 2, 0.9, model: "sofa")
check(PlacementHint.of(0, space: space, furniture: [outside])?.good == false, "сквозь стену не встанет")
// Шкаф спинкой к левой стене, диван в 40 см перед дверцами (дверь здесь ни при чём).
let calm = LayoutSpace(plan: FloorPlanBuilder.manual(name: "Гостиная", width: 5, depth: 4, door: false)!)
let wardrobe = piece("Шкаф", b.minX + 0.33, 2, 1.6, 0.6, turn: 270, model: "storage")
var tall = wardrobe; tall.height = 2.2
let opensRight = (calm.frontZone(of: tall)?.center.x ?? 0) > tall.x
if !opensRight { tall.rotation = 90 }
let blocker = piece("Диван", tall.x + 0.3 + 0.4 + 0.45, 2, 0.9, 2, model: "sofa")
let closed = PlacementHint.of(0, space: calm, furniture: [tall, blocker])
check(closed?.good == false && closed?.key.hasPrefix("Дверцы не откроются") == true, "дверцы упрутся: \(String(describing: closed))")
near(Double(closed?.centimetres ?? 0), 40, 2, "сколько спереди")
let pushed = PlacementHint.of(1, space: calm, furniture: [tall, blocker])
check(pushed?.good == false && pushed?.key.hasPrefix("Дверцы соседа") == true, "диван мешает шкафу — скажем и у дивана: \(String(describing: pushed))")
// Стол посреди комнаты: проход до стола у стены.
let table = piece("Стол", 3.0, 2, 1.2, 0.8, model: "table"), console = piece("Консоль", 3.0, 2 + 0.4 + 0.5 + 0.2, 1.2, 0.4, model: "table")
let tight = PlacementHint.of(0, space: space, furniture: [table, console])
check(tight?.good == false && tight?.centimetres == 50, "проход 50 см — узко: \(String(describing: tight))")
var easy = console; easy.y += 0.4
let fine = PlacementHint.of(0, space: space, furniture: [table, easy])
check(fine?.good == true && fine?.centimetres == 90, "проход 90 см — удобно: \(String(describing: fine))")
var against = console; against.y = 2 + 0.4 + 0.2 + 0.05
check(PlacementHint.of(0, space: space, furniture: [table, against])?.centimetres != 5, "щель 5 см проходом не считается")
near(PlanRect(center: PlanPoint(x: 0, y: 0), width: 2, depth: 1, rotation: 0).gap(to: PlanRect(center: PlanPoint(x: 0, y: 2), width: 1, depth: 1, rotation: 0)), 1, 1e-6, "расстояние между предметами")
near(space.free(from: PlanPoint(x: b.minX + 1, y: 2), toward: PlanPoint(x: -1, y: 0)) ?? -1, 1, 0.01, "до левой стены метр")

print("Dizain: прошло \(passed), не прошло \(failed)")
exit(failed == 0 ? 0 : 1)
