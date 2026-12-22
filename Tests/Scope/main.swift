import Foundation

// Состав сметы: «в смете / опция / не надо», пересчёт итогов (как считает сервер), цены без НДС и с НДС,
// команда словами. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ eps: Double = 0.02) -> Bool { abs(a - b) < eps }

// MARK: Смета для проверок: отделка, электрика, окна, сигнализация (добавлена проверкой), техника и доставка

func amount(_ x: Double) -> ScopeAmount { ScopeAmount(low: x * 0.9, typical: x, high: x * 1.15) }
func work(_ number: String, _ section: String, _ name: String, labor: Double, materials: Double, machines: Double = 0, added: Bool = false) -> ScopeItem {
    ScopeItem(key: ScopeKey.of(id: number, name: name), section: section, name: name, labor: amount(labor), materials: amount(materials), machines: amount(machines), added: added)
}
func line(_ number: String, _ name: String, _ kind: ScopeItem.Kind, _ sum: Double) -> ScopeItem {
    ScopeItem(key: ScopeKey.of(id: number, name: name), section: "Техника и доставка", name: name, kind: kind, labor: amount(sum))
}
let numbers = ["1.1", "1.2", "1.3", "2.1", "2.2", "3.1", "3.2", "4.1", "4.2", "5.1", "Т1", "Т2"]
let items: [ScopeItem] = [
    work("1.1", "Отделка стен", "Штукатурка стен по маякам", labor: 354_822, materials: 218_352),
    work("1.2", "Отделка стен", "Шпаклёвка стен под окраску", labor: 626_405, materials: 183_103),
    work("1.3", "Отделка стен", "Окраска стен моющейся краской", labor: 462_576, materials: 183_103),
    work("2.1", "Полы", "Стяжка полусухая", labor: 253_760, materials: 351_360, machines: 24_000),
    work("2.2", "Полы", "Укладка керамогранита на пол", labor: 702_000, materials: 936_000),
    work("3.1", "Электромонтажные работы", "Прокладка кабеля ВВГнг 3×2,5", labor: 244_800, materials: 265_200),
    work("3.2", "Электромонтажные работы", "Монтаж розеток", labor: 77_000, materials: 63_000),
    work("4.1", "Окна и двери", "Окна ПВХ с монтажом", labor: 120_000, materials: 678_700),
    work("4.2", "Окна и двери", "Двери межкомнатные", labor: 96_000, materials: 512_000),
    work("5.1", "Пожарная безопасность", "Автоматическая пожарная сигнализация (АПС) и оповещение", labor: 420_000, materials: 476_625, added: true),
    line("Т1", "Аренда: вышка-тура", .rental, 60_000),
    line("Т2", "Доставка материалов, рейс 5 т", .delivery, 84_000),
]
let targets = zip(items, numbers).map { ScopeCommandTarget(key: $0.key, section: $0.section, name: $0.name, number: $1, added: $0.added) }
func key(_ number: String) -> String { items[numbers.firstIndex(of: number)!].key }

/// Формула сервера (server/src/smeta.js, totals): материалы при НДС 22 % сверху — без НДС розницы, доставка строками
/// и процентом от материалов, резерв от прямых затрат, НДС сверху.
func server(_ list: [ScopeItem], tax: ScopeTax, deliveryPct: Double, contingencyPct: Double = 5, band b: ScopeBand = .typical) -> ScopeTotals {
    let works = list.filter { $0.kind == .work }.reduce(0) { $0 + $1.labor[b] }
    let retail = list.reduce(0) { $0 + $1.materials[b] }
    let machines = list.reduce(0) { $0 + $1.machines[b] } + list.filter { $0.kind == .rental }.reduce(0) { $0 + $1.labor[b] }
    let trips = list.filter { $0.kind == .delivery }.reduce(0) { $0 + $1.labor[b] }
    let materials = retail * tax.netFactor
    let delivery = trips + materials * deliveryPct / 100
    let direct = works + materials + machines + delivery
    let contingency = direct * contingencyPct / 100
    let subtotal = direct + contingency
    let vat = tax.onTop ? subtotal * tax.rate / 100 : 0
    return ScopeTotals(works: works, materials: materials, machines: machines, delivery: delivery, contingency: contingency, subtotal: subtotal, vat: vat, total: subtotal + vat)
}
func base(_ tax: ScopeTax, deliveryPct: Double = 0) -> ScopeBase {
    ScopeBase(typical: server(items, tax: tax, deliveryPct: deliveryPct), low: server(items, tax: tax, deliveryPct: deliveryPct, band: .low),
              high: server(items, tax: tax, deliveryPct: deliveryPct, band: .high),
              materialsRetail: items.reduce(ScopeAmount()) { $0 + $1.materials }, tax: tax, vatRate: 22)
}
func same(_ a: ScopeTotals, _ b: ScopeTotals, _ eps: Double = 0.02) -> Bool {
    near(a.works, b.works, eps) && near(a.materials, b.materials, eps) && near(a.machines, b.machines, eps) && near(a.delivery, b.delivery, eps)
        && near(a.contingency, b.contingency, eps) && near(a.subtotal, b.subtotal, eps) && near(a.vat, b.vat, eps) && near(a.total, b.total, eps)
}

