import Foundation

// «Участок»: геометрия, стороны и диагонали → контур, отступы и застройка, место для дома, выписка, слова, чертёж.
// Запуск: sh Tests/run.sh. `PARCEL_SVG=папка` — сохранить чертежи картинками.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tolerance: Double) { check(abs(a - b) <= tolerance, "\(name): \(a) ≠ \(b) ± \(tolerance)") }

let origin = GeoPoint(lat: 55.7558, lon: 37.6173)
func geo(_ x: Double, _ y: Double) -> [Double] { GeoMath.geo(SIMD2(x, y), origin: origin) }
let words = ParcelWords()

// MARK: 1. Геометрия

let mx = origin.lon * .pi / 180 * GeoMath.earthRadius
let my = log(tan(.pi / 4 + origin.lat * .pi / 360)) * GeoMath.earthRadius
let back = GeoMath.fromMercator(x: mx, y: my)
near(back.lat, origin.lat, "широта из Меркатора", 1e-9)
near(back.lon, origin.lon, "долгота из Меркатора", 1e-9)
let there = GeoMath.local([geo(12.5, -40)], origin: origin)[0]
near(there.x, 12.5, "метры → градусы → метры, x", 1e-6)
near(there.y, -40, "метры → градусы → метры, y", 1e-6)

let parcelOutline = [geo(-15, -20), geo(15, -20), geo(15, 20), geo(-15, 20)]
var parcel = CadastralParcel(cadNumber: "77:01:0001001:1", areaDocument: 1200, category: "Земли населённых пунктов",
                             permittedUse: "Для индивидуального жилищного строительства", outline: parcelOutline)
near(parcel.areaOutline, 1200, "площадь по контуру", 0.5)
let local = GeoMath.local(parcel.outline, origin: parcel.centroid)
near(GeoMath.distanceToBoundary(SIMD2(0, 0), local), 15, "до границы из центра", 0.01)
check(GeoMath.contains(SIMD2(0, 0), local) && !GeoMath.contains(SIMD2(20, 0), local), "внутри и снаружи")
near(GeoMath.rotate(SIMD2(1, 0), degrees: 90).y, 1, "поворот против часовой", 1e-9)
// Участок «Г»: дом накрывает выемку, хотя все его углы внутри, — это «выходит за границу».
let letter = [SIMD2(0.0, 0), SIMD2(40, 0), SIMD2(40, 40), SIMD2(22, 40), SIMD2(22, 10), SIMD2(18, 10), SIMD2(18, 40), SIMD2(0, 40)]
let over = [SIMD2(10.0, 15), SIMD2(30, 15), SIMD2(30, 25), SIMD2(10, 25)]
check(over.allSatisfy { GeoMath.contains($0, letter) } && !GeoMath.inside(over, letter), "дом через выемку — снаружи")
check(GeoMath.distance(between: over, and: over) == 0, "постройка в постройке — 0")
near(GeoMath.distance(between: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)], and: [SIMD2(4, 0), SIMD2(5, 0), SIMD2(5, 1), SIMD2(4, 1)]), 3, "между постройками", 1e-9)

// MARK: 2. Файл участка: прежние версии и новая

let old = #"{"cadNumber":"без номера","areaDocument":612,"category":"Земли населённых пунктов","permittedUse":"Ведение садоводства","outline":[],"source":"Вручную (выписка ЕГРН)","fetchedAt":760000000}"#
let oldParcel = try! JSONDecoder().decode(CadastralParcel.self, from: Data(old.utf8))
check(oldParcel.areaDocument == 612 && oldParcel.number == nil && oldParcel.layout == nil && oldParcel.isEmpty, "старый файл без границ открывается")
let oldWithBorders = try! JSONDecoder().decode(CadastralParcel.self, from: JSONSerialization.data(withJSONObject: ["cadNumber": "1", "outline": parcelOutline, "source": "s", "fetchedAt": 0]))
near(oldWithBorders.layout!.area, 1200, "старый файл с границами: план по контуру", 0.5)
check(oldWithBorders.layout!.anchor != nil, "и он на карте")
var stored = parcel
stored.edit { $0.buildings = [ParcelBuilding(.house)]; $0.setSide(1, .street); $0.maxCoverage = 0.4 }
stored.editedAt = Date(timeIntervalSince1970: 1_000_000)
let again = try! JSONDecoder().decode(CadastralParcel.self, from: JSONEncoder().encode(stored))
check(again == stored, "новый файл — туда и обратно")
check(again.outline.count == 4, "контур на карте есть и у прежних версий")
// Незнакомый вид постройки и стороны из новой версии — пропуск, а не потеря плана.
var raw = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(stored)) as! [String: Any]
var rawPlan = raw["plan"] as! [String: Any]
rawPlan["buildings"] = (rawPlan["buildings"] as! [Any]) + [["kind": "pool", "width": 3, "length": 5]]
rawPlan["sides"] = ["river", "street"]
raw["plan"] = rawPlan
let future = try! JSONDecoder().decode(CadastralParcel.self, from: JSONSerialization.data(withJSONObject: raw))
check(future.plan?.buildings.count == 1 && future.plan?.side(0) == .neighbor && future.plan?.side(1) == .street, "файл из будущей версии открывается")
var mine = parcel, theirs = parcel
mine.editedAt = Date(timeIntervalSince1970: 10); theirs.editedAt = Date(timeIntervalSince1970: 20); theirs.address = "их"
check(CadastralParcel.merged(local: mine, remote: theirs)?.address == "их" && CadastralParcel.merged(local: theirs, remote: mine)?.address == "их", "остаётся более поздняя запись")
check(CadastralParcel.merged(local: nil, remote: mine) == mine && CadastralParcel.merged(local: mine, remote: nil) == mine, "запись только с одной стороны")

