import Foundation

// Обмер комнаты: буква стены, сверка рулеткой, «пора заканчивать скан», стена по трём точкам, старые планы.

var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("НЕ ПРОШЛО (\(line)): \(what)") }
}
func near(_ a: Double, _ b: Double, _ eps: Double = 0.001) -> Bool { abs(a - b) < eps }
func p(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }

func room(_ a: Double = 4, _ b: Double = 3, _ method: MaketMeasureMethod? = nil) -> FloorPlan {
    let plan = MaketPlanBuilder.build(name: "Кухня", shape: .rect, values: [a, b], ceiling: 2.7,
                                      openings: [.window(wall: 0, length: a), .door(wall: 3, length: b)])!
    return method.map { plan.measured($0) } ?? plan
}

// MARK: Имя стены — одно и то же в редакторе и на плане
do {
    let plan = room()
    let names = WallNames(plan)
    let walls = PlanWalls.numbered(plan)
    // Нумерация редактора начинается от двери (сторона Г), буквы — от верхней стены.
    check(walls.first.map { names.side($0.number) } == .some(3), "первая стена редактора — с дверью, это сторона Г")
    check(Set(walls.compactMap { names.side($0.number) }) == [0, 1, 2, 3], "каждой стене — своя буква")
    for side in 0..<4 {
        let number = WallNames.number(ofSide: side, in: plan)
        check(number.flatMap(names.side) == side, "туда и обратно: сторона \(side)")
    }
    check(WallNames.number(ofSide: 9, in: plan) == nil, "нет такой стороны")
    check((0..<4).allSatisfy { WallNames.numbers(ofSide: $0, in: plan) == [WallNames.number(ofSide: $0, in: plan) ?? -1] }, "целая стена — одна на сторону")
    check(WallNames.numbers(ofSide: 9, in: plan).isEmpty, "нет стороны — нет и стен")
}
do {
    // Перегородка внутри комнаты буквы не занимает.
    var plan = room(6, 4)
    plan.segments.append(PlanSegment(kind: .wall, start: p(3, 1), end: p(3, 3), height: 2.7))
    let names = WallNames(plan)
    let inner = PlanWalls.numbered(plan).filter(\.isPartition)
    check(!inner.isEmpty && inner.allSatisfy { names.side($0.number) == nil }, "у перегородки буквы нет")
}

// MARK: Способ
check(MeasureReport(room(4, 3, .manual)).isPrecise, "по рулетке — точно")
check(!MeasureReport(room(4, 3, .photo)).isPrecise, "по фото — проверить")
check(!MeasureReport(room()).isPrecise && MeasureReport(room()).method == nil, "способ не записан — не «точно»")
check(MeasureReport(room(4, 3, .photo)).next == 0 || MeasureReport(room(4, 3, .photo)).next == 2, "первой сверяем самую длинную")

