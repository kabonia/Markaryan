import Foundation

// «Смета сама следит за ценами»
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
let start = Date(timeIntervalSince1970: 1_800_000_000)
func day(_ n: Double) -> Date { start.addingTimeInterval(n * 86_400) }
func prices(_ list: [String: Double], of city: String? = "Сочи") -> WatchPrices {
    WatchPrices(city: city, updatedAt: "2026-12-14", items: list.sorted { $0.key < $1.key }.map { WatchPrice(code: $0.key, name: $0.key, unit: "м²", typical: $0.value, low: nil) })
}
let laminate = WatchedMaterial(code: "laminate", title: "Ламинат", unit: "м²", quantity: 60), tile = WatchedMaterial(code: "tile", title: "Плитка", unit: "м²", quantity: 5)

var watch = PriceWatch()
check(!watch.isDue(now: start), "без сметы и города не спрашиваем")
watch.follow([laminate, tile], city: "Сочи", object: "flat")
check(watch.isDue(now: start), "есть за чем следить")
check(watch.take(prices(["laminate": 1_450, "tile": 1_600]), now: start).isEmpty && watch.drops.isEmpty, "первая цена — точка отсчёта")
check(!watch.isDue(now: day(0.2)) && watch.isDue(now: day(0.6)), "чаще двух раз в день не спрашиваем")
check(watch.take(prices(["laminate": 1_400, "tile": 1_500]), now: day(7)).isEmpty, "на 3 % — обычное колебание")
let drop = watch.take(prices(["laminate": 1_276, "tile": 1_490]), now: day(14))
check(drop.map(\.code) == ["laminate"] && drop[0].percent == 12 && abs(drop[0].saves - 10_440) < 1, "ламинат: 12 % и 10 440 ₽ — \(drop)")
var cheap = PriceWatch(); cheap.follow([WatchedMaterial(code: "tile", title: "Плитка", unit: "м²", quantity: 2)], city: "Сочи", object: "flat")
_ = cheap.take(prices(["tile": 1_600]), now: start)
check(cheap.take(prices(["tile": 1_200]), now: day(7)).isEmpty, "четверть цены на двух метрах — не новость")
check(watch.take(prices(["laminate": 1_270]), now: day(21)).isEmpty && watch.drops.contains { $0.code == "laminate" }, "второй раз о том же не говорим, карточка на месте")
check(watch.take(prices(["laminate": 1_430]), now: day(28)).isEmpty && !watch.drops.contains { $0.code == "laminate" }, "цена вернулась — карточки нет")
check(watch.take(prices([:]), now: day(35)).isEmpty && watch.latest["laminate"] == 1_430, "сервер ничего не прислал — прежнее на месте")

var moved = watch
moved.follow([laminate], city: "Омск", object: "flat")
check(moved.marks.isEmpty && moved.drops.isEmpty && moved.isDue(now: day(35)), "другой город — всё сначала")
var more = watch
more.askedAt = day(35)
more.follow([laminate, tile, WatchedMaterial(code: "gkl", title: "Гипсокартон", unit: "м²", quantity: 20)], city: "Сочи", object: "flat")
check(more.isDue(now: day(35)), "новый материал — цену узнаём сразу")