let noTax = ScopeTax.none
let vat22 = ScopeTax.mode("vat_on_top")!
let usn5 = ScopeTax.mode("usn5")!
let included = ScopeTax.mode("vat_included")!

// 1. Налоговые режимы.
check(vat22.onTop && vat22.rate == 22 && vat22.netMaterials && !vat22.included, "НДС 22 % сверху: материалы без НДС розницы")
check(usn5.onTop && usn5.rate == 5 && !usn5.netMaterials, "УСН 5 %: сверху, материалы по рознице")
check(ScopeTax.mode("usn7")?.rate == 7 && ScopeTax.mode("npd") == ScopeTax.none && ScopeTax.mode("none") == ScopeTax.none, "УСН 7 %, самозанятый, без НДС")
check(included.included && !included.onTop && included.rate == 22, "НДС в том числе")
check(ScopeTax.mode("vatOnTop") == vat22 && ScopeTax.mode("VAT-included") == included, "написание режима не важно")
check(ScopeTax.mode(nil) == nil && ScopeTax.mode("мусор") == nil, "незнакомый режим — nil")
check(ScopeTax.mode("vat_on_top", vatRate: 20)?.rate == 20, "ставка «НДС сверху» — как у сметы")
check(near(vat22.netFactor, 1 / 1.22, 1e-9) && usn5.netFactor == 1, "доля материалов без НДС розницы")

// 2. Ничего не убрано — итоги сервера до копейки, во всех режимах и трёх ценах рынка.
for (name, tax, pct) in [("без НДС", noTax, 0.0), ("НДС 22 %", vat22, 0.0), ("УСН 5 %", usn5, 0.0), ("в том числе", included, 0.0), ("доставка процентом", vat22, 4.0)] {
    let b = base(tax, deliveryPct: pct)
    let t = EstimateScopeMath.totals(base: b, items: items, out: [])
    check(same(t.typical, b.typical) && same(t.low, b.low) && same(t.high, b.high), "без выбора итоги прежние: \(name)")
}

// 3. Убрали позиции — как посчитал бы сервер сокращённую смету.
let outSets: [(String, Set<String>)] = [
    ("окна", [key("4.1")]),
    ("окна и сигнализация", [key("4.1"), key("5.1")]),
    ("аренда и рейс", [key("Т1"), key("Т2")]),
    ("работа с техникой и рейс", [key("2.1"), key("Т2")]),
    ("почти всё", Set(items.map(\.key)).subtracting([key("1.1")])),
    ("всё", Set(items.map(\.key))),
]
for (taxName, tax) in [("без НДС", noTax), ("НДС 22 %", vat22), ("УСН 5 %", usn5), ("в том числе", included)] {
    for pct in [0.0, 4.0] {
        let b = base(tax, deliveryPct: pct)
        for (name, out) in outSets {
            let t = EstimateScopeMath.totals(base: b, items: items, out: out)
            let kept = items.filter { !out.contains($0.key) }
            for band in ScopeBand.allCases {
                let mine = band == .typical ? t.typical : band == .low ? t.low : t.high
                check(same(mine, server(kept, tax: tax, deliveryPct: pct, band: band)), "убрано «\(name)», \(taxName), доставка \(pct) %, \(band): как сервер")
            }
        }
    }
}
let allOut = EstimateScopeMath.totals(base: base(vat22, deliveryPct: 4), items: items, out: Set(items.map(\.key))).typical
check(allOut.total == 0 && allOut.vat == 0 && allOut.delivery == 0 && allOut.contingency == 0, "убрано всё — ноль, без остатков доставки и резерва")

// 4. Сменили налог после расчёта — как сервер с новым режимом.
for (fromName, from) in [("без НДС", noTax), ("НДС 22 %", vat22), ("УСН 5 %", usn5), ("в том числе", included)] {
    for (toName, to) in [("без НДС", noTax), ("НДС 22 %", vat22), ("УСН 5 %", usn5), ("УСН 7 %", ScopeTax.mode("usn7")!), ("в том числе", included)] {
        for pct in [0.0, 4.0] {
            for out in [Set<String>(), [key("4.1"), key("Т2")]] {
                let t = EstimateScopeMath.totals(base: base(from, deliveryPct: pct), items: items, out: out, tax: to).typical
                let kept = items.filter { !out.contains($0.key) }
                check(same(t, server(kept, tax: to, deliveryPct: pct)), "налог \(fromName) → \(toName), доставка \(pct) %, убрано \(out.count)")
            }
        }
    }
}

