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
var relit = SceneQualityMeter(level: .full)
_ = run(&relit, 1.0 / 60, seconds: 5, from: 0)
relit.rest()
check(run(&relit, 0.3, seconds: 1.8, from: 5).drops == 0, "после смены света первые долгие кадры не в счёт")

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
let top = cans + .paint(area: 18, cover: 18, litres: 2.7, can: "банка 2,7 л", price: 3450, name: "Краска для потолка")
check(top.lines.map(\.name) == ["Краска", "Грунтовка", "Краска для потолка"] && top.lines[1].amount == cans.lines[1].amount + 3 && top.cost == 17_250, "грунтовка стен и потолка — одной строкой: \(top.lines)")
check((cans + .floor(area: 18)).cost == nil && (cans + .floor(area: 0)).cost == cans.cost, "у пола нет цены — нет и суммы")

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

// 7. Пять стилей и цена каждого.
check(PhotoStyles.five().count == 5 && Set(PhotoStyles.five()).count == 5, "пять разных")
check(PhotoStyles.five(first: "eco") == ["eco", "scandi", "loft", "minimal", "artdeco"], "свой — первым")
check(PhotoStyles.five().allSatisfy { id in DesignStyle.all.contains { $0.id == id } }, "все есть в каталоге")
check(PhotoStyles.missing(["scandi", "loft"], made: ["loft", ""]) == ["scandi"], "повтор — только того, чего нет")
let turnkey = StudioEstimate.Options(settings: { var s = ObjectPriceSettings(); s.tier = .standard; s.includeRough = true; s.includeElectrics = true; s.includePlumbing = true; return s }(), regionName: nil, city: nil, floor: 1,
                                     electrics: { ElectricPlanner.workQuantities(plan: $0, proposal: $1, room: RoomKind.detect(plan: $0, proposal: $1)) })
let quotes = PhotoStyles.five().compactMap { id in StyleQuote.make(style: DesignStyle.all.first { $0.id == id }!, room: .living, plan: nil, area: 18, options: turnkey) }
check(quotes.count == 5, "цена есть у каждого стиля: \(quotes.count)")
check(quotes.allSatisfy { $0.total > 50_000 && $0.total < 9_000_000 && abs($0.area - 18) < 0.2 }, "цены похожи на правду: \(quotes.map(\.total))")
check(Set(quotes.map(\.total)).count == 5, "стили стоят по‑разному: \(quotes.map(\.total))")
check(quotes[1].total > quotes[0].total, "лофт с кирпичной стеной дороже скандинавского")
// Кирпич — на одной стене: добавка меньше, чем за все четыре.
check(quotes[1].total < quotes[0].total * 1.8, "акцентная стена одна: \(quotes[1].total) и \(quotes[0].total)")
var regional = turnkey; regional.laborFactor = 0.8
check(StyleQuote.make(style: DesignStyle.all.first { $0.id == "scandi" }!, room: .living, plan: nil, area: 18, options: regional)!.total < quotes[0].total, "город учтён")
let baths = PhotoStyles.five().compactMap { id in StyleQuote.make(style: DesignStyle.all.first { $0.id == id }!, room: .bathroom, plan: nil, area: 4.5, options: turnkey)?.total }
check(baths.count == 5 && Set(baths).count >= 3, "ванная: плитка, а не краска: \(baths)")
let big = StyleQuote.make(style: DesignStyle.all[0], room: .living, plan: nil, area: 40, options: turnkey)!, small = StyleQuote.make(style: DesignStyle.all[0], room: .living, plan: nil, area: 12, options: turnkey)!
check(big.total > small.total, "большая комната дороже")
check(StyleQuote.make(style: DesignStyle.all[0], room: .facade, plan: nil, area: 18) == nil, "у фасада цены комнаты нет")
// Город и уровень — как в смете комнаты; щит и вывоз мусора на всю квартиру в цену комнаты не входят.
let loft = DesignStyle.all.first { $0.id == "loft" }!
func priced(_ options: StudioEstimate.Options) -> Double { StyleQuote.make(style: loft, room: .living, plan: nil, area: 18, options: options)?.total ?? 0 }
let capital = priced(.init(tier: .standard)), town = priced(.init(tier: .economy, laborFactor: 0.7, materialsFactor: 0.9)), rich = priced(.init(tier: .premium))
check(town < capital * 0.9 && rich > capital * 1.1, "цена стиля — по городу и уровню: \(town), \(capital), \(rich)")
check(priced(.init(tier: .standard, rough: true)) > capital, "черновые работы — в цене")
check(priced(.init(tier: .standard, logistics: LogisticsSettings())) == capital, "общее на квартиру — нет")