// MARK: Сверка
do {
    // План по фото: первая стена подгоняет его целиком.
    let plan = room(4, 3, .photo)
    guard let first = MaketTape.check(plan, wall: 0, length: 4.4) else { fatalError("сверка не прошла") }
    check(first.outcome == .whole, "по фото — подгоняем план целиком")
    let sides = MaketPlanBuilder.sides(first.plan).map { $0.a.distance(to: $0.b) }
    check(near(sides[0], 4.4) && near(sides[1], 3.3) && near(sides[2], 4.4), "все стены выросли на 10 %: \(sides)")
    let report = MeasureReport(first.plan)
    check(report.checked == [0] && report.isVerified && report.isPrecise, "стена А сверена")
    check(report.next == 1 || report.next == 3, "дальше — стена поперёк, а не напротив")
    // Вторая стена — уже только она (и напротив).
    guard let second = MaketTape.check(first.plan, wall: 1, length: 3.4) else { fatalError("вторая сверка") }
    let after = MaketPlanBuilder.sides(second.plan).map { $0.a.distance(to: $0.b) }
    check(second.outcome == .wall && near(after[0], 4.4) && near(after[1], 3.4), "стена А осталась: \(after)")
    check(MeasureReport(second.plan).checked == [0, 1] && MeasureReport(second.plan).next == nil, "сверены вдоль и поперёк — больше не просим")
}
do {
    let plan = room(4, 3, .scan)
    let same = MaketTape.check(plan, wall: 0, length: 4.002)
    check(same?.outcome == .matched && MeasureReport(same!.plan).checked == [0], "совпало — отметка всё равно остаётся")
    let edited = MaketTape.check(plan, wall: 0, length: 4.1)
    check(edited?.outcome == .wall, "скан — только эта стена")
    // Стену потом передвинули — старая сверка не в счёт.
    let moved = MaketWallEdit.setLength(edited!.plan, wall: 0, to: 5)!
    check(MeasureReport(moved).checked.isEmpty, "стену подвинули — сверка не в счёт")
    check(MaketTape.check(plan, wall: 0, length: 0.1) == nil && MaketTape.check(plan, wall: 7, length: 3) == nil, "негодные размеры")
}
do {
    // Короткая стена размера комнаты не подтверждает.
    let plan = room(6, 2, .photo)
    let short = MaketTape.check(plan, wall: 1, length: 2)!.plan
    check(!MeasureReport(short).isVerified && MeasureReport(short).checked == [1], "короткой стены мало")
    check([0, 2].contains(MeasureReport(short).next ?? -1), "просим длинную")
}

// MARK: Правка стены: мебель и колонны едут вместе с комнатой
do {
    var plan = room(4, 3, .manual)
    plan.columns = [PlanColumn(center: p(3.6, 1.5), width: 0.3, depth: 0.3)]
    let edited = MaketWallEdit.setLength(plan, wall: 0, to: 5)!
    check(near(edited.area, 15, 0.01), "площадь по новой стене: \(edited.area)")
    check(near(edited.columns[0].center.x, 4.6, 0.05), "колонна у дальней стены осталась у неё: \(edited.columns[0].center.x)")
    check(edited.windows.count == 1 && edited.doorLeaves.count == 1, "окно и дверь на месте")
}
do {
    let guessed = room().measured(.camera, ceilingGuessed: true)
    check(guessed.measure?.ceilingGuessed == true, "высота примерная")
    check(MaketWallEdit.setCeiling(guessed, to: 2.55)?.measure?.ceilingGuessed == nil, "высоту вписали — уже не примерная")
}

// MARK: Окна и двери после проверки комнаты
do {
    var plan = room(6, 4)
    plan.segments.append(PlanSegment(kind: .wall, start: p(3, 0), end: p(3, 4), height: 2.7))
    var inner = PlanSegment(kind: .door, start: p(3, 2.4), end: p(3, 1.6), height: 2.05)
    inner.scanOpensOut = true
    plan.segments.append(inner)
    var list = MaketPlanBuilder.drafts(plan)
    list.append(.window(wall: 1, length: 4))
    let more = MaketPlanBuilder.replacingOpenings(plan, with: list)
    let kept = more.segments.first { $0.id == inner.id }
    check(kept?.start.x == 3 && kept?.start.y == 2.4 && kept?.scanOpensOut == true, "добавили окно — дверь в перегородке не сдвинулась")
    check(more.windows.count == 2, "окно добавилось")
    // Дверь со скана поправили: сторона открывания и петли остаются.
    var scan = room(4, 3)
    let at = scan.segments.firstIndex { $0.kind == .door }!
    let door = scan.segments[at]
    scan.segments[at].start = door.end
    scan.segments[at].end = door.start
    scan.segments[at].scanOpensOut = false
    var drafts = MaketPlanBuilder.drafts(scan)
    let one = drafts.firstIndex { $0.kind == .door }!
    drafts[one].width += 0.1
    drafts[one].door = DoorSpec()
    let wider = MaketPlanBuilder.replacingOpenings(scan, with: drafts).segments.first { $0.id == scan.segments[at].id }!
    let was = scan.segments[at].end - scan.segments[at].start
    check(wider.scanOpensOut == false && (wider.end - wider.start).dot(was) > 0, "петли на своей стороне")
    check(near(wider.length, scan.segments[at].length + 0.1) && wider.door != nil, "ширина и вид двери записаны")
}