// MARK: 3. Стороны и диагонали → участок

func solved(_ sides: ParcelSides, _ name: String) -> [SIMD2<Double>] {
    guard case .ready(let c, _) = sides.solve() else { fatalError("FAIL: \(name): \(sides.solve())") }
    let points = c.map(\.v)
    for i in sides.sides.indices { near(GeoMath.length(points[i], points[(i + 1) % points.count]), sides.sides[i], "\(name): сторона \(i + 1)", 0.02) }
    return points
}
let triangle = solved(ParcelSides(sides: [30, 40, 50]), "треугольник")
near(GeoMath.area(triangle), 600, "площадь 3‑4‑5", 0.01)
let rectangle = solved(ParcelSides(sides: [30, 40, 30, 40], diagonals: [ParcelDiagonal(from: 0, to: 2, length: 50)]), "четыре стороны и диагональ")
near(GeoMath.area(rectangle), 1200, "прямоугольник по диагонали", 0.1)
near(rectangle[0].y, rectangle[1].y, "сторона 1–2 ровно", 1e-6)
check(rectangle[0].x < rectangle[1].x && rectangle[2].y < rectangle[1].y, "обход по часовой: 1 слева сверху, 3 снизу")
near(GeoMath.area(solved(ParcelSides(sides: [30, 40, 30, 40], corners: [0: .right]), "прямой угол вместо диагонали")), 1200, "прямой угол", 0.1)
let skew = solved(ParcelSides(sides: [25, 41, 27, 38.5], diagonals: [ParcelDiagonal(from: 1, to: 3, length: 45)]), "кривой участок")
near(GeoMath.length(skew[1], skew[3]), 45, "диагональ 2–4", 0.02)
if case .loose(let c, let missing) = ParcelSides(sides: [30, 40, 30, 40]).solve() {
    check(missing == 1, "четырём сторонам не хватает одного размера")
    near(GeoMath.area(c.map(\.v)), 1200, "примерная форма — самая полная", 1)
} else { fatalError("FAIL: четыре стороны без диагонали") }
if case .loose(_, let missing) = ParcelSides(sides: [20, 20, 20, 20, 20]).solve() { check(missing == 2, "пяти сторонам — двух") } else { fatalError("FAIL: пять сторон") }
// Пятиугольник с двумя соседними прямыми углами: дальше рулетка не нужна.
let house5 = solved(ParcelSides(sides: [20, 15, 14.142, 14.142, 15], corners: [0: .right, 1: .right]), "домиком")
near(GeoMath.area(house5), 400, "площадь домиком", 0.5)
// «Г»: шесть сторон, внутренний угол — внутрь.
let corner = solved(ParcelSides(sides: [30, 40, 15, 20, 15, 20], corners: [1: .right, 2: .right, 3: .right, 4: .inner, 5: .right]), "участок «Г»")
near(GeoMath.area(corner), 900, "площадь «Г»", 0.5)
check(ParcelSides(sides: [30, 40, 30, 80, 0]).solve() == .wrong(.empty(4)), "сторону не вписали")
check(ParcelSides(sides: [30, 40, 30, 120]).solve() == .wrong(.longSide(3)), "сторона длиннее всех")
if case .wrong(.mismatch(let gap)) = ParcelSides(sides: [30, 40, 30, 40], diagonals: [ParcelDiagonal(from: 0, to: 2, length: 50), ParcelDiagonal(from: 1, to: 3, length: 40)]).solve() {
    check(gap > 1, "спор диагоналей: \(gap)")
} else { fatalError("FAIL: диагонали спорят") }
if case .wrong = ParcelSides(sides: [30, 40, 30, 40], diagonals: [ParcelDiagonal(from: 0, to: 2, length: 90)]).solve() { passed += 1 } else { fatalError("FAIL: диагональ длиннее сторон") }
// Замеры рулеткой не идеальны: 10 см — не ссора.
if case .ready(_, let gap) = ParcelSides(sides: [30, 40.1, 30, 39.9], diagonals: [ParcelDiagonal(from: 0, to: 2, length: 50.1), ParcelDiagonal(from: 1, to: 3, length: 49.9)]).solve() {
    check(gap < 0.3, "лишняя диагональ сошлась")
} else { fatalError("FAIL: обычная погрешность") }
var changing = ParcelSides(sides: [30, 40, 30, 40, 20], diagonals: [ParcelDiagonal(from: 0, to: 2, length: 50), ParcelDiagonal(from: 2, to: 4, length: 30)], corners: [4: .right, 0: .right])
changing.setCount(4)
check(changing.sides.count == 4 && changing.diagonals.count == 1 && changing.corners.keys.sorted() == [0], "убрали сторону — ушли её диагональ и угол")
changing.setCount(40)
check(changing.sides.count == 12, "не больше 12 сторон")
check(ParcelSides(sides: [1, 1, 1, 1]).possibleDiagonals.map(\.to) == [2, 3], "две диагонали у четырёх углов")
let mirror = ParcelSides(sides: [25, 41, 27, 38.5], diagonals: [ParcelDiagonal(from: 1, to: 3, length: 45)], mirrored: true)
if case .ready(let c, _) = mirror.solve() { check(c[0].x > c[1].x, "зеркально") }
let kept = try! JSONDecoder().decode(ParcelSides.self, from: JSONEncoder().encode(changing))
check(kept == changing, "стороны сохраняются")

