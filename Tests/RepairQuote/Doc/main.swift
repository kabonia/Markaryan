import Foundation

// «Сохранить в объект»: быстрый расчёт становится обычной сметой (DocEstimateResult) — те же суммы, «от и до» по строкам,
// «что надо, что не надо» пересчитывает её на iPhone. Модели — из DocEstimate.swift и CommercialProposal.swift без экранной части.

var failures = 0
func check(_ ok: Bool, _ message: @autoclosure () -> String) { if !ok { failures += 1; print("FAIL:", message()) } }
func near(_ a: Double, _ b: Double, _ eps: Double = 0.02) -> Bool { abs(a - b) <= eps }
RegionPriceFactor.userOverride = nil

func options(_ tier: WorkTier, own: [String: WorkPriceOverride] = [:]) -> StudioEstimate.Options {
    StudioEstimate.Options(settings: RepairQuote.turnkey(ObjectPriceSettings(), tier: tier), regionName: nil, city: nil, floor: 3, overrides: own, electrics: { plan, design in
        ElectricPlanner.workQuantities(plan: plan, proposal: design, room: RoomKind.detect(plan: plan, proposal: design))
    })
}

let rooms = RepairQuote.rooms(.flat, area: 54)
let quote = RepairQuote.make(rooms, options: options(.standard))
let doc = quote.document(title: quote.title(), city: "", rooms: rooms)
let step = MoneyRange.step(for: quote.total.typical)
check(near(doc.totals.typical.total, quote.estimate.total), "сохранённая смета — та же сумма: \(doc.totals.typical.total) и \(quote.estimate.total)")
check(abs(doc.totals.low.total - quote.total.low) <= step && abs(doc.totals.high.total - quote.total.high) <= step, "«от и до» те же, что на экране: \(doc.totals.low.total)–\(doc.totals.high.total), \(quote.total)")
check(doc.totals.low.total < doc.totals.typical.total && doc.totals.typical.total < doc.totals.high.total, "края по порядку")
check(near(doc.totals.typical.works, quote.estimate.works) && near(doc.totals.typical.materials, quote.estimate.materials), "работы и материалы")
check(near(doc.sections.reduce(0) { $0 + $1.total }, doc.totals.typical.total), "разделы складываются в итог")
for section in doc.sections {
    check(near(section.items.reduce(0) { $0 + ($1.sum ?? 0) }, section.total, 0.05), "раздел «\(section.title)» — сумма его строк")
    check(!section.title.isEmpty && section.title != "Мебель", "мебели в расчёте нет")
}
check(doc.object?.area == 54 && doc.title == "Ремонт 54 м², обычный" && doc.isGuidePrices, "что за смета: \(doc.title)")

// Чего в смете нет и на чём она построена — в примечаниях.
let notes = doc.assumptions ?? []
check(notes.contains { $0.hasPrefix("Не вошло: мебель и техника") } && notes.contains("Город не выбран: цены средние по Москве."), "примечания: \(notes)")
check(notes.contains { $0.contains("без замера") } && !notes.contains { $0.contains("по плану в приложении") }, "плана нет — на план не ссылаемся")
check(!(quote.document(title: "", city: "Воронеж", rooms: rooms).assumptions ?? []).contains { $0.contains("Город не выбран") }, "город выбран — строки нет")

// «Что надо, что не надо»: убрали электрику — итог и края меньше ровно на неё.
var scope = EstimateScope()
guard let electric = doc.sections.first(where: { $0.title == "Электрика" }) else { fatalError("электрики нет") }
scope.set(.excluded, electric.items.map { DocEstimateResult.scopeKey($0) })
let without = doc.scoped(scope).result
check(near(without.totals.typical.total, doc.totals.typical.total - electric.total, 1), "без электрики: \(without.totals.typical.total)")
check(near(without.totals.low.total, doc.totals.low.total - electric.works.low - electric.materials.low, 1), "без электрики, дешёвый край")
check(doc.scoped(EstimateScope()).result == doc, "ничего не убрали — та же смета")

// Записали на диск — прочитали.
if let data = try? JSONEncoder().encode(doc), let back = try? JSONDecoder().decode(DocEstimateResult.self, from: data) {
    check(near(back.totals.high.total, doc.totals.high.total) && back.sections.count == doc.sections.count, "смета открывается с диска")
} else {
    check(false, "смета не записалась")
}

// Своя цена — без разброса и в сохранённой смете; КП из студии, как и раньше, без «от и до».
let own = ["finish.laminate": WorkPriceOverride(code: "finish.laminate", title: "Ламинат", unit: "м²", labor: 700, material: 2_000)]
let exact = RepairQuote.make(rooms, options: options(.standard, own: own)).document(title: "", city: "", rooms: rooms)
if let floor = exact.sections.first(where: { $0.title == "Полы" })?.items.first(where: { $0.name.contains("Ламинат") }) {
    check(floor.price?.low == floor.price?.high && floor.materials.first?.price?.low == floor.materials.first?.price?.high, "ваша цена точная")
} else { check(false, "ламинат пропал") }
let proposal = quote.estimate.proposal(title: "КП", city: "Казань", rooms: rooms.map { (plan: $0.plan, proposal: $0.design) })
check(proposal.totals.low == proposal.totals.typical && proposal.totals.high == proposal.totals.typical && near(proposal.totals.typical.total, quote.estimate.total), "КП заказчику — одна цена")