// MARK: Хранение
do {
    let plan = MaketTape.check(room(4, 3, .photo), wall: 0, length: 4.1)!.plan
    let data = try! JSONEncoder().encode(plan)
    let back = try! JSONDecoder().decode(FloorPlan.self, from: data)
    check(back.measure == plan.measure, "способ и сверка сохраняются в плане")
    var old = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    old["measure"] = nil
    let legacy = try! JSONDecoder().decode(FloorPlan.self, from: JSONSerialization.data(withJSONObject: old))
    check(legacy.measure == nil && legacy.walls.count == 4, "план прежней версии открывается")
    old["measure"] = ["method": 5, "checks": "?"]
    let broken = try? JSONDecoder().decode(FloorPlan.self, from: JSONSerialization.data(withJSONObject: old))
    check(broken != nil, "испорченная запись обмера план не роняет")
}

// MARK: Пора заканчивать
func ring(_ points: [PlanPoint]) -> [(start: PlanPoint, end: PlanPoint)] { points.indices.map { (points[$0], points[($0 + 1) % points.count]) } }
let square = ring([p(0, 0), p(4, 0), p(4, 3), p(0, 3)])
check(ScanReadiness.closed(square), "четыре стены замкнулись")
check(!ScanReadiness.closed(Array(square.dropLast())), "стены не хватает")
let corner = ring([p(0, 0), p(4, 0), p(4, 3), p(2, 3), p(2, 2), p(0, 2)])
check(ScanReadiness.closed(corner), "Г‑образная — шесть стен")
check(!ScanReadiness.closed(Array(corner.prefix(4))), "Г‑образная: четыре стены из шести — ещё не всё")
check(!ScanReadiness.closed([]), "ничего не снято")
check(!ScanReadiness.closed(ring([p(0, 0), p(3, 0), p(3, 0.3), p(0, 0.3)])), "две стороны одной стены — не комната")
check(ScanReadiness.ready(square, floor: true, ceiling: true) && !ScanReadiness.ready(square, floor: true, ceiling: false), "нужен и потолок")
let gappy = square.map { (start: p($0.start.x + 0.1, $0.start.y), end: p($0.end.x - 0.1, $0.end.y)) }
check(ScanReadiness.closed(gappy), "щели в углах скана — не помеха")

// Полуостров кухни и перегородка душа со свободным концом скану не мешают; кусок соседней комнаты — ещё не всё.
check(ScanReadiness.closed(square + [(start: p(2, 0), end: p(2, 1.5))]), "перегородка внутри комнаты")
check(!ScanReadiness.closed(square + [(start: p(4, 3), end: p(7, 3))]), "стена уходит наружу — комната снята не вся")

// MARK: «По размерам»: пример помещается в введённое
for shape in MaketRoomShape.allCases {
    check(shape.polygon(shape.filled([])) != nil, "пример \(shape) складывается")
    check(shape.polygon(shape.filled([1.6])) != nil, "узкая комната, введена одна стена: \(shape)")
    check(shape.polygon(shape.filled([1.6, 1.4])) != nil, "маленькая комната: \(shape)")
}
check(MaketRoomShape.lShape.filled([4, 3.5, 1.1])[2] == 1.1, "своё число не меняем")