// С карты — в стороны и обратно.
let fromMap = ParcelPlan(corners: [ParcelPoint(0, 0), ParcelPoint(25, 2), ParcelPoint(27, 41), ParcelPoint(-1, 38)])
if case .ready(let c, let gap) = ParcelSides(fromMap)!.solve() {
    near(GeoMath.area(c.map(\.v)), fromMap.area, "стороны с карты дают ту же форму", 5)
    check(gap < 0.2 && GeoMath.signedArea(c.map(\.v)) > 0, "и обход в ту же сторону")
} else { fatalError("FAIL: стороны с карты") }
check(ParcelSides(ParcelPlan(corners: corner.map(ParcelPoint.init)))!.diagonals.isEmpty, "у «Г» диагонали не угадываем")

// MARK: 4. Контур: ошибки, карта, поворот

func points(_ list: [(Double, Double)]) -> [ParcelPoint] { list.map { ParcelPoint($0.0, $0.1) } }
check(ParcelShape.trouble(points([(0, 0), (10, 0)])) == .fewCorners(1), "мало углов")
check(ParcelShape.trouble(points([(0, 0), (30, 30), (30, 0), (0, 30)])) == .crossed(0, 2), "восьмёрка")
check(ParcelShape.trouble(points([(0, 0), (3, 0), (3, 3), (0, 3)])) == .tiny, "слишком маленький")
check(ParcelShape.trouble(points([(0, 0), (30, 0), (30, 40), (0, 40)])) == nil, "обычный")
var flat = ParcelPlan(corners: points([(0, 0), (30, 0), (30, 40), (0, 40)]), way: .sides)
var inFlat = ParcelBuilding(kind: .house, x: 10, y: 12, width: 8, length: 10)
flat.buildings = [inFlat]
let gapsBefore = ParcelRules.gaps(inFlat, in: flat).map(\.distance)
let onMap = ParcelShape.placed(flat, at: origin, turned: 37)
near(onMap.area, 1200, "поворот площадь не меняет", 1e-6)
check(zip(gapsBefore, ParcelRules.gaps(onMap.buildings[0], in: onMap).map(\.distance)).allSatisfy { abs($0 - $1) < 1e-6 }, "дом повернулся вместе с участком")
near(GeoMath.area(GeoMath.local(onMap.outline, origin: origin)), 1200, "на карте та же площадь", 0.01)
near(ParcelShape.normal(-190), 170, "угол в пределах круга", 1e-9)
near(ParcelShape.snapped(39, to: onMap), 37, "поворот прилип к стороне", 1e-6)
near(ParcelShape.snapped(50, to: onMap), 50, "далеко — не прилипает", 1e-6)
// Поправили угол на карте: дом остался на том же месте земли.
var moved = ParcelPlan(outline: onMap.outline.enumerated().map { $0.offset == 0 ? GeoMath.geo(GeoMath.local([$0.element], origin: origin)[0] + SIMD2(-6, -6), origin: origin) : $0.element }, way: .map)
moved = ParcelShape.replaced(onMap, by: moved)
let was = GeoMath.geo(onMap.buildings[0].center, origin: onMap.anchor!), now = GeoMath.geo(moved.buildings[0].center, origin: moved.anchor!)
near(was[0], now[0], "дом на земле — широта", 1e-7)
near(was[1], now[1], "дом на земле — долгота", 1e-7)
// Поправили сторону рулеткой: участок на карте остался на месте и так же повёрнут.
var tape = ParcelSides(onMap)!
tape.sides[0] += 0.4
if case .ready(let c, _) = tape.solve() {
    var plain = ParcelPlan(corners: c, way: .sides)
    plain.entered = tape
    let same = ParcelShape.replaced(onMap, by: plain)
    check(same.anchor != nil && same.buildings.count == 1 && same.entered == tape, "место на карте не потерялось")
    let away = zip(same.outline, onMap.outline).map { GeoMath.length(GeoMath.local([$0.0], origin: origin)[0], GeoMath.local([$0.1], origin: origin)[0]) }.max() ?? 99
    check(away < 1, "углы там же: \(away)")
} else { fatalError("FAIL: сторона рулеткой") }
var other = ParcelPlan(corners: points([(0, 0), (90, 0), (90, 5), (0, 5)]), way: .sides)
other = ParcelShape.replaced(onMap, by: other)
check(other.anchor == nil, "другая форма — ставит человек")
var streets = flat
streets.buildings = []
streets.setSide(1, .street)
check(ParcelShape.replaced(streets, by: ParcelPlan(corners: flat.corners, way: .sides)).side(1) == .street, "отметка «улица» пережила правку")
inFlat.x = 500
check(ParcelShape.held(inFlat, in: flat).x == 30, "дом не уезжает с чертежа")

let ring = flat.polygon
check(ParcelShape.place(for: SIMD2(15, -3), in: ring) == 1 && ParcelShape.place(for: SIMD2(33, 20), in: ring) == 2 && ParcelShape.place(for: SIMD2(-2, 20), in: ring) == 4, "новый угол — в ближнюю сторону")
check(ParcelShape.place(for: SIMD2(1, 1), in: []) == 0, "первые углы — по порядку")

