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

if failures > 0 { print("RepairQuote/Doc: ошибок — \(failures)"); exit(1) }
print("RepairQuote/Doc: всё сходится")