// 5. Цены без НДС и с НДС.
let on = EstimateScopeMath.split(base(vat22).typical, tax: vat22)
check(near(on.withoutVAT, base(vat22).typical.subtotal) && near(on.withVAT ?? 0, base(vat22).typical.total) && near(on.vat, base(vat22).typical.vat), "НДС сверху: без НДС — до налога, с НДС — итог")
check(near((on.withVAT ?? 0) / on.withoutVAT, 1.22, 1e-6), "с НДС = без НДС × 1,22")
let inside = EstimateScopeMath.split(base(included).typical, tax: included)
check(near(inside.withVAT ?? 0, base(included).typical.total) && near(inside.vat, base(included).typical.total * 22 / 122) && near(inside.withoutVAT + inside.vat, inside.withVAT ?? 0), "в том числе: НДС выделен из итога")
let plain = EstimateScopeMath.split(base(noTax).typical, tax: noTax)
check(plain.withVAT == nil && plain.vat == 0 && near(plain.withoutVAT, base(noTax).typical.total), "без НДС: одна цена")

// 6. Выбор человека: хранение и итог со счётчиками, опциями и убранным по разделам.
var scope = EstimateScope()
check(scope.isEmpty && scope.state(key("4.1")) == .included, "пустой выбор — всё в смете")
scope.set(.optional, [key("5.1")])
scope.set(.excluded, [key("4.1"), key("Т2")])
check(scope.state(key("5.1")) == .optional && scope.state(key("4.1")) == .excluded && scope.out.count == 3, "опция и «не надо»")
scope.set(.included, [key("Т2")])
check(scope.states[key("Т2")] == nil && scope.out.count == 2, "«в смете» не хранится")
let saved = try! JSONEncoder().encode(scope)
check(try! JSONDecoder().decode(EstimateScope.self, from: saved) == scope, "выбор сохраняется и читается")
let odd = try! JSONDecoder().decode(EstimateScope.self, from: Data(#"{"states":{"a":"excluded","b":"мусор","c":"included"},"taxMode":"usn5"}"#.utf8))
check(odd.states == ["a": .excluded] && odd.taxMode == "usn5", "незнакомое состояние пропускается, «в смете» не хранится")
check((try? JSONDecoder().decode(EstimateScope.self, from: Data("{}".utf8))) == EstimateScope(), "пустой файл — пустой выбор")
check(scope.pruned(to: [key("5.1")]).states == [key("5.1"): .optional], "выбор по чужим позициям убирается")

let b22 = base(vat22)
let outcome = EstimateScopeMath.outcome(base: b22, items: items, scope: scope)
let keptNow = items.filter { $0.key != key("5.1") && $0.key != key("4.1") }
check(same(outcome.typical, server(keptNow, tax: vat22, deliveryPct: 0)), "итог с выбором — как сервер")
check(outcome.includedCount == 10 && outcome.optionalCount == 1 && outcome.excludedCount == 1, "счётчики: в смете, опции, не надо")
check(near(outcome.withoutVAT, outcome.typical.subtotal) && near(outcome.withVAT ?? 0, outcome.typical.total) && near(outcome.vat, outcome.typical.vat), "цены без НДС и с НДС в итоге")
let withAlarm = server(items.filter { $0.key != key("4.1") }, tax: vat22, deliveryPct: 0)
check(near(outcome.optionAdds[key("5.1")]?.total ?? 0, withAlarm.total - outcome.typical.total), "опция добавит к итогу свою долю с резервом и НДС")
check(near(outcome.optionAdds[key("5.1")]?.withoutVAT ?? 0, withAlarm.subtotal - outcome.typical.subtotal), "опция без НДС")
check(near(outcome.optionsAdd.total, withAlarm.total - outcome.typical.total) && near(outcome.totalWithOptions, withAlarm.total), "итог с опциями")
check(outcome.optionAdds[key("4.1")] == nil, "«не надо» — не опция")
check(near(outcome.removed["Окна и двери"]?.works.typical ?? 0, 120_000) && near(outcome.removed["Окна и двери"]?.materials.typical ?? 0, 678_700), "убрано из раздела «Окна и двери»")
check(near(outcome.removed["Пожарная безопасность"]?.works.typical ?? 0, 420_000) && outcome.removed["Полы"] == nil, "убрано из раздела с опцией; нетронутый раздел не упомянут")
var lines = EstimateScope()
lines.set(.excluded, [key("Т1"), key("Т2"), key("2.1")])
let removedLines = EstimateScopeMath.outcome(base: b22, items: items, scope: lines).removed
check(near(removedLines["Техника и доставка"]?.machines.typical ?? 0, 144_000) && (removedLines["Техника и доставка"]?.works.typical ?? 1) == 0, "аренда и рейсы — в технике раздела")
check(near(removedLines["Полы"]?.machines.typical ?? 0, 24_000), "техника по нормам работы")
var foreign = scope
foreign.set(.excluded, ["нет такой"])
check(EstimateScopeMath.outcome(base: b22, items: items, scope: foreign) == outcome, "ключ не из этой сметы ничего не меняет")
var twoOptions = EstimateScope()
twoOptions.set(.optional, [key("5.1"), key("4.1")])
let two = EstimateScopeMath.outcome(base: b22, items: items, scope: twoOptions)
check(near((two.optionAdds[key("5.1")]?.total ?? 0) + (two.optionAdds[key("4.1")]?.total ?? 0), two.optionsAdd.total, 0.05) && near(two.totalWithOptions, b22.typical.total, 0.05), "две опции: вместе — как по отдельности, со всеми опциями — полная смета")

// Сменили налог в выборе: «самозанятый» у сметы без НДС итог не меняет, «НДС 22 %» — как сервер.
var taxed = EstimateScope()
taxed.taxMode = "npd"
check(same(EstimateScopeMath.outcome(base: base(noTax), items: items, scope: taxed).typical, base(noTax).typical), "самозанятый у сметы без НДС — итог тот же")
taxed.taxMode = "vat_on_top"
let toVAT = EstimateScopeMath.outcome(base: base(noTax), items: items, scope: taxed)
check(same(toVAT.typical, server(items, tax: vat22, deliveryPct: 0)) && toVAT.tax == vat22 && toVAT.withVAT != nil, "без НДС → НДС 22 % сверху")
taxed.taxMode = "что-то новое"
check(EstimateScopeMath.outcome(base: base(usn5), items: items, scope: taxed).tax == usn5, "незнакомый режим — как посчитана смета")

// 7. Позиции не сходятся с разделом (смета по параметрам): материалы раздела раскладываются по позициям.
let rough = [
    ScopeItem(key: "a", section: "Кровля", name: "Кровля", labor: amount(400_000)),
    ScopeItem(key: "b", section: "Кровля", name: "Водосток", labor: amount(100_000)),
    ScopeItem(key: "c", section: "Фасад", name: "Фасад", labor: amount(300_000), materials: amount(200_000)),
]
let sums = ["Кровля": ScopeSectionSums(works: amount(500_000), materials: amount(600_000), machines: amount(50_000)),
            "Фасад": ScopeSectionSums(works: amount(300_000), materials: amount(200_000))]
let fitted = EstimateScopeMath.fitted(rough, to: sums)
check(near(fitted[0].materials.typical, 480_000) && near(fitted[1].materials.typical, 120_000), "материалы раздела — по доле позиции")
check(near(fitted[0].machines.typical, 40_000) && near(fitted[1].machines.typical, 10_000) && near(fitted[0].materials.low, 432_000), "техника раздела — по доле; три цены рынка")
check(fitted[2] == rough[2], "раздел сходится — позиции не меняются")
check(EstimateScopeMath.fitted(items, to: [:]) == items, "нет сумм разделов — как есть")
let scaled = EstimateScopeMath.fitted([ScopeItem(key: "x", section: "С", name: "Работа", labor: amount(100), materials: amount(50)), ScopeItem(key: "y", section: "С", name: "Рейс", kind: .delivery, labor: amount(30))],
                                      to: ["С": ScopeSectionSums(works: amount(200), materials: amount(50), machines: amount(60))])
check(near(scaled[0].labor.typical, 200) && near(scaled[1].labor.typical, 60) && near(scaled[0].materials.typical, 50), "суммы позиций подгоняются под раздел: работа, рейс")
let empty = EstimateScopeMath.fitted([ScopeItem(key: "p", section: "П", name: "Один"), ScopeItem(key: "q", section: "П", name: "Два")], to: ["П": ScopeSectionSums(works: amount(100))])
check(near(empty[0].labor.typical, 50) && near(empty[1].labor.typical, 50), "позиции без сумм — поровну")

// 8. Закупка: остаётся доля материала из позиций, которые в смете.
check(EstimateScopeMath.purchaseKey(name: "Кабель ВВГнг 3×2,5", unit: "м") == EstimateScopeMath.purchaseKey(name: "кабель  ВВГнг 3×2,5 ", unit: "М"), "ключ закупки без регистра и пробелов")
check(EstimateScopeMath.purchaseKey(name: "Плитка", unit: "м²") == EstimateScopeMath.purchaseKey(name: "плитка", unit: "м2"), "м² и м2 — одна единица")
check(EstimateScopeMath.purchaseKey(name: "Клей плиточный", unit: "кг") != EstimateScopeMath.purchaseKey(name: "Клей плиточный", unit: "мешок"), "разные единицы — разные строки")
let uses: [(item: String, resource: String, quantity: Double)] = [("w1", "грунт|л", 30), ("w2", "грунт|л", 10), ("w2", "краска|л", 40), ("w3", "плитка|м2", 12), ("w3", "ноль|шт", 0)]
let shares = EstimateScopeMath.purchaseShares(uses, out: ["w2"])
check(near(shares["грунт|л"] ?? 0, 0.75) && shares["краска|л"] == 0 && shares["плитка|м2"] == 1 && shares["ноль|шт"] == nil, "доли закупки")
check(EstimateScopeMath.purchaseShares(uses, out: []).values.allSatisfy { $0 == 1 }, "ничего не убрано — закупка целиком")
check(EstimateScopeMath.purchaseQuantity(40, share: 0.75) == 30 && EstimateScopeMath.purchaseQuantity(7, share: 0.5) == 4, "штучное — вверх до целого")
check(EstimateScopeMath.purchaseQuantity(12.5, share: 0.5) == 6.25 && EstimateScopeMath.purchaseQuantity(1234.56, share: 0.5) == 617.3, "дробное — до сотых, крупное — до десятых")
check(EstimateScopeMath.purchaseQuantity(10, share: 0) == 0 && EstimateScopeMath.purchaseQuantity(10, share: 1) == 10 && EstimateScopeMath.purchaseQuantity(10, share: 7) == 10, "доля 0 — нет строки, доля не больше 1")

// 9. Команда словами.
func parse(_ text: String) -> ScopeCommandResult { ScopeCommand.parse(text, targets: targets) }
func keys(_ result: ScopeCommandResult, _ state: ScopeState) -> Set<String> { Set(result.changes.filter { $0.state == state }.flatMap(\.keys)) }
func numbersOf(_ keys: Set<String>) -> [String] { numbers.filter { keys.contains(key($0)) } }

var r = parse("окна не надо")
check(numbersOf(keys(r, .excluded)) == ["4.1"] && r.unmatched.isEmpty && !r.reset, "«окна не надо» — окна, двери остаются")
r = parse("Убери окна и двери")
check(numbersOf(keys(r, .excluded)) == ["4.1", "4.2"] && r.changes.count == 2, "«убери окна и двери» — две позиции")
r = parse("сигнализацию — в опции")
check(numbersOf(keys(r, .optional)) == ["5.1"], "«сигнализацию — в опции»")
r = parse("Включи пожарную сигнализацию в основную смету")
check(numbersOf(keys(r, .included)) == ["5.1"] && keys(r, .excluded).isEmpty, "«включи пожарную сигнализацию в основную смету»")
r = parse("окна не надо, сигнализацию в опции, а двери оставь")
check(numbersOf(keys(r, .excluded)) == ["4.1"] && numbersOf(keys(r, .optional)) == ["5.1"] && numbersOf(keys(r, .included)) == ["4.2"], "три действия в одной фразе")
r = parse("окна, двери не надо")
check(numbersOf(keys(r, .excluded)) == ["4.1", "4.2"], "перечисление перед действием")
r = parse("убери окна, двери")
check(numbersOf(keys(r, .excluded)) == ["4.1", "4.2"], "перечисление после действия")
r = parse("без окон")
check(numbersOf(keys(r, .excluded)) == ["4.1"], "«без окон»")
r = parse("электрику не считать")
check(numbersOf(keys(r, .excluded)) == ["3.1", "3.2"] && r.changes.first?.sections == ["Электромонтажные работы"], "«электрику» — раздел целиком")
r = parse("розетки в опции")
check(numbersOf(keys(r, .optional)) == ["3.2"], "«розетки» — одна работа")
r = parse("полы не нужны")
check(numbersOf(keys(r, .excluded)) == ["2.1", "2.2"], "«полы» — раздел «Полы» и работы по полу, не «полусухая»")
r = parse("стяжку убрать")
check(numbersOf(keys(r, .excluded)) == ["2.1"], "«стяжку убрать»")
r = parse("штукатурку и шпаклёвку оставь, окраску в опции")
check(numbersOf(keys(r, .included)) == ["1.1", "1.2"] && numbersOf(keys(r, .optional)) == ["1.3"], "штукатурка, шпаклёвка, окраска")
r = parse("только отделку стен")
check(numbersOf(keys(r, .included)) == ["1.1", "1.2", "1.3"] && keys(r, .excluded).count == 9, "«только отделку стен» — остальное не надо")
r = parse("оставь только электрику и окна")
check(numbersOf(keys(r, .included)) == ["3.1", "3.2", "4.1"] && keys(r, .excluded).count == 9 && !keys(r, .excluded).contains(key("4.1")), "«оставь только электрику и окна»")
r = parse("отделку стен оставь, остальное не надо")
check(numbersOf(keys(r, .included)) == ["1.1", "1.2", "1.3"] && keys(r, .excluded).count == 9, "«остальное не надо»")
r = parse("убери всё, что добавила проверка")
check(numbersOf(keys(r, .excluded)) == ["5.1"], "добавленное проверкой")
r = parse("добавленное проверкой — в опции")
check(numbersOf(keys(r, .optional)) == ["5.1"], "добавленное проверкой — в опции")
r = parse("аренду и доставку не надо")
check(numbersOf(keys(r, .excluded)) == ["Т1", "Т2"], "аренда и доставка")
r = parse("убери 3.2 и 4.1")
check(numbersOf(keys(r, .excluded)) == ["3.2", "4.1"], "позиции по номерам")
r = parse("раздел 1 в опции")
check(numbersOf(keys(r, .optional)) == ["1.1", "1.2", "1.3"], "раздел по номеру")
r = parse("Т1 не надо")
check(numbersOf(keys(r, .excluded)) == ["Т1"], "строка техники по номеру")
// Английский пример из подсказки карточки («Remove windows, AC optional, with VAT») — понятен разбору.
r = ScopeCommand.parse("Remove windows, AC optional, with VAT", targets: [
    ScopeCommandTarget(key: "w", section: "Проёмы", name: "Монтаж окон ПВХ", number: "1.1", added: false),
    ScopeCommandTarget(key: "c", section: "Вентиляция", name: "Монтаж кондиционеров", number: "2.1", added: false)])
check(keys(r, .excluded) == ["w"] && keys(r, .optional) == ["c"] && r.taxMode == "vat_on_top" && r.unmatched.isEmpty, "английский пример подсказки")
r = parse("бассейн не надо")
check(r.changes.isEmpty && r.unmatched == ["бассейн"] && r.isEmpty, "чего нет в смете — в «не нашлось»")
r = parse("окна не надо, бассейн тоже")
check(numbersOf(keys(r, .excluded)) == ["4.1"] && r.unmatched == ["бассейн"], "найденное применяется, ненайденное называется")
r = parse("кондиционеры не надо")
check(r.changes.isEmpty, "«кондиционеры» не находят чужие позиции")
r = parse("верни всё как было")
check(r.reset && r.changes.isEmpty && !r.isEmpty, "«верни всё как было»")
r = parse("сбрось")
check(r.reset, "«сбрось»")
r = parse("окна не надо. Верни всё. Двери в опции")
check(r.reset && numbersOf(keys(r, .optional)) == ["4.2"] && keys(r, .excluded).isEmpty, "после «верни всё» — только то, что сказано дальше")
check(parse("").isEmpty && parse("   ").isEmpty && parse("привет").isEmpty, "пустая и посторонняя фраза ничего не меняет")
check(parse("не надо").changes.isEmpty, "действие без позиций ничего не меняет")
r = parse("remove windows, doors as an option")
check(numbersOf(keys(r, .excluded)) == ["4.1"] && numbersOf(keys(r, .optional)) == ["4.2"], "по-английски: слова из словаря сметчика находят русские позиции")
r = parse("пожарную безопасность в опции")
check(numbersOf(keys(r, .optional)) == ["5.1"] && r.changes.first?.sections == ["Пожарная безопасность"], "раздел по названию")
r = parse("окраску в опции")
check(numbersOf(keys(r, .optional)) == ["1.3"], "«шпаклёвка под окраску» — не окраска")
r = parse("технику убери")
check(numbersOf(keys(r, .excluded)) == ["Т1"], "«технику» — аренда, не рейсы доставки")

// Налоги словами.
check(parse("посчитай с НДС").taxMode == "vat_on_top" && parse("дай цены с ндс и без").taxMode == "vat_on_top", "«с НДС», «с НДС и без» — НДС сверху")
check(parse("без НДС").taxMode == "none" && parse("НДС не облагается").taxMode == "none", "«без НДС»")
check(parse("упрощёнка 5 %").taxMode == "usn5" && parse("УСН 7%").taxMode == "usn7" && parse("ндс 5 процентов").taxMode == "usn5", "УСН 5 % и 7 %")
check(parse("НДС в том числе").taxMode == "vat_included" && parse("ндс в т.ч.").taxMode == "vat_included", "«в том числе»")
check(parse("я самозанятый").taxMode == "npd", "самозанятый")
check(parse("окна не надо").taxMode == nil, "про налоги не говорили")
r = parse("Включи сигнализацию в основную, и дай цены с НДС и без")
check(numbersOf(keys(r, .included)) == ["5.1"] && r.taxMode == "vat_on_top" && r.unmatched.isEmpty, "позиции и налог в одной фразе")

// Голос часто без запятых: позиции рядом с налогом не теряются.
r = parse("убери окна и посчитай с НДС")
check(numbersOf(keys(r, .excluded)) == ["4.1"] && r.taxMode == "vat_on_top" && r.unmatched.isEmpty, "позиции и налог без запятой")
r = parse("без окон и без НДС")
check(numbersOf(keys(r, .excluded)) == ["4.1"] && r.taxMode == "none", "«без окон и без НДС»")
r = parse("двери в опции с НДС 22%")
check(numbersOf(keys(r, .optional)) == ["4.2"] && r.taxMode == "vat_on_top" && r.unmatched.isEmpty, "опция и налог без запятой")
r = parse("убери окна, двери с НДС")
check(numbersOf(keys(r, .excluded)) == ["4.1", "4.2"] && r.taxMode == "vat_on_top", "перечисление и налог")
r = parse("убери бассейн и посчитай с НДС")
check(r.unmatched == ["бассейн"] && r.taxMode == "vat_on_top", "ненайденное рядом с налогом называется")
check(["НДС не надо", "убери НДС", "не считай НДС", "НДС не нужен", "remove VAT"].allSatisfy { parse($0).taxMode == "none" }, "«НДС не надо» — без НДС")
check(parse("включи НДС").taxMode == "vat_on_top" && parse("окна не надо НДС 5 процентов").taxMode == "usn5", "«включи НДС», ставка после позиций")
check(parse("работаю по упрощенке 5%").unmatched.isEmpty && parse("нужна цена с НДС").unmatched.isEmpty, "слова вокруг налога — не позиции")

// Применение команды к выбору.
var chosen = EstimateScope()
chosen = parse("окна не надо, сигнализацию в опции").applied(to: chosen)
check(chosen.state(key("4.1")) == .excluded && chosen.state(key("5.1")) == .optional && chosen.out.count == 2, "команда меняет выбор")
chosen = parse("сигнализацию включи в основную, с НДС").applied(to: chosen)
check(chosen.state(key("5.1")) == .included && chosen.state(key("4.1")) == .excluded && chosen.taxMode == "vat_on_top", "следующая команда — поверх прежней")
chosen = parse("верни всё").applied(to: chosen)
check(chosen.states.isEmpty && chosen.taxMode == "vat_on_top", "«верни всё» возвращает позиции, налог не трогает")
chosen = parse("окна убери, окна оставь").applied(to: EstimateScope())
check(chosen.states.isEmpty, "поздняя правка перекрывает раннюю")

// Основы слов.
check(ScopeCommand.stem("сигнализацию") == "сигнализац" && ScopeCommand.stem("окна") == "окн" && ScopeCommand.stem("пол") == "пол", "основа слова")
check(ScopeCommand.same("плитк", "плиток") && ScopeCommand.same("потолк", "потолок") && !ScopeCommand.same("кондиционер", "кондиционирован") && !ScopeCommand.same("пол", "полотенцесушител"), "похожие основы")
check(ScopeCommand.normalize("Окна — НЕ надо; «Двери»: в опции, 3.2") == "окна не надо; двери в опции, 3·2", "чистка фразы")

// 10. Файл Excel: архив, адреса, текст, имена листов.
check(ZipStore.crc32(Data("123456789".utf8)) == 0xCBF4_3926 && ZipStore.crc32(Data()) == 0, "контрольная сумма CRC-32")
check(XLSXWriter.column(0) == "A" && XLSXWriter.column(25) == "Z" && XLSXWriter.column(26) == "AA" && XLSXWriter.column(701) == "ZZ" && XLSXWriter.column(702) == "AAA", "буквы граф")
check(XLSXWriter.ref(2, 5) == "C5" && XLSXWriter.sheetRef("Смета") == "'Смета'!" && XLSXWriter.sheetRef("O'Брайен") == "'O''Брайен'!", "адреса ячеек и листов")
check(XLSXWriter.escape("a<b & \"c\" > d\u{01}\r\n") == "a&lt;b &amp; &quot;c&quot; &gt; d\n", "текст для XML: служебные знаки и управляющие символы")
check(XLSXWriter.number(1_250_000) == "1250000" && XLSXWriter.number(0.22) == "0.22" && XLSXWriter.number(.nan) == "0" && XLSXWriter.number(.infinity) == "0", "числа без «nan»")
check(XLSXWriter.sheetName("Смета: окна/двери [1]") == "Смета  окна двери  1" && XLSXWriter.sheetName("  ") == "Лист" && XLSXWriter.sheetName(String(repeating: "я", count: 40)).count == 31, "имя листа по правилам Excel")
var probe = XLSXSheet(name: "Проба", columns: [10, 20])
probe.add([.text("Работа", .header), .text("Сумма, ₽", .header)])
probe.add([.text("Штукатурка <стен> & откосов"), .number(354_822)])
probe.add([.text("Итого", .total), .formula("SUM(B2:B2)", 354_822, .totalMoney)])
probe.merges = ["A5:B5"]
probe.freezeRows = 1
let archive = XLSXWriter.data([probe, XLSXSheet(name: "Проба")], date: Date(timeIntervalSince1970: 1_800_000_000))
let bytes = [UInt8](archive)
func find(_ text: String) -> Bool { archive.range(of: Data(text.utf8)) != nil }
check(bytes.prefix(4) == [0x50, 0x4B, 0x03, 0x04] && bytes.suffix(22).prefix(4) == [0x50, 0x4B, 0x05, 0x06], "архив ZIP: начало и оглавление")
check(Int(bytes[bytes.count - 12]) == 7 && Int(bytes[bytes.count - 14]) == 7, "в книге семь частей: типы, две связи, книга, стили, два листа")
check(find("[Content_Types].xml") && find("xl/workbook.xml") && find("xl/styles.xml") && find("xl/worksheets/sheet2.xml"), "части книги на месте")
check(find("<f>SUM(B2:B2)</f><v>354822</v>") && find("Штукатурка &lt;стен&gt; &amp; откосов"), "формула с готовым значением, текст экранирован")
check(find("<sheet name=\"Проба\" sheetId=\"1\"") && find("<sheet name=\"Проба 2\" sheetId=\"2\""), "имена листов не повторяются")
check(find("<mergeCell ref=\"A5:B5\"/>") && find("ySplit=\"1\"") && find("fullCalcOnLoad=\"1\""), "объединение, закреплённая шапка, пересчёт при открытии")
check(XLSXWriter.styles.components(separatedBy: "<xf ").count - 2 == XLSXStyle.allCases.count, "стилей в файле столько же, сколько видов ячеек")
check(XLSXWriter.data([]).count > 500, "пустая книга — один пустой лист")
let written = XLSXWriter.write([probe], name: "Смета: дом/баня", folder: FileManager.default.temporaryDirectory)
check(written?.lastPathComponent == "Смета- дом-баня.xlsx" && (try? Data(contentsOf: written!))?.count == XLSXWriter.data([probe], date: Date()).count, "файл записан, имя без запрещённых знаков")
if let written { try? FileManager.default.removeItem(at: written) }

// 11. Книга сметы: ставки — из итогов приложения, итог книги — тот же.
func bookItem(_ item: ScopeItem, _ number: String) -> WorkbookItem {
    WorkbookItem(number: number, name: item.name, unit: "компл.", quantity: 1, price: item.labor.typical, labor: item.labor.typical, kind: item.kind,
                 materials: item.materials.typical > 0 ? [WorkbookResource(name: "Материалы", unit: "компл.", quantity: 1, price: item.materials.typical, sum: item.materials.typical)] : [],
                 machines: item.machines.typical > 0 ? [WorkbookResource(name: "Техника", unit: "смена", quantity: 1, price: item.machines.typical, sum: item.machines.typical)] : [],
                 section: item.section)
}
func book(_ tax: ScopeTax, deliveryPct: Double, scope picked: EstimateScope) -> (input: WorkbookInput, outcome: ScopeOutcome) {
    let outcome = EstimateScopeMath.outcome(base: base(tax, deliveryPct: deliveryPct), items: items, scope: picked)
    var input = WorkbookInput(title: "Проверка", city: "Сочи", date: "2026-12-22", area: 420, taxTitle: "налог", tax: outcome.tax)
    for (item, number) in zip(items, numbers) {
        switch picked.state(item.key) {
        case .included:
            if let i = input.sections.firstIndex(where: { $0.title == item.section }) { input.sections[i].items.append(bookItem(item, number)) }
            else { input.sections.append(WorkbookSection(title: item.section, items: [bookItem(item, number)])) }
        case .optional: input.options.append(WorkbookOption(item: bookItem(item, number), add: outcome.optionAdds[item.key] ?? .init()))
        case .excluded: input.excluded.append(bookItem(item, number))
        }
    }
    input.totals = outcome.typical
    return (input, outcome)
}
func summaryTotal(_ sheets: [XLSXSheet]) -> (net: Double, gross: Double)? {
    for row in sheets[0].rows where row.cells.count > 6 {
        if case .text("ИТОГО ПО СМЕТЕ") = row.cells[1].value, let net = row.cells[5].numeric, let gross = row.cells[6].numeric { return (net, gross) }
    }
    return nil
}
var picked = EstimateScope()
picked.set(.optional, [key("4.2"), key("5.1")])
picked.set(.excluded, [key("4.1")])
for (tax, pct) in [(noTax, 4.0), (vat22, 0.0), (vat22, 4.0), (usn5, 0.0), (included, 4.0)] {
    for choice in [EstimateScope(), picked] {
        let made = book(tax, deliveryPct: pct, scope: choice)
        let rates = EstimateWorkbook.Rates(made.input)
        let sheets = EstimateWorkbook.sheets(made.input)
        let total = summaryTotal(sheets)
        let name = "налог \(tax.rate) %, доставка \(pct) %, опций \(made.input.options.count)"
        check(near(rates.delivery, pct / 100, 1e-9) && near(rates.contingency, 0.05, 1e-9), "ставки доставки и резерва — из итогов: \(name)")
        check(near(rates.vat, tax.rate / 100, 1e-9) && rates.gross == tax.included && near(rates.net, tax.netMaterials ? 0.22 : 0, 1e-9), "ставка НДС: \(name)")
        check(total != nil && near(total!.net, made.outcome.withoutVAT, 0.05) && near(total!.gross, made.outcome.withVAT ?? made.outcome.withoutVAT, 0.05), "итог книги = итог сметы: \(name)")
        check(sheets.map(\.name) == (made.input.options.isEmpty ? ["Сводка", "Смета", "Примечания"] : ["Сводка", "Смета", "Опции", "Примечания"]), "листы книги: \(name)")
    }
}
// Суммы позиций не сходятся с итогом сметы (смета без разбивки) — книга добавляет строку корректировки и приходит к итогу.
var unfitted = book(noTax, deliveryPct: 0, scope: EstimateScope())
unfitted.input.totals.works += 10_000
unfitted.input.totals.subtotal += 10_500
unfitted.input.totals.contingency += 500
unfitted.input.totals.total += 10_500
let roughSheets = EstimateWorkbook.sheets(unfitted.input)
check(roughSheets[0].rows.contains { row in row.cells.count > 1 && { if case .text(let t) = row.cells[1].value { return t.hasPrefix("Корректировка") }; return false }() }, "книга: строка корректировки, когда позиции не сходятся с итогом")
check(near(summaryTotal(roughSheets)?.net ?? 0, unfitted.input.totals.total, 0.05), "книга с корректировкой приходит к итогу сметы")
check(EstimateWorkbook.rub(1_234_567.4) == "1 234 567" && EstimateWorkbook.rub(-1500) == "−1 500" && EstimateWorkbook.quantity(415.1) == "415,1" && EstimateWorkbook.quantity(12) == "12", "числа в подписях книги")
check(EstimateWorkbook.fileName(WorkbookInput(title: "Дом")) == "Смета — Дом", "имя файла книги")

print("Scope tests passed: \(passed)")