// MARK: 5. Отступы, застройка, забор

let houseNear = SiteBuilding(name: "Дом", kind: .house, footprint: [SIMD2(-13, -5), SIMD2(-3, -5), SIMD2(-3, 3), SIMD2(-13, 3)])
let bath = SiteBuilding(name: "Баня", kind: .bathhouse, footprint: [SIMD2(10, 14), SIMD2(13.5, 14), SIMD2(13.5, 18.5), SIMD2(10, 18.5)])
let findings = ParcelRules.check(parcel: parcel, buildings: [houseNear, bath])
check(findings.contains { $0.level == .problem && $0.title == "Дом: до границы 2,0 м, нужно 3 м" }, "дом ближе 3 м — нарушение")
check(findings.contains { $0.level == .ok && $0.title.hasPrefix("Баня: до границы 1,5") }, "баня 1,5 м — норма")
check(findings.contains { $0.level == .ok && $0.title == "Площадь сходится с выпиской" }, "площадь сходится")
check(findings.contains { $0.title == "Жилой дом строить можно" }, "ИЖС")
check(findings.contains { $0.title == "Застроено 8 % из 30 %" }, "застройка дома снаружи")
let outside = SiteBuilding(name: "Гараж", kind: .garage, footprint: [SIMD2(14, 0), SIMD2(18, 0), SIMD2(18, 6), SIMD2(14, 6)])
check(ParcelRules.check(parcel: parcel, buildings: [outside]).contains { $0.level == .problem && $0.title.contains("за границу") }, "за границей")

var plan = ParcelPlan(corners: points([(0, 40), (30, 40), (30, 0), (0, 0)]))
var house = ParcelBuilding(kind: .house, x: 7.4, y: 20, width: 10, length: 12)
near(ParcelRules.gaps(house, in: plan)[3].distance, 2.4, "до левой границы", 1e-9)
check(!ParcelRules.fits(house, in: plan), "2,4 м — нельзя")
check(words.troubles(house, in: plan) == ["До соседа слева 2,4 м, нужно 3 м"], "слова как в задании: \(words.troubles(house, in: plan))")
house.x = 8
check(ParcelRules.fits(house, in: plan), "3 м — можно")
plan.setSide(3, .street)
check(words.troubles(house, in: plan) == ["До улицы слева 3 м, нужно 5 м"], "до улицы — 5 м")
plan.setSide(3, .lane)
check(ParcelRules.fits(house, in: plan), "до проезда — 3 м")
plan.setSide(3, .neighbor)
near(plan.perimeter, 140, "забор", 1e-9)
check(words.fence(plan) == "Забор: 140 м", "слова о заборе")
house.x = 1
check(words.troubles(house, in: plan) == ["Дом выходит за границу участка"], "за границей — словами")
house.x = 15
plan.buildings = [house, ParcelBuilding(kind: .toilet, x: 15, y: 32, width: 1.2, length: 1.2), ParcelBuilding(kind: .well, x: 28, y: 3, width: 1, length: 1)]
near(plan.coverage, (120 + 1.44) / 1200, "колодец в застройку не идёт", 1e-9)
check(words.coverage(plan) == "Застроено 10 % из 30 %", "застройка словами")
let clashes = ParcelRules.clashes(plan)
check(clashes.count == 1 && words.clash(clashes[0]) == "Дом и Туалет: 5,4 м, советуют 12 м", "туалет близко к дому: \(clashes.map(words.clash))")
var twins = plan
twins.buildings.append(ParcelBuilding(kind: .garage, x: 15, y: 20, width: 4, length: 6))
check(ParcelRules.clashes(twins).contains { $0.need == 0 }, "гараж на доме")
// Два одинаковых туалета, близко к дому первый; дом поставили последним, а двигать всё равно туалет.
twins.buildings = [plan.buildings[1], ParcelBuilding(kind: .toilet, x: 2, y: 2, width: 1.2, length: 1.2), house]
let nearHouse = ParcelRules.clashes(twins)
check(nearHouse.count == 1 && nearHouse[0].firstID == house.id && nearHouse[0].secondID == twins.buildings[0].id, "мешает первый туалет: \(nearHouse)")
var resized = ParcelBuilding(contour: letter)
near(resized.area, GeoMath.area(letter), "контур снятого дома", 1e-6)
resized.resize(width: 40, length: 41)
check(resized.shape == nil && resized.source == .own, "свои размеры — уже прямоугольник")
// Участок «Г»: две границы слева — называем с номерами углов.
let lPlan = ParcelPlan(corners: corner.map(ParcelPoint.init))
check((0..<6).filter { ParcelWords.direction($0, of: lPlan) == .left }.count == 2, "у «Г» две левые стороны")

// Место для дома.
var crowded = ParcelPlan(corners: points([(0, 40), (15, 40), (15, 0), (0, 0)]))
let small = ParcelShape.place(ParcelBuilding(kind: .house, width: 9, length: 12), in: crowded)
check(small.map { ParcelRules.fits($0, in: crowded) } == true, "узкий участок: дом 9×12 встаёт")
check(ParcelShape.place(ParcelBuilding(kind: .house, width: 10, length: 12), in: crowded) == nil, "а 10×12 — нет")
crowded.buildings = [small!]
let garage = ParcelShape.place(ParcelBuilding(.garage), in: crowded)!
check(GeoMath.distance(between: garage.footprint, and: small!.footprint) >= 1, "гараж не налез на дом")
let turned = ParcelShape.place(ParcelBuilding(.house), in: onMap)!
check(ParcelRules.fits(turned, in: ParcelPlan(corners: onMap.corners)), "на повёрнутом участке")
check(ParcelShape.directions(onMap).contains { abs(ParcelShape.normal(($0 - turned.angle) * 4)) < 0.01 }, "дом — вдоль сторон")