// MARK: Стена камерой
do {
    let a = SIMD3<Float>(0, -1.4, -3), b = SIMD3<Float>(4, -1.4, -3)
    let normal = WallCapture.normal(a, b)!
    // Стоим в трёх метрах, смотрим вверх под потолок.
    let eye = SIMD3<Float>(2, 0, 0)
    let top = WallCapture.hit(from: eye, along: SIMD3(0, 1.3, -3), plane: a, normal: normal)!
    let size = WallCapture.size([a, b, top])!
    check(near(size.length, 4, 0.01) && near(size.height, 2.7, 0.01), "стена 4 × 2,7: \(size)")
    var cut = size; cut.openings = 2
    check(near(cut.area, 8.8, 0.02), "минус окно: \(cut.area)")
    cut.openings = 50
    check(cut.area == 0, "меньше нуля площадь не бывает")
    check(WallCapture.hit(from: eye, along: SIMD3(0, 1, 3), plane: a, normal: normal) == nil, "смотрим назад")
    check(WallCapture.hit(from: eye, along: SIMD3(1, 0, 0), plane: a, normal: normal) == nil, "смотрим вдоль стены")
    check(WallCapture.normal(a, a) == nil, "две точки в одном месте")
    check(WallCapture.size([a, b, SIMD3(2, -1.3, -3)]) == nil, "верх у самого пола")
}

// MARK: Углы пола по кругу
do {
    func f(_ x: Float, _ z: Float) -> SIMD3<Float> { SIMD3(x, 0, z) }
    // Г‑образная: на четвёртом углу замыкающая линия пересекла бы стену, но её ещё нет — угол правильный.
    let path = [f(0, 0), f(4, 0), f(4, 1), f(1, 1)]
    check(!MeasurementGeometry.crosses(path, to: f(1, 3)), "угол Г‑образной комнаты ставится")
    check(MeasurementGeometry.crosses([f(0, 0), f(4, 0), f(4, 3), f(2, 3)], to: f(2, -1)), "линия через уже пройденную стену")
    check(!MeasurementGeometry.crosses([f(0, 0), f(4, 0)], to: f(4, 3)), "двух точек мало, чтобы пересечься")
}

// MARK: Названия
check(MeasuredRoomNames.unique("Спальня", among: ["Кухня"]) == "Спальня", "первая спальня")
check(MeasuredRoomNames.unique("Спальня", among: ["Спальня", "Спальня 2"]) == "Спальня 3", "третья спальня")
check(MeasuredRoomNames.unique("Комната 1", among: ["Комната 1", "Комната 2"]) == "Комната 3", "номер продолжается, а не «Комната 1 2»")
check(MeasuredRoomNames.matches("Спальня 2", "Спальня") && !MeasuredRoomNames.matches("Спальня родителей", "Спальня"), "чип выбран")

// MARK: Вернулись из «Настроек»
do {
    let box = UserDefaults(suiteName: "measure-tests-\(getpid())")!
    ReturnPlace.save(.scanRoom, in: box)
    check(ReturnPlace.take(in: box) == .scanRoom && ReturnPlace.take(in: box) == nil, "открываем один раз")
    ReturnPlace.save(.area, at: Date().addingTimeInterval(-16 * 60), in: box)
    check(ReturnPlace.take(in: box) == nil, "через 16 минут — уже нет")
    ReturnPlace.save(.newRemark(UUID()), in: box)
    check(ReturnPlace.take(in: box) == .newRemark(), "замечание")
    ReturnPlace.save(.profile, in: box)
    check(ReturnPlace.take(in: box) == nil, "места без камеры не запоминаем")
    let paper = UUID()
    for place in [AppPlace.parcel, .drawings, .metalEstimate, .yardScan, .bubbleLevel, .contract(paper), .calculator("archRoof")] {
        ReturnPlace.save(place, in: box)
        check(ReturnPlace.take(in: box) == place, "вернулись туда же: \(place.key)")
    }
    ReturnPlace.save(.scanRoom, in: box)
    ReturnPlace.save(.profile, in: box)
    check(ReturnPlace.take(in: box) == nil, "место без имени стирает прежнее")
}

print("Обмер: прошло \(passed), не прошло \(failed)")
exit(failed == 0 ? 0 : 1)
