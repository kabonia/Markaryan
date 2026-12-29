import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("НЕ ТАК:", what) } }

let moscow = ParcelSun.Place()
// Летом в полдень солнце на юге и высоко, зимой — низко.
let noon = ParcelSun.position(.summer, hour: 12.5, moscow), winter = ParcelSun.position(.winter, hour: 12.5, moscow)
check(abs(noon.azimuth - 180) < 6 && abs(noon.elevation - 57.7) < 1, "полдень июня \(noon)")
check(abs(winter.azimuth - 180) < 6 && abs(winter.elevation - 10.8) < 1, "полдень декабря \(winter)")
let long = ParcelSun.daylight(.summer, moscow)!, short = ParcelSun.daylight(.winter, moscow)!
check(abs(long.upperBound - long.lowerBound - 17.4) < 0.5, "длина дня летом \(long)")
check(abs(short.upperBound - short.lowerBound - 6.9) < 0.5, "длина дня зимой \(short)")
let murmansk = ParcelSun.Place(latitude: 68.97, longitude: 33.08, zone: TimeZone(secondsFromGMT: 3 * 3600)!, known: true)
check(ParcelSun.daylight(.winter, murmansk) == nil, "полярная ночь")

// Участок 20×30, дом посередине: в полдень тень на север.
var plan = ParcelPlan(corners: [SIMD2(0, 0), SIMD2(20, 0), SIMD2(20, 30), SIMD2(0, 30)].map(ParcelPoint.init))
let house = ParcelBuilding(kind: .house, x: 10, y: 15, width: 10, length: 8)
plan.buildings = [house]
let ray = ParcelSun.ray(azimuth: 180, elevation: 45), bodies = ParcelSun.bodies(plan)
check(abs(ray.reach - 1) < 1e-9 && abs(ray.toSun.y + 1) < 1e-9, "луч на юг")
check(ParcelSun.isShaded(SIMD2(10, 21), ray, bodies), "за домом тень")
check(!ParcelSun.isShaded(SIMD2(10, 26), ray, bodies), "тень длиной в высоту дома")
check(!ParcelSun.isShaded(SIMD2(10, 8), ray, bodies), "перед домом светло")
check(!ParcelSun.isShaded(SIMD2(3, 21), ray, bodies), "сбоку светло")
// Под навесом тень есть, а у его края, где солнце заходит снизу, — нет.
var shed = ParcelPlan(corners: plan.corners)
shed.buildings = [ParcelBuilding(kind: .carport, x: 10, y: 15, width: 4, length: 4)]
let roof = ParcelSun.bodies(shed)
check(ParcelSun.isShaded(SIMD2(10, 18), ray, roof), "тень навеса сдвинута")
check(!ParcelSun.isShaded(SIMD2(10, 14), ray, roof), "под южный край навеса солнце заходит")

let start = Date()
let map = ParcelSun.map(plan, .summer, moscow)!
let took = Date().timeIntervalSince(start)
check(took < 1, "карта за \(took) с")
let south = map.hours(at: SIMD2(10, 4))!, north = map.hours(at: SIMD2(10, 20.5))!
check(south > north + 3, "на юге светлее: \(south) и \(north)")
check(south <= map.longest && map.longest > 14, "не больше дня: \(south) из \(map.longest)")
check(map.hours(at: SIMD2(10, 15)) == nil && map.hours(at: SIMD2(-3, 15)) == nil, "под домом и за забором счёта нет")
check(map.hours.contains { $0 < 0 }, "есть пустые клетки")

// Теплица из тени за домом уходит на солнце и встаёт по нормам.
let green = ParcelBuilding(kind: .greenhouse, x: 10, y: 22, width: 3, length: 6)
plan.buildings.append(green)
let free = ParcelSun.map(plan, .summer, moscow, skipping: green.id)!
let now = free.hours(over: green.footprint)!, better = ParcelSun.sunniest(green, in: plan, free)!
check(better.hours > now + 1, "на солнце лучше: \(now) → \(better.hours)")
check(ParcelRules.fits(better.building, in: plan), "место по нормам")
check(GeoMath.distance(between: better.building.footprint, and: house.footprint) >= 1, "не на доме")