// MARK: 6. Можно ли строить

func answer(_ land: String?, _ use: String?) -> ParcelVerdict.Answer { ParcelRules.verdict(category: land, use: use).answer }
let town = "Земли населённых пунктов", farm = "Земли сельскохозяйственного назначения"
check(answer(nil, nil) == .ask && answer(town, nil) == .ask && answer(nil, "Ведение садоводства") == .ask && answer("", "") == .ask, "не выбрано — спрашиваем")
check(answer(town, "Для индивидуального жилищного строительства") == .yes, "ИЖС")
check(answer("Земли населенных пунктов", "для ИЖС") == .yes, "без «ё»")
check(answer(town, "Для ведения личного подсобного хозяйства") == .yes, "ЛПХ в посёлке")
check(answer(farm, "Для ведения личного подсобного хозяйства") == .no, "полевой участок")
check(answer(farm, "Ведение садоводства") == .yes && answer(town, "Ведение садоводства") == .yes, "садоводство")
check(answer(farm, "Ведение огородничества") == .no && answer(town, "Ведение огородничества") == .no, "огород")
check(answer(farm, "Для сельскохозяйственного производства") == .no, "сельхозпроизводство")
check(answer(farm, "Крестьянское (фермерское) хозяйство") == .maybe, "фермерское хозяйство")
check(answer("Земли промышленности", nil) == .no && answer("Земли лесного фонда", "Другое") == .no, "нельзя и без вида использования")
check(answer(town, "Магазины") == .maybe && answer("Другое", "Другое") == .maybe, "уточнить")

// MARK: 7. Итог сверху

func head(_ change: (inout CadastralParcel) -> Void, room: Bool? = nil) -> ParcelWords.Headline { var p = parcel; change(&p); return words.headline(p, room: room) }
let good = ParcelBuilding(kind: .house, width: 10, length: 12)
check(head { $0.edit { $0.buildings = [good] } }.text == "Дом 12×10 поставить можно", "итог — как в задании")
check(head { $0.edit { $0.buildings = [good] } }.mood == .good, "и хорошо")
let bad = ParcelBuilding(kind: .house, x: -8, width: 10, length: 12)
let badHead = head({ $0.edit { $0.buildings = [bad] } }, room: true)
check(badHead.text == "Дом 12×10 здесь поставить нельзя" && badHead.canMove && badHead.note == "До соседа слева 2 м, нужно 3 м", "итог с нарушением: \(badHead)")
check(head({ $0.edit { $0.buildings = [bad] } }, room: false).text == "Дом 12×10 не помещается", "не помещается нигде")
check(head { $0.edit { $0.buildings = [good] }; $0.category = nil }.mood == .plain, "категории нет — «можно» не обещаем")
check(head { $0.category = "Земли промышленности"; $0.edit { $0.buildings = [good] } }.text == "Жилой дом здесь строить нельзя", "запрет важнее места")
check(head { $0.edit { $0.buildings = [ParcelBuilding(kind: .house, width: 22, length: 30)] } }.text == "Дом 30×22 встаёт, но застроено слишком много", "застройка больше предела")
check(head { $0.outline = [] }.text == "Жилой дом строить можно", "границ нет — ответ по выписке")
check(head { $0.outline = []; $0.category = nil }.text == "Можно ли строить дом?", "ничего нет — вопрос")
var spec = parcel.layout!
spec.setCorners(points([(0, 26), (23, 26), (23, 0), (0, 0)]))
check(words.areas(spec, document: 612)?.text == "По выписке 612 м², на карте 598 м² — сходится", "площадь — как в задании")
check(words.areas(spec, document: 800)?.ok == false && words.areas(spec, document: nil) == nil, "не сходится и нечего сверять")

// Перевод: порядок и «%» внутри подстановки.
var english = ParcelWords(); english.tr = { ["Застроено %@ % из %@ %": "%@% of %@% built", "Дом": "House"][$0] ?? $0 }
check(english.coverage(plan) == "10% of 30% built", "проценты в переводе")
check(ParcelText("%@ и %@", "a %@", "b").render() == "a %@ и b", "подстановка не ищет место внутри себя")

// MARK: 8. Выписка