// Откуда цены и чего нет — две строки под суммой.
let ru = Locale(identifier: "ru_RU")
check(doc.pricesText(locale: ru) == "Город не выбран — цены по Москве", "быстрый расчёт без города: \(doc.pricesText(locale: ru))")
check(quote.document(title: "", city: "Воронеж", rooms: rooms).pricesText(locale: ru).hasPrefix("Цены: Воронеж · работы на 20"), "быстрый расчёт в Воронеже")
func market(_ json: String) -> DocEstimateResult? { try? JSONDecoder().decode(DocEstimateResult.self, from: Data(json.utf8)) }
let sums = #""totals":{"typical":{"works":1,"materials":1,"machines":0,"delivery":0,"contingency":0,"subtotal":2,"vat":0,"total":2},"low":{"works":1,"materials":1,"machines":0,"delivery":0,"contingency":0,"subtotal":2,"vat":0,"total":2},"high":{"works":1,"materials":1,"machines":0,"delivery":0,"contingency":0,"subtotal":2,"vat":0,"total":2}}"#
let head = #"{"title":"Дом 12×10 м, 1 этаж, 120 м²","city":"Воронеж","createdAt":"2026-12-22T10:00:00.000Z","materials":[],"machines":[],"sections":[],"# + sums
let fresh = market(head + #","prices":{"city":"Воронеж","coverage":"city","updatedAt":"2026-11-30","real":48,"total":60}}"#)
check(fresh?.pricesText(locale: ru) == "Цены города: 48 из 60 позиций, остальные примерные · ноябрь 2026", "смета дома: \(fresh?.pricesText(locale: ru) ?? "не открылась")")
check(market(head + "}")?.pricesText(locale: ru) == "Цены примерные · декабрь 2026", "сервер без этих полей")
check(market(head.replacingOccurrences(of: "Воронеж", with: "") + "}")?.pricesText(locale: ru) == "Город не выбран — цены по Москве", "город не выбирали — так и пишем")
for odd in [#""строка""#, "null", "[]", #"{"real":"много","total":60,"updatedAt":5}"#] {
    check(market(head + #","prices":"# + odd + "}") != nil, "странный ответ о ценах сметы не теряет: \(odd)")
}
check(fresh?.pricesText(locale: Locale(identifier: "en_US")).hasSuffix("November 2026") == true, "месяц — на языке приложения")
check(DocEstimateResult.month("не дата", locale: ru) == "" && DocEstimateResult.month("2026-13", locale: ru) == "", "не дата — без даты")
var mixed = doc
mixed.priceSource = nil
mixed.sections[0].items[0].price?.estimated = true
let count = mixed.realPrices
check(count.real == count.total - 1 && count.total > 10, "смета по документам: экспертная цена — не из города: \(count)")
check(mixed.priced([SmetaPriceKey.work(mixed.sections[0].items[0]): 100]).realPrices.total == count.total - 1, "своя цена — не из города и не примерная")
let savedRepair = SavedEstimate(id: OwnEstimate.repair.id(answers: "{}", object: nil), title: "", city: "", total: 1, date: Date(), answers: "{}")
check(doc.missingText(savedRepair)?.hasPrefix("Не вошло: мебель и техника") == true && doc.missingText(savedRepair)?.hasSuffix(".") == false, "быстрый расчёт помнит, чего в нём нет")

// Анкета дома: что изменили, чего не хватает, чего нет в сумме.
var house = HouseParams()
check(house.foldedText == "Фундамент, крыша, фасад, инженерия — обычные" && !house.parts.contains(.slabs), "ничего не меняли: \(house.foldedText)")
house.setRoof("hip"); house.heating = "electric"; house.floors = 2; house.slabs = "wood"
check(house.foldedText == "Вы изменили: межэтажные перекрытия, крыша, инженерия", "что изменили: \(house.foldedText)")
house.slabs = "monolith"; house.floors = 1; house.facadeInsulationThick = 200
check(house.isUsual(.facade), "толщина утеплителя, которого нет, — не изменение")
check(house.problem(length: 12, width: 10) == nil && house.problem(length: nil, width: 10)?.contains("от 4 м") == true, "размеры не вписаны")
house.toggleFoundation("piles"); house.toggleFoundation("strip")
check(house.problem(length: 12, width: 10)?.contains("фундамент") == true && house.problemPart == .foundation, "сваи под газобетон: раскрыть «Фундамент»")
check(HouseParams().savedTitle("Дом 12×10 м, 1 этаж, 120 м²") == "Дом 12×10 м, 1 этаж, 120 м², газобетон", "стены — в названии")
var panels = HouseParams()
panels.walls = "sip"; panels.finish = "turnkey"
let never = "подключение к сетям, благоустройство участка, мебель и техника"
check(panels.savedTitle("Дом") == "Дом, СИП‑панели" && panels.missingText == "Не вошло: " + never, "СИП — сокращение; под ключ — всё, кроме сетей, участка и мебели")
check(HouseParams().missingText == "Не вошло: чистовая отделка, " + never, "черновая: \(HouseParams().missingText)")
panels.finish = "shell"; panels.electric = false; panels.sewer = "none"
check(panels.missingText == "Не вошло: черновая и чистовая отделка, электрика, канализация, " + never, "коробка: \(panels.missingText)")
var canopy = doc
canopy.assumptions = ["Металл посчитан по длинам.", "Не входит: проект КМ/КЖ и согласования, вывоз грунта, электрика и освещение."]
let savedCanopy = SavedEstimate(id: OwnEstimate.metal.id(answers: "x", object: nil), title: "", city: "", total: 1, date: Date())
check(canopy.missingText(savedCanopy) == "Не входит: проект КМ/КЖ и согласования, вывоз грунта, электрика и освещение", "навес — словами сервера")
canopy.assumptions = ["Не входит: " + String(repeating: "очень длинно ", count: 30)]
check(canopy.missingText(savedCanopy) == nil, "полстраницы под суммой не пишем")
let savedHouse = SavedEstimate(id: OwnEstimate.house.id(answers: "x", object: nil), title: "", city: "", total: 1, date: Date(), answers: OwnEstimate.answers(panels))
check(doc.missingText(savedHouse) == panels.missingText && OwnEstimate.form(HouseParams.self, from: savedHouse.answers) == panels, "сохранённая смета дома помнит анкету")

// Анкеты прошлых сборок открываются.
func old<T: Decodable>(_ type: T.Type, _ json: String) -> T? { try? JSONDecoder().decode(type, from: Data(json.utf8)) }
let firstHouse = old(HouseParams.self, #"{"length":9,"width":8,"floors":2,"floorHeight":3.1,"foundation":"slab","walls":"timber","facade":"plaster","vat":true,"finish":"turnkey"}"#)
check(firstHouse?.floorHeights == [3.1, 3.1, 3.1] && firstHouse?.foundations == ["slab"] && firstHouse?.facade == "bark" && firstHouse?.tax == .vatOnTop && firstHouse?.finish == "turnkey" && firstHouse?.contingency == 5,
      "первая версия: одна высота, один фундамент, «штукатурка», НДС флагом")
let lastHouse = old(HouseParams.self, #"{"length":12,"width":10,"floors":1,"floorHeights":[2.8,2.8,2.8],"basement":false,"basementHeight":2.7,"basementWalls":"monolith","basementInsulate":true,"foundations":["strip"],"walls":"gasblock","wallThick":0,"slabs":"monolith","roof":"gable","roofCover":"metaltile","pitch":30,"roofInsulation":"attic","facade":"bark","facadeInsulation":"none","facadeInsulationThick":100,"soundPartitions":false,"soundSlabs":false,"finish":"rough","electric":true,"water":true,"sewer":"septic","heating":"gas","well":false,"bathrooms":0,"vat":false,"contingency":5}"#)
check(lastHouse == HouseParams(), "анкета сборки 284 — та же")
check(old(HouseParams.self, #"{"walls":"глина","floors":9,"foundations":["нет такого"]}"#)?.walls == "gasblock" && old(HouseParams.self, "{}") == HouseParams(), "незнакомое — обычное")
let firstMetal = old(MetalParams.self, #"{"type":"fence","length":40,"height":2,"vat":true}"#)
check(firstMetal?.isFence == true && firstMetal?.gates == 1 && firstMetal?.tax == .vatOnTop && old(MetalParams.self, "{}") == MetalParams(), "анкета навеса и забора")
check(firstMetal?.problem(length: 40, width: nil, height: 2) == nil && firstMetal?.problem(length: 3, width: nil, height: 2)?.contains("от 4 м") == true, "забору ширина не нужна")
check(MetalParams().problem(length: 6, width: 4, height: 2.7) == nil && MetalParams().problem(length: 6, width: nil, height: 2.7) != nil, "навесу нужны три размера")
check(MetalParams().savedTitle("Навес 6×4 м, высота 2.7 м") == "Навес 6×4 м, высота 2,7 м, поликарбонат", "навес — с покрытием: \(MetalParams().savedTitle("Навес 6×4 м, высота 2.7 м"))")
check(firstMetal?.savedTitle("Забор 40 м.п., высота 2 м") == "Забор 40 м.п., высота 2 м, профнастил", "забор — с заполнением")

if failures > 0 { print("RepairQuote/Doc: ошибок — \(failures)"); exit(1) }
print("RepairQuote/Doc: всё сходится")