// Новые постройки: дерево меряем от ствола, компост дальше от колодца.
var tree = ParcelBuilding(kind: .tree, x: 3.2, y: 5, width: 5, length: 5)
check(ParcelRules.fits(tree, in: plan), "крона над забором — ствол на месте")
tree.x = 2
check(!ParcelRules.fits(tree, in: plan), "ствол ближе трёх метров")
check(ParcelRules.between(.compost, .well) == 8, "компост и колодец")
check(!SiteBuilding.Kind.pool.countsAsBuilt && SiteBuilding.Kind.gazebo.countsAsBuilt, "что идёт в застройку")
check(Set(SiteBuilding.Kind.allCases.map(\.title)).count == SiteBuilding.Kind.allCases.count, "названия разные")
// Старый вид из новой версии — пропуск, а не потеря плана.
let odd = #"{"corners":[{"x":0,"y":0},{"x":9,"y":0},{"x":9,"y":9}],"buildings":[{"id":"\#(UUID().uuidString)","kind":"rocket","x":1,"y":1,"width":2,"length":2}]}"#
let read = try JSONDecoder().decode(ParcelPlan.self, from: Data(odd.utf8))
check(read.corners.count == 3 && read.buildings.isEmpty, "незнакомая постройка")

// Куда поставить: место по нормам и причины с числами.
do {
    var yard = ParcelPlan(corners: [ParcelPoint(0, 0), ParcelPoint(60, 0), ParcelPoint(60, 70), ParcelPoint(0, 70)], anchor: GeoPoint(lat: 55.75, lon: 37.62))
    yard.setSide(0, .street)
    yard.buildings = [ParcelBuilding(kind: .house, x: 30, y: 25, width: 10, length: 12), ParcelBuilding(kind: .well, x: 30, y: 45, width: 1, length: 1)]
    let spot = ParcelSun.Place()
    func gap(_ a: ParcelBuilding, _ kind: SiteBuilding.Kind) -> Double { GeoMath.distance(between: a.footprint, and: yard.buildings.first { $0.kind == kind }!.footprint) }
    let glass = ParcelAdvice.best(ParcelBuilding(.greenhouse), in: yard, spot)!
    check(ParcelRules.fits(glass.building, in: yard) && !glass.tight, "теплица по нормам")
    check(glass.reasons.first?.format == "солнце %@ ч в день", "теплице — про солнце")
    let sunny = ParcelSun.map(yard, .summer, spot)!
    check((sunny.hours(over: glass.building.footprint) ?? 0) > sunny.longest - 2.6, "теплица на солнце")
    let bath = ParcelAdvice.best(ParcelBuilding(.bathhouse), in: yard, spot)!
    check(gap(bath.building, .house) >= 8 - ParcelRules.slack, "баня не ближе восьми метров от дома: \(gap(bath.building, .house))")
    check(bath.reasons.contains { $0.format == "до дома %@ — советуют от %@" }, "баня: причина с числом")
    let septic = ParcelAdvice.best(ParcelBuilding(.septic), in: yard, spot)!
    check(gap(septic.building, .house) >= 5 - ParcelRules.slack && septic.reasons.contains { $0.format.contains("до улицы") }, "септик: от дома и к улице")
    // Колодец в середине небольшого участка: пятидесяти метров до септика нет — место честно «тесное».
    check(septic.tight == (gap(septic.building, .well) < 50 - ParcelRules.slack), "септик и колодец")
    // Крошечный участок: бане места нет.
    let tiny = ParcelPlan(corners: [ParcelPoint(0, 0), ParcelPoint(5, 0), ParcelPoint(5, 5), ParcelPoint(0, 5)])
    check(ParcelAdvice.best(ParcelBuilding(.bathhouse), in: tiny, spot) == nil, "не помещается — так и говорим")
    let begin = Date()
    _ = ParcelAdvice.best(ParcelBuilding(.greenhouse), in: yard, spot)
    check(Date().timeIntervalSince(begin) < 3, "совет не дольше трёх секунд")
}

print(failed == 0 ? "ParcelSun: всё верно, карта \(Int(took * 1000)) мс" : "ParcelSun: ошибок \(failed)")
exit(failed == 0 ? 0 : 1)