let pdf = """
Выписка из Единого государственного реестра недвижимости об объекте недвижимости
Сведения об основных характеристиках объекта недвижимости
Лист № 1 раздела 1  Всего листов раздела 1: 2
Кадастровый номер: 50:12:0101010:1234
Номер кадастрового квартала: 50:12:0101010
Дата присвоения кадастрового номера: 12.03.2014
Адрес (местоположение): Московская область, г Мытищи, СНТ Сосны,
участок 17
Площадь: 1 200 +/- 24
Кадастровая стоимость, руб.: 1845600.25
Категория земель: земли сельскохозяйственного назначения
Виды разрешенного использования: ведение садоводства
Правообладатель: Иванов Иван Иванович
Система координат: МСК-50, зона 2
Номер точки Координаты, м Описание закрепления Средняя квадратическая погрешность
1 474265.65 2211432.38 Закрепление отсутствует 0.1
2 474265.65 2211462.38 Закрепление отсутствует 0.1
3 474225.65 2211462.38 Закрепление отсутствует 0.1
4 474225.65 2211432.38 Закрепление отсутствует 0.1
1 474265.65 2211432.38 Закрепление отсутствует 0.1
"""
let read = ParcelExtract.read(pdf)
check(read.number == "50:12:0101010:1234", "номер: \(read.number ?? "")")
check(read.area == 1200, "площадь: \(read.area ?? 0)")
check(read.category == "Земли сельскохозяйственного назначения" && read.use == "Ведение садоводства", "категория и вид")
check(read.address == "Московская область, г Мытищи, СНТ Сосны, участок 17", "адрес: \(read.address ?? "")")
check(read.systemName == "МСК-50, зона 2" && read.system == .local && read.points.count == 4, "углы: \(read.points)")
near(read.plan!.area, 1200, "форма по МСК", 0.01)
check(read.plan!.anchor == nil && read.outlineIsMissing, "места на карте МСК не даёт")
// X — на север: первая точка северо‑западная, вторая — восточнее.
let mskPlan = read.plan!
check(mskPlan.corners[0].y > 0 && mskPlan.corners[1].x > mskPlan.corners[0].x, "X — вверх, Y — вправо")
check(!String(decoding: try! JSONEncoder().encode(read), as: UTF8.self).contains("Иванов"), "фамилию не храним")
let world = ParcelExtract.coordinates(in: "1 55.755800 37.617300\n2 55.755800 37.617800\n3 55.755400 37.617800\n4 55°45'19.44\" 37°37'02.28\"")
check(world.count == 4, "градусы дробью и с минутами: \(world)")
var globe = ParcelExtract(); globe.take(world)
check(globe.system == .degrees && globe.plan?.anchor != nil, "градусы — сразу на карте")
var swapped = ParcelExtract(); swapped.take(world.map { [$0[1], $0[0]] })
near(swapped.points[0][0], 55.7558, "долгота первой — поменяли местами", 1e-9)
check(ParcelExtract.coordinates(in: "Кадастровая стоимость 1845600.25 от 12.03.2014\nПлощадь 1200.50 24.00").isEmpty, "деньги и площадь — не углы")
var two = ParcelExtract()
two.take([[0, 0], [0, 10], [10, 10], [10, 0], [0, 0], [100, 100], [100, 140], [140, 140], [140, 100], [100, 100]].map { [$0[0] + 5000, $0[1] + 9000] })
check(two.points.count == 4 && two.otherParts == 1 && two.plan!.area == 1600, "две части — берём большую")
check(ParcelExtract.read("Договор купли‑продажи").isEmpty && ParcelExtract.read("").isEmpty, "не выписка")

