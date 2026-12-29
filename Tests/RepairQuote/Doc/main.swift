import Foundation

// «Сохранить в объект»: быстрый расчёт становится обычной сметой (DocEstimateResult) — те же суммы, «от и до» по строкам,
// «что надо, что не надо» пересчитывает её на iPhone. Модели — из DocEstimate.swift и CommercialProposal.swift без экранной части.

var failures = 0
func check(_ ok: Bool, _ message: @autoclosure () -> String) { if !ok { failures += 1; print("FAIL:", message()) } }
func near(_ a: Double, _ b: Double, _ eps: Double = 0.02) -> Bool { abs(a - b) <= eps }
RegionPriceFactor.userOverride = nil

func options(_ tier: WorkTier, city: String? = nil, own: [String: WorkPriceOverride] = [:]) -> StudioEstimate.Options {
    StudioEstimate.Options(settings: RepairQuote.turnkey(ObjectPriceSettings(), tier: tier), regionName: nil, city: city, floor: 3, overrides: own, electrics: { plan, design in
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
// Разделы — по ходу ремонта, как в студии, а не по порядку комнат: сантехника санузла не встаёт после плинтуса спальни.
let order = doc.sections.map(\.title)
check(order == StudioEstimate.groupOrder.filter(order.contains) && order.contains("Сантехника") && order.contains("Плинтус"), "порядок разделов: \(order)")
check(doc.object?.area == 54 && doc.title == "Ремонт 54 м², обычный" && doc.isGuidePrices, "что за смета: \(doc.title)")

// Чего в смете нет и на чём она построена — в примечаниях.
let notes = doc.assumptions ?? []
check(notes.contains { $0.hasPrefix("Не вошло: мебель и техника") } && notes.contains("Город не выбран: цены средние по Москве."), "примечания: \(notes)")
check(notes.contains { $0.contains("без замера") } && !notes.contains { $0.contains("по плану в приложении") }, "плана нет — на план не ссылаемся")
check(!(quote.document(title: "", city: "Воронеж", rooms: rooms).assumptions ?? []).contains { $0.contains("Город не выбран") }, "город выбран — строки нет")

// Чьи это цены — в своей смете; заказчику в предложение не идёт.
check(notes.contains { $0.hasPrefix("Цена частных мастеров") } && doc.clientNotes.count == notes.count - 1 && !doc.clientNotes.contains { $0.contains("в полтора раза") }, "примечания заказчику: \(doc.clientNotes)")

// Срок в предложении — тот же расчёт, что «Сколько займёт», и вилка вместо одного числа.
do {
    let monday = Date(timeIntervalSince1970: 1_804_500_000)
    for crew in 1...4 {
        let plan = WorkSchedule.make(quote.estimate, crewSize: crew, start: monday)
        var offer = ProposalSchedule.suggested(for: doc, start: monday, crew: crew)
        check(offer.stages.map(\.title) == plan.stages.map(\.stage.title) && offer.stages.map(\.days) == plan.stages.map(\.days), "\(crew): этапы \(offer.stages.map(\.days)) и \(plan.stages.map(\.days))")
        check(offer.stages.map { $0.wait ?? 0 } == plan.stages.map(\.waitDays), "высыхание учтено")
        let calendarDays = Int((offer.end.timeIntervalSince(offer.spans()[0].from) / 86_400).rounded()) + 1
        check(abs(calendarDays - plan.calendarDays) <= 5, "\(crew): \(calendarDays) и \(plan.calendarDays) календарных дней")
        check(offer.workDays > offer.stages.map(\.days).max()! && offer.workDaysLate == Int((Double(offer.workDays) * 1.5).rounded(.up)) && plan.weeksLate > plan.weeks, "от \(offer.workDays) до \(offer.workDaysLate)")
        // Электрик и сантехник — одновременно.
        let spans = offer.spans()
        check(spans.first { $0.title == "Электрика" }?.from == spans.first { $0.title == "Сантехника" }?.from, "вместе")
        offer.crew = 2
        offer.recount()
        check(offer.stages.map(\.days) == WorkSchedule.make(quote.estimate, crewSize: 2, start: monday).stages.map(\.days), "сменили бригаду — дни пересчитаны")
    }
    let kept = (try? JSONEncoder().encode(doc)).flatMap { try? JSONDecoder().decode(DocEstimateResult.self, from: $0) }
    check(kept.map { ProposalSchedule.suggested(for: $0).stages.map(\.days) } == ProposalSchedule.suggested(for: doc).stages.map(\.days), "у сохранённой сметы срок тот же")
}

// «Что надо, что не надо»: убрали электрику — итог и края меньше ровно на неё.
var scope = EstimateScope()
guard let electric = doc.sections.first(where: { $0.title == "Электрика" }) else { fatalError("электрики нет") }
scope.set(.excluded, electric.items.map { DocEstimateResult.scopeKey($0) })
let without = doc.scoped(scope).result
check(near(without.totals.typical.total, doc.totals.typical.total - electric.total, 1), "без электрики: \(without.totals.typical.total)")
check(near(without.totals.low.total, doc.totals.low.total - electric.works.low - electric.materials.low, 1), "без электрики, дешёвый край")
check(doc.scoped(EstimateScope()).result == doc, "ничего не убрали — та же смета")

// «Сделаю сам»: у себя работа видна с пометкой, мастерам не уходит.
var hands = options(.standard)
hands.ownHands = ["finish.paint", "finish.skirting"]
let byMe = RepairQuote.make(rooms, options: hands).document(title: "", city: "", rooms: rooms)
let mine = byMe.sections.flatMap(\.items).filter(\.byHand), others = byMe.forMasters.sections
check(mine.contains { $0.section == "Стены" } && mine.contains { $0.section == "Плинтус" } && mine.allSatisfy { ($0.laborSum ?? 0) == 0 }, "свои работы — без оплаты мастеру: \(mine.map(\.name))")
check(!others.contains { $0.title == "Плинтус" } && !others.flatMap(\.items).contains(where: \.byHand) && others.flatMap(\.items).count == byMe.sections.flatMap(\.items).count - mine.count, "мастерам — всё остальное")
check(doc.forMasters == doc, "сам ничего не делает — та же смета")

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
let furnished = StudioEstimate.make(rooms.map { (plan: $0.plan, proposal: $0.design) }, options: options(.standard)).proposal(title: "КП", city: "Казань", rooms: rooms.map { (plan: $0.plan, proposal: $0.design) })
check(furnished.sections.last?.title == "Мебель" && furnished.sections.dropLast().map(\.title) == order, "мебель в КП — последней: \(furnished.sections.map(\.title))")
check(proposal.totals.low == proposal.totals.typical && proposal.totals.high == proposal.totals.typical && near(proposal.totals.typical.total, quote.estimate.total), "КП заказчику — одна цена")

// Материала — сколько купить: с запасом и по настоящей цене, а сумма та же.
for line in quote.estimate.lines where line.id.hasSuffix("-floor") || line.id.hasSuffix("-walls") || line.code == "finish.putty.paint" {
    let goods = doc.sections.flatMap(\.items).first { $0.name.contains(line.title) && $0.name.contains(line.room) }?.materials.first
    let rate = line.material / (line.quantity * line.spare)
    check(near(goods?.quantity ?? 0, line.quantity * line.spare, 0.001) && near(goods?.price?.typical ?? 0, rate, 0.01) && near(goods?.sum ?? 0, line.material, 0.01), "\(line.title): \(goods?.quantity ?? 0) × \(goods?.price?.typical ?? 0)")
    check(line.code == "finish.putty.paint" ? line.spare == 1 && goods?.fileNote == "" : line.spare > 1 && goods?.fileNote == "с запасом \(CalculationEngine.format(((line.spare - 1) * 1000).rounded() / 10)) %", "\(line.title): \(goods?.fileNote ?? "")")
}

// «Предложение заказчику» — одно и то же из студии и со «Сметы»: мебель отдельным разделом и только по просьбе.
let plan = rooms.last!.plan, look = OfflineDesigner.propose(plan: plan, style: "Современный", purpose: "Гостиная", wishes: "")!.placed(in: plan)
let lived = rooms.dropLast() + [RepairQuote.room(plan, design: look)]
let settled = RepairQuote.make(Array(lived), options: options(.standard)), inStudio = RepairQuote.studio(lived.map { (plan: $0.plan, proposal: $0.isPlain ? nil : $0.design) }, options: options(.standard))
let fromList = settled.document(title: "", city: "Казань", rooms: Array(lived)), fromStudio = inStudio.document(title: "", city: "Казань", rooms: Array(lived))
check(near(fromList.totals.typical.total, fromStudio.totals.typical.total) && near(fromList.totals.typical.total, settled.estimate.total) && fromList.sections == fromStudio.sections, "два входа — одна сумма: \(fromList.totals.typical.total) и \(fromStudio.totals.typical.total)")
let withGoods = inStudio.document(title: "", city: "Казань", rooms: Array(lived), furniture: true)
check(settled.furniture > 0 && withGoods.sections.last?.title == "Мебель" && near(withGoods.totals.typical.total - fromList.totals.typical.total, settled.furniture), "с мебелью: \(withGoods.totals.typical.total)")
check(fromList.assumptions?.contains { $0.hasPrefix("Не вошло: мебель и техника") } == true && withGoods.assumptions?.contains { $0.contains("мебель и техника") } == false, "что не вошло — сказано")

// Откуда цены и чего нет — две строки под суммой.
let ru = Locale(identifier: "ru_RU")
check(doc.pricesText(locale: ru) == "Город не выбран — цены по Москве", "быстрый расчёт без города: \(doc.pricesText(locale: ru))")
let voronezh = RepairQuote.make(rooms, options: options(.standard, city: "Воронеж")).document(title: "", city: "Воронеж", rooms: rooms)
check(voronezh.pricesText(locale: ru).hasPrefix("Цены: Воронеж · работы на 15"), "быстрый расчёт в Воронеже: \(voronezh.pricesText(locale: ru))")
// Город или поправку потом сменили — у сохранённой сметы подпись та, по которой её посчитали.
RegionPriceFactor.userOverride = 1.3
check(voronezh.pricesText(locale: ru).hasPrefix("Цены: Воронеж · работы на 15") && doc.pricesText(locale: ru) == "Город не выбран — цены по Москве", "подпись не зависит от сегодняшних настроек")
RegionPriceFactor.userOverride = nil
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
func facts(_ json: String) -> String { market(head + #","prices":"# + json + "}")?.pricesText(locale: ru) ?? "не открылась" }
check(facts(#"{"city":"Липецк","coverage":"nearby","updatedAt":"2026-11-30","real":48,"total":60}"#) == "Цены ближайшего города (Липецк): 48 из 60 позиций, остальные примерные · ноябрь 2026", "своего прайса нет — говорим, чьи цены: \(facts(#"{"city":"Липецк","real":48,"total":60}"#))")
check(facts(#"{"city":"Липецк","updatedAt":"2026-11-30","real":60,"total":60}"#) == "Цены ближайшего города (Липецк): все позиции (60) · ноябрь 2026", "ближайший город, все позиции")
check(facts(#"{"city":" воронеж ","updatedAt":"2026-11-30","real":60,"total":60}"#) == "Цены города: все позиции (60) · ноябрь 2026", "тот же город в другом написании")
check(facts(#"{"city":null,"coverage":"national","updatedAt":null,"real":0,"total":60}"#) == "Цены примерные", "цен города нет — и месяца нет: \(facts(#"{"city":null,"real":0,"total":60}"#))")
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
check(HouseParams().savedTitle("Дом 12×10 м, 1 эт., 120 м²") == "Дом 12×10 м, 1 эт., 120 м², газобетон", "стены — в названии")
var panels = HouseParams()
panels.walls = "sip"; panels.finish = "turnkey"
let never = "проект и согласования, подключение к сетям, благоустройство участка, ванна, унитаз и раковина, мебель и техника"
check(panels.savedTitle("Дом") == "Дом, СИП‑панели, под ключ" && panels.missingText == "Не вошло: " + never, "СИП — сокращение; под ключ — всё, кроме проекта, сетей, участка, сантехприборов и мебели")
check(HouseParams().missingText == "Не вошло: чистовая отделка, " + never, "черновая: \(HouseParams().missingText)")
var tall = HouseParams()
tall.floors = 2
check(tall.missingText == "Не вошло: чистовая отделка, внутренняя лестница, " + never, "два этажа — а лестницы в сумме нет: \(tall.missingText)")
panels.finish = "shell"; panels.electric = false; panels.sewer = "none"
check(panels.missingText == "Не вошло: черновая и чистовая отделка, электрика, канализация, " + never, "коробка: \(panels.missingText)")
var canopy = doc
canopy.assumptions = ["Металл посчитан по длинам.", "Не входит: проект КМ/КЖ и согласования, вывоз грунта, электрика и освещение."]
let savedCanopy = SavedEstimate(id: OwnEstimate.metal.id(answers: "x", object: nil), title: "", city: "", total: 1, date: Date())
check(canopy.missingText(savedCanopy) == "Не входит: проект КМ/КЖ и согласования, вывоз грунта, электрика и освещение", "навес — словами сервера")
canopy.assumptions = ["Не входит: " + String(repeating: "очень длинно ", count: 30)]
check(canopy.missingText(savedCanopy) == nil, "полстраницы под суммой не пишем")
let savedHouse = SavedEstimate(id: OwnEstimate.house.id(answers: "x", object: nil), title: "", city: "", total: 1, date: Date(), answers: OwnEstimate.answers(panels))
check(panels.savedTitle("") == "СИП‑панели, коробка", "названия нет — хотя бы стены и отделка")
check(doc.missingText(savedHouse) == panels.missingText && OwnEstimate.form(HouseParams.self, from: savedHouse.answers) == panels, "сохранённая смета дома помнит анкету")

// От чего сумма не зависит, то смету не раздваивает; от чего зависит — другая смета.
func key(_ change: (inout HouseParams) -> Void) -> String { var p = HouseParams(); change(&p); return OwnEstimate.answers(p.counted) }
let same = key { _ in }
let hidden: [(String, (inout HouseParams) -> Void)] = [
    ("высота третьего этажа", { $0.floorHeights = [2.8, 3.4, 3.4] }), ("стены отключённого цоколя", { $0.basementHeight = 2.2; $0.basementWalls = "fbs"; $0.basementInsulate = false }),
    ("толщина стены по умолчанию", { $0.wallThick = 400 }), ("перекрытия одноэтажного дома", { $0.slabs = "wood"; $0.soundSlabs = true }),
    ("толщина утеплителя, которого нет", { $0.facadeInsulationThick = 200 }), ("режим налога словом", { $0.taxMode = "none" }), ("ширина и длина наоборот", { $0.length = 10; $0.width = 12 }),
]
for (name, change) in hidden { check(key(change) == same, "\(name): та же смета") }
check(key { $0.basement = true; $0.foundations = ["slab"] } == key { $0.basement = true } && key { $0.basement = true; $0.foundations = ["piles"] } != key { $0.basement = true }, "под цоколем важны только сваи")
check(key { $0.facade = "siding"; $0.facadeInsulation = "eps" } == key { $0.facade = "siding"; $0.facadeInsulation = "wool" } && key { $0.facadeInsulation = "eps" } != key { $0.facadeInsulation = "wool" }, "пенопласт в вентфасаде считается минватой, на короеде — нет")
check(key { $0.setRoof("mansard"); $0.pitch = 45 } == key { $0.setRoof("mansard") }, "уклон мансарды ни при чём")
check(key { $0.water = false; $0.bathrooms = 3 } == key { $0.water = false } && key { $0.bathrooms = 3 } != same, "санузлы без воды ни при чём")
let visible: [(String, (inout HouseParams) -> Void)] = [
    ("первый этаж выше", { $0.floorHeights[0] = 3 }), ("второй этаж", { $0.floors = 2 }), ("цоколь", { $0.basement = true }), ("стены тоньше", { $0.wallThick = 300 }),
    ("уклон", { $0.pitch = 45 }), ("утепление фасада", { $0.facadeInsulation = "wool" }), ("под ключ", { $0.finish = "turnkey" }), ("НДС", { $0.vat = true }), ("запас", { $0.contingency = 0 }),
]
for (name, change) in visible { check(key(change) != same, "\(name): другая смета") }
check(Set(visible.map { key($0.1) }).count == visible.count, "и все разные")
func metalKey(_ type: String, _ change: (inout MetalParams) -> Void) -> String { var p = MetalParams(); p.type = type; change(&p); return OwnEstimate.answers(p.counted) }
check(metalKey("fence") { $0.width = 9; $0.cover = "metaltile"; $0.doors = 3; $0.floor = false } == metalKey("fence") { _ in } && metalKey("fence") { $0.gates = 2 } != metalKey("fence") { _ in }, "забор: ширина и кровля ни при чём, ворота — при чём")
check(metalKey("canopy") { $0.gates = 3; $0.walls = "sandwich"; $0.filling = "mesh3d" } == metalKey("canopy") { _ in } && metalKey("canopy") { $0.cover = "metaltile" } != metalKey("canopy") { _ in }, "навес: ворота и стены ни при чём")
check(metalKey("hangar") { $0.roof = "arch"; $0.wickets = 4 } == metalKey("hangar") { _ in } && metalKey("hangar") { $0.floor = false } != metalKey("hangar") { _ in }, "ангар: калитки ни при чём")

// Дом по обмеру: в анкете — его размеры, а не 12 × 10 м.
func scan(_ json: String) -> HouseResult { try! JSONDecoder().decode(HouseResult.self, from: Data(json.utf8)) }
let measured = HouseParams(measured: scan(#"{"footprint":{"length":{"value":9.43,"source":"measured"},"gableWidth":{"value":11.21,"source":"measured"}},"eaveHeight":{"value":5.9,"source":"measured"},"roof":{"type":"hip","pitchDeg":{"value":33,"source":"photo"},"byPhoto":{"covering":"гибкая черепица","facade":"Облицовочный кирпич, цоколь — камень"}}}"#))
check(measured.length == 11.2 && measured.width == 9.4 && measured.floors == 2 && measured.floorHeights == [3, 3, 3], "11,2 × 9,4 м, два этажа: \(measured.length) × \(measured.width), \(measured.floors), \(measured.floorHeights)")
check(measured.roof == "hip" && measured.pitch == 35 && measured.roofCover == "softroof" && measured.facade == "facing", "крыша, кровля и фасад — с фото: \(measured.roof) \(measured.pitch) \(measured.roofCover) \(measured.facade)")
check(HouseParams(measured: scan("{}")) == HouseParams(), "обмер ничего не знает — обычная анкета")
let flatHouse = HouseParams(measured: scan(#"{"footprint":{"length":{"value":10,"source":"measured"}},"eaveHeight":{"value":0,"source":"assumption"},"roof":{"type":"flat","byPhoto":{"covering":"профнастил","facade":"металлосайдинг"}}}"#))
check(flatHouse.flatRoof && flatHouse.roofCover == "pvc" && flatHouse.facade == "metal_siding" && flatHouse.length == 12, "плоская крыша без черепицы; одна сторона — не размер дома")
// Считают ещё раз: размеры, крыша и отделка — с макета, стены, фундамент и инженерия — как ответили в прошлый раз.
var answered = HouseParams()
answered.walls = "brick"; answered.foundations = ["slab"]; answered.finish = "turnkey"; answered.contingency = 12; answered.bathrooms = 3; answered.basement = true
let again = measured.keepingAnswers(of: answered)
check(again.length == 11.2 && again.floors == 2 && again.roof == "hip" && again.roofCover == "softroof" && again.facade == "facing", "размеры и отделка — с макета")
check(again.walls == "brick" && again.foundations == ["slab"] && again.finish == "turnkey" && again.contingency == 12 && again.bathrooms == 3 && again.basement, "ответы прошлой сметы целы")
check(flatHouse.keepingAnswers(of: answered).roofInsulation == flatHouse.roofInsulation, "плоская крыша — своё утепление")
// Прежние разборы с фото — теми же словами, что и раньше.
let words: [(String, String)] = [("клинкерный кирпич", "clinker"), ("brick", "facing"), ("сайдинг", "siding"), ("керамогранит", "porcelain"), ("фиброцемент", "fibrocement"), ("дерево", "planken"), ("окрашен", "paint"), ("штукатурка", "bark"), ("неясно", "bark")]
for (seen, option) in words { check(HouseParams(measured: scan(#"{"roof":{"byPhoto":{"facade":"\#(seen)"}}}"#)).facade == option, "фасад «\(seen)» — \(option)") }

// Смета помнит, по какому обмеру посчитана: на странице дома — последняя.
func house(_ id: String, _ scan: String?, _ day: Double, _ total: Double = 5_000_000) -> SavedEstimate { SavedEstimate(id: id, title: "", city: "", total: total, date: Date(timeIntervalSinceReferenceDate: day), answers: nil, house: scan) }
let several = [house("a", "scan-1", 10), house("b", "scan-1", 30), house("c", "scan-2", 40), house("d", nil, 50), house("e", "scan-1", 60, 0)]
check(SavedEstimate.last(ofHouse: "scan-1", in: several)?.id == "b" && SavedEstimate.last(ofHouse: "scan-9", in: several) == nil, "последняя по этому обмеру, без пустых и чужих")
check((try? JSONEncoder().encode(several)).map { SavedEstimate.list(from: $0) } == several, "номер обмера сохраняется")

// Чьи будут цены — до расчёта: обещаем только то, что ответил сервер.
func promise(_ json: String?, _ city: String) -> String { DocEstimateResult.PriceFacts.freeText(json.flatMap { try? JSONDecoder().decode(DocEstimateResult.PriceFacts.self, from: Data($0.utf8)) }, city: city, locale: ru) }
check(promise(#"{"city":"Сочи","coverage":"city","updatedAt":"2026-12-14"}"#, "Сочи") == "Бесплатно · цены вашего города, декабрь 2026", promise(#"{"city":"Сочи","updatedAt":"2026-12-14"}"#, "Сочи"))
check(promise(#"{"city":"Краснодар","coverage":"nearby","updatedAt":"2026-12-14"}"#, "Анапа") == "Бесплатно · цены ближайшего города: Краснодар", "соседний город — так и говорим")
check(promise(#"{"city":null,"coverage":"national"}"#, "Анапа") == "Бесплатно · по средним ценам" && promise(#"{"city":"Москва"}"#, "") == "Бесплатно · по средним ценам", "своих цен нет или город не выбран")
check(promise(nil, "Сочи") == "Бесплатно", "сервер не ответил — просто «Бесплатно»")

// Свои цены из прежней «Сметы дома» — тем же строкам новой, за ту же единицу.
do {
    func price(_ x: Double) -> DocPrice { DocPrice(low: x, typical: x, high: x) }
    let steel = DocResource(name: "Арматура А500С Ø12 мм", unit: "т", quantity: 2, price: price(70_000), sum: 140_000)
    let roof = DocWork(id: "1.1", section: "Кровля", name: "Монтаж стропильной системы и обрешётки", unit: "м²", quantity: 150, price: price(1_100), laborSum: 165_000, sum: 165_000)
    let base = DocWork(id: "2.1", section: "Фундамент", name: "Устройство ленточного фундамента под ключ (опалубка, армирование, заливка)", unit: "м³", quantity: 30, price: price(9_000), materials: [steel], laborSum: 270_000, sum: 410_000)
    var estimate = doc
    estimate.sections = [DocSection(title: "Кровля", works: DocRange(low: 1, typical: 1, high: 1), materials: DocRange(), machines: DocRange(), items: [roof]),
                         DocSection(title: "Фундамент", works: DocRange(low: 1, typical: 1, high: 1), materials: DocRange(), machines: DocRange(), items: [base])]
    func old(_ code: String, labor: Double? = nil, material: Double? = nil) -> (String, WorkPriceOverride) { ("estimate.house." + code, WorkPriceOverride(code: "estimate.house." + code, title: code, unit: "", labor: labor, material: material)) }
    let overrides = Dictionary(uniqueKeysWithValues: [old("roof", labor: 900, material: 3_000), old("rebar", labor: 30, material: 65), old("facade", labor: 2_000), old("septic", labor: 40_000)])
    let found = HouseOldPrices.matching(overrides, in: estimate)
    check(found == [SmetaPriceKey.work(roof): 900, SmetaPriceKey.material(name: steel.name, unit: "т"): 65_000], "стропила — 900 ₽, арматура — 65 ₽/кг = 65 000 ₽/т; чего в смете нет или что считают иначе — не трогаем: \(found)")
    check(HouseOldPrices.matching([:], in: estimate).isEmpty, "прежних цен нет — предлагать нечего")
}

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
