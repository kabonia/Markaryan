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

// 3. Плитка на стене с фото: по нарисованной комнате восстанавливаем стены в метрах.
// Комната: прямо стена в 4 м, справа стена уходит к нам; фото 640 × 480, глаз 1,45 м, горизонт 230, у глубины своя шкала.
let W = 640, H = 480, focal = 480.0, sky = 230.0, eye = WallPlanes.eye
let side = 1.6 // правая стена: x = 1,6 м
func surface(_ px: Int, _ py: Int) -> (kind: Int, z: Double) {
    let rx = (Double(px) - Double(W) / 2) / focal, ry = (Double(py) - sky) / focal
    var z = 4.0, kind = 1
    if rx > 1e-6, side / rx < z { z = side / rx }
    if ry > 1e-6, eye / ry < z { z = eye / ry; kind = 2 }
    if ry < -1e-6, (2.7 - eye) / -ry < z { z = (2.7 - eye) / -ry; kind = 3 }
    return (kind, z)
}
var wallMask = [Float](repeating: 0, count: W * H), floorMask = wallMask
for y in 0..<H { for x in 0..<W { let s = surface(x, y); if s.kind == 1 { wallMask[y * W + x] = 1 }; if s.kind == 2 { floorMask[y * W + x] = 1 } } }
func depthGuess(_ u: Double, _ v: Double) -> Double { 0.35 + 0.9 / surface(min(W - 1, Int(u * Double(W))), min(H - 1, Int(v * Double(H)))).z }
let planes = WallPlanes.find(width: W, height: H, wall: wallMask, floor: floorMask, near: depthGuess, focal: focal, horizon: sky)
check(planes != nil, "стены нашлись")
if let planes {
    check(planes.pieces.count == 2, "две стены и угол между ними: \(planes.pieces.count)")
    let cornerX = Double(W) / 2 + side / 4 * focal
    near(Double(planes.pieces.first?.to ?? 0), cornerX, 14, "угол на своём месте")
    let a = planes.place(100, 200)!, b = planes.place(300, 200)!
    near(b.along - a.along, 200.0 * 4 / focal, 0.06, "метры вдоль дальней стены")
    near(planes.place(200, sky)!.up, eye, 0.02, "горизонт — высота глаза")
    let foot = sky + eye / 4 * focal
    near(planes.place(200, foot)!.up, 0, 0.05, "низ стены — пол")
    let near1 = planes.place(Double(W) / 2 + side / 3 * focal, 230)!, near2 = planes.place(Double(W) / 2 + side / 2.5 * focal, 230)!
    near(near2.along - near1.along, 0.5, 0.06, "и вдоль боковой стены: с 3 до 2,5 м")
}
// Пола не видно и глубина ни к чему не привязана — размера не выдумываем.
check(WallPlanes.find(width: W, height: H, wall: wallMask, floor: [Float](repeating: 0, count: W * H), near: depthGuess, focal: focal, horizon: sky) == nil, "без пола масштаба нет")

// 4. Сколько купить.
let tiles = FinishNeeds.tile(area: 6.4, width: 0.2, height: 0.2, pricePerM2: 1680)
check(tiles.lines.map(\.amount) == [176, 32, 3] && tiles.lines[1].packs == 2, "6,4 м² плиткой 20×20: \(tiles.lines)")
near(tiles.cost ?? 0, 176 * 0.04 * 1680, 1, "цена плитки")
let cans = FinishNeeds.paint(area: 38, cover: 18, litres: 2.7, can: "банка 2,7 л", price: 3450)
check(cans.lines[0].packs == 3 && cans.cost == 10350, "38 м² — три банки")
check(FinishNeeds.tile(area: 0, width: 0.2, height: 0.2).lines.isEmpty && (tiles + cans).lines.count == 5, "пусто и вместе")

// 5. «Оживить»: кадр не выходит за картинку, крутится без рывка, ближнее едет сильнее дальнего.
var photo = [UInt8](repeating: 255, count: 64 * 48 * 4)
for y in 0..<48 { for x in 0..<64 { photo[(y * 64 + x) * 4] = UInt8(x * 4); photo[(y * 64 + x) * 4 + 1] = UInt8(y * 5); photo[(y * 64 + x) * 4 + 2] = 40 } }
let alive = PhotoAlive(width: 64, height: 48, pixels: photo, near: { _, v in v }, curtain: { u, _ in u < 0.2 ? 1 : 0 })!
func frame(_ t: Double) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: 80 * 60 * 4)
    out.withUnsafeMutableBufferPointer { alive.draw(at: t, into: $0.baseAddress!, w: 80, h: 60, stride: 320, crop: PhotoAlive.crop(aspect: 64.0 / 48, frame: 80.0 / 60), rows: 0..<60) }
    return out
}
let one = frame(0), end = frame(1), middle = frame(0.25)
check(zip(one, end).allSatisfy { abs(Int($0) - Int($1)) <= 1 }, "последний кадр — как первый")
check(zip(one, middle).contains { abs(Int($0) - Int($1)) > 6 }, "а в середине картинка сдвинулась")
check(one.indices.filter { $0 % 4 == 3 }.allSatisfy { one[$0] == 255 }, "кадр без дыр")
for t in stride(from: 0.0, to: 1, by: 0.05) { for u in [0.0, 0.5, 1] { for v in [0.0, 0.5, 1] { let s = alive.source(u, v, at: t); check((0...1).contains(s.u) && (0...1).contains(s.v), "внутри картинки") } } }
let far1 = alive.source(0.6, 0.1, at: 0.25).u - alive.source(0.6, 0.1, at: 0).u, near3 = alive.source(0.6, 0.9, at: 0.25).u - alive.source(0.6, 0.9, at: 0).u
check(near3 > far1, "ближнее едет сильнее: \(near3) и \(far1)")
let story = PhotoAlive.crop(aspect: 4.0 / 3, frame: 9.0 / 16, focus: (0.9, 0.5))
check(abs(story.width * (4.0 / 3) / story.height - 9.0 / 16) < 1e-9 && story.x + story.width <= 1 + 1e-9, "вырез под сторис — в пропорции и внутри")

// 6. Музыка: нужной длины, не хрипит, входит и гаснет, под голосом тише.
for kind in ReelMusic.allCases {
    let sound = kind.samples(seconds: 10)
    check(sound.count == Int(10 * ReelMusic.rate), "\(kind): длина")
    check(sound.allSatisfy { $0.isFinite && abs($0) <= 0.83 }, "\(kind): без хрипа")
    check(abs(sound.first ?? 1) < 0.01 && abs(sound.last ?? 1) < 0.01, "\(kind): мягкий вход и конец")
    let loud = sound[Int(3 * ReelMusic.rate)..<Int(6 * ReelMusic.rate)].reduce(0) { $0 + abs($1) } / Float(3 * ReelMusic.rate)
    check(kind == .none ? loud == 0 : loud > 0.03, "\(kind): слышно (\(loud))")
}
check(ReelMusic.calm.samples(seconds: 3) == ReelMusic.calm.samples(seconds: 3), "одна и та же каждый раз")
near(ReelMusic.level(at: 5, speech: [4...6]), 0.16, 1e-9, "под речью тихо")
near(ReelMusic.level(at: 9, speech: [4...6]), 0.55, 1e-9, "без речи громко")
check(ReelMusic.level(at: 6.25, speech: [4...6]) > 0.17 && ReelMusic.level(at: 6.25, speech: [4...6]) < 0.54, "между ними плавно")

print("Dizain: прошло \(passed), не прошло \(failed)")
exit(failed == 0 ? 0 : 1)