// 8. Вещи на картинке.
var map = [Int32](repeating: 199, count: 100 * 80)
func fill(_ label: Int32, _ x: Range<Int>, _ y: Range<Int>) { for yy in y { for xx in x { map[yy * 100 + xx] = label } } }
fill(63, 10..<50, 45..<65); fill(130, 45..<55, 2..<14); fill(200, 5..<70, 66..<78); fill(62, 80..<82, 50..<51); fill(130, 88..<96, 30..<62)
let things = PhotoThing.find(width: 100, height: 80, labels: map)
check(things.map(\.name).contains("Диван") && things.map(\.name).contains("Люстра") && things.map(\.name).contains("Торшер") && things.map(\.name).contains("Ковёр"), "нашлись: \(things.map(\.name))")
check(!things.map(\.name).contains("Стул"), "крошку не берём")
if let sofa = things.first(where: { $0.name == "Диван" }) { near(sofa.spotX, 0.3, 0.03, "точка на диване"); near(sofa.width, 0.4, 0.01, "рамка дивана") }
check(things.allSatisfy { thing in FurnitureCatalog.all.contains { $0.name == thing.name } }, "каждая есть в каталоге")
for label in Int32(0)...200 { if let name = PhotoThing.name(label: label, top: true, wide: 0.3) { check(FurnitureCatalog.all.contains { $0.name == name }, "в каталоге: \(name)") } }

// 9. Просьба об одной поверхности.
func colour(_ word: String) -> String? { word.hasPrefix("зелен") || word.hasPrefix("темно-зелен") || word.hasPrefix("светло-зелен") || word == "green" ? "#4F7A4A" : word.hasPrefix("бел") ? "#F4F4F1" : nil }
check(PhotoWish.parse("Сделай стены зелёными", colour: colour) == .walls("#4F7A4A"), "стены зелёные")
check(PhotoWish.paint("#4F7A4A", said: "стены зелёные") == "#718D6D" && PhotoWish.paint("#FFFFFF", said: "стены белые") == "#FFFFFF", "краска для стен спокойнее слова, белая — белая")
check(PhotoWish.paint("#1F2E4D", said: "стены тёмно-синие") == "#273145" && PhotoWish.paint("#4F7A4A", said: "стены ярко-зелёные") == "#4F7A4A", "тёмная остаётся тёмной, «ярко» — как просили")
check(PhotoWish.parse("потолок белый", colour: colour) == .ceiling("#F4F4F1"), "потолок — не пол")
check(PhotoWish.parse("пол потемнее", colour: colour) == .floor("walnut") && PhotoWish.parse("Пол как светлый дуб", colour: colour) == .floor("oak-light"), "пол по словам")
check(PhotoWish.parse("green walls", colour: colour) == .walls("#4F7A4A"), "по‑английски")
check(PhotoWish.parse("стены тёмный зелёный", colour: { $0 == "темный зеленый" ? "#2F4930" : colour($0) }) == .walls("#2F4930"), "слово перед цветом — оттенок")
check(PhotoWish.parse("пол тёмный дуб", colour: colour) == .floor("walnut") && PhotoWish.parse("пол светлый мрамор", colour: colour) == .floor("marble") && PhotoWish.parse("пол белый мрамор", colour: colour) == .floor("marble")
    && PhotoWish.parse("пол дуб", colour: colour) == .floor("oak") && PhotoWish.parse("пол посветлее", colour: colour) == .floor("oak-light"), "материал важнее «светлый»")
for text in ["вместо дивана кресло", "стены зелёные и пол светлый", "зелёный диван", "убери люстру", "стены из кирпича", "полка на стене белая", "стены красивые",
             "настенные часы белые", "настенный светильник белый", "подсветка потолка зелёная", "стены не белые", "стены под белый бетон", "белые стены с зелёным", "пол светло‑зелёный", "пол зелёный мрамор"] {
    check(PhotoWish.parse(text, colour: colour) == nil, "это к ИИ: \(text)")
}