let reply = #"{"found":true,"number":"50:12:0101010:1234","address":"","area":"1 200,5","category":"земли населённых пунктов","use":"для ИЖС","system":"МСК-50, зона 2","points":[{"x":474265.65,"y":2211432.38},{"x":"474265,65","y":"2211462,38"},{"x":474225.65,"y":2211462.38},{"y":1},{"x":474225.65,"y":2211432.38}]}"#
let ai = try! ParcelExtract.decode(Data(reply.utf8))
check(ai.area == 1200.5 && ai.points.count == 4 && ai.byAI && ai.address == nil, "ответ ИИ: числа строкой, испорченная строка — пропуск")
check(try! ParcelExtract.decode(Data(#"{"found":false}"#.utf8)).isEmpty, "ничего не нашли")
check((try? ParcelExtract.decode(Data("[]".utf8))) == nil, "не по форме — ошибка")
var filled = CadastralParcel(areaDocument: 600, category: town)
ParcelExtract().fill(&filled)
check(filled.areaDocument == 600 && filled.category == town, "пустое чтение не стирает вписанное")
read.fill(&filled)
check(filled.number == "50:12:0101010:1234" && filled.isEmpty && filled.layout!.corners.count == 4, "выписка МСК: форма есть, карты нет")

// MARK: 9. Чертёж

let frame = ParcelFrame(plan.polygon, width: 360, height: 420, margin: 44)
let there2 = frame.plan(frame.screen(SIMD2(7, 9)))
near(there2.x, 7, "экран и обратно", 1e-9)
check(frame.screen(SIMD2(0, 40)).y < frame.screen(SIMD2(0, 0)).y, "север вверху")
var shown = plan
shown.setSide(2, .street)
shown.buildings[0].x = 7.4
let drawn = ParcelDrawing.items(shown, frame, words, .init(selected: shown.buildings[0].id, corners: true))
let texts = drawn.compactMap { item -> String? in if case .text(let t, _, _, _) = item { return t } else { return nil } }
check(texts.contains("30 м") && texts.contains("40 м") && texts.contains("2,4 м") && texts.contains("Улица") && texts.contains("Дом"), "надписи: \(texts)")
check(drawn.contains { if case .polygon(_, .building(.house, bad: true, selected: true)) = $0 { return true } else { return false } }, "нарушитель — красным")
for item in drawn {
    if case .text(let t, let p, let a, _) = item { check(p.x > 0 && p.x < 360 && p.y > 0 && p.y < 420 && abs(a) <= 90, "надпись на листе: \(t) \(p)") }
}
// Дом, гараж рядом, баня и колодец: ни одно расстояние не лежит на чужой постройке.
var busy = ParcelPlan(corners: [SIMD2(-15, 20), SIMD2(15, 21), SIMD2(16, -20), SIMD2(-14, -20)].map { ParcelPoint(GeoMath.rotate($0, degrees: 9)) })
for kind in [SiteBuilding.Kind.house, .bathhouse, .garage, .well] {
    if let next = ParcelShape.place(kind == .house ? ParcelBuilding(kind: .house, width: 12, length: 10) : ParcelBuilding(kind), in: busy) { busy.buildings.append(next) }
}
let busyFrame = ParcelFrame(busy.polygon, width: 330, height: 400, margin: 46)
for all in [false, true] {
    let items = ParcelDrawing.items(busy, busyFrame, words, .init(selected: busy.buildings[0].id, line: 15, allGaps: all))
    for item in items {
        guard case .text(let label, let at, _, .gap) = item else { continue }
        for other in busy.buildings.dropFirst() {
            let points = other.footprint.map(busyFrame.screen)
            let xs = points.map(\.x), ys = points.map(\.y)
            let covers = at.x > xs.min()! && at.x < xs.max()! && at.y > ys.min()! && at.y < ys.max()!
            check(!covers, "«\(label)» не на постройке \(other.kind.title)")
        }
    }
}
let ruler = ParcelDrawing.ruler(frame, width: 360)
// Колодец зажат со всех сторон: на экране его имени нет, на бумаге и у выбранного — есть.
var tight = ParcelPlan(corners: [SIMD2(-15, 20), SIMD2(15, 20), SIMD2(15, -20), SIMD2(-15, -20)].map { ParcelPoint($0) })
var well = ParcelBuilding(.well)
well.x = 0; well.y = 0
tight.buildings.append(well)
for (x, y) in [(-8.0, 8.0), (0, 8), (8, 8), (-8, 0), (8, 0), (-8, -8), (0, -8), (8, -8)] {
    var wall = ParcelBuilding(kind: .house, width: 7.6, length: 7.6)
    wall.x = x; wall.y = y
    tight.buildings.append(wall)
}
let tightFrame = ParcelFrame(tight.polygon, width: 330, height: 400, margin: 46), wellName = words.tr(SiteBuilding.Kind.well.title)
func namesWell(spares: Bool, selected: UUID? = nil) -> Bool {
    ParcelDrawing.items(tight, tightFrame, words, .init(selected: selected, line: 15, spares: spares)).contains { if case .text(wellName, _, _, _) = $0 { return true } else { return false } }
}
check(!namesWell(spares: true) && namesWell(spares: false) && namesWell(spares: true, selected: well.id), "имя без места не ложится на дом")
// Колодец один на участке: под ним ручка поворота — имя её обходит.
let alone: ParcelPlan = { var plan = tight; plan.buildings = [well]; return plan }()
func wellSpot(_ busy: [CGRect]) -> CGPoint? {
    ParcelDrawing.items(alone, tightFrame, words, .init(line: 15, spares: true, busy: busy)).compactMap { if case .text(wellName, let at, _, _) = $0 { return at } else { return nil } }.first
}
let nameAt = wellSpot([]) ?? .zero, wellKnob = CGRect(x: nameAt.x - 19, y: nameAt.y - 19, width: 38, height: 38), nameAside = wellSpot([wellKnob])
check(nameAt != .zero && nameAside != nil && !wellKnob.contains(nameAside ?? nameAt), "имя не ложится под ручку поворота")
check(ruler.points <= 120 && [1, 2, 5, 10, 20, 50].contains(ruler.metres), "линейка: \(ruler)")

if let folder = ProcessInfo.processInfo.environment["PARCEL_SVG"] {
    func svg(_ plan: ParcelPlan, _ name: String, selected: UUID?, all: Bool = false, _ w: Double = 360, _ h: Double = 420) {
        let f = ParcelFrame(plan.polygon, width: w, height: h, margin: 44)
        var out = "<svg xmlns='http://www.w3.org/2000/svg' width='\(w * 2)' height='\(h * 2)' viewBox='0 0 \(w) \(h)' font-family='DejaVu Sans' font-weight='700'><rect width='100%' height='100%' fill='#fff'/>"
        for item in ParcelDrawing.items(plan, f, words, .init(selected: selected, line: 13, allGaps: all, corners: true)) {
            switch item {
            case .polygon(let p, let s):
                var fill = "#F3F3F0", stroke = "none"
                if case .building(_, let bad, let sel) = s { fill = bad ? "#F6D3D3" : sel ? "#FFC400" : "#E9E8E4"; stroke = bad ? "#C22F2F" : "#17181A" }
                out += "<polygon points='\(p.map { "\($0.x),\($0.y)" }.joined(separator: " "))' fill='\(fill)' stroke='\(stroke)' stroke-width='1.6'/>"
            case .line(let a, let b, let s):
                var c = "#17181A", w = 2.5
                if case .gap(let bad) = s { c = bad ? "#C22F2F" : "#55585D"; w = 1.2 }
                if case .tick(let bad) = s { c = bad ? "#C22F2F" : "#55585D"; w = 1.2 }
                if case .border(.street) = s { c = "#FFC400"; w = 5 }
                out += "<line x1='\(a.x)' y1='\(a.y)' x2='\(b.x)' y2='\(b.y)' stroke='\(c)' stroke-width='\(w)'/>"
            case .text(let t, let p, let a, let s):
                var c = "#17181A"
                if case .gap(let bad) = s { c = bad ? "#C22F2F" : "#36383C"; out += "<rect x='\(p.x - Double(t.count) * 4)' y='\(p.y - 8)' width='\(Double(t.count) * 8)' height='16' rx='4' fill='#fff'/>" }
                out += "<text transform='translate(\(p.x) \(p.y)) rotate(\(a))' text-anchor='middle' dominant-baseline='central' font-size='\(s == .corner ? 9 : 12)' fill='\(c)'>\(t)</text>"
            }
        }
        try! (out + "</svg>").write(toFile: folder + "/" + name + ".svg", atomically: true, encoding: .utf8)
    }
    svg(shown, "bad", selected: shown.buildings[0].id)
    svg(busy, "busy", selected: busy.buildings[0].id)
    svg(busy, "busy-all", selected: nil, all: true)
    var skewPlan = ParcelPlan(corners: skew.map(ParcelPoint.init))
    skewPlan.setSide(0, .street)
    skewPlan.buildings = [ParcelShape.place(ParcelBuilding(.house), in: skewPlan)!]
    for kind in [SiteBuilding.Kind.bathhouse, .greenhouse, .toilet, .well] { if let b = ParcelShape.place(ParcelBuilding(kind), in: skewPlan) { skewPlan.buildings.append(b) } }
    svg(skewPlan, "skew", selected: skewPlan.buildings[0].id)
    svg(skewPlan, "all", selected: nil, all: true, 720, 760)
    var l = lPlan
    l.buildings = [ParcelShape.place(ParcelBuilding(kind: .house, width: 8, length: 9), in: lPlan)!]
    svg(l, "letter", selected: l.buildings[0].id)
}

// Участок на земле: GPS, потом углы.
do {
    func near(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ tol: Double) -> Bool { GeoMath.length(a, b) <= tol }
    let polygon: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(30, 0), SIMD2(30, 20), SIMD2(0, 20)]
    let anchor = GeoPoint(lat: 55.75, lon: 37.62)
    let gate = GeoMath.geo(SIMD2(30, 0), origin: anchor)
    // Телефон включили в 5 м к югу от калитки, GPS точен.
    let gps = SiteFix(gps: GeoPoint(lat: gate[0], lon: gate[1]), accuracy: 4, anchor: anchor, at: SIMD2(2, 3))
    check(near(gps.world(SIMD2(30, 0)), SIMD2(2, 3), 0.01), "GPS puts the plan where the phone is")
    check(near(gps.plan(gps.world(SIMD2(7, 9))), SIMD2(7, 9), 1e-9), "there and back")
    check(gps.way == .gps(4), "GPS says its error")
    // Настоящее положение: план повёрнут на 12° и сдвинут — компас врёт.
    let real = SiteFix(turn: 12, shift: SIMD2(-8, 4))
    let one = try! SiteFix.on([.init(corner: polygon[1], at: real.world(polygon[1]))], compass: gps).get()
    check(near(one.world(polygon[1]), real.world(polygon[1]), 1e-9) && one.way == .corner, "one corner sits exactly")
    let two = try! SiteFix.on([1, 3].map { .init(corner: polygon[$0], at: real.world(polygon[$0]) + SIMD2(0.1, -0.1)) }, compass: gps).get()
    check(polygon.allSatisfy { near(two.world($0), real.world($0), 0.2) } && two.way == .corners(2), "two corners fix the turn")
    check(abs(two.turn - 12) < 0.01, "turn found")
    if case .failure(.apart(let ground, let plan)) = SiteFix.on([.init(corner: polygon[0], at: SIMD2(0, 0)), .init(corner: polygon[1], at: SIMD2(20, 0))], compass: gps) {
        check(ground == 20 && plan == 30, "wrong corner is noticed")
    } else { check(false, "wrong corner is noticed") }
    if case .failure(.same) = SiteFix.on([.init(corner: polygon[0], at: SIMD2(0, 0)), .init(corner: polygon[0], at: SIMD2(5, 0))], compass: gps) { check(true, "same corner") } else { check(false, "same corner") }
    let me = real.standing(real.world(SIMD2(10, 1.4)), polygon)!
    check(abs(me.distance - 1.4) < 1e-9 && me.side == 0 && me.inside, "1.4 m to the fence line")
    check(real.standing(real.world(SIMD2(10, -2)), polygon)?.inside == false, "outside the plot")
    check(real.corner(near: real.world(SIMD2(28, 18)), polygon) == 2, "nearest corner")
    // Из дома до участка километры: линию не рисуем. Плохой GPS у самого забора — ещё не «далеко», а встали на угол — точно на месте.
    let street = gps.standing(gps.world(SIMD2(10, -95)), polygon), home = gps.standing(gps.world(SIMD2(4000, 300)), polygon)
    check(!gps.away(street) && gps.away(home) && !gps.away(nil), "far from the plot")
    check(!SiteFix(way: .gps(65)).away(SiteFix(way: .gps(65)).standing(SIMD2(10, -150), polygon)), "a bad GPS is not far")
    check(!one.away(one.standing(SIMD2(900, 0), polygon)) && one.walked && two.walked && !gps.walked, "a corner beats GPS")
}

print("Parcel tests passed: \(passed)")