// Два объекта: смета дачи слежение за квартирой не снимает, у каждой — своё сбережение.
var both = PriceWatch()
both.follow([laminate, tile], city: "Сочи", object: "flat")
both.follow([WatchedMaterial(code: "laminate", title: "Ламинат", unit: "м²", quantity: 40)], city: "Сочи", object: "dacha")
check(both.needs.map(\.code) == ["laminate", "tile"] && both.needs[0].quantity == 100, "следим за обоими: \(both.needs)")
_ = both.take(prices(["laminate": 1_000, "tile": 1_600]), now: start)
let news = both.take(prices(["laminate": 900, "tile": 1_600]), now: day(7))
check(news.count == 1 && news[0].saves == 10_000 && both.drops(of: "flat").map(\.saves) == [6_000] && both.drops(of: "dacha").map(\.saves) == [4_000], "вместе и порознь: \(news)")
both.follow([], city: "Сочи", object: "dacha")
check(both.needs == [laminate, tile] && both.drops(of: "dacha").isEmpty && !both.drops(of: "flat").isEmpty, "смету дачи убрали — квартира на месте")
both.keep(["dacha"])
check(both.needs.isEmpty && both.drops.isEmpty, "объекта больше нет — не следим")
var single = try! JSONDecoder().decode(PriceWatch.self, from: Data(#"{"city":"Сочи","needs":[{"code":"tile","title":"Плитка","unit":"м²","quantity":5}]}"#.utf8))
check(single.needs == [tile], "прежний список читается")
single.follow([laminate], city: "Сочи", object: "flat")
check(single.needs == [laminate], "и уступает место спискам объектов")

// Сервер отвечал ценами соседнего города, а теперь — своими.
var near = PriceWatch()
near.follow([laminate], city: "Туапсе", object: "flat")
_ = near.take(prices(["laminate": 1_450], of: "Краснодар"), now: start)
check(near.take(prices(["laminate": 1_276], of: "Туапсе"), now: day(7)).isEmpty && near.drops.isEmpty, "город другой — это не «подешевело»")
check(near.take(prices(["laminate": 1_100], of: "Туапсе"), now: day(14)).count == 1, "а дальше — как обычно")

var off = watch
off.on = false
check(!off.isDue(now: day(99)), "выключили — не спрашиваем")
let back = try! JSONDecoder().decode(PriceWatch.self, from: JSONEncoder().encode(watch))
check(back == watch && (try! JSONDecoder().decode(PriceWatch.self, from: Data(#"{"city":"Сочи","new":1}"#.utf8))).on, "запись читается, чужие поля не мешают")

// Что купить по смете комнат и по чужой смете.
let line = StudioEstimate.Line(id: "1", roomID: UUID(), room: "Комната", group: "Полы", title: "Ламинат", quantity: 20, unit: "м²", material: 1, labor: 1, furniture: 0, code: "finish.laminate")
var second = line; second.quantity = 10
let needs = PriceWatch.needs(StudioEstimate(lines: [line, second]))
check(needs.count == 1 && needs[0].code == "laminate" && abs(needs[0].quantity - 33) < 0.001, "две комнаты — один материал с запасом: \(needs)")
let foreign = PriceWatch.needs(materials: [("gasblock", "Газобетонный блок", "м³", 40), ("x1", "Арматура А500С Ø12", "т", 2), ("x2", "Клей для керамогранита", "мешок", 10), ("x3", "Ламинат 33 класс", "м²", 0), ("x4", "Бетон В25", "м³", 12)])
check(foreign.map(\.code) == ["gasblock", "rebar", "concrete"], "по кодам и названиям: \(foreign.map(\.code))")
check(PriceWatch.code(name: "Ламинат", unit: "упак") == nil && PriceWatch.code(name: "Плитка керамическая", unit: "м²") == "tile" && PriceWatch.code(name: "Затирка для керамической плитки", unit: "м²") == nil, "единица и слово должны совпасть")

check(PriceWatch.code(name: "Подложка под ламинат", unit: "м²") == nil, "подложка — не ламинат")
check(PriceWatch.bought(name: "Гипсовая штукатурка", unit: "кг", isPacked: true) == "gypsum" && PriceWatch.bought(name: "Пескобетон / ЦПС М150", unit: "кг", isPacked: true) == "screed_mix", "в закупке мешки — килограммами")
check(PriceWatch.bought(name: "Краска интерьерная", unit: "л", isPacked: true) == "paint_set" && PriceWatch.bought(name: "Грунт под покраску", unit: "л", isPacked: true) == nil, "краска — да, грунт под неё — нет")
check(PriceWatch.bought(name: "Плитка 60×60 — пол", unit: "м²", isPacked: false) == "tile" && PriceWatch.bought(name: "Грунт под плитку", unit: "л", isPacked: true) == nil, "плитка — да, грунт под неё — нет")

print(failures == 0 ? "price watch tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