// 10. Правка картинки: меняется только своё пятно, общий сдвиг яркости — не правка.
let w10 = 96, h10 = 72
var was = [SIMD3<Float>](repeating: .zero, count: w10 * h10)
for y in 0..<h10 { for x in 0..<w10 { was[y * w10 + x] = SIMD3(0.4 + 0.2 * Float(x) / 96, 0.45, 0.5 - 0.1 * Float(y) / 72) } }
var now10 = was.map { $0 + SIMD3(0.03, 0.03, 0.02) }
for y in 40..<60 { for x in 20..<45 { now10[y * w10 + x] = SIMD3(0.1, 0.35, 0.15) } }
if let mask = PhotoEditMask.changed(was, now10, width: w10, height: h10) {
    check(mask[50 * w10 + 32] > 0.95, "новое кресло берём целиком")
    check(mask[10 * w10 + 80] < 0.02 && mask[65 * w10 + 85] < 0.02, "остальное не тронуто")
} else { check(false, "маска правки есть") }
var whole = was; for i in whole.indices where i % 97 != 0 && (i / w10) > 12 { whole[i] = SIMD3(Float(i % 7) / 7, 0.9, 0.1) }
check(PhotoEditMask.changed(was, whole, width: w10, height: h10) == nil, "поменялось почти всё — это новый вариант")

// 11. Взгляд за телефоном.
func turned(_ yaw: Double, _ pitch: Double) -> (Double, Double, Double, Double) {
    // Телефон стоит вертикально (экран к человеку), потом повёрнут вокруг вертикали и наклонён.
    let a = (Double.pi / 2 + pitch) / 2, b = -yaw / 2
    let q1 = (sin(a), 0.0, 0.0, cos(a)), q2 = (0.0, 0.0, sin(b), cos(b))
    return (q2.3 * q1.0 + q2.0 * q1.3 + q2.1 * q1.2 - q2.2 * q1.1, q2.3 * q1.1 - q2.0 * q1.2 + q2.1 * q1.3 + q2.2 * q1.0,
            q2.3 * q1.2 + q2.0 * q1.1 - q2.1 * q1.0 + q2.2 * q1.3, q2.3 * q1.3 - q2.0 * q1.0 - q2.1 * q1.1 - q2.2 * q1.2)
}
func gaze(_ yaw: Double, _ pitch: Double) -> (yaw: Double, pitch: Double, steady: Bool) { let q = turned(yaw, pitch); return WalkGaze.direction(x: q.0, y: q.1, z: q.2, w: q.3) }
let zero = gaze(0, 0), right = gaze(0.5, 0), up = gaze(0, 0.3)
near(zero.pitch, 0, 1e-9, "вертикальный телефон смотрит прямо")
near(remainder(right.yaw - zero.yaw, 2 * .pi), 0.5, 1e-9, "повернули вправо — взгляд вправо")
near(up.pitch, 0.3, 1e-9, "подняли — взгляд вверх")
check(!gaze(0, -1.5).steady && zero.steady, "лежит экраном вверх — направления нет")
var tracker = WalkGazeTracker()
check(tracker.feed(yaw: 3.1, pitch: 0, steady: true) == nil, "первый замер — точка отсчёта")
if let step = tracker.feed(yaw: -3.1, pitch: 0.1, steady: true) { near(step.yaw, 2 * .pi - 6.2, 1e-9, "через ±π без оборота"); near(step.pitch, 0.1, 1e-9, "наклон") } else { check(false, "поворот есть") }
check(tracker.feed(yaw: -3.0995, pitch: 0.1, steady: true) == nil, "дрожь не двигает")
check(tracker.feed(yaw: 0, pitch: 0.1, steady: true) == nil, "скачок датчика не двигает")

// 12. Дверь: коснулись — встали в соседней комнате лицом внутрь.
func box(_ name: String, _ x: Double, _ w: Double, doorAt: Double?) -> FloorPlan {
    var plan = FloorPlanBuilder.manual(name: name, width: w, depth: 4)!
    plan.segments = plan.segments.filter { $0.kind == .wall }.map { s in var s = s; s.start.x += x; s.end.x += x; return s }
    plan.floorPolygon = [PlanPoint(x: x, y: 0), PlanPoint(x: x + w, y: 0), PlanPoint(x: x + w, y: 4), PlanPoint(x: x, y: 4)]
    if let at = doorAt { plan.segments.append(PlanSegment(kind: .door, start: PlanPoint(x: at, y: 1.5), end: PlanPoint(x: at, y: 2.4), height: 2.0)) }
    return plan
}
let left12 = box("А", 0, 3, doorAt: 3), right12 = box("Б", 3.1, 4, doorAt: 3.1)
let walk12 = WalkMap(rooms: [left12, right12].map { WalkRoom(id: $0.id, name: $0.name, plan: $0, label: PlanPoint(x: ($0.bounds.minX + $0.bounds.maxX) / 2, y: 2)) })
if let next = walk12.passage(near: PlanPoint(x: 3, y: 2), from: 0) {
    check(next.room == 1 && right12.contains(next.pose.point), "встали в соседней: \(next.pose)")
    check(cos(next.pose.yaw) > 0.7, "смотрим внутрь")
} else { check(false, "дверь ведёт в соседнюю") }
check(walk12.passage(near: PlanPoint(x: 0, y: 2), from: 0) == nil, "у глухой стены двери нет")

// 13. Дом на настоящие стены.
let walls13 = HomeFit.walls(of: left12)
check(walls13.count == 4, "четыре стены: \(walls13.count)")
if let top = walls13.first(where: { abs($0.left.y) < 0.01 && abs($0.right.y) < 0.01 }) {
    check(top.left.x < top.right.x, "изнутри левый угол слева")
    let fit = HomeFit.place(top, a: (5, 5), b: (5, 8))
    func world(_ p: PlanPoint) -> (Double, Double) { (p.x * cos(fit.turn) + p.y * sin(fit.turn) + fit.x, -p.x * sin(fit.turn) + p.y * cos(fit.turn) + fit.z) }
    near(world(top.left).0, 5, 1e-9, "левый угол x"); near(world(top.left).1, 5, 1e-9, "левый угол z"); near(world(top.right).1, 8, 1e-9, "правый угол")
    // Комната — перед стеной, а не за ней: стоим лицом к стене, комната за спиной.
    let inside = world(PlanPoint(x: 1.5, y: 2))
    check(inside.0 < 5, "комната с нужной стороны: \(inside)")
}
check(HomeFit.order(walls13, measured: 3.05).first?.length ?? 0 < 3.2 && HomeFit.order(walls13, measured: 9).isEmpty, "стена по длине")

// 14. Вместе.
if case .pose(let who, let pose, let level)? = WalkWord(Data(WalkWord.say(WalkPose(x: 1.23456, y: -2, yaw: 7, pitch: 0.1), level: 1).replacingOccurrences(of: "{", with: "{\"who\":3,").utf8)) {
    check(who == 3 && level == 1, "кто и где"); near(pose.x, 1.235, 1e-9, "место"); near(pose.yaw, remainder(7, 2 * .pi), 0.001, "взгляд")
} else { check(false, "место разобрано") }
check(WalkWord(Data("{\"t\":\"pose\",\"who\":1,\"x\":1e9,\"y\":0,\"a\":0}".utf8)) == nil && WalkWord(Data("мусор".utf8)) == nil, "чужое не ломает")
check(WalkWord(Data("{\"t\":\"hello\",\"you\":2,\"people\":[{\"who\":1,\"name\":\"Анна\"}]}".utf8)) == .hello(you: 2, people: [.init(who: 1, name: "Анна")]), "приветствие")
var follower = WalkFollower(WalkPose(x: 0, y: 0, yaw: 3))
follower.aim(WalkPose(x: 1, y: 0, yaw: -3))
for _ in 0..<60 { follower.step(1.0 / 60) }
near(follower.pose.x, 1, 0.01, "дошёл"); check(abs(follower.pose.yaw) > 2.9, "повернулся коротким путём")
follower.aim(WalkPose(x: 9, y: 0, yaw: 0)); near(follower.pose.x, 9, 1e-9, "далеко — встал сразу")
for value in [Float(0), 0.01, -0.01, 0.3, -0.7, 1, -1] { near(Double(WalkVoice.unpack(WalkVoice.pack(value))), Double(value), max(0.002, Double(abs(value)) * 0.04), "звук \(value)") }
check(!WalkVoice.speaks([Float](repeating: 0.001, count: 640)) && WalkVoice.speaks((0..<640).map { sin(Float($0) / 5) * 0.1 }), "тишина и речь")

print("Dizain: прошло \(passed), не прошло \(failed)")
exit(failed == 0 ? 0 : 1)
